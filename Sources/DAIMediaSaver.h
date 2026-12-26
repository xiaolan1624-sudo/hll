#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 全都能抖音助手 · 无水印解析保存模块（视频多画质 / 图集多选 / LivePhoto / 原生保存拦截 / 原声 / 头像）
@interface DAIMediaSaver : NSObject

+ (void)installNativeSaveHooks;
+ (void)presentForCurrentVideo;
+ (void)presentDetailCardForCurrentVideo;
+ (void)presentForAwemeModel:(nullable id)aweme automaticallySave:(BOOL)automaticallySave;
+ (NSString *)nativeSaveDiagnosticReport;

@end

NS_ASSUME_NONNULL_END
