#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Customizable Home Top Bar Tab Remover (顶栏移除 · 自定义开关)
/// - Dual-layer protection: Model/Data array filtering + Real-time UI compaction (zero blank gaps)
/// - Individual switches for 经验 / 热点 / 直播 / 关注 / 同城(自动识别城市名如重庆) / 团购 / 商城 / 朋友 / 精选 / 短剧 / 探索 / 游戏 / 学习
/// - Optional red-dot / badge hiding on top bar + arbitrary custom removal keywords
/// - Always protects 「推荐」 so the home feed can never become blank
@interface DAITopBarCleaner : NSObject

+ (void)installIfEnabled;
+ (void)refreshVisibleTopBarsNow;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)diagnosticReport;
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
