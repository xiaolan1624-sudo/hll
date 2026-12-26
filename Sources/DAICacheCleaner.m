#import "DAICacheCleaner.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"
#import <os/lock.h>

#pragma mark - Storage Keys & Process-Lifetime State

static NSString * const kDAICacheLastCleanTimeKey  = @"dai_v101_cache_last_clean_time";
static NSString * const kDAICacheLastFreedBytesKey = @"dai_v101_cache_last_freed_bytes";

// Strictly process-lifetime lock: once checked on cold launch, NEVER re-triggers on app switch / lock / network reconnect!
static BOOL gCacheColdLaunchConsumed = NO;
static BOOL gCacheCleanInFlight = NO;
static os_unfair_lock gCacheLock = OS_UNFAIR_LOCK_INIT;

#pragma mark - Safe Whitelist Protection & Size Calculation

static BOOL DAICacheIsProtectedName(NSString *name) {
    if (name.length == 0) return YES;
    NSString *low = name.lowercaseString;
    // Strictly protect plugin vault, IM databases, login/cookies, drafts, and Apple system caches
    static NSArray<NSString *> *protectedKeywords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        protectedKeywords = @[
            @"dai_im_msg_vault",
            @"hjjhelper",
            @"dystudio",
            @"recall_archive",
            @"joker_avatar",
            @"timx",
            @"aweim",
            @"iesim",
            @"draft",
            @"passport",
            @"account",
            @"login",
            @"session",
            @"cookie",
            @"keychain",
            @"preference",
            @"userdefault",
            @"gecko",
            @"effectsdk",
            @"metal",
            @"shader",
            @"sqlite",
            @".db",
            @"-wal",
            @"-shm",
            @"webkit",
            @"com.apple.",
            @"snapshots",
            @"saved application state"
        ];
    });
    for (NSString *kw in protectedKeywords) {
        if ([low containsString:kw]) return YES;
    }
    return NO;
}

static NSString *DAICacheFormatBytes(unsigned long long bytes) {
    if (bytes >= 1024ULL * 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.2f GB", (double)bytes / (1024.0 * 1024.0 * 1024.0)];
    }
    if (bytes >= 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
    }
    if (bytes >= 1024ULL) {
        return [NSString stringWithFormat:@"%.0f KB", (double)bytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%llu B", bytes];
}

static unsigned long long DAICacheSizeOfPath(NSFileManager *fm, NSString *path, NSUInteger *outFileCount) {
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) return 0;
    if (!isDir) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if (outFileCount) (*outFileCount)++;
        return [attrs fileSize];
    }
    unsigned long long total = 0;
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:path];
    NSString *rel = nil;
    while ((rel = [en nextObject]) != nil) {
        @autoreleasepool {
            if (DAICacheIsProtectedName(rel)) {
                [en skipDescendants];
                continue;
            }
            NSString *full = [path stringByAppendingPathComponent:rel];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
                total += [attrs fileSize];
                if (outFileCount) (*outFileCount)++;
            }
        }
    }
    return total;
}

static BOOL DAICacheShouldSkipRecentlyModified(NSFileManager *fm, NSString *path, BOOL skipRecent) {
    if (!skipRecent) return NO;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    NSDate *mod = attrs[NSFileModificationDate];
    // Never delete files created/touched in the last 60s during current cold launch (active feed/video/GPU cache!)
    if (mod && [mod timeIntervalSinceNow] > -60.0) return YES;
    return NO;
}

