#import "DAIDiagnosticLog.h"
#import "DAIConfig.h"
#import "DAIAuthorGate.h"
#import "DAIGlassTheme.h"
#import "DAIPlaybackEnhance.h"
#import "DAIRecallGuard.h"
#import "DAIMediaSaver.h"
#import "DAIExtraEnhance.h"
#import "DAILiveEnhance.h"
#import <objc/runtime.h>
#import <os/lock.h>
#import <time.h>
#import <string.h>

static NSString * const kDAIDiagnosticLogDefaultsKey = @"DAI.copyableDiagnosticLog.v1";
static const NSUInteger kDAIDiagnosticLogMaximumEntries = 300;

static os_unfair_lock gDAIDiagLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *gDAIDiagEntries = nil;
static BOOL gDAIDiagLoadedFromDefaults = NO;
static BOOL gDAIDiagFlushScheduled = NO;
static uint64_t gDAIDiagClearGeneration = 0;

static NSString *DAIDiagLocalLogPath(void) {
    NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng/Logs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    return [root stringByAppendingPathComponent:@"runtime.log"];
}

static dispatch_queue_t DAIDiagPersistQueue(void) {
    static dispatch_queue_t queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        queue = dispatch_queue_create("com.quandouneng.dai.diaglog", attr);
    });
    return queue;
}

static NSString *DAIDiagFormatTimestamp(void) {
    time_t now = time(NULL);
    struct tm tmBuf;
    if (localtime_r(&now, &tmBuf) == NULL) {
        return @"00-00 00:00:00";
    }
    char buf[32];
    snprintf(buf, sizeof(buf), "%02d-%02d %02d:%02d:%02d",
             tmBuf.tm_mon + 1, tmBuf.tm_mday,
             tmBuf.tm_hour, tmBuf.tm_min, tmBuf.tm_sec);
    return [NSString stringWithUTF8String:buf] ?: @"00-00 00:00:00";
}

static void DAIDiagTrimEntriesLocked(void) {
    if (gDAIDiagEntries.count > kDAIDiagnosticLogMaximumEntries) {
        NSRange overflow = NSMakeRange(0, gDAIDiagEntries.count - kDAIDiagnosticLogMaximumEntries);
        [gDAIDiagEntries removeObjectsInRange:overflow];
    }
}

static void DAIDiagMergePersistedIfNeeded(void) {
    os_unfair_lock_lock(&gDAIDiagLock);
    BOOL alreadyLoaded = gDAIDiagLoadedFromDefaults;
    uint64_t gen = gDAIDiagClearGeneration;
    os_unfair_lock_unlock(&gDAIDiagLock);
    if (alreadyLoaded) return;

    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kDAIDiagnosticLogDefaultsKey];
    NSMutableArray<NSString *> *validSaved = [NSMutableArray array];
    if ([saved isKindOfClass:[NSArray class]]) {
        for (id item in saved) {
            if ([item isKindOfClass:[NSString class]]) {
                [validSaved addObject:item];
            }
        }
    }

    os_unfair_lock_lock(&gDAIDiagLock);
    if (!gDAIDiagLoadedFromDefaults && gDAIDiagClearGeneration == gen) {
        if (!gDAIDiagEntries) {
            gDAIDiagEntries = [NSMutableArray array];
        }
        if (validSaved.count > 0) {
            [validSaved addObjectsFromArray:gDAIDiagEntries];
            gDAIDiagEntries = validSaved;
            DAIDiagTrimEntriesLocked();
        }
        gDAIDiagLoadedFromDefaults = YES;
    }
    os_unfair_lock_unlock(&gDAIDiagLock);
}

