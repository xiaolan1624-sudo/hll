#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DAINoticeView : UIView

/// Shows the first-launch one-time notice if not yet accepted.
+ (void)showFirstLaunchNoticeIfNeededInWindow:(UIWindow *)window;

/// Manually presents the usage notice (e.g. from About Plugin).
+ (void)showInWindow:(UIWindow *)window fromSettings:(BOOL)fromSettings onDismiss:(nullable void (^)(void))onDismiss;

@end

NS_ASSUME_NONNULL_END
