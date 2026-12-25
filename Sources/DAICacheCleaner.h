#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Cold-Launch Auto Cache Cleaner (启动自动清理缓存)
/// - Runs strictly ONCE per Douyin cold launch (process-lifetime guard; app switch / lock / network reconnect NEVER re-triggers)
/// - Cleans safe disposable tmp/ and Library/Caches/ video/image/network bloat on a background queue
/// - Strictly protects login sessions, drafts, TIMX IM chat DBs, and plugin anti-recall offline vault
@interface DAICacheCleaner : NSObject

+ (void)runOnColdLaunchIfEnabled;
+ (void)cleanNowWithCompletion:(nullable void (^)(unsigned long long freedBytes, NSUInteger removedFiles))completion;
+ (NSString *)summaryTextForCurrentConfig;
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
