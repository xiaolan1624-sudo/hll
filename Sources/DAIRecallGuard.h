#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 · 私信防撤回与琥珀档案库（v4.5.0 40.6.0 实证零误伤版）
/// 核心铁律：
/// 1. 绝不跳过或篡改正常消息的 applyAttributesFromModel: / applyAttributesFromModelV2:，彻底杜绝「请升级到最新版查看」；
/// 2. 仅在开关开启、消息真正触发撤回（setRecalled:YES 或 Recall Content Hided）且已缓存原始 NSDictionary 内容时介入保留；
/// 3. 自动归档最多 100 条被撤回私信到琥珀档案库（支持点击复制、单条左滑删除、一键清空）；
/// 4. 在聊天列表已防撤回的消息气泡右上角贴一枚精致琥珀「已防撤回」胶囊徽章；
/// 5. 全程异步主队列挂载（0ms 冷启动），内置 40.6.0 挂载自检报告。
@interface DAIRecallGuard : NSObject

+ (void)installIfEnabled;
+ (NSUInteger)archivedRecallCount;
+ (void)presentRecallArchiveFromViewController:(UIViewController *)vc;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)hookDiagnosticReport;

@end

NS_ASSUME_NONNULL_END