static void DAIDiagScheduleFlushLocked(void) {
    if (gDAIDiagFlushScheduled) return;
    gDAIDiagFlushScheduled = YES;
    uint64_t scheduledGen = gDAIDiagClearGeneration;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), DAIDiagPersistQueue(), ^{
        DAIDiagMergePersistedIfNeeded();

        NSArray<NSString *> *snapshot = nil;
        os_unfair_lock_lock(&gDAIDiagLock);
        gDAIDiagFlushScheduled = NO;
        if (gDAIDiagClearGeneration == scheduledGen) {
            snapshot = [gDAIDiagEntries copy];
        }
        os_unfair_lock_unlock(&gDAIDiagLock);

        if (snapshot) {
            [[NSUserDefaults standardUserDefaults] setObject:snapshot forKey:kDAIDiagnosticLogDefaultsKey];
            NSString *text = [[snapshot componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
            [text writeToFile:DAIDiagLocalLogPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    });
}

#pragma mark - Douyin 41.6.0 Targeted Class Probe (For Fast Real-Device Calibration)

static NSString *DAIDiagSampleMethods(Class cls, NSArray<NSString *> *keywords, NSUInteger maxCount) {
    if (!cls) return @"";
    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    if (!methods) return @"";
    NSMutableArray<NSString *> *picked = [NSMutableArray array];
    for (unsigned int i = 0; i < mCount && picked.count < maxCount; i++) {
        const char *sn = sel_getName(method_getName(methods[i]));
        if (!sn) continue;
        NSString *s = [NSString stringWithUTF8String:sn];
        if (!s) continue;
        NSString *low = s.lowercaseString;
        BOOL match = (keywords.count == 0);
        for (NSString *kw in keywords) {
            if ([low containsString:kw]) { match = YES; break; }
        }
        if (match) {
            const char *enc = method_getTypeEncoding(methods[i]);
            [picked addObject:[NSString stringWithFormat:@"%@ [%s]", s, enc ?: "?"]];
        }
    }
    free(methods);
    return [picked componentsJoinedByString:@", "];
}

static NSString *DAIDiagProbe4160RuntimeClasses(void) {
    unsigned int total = 0;
    Class *all = objc_copyClassList(&total);
    if (!all || total == 0) return @"（运行时类扫描失败）";

    NSMutableArray<NSString *> *imPrivacy = [NSMutableArray array];
    NSMutableArray<NSString *> *updateCls = [NSMutableArray array];
    NSMutableArray<NSString *> *downloadCls = [NSMutableArray array];
    NSMutableArray<NSString *> *commentMedia = [NSMutableArray array];
    NSMutableArray<NSString *> *liveEnhance = [NSMutableArray array];

    for (unsigned int i = 0; i < total; i++) {
        const char *cn = class_getName(all[i]);
        if (!cn) continue;
        BOOL isAWE = (strncmp(cn, "AWE", 3) == 0 || strncmp(cn, "TIM", 3) == 0 || strncmp(cn, "BD", 2) == 0);
        BOOL isLive = (strncmp(cn, "IESLive", 7) == 0 || strncmp(cn, "HTSLive", 7) == 0);
        if (!isAWE && !isLive) continue;

        if (imPrivacy.count < 8 && (strstr(cn, "Typing") || strstr(cn, "ReadReceipt") || strcmp(cn, "TIMXOConversation") == 0 || strcmp(cn, "AWEIMConversation") == 0)) {
            NSString *ms = DAIDiagSampleMethods(all[i], @[@"read", @"typing", @"mark"], 3);
            [imPrivacy addObject:[NSString stringWithFormat:@"• %s%@", cn, ms.length > 0 ? [NSString stringWithFormat:@" -> %@", ms] : @""]];
        }
        if (updateCls.count < 8 && (strstr(cn, "VersionUpdate") || strstr(cn, "AppUpgrade") || strstr(cn, "UpdateAlert") || strstr(cn, "UpgradeManager"))) {
            NSString *ms = DAIDiagSampleMethods(all[i], @[@"update", @"upgrade", @"version", @"alert", @"show"], 3);
            [updateCls addObject:[NSString stringWithFormat:@"• %s%@", cn, ms.length > 0 ? [NSString stringWithFormat:@" -> %@", ms] : @""]];
        }
        if (downloadCls.count < 8 && (strstr(cn, "DownloadChannel") || strstr(cn, "DownloadViewModel") || strstr(cn, "AwemeDownload") || strstr(cn, "MediaDownload"))) {
            NSString *ms = DAIDiagSampleMethods(all[i], @[@"share", @"download", @"action", @"click", @"save"], 3);
            [downloadCls addObject:[NSString stringWithFormat:@"• %s%@", cn, ms.length > 0 ? [NSString stringWithFormat:@" -> %@", ms] : @""]];
        }
        if (commentMedia.count < 8 && strstr(cn, "Comment") && (strstr(cn, "Image") || strstr(cn, "Photo") || strstr(cn, "Sticker") || strstr(cn, "Preview"))) {
            [commentMedia addObject:[NSString stringWithFormat:@"• %s", cn]];
        }
        if (isLive && liveEnhance.count < 10 && (strstr(cn, "ClearScreen") || strstr(cn, "Pendent") || strstr(cn, "ShortTouch") || strstr(cn, "Resolution") || strstr(cn, "StreamPlayer"))) {
            NSString *ms = DAIDiagSampleMethods(all[i], @[@"clear", @"quality", @"resolution", @"hide", @"show"], 2);
            [liveEnhance addObject:[NSString stringWithFormat:@"• %s%@", cn, ms.length > 0 ? [NSString stringWithFormat:@" -> %@", ms] : @""]];
        }
    }
    free(all);

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"[1.私信已读/输入状态类]\n%@\n", imPrivacy.count ? [imPrivacy componentsJoinedByString:@"\n"] : @"（未命中）"];
    [out appendFormat:@"[2.官方更新弹窗类]\n%@\n", updateCls.count ? [updateCls componentsJoinedByString:@"\n"] : @"（未命中）"];
    [out appendFormat:@"[3.原生保存/下载通道类]\n%@\n", downloadCls.count ? [downloadCls componentsJoinedByString:@"\n"] : @"（未命中）"];
    [out appendFormat:@"[4.评论图片/表情包预览类]\n%@\n", commentMedia.count ? [commentMedia componentsJoinedByString:@"\n"] : @"（未命中）"];
    [out appendFormat:@"[5.直播间清屏/挂件/画质类]\n%@\n", liveEnhance.count ? [liveEnhance componentsJoinedByString:@"\n"] : @"（未命中）"];
    return out;
}

@implementation DAIDiagnosticLog

+ (void)recordEvent:(NSString *)event {
    if (![event isKindOfClass:[NSString class]] || event.length == 0) return;

    NSString *line = [NSString stringWithFormat:@"[%@] %@", DAIDiagFormatTimestamp(), event];

    os_unfair_lock_lock(&gDAIDiagLock);
    if (!gDAIDiagEntries) {
        gDAIDiagEntries = [NSMutableArray array];
    }
    [gDAIDiagEntries addObject:line];
    DAIDiagTrimEntriesLocked();
    DAIDiagScheduleFlushLocked();
    os_unfair_lock_unlock(&gDAIDiagLock);
}

+ (NSString *)copyableReport {
    DAIDiagMergePersistedIfNeeded();

    NSArray<NSString *> *entries = nil;
    os_unfair_lock_lock(&gDAIDiagLock);
    entries = [gDAIDiagEntries copy] ?: @[];
    os_unfair_lock_unlock(&gDAIDiagLock);

    NSBundle *bundle = [NSBundle mainBundle];
    NSString *appVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"未知";
    NSString *osVersion = [NSProcessInfo processInfo].operatingSystemVersionString ?: @"未知";

    NSMutableString *report = [NSMutableString string];
    [report appendFormat:@"%@ · 可复制真机运行与命中日志\n", [DAIConfig pluginDisplayName]];
    [report appendFormat:@"插件版本：%@\n", [DAIConfig pluginVersion]];
    [report appendFormat:@"构建时间：%@\n", [DAIConfig buildTimeString]];
    [report appendFormat:@"抖音版本：%@\n", appVersion];
    [report appendFormat:@"系统版本：%@\n", osVersion];
    [report appendFormat:@"关注解锁：%@\n", [DAIAuthorGate diagnosticSummary]];
    [report appendFormat:@"底栏探测：%@\n", [DAIGlassTheme bottomBarDiagnosticSnapshot]];
    [report appendString:@"日志范围：插件启动、Hook 挂载命中与类探测；不含账号、消息正文、媒体内容或 API Key。\n\n"];

    [report appendString:@"=== 1. 隐私 / 评论图保存 / 屏蔽更新 命中日志 ===\n"];
    [report appendFormat:@"%@\n\n", [DAIExtraEnhance hookDiagnosticReport] ?: @"无"];

    [report appendString:@"=== 2. 抖音原生保存无水印拦截 命中日志 ===\n"];
    [report appendFormat:@"%@\n\n", [DAIMediaSaver nativeSaveDiagnosticReport] ?: @"无"];

    [report appendString:@"=== 3. 直播间增强 命中日志 ===\n"];
    [report appendFormat:@"%@\n\n", [DAILiveEnhance hookDiagnosticReport] ?: @"无"];

    [report appendString:@"=== 4. 播放增强 挂载自检 ===\n"];
    [report appendFormat:@"%@\n\n", [DAIPlaybackEnhance hookDiagnosticReport] ?: @"无"];

    [report appendString:@"=== 5. 消息防撤回 挂载自检 ===\n"];
    [report appendFormat:@"%@\n\n", [DAIRecallGuard hookDiagnosticReport] ?: @"无"];

    [report appendString:@"=== 6. 当前抖音运行时专项类探测 ===\n"];
    [report appendFormat:@"%@\n", DAIDiagProbe4160RuntimeClasses()];

    if (entries.count == 0) {
        [report appendString:@"（暂无时间线记录）\n"];
    } else {
        [report appendFormat:@"最近 %lu 条运行记录：\n", (unsigned long)entries.count];
        for (NSString *entry in entries) {
            [report appendFormat:@"%@\n", entry];
        }
    }
    return report;
}

+ (void)clear {
    os_unfair_lock_lock(&gDAIDiagLock);
    gDAIDiagClearGeneration++;
    gDAIDiagLoadedFromDefaults = YES;
    gDAIDiagFlushScheduled = NO;
    [gDAIDiagEntries removeAllObjects];
    os_unfair_lock_unlock(&gDAIDiagLock);

    dispatch_async(DAIDiagPersistQueue(), ^{
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIDiagnosticLogDefaultsKey];
        [[NSFileManager defaultManager] removeItemAtPath:DAIDiagLocalLogPath() error:nil];
    });
}

@end
