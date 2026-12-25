#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// v1.0.4 Anti-Misclick Confirmations (Follow / Like / Collect) & Native Live Top-Right Real-Time Viewer Count
@interface DAIConfirmGuard : NSObject

+ (void)installIfNeeded;
+ (BOOL)hasAnyConfirmEnabled;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSString *)hookDiagnosticReport;

/// Called by the shared IESLiveIMMessageDispatcher observer when live messages arrive
+ (void)observeLiveDispatchedMessage:(id)msg fromDispatcher:(id)dispatcher;

/// Presents the Warm Amber Charcoal "防误触与直播人数" control panel
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
