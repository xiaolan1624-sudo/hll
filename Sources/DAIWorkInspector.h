#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 v4.6.0 · 琥珀风作品详细数据面板（零后台 Hook · 随用随取）
/// - 一键提取当前播放作品的：昵称、抖音号、UID、secUID、高清头像（可保存）、获取时间、
///   作品ID、完整文案、发布属地、发布时间、播放量、点赞量、评论量、收藏量、分享量、下载量、
///   作品链接、作者主页链接。
/// - 支持自动通过抖音原生签名接口补全详细播放量与属地，支持顶部一键「下载原画」与「复制信息」。
@interface DAIWorkInspector : NSObject

+ (void)presentForCurrentVideo;

@end

NS_ASSUME_NONNULL_END
