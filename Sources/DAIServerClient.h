#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Muse 国内服务器客户端（统一管理：更新清单 / 作者公告弹窗 / 远程配置 / 云端主题热应用）
@interface DAIServerClient : NSObject

+ (NSString *)serverBaseURLString;

/// 冷启动后台异步检查（自动 6 小时节流，绝不阻塞主线程，无新版/空链接静默跳过）
+ (void)runColdLaunchSyncIfNeeded;

/// 手动检查更新（不受 6 小时节流限制）
+ (void)checkUpdateManuallyFromViewController:(nullable UIViewController *)presenter
                                   completion:(nullable void (^)(void))completion;

/// 手动刷新作者公告与远程配置
+ (void)fetchConfigAndShowAnnouncementIfNeeded:(BOOL)forceShow
                            fromViewController:(nullable UIViewController *)presenter;

/// 远程主题列表与一键热应用界面
+ (UIViewController *)createRemoteThemesViewController;
+ (NSString *)activeThemeSummaryText;

/// 远程 feature_flags 读取（提供本地默认值兜底）
+ (BOOL)featureFlagForKey:(NSString *)key defaultValue:(BOOL)defaultValue;

@end

NS_ASSUME_NONNULL_END
