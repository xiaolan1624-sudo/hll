#import "DAIMiniAppAdSkip.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

#pragma mark - Runtime State

static os_unfair_lock gMiniAdLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<NSString *> *gMiniAdHookedKeys = nil;
static NSMutableArray<NSString *> *gMiniAdDiscoveredClasses = nil;
static NSMutableArray<NSString *> *gMiniAdTraces = nil;
static BOOL gMiniAdInitialScanDone = NO;
static NSTimeInterval gMiniAdLastRescanTime = 0;

static const char kDAIAssocMiniAdTriggeredKey = 0;
static const char kDAIAssocMiniAdEffectiveFiredKey = 0;

static void DAIMiniAdInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gMiniAdHookedKeys = [NSMutableSet set];
        gMiniAdDiscoveredClasses = [NSMutableArray array];
        gMiniAdTraces = [NSMutableArray array];
    });
}

static void DAIMiniAdTrace(NSString *line) {
    if (line.length == 0) return;
    DAIMiniAdInitOnce();
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *entry = [NSString stringWithFormat:@"[%@] %@", [df stringFromDate:[NSDate date]], line];
    os_unfair_lock_lock(&gMiniAdLock);
    [gMiniAdTraces insertObject:entry atIndex:0];
    while (gMiniAdTraces.count > 16) [gMiniAdTraces removeLastObject];
    os_unfair_lock_unlock(&gMiniAdLock);
}

static id DAIMiniAdKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static void DAIMiniAdSafeSet(id obj, NSString *key, id value) {
    if (!obj || key.length == 0 || !value) return;
    NSString *setter = [NSString stringWithFormat:@"set%@%@:", [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
    if (![obj respondsToSelector:NSSelectorFromString(setter)]) return;
    @try { [obj setValue:value forKey:key]; } @catch (NSException *e) {}
}

static void DAIMiniAdShowToastIfNeeded(NSString *text) {
    if (![DAIConfig shared].miniAppAdSkipShowToast || text.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = text;
        lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme primaryText];
        lbl.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.13 alpha:0.93];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.layer.cornerRadius = 14.0;
        lbl.layer.borderWidth = 0.9;
        lbl.layer.borderColor = [[DAITheme emeraldAccent] colorWithAlphaComponent:0.65].CGColor;
        lbl.clipsToBounds = YES;
        CGSize sz = [lbl sizeThatFits:CGSizeMake(win.bounds.size.width - 60.0, 44.0)];
        CGFloat w = MAX(140.0, MIN(win.bounds.size.width - 44.0, sz.width + 26.0));
        CGFloat h = MAX(34.0, sz.height + 14.0);
        lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), MAX(24.0, win.safeAreaInsets.top) + 10.0, w, h);
        lbl.alpha = 0.0;
        [win addSubview:lbl];
        [UIView animateWithDuration:0.20 animations:^{ lbl.alpha = 1.0; } completion:^(BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.22 animations:^{ lbl.alpha = 0.0; } completion:^(BOOL f2) {
                    [lbl removeFromSuperview];
                }];
            });
        }];
    });
}

#pragma mark - Core Skip & Effective Reward Engine

static void DAIMiniAdApplyRewardFlags(id obj) {
    if (!obj) return;
    DAIMiniAdSafeSet(obj, @"sendReward", @YES);
    DAIMiniAdSafeSet(obj, @"sendFirstReward", @YES);
    DAIMiniAdSafeSet(obj, @"rewardOneMore", @NO);
    DAIMiniAdSafeSet(obj, @"isEffective", @YES);
    DAIMiniAdSafeSet(obj, @"hasRewarded", @YES);
    DAIMiniAdSafeSet(obj, @"disableHostSendReward", @NO);
}

static id DAIMiniAdResolveController(id primary, id secondary) {
    for (id cand in @[primary ?: [NSNull null], secondary ?: [NSNull null]]) {
        if (cand == [NSNull null]) continue;
        for (NSString *k in @[@"videoAdViewController", @"adRewardedVideoController", @"rewardVideoController", @"videoAd"]) {
            id v = DAIMiniAdKVC(cand, k);
            if (v) return v;
        }
        if ([cand isKindOfClass:[UIViewController class]]) return cand;
    }
    return secondary ?: primary;
}

