#import "DAIConfirmGuard.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import "DAILiveLocalGift.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

#pragma mark - Types & Global State

typedef NS_ENUM(NSInteger, DAIConfirmKind) {
    DAIConfirmKindNone = 0,
    DAIConfirmKindFollow = 1,
    DAIConfirmKindLike = 2,
    DAIConfirmKindCollect = 3
};

static BOOL gDAIConfirmInstalled = NO;
static BOOL gDAILiveCountInstalled = NO;
static BOOL gDAIConfirmBypassing = NO;
static BOOL gDAIConfirmAlertShowing = NO;
static NSTimeInterval gDAILastConfirmPromptTime = 0;

static os_unfair_lock gDAIConfirmLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *gConfirmHookLogs = nil;
static NSMutableArray<NSString *> *gRecentTapTraces = nil;

static long long gLiveExactOnlineCount = 0;
static uintptr_t gLastLiveCountDispatcherAddr = 0;
static NSTimeInterval gLastTopRightPatchTime = 0;
static NSString *gLiveStatsPropsSummary = nil;
static NSString *gLiveLastStatsSample = nil;
static NSString *gLiveTopRightLabelStatus = nil;
static NSUInteger gLiveCountUpdatesApplied = 0;
static __thread BOOL tInRoomStatsHook = NO;

static void DAICGInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gConfirmHookLogs = [NSMutableArray array];
        gRecentTapTraces = [NSMutableArray array];
    });
}

static void DAICGLogHook(NSString *clsName, NSString *selName, BOOL ok, NSString *detail) {
    DAICGInitOnce();
    os_unfair_lock_lock(&gDAIConfirmLock);
    [gConfirmHookLogs addObject:[NSString stringWithFormat:@"%@ %@.%@ %@", ok ? @"✅" : @"⚪", clsName, selName, detail ?: @""]];
    os_unfair_lock_unlock(&gDAIConfirmLock);
}

static void DAICGRecordTapTrace(NSString *trace) {
    if (trace.length == 0) return;
    DAICGInitOnce();
    os_unfair_lock_lock(&gDAIConfirmLock);
    [gRecentTapTraces insertObject:trace atIndex:0];
    while (gRecentTapTraces.count > 6) [gRecentTapTraces removeLastObject];
    os_unfair_lock_unlock(&gDAIConfirmLock);
}

static id DAICGKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAICGStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static long long DAICGLong(id v) {
    if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    return 0;
}

#pragma mark - Anti-Misclick Classification & Confirmation Prompt

static BOOL DAICGIsKindEnabled(DAIConfirmKind kind) {
    DAIConfig *cfg = [DAIConfig shared];
    switch (kind) {
        case DAIConfirmKindFollow:  return cfg.confirmFollowEnabled;
        case DAIConfirmKindLike:    return cfg.confirmLikeEnabled;
        case DAIConfirmKindCollect: return cfg.confirmCollectEnabled;
        default:                    return NO;
    }
}

static BOOL DAICGViewBelongsToExcludedContainer(UIView *view) {
    UIResponder *r = view;
    NSInteger hops = 0;
    while (r && hops < 18) {
        const char *cn = object_getClassName(r);
        if (cn) {
            if (strncmp(cn, "DAI", 3) == 0 ||
                strstr(cn, "UIAlert") != NULL ||
                strstr(cn, "TabBar") != NULL ||
                strstr(cn, "TopTab") != NULL ||
                strstr(cn, "Segment") != NULL ||
                strstr(cn, "Channel") != NULL ||
                strstr(cn, "Search") != NULL ||
                strstr(cn, "Setting") != NULL ||
                strstr(cn, "RelationList") != NULL ||
                strstr(cn, "FollowingList") != NULL ||
                strstr(cn, "FollowerList") != NULL) {
                return YES;
            }
        }
        r = r.nextResponder;
        hops++;
    }
    return NO;
}

