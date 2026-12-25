#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 直播间增强模块（一键纯净清屏 / 屏蔽挂件福袋与购物车 / 自动最高画质原画）
@interface DAILiveEnhance : NSObject

+ (void)install;
+ (void)syncLiveUIWithConfig;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)hookDiagnosticReport;
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
