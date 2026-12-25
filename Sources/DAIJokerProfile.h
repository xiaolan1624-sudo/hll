#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
/// 开源版占位接口：完整「伪装主页」模块仅包含在官方闭源编译版中。
@interface DAIJokerProfile : NSObject
+ (void)install;
+ (void)syncWithConfig;
+ (BOOL)isCurrentlyActive;
+ (nullable NSString *)activeTargetSummary;
+ (void)restoreOriginalProfileWithToast:(BOOL)showToast;
+ (void)promptTargetInputFromViewController:(UIViewController *)presenter onActivated:(nullable void (^)(void))onActivated;
+ (void)triggerFromCurrentScreenAuthor;
+ (void)presentDisclaimerGateFromViewController:(UIViewController *)presenter onAccepted:(nullable void (^)(void))onAccepted;
@end
NS_ASSUME_NONNULL_END
