#import <UIKit/UIKit.h>
#import "DAIConfig.h"
#import "DAIVideoExtractor.h"
#import "DAIFloatingButton.h"
#import "DAINoticeView.h"
#import "DAISettingsInjector.h"
#import "DAISettingsController.h"
#import "DAIJokerProfile.h"
#import "DAIPlaybackEnhance.h"
#import "DAIRecallGuard.h"
#import "DAILongPressInjector.h"
#import "DAILiveLocalGift.h"
#import "DAIConfirmGuard.h"
#import "DAIAutoSpark.h"
#import "DAIVideoMetaLabel.h"
#import "DAIMiniAppAdSkip.h"
#import "DAITopBarCleaner.h"
#import "DAICacheCleaner.h"
#import "DAIUpdateChecker.h"
#import "DAIGlassTheme.h"

%ctor {
    @autoreleasepool {
        // Phase 1 (t = 0s, < 5ms, ZERO objc_copyClassList): Only lightweight direct-class hooks needed for first video & settings!
        dispatch_async(dispatch_get_main_queue(), ^{
            [DAISettingsInjector install];
            [DAIVideoMetaLabel install];
            [DAIPlaybackEnhance install];
            [DAITopBarCleaner installIfEnabled];
            [DAIGlassTheme installIfEnabled];
            [DAILongPressInjector install];
            [DAIJokerProfile install];
            [DAIAutoSpark installIMContextCapture];
        });

        // Phase 2 (t = 1.8s, AFTER splash & first feed frame are interactive): Stagger heavy/optional modules off cold-launch critical path!
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [DAIRecallGuard installIfEnabled];
            [DAIConfirmGuard installIfNeeded];
            [DAILiveLocalGift installIfEnabled];
            [DAIMiniAppAdSkip installIfEnabled];
        });

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification * _Nonnull note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIWindow *win = [DAIVideoExtractor activeKeyWindow];
                if (!win) return;
                [DAIFloatingButton syncVisibilityWithConfig];
                [DAINoticeView showFirstLaunchNoticeIfNeededInWindow:win];
                [DAIAutoSpark checkOnAppActive];
                [DAICacheCleaner runOnColdLaunchIfEnabled];
                [DAIUpdateChecker checkOnColdLaunchIfEnabled];
            });
        }];
    }
}
