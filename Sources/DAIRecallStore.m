#import "DAIRecallStore.h"
#import <sqlite3.h>

static NSString * const kDAILegacyRecallArchiveKey     = @"dai_v45_recall_archive_list";
static NSString * const kDAIRecallSQLiteMigratedKey    = @"dai_v120_recall_sqlite_migrated";
static const NSInteger  kDAIRecallMaxArchivedRows      = 2000;

@interface DAIRecallStore () {
    sqlite3 *_db;
    dispatch_queue_t _queue;
    NSString *_dbPath;
    BOOL _migrated;
}
@end

@implementation DAIRecallStore

+ (instancetype)shared {
    static DAIRecallStore *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DAIRecallStore alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.hujianjian.recall.sqlite", DISPATCH_QUEUE_SERIAL);
        NSString *appSupport = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        if (appSupport.length == 0) {
            appSupport = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
        }
        NSString *dir = [appSupport stringByAppendingPathComponent:@"HJJHelper"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        _dbPath = [dir stringByAppendingPathComponent:@"recall_archive.sqlite"];
        _migrated = [[NSUserDefaults standardUserDefaults] boolForKey:kDAIRecallSQLiteMigratedKey];
    }
    return self;
}

- (void)dealloc {
    if (_db) {
        sqlite3_close(_db);
        _db = NULL;
    }
}

- (NSString *)databaseFilePath {
    return _dbPath ?: @"";
}

#pragma mark - Internal Open & Schema (Must run on _queue)

- (BOOL)ensureOpenOnQueue {
    if (_db) return YES;
    if (_dbPath.length == 0) return NO;

    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX;
    if (sqlite3_open_v2(_dbPath.UTF8String, &_db, flags, NULL) != SQLITE_OK) {
        if (_db) {
            sqlite3_close(_db);
            _db = NULL;
        }
        return NO;
    }

    sqlite3_busy_timeout(_db, 3000);
    sqlite3_exec(_db, "PRAGMA journal_mode=WAL;", NULL, NULL, NULL);
    sqlite3_exec(_db, "PRAGMA synchronous=NORMAL;", NULL, NULL, NULL);

    const char *createSQL =
        "CREATE TABLE IF NOT EXISTS recalled_messages ("
        "id INTEGER PRIMARY KEY AUTOINCREMENT,"
        "msg_key TEXT UNIQUE NOT NULL,"
        "sender_name TEXT NOT NULL DEFAULT '',"
        "conversation_id TEXT NOT NULL DEFAULT '',"
        "summary TEXT NOT NULL DEFAULT '',"
        "all_ids TEXT NOT NULL DEFAULT '',"
        "created_at TEXT NOT NULL DEFAULT '',"
        "archived_at REAL NOT NULL DEFAULT 0"
        ");"
        "CREATE INDEX IF NOT EXISTS idx_recalled_archived_at ON recalled_messages(archived_at DESC, id DESC);";
    sqlite3_exec(_db, createSQL, NULL, NULL, NULL);
    return YES;
}

static NSString *DAIColumnText(sqlite3_stmt *stmt, int col) {
    const unsigned char *raw = sqlite3_column_text(stmt, col);
    if (!raw) return @"";
    return [NSString stringWithUTF8String:(const char *)raw] ?: @"";
}

static NSString *DAISerializeAllIds(NSArray<NSString *> *allIds) {
    if (![allIds isKindOfClass:[NSArray class]] || allIds.count == 0) return @"";
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    for (id obj in allIds) {
        if ([obj isKindOfClass:[NSString class]] && [(NSString *)obj length] > 0) {
            [clean addObject:obj];
        }
    }
    return [clean componentsJoinedByString:@"\n"];
}

static NSArray<NSString *> *DAIDeserializeAllIds(NSString *joined) {
    if (joined.length == 0) return @[];
    NSArray<NSString *> *parts = [joined componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length > 0) [out addObject:p];
    }
    return out;
}

