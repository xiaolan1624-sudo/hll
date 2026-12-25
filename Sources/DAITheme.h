#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 · 温暖活力琥珀风视觉系统 (v4.0)
@interface DAITheme : NSObject

+ (UIColor *)canvasBg;          // 深炭底 #111217
+ (UIColor *)cardBg;            // 暖炭卡片 #1C1E26
+ (UIColor *)cardHighlightBg;   // 卡片按下态 #262936
+ (UIColor *)cardBorder;        // 细微亮边
+ (UIColor *)amberAccent;       // 虎渐渐专属琥珀橙 #F59E0B
+ (UIColor *)amberSoftBg;       // 琥珀微光底色
+ (UIColor *)amberLightText;    // 琥珀浅金文字 #FCD34D
+ (UIColor *)primaryText;       // 主文字 #F8FAFC
+ (UIColor *)secondaryText;     // 次文字 #94A3B8
+ (UIColor *)emeraldAccent;     // 状态绿 #10B981
+ (UIColor *)coralDanger;       // 警示红 #F43F5E

+ (void)applyAmberStyleToViewController:(UIViewController *)vc;
+ (void)applyAmberStyleToTableView:(UITableView *)tableView;
+ (void)styleCell:(UITableViewCell *)cell;
+ (UISwitch *)amberSwitchOn:(BOOL)isOn target:(id)target action:(SEL)action;
+ (nullable UIImage *)amberSymbol:(NSString *)symbolName tint:(nullable UIColor *)tint;
+ (UIView *)buildHubHeroHeaderWithWidth:(CGFloat)width versionText:(NSString *)versionText statusPills:(NSArray<NSString *> *)pills;

@end

NS_ASSUME_NONNULL_END