static DAIConfirmKind DAICGClassifyControlTap(UIControl *ctrl, SEL action, id target) {
    if (!ctrl || !action) return DAIConfirmKindNone;
    if (DAICGViewBelongsToExcludedContainer(ctrl)) return DAIConfirmKindNone;

    NSString *ctrlCls = NSStringFromClass([ctrl class]) ?: @"";
    NSString *tgtCls = target ? (NSStringFromClass([target class]) ?: @"") : @"";
    NSString *selStr = NSStringFromSelector(action) ?: @"";
    NSString *lowCtrl = ctrlCls.lowercaseString;
    NSString *lowTgt = tgtCls.lowercaseString;
    NSString *lowSel = selStr.lowercaseString;

    // Exclude our own plugin, system alerts, tab bars, navigation/list/stat buttons
    if ([ctrlCls hasPrefix:@"DAI"] || [tgtCls hasPrefix:@"DAI"] || [tgtCls containsString:@"Alert"]) {
        return DAIConfirmKindNone;
    }
    if ([lowCtrl containsString:@"tab"] || [lowTgt containsString:@"tab"] ||
        [lowTgt containsString:@"segment"] || [lowTgt containsString:@"channel"] ||
        [lowTgt containsString:@"search"] || [lowTgt containsString:@"setting"] ||
        [lowTgt containsString:@"navi"] || [lowSel containsString:@"tab"] ||
        [lowSel containsString:@"switch"] || [lowSel containsString:@"list"] ||
        [lowSel containsString:@"stat"] || [lowSel containsString:@"count"] ||
        [lowSel containsString:@"open"] || [lowSel containsString:@"enter"] ||
        [lowSel containsString:@"share"] || [lowSel containsString:@"comment"]) {
        return DAIConfirmKindNone;
    }

    NSString *a11y = [ctrl.accessibilityLabel stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    NSString *title = @"";
    if ([ctrl isKindOfClass:[UIButton class]]) {
        title = [[(UIButton *)ctrl titleForState:UIControlStateNormal] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    }

    // 1. Collect / Favorite detection
    if ([lowTgt containsString:@"favoriteelement"] || [lowTgt containsString:@"collectelement"] ||
        [lowCtrl containsString:@"favorite"] || [lowCtrl containsString:@"collect"] ||
        [lowSel containsString:@"favorite"] || [lowSel containsString:@"collect"] ||
        [a11y isEqualToString:@"收藏"] || [a11y isEqualToString:@"未收藏"] ||
        [a11y isEqualToString:@"已收藏"] || [a11y isEqualToString:@"取消收藏"] ||
        [a11y hasPrefix:@"收藏，"] || [a11y hasPrefix:@"未收藏，"] || [a11y hasPrefix:@"已收藏，"]) {
        return DAIConfirmKindCollect;
    }

    // 2. Like / Digg detection
    if ([lowTgt containsString:@"likeelement"] || [lowTgt containsString:@"diggelement"] ||
        [lowCtrl containsString:@"likebutton"] || [lowCtrl containsString:@"diggbutton"] ||
        [lowSel containsString:@"likebutton"] || [lowSel containsString:@"diggbutton"] ||
        [lowSel containsString:@"onlike"] || [lowSel containsString:@"ondigg"] ||
        [lowSel containsString:@"clicklike"] || [lowSel containsString:@"clickdigg"] ||
        [lowSel containsString:@"diggaction"] || [lowSel containsString:@"likeaction"] ||
        [a11y isEqualToString:@"点赞"] || [a11y isEqualToString:@"喜欢"] ||
        [a11y isEqualToString:@"未点赞"] || [a11y isEqualToString:@"已点赞"] ||
        [a11y isEqualToString:@"取消点赞"] ||
        [a11y hasPrefix:@"点赞，"] || [a11y hasPrefix:@"喜欢，"] ||
        [a11y hasPrefix:@"未点赞，"] || [a11y hasPrefix:@"已点赞，"]) {
        return DAIConfirmKindLike;
    }

    // 3. Follow detection (strictly exclude feed tabs & profile stats counts!)
    BOOL looksFollowSel = ([lowSel containsString:@"follow"] && ![lowSel containsString:@"follower"] && ![lowSel containsString:@"following"]);
    BOOL looksFollowCls = ([lowTgt containsString:@"followprompt"] || [lowTgt containsString:@"followelement"] ||
                           [lowTgt containsString:@"useravatarelement"] || [lowCtrl containsString:@"followbutton"] ||
                           [lowCtrl containsString:@"followprompt"] || [lowTgt containsString:@"followbutton"]);
    BOOL looksFollowText = ([title isEqualToString:@"关注"] || [title isEqualToString:@"+ 关注"] ||
                            [title isEqualToString:@"+关注"] || [title isEqualToString:@"回关"] ||
                            [a11y isEqualToString:@"关注"] || [a11y isEqualToString:@"关注作者"] ||
                            [a11y isEqualToString:@"加关注"] || [a11y isEqualToString:@"回关"] ||
                            [a11y hasPrefix:@"关注，"]);
    if (looksFollowSel || looksFollowCls || looksFollowText) {
        // Extra guard: if title has digits (like "98 关注" stat counter), do NOT intercept!
        if (title.length > 0 && [title rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].location != NSNotFound) {
            return DAIConfirmKindNone;
        }
        return DAIConfirmKindFollow;
    }

    return DAIConfirmKindNone;
}

static void DAICGPresentConfirmForKind(DAIConfirmKind kind, dispatch_block_t onConfirmed) {
    if (!onConfirmed) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gDAIConfirmAlertShowing || (now - gDAILastConfirmPromptTime) < 0.30) {
        return;
    }

    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top || [top isKindOfClass:[UIAlertController class]]) {
        // Cannot present safely — execute normally rather than silently breaking UI
        gDAIConfirmBypassing = YES;
        onConfirmed();
        gDAIConfirmBypassing = NO;
        return;
    }

    NSString *title = @"二次确认";
    NSString *msg = @"确认执行该操作吗？";
    NSString *okTitle = @"确认";
    if (kind == DAIConfirmKindFollow) {
        title = @"关注二次确认";
        msg = @"防误触保护已开启，确认要执行「关注 / 取消关注」操作吗？";
        okTitle = @"确认关注";
    } else if (kind == DAIConfirmKindLike) {
        title = @"点赞二次确认";
        msg = @"防误触保护已开启，确认要执行「点赞 / 取消点赞」操作吗？";
        okTitle = @"确认点赞";
    } else if (kind == DAIConfirmKindCollect) {
        title = @"收藏二次确认";
        msg = @"防误触保护已开启，确认要执行「收藏 / 取消收藏」操作吗？";
        okTitle = @"确认收藏";
    }

    gDAIConfirmAlertShowing = YES;
    gDAILastConfirmPromptTime = now;

    UIAlertController *al = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        gDAIConfirmAlertShowing = NO;
    }]];
    [al addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        gDAIConfirmAlertShowing = NO;
        gDAIConfirmBypassing = YES;
        @try { onConfirmed(); } @catch (NSException *e) {}
        gDAIConfirmBypassing = NO;
    }]];
    [top presentViewController:al animated:YES completion:nil];
}

