#import <UIKit/UIKit.h>
#import "DAIConfig.h"
#import "DAIAuthorGate.h"
#import "DAIVideoExtractor.h"
#import "DAIFloatingButton.h"
#import "DAINoticeView.h"
#import "DAISettingsInjector.h"
#import "DAISettingsController.h"
#import "DAIJokerProfile.h"
#import "DAIPlaybackEnhance.h"
#import "DAIRecallGuard.h"
#import "DAIMediaSaver.h"
#import "DAILongPressInjector.h"
#import "DAILiveLocalGift.h"
#import "DAILiveEnhance.h"
#import "DAIConfirmGuard.h"
#import "DAIAutoSpark.h"
#import "DAIVideoMetaLabel.h"
#import "DAIMiniAppAdSkip.h"
#import "DAITopBarCleaner.h"
#import "DAICacheCleaner.h"
#import "DAIUpdateChecker.h"
#import "DAIGlassTheme.h"
#import "DAIDiagnosticLog.h"
#import "DAIExtraEnhance.h"

%ctor {
    @autoreleasepool {
        [DAIDiagnosticLog recordEvent:@"全都能抖音助手已注入，开始轻量初始化"];

        // Phase 1 (t = 0s, < 5ms, ZERO objc_copyClassList): Only lightweight direct-class hooks needed for first video & settings!
        dispatch_async(dispatch_get_main_queue(), ^{
            [DAIAuthorGate install];
            [DAISettingsInjector install];
            [DAIVideoMetaLabel install];
            [DAIPlaybackEnhance install];
            [DAITopBarCleaner installIfEnabled];
            [DAIGlassTheme installIfEnabled];
            [DAILongPressInjector install];
            [DAIMediaSaver installNativeSaveHooks];
            [DAIJokerProfile install];
            [DAIAutoSpark installIMContextCapture];
            [DAIDiagnosticLog recordEvent:@"基础模块初始化完成"];
        });

        // Phase 2 (t = 1.8s, AFTER splash & first feed frame are interactive): Stagger heavy/optional modules off cold-launch critical path!
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [DAIRecallGuard installIfEnabled];
            [DAIConfirmGuard installIfNeeded];
            [DAILiveLocalGift installIfEnabled];
            [DAILiveEnhance install];
            [DAIMiniAppAdSkip installIfEnabled];
            [DAIExtraEnhance install];
            [DAIDiagnosticLog recordEvent:@"扩展与直播模块初始化完成"];
        });

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification * _Nonnull note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIWindow *win = [DAIVideoExtractor activeKeyWindow];
                if (!win) return;
                [DAIDiagnosticLog recordEvent:@"抖音进入前台，执行前台检查"];
                [DAIFloatingButton syncVisibilityWithConfig];
                [DAINoticeView showFirstLaunchNoticeIfNeededInWindow:win];
                [DAIAutoSpark checkOnAppActive];
                [DAICacheCleaner runOnColdLaunchIfEnabled];
                [DAIUpdateChecker checkOnColdLaunchIfEnabled];
            });
        }];
    }
}
