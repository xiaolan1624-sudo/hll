#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 全都能抖音助手 · 液态玻璃半透明统一视觉系统
@interface DAITheme : NSObject

+ (UIColor *)canvasBg;          // 通透深色玻璃遮罩
+ (UIColor *)cardBg;            // 半透明玻璃卡片
+ (UIColor *)cardHighlightBg;   // 卡片按下高光
+ (UIColor *)cardBorder;        // 细微玻璃亮边
+ (UIColor *)amberAccent;       // 主题琥珀橙 #F59E0B
+ (UIColor *)amberSoftBg;       // 琥珀微光底色
+ (UIColor *)amberLightText;    // 琥珀浅金文字 #FCD34D
+ (UIColor *)primaryText;       // 主文字 #F8FAFC
+ (UIColor *)secondaryText;     // 次文字 #CBD5E1
+ (UIColor *)emeraldAccent;     // 状态绿 #10B981
+ (UIColor *)coralDanger;       // 警示红 #F43F5E

+ (void)applyLiquidGlassBackdropToNavigationController:(nullable UINavigationController *)nav;
+ (void)applyAmberStyleToViewController:(UIViewController *)vc;
+ (void)applyAmberStyleToTableView:(UITableView *)tableView;
+ (void)styleCell:(UITableViewCell *)cell;
+ (UISwitch *)amberSwitchOn:(BOOL)isOn target:(id)target action:(SEL)action;
+ (nullable UIImage *)amberSymbol:(NSString *)symbolName tint:(nullable UIColor *)tint;
+ (UIView *)buildHubHeroHeaderWithWidth:(CGFloat)width versionText:(NSString *)versionText statusPills:(NSArray<NSString *> *)pills;

@end

NS_ASSUME_NONNULL_END
