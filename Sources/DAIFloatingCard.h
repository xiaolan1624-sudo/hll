#import <UIKit/UIKit.h>
#import "DAIApiClient.h"
#import "DAIVideoExtractor.h"

NS_ASSUME_NONNULL_BEGIN

@interface DAIFloatingCard : UIView

@property (nonatomic, strong, nullable) DAIVideoContext *currentVideoContext;
@property (nonatomic, copy, nullable) void (^onRetryTapped)(void);
@property (nonatomic, copy, nullable) void (^onSettingsTapped)(void);
@property (nonatomic, copy, nullable) void (^onHistoryTapped)(void);
@property (nonatomic, copy, nullable) void (^onClosed)(void);

+ (instancetype)showInWindow:(UIWindow *)window;
- (void)showLoadingWithStatus:(NSString *)status;
- (void)showResult:(DAIAnalysisResult *)result;
- (void)showPlainText:(NSString *)text title:(NSString *)title;
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
