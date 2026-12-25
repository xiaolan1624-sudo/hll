#import "DAIAuthorGate.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>

NSNotificationName const DAIAuthorGateDidUnlockNotification = @"DAIAuthorGateDidUnlockNotification";

static BOOL gDAIAuthorGateInstalled = NO;
static NSInteger gDAIAuthorHookHitCount = 0;
static NSString *gDAIAuthorLastCheckNote = @"等待检测";

static id DAIAGKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    SEL s = NSSelectorFromString(key);
    if (![obj respondsToSelector:s]) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DAIAGStr(id obj) {
    if ([obj isKindOfClass:[NSString class]]) return (NSString *)obj;
    if ([obj isKindOfClass:[NSNumber class]]) return [(NSNumber *)obj stringValue];
    return @"";
}

static BOOL DAIAGObjectMatchesAuthor(id userObj) {
    if (!userObj) return NO;
    NSString *uid = DAIAGStr(DAIAGKVC(userObj, @"userID") ?: DAIAGKVC(userObj, @"uid") ?: DAIAGKVC(userObj, @"userId"));
    if (uid.length > 0 && [uid isEqualToString:kDAIAuthorDouyinUID]) return YES;

    NSString *sec = DAIAGStr(DAIAGKVC(userObj, @"secUid") ?: DAIAGKVC(userObj, @"sec_uid") ?: DAIAGKVC(userObj, @"secUserID"));
    if (sec.length > 0 && [sec isEqualToString:kDAIAuthorDouyinSecUID]) return YES;

    NSString *targetHandle = kDAIAuthorDouyinHandle.lowercaseString;
    for (NSString *k in @[@"uniqueID", @"shortID", @"customID", @"displayID"]) {
        NSString *v = DAIAGStr(DAIAGKVC(userObj, k)).lowercaseString;
        if (v.length > 0 && [v isEqualToString:targetHandle]) return YES;
    }
    return NO;
}

static NSInteger DAIAGFollowStatusOfUser(id userObj) {
    if (!userObj) return -1;
    id fs = DAIAGKVC(userObj, @"followStatus");
    if ([fs respondsToSelector:@selector(integerValue)]) {
        return [fs integerValue];
    }
    id followed = DAIAGKVC(userObj, @"isFollowed");
    if ([followed respondsToSelector:@selector(boolValue)] && [followed boolValue]) {
        return 1;
    }
    return 0;
}

static void DAIAGShowUnlockedToast(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *toast = [[UILabel alloc] init];
        toast.text = [NSString stringWithFormat:@"🎉 已检测到关注 @%@，%@已解锁", kDAIAuthorDouyinHandle, [DAIConfig pluginDisplayName]];
        toast.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        toast.textColor = [UIColor whiteColor];
        toast.backgroundColor = [UIColor colorWithRed:0.06 green:0.16 blue:0.12 alpha:0.92];
        toast.textAlignment = NSTextAlignmentCenter;
        toast.numberOfLines = 2;
        toast.layer.cornerRadius = 14.0;
        toast.layer.masksToBounds = YES;
        toast.layer.borderWidth = 0.8;
        toast.layer.borderColor = [DAITheme emeraldAccent].CGColor;
        CGFloat maxW = MIN(win.bounds.size.width - 36.0, 340.0);
        CGSize sz = [toast sizeThatFits:CGSizeMake(maxW - 24.0, 56.0)];
        CGFloat w = MIN(maxW, MAX(200.0, ceil(sz.width) + 28.0));
        CGFloat h = MAX(38.0, ceil(sz.height) + 16.0);
        CGFloat y = win.safeAreaInsets.top + 50.0;
        toast.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y - 10.0, w, h);
        toast.alpha = 0.0;
        [win addSubview:toast];
        [UIView animateWithDuration:0.22 animations:^{
            toast.alpha = 1.0;
            toast.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y, w, h);
        } completion:^(__unused BOOL finished) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.2 animations:^{ toast.alpha = 0.0; } completion:^(__unused BOOL f2) { [toast removeFromSuperview]; }];
            });
        }];
    });
}

