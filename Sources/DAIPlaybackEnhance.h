#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 · 播放与刷视频增强模块（v4.4.0 抖音 40.6.0 实证精准适配版）
/// - 自动连播下一条（接入抖音原生 iPhone AutoPlay 引擎 + 播完循环兜底）
/// - 默认播放倍速（AWEDPlayerSpeedController 精准适配 float/double ABI，不干扰长按倍速）
/// - 首页沉浸全屏（AWENormalModeTabBar 透明底栏，开关实时恢复）
/// - 防双指误触缩放清屏（AFDPinchZoomEventTracker + PureModePageCollectionView）
/// - 推荐流智能过滤（AWEHotListDataController _refreshDataSourceWithArray / _loadmoreDataSourceWithArray，跳过广告/直播/低赞）
/// - 全程零 TIMXOMessage、零全局网络 Hook、异步主队列安装（0ms 冷启动开销）
@interface DAIPlaybackEnhance : NSObject

+ (void)install;
+ (void)syncLiveUIWithConfig;
+ (void)applyPlaybackSpeedRate:(double)rate;
+ (void)handleCommentVCVisibility:(UIViewController *)vc isAppearing:(BOOL)appearing;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)hookDiagnosticReport;

@end

NS_ASSUME_NONNULL_END