static void DAICachePerformSafeClean(BOOL skipRecentFiles, unsigned long long *outFreedBytes, NSUInteger *outRemovedFiles) {
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long freed = 0;
    NSUInteger removed = 0;

    // 1. Clear NSURLCache in-memory & disk responses (only on manual clean; skip during startup to keep feed warm)
    if (!skipRecentFiles) {
        @try { [[NSURLCache sharedURLCache] removeAllCachedResponses]; } @catch (NSException *e) {}
    }

    // 2. Clean NSTemporaryDirectory() (excluding protected & active recent files)
    NSString *tmpDir = NSTemporaryDirectory();
    if (tmpDir.length > 0) {
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:tmpDir error:nil];
        for (NSString *name in items) {
            @autoreleasepool {
                if (DAICacheIsProtectedName(name)) continue;
                NSString *full = [tmpDir stringByAppendingPathComponent:name];
                if (DAICacheShouldSkipRecentlyModified(fm, full, skipRecentFiles)) continue;
                NSUInteger cnt = 0;
                unsigned long long sz = DAICacheSizeOfPath(fm, full, &cnt);
                if ([fm removeItemAtPath:full error:nil]) {
                    freed += sz;
                    removed += MAX((NSUInteger)1, cnt);
                }
            }
        }
    }

    // 3. Clean Library/Caches/ (strictly skipping protected IM/login/draft/GPU/DB & active recent files)
    NSString *cachesDir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (cachesDir.length > 0) {
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:cachesDir error:nil];
        for (NSString *name in items) {
            @autoreleasepool {
                if (DAICacheIsProtectedName(name)) continue;
                NSString *full = [cachesDir stringByAppendingPathComponent:name];
                BOOL isDir = NO;
                if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
                if (!isDir) {
                    if (DAICacheShouldSkipRecentlyModified(fm, full, skipRecentFiles)) continue;
                    NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
                    unsigned long long sz = [attrs fileSize];
                    if ([fm removeItemAtPath:full error:nil]) {
                        freed += sz;
                        removed++;
                    }
                } else {
                    NSArray<NSString *> *subItems = [fm contentsOfDirectoryAtPath:full error:nil];
                    for (NSString *subName in subItems) {
                        @autoreleasepool {
                            if (DAICacheIsProtectedName(subName)) continue;
                            NSString *subFull = [full stringByAppendingPathComponent:subName];
                            if (DAICacheShouldSkipRecentlyModified(fm, subFull, skipRecentFiles)) continue;
                            NSUInteger cnt = 0;
                            unsigned long long sz = DAICacheSizeOfPath(fm, subFull, &cnt);
                            if ([fm removeItemAtPath:subFull error:nil]) {
                                freed += sz;
                                removed += MAX((NSUInteger)1, cnt);
                            }
                        }
                    }
                }
            }
        }
    }

    if (outFreedBytes) *outFreedBytes = freed;
    if (outRemovedFiles) *outRemovedFiles = removed;
}

static unsigned long long DAICacheMeasureCleanableBytes(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long total = 0;

    NSString *tmpDir = NSTemporaryDirectory();
    if (tmpDir.length > 0) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:tmpDir error:nil]) {
            @autoreleasepool {
                if (DAICacheIsProtectedName(name)) continue;
                total += DAICacheSizeOfPath(fm, [tmpDir stringByAppendingPathComponent:name], NULL);
            }
        }
    }

    NSString *cachesDir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (cachesDir.length > 0) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:cachesDir error:nil]) {
            @autoreleasepool {
                if (DAICacheIsProtectedName(name)) continue;
                total += DAICacheSizeOfPath(fm, [cachesDir stringByAppendingPathComponent:name], NULL);
            }
        }
    }
    return total;
}

static void DAICacheShowToast(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = msg;
        lbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme amberLightText];
        lbl.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:0.92];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.numberOfLines = 2;
        lbl.userInteractionEnabled = NO;
        lbl.layer.cornerRadius = 13.0;
        lbl.layer.masksToBounds = YES;
        lbl.layer.borderWidth = 0.9;
        lbl.layer.borderColor = [[DAITheme emeraldAccent] colorWithAlphaComponent:0.75].CGColor;

        CGFloat maxW = MIN(win.bounds.size.width - 44.0, 320.0);
        CGSize sz = [lbl sizeThatFits:CGSizeMake(maxW - 24.0, 56.0)];
        CGFloat w = MIN(maxW, MAX(150.0, ceil(sz.width) + 24.0));
        CGFloat h = MAX(34.0, ceil(sz.height) + 14.0);
        CGFloat topY = win.safeAreaInsets.top + 52.0;
        lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), topY - 12.0, w, h);
        lbl.alpha = 0.0;
        [win addSubview:lbl];

        [UIView animateWithDuration:0.2 animations:^{
            lbl.alpha = 1.0;
            lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), topY, w, h);
        } completion:^(BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.2 animations:^{ lbl.alpha = 0.0; } completion:^(BOOL f2) { [lbl removeFromSuperview]; }];
            });
        }];
    });
}

