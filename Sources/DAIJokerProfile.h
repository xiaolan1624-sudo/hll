#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
/// 全都能抖音助手 · 伪装主页与一键克隆模块（支持自定义获赞粉丝、右上角一键克隆及粘贴链接导入克隆）
@interface DAIJokerProfile : NSObject
+ (void)install;
+ (void)syncWithConfig;
+ (BOOL)isCurrentlyActive;
+ (nullable NSString *)activeTargetSummary;
+ (void)restoreOriginalProfileWithToast:(BOOL)showToast;
+ (void)promptTargetInputFromViewController:(UIViewController *)presenter onActivated:(nullable void (^)(void))onActivated;
+ (void)promptShareLinkCloneFromViewController:(UIViewController *)presenter onCloned:(nullable void (^)(void))onCloned;
+ (void)triggerFromCurrentScreenAuthor;
+ (void)presentDisclaimerGateFromViewController:(UIViewController *)presenter onAccepted:(nullable void (^)(void))onAccepted;
@end
NS_ASSUME_NONNULL_END
