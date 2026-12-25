#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Feed Video Exact Publish Time (to the second) + IP Attribution / Location
/// Native borderless subtle gray-white typography anchored directly under the video caption
/// Zero extra network requests; built-in China Province/City/District adcode dictionary
@interface DAIVideoMetaLabel : NSObject

+ (void)install;
+ (void)refreshAllVisibleLabels;
+ (nullable id)lastRenderedAwemeModel;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)formattedMetaTextForAwemeModel:(nullable id)aweme;
+ (NSString *)currentVideoRawFieldDebugReport;
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
