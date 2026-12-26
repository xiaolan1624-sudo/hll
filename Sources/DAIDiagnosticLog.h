#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 本地隐私安全运行日志：仅记录固定模块事件与 Hook 挂载结果，不记录账号、消息正文、媒体或 API Key。
@interface DAIDiagnosticLog : NSObject

+ (void)recordEvent:(NSString *)event;
+ (NSString *)copyableReport;
+ (void)runFullDouyinHookInterfaceScanWithCompletion:(void (^)(NSString *report, NSString * _Nullable savedFilePath))completion;
+ (void)clear;

@end

NS_ASSUME_NONNULL_END