- (void)upsertOnQueueMessageKey:(NSString *)msgKey
                         sender:(NSString *)sender
                   conversation:(NSString *)convId
                        summary:(NSString *)summary
                         allIds:(NSArray<NSString *> *)allIds
                     timeString:(NSString *)timeStr
                     archivedAt:(double)archivedAt {
    if (![self ensureOpenOnQueue] || msgKey.length == 0) return;

    NSString *safeSender = sender.length > 0 ? sender : @"对方";
    NSString *safeConv = convId ?: @"";
    NSString *safeSummary = summary.length > 0 ? summary : @"[已撤回消息]";
    NSString *safeTime = timeStr ?: @"";

    // Check existing row for merge
    sqlite3_stmt *qStmt = NULL;
    int64_t existingId = 0;
    NSString *existingSummary = nil;
    NSString *existingAllIdsStr = nil;

    const char *findSQL = "SELECT id, summary, all_ids FROM recalled_messages WHERE msg_key = ? LIMIT 1;";
    if (sqlite3_prepare_v2(_db, findSQL, -1, &qStmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(qStmt, 1, msgKey.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(qStmt) == SQLITE_ROW) {
            existingId = sqlite3_column_int64(qStmt, 0);
            existingSummary = DAIColumnText(qStmt, 1);
            existingAllIdsStr = DAIColumnText(qStmt, 2);
        }
        sqlite3_finalize(qStmt);
    }

    if (existingId > 0) {
        NSMutableSet<NSString *> *mergedIds = [NSMutableSet setWithArray:DAIDeserializeAllIds(existingAllIdsStr)];
        if (allIds.count > 0) [mergedIds addObjectsFromArray:allIds];
        NSString *mergedAllIdsStr = DAISerializeAllIds(mergedIds.allObjects);
        NSString *finalSummary = existingSummary;
        if ([existingSummary hasPrefix:@"["] && ![safeSummary hasPrefix:@"["]) {
            finalSummary = safeSummary;
        }
        sqlite3_stmt *uStmt = NULL;
        const char *updSQL = "UPDATE recalled_messages SET summary = ?, all_ids = ?, archived_at = MAX(archived_at, ?) WHERE id = ?;";
        if (sqlite3_prepare_v2(_db, updSQL, -1, &uStmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(uStmt, 1, finalSummary.UTF8String, -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(uStmt, 2, mergedAllIdsStr.UTF8String, -1, SQLITE_TRANSIENT);
            sqlite3_bind_double(uStmt, 3, archivedAt);
            sqlite3_bind_int64(uStmt, 4, existingId);
            sqlite3_step(uStmt);
            sqlite3_finalize(uStmt);
        }
        return;
    }

    NSString *allIdsStr = DAISerializeAllIds(allIds);
    sqlite3_stmt *iStmt = NULL;
    const char *insSQL =
        "INSERT OR IGNORE INTO recalled_messages "
        "(msg_key, sender_name, conversation_id, summary, all_ids, created_at, archived_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?);";
    if (sqlite3_prepare_v2(_db, insSQL, -1, &iStmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(iStmt, 1, msgKey.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(iStmt, 2, safeSender.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(iStmt, 3, safeConv.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(iStmt, 4, safeSummary.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(iStmt, 5, allIdsStr.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(iStmt, 6, safeTime.UTF8String, -1, SQLITE_TRANSIENT);
        sqlite3_bind_double(iStmt, 7, archivedAt);
        sqlite3_step(iStmt);
        sqlite3_finalize(iStmt);
    }

    // Keep table bounded to max 2000 rows
    sqlite3_stmt *pStmt = NULL;
    const char *pruneSQL =
        "DELETE FROM recalled_messages WHERE id NOT IN "
        "(SELECT id FROM recalled_messages ORDER BY archived_at DESC, id DESC LIMIT ?);";
    if (sqlite3_prepare_v2(_db, pruneSQL, -1, &pStmt, NULL) == SQLITE_OK) {
        sqlite3_bind_int(pStmt, 1, (int)kDAIRecallMaxArchivedRows);
        sqlite3_step(pStmt);
        sqlite3_finalize(pStmt);
    }
}

#pragma mark - Public API

- (void)migrateFromLegacyDefaultsIfNeeded {
    dispatch_sync(_queue, ^{
        if (self->_migrated) return;
        if (![self ensureOpenOnQueue]) return;

        NSArray *legacy = [[NSUserDefaults standardUserDefaults] arrayForKey:kDAILegacyRecallArchiveKey];
        if ([legacy isKindOfClass:[NSArray class]] && legacy.count > 0) {
            double baseTs = [[NSDate date] timeIntervalSince1970] - (double)legacy.count;
            // Old list is newest-first; iterate backwards so newer items receive slightly larger archived_at
            for (NSInteger i = (NSInteger)legacy.count - 1; i >= 0; i--) {
                id obj = legacy[(NSUInteger)i];
                if (![obj isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *d = (NSDictionary *)obj;
                NSString *mk = [d[@"msgKey"] isKindOfClass:[NSString class]] ? d[@"msgKey"] : @"";
                if (mk.length == 0) mk = [NSString stringWithFormat:@"legacy_%ld_%@", (long)i, d[@"time"] ?: @""];
                NSString *sender = [d[@"sender"] isKindOfClass:[NSString class]] ? d[@"sender"] : @"对方";
                NSString *conv = [d[@"conversation"] isKindOfClass:[NSString class]] ? d[@"conversation"] : @"";
                NSString *summary = [d[@"summary"] isKindOfClass:[NSString class]] ? d[@"summary"] : @"[已撤回消息]";
                NSString *timeStr = [d[@"time"] isKindOfClass:[NSString class]] ? d[@"time"] : @"";
                NSArray *allIds = [d[@"allIds"] isKindOfClass:[NSArray class]] ? d[@"allIds"] : @[];
                double ts = baseTs + (double)(legacy.count - 1 - (NSUInteger)i);
                [self upsertOnQueueMessageKey:mk sender:sender conversation:conv summary:summary allIds:allIds timeString:timeStr archivedAt:ts];
            }
        }
        self->_migrated = YES;
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kDAIRecallSQLiteMigratedKey];
    });
}

- (void)upsertMessageKey:(NSString *)msgKey
                  sender:(NSString *)sender
            conversation:(nullable NSString *)conversationId
                 summary:(NSString *)summary
                  allIds:(nullable NSArray<NSString *> *)allIds
              timeString:(NSString *)timeString {
    if (msgKey.length == 0) return;
    NSString *mkCopy = [msgKey copy];
    NSString *senderCopy = [sender copy] ?: @"对方";
    NSString *convCopy = [conversationId copy] ?: @"";
    NSString *sumCopy = [summary copy] ?: @"[已撤回消息]";
    NSArray *idsCopy = [allIds copy] ?: @[];
    NSString *timeCopy = [timeString copy] ?: @"";
    double now = [[NSDate date] timeIntervalSince1970];

    dispatch_async(_queue, ^{
        [self upsertOnQueueMessageKey:mkCopy
                               sender:senderCopy
                         conversation:convCopy
                              summary:sumCopy
                               allIds:idsCopy
                           timeString:timeCopy
                           archivedAt:now];
    });
}

- (NSArray<NSDictionary *> *)searchRecordsWithKeyword:(nullable NSString *)keyword limit:(NSInteger)limit {
    NSInteger clampedLimit = MAX(1, MIN(limit > 0 ? limit : 300, 1000));
    NSString *trimmed = [[keyword ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];

    __block NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    dispatch_sync(_queue, ^{
        if (![self ensureOpenOnQueue]) return;

        sqlite3_stmt *stmt = NULL;
        if (trimmed.length > 0) {
            NSString *escaped = [[trimmed stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
                                 stringByReplacingOccurrencesOfString:@"%" withString:@"\\%"];
            escaped = [escaped stringByReplacingOccurrencesOfString:@"_" withString:@"\\_"];
            NSString *pattern = [NSString stringWithFormat:@"%%%@%%", escaped];
            const char *sql =
                "SELECT id, msg_key, sender_name, conversation_id, summary, all_ids, created_at "
                "FROM recalled_messages "
                "WHERE summary LIKE ? ESCAPE '\\' OR sender_name LIKE ? ESCAPE '\\' OR created_at LIKE ? ESCAPE '\\' OR conversation_id LIKE ? ESCAPE '\\' "
                "ORDER BY archived_at DESC, id DESC LIMIT ?;";
            if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) == SQLITE_OK) {
                sqlite3_bind_text(stmt, 1, pattern.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(stmt, 2, pattern.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(stmt, 3, pattern.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(stmt, 4, pattern.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_int(stmt, 5, (int)clampedLimit);
            }
        } else {
            const char *sql =
                "SELECT id, msg_key, sender_name, conversation_id, summary, all_ids, created_at "
                "FROM recalled_messages "
                "ORDER BY archived_at DESC, id DESC LIMIT ?;";
            if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) == SQLITE_OK) {
                sqlite3_bind_int(stmt, 1, (int)clampedLimit);
            }
        }

        if (stmt) {
            while (sqlite3_step(stmt) == SQLITE_ROW) {
                int64_t rowId = sqlite3_column_int64(stmt, 0);
                NSString *msgKey = DAIColumnText(stmt, 1);
                NSString *sender = DAIColumnText(stmt, 2);
                NSString *conv = DAIColumnText(stmt, 3);
                NSString *summary = DAIColumnText(stmt, 4);
                NSArray<NSString *> *allIds = DAIDeserializeAllIds(DAIColumnText(stmt, 5));
                NSString *createdAt = DAIColumnText(stmt, 6);
                [results addObject:@{
                    @"rowId": @(rowId),
                    @"msgKey": msgKey,
                    @"sender": sender.length > 0 ? sender : @"对方",
                    @"conversation": conv,
                    @"summary": summary.length > 0 ? summary : @"[已撤回消息]",
                    @"allIds": allIds,
                    @"time": createdAt
                }];
            }
            sqlite3_finalize(stmt);
        }
    });
    return results;
}

- (BOOL)deleteRecordWithRowId:(int64_t)rowId {
    if (rowId <= 0) return NO;
    __block BOOL ok = NO;
    dispatch_sync(_queue, ^{
        if (![self ensureOpenOnQueue]) return;
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, "DELETE FROM recalled_messages WHERE id = ?;", -1, &stmt, NULL) == SQLITE_OK) {
            sqlite3_bind_int64(stmt, 1, rowId);
            ok = (sqlite3_step(stmt) == SQLITE_DONE);
            sqlite3_finalize(stmt);
        }
    });
    return ok;
}

- (void)clearAll {
    dispatch_sync(_queue, ^{
        if (![self ensureOpenOnQueue]) return;
        sqlite3_exec(self->_db, "DELETE FROM recalled_messages;", NULL, NULL, NULL);
        sqlite3_exec(self->_db, "VACUUM;", NULL, NULL, NULL);
    });
}

- (NSUInteger)totalCount {
    __block NSUInteger count = 0;
    dispatch_sync(_queue, ^{
        if (![self ensureOpenOnQueue]) return;
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, "SELECT COUNT(*) FROM recalled_messages;", -1, &stmt, NULL) == SQLITE_OK) {
            if (sqlite3_step(stmt) == SQLITE_ROW) {
                count = (NSUInteger)MAX(0, sqlite3_column_int64(stmt, 0));
            }
            sqlite3_finalize(stmt);
        }
    });
    return count;
}

- (NSArray<NSDictionary *> *)recentKnownRecordsForWarmup:(NSInteger)limit {
    return [self searchRecordsWithKeyword:nil limit:limit];
}

@end
