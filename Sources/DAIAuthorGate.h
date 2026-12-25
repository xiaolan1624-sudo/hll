#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const DAIAuthorGateDidUnlockNotification;

/// 关注作者 @TOPgghY 本地真机检测解锁门禁（绝不自动代关注、不上传任何账号信息）
@interface DAIAuthorGate : NSObject

+ (void)install;
+ (BOOL)isUnlocked;
+ (BOOL)recheckLocalFollowState;
+ (void)openAuthorProfileInDouyinFromViewController:(nullable UIViewController *)presenter;
+ (void)presentLockAlertFromViewController:(nullable UIViewController *)presenter;
+ (NSString *)diagnosticSummary;

@end

NS_ASSUME_NONNULL_END
