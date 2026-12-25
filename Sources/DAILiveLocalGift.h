#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Live Room Local Gift Simulation (Verified against Douyin 40.6.0 IESLive runtime signatures)
/// 100% local visual rendering via IESLiveIMMessageDispatcher.addFakeMessage:, ZERO real diamond deduction!
@interface DAILiveLocalGift : NSObject

+ (void)installIfEnabled;
+ (void)ensureLiveDispatcherObserverInstalled;
+ (BOOL)isCurrentlyActive;
+ (BOOL)isWealthLevelActive;
+ (NSString *)summaryTextForCurrentConfig;
+ (NSUInteger)capturedRareGiftCount;
+ (long long)currentSessionContribution;
+ (void)resetSessionContributionAndBalance;
+ (NSString *)hookDiagnosticReport;

/// Presents the Warm Amber Charcoal "直播间本地刷礼物" control panel
+ (UIViewController *)createSettingsViewController;

@end

NS_ASSUME_NONNULL_END