#pragma mark - Warm Amber Settings VC (启动自动清缓存)

@interface DAICacheCleanerSettingsVC : UITableViewController
@property (nonatomic, copy) NSString *estimatedSizeText;
@property (nonatomic, assign) BOOL isCleaning;
@end

@implementation DAICacheCleanerSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"自动清理缓存";
    self.estimatedSizeText = @"计算中…";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self refreshEstimatedSize];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)refreshEstimatedSize {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned long long bytes = DAICacheMeasureCleanableBytes();
        NSString *txt = DAICacheFormatBytes(bytes);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!weakSelf) return;
            weakSelf.estimatedSizeText = txt;
            [weakSelf.tableView reloadData];
        });
    });
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    if ([cell.accessoryView isKindOfClass:[UISwitch class]]) {
        ((UISwitch *)cell.accessoryView).onTintColor = [DAITheme amberAccent];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *hf = (UITableViewHeaderFooterView *)view;
        hf.textLabel.textColor = [DAITheme amberLightText];
        hf.textLabel.font = [UIFont boldSystemFontOfSize:12.5];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        ((UITableViewHeaderFooterView *)view).textLabel.textColor = [DAITheme secondaryText];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"自动清理设置" : @"缓存状态与手动清理";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"严格仅在重新启动抖音（冷启动）时后台自动清理一次；切屏、锁屏、退后台切回或断网重连绝不重复触发。";
    }
    return @"已内置白名单保护：绝不清理登录态、草稿箱、私信聊天记录、Gecko 资源包与本插件防撤回缓存。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : 3;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        if (indexPath.row == 0) {
            c.textLabel.text = @"启动自动清理应用缓存";
            c.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
            c.detailTextLabel.text = @"仅重启抖音触发 1 次 · 后台静默释放空间";
            c.imageView.image = [DAITheme amberSymbol:@"trash.circle.fill" tint:[DAITheme amberAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.autoCleanCacheEnabled target:self action:@selector(toggleEnable:)];
        } else {
            c.textLabel.text = @"清理完成顶部轻提示";
            c.detailTextLabel.text = @"释放空间 ≥ 0.1 MB 时顶部显示已释放大小";
            c.imageView.image = [DAITheme amberSymbol:@"bell.badge.fill" tint:[DAITheme emeraldAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.autoCleanCacheShowToast target:self action:@selector(toggleToast:)];
        }
        return c;
    }

    if (indexPath.row == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"当前可清理缓存";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = self.estimatedSizeText ?: @"计算中…";
        c.detailTextLabel.textColor = [DAITheme amberLightText];
        c.imageView.image = [DAITheme amberSymbol:@"internaldrive.fill" tint:[DAITheme amberAccent]];
        return c;
    }
    if (indexPath.row == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"上次自动/手动清理";
        c.textLabel.textColor = [DAITheme primaryText];
        NSString *lastT = [[NSUserDefaults standardUserDefaults] stringForKey:kDAICacheLastCleanTimeKey];
        unsigned long long lastB = (unsigned long long)[[[NSUserDefaults standardUserDefaults] objectForKey:kDAICacheLastFreedBytesKey] unsignedLongLongValue];
        c.detailTextLabel.text = lastT.length > 0 ? [NSString stringWithFormat:@"%@ · 释放 %@", lastT, DAICacheFormatBytes(lastB)] : @"尚未清理";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"clock.fill" tint:[DAITheme secondaryText]];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = self.isCleaning ? @"正在安全清理中…" : @"🧹 立即手动清理一次缓存";
    c.textLabel.textColor = self.isCleaning ? [DAITheme secondaryText] : [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"sparkles" tint:[DAITheme emeraldAccent]];
    return c;
}

- (void)toggleEnable:(UISwitch *)sw {
    [DAIConfig shared].autoCleanCacheEnabled = sw.on;
}

