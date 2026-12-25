#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Douyin 40.6.0 Mini-Program Rewarded Video Ad Skipper (Zero CydiaSubstrate, pure ObjC Runtime)
@interface DAIMiniAppAdSkip : NSObject

/// Install runtime hooks ONLY when user enabled the feature (0 hooks when disabled).
+ (void)installIfEnabled;

/// Called lazily from UIViewController viewDidAppear: to catch dynamically loaded BDP/BDAR ad bundles.
+ (void)handleViewControllerDidAppear:(UIViewController *)vc;

/// Summary line for main settings hub.
+ (NSString *)summaryTextForCurrentConfig;

/// Runtime self-check report (discovered classes, hooked selectors, recent skip traces).
+ (NSString *)diagnosticReport;

/// Dedicated Warm Amber Charcoal settings controller.
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