static BOOL DAIMiniAdFireEffectiveCallbacks(id delegateObj, id videoAd) {
    id target = delegateObj;
    if (!target) return NO;
    id anchor = videoAd ?: delegateObj;
    // 用 2.5 秒短冷却替代永久标记，解决小程序复用同一广告对象时第 2、3 次广告不再触发秒过的问题
    NSNumber *lastFiredTs = objc_getAssociatedObject(anchor, &kDAIAssocMiniAdEffectiveFiredKey);
    CFAbsoluteTime nowTs = CFAbsoluteTimeGetCurrent();
    if ([lastFiredTs isKindOfClass:[NSNumber class]] && (nowTs - lastFiredTs.doubleValue) < 2.5) {
        return YES;
    }
    objc_setAssociatedObject(anchor, &kDAIAssocMiniAdEffectiveFiredKey, @(nowTs), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    DAIMiniAdApplyRewardFlags(delegateObj);
    DAIMiniAdApplyRewardFlags(videoAd);

    BOOL fired = NO;

    // 1. Report watched full duration to period observer if supported
    SEL sPeriod = NSSelectorFromString(@"videoPlayPeriodObserver:duration:");
    Method mp = class_getInstanceMethod([target class], sPeriod);
    if (mp && method_getNumberOfArguments(mp) == 4) {
        char a2[16] = {0}, a3[16] = {0};
        method_getArgumentType(mp, 2, a2, sizeof(a2));
        method_getArgumentType(mp, 3, a3, sizeof(a3));
        @try {
            if (a2[0] == 'd' && a3[0] == 'd') {
                ((void (*)(id, SEL, double, double))objc_msgSend)(target, sPeriod, 35.0, 35.0);
                fired = YES;
            } else if ((a2[0] == 'q' || a2[0] == 'Q') && (a3[0] == 'q' || a3[0] == 'Q')) {
                ((void (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)(target, sPeriod, 35, 35);
                fired = YES;
            }
        } @catch (NSException *e) {}
    }

    // 2. Fire standard Douyin/BDAR/BDP reward-effective callbacks
    id adArg = videoAd ?: DAIMiniAdResolveController(delegateObj, nil);
    for (NSString *sn in @[@"videoAdBecomeEffective:", @"luckyRewardedVideoAdBecomeEffective:"]) {
        SEL s = NSSelectorFromString(sn);
        Method m = class_getInstanceMethod([target class], s);
        if (m && method_getNumberOfArguments(m) == 3) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(target, s, adArg);
                fired = YES;
            } @catch (NSException *e) {}
        }
    }
    {
        SEL s2 = NSSelectorFromString(@"luckyRewardedVideoAdBecomeEffective:callback:");
        Method m2 = class_getInstanceMethod([target class], s2);
        if (m2 && method_getNumberOfArguments(m2) == 4) {
            @try {
                void (^emptyCb)(id) = ^(id r) {};
                ((void (*)(id, SEL, id, id))objc_msgSend)(target, s2, adArg, emptyCb);
                fired = YES;
            } @catch (NSException *e) {}
        }
    }
    {
        SEL s3 = NSSelectorFromString(@"luckyRewardedVideoAdBecomeEffective:extraParams:callback:");
        Method m3 = class_getInstanceMethod([target class], s3);
        if (m3 && method_getNumberOfArguments(m3) == 5) {
            @try {
                void (^emptyCb)(id) = ^(id r) {};
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(target, s3, adArg, @{}, emptyCb);
                fired = YES;
            } @catch (NSException *e) {}
        }
    }

    return fired;
}

static void DAIMiniAdCloseAdCleanly(id delegateObj, id videoAd) {
    id ctrl = DAIMiniAdResolveController(delegateObj, videoAd);
    BOOL closed = NO;

    // 1. Prefer native -close on controller or ad object
    for (id obj in @[ctrl ?: [NSNull null], videoAd ?: [NSNull null], delegateObj ?: [NSNull null]]) {
        if (obj == [NSNull null]) continue;
        SEL sClose = NSSelectorFromString(@"close");
        Method m = class_getInstanceMethod([obj class], sClose);
        if (m && method_getNumberOfArguments(m) == 2) {
            char ret[16] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            if (ret[0] == 'v') {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(obj, sClose);
                    closed = YES;
                    break;
                } @catch (NSException *e) {}
            }
        }
    }

    // 2. Fallback: dismiss presented ad ViewController if still on screen
    if (!closed && [ctrl isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)ctrl;
        if (vc.presentingViewController) {
            @try {
                [vc dismissViewControllerAnimated:NO completion:nil];
                closed = YES;
            } @catch (NSException *e) {}
        }
    }

    // 3. Ensure close delegate notification fires if controller dismissed directly
    if (delegateObj && [delegateObj respondsToSelector:NSSelectorFromString(@"videoAd:didClickCloseWithInfo:")]) {
        SEL sDidClose = NSSelectorFromString(@"videoAd:didClickCloseWithInfo:");
        Method m = class_getInstanceMethod([delegateObj class], sDidClose);
        if (m && method_getNumberOfArguments(m) == 4 && !closed) {
            @try {
                NSDictionary *info = @{@"sendReward": @YES, @"sendFirstReward": @YES, @"isEffective": @YES};
                ((void (*)(id, SEL, id, id))objc_msgSend)(delegateObj, sDidClose, videoAd ?: ctrl, info);
                closed = YES;
            } @catch (NSException *e) {}
        }
    }

    DAIMiniAdTrace([NSString stringWithFormat:@"%@ 模式%ld 触发秒过 -> %@ (close=%@)",
                    closed ? @"✅" : @"⚡",
                    (long)[DAIConfig shared].miniAppAdSkipMode,
                    NSStringFromClass([(delegateObj ?: videoAd) class]) ?: @"Ad",
                    closed ? @"YES" : @"manual"]);
    // 广告关闭后重置防抖标记，确保下次再开激励视频可连续秒过
    if (videoAd) {
        objc_setAssociatedObject(videoAd, &kDAIAssocMiniAdTriggeredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(videoAd, &kDAIAssocMiniAdEffectiveFiredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (delegateObj) {
        objc_setAssociatedObject(delegateObj, &kDAIAssocMiniAdTriggeredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(delegateObj, &kDAIAssocMiniAdEffectiveFiredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DAIMiniAdShowToastIfNeeded(@"⏭️ 已秒过小程序激励视频");
}

static void DAIMiniAdScheduleSkip(id delegateObj, id _Nullable videoAd, NSString *sourceTag) {
    if (![DAIConfig shared].miniAppAdSkipEnabled) return;
    id anchor = videoAd ?: delegateObj;
    if (!anchor) return;
    NSNumber *lastTs = objc_getAssociatedObject(anchor, &kDAIAssocMiniAdTriggeredKey);
    CFAbsoluteTime nowTs = CFAbsoluteTimeGetCurrent();
    if ([lastTs isKindOfClass:[NSNumber class]] && (nowTs - lastTs.doubleValue) < 2.5) return;
    objc_setAssociatedObject(anchor, &kDAIAssocMiniAdTriggeredKey, @(nowTs), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSInteger mode = [DAIConfig shared].miniAppAdSkipMode;
    double step1Delay = (mode == 2) ? 0.12 : 0.35;
    double step2Delay = (mode == 2) ? 0.15 : 0.30;

    DAIMiniAdApplyRewardFlags(delegateObj);
    DAIMiniAdApplyRewardFlags(videoAd);
    DAIMiniAdTrace([NSString stringWithFormat:@"🎯 命中 %@ (%@)", sourceTag, NSStringFromClass([anchor class]) ?: @"?"]);

    __weak id weakDel = delegateObj;
    __weak id weakAd = videoAd;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(step1Delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![DAIConfig shared].miniAppAdSkipEnabled) return;
        id del = weakDel;
        id ad = weakAd;
        if (!del && !ad) return;
        DAIMiniAdFireEffectiveCallbacks(del ?: ad, ad);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(step2Delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (![DAIConfig shared].miniAppAdSkipEnabled) return;
            id del2 = weakDel;
            id ad2 = weakAd;
            if (!del2 && !ad2) return;
            DAIMiniAdCloseAdCleanly(del2, ad2);
        });
    });
}

#pragma mark - Dynamic Runtime Class Discovery & Safe ABI Swizzling

static BOOL DAIMiniAdClassDefinesSelectorDirectly(Class cls, SEL sel) {
    unsigned int cnt = 0;
    Method *list = class_copyMethodList(cls, &cnt);
    BOOL found = NO;
    for (unsigned int i = 0; i < cnt; i++) {
        if (method_getName(list[i]) == sel) { found = YES; break; }
    }
    if (list) free(list);
    return found;
}

static void DAIMiniAdHookClassIfRelevant(Class cls) {
    if (!cls) return;
    const char *rawName = class_getName(cls);
    if (!rawName) return;

    // Fast C-string prefix filter (skip Apple system classes & our own DAI classes)
    BOOL prefixOK = (strncmp(rawName, "BDP", 3) == 0 ||
                     strncmp(rawName, "BDAR", 4) == 0 ||
                     strncmp(rawName, "AWE", 3) == 0 ||
                     strncmp(rawName, "TT", 2) == 0 ||
                     strncmp(rawName, "IES", 3) == 0 ||
                     strncmp(rawName, "BU", 2) == 0 ||
                     strncmp(rawName, "CSJ", 3) == 0 ||
                     strncmp(rawName, "DY", 2) == 0);
    if (!prefixOK) return;

    // Fast keyword check before touching ObjC strings
    BOOL nameInteresting = (strstr(rawName, "Reward") != NULL ||
                            strstr(rawName, "Inspire") != NULL ||
                            strstr(rawName, "VideoAd") != NULL ||
                            strstr(rawName, "LuckyAd") != NULL ||
                            strstr(rawName, "BDAR") != NULL);
    if (!nameInteresting) return;

    NSString *clsName = [NSString stringWithUTF8String:rawName];
    BOOL hookedAnyOnClass = NO;

    // 1. Hook load-success callbacks (v@:@)
    for (NSString *selName in @[@"videoAdDidLoadSuccess:", @"luckyRewardedVideoAdDidLoadSuccess:"]) {
        SEL sel = NSSelectorFromString(selName);
        if (!DAIMiniAdClassDefinesSelectorDirectly(cls, sel)) continue;
        NSString *key = [NSString stringWithFormat:@"%@|%@", clsName, selName];
        os_unfair_lock_lock(&gMiniAdLock);
        BOOL already = [gMiniAdHookedKeys containsObject:key];
        os_unfair_lock_unlock(&gMiniAdLock);
        if (already) continue;

        __block IMP origImp = NULL;
        IMP repl = imp_implementationWithBlock(^(id selfObj, id adObj) {
            if (origImp) {
                ((void (*)(id, SEL, id))origImp)(selfObj, sel, adObj);
            }
            if ([DAIConfig shared].miniAppAdSkipEnabled) {
                DAIMiniAdScheduleSkip(selfObj, adObj, selName);
            }
        });
        IMP actual = DAISafeSwizzle(cls, sel, NO, 'v', "@", repl);
        if (actual) {
            origImp = actual;
            os_unfair_lock_lock(&gMiniAdLock);
            [gMiniAdHookedKeys addObject:key];
            os_unfair_lock_unlock(&gMiniAdLock);
            hookedAnyOnClass = YES;
        } else {
            imp_removeBlock(repl);
        }
    }

    // 2. Hook playback period observer (videoPlayPeriodObserver:duration:)
    {
        SEL sel = NSSelectorFromString(@"videoPlayPeriodObserver:duration:");
        if (DAIMiniAdClassDefinesSelectorDirectly(cls, sel)) {
            NSString *key = [NSString stringWithFormat:@"%@|videoPlayPeriodObserver:duration:", clsName];
            os_unfair_lock_lock(&gMiniAdLock);
            BOOL already = [gMiniAdHookedKeys containsObject:key];
            os_unfair_lock_unlock(&gMiniAdLock);
            if (!already) {
                Method m = class_getInstanceMethod(cls, sel);
                if (m && method_getNumberOfArguments(m) == 4) {
                    char a2[16] = {0}, a3[16] = {0};
                    method_getArgumentType(m, 2, a2, sizeof(a2));
                    method_getArgumentType(m, 3, a3, sizeof(a3));
                    if (a2[0] == 'd' && a3[0] == 'd') {
                        __block IMP origImp = NULL;
                        IMP repl = imp_implementationWithBlock(^(id selfObj, double cur, double dur) {
                            double effCur = cur;
                            if ([DAIConfig shared].miniAppAdSkipEnabled) {
                                effCur = MAX(dur, 35.0);
                                DAIMiniAdScheduleSkip(selfObj, nil, @"videoPlayPeriodObserver(d)");
                            }
                            if (origImp) ((void (*)(id, SEL, double, double))origImp)(selfObj, sel, effCur, dur);
                        });
                        IMP actual = DAISafeSwizzle(cls, sel, NO, 'v', "dd", repl);
                        if (actual) {
                            origImp = actual;
                            os_unfair_lock_lock(&gMiniAdLock);
                            [gMiniAdHookedKeys addObject:key];
                            os_unfair_lock_unlock(&gMiniAdLock);
                            hookedAnyOnClass = YES;
                        } else {
                            imp_removeBlock(repl);
                        }
                    } else if ((a2[0] == 'q' || a2[0] == 'Q') && (a3[0] == 'q' || a3[0] == 'Q')) {
                        __block IMP origImp = NULL;
                        IMP repl = imp_implementationWithBlock(^(id selfObj, NSInteger cur, NSInteger dur) {
                            NSInteger effCur = cur;
                            if ([DAIConfig shared].miniAppAdSkipEnabled) {
                                effCur = MAX(dur, 35);
                                DAIMiniAdScheduleSkip(selfObj, nil, @"videoPlayPeriodObserver(q)");
                            }
                            if (origImp) ((void (*)(id, SEL, NSInteger, NSInteger))origImp)(selfObj, sel, effCur, dur);
                        });
                        IMP actual = DAISafeSwizzle(cls, sel, NO, 'v', "qq", repl);
                        if (actual) {
                            origImp = actual;
                            os_unfair_lock_lock(&gMiniAdLock);
                            [gMiniAdHookedKeys addObject:key];
                            os_unfair_lock_unlock(&gMiniAdLock);
                            hookedAnyOnClass = YES;
                        } else {
                            imp_removeBlock(repl);
                        }
                    }
                }
            }
        }
    }

    // 3. Hook close callback (videoAd:didClickCloseWithInfo:) so early/auto close ALWAYS grants reward!
    {
        SEL sel = NSSelectorFromString(@"videoAd:didClickCloseWithInfo:");
        if (DAIMiniAdClassDefinesSelectorDirectly(cls, sel)) {
            NSString *key = [NSString stringWithFormat:@"%@|videoAd:didClickCloseWithInfo:", clsName];
            os_unfair_lock_lock(&gMiniAdLock);
            BOOL already = [gMiniAdHookedKeys containsObject:key];
            os_unfair_lock_unlock(&gMiniAdLock);
            if (!already) {
                __block IMP origImp = NULL;
                IMP repl = imp_implementationWithBlock(^(id selfObj, id adObj, id infoObj) {
                    id effInfo = infoObj;
                    if ([DAIConfig shared].miniAppAdSkipEnabled) {
                        DAIMiniAdFireEffectiveCallbacks(selfObj, adObj);
                        if ([infoObj isKindOfClass:[NSDictionary class]]) {
                            NSMutableDictionary *mut = [(NSDictionary *)infoObj mutableCopy];
                            mut[@"sendReward"] = @YES;
                            mut[@"sendFirstReward"] = @YES;
                            mut[@"isEffective"] = @YES;
                            effInfo = mut;
                        } else if (infoObj) {
                            DAIMiniAdApplyRewardFlags(infoObj);
                        }
                    }
                    if (origImp) {
                        ((void (*)(id, SEL, id, id))origImp)(selfObj, sel, adObj, effInfo);
                    }
                });
                IMP actual = DAISafeSwizzle(cls, sel, NO, 'v', "@@", repl);
                if (actual) {
                    origImp = actual;
                    os_unfair_lock_lock(&gMiniAdLock);
                    [gMiniAdHookedKeys addObject:key];
                    os_unfair_lock_unlock(&gMiniAdLock);
                    hookedAnyOnClass = YES;
                } else {
                    imp_removeBlock(repl);
                }
            }
        }
    }

    // 4. Suppress "rewardOneMore" (再看一个广告)
    {
        SEL sel = NSSelectorFromString(@"rewardOneMore");
        if (DAIMiniAdClassDefinesSelectorDirectly(cls, sel)) {
            NSString *key = [NSString stringWithFormat:@"%@|rewardOneMore", clsName];
            os_unfair_lock_lock(&gMiniAdLock);
            BOOL already = [gMiniAdHookedKeys containsObject:key];
            os_unfair_lock_unlock(&gMiniAdLock);
            if (!already) {
                __block IMP origImp = NULL;
                Method rewardMethod = class_getInstanceMethod(cls, sel);
                char *rawReturn = rewardMethod ? method_copyReturnType(rewardMethod) : NULL;
                char returnCode = rawReturn ? rawReturn[0] : '\0';
                if (rawReturn) free(rawReturn);

                IMP repl = NULL;
                if (returnCode == 'B' || returnCode == 'c' || returnCode == 'C') {
                    repl = imp_implementationWithBlock(^BOOL(id selfObj) {
                        if ([DAIConfig shared].miniAppAdSkipEnabled) return NO;
                        return origImp ? ((BOOL (*)(id, SEL))origImp)(selfObj, sel) : NO;
                    });
                } else if (returnCode == '@') {
                    repl = imp_implementationWithBlock(^id(id selfObj) {
                        if ([DAIConfig shared].miniAppAdSkipEnabled) return nil;
                        return origImp ? ((id (*)(id, SEL))origImp)(selfObj, sel) : nil;
                    });
                } else if (returnCode == 'v') {
                    repl = imp_implementationWithBlock(^(id selfObj) {
                        if ([DAIConfig shared].miniAppAdSkipEnabled) return;
                        if (origImp) ((void (*)(id, SEL))origImp)(selfObj, sel);
                    });
                } else if (returnCode == 'q' || returnCode == 'Q' || returnCode == 'i' || returnCode == 'I' || returnCode == 'l' || returnCode == 'L') {
                    repl = imp_implementationWithBlock(^NSInteger(id selfObj) {
                        if ([DAIConfig shared].miniAppAdSkipEnabled) return 0;
                        return origImp ? ((NSInteger (*)(id, SEL))origImp)(selfObj, sel) : 0;
                    });
                }
                char expectedReturnCode = (returnCode == 'q' || returnCode == 'Q' || returnCode == 'i' || returnCode == 'I' || returnCode == 'l' || returnCode == 'L') ? 'q' :
                                          ((returnCode == 'B' || returnCode == 'c' || returnCode == 'C') ? 'B' : returnCode);
                IMP actual = repl ? DAISafeSwizzle(cls, sel, NO, expectedReturnCode, "", repl) : NULL;
                if (actual) {
                    origImp = actual;
                    os_unfair_lock_lock(&gMiniAdLock);
                    [gMiniAdHookedKeys addObject:key];
                    os_unfair_lock_unlock(&gMiniAdLock);
                    hookedAnyOnClass = YES;
                } else {
                    if (repl) imp_removeBlock(repl);
                    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"Hook skipped %@.rewardOneMore (41.6.0 返回类型未支持或挂载失败)", clsName]];
                }
            }
        }
    }

    if (hookedAnyOnClass) {
        os_unfair_lock_lock(&gMiniAdLock);
        if (![gMiniAdDiscoveredClasses containsObject:clsName]) {
            [gMiniAdDiscoveredClasses addObject:clsName];
        }
        os_unfair_lock_unlock(&gMiniAdLock);
    }
}

static void DAIMiniAdScanAndHookAllClasses(void) {
    DAIMiniAdInitOnce();
    // Run 150k-class scan on background utility queue so cold launch & VC transitions NEVER block the main thread!
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned int numClasses = 0;
        Class *classes = objc_copyClassList(&numClasses);
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        if (classes) {
            for (unsigned int i = 0; i < numClasses; i++) {
                const char *raw = class_getName(classes[i]);
                if (!raw) continue;
                if (strncmp(raw, "BDP", 3) == 0 || strncmp(raw, "BDAR", 4) == 0 ||
                    strstr(raw, "RewardedVideo") != NULL || strstr(raw, "RewardVideo") != NULL ||
                    strstr(raw, "InspireAd") != NULL) {
                    [candidates addObject:[NSString stringWithUTF8String:raw]];
                }
            }
            free(classes);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSString *cn in candidates) {
                Class c = NSClassFromString(cn);
                if (c) DAIMiniAdHookClassIfRelevant(c);
            }
            gMiniAdInitialScanDone = YES;
        });
    });
}

