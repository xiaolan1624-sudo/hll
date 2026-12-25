#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Auto Spark (自动续火花) — Douyin 40.6.0
/// - Detects current login UID automatically
/// - Scans mutual friends (互关好友) and lets user pick targets + Test Send button
/// - Sends once per day within user-chosen allowed time window (strictly skipped outside window)
/// - Strictly sequential non-overlapping top toast banner queue for check & per-friend send notifications
@interface DAIAutoSpark : NSObject

+ (void)installIMContextCapture;
+ (void)checkOnAppActive;
+ (void)checkAndSendNowForce:(BOOL)forceCheck;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)diagnosticReport;
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