static void DAIAGMarkUnlockedWithReason(NSString *reason, BOOL showToast) {
    BOOL wasUnlocked = [DAIConfig shared].authorFollowConfirmed;
    gDAIAuthorLastCheckNote = reason ?: @"已解锁";
    if (!wasUnlocked) {
        [DAIConfig shared].authorFollowConfirmed = YES;
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"关注解锁成功：%@", gDAIAuthorLastCheckNote]];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:DAIAuthorGateDidUnlockNotification object:nil];
        });
        if (showToast) {
            DAIAGShowUnlockedToast();
        }
    }
}

static BOOL DAIAGCheckCurrentLoginIsAuthor(void) {
    for (NSString *clsName in @[@"AWEAccountManager", @"AWEUserService", @"AWEUserContextManager", @"AWEUserCenter"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        id mgr = nil;
        for (NSString *selName in @[@"sharedInstance", @"sharedManager", @"sharedService", @"defaultManager"]) {
            SEL s = NSSelectorFromString(selName);
            if ([cls respondsToSelector:s]) {
                @try { mgr = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (__unused NSException *e) {}
                if (mgr) break;
            }
        }
        if (!mgr) continue;
        for (NSString *uKey in @[@"currentUser", @"currentLoginUser", @"user", @"loginUser"]) {
            id u = DAIAGKVC(mgr, uKey);
            if (u && DAIAGObjectMatchesAuthor(u)) {
                DAIAGMarkUnlockedWithReason(@"当前登录账号即为作者本人", NO);
                return YES;
            }
        }
    }
    return NO;
}

static BOOL DAIAGInspectUserObjectForUnlock(id userObj, NSString *source, BOOL allowToast) {
    if (!userObj || [DAIConfig shared].authorFollowConfirmed) return [DAIConfig shared].authorFollowConfirmed;
    if (!DAIAGObjectMatchesAuthor(userObj)) return NO;

    // 如果是作者本人打开自己的主页，直接解锁
    id isMe = DAIAGKVC(userObj, @"isMe") ?: DAIAGKVC(userObj, @"isCurrentUser");
    if ([isMe respondsToSelector:@selector(boolValue)] && [isMe boolValue]) {
        DAIAGMarkUnlockedWithReason([NSString stringWithFormat:@"%@ 检测到作者本人", source], NO);
        return YES;
    }

    NSInteger fs = DAIAGFollowStatusOfUser(userObj);
    gDAIAuthorLastCheckNote = [NSString stringWithFormat:@"%@ 命中作者 @%@ (followStatus=%ld)", source, kDAIAuthorDouyinHandle, (long)fs];
    if (fs >= 1) {
        DAIAGMarkUnlockedWithReason(gDAIAuthorLastCheckNote, allowToast);
        return YES;
    }
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"关注解锁探测：%@（尚未关注）", gDAIAuthorLastCheckNote]];
    return NO;
}

#pragma mark - Runtime Observation Hooks

static void DAIAG_Hook_UserSetFollowStatus(id self, SEL _cmd, NSInteger status) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, NSInteger))orig)(self, _cmd, status);
    if (status >= 1 && ![DAIConfig shared].authorFollowConfirmed) {
        if (DAIAGObjectMatchesAuthor(self)) {
            DAIAGMarkUnlockedWithReason([NSString stringWithFormat:@"setFollowStatus:%ld 实时监听命中", (long)status], YES);
        }
    }
}

static NSInteger DAIAG_Hook_UserFollowStatus(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    NSInteger status = orig ? ((NSInteger (*)(id, SEL))orig)(self, _cmd) : 0;
    if (status >= 1 && ![DAIConfig shared].authorFollowConfirmed) {
        if (DAIAGObjectMatchesAuthor(self)) {
            DAIAGMarkUnlockedWithReason([NSString stringWithFormat:@"followStatus=%ld 被动读取命中", (long)status], YES);
        }
    }
    return status;
}

