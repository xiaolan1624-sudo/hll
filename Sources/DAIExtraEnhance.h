#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 轻量隐私、评论去@、评论区图片/表情包无水印保存与屏蔽官方更新模块（含真机命中日志）
@interface DAIExtraEnhance : NSObject

+ (void)install;
+ (NSString *)hookDiagnosticReport;

@end

NS_ASSUME_NONNULL_END