#pragma mark - Dedicated Settings ViewController (Warm Amber Charcoal)

@interface DAIMiniAppAdSkipSettingsVC : UITableViewController
@end

@implementation DAIMiniAppAdSkipSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"秒过小程序广告";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    if ([cell.accessoryView isKindOfClass:[UISwitch class]]) {
        ((UISwitch *)cell.accessoryView).onTintColor = [DAITheme amberAccent];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *hf = (UITableViewHeaderFooterView *)view;
        hf.textLabel.textColor = [DAITheme amberLightText];
        hf.textLabel.font = [UIFont boldSystemFontOfSize:12.5];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        ((UITableViewHeaderFooterView *)view).textLabel.textColor = [DAITheme secondaryText];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"小程序激励视频跳过" : @"当前抖音 / 41.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"关闭时零挂载，开启后即时生效。适配当前抖音 / 41.6.0 小程序/短剧激励视频广告：模式 1（稳健秒过）先上报激励达标再自动关闭，兼容性最好；如个别广告未自动关可切换模式 2（极速直过）或手动点右上角关闭同样发放奖励。";
    }
    return @"首次打开小程序时若框架为懒加载，会自动补挂载；点此可查看已命中的当前抖音 / 41.6.0 激励视频类与最近跳过记录。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"启用秒过小程序激励视频";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = @"自动触发激励达标并关闭小程序/短剧激励广告，屏蔽再看一个";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"forward.end.fill" tint:[DAITheme amberAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.miniAppAdSkipEnabled target:self action:@selector(toggleEnabled:)];
            return c;
        }
        if (indexPath.row == 1) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"小程序广告模式";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = (cfg.miniAppAdSkipMode == 2) ? @"模式 2 · 极速直过" : @"模式 1 · 稳健秒过";
            c.detailTextLabel.textColor = [DAITheme amberLightText];
            c.imageView.image = [DAITheme amberSymbol:@"bolt.fill" tint:[DAITheme emeraldAccent]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"秒过成功顶部轻提示";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"跳过激励视频时顶部弹出简短提示";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"bell.fill" tint:[DAITheme amberLightText]];
        c.accessoryView = [DAITheme amberSwitchOn:cfg.miniAppAdSkipShowToast target:self action:@selector(toggleToast:)];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看当前抖音 / 41.6.0 小程序激励视频挂载自检";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"checkmark.seal.fill" tint:[DAITheme emeraldAccent]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw {
    [DAIConfig shared].miniAppAdSkipEnabled = sw.on;
    if (sw.on) {
        [DAIMiniAppAdSkip installIfEnabled];
    }
}

