#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 纯本地 SQLite 私信撤回归档与检索引擎（libsqlite3，WAL 模式，绝不上传任何数据）
@interface DAIRecallStore : NSObject

+ (instancetype)shared;

/// 一次性将旧版 NSUserDefaults 撤回列表平滑迁移至本地 SQLite
- (void)migrateFromLegacyDefaultsIfNeeded;

/// 写入或更新单条撤回消息归档（自动按 msgKey 去重并保留最近 2000 条）
- (void)upsertMessageKey:(NSString *)msgKey
                  sender:(NSString *)sender
            conversation:(nullable NSString *)conversationId
                 summary:(NSString *)summary
                  allIds:(nullable NSArray<NSString *> *)allIds
              timeString:(NSString *)timeString;

/// 关键词全文模糊检索（支持按内容、发送者、会话或时间搜索；keyword 为空时按最新倒序返回）
- (NSArray<NSDictionary *> *)searchRecordsWithKeyword:(nullable NSString *)keyword
                                                limit:(NSInteger)limit;

/// 按行 ID 删除单条归档
- (BOOL)deleteRecordWithRowId:(int64_t)rowId;

/// 清空全部归档
- (void)clearAll;

/// 归档总条数
- (NSUInteger)totalCount;

/// 启动预热用：读取最近 N 条已归档记录的 msgKey / allIds / summary
- (NSArray<NSDictionary *> *)recentKnownRecordsForWarmup:(NSInteger)limit;

/// 数据库文件路径（供诊断展示）
- (NSString *)databaseFilePath;

@end

NS_ASSUME_NONNULL_END
