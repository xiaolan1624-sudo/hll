#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
/// 开源版占位接口：完整「琉璃液态主题」与「主页数据自定义」模块仅包含在官方闭源编译版中。
@interface DAIGlassTheme : NSObject
+ (void)installIfEnabled;
+ (void)refreshAllVisibleTargets;
+ (NSString *)summaryTextForCurrentConfig;
+ (UIViewController *)createSettingsViewController;
+ (UIViewController *)createCustomProfileStatsViewController;
+ (NSString *)customProfileStatsSummaryText;
@end
NS_ASSUME_NONNULL_END