static void DAICGInstallConfirmHooks(void) {
    if (gDAIConfirmInstalled) return;
    gDAIConfirmInstalled = YES;

    // 1. Universal UIControl -sendAction:to:forEvent: interceptor (fires ONLY on real user button taps -> 0 scroll overhead!)
    Class ctrlCls = [UIControl class];
    SEL sSend = @selector(sendAction:to:forEvent:);
    Method mSend = class_getInstanceMethod(ctrlCls, sSend);
    if (mSend) {
        __block IMP origSend = method_getImplementation(mSend);
        IMP replSend = imp_implementationWithBlock(^(UIControl *selfObj, SEL action, id target, UIEvent *event) {
            if (!gDAIConfirmBypassing && [DAIConfirmGuard hasAnyConfirmEnabled]) {
                DAIConfirmKind kind = DAICGClassifyControlTap(selfObj, action, target);
                if (kind != DAIConfirmKindNone && DAICGIsKindEnabled(kind)) {
                    DAICGRecordTapTrace([NSString stringWithFormat:@"[拦截:%ld] %@ -> %@.%@",
                                         (long)kind, NSStringFromClass([selfObj class]),
                                         target ? NSStringFromClass([target class]) : @"nil",
                                         NSStringFromSelector(action)]);
                    __weak UIControl *wCtrl = selfObj;
                    __weak id wTarget = target;
                    DAICGPresentConfirmForKind(kind, ^{
                        UIControl *sCtrl = wCtrl;
                        if (sCtrl && origSend) {
                            ((void (*)(id, SEL, SEL, id, id))origSend)(sCtrl, sSend, action, wTarget, event);
                        }
                    });
                    return;
                }
            }
            if (origSend) ((void (*)(id, SEL, SEL, id, id))origSend)(selfObj, sSend, action, target, event);
        });
        // SEL is encoded as ':'; DAISafeHook's compact type alphabet does not cover it.
        origSend = method_setImplementation(mSend, replSend);
        if (origSend) DAICGLogHook(@"UIControl", @"sendAction:to:forEvent:", YES, @"(SEL/id/id ABI)");
        else imp_removeBlock(replSend);
    }

    // 2. Off-main-thread class-list filter for AWEPlayInteraction* tap & double-tap handlers (0ms main-thread scan!)
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned int totalCls = 0;
        Class *allCls = objc_copyClassList(&totalCls);
        NSMutableArray<NSString *> *matchedNames = [NSMutableArray array];
        if (allCls) {
            for (unsigned int i = 0; i < totalCls && matchedNames.count < 48; i++) {
                const char *rawName = class_getName(allCls[i]);
                if (!rawName) continue;
                if (strncmp(rawName, "AWEPlayInteraction", 18) != 0 &&
                    strncmp(rawName, "AWEAwemePlayInteraction", 23) != 0 &&
                    strncmp(rawName, "AWEProfileHeaderFollow", 22) != 0 &&
                    strncmp(rawName, "AWEUserFollow", 13) != 0) {
                    continue;
                }
                if (strcasestr(rawName, "likeelement") || strcasestr(rawName, "diggelement") ||
                    strcasestr(rawName, "favoriteelement") || strcasestr(rawName, "collectelement") ||
                    strcasestr(rawName, "followprompt") || strcasestr(rawName, "followelement") ||
                    strcasestr(rawName, "useravatarelement") || strcasestr(rawName, "followbutton") ||
                    strcasestr(rawName, "interactor") || strcasestr(rawName, "playinteractionviewcontroller")) {
                    [matchedNames addObject:[NSString stringWithUTF8String:rawName]];
                }
            }
            free(allCls);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUInteger elemHookCount = 0;
            for (NSString *cn in matchedNames) {
                if (elemHookCount >= 28) break;
                Class c = NSClassFromString(cn);
                if (!c) continue;
                NSString *lowCn = cn.lowercaseString;
                BOOL isLikeCls = ([lowCn containsString:@"likeelement"] || [lowCn containsString:@"diggelement"]);
                BOOL isFavCls = ([lowCn containsString:@"favoriteelement"] || [lowCn containsString:@"collectelement"]);
                BOOL isFolCls = ([lowCn containsString:@"followprompt"] || [lowCn containsString:@"followelement"] ||
                                 [lowCn containsString:@"useravatarelement"] || [lowCn containsString:@"followbutton"]);

                unsigned int mc = 0;
                Method *ml = class_copyMethodList(c, &mc);
                for (unsigned int j = 0; j < mc && elemHookCount < 28; j++) {
                    SEL sel = method_getName(ml[j]);
                    NSString *sn = NSStringFromSelector(sel);
                    NSString *lowSn = sn.lowercaseString;

                    DAIConfirmKind kind = DAIConfirmKindNone;
                    if ([lowSn isEqualToString:@"onlikebuttonclicked:"] || [lowSn isEqualToString:@"likebuttonclicked:"] ||
                        [lowSn isEqualToString:@"didclicklikebutton:"] || [lowSn isEqualToString:@"ondiggbuttonclicked:"] ||
                        [lowSn isEqualToString:@"handledoubleclick:"] || [lowSn isEqualToString:@"handledoubletap:"] ||
                        [lowSn isEqualToString:@"diddoubletap:"] || [lowSn isEqualToString:@"onplayer:diddoubleclick:"] ||
                        (isLikeCls && ([lowSn containsString:@"click"] || [lowSn containsString:@"tap"]) && ![lowSn containsString:@"longpress"])) {
                        kind = DAIConfirmKindLike;
                    } else if ([lowSn isEqualToString:@"onfavoritebuttonclicked:"] || [lowSn isEqualToString:@"favoritebuttonclicked:"] ||
                               [lowSn isEqualToString:@"oncollectbuttonclicked:"] || [lowSn isEqualToString:@"didclickfavoritebutton:"] ||
                               [lowSn isEqualToString:@"didclickcollectbutton:"] ||
                               (isFavCls && ([lowSn containsString:@"click"] || [lowSn containsString:@"tap"]) && ![lowSn containsString:@"longpress"])) {
                        kind = DAIConfirmKindCollect;
                    } else if ([lowSn isEqualToString:@"onfollowbuttonclicked:"] || [lowSn isEqualToString:@"followbuttonclicked:"] ||
                               [lowSn isEqualToString:@"onfollowviewclicked:"] || [lowSn isEqualToString:@"didclickfollowbutton:"] ||
                               [lowSn isEqualToString:@"didtapfollowbutton:"] || [lowSn isEqualToString:@"followbuttontapped:"] ||
                               (isFolCls && ([lowSn containsString:@"follow"]) && ([lowSn containsString:@"click"] || [lowSn containsString:@"tap"]))) {
                        kind = DAIConfirmKindFollow;
                    }
                    if (kind == DAIConfirmKindNone) continue;

                    unsigned int nargs = method_getNumberOfArguments(ml[j]);
                    if ([sn isEqualToString:@"onVideoPlayerViewDoubleClickedAtPoint:"] && nargs == 3) {
                        __block IMP origPoint = method_getImplementation(ml[j]);
                        IMP pointRepl = imp_implementationWithBlock(^(id selfObj, CGPoint point) {
                            if (!gDAIConfirmBypassing && DAICGIsKindEnabled(DAIConfirmKindLike)) {
                                DAICGRecordTapTrace([NSString stringWithFormat:@"[双击:%ld] %@.%@", (long)DAIConfirmKindLike, cn, sn]);
                                __weak id weakSelf = selfObj;
                                DAICGPresentConfirmForKind(DAIConfirmKindLike, ^{
                                    id strongSelf = weakSelf;
                                    if (strongSelf && origPoint) ((void (*)(id, SEL, CGPoint))origPoint)(strongSelf, sel, point);
                                });
                                return;
                            }
                            if (origPoint) ((void (*)(id, SEL, CGPoint))origPoint)(selfObj, sel, point);
                        });
                        IMP actualPoint = DAISafeSwizzle(c, sel, NO, 'v', "P", pointRepl);
                        if (actualPoint) { origPoint = actualPoint; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(CGPoint)"); }
                        else { imp_removeBlock(pointRepl); }
                        continue;
                    }
                    if ([sn isEqualToString:@"isScreenDoubleClick"] && nargs == 2) {
                        __block IMP origBool = method_getImplementation(ml[j]);
                        IMP boolRepl = imp_implementationWithBlock(^BOOL(id selfObj) {
                            return origBool ? ((BOOL (*)(id, SEL))origBool)(selfObj, sel) : NO;
                        });
                        IMP actualBool = DAISafeSwizzle(c, sel, NO, 'B', "", boolRepl);
                        if (actualBool) { origBool = actualBool; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(BOOL)"); }
                        else { imp_removeBlock(boolRepl); }
                        continue;
                    }
                    if (([sn isEqualToString:@"feedDoubleClickGuideLogin"] || [sn isEqualToString:@"isDoubleClickAlienationOffCmdActivate"]) && nargs == 2) {
                        char ret[16] = {0}; method_getReturnType(ml[j], ret, sizeof(ret));
                        if (ret[0] == 'B' || ret[0] == 'c' || ret[0] == 'C') {
                            __block IMP origBool = method_getImplementation(ml[j]);
                            IMP boolRepl = imp_implementationWithBlock(^BOOL(id selfObj) {
                                return origBool ? ((BOOL (*)(id, SEL))origBool)(selfObj, sel) : NO;
                            });
                            IMP actualBool = DAISafeSwizzle(c, sel, NO, 'B', "", boolRepl);
                            if (actualBool) { origBool = actualBool; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(BOOL getter ABI)"); }
                            else imp_removeBlock(boolRepl);
                        }
                        continue;
                    }
                    if ([sn isEqualToString:@"doubleClickAnimationView"] && nargs == 2) {
                        char ret[16] = {0}; method_getReturnType(ml[j], ret, sizeof(ret));
                        if (ret[0] == '@' || ret[0] == '#') {
                            __block IMP origObject = method_getImplementation(ml[j]);
                            IMP objectRepl = imp_implementationWithBlock(^id(id selfObj) {
                                return origObject ? ((id (*)(id, SEL))origObject)(selfObj, sel) : nil;
                            });
                            IMP actualObject = DAISafeSwizzle(c, sel, NO, '@', "", objectRepl);
                            if (actualObject) { origObject = actualObject; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(object getter ABI)"); }
                            else imp_removeBlock(objectRepl);
                        }
                        continue;
                    }
                    if ([sn isEqualToString:@"setIsScreenDoubleClick:"] && nargs == 3) {
                        char arg[16] = {0}; method_getArgumentType(ml[j], 2, arg, sizeof(arg));
                        if (arg[0] == 'B' || arg[0] == 'c' || arg[0] == 'C') {
                            __block IMP origSetter = method_getImplementation(ml[j]);
                            IMP setterRepl = imp_implementationWithBlock(^(id selfObj, BOOL value) {
                                if (origSetter) ((void (*)(id, SEL, BOOL))origSetter)(selfObj, sel, value);
                            });
                            IMP actualSetter = DAISafeSwizzle(c, sel, NO, 'v', "B", setterRepl);
                            if (actualSetter) { origSetter = actualSetter; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(BOOL argument ABI)"); }
                            else imp_removeBlock(setterRepl);
                        }
                        continue;
                    }
                    if ([sn isEqualToString:@"shouldHandlePadFollowPromptTap:"] && nargs == 3) {
                        char ret[16] = {0}, arg[16] = {0};
                        method_getReturnType(ml[j], ret, sizeof(ret)); method_getArgumentType(ml[j], 2, arg, sizeof(arg));
                        if ((ret[0] == 'B' || ret[0] == 'c' || ret[0] == 'C') && (arg[0] == '@' || arg[0] == '#')) {
                            __block IMP origFollow = method_getImplementation(ml[j]);
                            IMP followRepl = imp_implementationWithBlock(^BOOL(id selfObj, id event) {
                                return origFollow ? ((BOOL (*)(id, SEL, id))origFollow)(selfObj, sel, event) : NO;
                            });
                            IMP actualFollow = DAISafeSwizzle(c, sel, NO, 'B', "@", followRepl);
                            if (actualFollow) { origFollow = actualFollow; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(BOOL/object ABI)"); }
                            else imp_removeBlock(followRepl);
                        }
                        continue;
                    }
                    if ([lowSn isEqualToString:@"buttonclicked:"] && nargs == 3) {
                        char arg[16] = {0}; method_getArgumentType(ml[j], 2, arg, sizeof(arg));
                        if (arg[0] == 'B' || arg[0] == 'c' || arg[0] == 'C') {
                            __block IMP origButton = method_getImplementation(ml[j]);
                            IMP buttonRepl = imp_implementationWithBlock(^(id selfObj, BOOL value) {
                                if (!gDAIConfirmBypassing && DAICGIsKindEnabled(kind)) {
                                    __weak id weakSelf = selfObj;
                                    DAICGPresentConfirmForKind(kind, ^{ id strongSelf = weakSelf; if (strongSelf && origButton) ((void (*)(id, SEL, BOOL))origButton)(strongSelf, sel, value); });
                                    return;
                                }
                                if (origButton) ((void (*)(id, SEL, BOOL))origButton)(selfObj, sel, value);
                            });
                            IMP actualButton = DAISafeSwizzle(c, sel, NO, 'v', "B", buttonRepl);
                            if (actualButton) { origButton = actualButton; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(BOOL button argument)"); }
                            else imp_removeBlock(buttonRepl);
                            continue;
                        }
                        if (arg[0] == ':') {
                            __block IMP origButton = method_getImplementation(ml[j]);
                            IMP buttonRepl = imp_implementationWithBlock(^(id selfObj, SEL eventAction) {
                                if (!gDAIConfirmBypassing && DAICGIsKindEnabled(kind)) {
                                    __weak id weakSelf = selfObj;
                                    DAICGPresentConfirmForKind(kind, ^{ id strongSelf = weakSelf; if (strongSelf && origButton) ((void (*)(id, SEL, SEL))origButton)(strongSelf, sel, eventAction); });
                                    return;
                                }
                                if (origButton) ((void (*)(id, SEL, SEL))origButton)(selfObj, sel, eventAction);
                            });
                            origButton = method_setImplementation(ml[j], buttonRepl);
                            if (origButton) { elemHookCount++; DAICGLogHook(cn, sn, YES, @"(SEL button argument)"); }
                            else imp_removeBlock(buttonRepl);
                            continue;
                        }
                    }
                    if (nargs == 2) {
                        __block IMP orig0 = method_getImplementation(ml[j]);
                        IMP repl0 = imp_implementationWithBlock(^(id selfObj) {
                            if (!gDAIConfirmBypassing && DAICGIsKindEnabled(kind)) {
                                DAICGRecordTapTrace([NSString stringWithFormat:@"[元素:%ld] %@.%@", (long)kind, cn, sn]);
                                __weak id wSelf = selfObj;
                                DAICGPresentConfirmForKind(kind, ^{
                                    id sSelf = wSelf;
                                    if (sSelf && orig0) ((void (*)(id, SEL))orig0)(sSelf, sel);
                                });
                                return;
                            }
                            if (orig0) ((void (*)(id, SEL))orig0)(selfObj, sel);
                        });
                        IMP actual = DAISafeSwizzle(c, sel, NO, 'v', "", repl0);
                        if (actual) { orig0 = actual; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(0参)"); }
                        else { imp_removeBlock(repl0); }
                    } else if (nargs == 3) {
                        __block IMP orig1 = method_getImplementation(ml[j]);
                        IMP repl1 = imp_implementationWithBlock(^(id selfObj, id arg1) {
                            if (!gDAIConfirmBypassing && DAICGIsKindEnabled(kind)) {
                                DAICGRecordTapTrace([NSString stringWithFormat:@"[元素:%ld] %@.%@", (long)kind, cn, sn]);
                                __weak id wSelf = selfObj;
                                DAICGPresentConfirmForKind(kind, ^{
                                    id sSelf = wSelf;
                                    if (sSelf && orig1) ((void (*)(id, SEL, id))orig1)(sSelf, sel, arg1);
                                });
                                return;
                            }
                            if (orig1) ((void (*)(id, SEL, id))orig1)(selfObj, sel, arg1);
                        });
                        IMP actual = DAISafeSwizzle(c, sel, NO, 'v', "@", repl1);
                        if (actual) { orig1 = actual; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(1参)"); }
                        else { imp_removeBlock(repl1); }
                    } else if (nargs == 4 && [lowSn isEqualToString:@"onplayer:diddoubleclick:"]) {
                        __block IMP orig2 = method_getImplementation(ml[j]);
                        IMP repl2 = imp_implementationWithBlock(^(id selfObj, id a1, id a2) {
                            if (!gDAIConfirmBypassing && DAICGIsKindEnabled(kind)) {
                                DAICGRecordTapTrace([NSString stringWithFormat:@"[双击:%ld] %@.%@", (long)kind, cn, sn]);
                                __weak id wSelf = selfObj;
                                DAICGPresentConfirmForKind(kind, ^{
                                    id sSelf = wSelf;
                                    if (sSelf && orig2) ((void (*)(id, SEL, id, id))orig2)(sSelf, sel, a1, a2);
                                });
                                return;
                            }
                            if (orig2) ((void (*)(id, SEL, id, id))orig2)(selfObj, sel, a1, a2);
                        });
                        IMP actual = DAISafeSwizzle(c, sel, NO, 'v', "@@", repl2);
                        if (actual) { orig2 = actual; elemHookCount++; DAICGLogHook(cn, sn, YES, @"(双击点赞)"); }
                        else { imp_removeBlock(repl2); }
                    }
                }
                if (ml) free(ml);
            }
        });
    });
}

#pragma mark - Live Room Native Top-Right Real-Time Online Viewer Count

static BOOL DAICGTextLooksLikeLiveViewerCount(NSString *raw) {
    NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length == 0 || t.length > 14) return NO;
    // Exclude time ("18:33"), percentages ("88%"), dates, or pure Chinese labels with no digits
    if ([t containsString:@":"] || [t containsString:@"%"] || ([t containsString:@"."] && [t containsString:@"-"])) return NO;
    if ([t rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].location == NSNotFound) return NO;
    // Accept: pure digits ("24", "12483"), "1.2万", "10万+", "5.2万人", "24人", "实时24"
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789.,万+人在线实时看过 "];
    NSString *leftover = [[t componentsSeparatedByCharactersInSet:allowed] componentsJoinedByString:@""];
    return (leftover.length == 0);
}

static BOOL DAICGViewIsInLiveHierarchy(UIView *v) {
    UIResponder *r = v;
    NSInteger hops = 0;
    while (r && hops < 16) {
        const char *cn = object_getClassName(r);
        if (cn && (strncmp(cn, "IESLive", 7) == 0 || strncmp(cn, "HTSLive", 7) == 0 || strstr(cn, "LiveAudience") != NULL)) {
            return YES;
        }
        r = r.nextResponder;
        hops++;
    }
    return NO;
}

static void DAICGFindTopRightLiveCountViews(UIView *v, UIWindow *win, CGRect topRightZone, NSMutableArray<UIView *> *outHits, NSInteger depth) {
    if (!v || v.hidden || v.alpha < 0.05 || depth > 16 || outHits.count >= 4) return;
    if ([v isKindOfClass:[UILabel class]] || [v isKindOfClass:[UIButton class]]) {
        CGRect rectInWin = [v convertRect:v.bounds toView:win];
        if (!CGRectIsEmpty(rectInWin) && CGRectIntersectsRect(topRightZone, rectInWin) && rectInWin.size.height <= 42.0 && rectInWin.size.width <= 130.0) {
            NSString *txt = [v isKindOfClass:[UILabel class]]
                ? (((UILabel *)v).text ?: @"")
                : ([(UIButton *)v titleForState:UIControlStateNormal] ?: @"");
            if (DAICGTextLooksLikeLiveViewerCount(txt) && DAICGViewIsInLiveHierarchy(v)) {
                [outHits addObject:v];
                return;
            }
        }
    }
    for (UIView *sub in v.subviews) {
        DAICGFindTopRightLiveCountViews(sub, win, topRightZone, outHits, depth + 1);
    }
}

static void DAICGUpdateNativeTopRightViewerCountUI(long long exactCount) {
    if (exactCount <= 0 || ![DAIConfig shared].liveRealtimeViewerCountEnabled) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if ((now - gLastTopRightPatchTime) < 0.35) return;
    gLastTopRightPatchTime = now;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        CGFloat w = win.bounds.size.width;
        CGFloat topY = MAX(20.0, win.safeAreaInsets.top);
        // Native top-right online viewer pill sits right beside the top-right close 'X' button!
        CGRect topRightZone = CGRectMake(w * 0.58, topY - 2.0, w * 0.42 - 28.0, 50.0);
        NSMutableArray<UIView *> *hits = [NSMutableArray array];
        DAICGFindTopRightLiveCountViews(win, win, topRightZone, hits, 0);

        NSString *exactStr = [NSString stringWithFormat:@"%lld", exactCount];
        NSUInteger updated = 0;
        NSString *sampleCls = @"无";
        for (UIView *v in hits) {
            sampleCls = NSStringFromClass([v class]);
            if ([v isKindOfClass:[UILabel class]]) {
                UILabel *lbl = (UILabel *)v;
                lbl.text = exactStr;
                lbl.adjustsFontSizeToFitWidth = YES;
                lbl.minimumScaleFactor = 0.68;
                updated++;
            } else if ([v isKindOfClass:[UIButton class]]) {
                UIButton *btn = (UIButton *)v;
                [btn setTitle:exactStr forState:UIControlStateNormal];
                btn.titleLabel.adjustsFontSizeToFitWidth = YES;
                btn.titleLabel.minimumScaleFactor = 0.68;
                updated++;
            }
        }
        if (updated > 0) gLiveCountUpdatesApplied++;
        gLiveTopRightLabelStatus = [NSString stringWithFormat:@"实时=%lld, 命中控件=%lu (%@)",
                                    exactCount, (unsigned long)updated, sampleCls];
    });
}

static long long DAICGExtractExactOnlineCountFromStatsMsg(id msg) {
    if (!msg) return 0;
    for (NSString *k in @[@"total", @"displayValue", @"onlineCount", @"userCount", @"totalUser"]) {
        long long v = DAICGLong(DAICGKVC(msg, k));
        if (v > 0) return v;
    }
    return 0;
}

static void DAICGInstallLiveCountHooks(void) {
    if (gDAILiveCountInstalled) return;
    gDAILiveCountInstalled = YES;

    // 1. Inspect & hook HTSLiveRoomStatsMessage (confirmed active on 40.6.0!)
    Class statsCls = NSClassFromString(@"HTSLiveRoomStatsMessage");
    if (statsCls) {
        NSMutableArray<NSString *> *ps = [NSMutableArray array];
        unsigned int pc = 0;
        objc_property_t *pl = class_copyPropertyList(statsCls, &pc);
        for (unsigned int i = 0; i < pc && ps.count < 16; i++) {
            const char *pn = property_getName(pl[i]);
            if (pn) [ps addObject:[NSString stringWithUTF8String:pn]];
        }
        if (pl) free(pl);
        gLiveStatsPropsSummary = [ps componentsJoinedByString:@", "];

        // Force-resolve GPBMessage @dynamic getters before swizzling
        id dummy = nil;
        @try { dummy = [[statsCls alloc] init]; } @catch (NSException *e) {}
        if (dummy) {
            for (NSString *k in @[@"displayShort", @"displayMiddle", @"displayLong", @"displayValue", @"total"]) {
                @try { (void)[dummy valueForKey:k]; } @catch (NSException *e) {}
            }
        }
        for (NSString *dKey in @[@"displayShort", @"displayMiddle", @"displayLong"]) {
            SEL sD = NSSelectorFromString(dKey);
            Method mD = class_getInstanceMethod(statsCls, sD);
            if (!mD) continue;
            __block IMP origD = method_getImplementation(mD);
            IMP replD = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origD ? ((id (*)(id, SEL))origD)(selfObj, sD) : nil;
                if ([DAIConfig shared].liveRealtimeViewerCountEnabled && !tInRoomStatsHook) {
                    tInRoomStatsHook = YES;
                    long long exact = DAICGExtractExactOnlineCountFromStatsMsg(selfObj);
                    if (exact <= 0) exact = gLiveExactOnlineCount;
                    tInRoomStatsHook = NO;
                    if (exact > 0) {
                        gLiveExactOnlineCount = exact;
                        return [NSString stringWithFormat:@"%lld", exact];
                    }
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(statsCls, sD, NO, '@', "", replD);
            if (actual) { origD = actual; DAICGLogHook(@"HTSLiveRoomStatsMessage", dKey, YES, @"(原生人数文本)"); }
            else { imp_removeBlock(replD); }
        }
    }

    // 2. Also hook HTSLiveRoomUserSeqMessage totalStr / onlineUserForAnchor if present
    Class seqCls = NSClassFromString(@"HTSLiveRoomUserSeqMessage");
    if (seqCls) {
        id dummySeq = nil;
        @try { dummySeq = [[seqCls alloc] init]; } @catch (NSException *e) {}
        if (dummySeq) {
            for (NSString *k in @[@"total", @"totalStr", @"onlineUserForAnchor"]) {
                @try { (void)[dummySeq valueForKey:k]; } @catch (NSException *e) {}
            }
        }
        for (NSString *sk in @[@"totalStr", @"onlineUserForAnchor"]) {
            SEL sS = NSSelectorFromString(sk);
            Method mS = class_getInstanceMethod(seqCls, sS);
            if (!mS) continue;
            __block IMP origS = method_getImplementation(mS);
            IMP replS = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origS ? ((id (*)(id, SEL))origS)(selfObj, sS) : nil;
                if ([DAIConfig shared].liveRealtimeViewerCountEnabled && !tInRoomStatsHook) {
                    tInRoomStatsHook = YES;
                    long long exact = DAICGLong(DAICGKVC(selfObj, @"total"));
                    tInRoomStatsHook = NO;
                    if (exact > 0) {
                        gLiveExactOnlineCount = exact;
                        return [NSString stringWithFormat:@"%lld", exact];
                    }
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(seqCls, sS, NO, '@', "", replS);
            if (actual) { origS = actual; DAICGLogHook(@"HTSLiveRoomUserSeqMessage", sk, YES, @"(实时在线数)"); }
            else { imp_removeBlock(replS); }
        }
    }

    // 3. Ensure IESLiveIMMessageDispatcher shared observer is active even if Local Gift is OFF!
    [DAILiveLocalGift ensureLiveDispatcherObserverInstalled];
}

#pragma mark - Warm Amber Control Panel (防误触与直播人数)

@interface DAIConfirmGuardSettingsVC : UITableViewController
@end

@implementation DAIConfirmGuardSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"防误触与直播人数";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"防误触二次确认";
    if (section == 1) return @"直播间实时人数";
    return @"运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启对应开关后，点关注、点赞（含双击屏幕）或收藏时会先弹出确认框，有效防止刷视频时手滑误触；不会误拦顶部「关注」标签或个人主页关注数。";
    if (section == 1) return @"开启后直接将直播间右上角的原生人数显示改为精确实时在线人数（不再被模糊折叠为 1.2万 / 10万+），无需额外悬浮条。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return 1;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        if (indexPath.row == 0) {
            c.textLabel.text = @"关注二次确认";
            c.detailTextLabel.text = @"点击加号或主页关注按钮前弹窗确认";
            c.imageView.image = [DAITheme amberSymbol:@"person.badge.plus" tint:[DAITheme amberAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.confirmFollowEnabled target:self action:@selector(toggleFollow:)];
        } else if (indexPath.row == 1) {
            c.textLabel.text = @"点赞二次确认";
            c.detailTextLabel.text = @"点击红心或双击屏幕点赞前弹窗确认";
            c.imageView.image = [DAITheme amberSymbol:@"heart.fill" tint:[DAITheme coralDanger]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.confirmLikeEnabled target:self action:@selector(toggleLike:)];
        } else {
            c.textLabel.text = @"收藏二次确认";
            c.detailTextLabel.text = @"点击收藏星星按钮前弹窗确认";
            c.imageView.image = [DAITheme amberSymbol:@"star.fill" tint:[DAITheme amberLightText]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.confirmCollectEnabled target:self action:@selector(toggleCollect:)];
        }
        return c;
    }

    if (indexPath.section == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"直播显示实时人数";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"直接修改直播间右上角原生人数显示为精确数字";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"person.3.fill" tint:[DAITheme emeraldAccent]];
        c.accessoryView = [DAITheme amberSwitchOn:cfg.liveRealtimeViewerCountEnabled target:self action:@selector(toggleLiveCount:)];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看当前抖音 / 41.6.0 防误触与实时人数自检日志";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"checkmark.seal.fill" tint:[DAITheme emeraldAccent]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleFollow:(UISwitch *)sw {
    [DAIConfig shared].confirmFollowEnabled = sw.on;
    if (sw.on) [DAIConfirmGuard installIfNeeded];
}
- (void)toggleLike:(UISwitch *)sw {
    [DAIConfig shared].confirmLikeEnabled = sw.on;
    if (sw.on) [DAIConfirmGuard installIfNeeded];
}
- (void)toggleCollect:(UISwitch *)sw {
    [DAIConfig shared].confirmCollectEnabled = sw.on;
    if (sw.on) [DAIConfirmGuard installIfNeeded];
}
- (void)toggleLiveCount:(UISwitch *)sw {
    [DAIConfig shared].liveRealtimeViewerCountEnabled = sw.on;
    if (sw.on) [DAIConfirmGuard installIfNeeded];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2) {
        NSString *rep = [DAIConfirmGuard hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"防误触与直播人数 · 当前抖音 / 41.6.0 自检" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAIConfirmGuard

+ (void)installIfNeeded {
    DAIConfig *cfg = [DAIConfig shared];
    if (cfg.confirmFollowEnabled || cfg.confirmLikeEnabled || cfg.confirmCollectEnabled) {
        DAICGInstallConfirmHooks();
    }
    if (cfg.liveRealtimeViewerCountEnabled) {
        DAICGInstallLiveCountHooks();
    }
}

+ (BOOL)hasAnyConfirmEnabled {
    DAIConfig *cfg = [DAIConfig shared];
    return cfg.confirmFollowEnabled || cfg.confirmLikeEnabled || cfg.confirmCollectEnabled;
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (cfg.confirmFollowEnabled)  [parts addObject:@"关注确认"];
    if (cfg.confirmLikeEnabled)    [parts addObject:@"点赞确认"];
    if (cfg.confirmCollectEnabled) [parts addObject:@"收藏确认"];
    if (cfg.liveRealtimeViewerCountEnabled) [parts addObject:@"直播实时人数"];
    if (parts.count == 0) return @"关注 / 点赞 / 收藏二次确认 · 直播实时人数";
    return [NSString stringWithFormat:@"已开启：%@", [parts componentsJoinedByString:@" / "]];
}

+ (void)observeLiveDispatchedMessage:(id)msg fromDispatcher:(id)dispatcher {
    if (![DAIConfig shared].liveRealtimeViewerCountEnabled) return;
    if (dispatcher) {
        uintptr_t addr = (uintptr_t)(__bridge void *)dispatcher;
        if (addr != gLastLiveCountDispatcherAddr) {
            gLastLiveCountDispatcherAddr = addr;
            gLiveExactOnlineCount = 0;
        }
    }
    if (!msg) return;
    NSString *cn = NSStringFromClass([msg class]);
    if ([cn isEqualToString:@"HTSLiveRoomStatsMessage"]) {
        long long total = DAICGLong(DAICGKVC(msg, @"total"));
        long long dval = DAICGLong(DAICGKVC(msg, @"displayValue"));
        long long exact = total > 0 ? total : dval;
        tInRoomStatsHook = YES;
        NSString *rawShort = DAICGStr(DAICGKVC(msg, @"displayShort"));
        tInRoomStatsHook = NO;
        gLiveLastStatsSample = [NSString stringWithFormat:@"RoomStats(total=%lld, displayValue=%lld, rawShort=%@)",
                                total, dval, rawShort];
        if (exact > 0) {
            gLiveExactOnlineCount = exact;
            DAICGUpdateNativeTopRightViewerCountUI(exact);
        }
    } else if ([cn isEqualToString:@"HTSLiveRoomUserSeqMessage"]) {
        long long total = DAICGLong(DAICGKVC(msg, @"total"));
        if (total > 0) {
            gLiveExactOnlineCount = total;
            gLiveLastStatsSample = [NSString stringWithFormat:@"UserSeq(total=%lld, onlineAnchor=%@)",
                                    total, DAICGStr(DAICGKVC(msg, @"onlineUserForAnchor"))];
            DAICGUpdateNativeTopRightViewerCountUI(total);
        }
    } else if ([cn isEqualToString:@"HTSLiveRoomRankMessage"]) {
        long long total = DAICGLong(DAICGKVC(msg, @"total")) ?: DAICGLong(DAICGKVC(msg, @"onlineCount"));
        if (total > 0) {
            gLiveExactOnlineCount = total;
            DAICGUpdateNativeTopRightViewerCountUI(total);
        }
    }
}

+ (NSString *)hookDiagnosticReport {
    DAICGInitOnce();
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 防误触与直播人数自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"关注确认:%@ · 点赞确认:%@ · 收藏确认:%@ · 直播实时人数:%@\n",
     cfg.confirmFollowEnabled ? @"开" : @"关",
     cfg.confirmLikeEnabled ? @"开" : @"关",
     cfg.confirmCollectEnabled ? @"开" : @"关",
     cfg.liveRealtimeViewerCountEnabled ? @"开" : @"关"];
    [out appendFormat:@"实时在线数：%lld · 右上角刷新次数：%lu\n", gLiveExactOnlineCount, (unsigned long)gLiveCountUpdatesApplied];
    if (gLiveTopRightLabelStatus.length > 0) {
        [out appendFormat:@"右上角原生控件：%@\n", gLiveTopRightLabelStatus];
    }
    if (gLiveLastStatsSample.length > 0) {
        [out appendFormat:@"最近直播人数包：%@\n", gLiveLastStatsSample];
    }
    if (gLiveStatsPropsSummary.length > 0) {
        [out appendFormat:@"RoomStats字段：%@\n", gLiveStatsPropsSummary];
    }
    os_unfair_lock_lock(&gDAIConfirmLock);
    if (gRecentTapTraces.count > 0) {
        [out appendFormat:@"最近拦截记录：\n%@\n", [gRecentTapTraces componentsJoinedByString:@"\n"]];
    }
    [out appendFormat:@"已挂载节点 (%lu 项)：\n", (unsigned long)gConfirmHookLogs.count];
    for (NSString *line in gConfirmHookLogs) {
        [out appendFormat:@"%@\n", line];
    }
    os_unfair_lock_unlock(&gDAIConfirmLock);
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIConfirmGuardSettingsVC alloc] init];
}

@end
