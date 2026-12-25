#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 · 长按视频面板快捷入口注入模块（v1.0.1）
/// - 在抖音长按视频弹出的底部菜单最上方（推荐 / 转发到日常 / 合拍 上方）插入一张与原生暗色风格高度融合的圆角卡片：
///   1. 获取作品数据（播放/点赞/属地/主页链接/下载原画）
///   2. 无水印保存视频 / 图集（高清视频/图集/原声/头像）
///   3. 识别当前原声音乐（免权限 Shazam 识曲）
///   4. AI 分析当前视频（直出学习笔记，关闭悬浮球也能用）
///   5. 打开虎渐渐助手（呼出琥珀控制面板）
@interface DAILongPressInjector : NSObject

+ (void)install;
+ (void)attachToPanelIfNeeded:(UIViewController *)vc;

@end

NS_ASSUME_NONNULL_END
