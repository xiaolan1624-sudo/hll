#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Lightweight, non-intrusive plugin update checker (Netlify primary + multi-CDN GitHub mirrors fallback).
@interface DAIUpdateChecker : NSObject

/// Automatically checks once per cold launch (respects "skip this version" and user toggle, auto-retries if another modal is active).
+ (void)checkOnColdLaunchIfEnabled;

/// Manual check triggered by user in About / Settings (always shows result, even if up to date).
+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter;

/// Manual check with completion callback (called on main thread when network check finishes so UI can stop loading spinner).
+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter
                             completion:(nullable void (^)(void))completion;

@end

NS_ASSUME_NONNULL_END