static void DAIAG_InspectProfileVC(id vc, NSString *tag) {
    if (!vc || [DAIConfig shared].authorFollowConfirmed) return;
    for (NSString *k in @[@"user", @"userModel", @"targetUser", @"profileUser", @"author"]) {
        id u = DAIAGKVC(vc, k);
        if (u && DAIAGInspectUserObjectForUnlock(u, tag, YES)) return;
    }
    for (NSString *k in @[@"context", @"headerContext", @"viewModel", @"dataController"]) {
        id holder = DAIAGKVC(vc, k);
        if (!holder) continue;
        for (NSString *uk in @[@"user", @"userModel", @"targetUser", @"author"]) {
            id u = DAIAGKVC(holder, uk);
            if (u && DAIAGInspectUserObjectForUnlock(u, tag, YES)) return;
        }
    }
}

static void DAIAG_Hook_ProfileVCViewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    if ([DAIConfig shared].authorFollowConfirmed) return;
    NSString *clsName = NSStringFromClass([self class]);
    DAIAG_InspectProfileVC(self, clsName);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DAIAG_InspectProfileVC(self, clsName);
    });
}

@implementation DAIAuthorGate

+ (void)install {
    if (gDAIAuthorGateInstalled) return;
    gDAIAuthorGateInstalled = YES;

    NSInteger hits = 0;
    Class userCls = NSClassFromString(@"AWEUserModel");
    if (userCls) {
        if (DAISafeSwizzleAllowInherited(userCls, NSSelectorFromString(@"setFollowStatus:"), NO, 'v', "q", (IMP)DAIAG_Hook_UserSetFollowStatus)) hits++;
        if (DAISafeSwizzleAllowInherited(userCls, NSSelectorFromString(@"followStatus"), NO, 'q', "", (IMP)DAIAG_Hook_UserFollowStatus)) hits++;
    }
    for (NSString *vcName in @[@"AWEUserHomeViewControllerV2", @"AWEUserProfileViewController", @"AWEProfileHeaderContainerViewController"]) {
        Class cls = NSClassFromString(vcName);
        if (!cls) continue;
        if (DAISafeSwizzleAllowInherited(cls, @selector(viewDidAppear:), NO, 'v', "B", (IMP)DAIAG_Hook_ProfileVCViewDidAppear)) hits++;
    }
    gDAIAuthorHookHitCount = hits;
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"关注解锁门禁挂载完成（命中 %ld 项，当前状态=%@）",
                                   (long)hits, [DAIConfig shared].authorFollowConfirmed ? @"已解锁" : @"未解锁"]];

    // 延迟检查是否为作者本人登录
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![DAIConfig shared].authorFollowConfirmed) {
            DAIAGCheckCurrentLoginIsAuthor();
        }
    });
}

+ (BOOL)isUnlocked {
    if ([DAIConfig shared].authorFollowConfirmed) return YES;
    return DAIAGCheckCurrentLoginIsAuthor();
}

+ (BOOL)recheckLocalFollowState {
    if ([self isUnlocked]) return YES;

    // 扫描当前窗口可见控制器链，检查是否停留在已关注的作者主页
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    NSMutableArray<UIViewController *> *queue = [NSMutableArray array];
    if (top) [queue addObject:top];
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    if (win.rootViewController) [queue addObject:win.rootViewController];

    NSMutableSet *visited = [NSMutableSet set];
    NSUInteger idx = 0;
    while (idx < queue.count && idx < 40) {
        UIViewController *vc = queue[idx++];
        NSValue *ptr = [NSValue valueWithNonretainedObject:vc];
        if ([visited containsObject:ptr]) continue;
        [visited addObject:ptr];

        DAIAG_InspectProfileVC(vc, NSStringFromClass([vc class]));
        if ([DAIConfig shared].authorFollowConfirmed) return YES;

        for (UIViewController *child in vc.childViewControllers) {
            [queue addObject:child];
        }
        if (vc.presentedViewController) [queue addObject:vc.presentedViewController];
        if (vc.presentingViewController) [queue addObject:vc.presentingViewController];
    }
    return [DAIConfig shared].authorFollowConfirmed;
}

