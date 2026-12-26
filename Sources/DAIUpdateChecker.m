#import "DAIUpdateChecker.h"
#import "DAIServerClient.h"

@implementation DAIUpdateChecker

+ (void)checkOnColdLaunchIfEnabled {
    [DAIServerClient runColdLaunchSyncIfNeeded];
}

+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter {
    [DAIServerClient checkUpdateManuallyFromViewController:presenter completion:nil];
}

+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter
                             completion:(nullable void (^)(void))completion {
    [DAIServerClient checkUpdateManuallyFromViewController:presenter completion:completion];
}

@end