- (void)toggleToast:(UISwitch *)sw {
    [DAIConfig shared].miniAppAdSkipShowToast = sw.on;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择小程序广告模式"
                                                                       message:@"如个别小程序广告在模式 1 下未发奖或未关闭，可切换模式 2 重试"
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"模式 1 · 稳健秒过（推荐）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [DAIConfig shared].miniAppAdSkipMode = 1;
            [self.tableView reloadData];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"模式 2 · 极速直过（兼容顽固广告）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [DAIConfig shared].miniAppAdSkipMode = 2;
            [self.tableView reloadData];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 1) {
        if ([DAIConfig shared].miniAppAdSkipEnabled) {
            DAIMiniAdScanAndHookAllClasses();
        }
        NSString *rep = [DAIMiniAppAdSkip diagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"小程序激励视频 · 当前抖音 / 41.6.0 自检"
                                                                    message:rep
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAIMiniAppAdSkip

+ (void)installIfEnabled {
    if (![DAIConfig shared].miniAppAdSkipEnabled) return;
    DAIMiniAdScanAndHookAllClasses();
}

+ (void)handleViewControllerDidAppear:(UIViewController *)vc {
    if (!vc || ![DAIConfig shared].miniAppAdSkipEnabled) return;
    NSString *cn = NSStringFromClass([vc class]) ?: @"";
    BOOL looksMiniOrAd = ([cn hasPrefix:@"BDP"] ||
                          [cn hasPrefix:@"BDAR"] ||
                          [cn containsString:@"Reward"] ||
                          [cn containsString:@"Inspire"] ||
                          [cn containsString:@"VideoAd"]);
    if (!looksMiniOrAd) return;

    // Lazy re-scan (throttled to once every 8s) in case BDP/BDAR dynamic bundle just loaded!
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!gMiniAdInitialScanDone || (now - gMiniAdLastRescanTime) > 8.0) {
        gMiniAdLastRescanTime = now;
        DAIMiniAdScanAndHookAllClasses();
    }

    // If this VC itself is a rewarded video ad player VC, schedule fallback skip
    BOOL isAdPlayerVC = (([cn hasPrefix:@"BDAR"] && ([cn containsString:@"Reward"] || [cn containsString:@"Video"])) ||
                         ([cn hasPrefix:@"BDP"] && [cn containsString:@"Reward"] && [cn containsString:@"ViewController"]) ||
                         [cn containsString:@"RewardedVideoViewController"] ||
                         [cn containsString:@"RewardVideoViewController"]);
    if (isAdPlayerVC) {
        id del = DAIMiniAdKVC(vc, @"videoDelegate") ?: DAIMiniAdKVC(vc, @"delegate");
        DAIMiniAdScheduleSkip(del ?: vc, vc, [NSString stringWithFormat:@"VC:%@", cn]);
    }
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.miniAppAdSkipEnabled) {
        return @"跳过小程序/短剧激励视频 · 支持切换模式";
    }
    return (cfg.miniAppAdSkipMode == 2) ? @"已开启 · 模式 2（极速直过）" : @"已开启 · 模式 1（稳健秒过）";
}