+ (void)openAuthorProfileInDouyinFromViewController:(nullable UIViewController *)presenter {
    [UIPasteboard generalPasteboard].string = kDAIAuthorDouyinHandle;

    NSString *schemeWithSec = [NSString stringWithFormat:@"snssdk1128://user/profile/%@?sec_uid=%@",
                               kDAIAuthorDouyinUID, kDAIAuthorDouyinSecUID];
    NSString *schemeSimple = [NSString stringWithFormat:@"snssdk1128://user/profile/%@", kDAIAuthorDouyinUID];

    void (^doOpen)(void) = ^{
        // 优先尝试抖音内置路由 AWERouter 直接站内跳转作者主页
        Class routerCls = NSClassFromString(@"AWERouter");
        if (routerCls) {
            SEL sTransfer = NSSelectorFromString(@"transferToURLString:");
            if ([routerCls respondsToSelector:sTransfer]) {
                @try {
                    BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(routerCls, sTransfer, schemeWithSec);
                    if (ok) {
                        [DAIDiagnosticLog recordEvent:@"关注解锁：已通过 AWERouter 跳转作者主页"];
                        return;
                    }
                } @catch (__unused NSException *e) {}
            }
        }

        NSURL *u1 = [NSURL URLWithString:schemeWithSec];
        NSURL *u2 = [NSURL URLWithString:schemeSimple];
        NSURL *u3 = [NSURL URLWithString:kDAIAuthorShareURL];
        if (u1 && [[UIApplication sharedApplication] canOpenURL:u1]) {
            [[UIApplication sharedApplication] openURL:u1 options:@{} completionHandler:nil];
        } else if (u2 && [[UIApplication sharedApplication] canOpenURL:u2]) {
            [[UIApplication sharedApplication] openURL:u2 options:@{} completionHandler:nil];
        } else if (u3) {
            [[UIApplication sharedApplication] openURL:u3 options:@{} completionHandler:nil];
        }
    };

    if (presenter && presenter.presentingViewController) {
        [presenter dismissViewControllerAnimated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), doOpen);
        }];
    } else {
        doOpen();
    }
}

+ (void)presentLockAlertFromViewController:(nullable UIViewController *)presenter {
    UIViewController *host = presenter ?: [DAIVideoExtractor topMostViewController];
    if (!host) return;
    NSString *msg = [NSString stringWithFormat:@"需先关注作者抖音（@%@）方可解锁使用「%@」。\n\n点击下方按钮跳转作者主页点关注后，插件将自动检测并永久解锁（抖音号已同步复制到剪贴板）。",
                     kDAIAuthorDouyinHandle, [DAIConfig pluginDisplayName]];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"关注作者解锁插件"
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"前往 @TOPgghY 主页关注" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self openAuthorProfileInDouyinFromViewController:host];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"我已关注，重新检测" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        if ([self recheckLocalFollowState]) {
            DAIAGShowUnlockedToast();
        } else {
            UIAlertController *tip = [UIAlertController alertControllerWithTitle:@"暂未检测到关注状态"
                                                                         message:@"请先点击「前往 @TOPgghY 主页关注」，打开作者主页并点关注（若之前已关注，打开一次作者主页即可自动识别解锁）。"
                                                                  preferredStyle:UIAlertControllerStyleAlert];
            [tip addAction:[UIAlertAction actionWithTitle:@"去作者主页" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a2) {
                [self openAuthorProfileInDouyinFromViewController:host];
            }]];
            [tip addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:tip animated:YES completion:nil];
        }
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"暂不解锁" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:al animated:YES completion:nil];
}

+ (NSString *)diagnosticSummary {
    return [NSString stringWithFormat:@"状态=%@ · 挂载命中=%ld · 最近检测=%@",
            [DAIConfig shared].authorFollowConfirmed ? @"已解锁" : @"未解锁",
            (long)gDAIAuthorHookHitCount,
            gDAIAuthorLastCheckNote ?: @"无"];
}

@end