- (void)toggleToast:(UISwitch *)sw {
    [DAIConfig shared].autoCleanCacheShowToast = sw.on;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 2 && !self.isCleaning) {
        self.isCleaning = YES;
        [self.tableView reloadData];
        __weak typeof(self) weakSelf = self;
        [DAICacheCleaner cleanNowWithCompletion:^(unsigned long long freedBytes, NSUInteger removedFiles) {
            if (!weakSelf) return;
            weakSelf.isCleaning = NO;
            [weakSelf refreshEstimatedSize];
            DAICacheShowToast([NSString stringWithFormat:@"🧹 清理完成 · 已释放 %@（%lu 项）",
                               DAICacheFormatBytes(freedBytes), (unsigned long)removedFiles]);
        }];
    }
}

@end

#pragma mark - Public API

@implementation DAICacheCleaner

+ (void)runOnColdLaunchIfEnabled {
    os_unfair_lock_lock(&gCacheLock);
    if (gCacheColdLaunchConsumed) {
        os_unfair_lock_unlock(&gCacheLock);
        return;
    }
    // Consume permanently for this entire Douyin process lifetime on the very first cold launch!
    // App switch, screen lock/unlock, or network drop/reconnect will NEVER trigger again until full app restart.
    gCacheColdLaunchConsumed = YES;
    os_unfair_lock_unlock(&gCacheLock);

    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.autoCleanCacheEnabled) return;

    // Wait 8s after cold launch and run on QOS_CLASS_BACKGROUND so video decoding & scrolling I/O are 100% untouched!
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self cleanInternalSkipRecent:YES completion:^(unsigned long long freedBytes, NSUInteger removedFiles) {
            if ([DAIConfig shared].autoCleanCacheShowToast && freedBytes >= (100ULL * 1024ULL)) {
                DAICacheShowToast([NSString stringWithFormat:@"🧹 启动已自动清理缓存 %@", DAICacheFormatBytes(freedBytes)]);
            }
        }];
    });
}

+ (void)cleanNowWithCompletion:(nullable void (^)(unsigned long long freedBytes, NSUInteger removedFiles))completion {
    [self cleanInternalSkipRecent:NO completion:completion];
}

+ (void)cleanInternalSkipRecent:(BOOL)skipRecent completion:(nullable void (^)(unsigned long long freedBytes, NSUInteger removedFiles))completion {
    os_unfair_lock_lock(&gCacheLock);
    if (gCacheCleanInFlight) {
        os_unfair_lock_unlock(&gCacheLock);
        return;
    }
    gCacheCleanInFlight = YES;
    os_unfair_lock_unlock(&gCacheLock);

    dispatch_queue_t q = dispatch_get_global_queue(skipRecent ? QOS_CLASS_BACKGROUND : QOS_CLASS_UTILITY, 0);
    dispatch_async(q, ^{
        unsigned long long freed = 0;
        NSUInteger removed = 0;
        DAICachePerformSafeClean(skipRecent, &freed, &removed);

        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"MM-dd HH:mm";
        [[NSUserDefaults standardUserDefaults] setObject:[df stringFromDate:[NSDate date]] forKey:kDAICacheLastCleanTimeKey];
        [[NSUserDefaults standardUserDefaults] setObject:@(freed) forKey:kDAICacheLastFreedBytesKey];

        os_unfair_lock_lock(&gCacheLock);
        gCacheCleanInFlight = NO;
        os_unfair_lock_unlock(&gCacheLock);

        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(freed, removed);
            });
        }
    });
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.autoCleanCacheEnabled) return @"仅冷启动自动清理 1 次 · 保护登录态与私信";
    unsigned long long lastB = (unsigned long long)[[[NSUserDefaults standardUserDefaults] objectForKey:kDAICacheLastFreedBytesKey] unsignedLongLongValue];
    if (lastB > 0) {
        return [NSString stringWithFormat:@"已开启 · 上次释放 %@", DAICacheFormatBytes(lastB)];
    }
    return @"已开启 · 每次重启抖音自动静默清理";
}

+ (UIViewController *)createSettingsViewController {
    return [[DAICacheCleanerSettingsVC alloc] init];
}

@end