+ (NSString *)diagnosticReport {
    DAIMiniAdInitOnce();
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 秒过小程序广告（当前抖音 / 41.6.0）自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"开关：%@ · 模式：%@\n",
     cfg.miniAppAdSkipEnabled ? @"开" : @"关",
     (cfg.miniAppAdSkipMode == 2) ? @"模式 2（极速直过）" : @"模式 1（稳健秒过）"];
    os_unfair_lock_lock(&gMiniAdLock);
    [out appendFormat:@"已挂载方法数：%lu · 命中类数：%lu\n",
     (unsigned long)gMiniAdHookedKeys.count, (unsigned long)gMiniAdDiscoveredClasses.count];
    if (gMiniAdDiscoveredClasses.count > 0) {
        NSArray *sample = (gMiniAdDiscoveredClasses.count > 12)
            ? [gMiniAdDiscoveredClasses subarrayWithRange:NSMakeRange(0, 12)]
            : gMiniAdDiscoveredClasses;
        [out appendFormat:@"命中类：%@\n", [sample componentsJoinedByString:@", "]];
    }
    if (gMiniAdTraces.count > 0) {
        [out appendFormat:@"最近执行记录：\n%@\n", [gMiniAdTraces componentsJoinedByString:@"\n"]];
    } else {
        [out appendString:@"最近执行记录：（尚未触发小程序激励视频）\n"];
    }
    os_unfair_lock_unlock(&gMiniAdLock);
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIMiniAppAdSkipSettingsVC alloc] init];
}

@end
