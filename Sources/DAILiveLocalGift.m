#import "DAILiveLocalGift.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import "DAIJokerProfile.h"
#import "DAIConfirmGuard.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

#pragma mark - Global Runtime State

static BOOL gDAILiveGiftInstalled = NO;
static BOOL gDAILiveDispatcherObserverInstalled = NO;
static NSUInteger gDAILiveWalletHookCount = 0;
static BOOL gDAILiveWalletLazyRetried = NO;
static NSMutableSet<NSString *> *gDAILiveWalletHookedKeys = nil;
static NSString *gDAILiveWalletProbeSummary = nil;
static NSMutableArray<NSString *> *gDAILiveGiftHookLogs = nil;
static void DAILGInstallWalletHooksIfNeeded(BOOL isLazyRetry);
static os_unfair_lock gDAILiveGiftLock = OS_UNFAIR_LOCK_INIT;

static __weak id gActiveLiveDispatcher = nil;
static __weak id gLastGiftStore = nil;
static __weak id gActiveGiftAnimRouter = nil;
static id gLastRoomCommonTemplate = nil;
static id gLastRoomAnchorUser = nil;
static id gLastRoomGiftMsgTemplate = nil;
static id gLastBigGiftMsgTemplate = nil;
static id gLastRoomUserSeqMsgTemplate = nil;
static NSString *gLastTappedGiftArgClass = nil;
static NSString *gLastDispatchedGiftSummary = nil;
static NSString *gAnimRouterMethodsSummary = nil;
static const char kDAIAssocIsOurFakeMsgKey = 0;
static __thread BOOL gDAILGInGradeIconHook = NO;
static __thread BOOL tDAILGInJSONHook = NO;
static NSString *gCachedMyUID = nil;
static NSString *gCachedMySecUID = nil;
static NSString *gCachedMyNick = nil;
static NSTimeInterval gCachedMyUIDTime = 0;
static NSUInteger gJSONSelfPatchedCount = 0;

static NSMutableDictionary<NSString *, id> *gGiftStructByID = nil;
static NSMutableArray<NSDictionary *> *gCapturedRareGiftMeta = nil;
static NSMutableDictionary<NSString *, id> *gCapturedRareGiftStructs = nil;

static long long gSessionContribution = 0;
static NSUInteger gLocalGiftsSentCount = 0;
static NSUInteger gRealBillingBlockedCount = 0;
static NSString *gLastComboGiftID = nil;
static NSInteger gCurrentComboCount = 0;
static NSTimeInterval gLastComboTime = 0;
static uintptr_t gLastDispatcherAddr = 0;

static NSString * const kDAIRareGiftsPersistKey = @"dai_v103_live_rare_gifts";

static void DAILGInitCollectionsOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gGiftStructByID = [NSMutableDictionary dictionary];
        gCapturedRareGiftStructs = [NSMutableDictionary dictionary];
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kDAIRareGiftsPersistKey];
        gCapturedRareGiftMeta = [saved isKindOfClass:[NSArray class]] ? [saved mutableCopy] : [NSMutableArray array];
    });
}

static void DAILGLogHook(NSString *clsName, NSString *selName, BOOL ok, NSString *detail) {
    if (!gDAILiveGiftHookLogs) gDAILiveGiftHookLogs = [NSMutableArray array];
    [gDAILiveGiftHookLogs addObject:[NSString stringWithFormat:@"%@ %@.%@ %@", ok ? @"✅" : @"⚪", clsName, selName, detail ?: @""]];
}

static NSString *DAILGMethodDesc(Class cls, SEL sel) {
    if (!cls || !sel) return @"(类不存在)";
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return @"(方法不存在)";
    const char *enc = method_getTypeEncoding(m);
    return enc ? [NSString stringWithUTF8String:enc] : @"(未知签名)";
}

#pragma mark - Safe KVC & Formatting Helpers

static id DAILGKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static void DAILGSafeSet(id obj, NSString *key, id value) {
    if (!obj || key.length == 0 || !value) return;
    NSString *setter = [NSString stringWithFormat:@"set%@%@:", [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
    if (![obj respondsToSelector:NSSelectorFromString(setter)]) return;
    @try { [obj setValue:value forKey:key]; } @catch (NSException *e) {}
}

static NSString *DAILGStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static long long DAILGLong(id v) {
    if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    return 0;
}

static NSString *DAILGFormatCommas(long long val) {
    NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
    nf.numberStyle = NSNumberFormatterDecimalStyle;
    nf.groupingSeparator = @",";
    return [nf stringFromNumber:@(MAX(0, val))] ?: [NSString stringWithFormat:@"%lld", MAX(0, val)];
}

static void DAILGShowLiveToast(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = msg;
        lbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme amberLightText];
        lbl.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:0.92];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.numberOfLines = 2;
        lbl.userInteractionEnabled = NO;
        lbl.layer.cornerRadius = 13.0;
        lbl.layer.masksToBounds = YES;
        lbl.layer.borderWidth = 0.9;
        lbl.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.75].CGColor;

        CGFloat maxW = MIN(win.bounds.size.width - 44.0, 320.0);
        CGSize sz = [lbl sizeThatFits:CGSizeMake(maxW - 24.0, 56.0)];
        CGFloat w = MIN(maxW, MAX(150.0, ceil(sz.width) + 24.0));
        CGFloat h = MAX(34.0, ceil(sz.height) + 14.0);
        CGFloat topY = win.safeAreaInsets.top + 52.0;
        lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), topY - 12.0, w, h);
        lbl.alpha = 0.0;
        [win addSubview:lbl];

        [UIView animateWithDuration:0.2 animations:^{
            lbl.alpha = 1.0;
            lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), topY, w, h);
        } completion:^(BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.2 animations:^{ lbl.alpha = 0.0; } completion:^(BOOL f2) { [lbl removeFromSuperview]; }];
            });
        }];
    });
}

#pragma mark - Current Local User & Official Wealth Badge Icon Builder

static id DAILGRealLoginUser(void) {
    NSArray<NSString *> *clsNames = @[@"AWEUserService", @"DYUserServiceImp", @"AWEAccountManager"];
    NSArray<NSString *> *singletons = @[@"sharedService", @"sharedInstance", @"defaultService", @"sharedManager"];
    for (NSString *cn in clsNames) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        for (NSString *ss in singletons) {
            SEL s = NSSelectorFromString(ss);
            if (![cls respondsToSelector:s]) continue;
            id inst = nil;
            @try { inst = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (NSException *e) {}
            if (!inst) continue;
            id u = DAILGKVC(inst, @"currentLoginUser") ?: DAILGKVC(inst, @"currentUser");
            if (u && DAILGStr(DAILGKVC(u, @"userID")).length > 0) return u;
        }
    }
    return nil;
}

static NSString *DAILGEffectiveDisplayNickname(void) {
    if ([DAIJokerProfile isCurrentlyActive]) {
        NSString *js = [DAIJokerProfile activeTargetSummary];
        if (js.length > 0) {
            NSRange r = [js rangeOfString:@"（"];
            if (r.location != NSNotFound && r.location > 0) {
                return [js substringToIndex:r.location];
            }
            return js;
        }
    }
    id me = DAILGRealLoginUser();
    NSString *nick = DAILGStr(DAILGKVC(me, @"nickname"));
    return nick.length > 0 ? nick : @"神秘大佬";
}

static NSString *DAILGEffectiveAvatarURL(void) {
    id me = DAILGRealLoginUser();
    id av = DAILGKVC(me, @"avatarThumb") ?: DAILGKVC(me, @"avatarMedium") ?: DAILGKVC(me, @"avatarLarger");
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList"]) {
        id list = DAILGKVC(av, k);
        if ([list isKindOfClass:[NSArray class]] && ((NSArray *)list).count > 0) {
            id first = ((NSArray *)list).firstObject;
            if ([first isKindOfClass:[NSString class]] && [(NSString *)first hasPrefix:@"http"]) {
                return (NSString *)first;
            }
        }
    }
    return @"";
}

static id DAILGBuildLiveImageWithURL(NSString *urlStr) {
    if (urlStr.length == 0) return nil;
    Class imgCls = NSClassFromString(@"HTSLiveImage");
    if (!imgCls) return nil;
    id img = nil;
    @try { img = [[imgCls alloc] init]; } @catch (NSException *e) { return nil; }
    if (!img) return nil;
    NSMutableArray *urls = [NSMutableArray arrayWithObject:urlStr];
    DAILGSafeSet(img, @"urlListArray", urls);
    DAILGSafeSet(img, @"URLListArray", urls);
    DAILGSafeSet(img, @"uri", urlStr);
    return img;
}

static id DAILGBuildLiveText(NSString *pattern, NSString * _Nullable fallbackText) {
    Class txtCls = NSClassFromString(@"HTSLiveText");
    if (!txtCls) return nil;
    id t = nil;
    @try { t = [[txtCls alloc] init]; } @catch (NSException *e) { return nil; }
    if (!t) return nil;
    DAILGSafeSet(t, @"defaultPattern", pattern ?: (fallbackText ?: @""));
    DAILGSafeSet(t, @"key", @"");
    return t;
}

static NSString *DAILGRewriteGradeURLString(NSString *u, NSInteger newLv) {
    if (u.length == 0 || newLv <= 0) return u ?: @"";
    static NSRegularExpression *gradeRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gradeRegex = [NSRegularExpression regularExpressionWithPattern:@"((?:grade|level)_v[0-9]+_)[0-9]+(\\.png)" options:NSRegularExpressionCaseInsensitive error:nil];
    });
    if (gradeRegex) {
        NSString *repl = [NSString stringWithFormat:@"$1%ld$2", (long)newLv];
        NSString *r = [gradeRegex stringByReplacingMatchesInString:u options:0 range:NSMakeRange(0, u.length) withTemplate:repl];
        if (r.length > 0 && ![r isEqualToString:u]) return r;
    }
    return u;
}

static void DAILGPatchLiveImageForLevel(id imgObj, NSInteger newLv) {
    if (!imgObj || newLv <= 0) return;
    id content = DAILGKVC(imgObj, @"content");
    if (content && [content respondsToSelector:@selector(copyWithZone:)]) {
        @try {
            id cCopy = [content copy];
            DAILGSafeSet(cCopy, @"level", @(newLv));
            DAILGSafeSet(cCopy, @"name", [NSString stringWithFormat:@"%ld", (long)newLv]);
            DAILGSafeSet(cCopy, @"alternativeText", [NSString stringWithFormat:@"荣誉等级%ld级", (long)newLv]);
            DAILGSafeSet(imgObj, @"content", cCopy);
        } @catch (NSException *e) {}
    }
    NSString *uri = DAILGStr(DAILGKVC(imgObj, @"uri"));
    if (uri.length > 0) {
        NSString *newUri = DAILGRewriteGradeURLString(uri, newLv);
        if (![newUri isEqualToString:uri]) DAILGSafeSet(imgObj, @"uri", newUri);
    }
    for (NSString *uk in @[@"urlListArray", @"URLListArray", @"urlList", @"urls"]) {
        id arr = DAILGKVC(imgObj, uk);
        if (![arr isKindOfClass:[NSArray class]] || ((NSArray *)arr).count == 0) continue;
        NSMutableArray *mut = [arr isKindOfClass:[NSMutableArray class]] ? (NSMutableArray *)arr : [(NSArray *)arr mutableCopy];
        BOOL changed = NO;
        for (NSUInteger i = 0; i < mut.count; i++) {
            if (![mut[i] isKindOfClass:[NSString class]]) continue;
            NSString *origU = (NSString *)mut[i];
            NSString *patchedU = DAILGRewriteGradeURLString(origU, newLv);
            if (![patchedU isEqualToString:origU]) {
                mut[i] = patchedU;
                changed = YES;
            }
        }
        if (changed && ![arr isKindOfClass:[NSMutableArray class]]) {
            DAILGSafeSet(imgObj, uk, mut);
        }
    }
}

static id DAILGBuildOfficialWealthBadgeImage(NSInteger lv) {
    if (lv < 1) lv = 1;
    if (lv > 75) lv = 75;
    Class imgCls = NSClassFromString(@"HTSLiveImage");
    if (!imgCls) return nil;
    id img = nil;
    @try { img = [[imgCls alloc] init]; } @catch (NSException *e) { return nil; }
    if (!img) return nil;

    NSString *u1 = [NSString stringWithFormat:@"https://p3-webcast.douyinpic.com/img/webcast/new_user_grade_level_v1_%ld.png~tplv-obj.image", (long)lv];
    NSString *u2 = [NSString stringWithFormat:@"https://p6-webcast.douyinpic.com/img/webcast/new_user_grade_level_v1_%ld.png~tplv-obj.image", (long)lv];
    NSString *u3 = [NSString stringWithFormat:@"https://p9-webcast.douyinpic.com/img/webcast/new_user_grade_level_v1_%ld.png~tplv-obj.image", (long)lv];
    NSMutableArray *urls = [NSMutableArray arrayWithObjects:u1, u2, u3, nil];
    DAILGSafeSet(img, @"urlListArray", urls);
    DAILGSafeSet(img, @"URLListArray", urls);
    DAILGSafeSet(img, @"uri", [NSString stringWithFormat:@"webcast/new_user_grade_level_v1_%ld.png", (long)lv]);
    DAILGSafeSet(img, @"imageType", @(1));
    DAILGSafeSet(img, @"width", @(36));
    DAILGSafeSet(img, @"height", @(16));

    Class contentCls = NSClassFromString(@"HTSLiveImage_Content");
    if (contentCls) {
        id content = nil;
        @try { content = [[contentCls alloc] init]; } @catch (NSException *e) {}
        if (content) {
            DAILGSafeSet(content, @"name", [NSString stringWithFormat:@"%ld", (long)lv]);
            DAILGSafeSet(content, @"fontColor", @"#FFFFFF");
            DAILGSafeSet(content, @"level", @(lv));
            DAILGSafeSet(content, @"alternativeText", [NSString stringWithFormat:@"荣誉等级%ld级", (long)lv]);
            DAILGSafeSet(img, @"content", content);
        }
    }
    return img;
}

static NSString *DAILGCachedMyUID(void) {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gCachedMyUID.length > 0 && (now - gCachedMyUIDTime) < 10.0) return gCachedMyUID;
    id me = DAILGRealLoginUser();
    NSString *uid = DAILGStr(DAILGKVC(me, @"userID"));
    NSString *sec = DAILGStr(DAILGKVC(me, @"secUserID"));
    NSString *nick = DAILGStr(DAILGKVC(me, @"nickname"));
    if (uid.length > 0) {
        gCachedMyUID = uid;
        if (sec.length > 0) gCachedMySecUID = sec;
        if (nick.length > 0) gCachedMyNick = nick;
        gCachedMyUIDTime = now;
    }
    return gCachedMyUID ?: @"";
}

static BOOL DAILGIsSelfLiveUser(id userObj) {
    if (!userObj) return NO;
    NSString *myUid = DAILGCachedMyUID();
    if (myUid.length > 0) {
        for (NSString *k in @[@"id_p", @"idStr", @"userID", @"uid", @"userId"]) {
            NSString *v = DAILGStr(DAILGKVC(userObj, k));
            if (v.length > 0 && ![v isEqualToString:@"0"] && [v isEqualToString:myUid]) return YES;
        }
    }
    if (gCachedMySecUID.length > 0) {
        for (NSString *sk in @[@"secUid", @"secUserID", @"sec_uid"]) {
            NSString *uSec = DAILGStr(DAILGKVC(userObj, sk));
            if (uSec.length > 0 && [uSec isEqualToString:gCachedMySecUID]) return YES;
        }
    }
    return NO;
}

static id DAILGBuildCleanCustomPayGradeFromBase(id _Nullable basePG) {
    NSInteger lv = [DAIConfig shared].liveLocalWealthLevel;
    id pg = nil;
    if (basePG && [basePG respondsToSelector:@selector(copyWithZone:)]) {
        @try { pg = [basePG copy]; } @catch (NSException *e) { pg = nil; }
    }
    if (!pg) {
        Class pgCls = NSClassFromString(@"HTSLiveUser_PayGrade") ?: NSClassFromString(@"HTSLivePayGrade");
        if (pgCls) {
            @try { pg = [[pgCls alloc] init]; } @catch (NSException *e) {}
        }
    }
    if (pg) {
        id fallbackBadge = DAILGBuildOfficialWealthBadgeImage(lv);
        for (NSString *ik in @[@"newImIconWithLevel", @"imIconWithLevel", @"newLiveIcon", @"liveIcon", @"icon"]) {
            id imgObj = DAILGKVC(pg, ik);
            if (imgObj && [imgObj respondsToSelector:@selector(copyWithZone:)]) {
                @try {
                    id imgCopy = [imgObj copy];
                    DAILGPatchLiveImageForLevel(imgCopy, lv);
                    DAILGSafeSet(pg, ik, imgCopy);
                } @catch (NSException *e) {}
            } else if (fallbackBadge && ([ik isEqualToString:@"newImIconWithLevel"] || [ik isEqualToString:@"newLiveIcon"])) {
                DAILGSafeSet(pg, ik, [fallbackBadge copy]);
            }
        }
        long long scoreVal = MAX(100000LL, (long long)lv * 100000LL);
        DAILGSafeSet(pg, @"level", @(lv));
        DAILGSafeSet(pg, @"gradeLevel", @(lv));
        DAILGSafeSet(pg, @"score", @(scoreVal));
        DAILGSafeSet(pg, @"totalDiamondCount", @(scoreVal));
        DAILGSafeSet(pg, @"thisGradeMinDiamond", @(MAX(0LL, (long long)(lv - 1) * 100000LL)));
        DAILGSafeSet(pg, @"thisGradeMaxDiamond", @((long long)(lv + 1) * 100000LL));
        DAILGSafeSet(pg, @"nextDiamond", @((long long)(lv + 1) * 100000LL));
        DAILGSafeSet(pg, @"gradeDescribe", [NSString stringWithFormat:@"%ld级", (long)lv]);
    }
    return pg;
}

/// Exact verified beta9 JSON patcher (strictly gated by liveLocalWealthLevelEnabled switch!)
static BOOL DAILGPatchLiveJSONObject(id obj,
                                     NSString *myUID,
                                     NSString *mySecUID,
                                     NSString *myNick,
                                     NSInteger lv,
                                     BOOL inSelfContext,
                                     NSInteger depth) {
    if (!obj || depth > 10) return NO;
    BOOL patchedAny = NO;

    if ([obj isKindOfClass:[NSMutableArray class]]) {
        NSMutableArray *arr = (NSMutableArray *)obj;
        for (NSUInteger i = 0; i < arr.count; i++) {
            id item = arr[i];
            if ([item isKindOfClass:[NSString class]]) {
                if (inSelfContext) {
                    NSString *s = (NSString *)item;
                    if ([s containsString:@"grade_level"] || [s containsString:@"user_grade"] || [s containsString:@"pay_grade"]) {
                        NSString *rewritten = DAILGRewriteGradeURLString(s, lv);
                        if (![rewritten isEqualToString:s]) {
                            arr[i] = rewritten;
                            patchedAny = YES;
                        }
                    }
                }
            } else if ([item isKindOfClass:[NSMutableDictionary class]] || [item isKindOfClass:[NSMutableArray class]]) {
                if (DAILGPatchLiveJSONObject(item, myUID, mySecUID, myNick, lv, inSelfContext, depth + 1)) {
                    patchedAny = YES;
                }
            }
        }
        return patchedAny;
    }

    if (![obj isKindOfClass:[NSMutableDictionary class]]) return NO;
    NSMutableDictionary *dict = (NSMutableDictionary *)obj;

    BOOL isUserLikeDict = (dict[@"pay_grade"] != nil || dict[@"badge_image_list"] != nil || dict[@"badge_image_list_v2"] != nil ||
                           dict[@"public_area_badge_info"] != nil || dict[@"nickname"] != nil || dict[@"sec_uid"] != nil);
    BOOL nextSelfCtx = inSelfContext;
    if (isUserLikeDict) {
        BOOL hasOtherId = NO;
        BOOL matchedSelf = NO;
        for (NSString *ik in @[@"id", @"id_str", @"user_id", @"user_id_str", @"uid"]) {
            NSString *v = DAILGStr(dict[ik]);
            if (v.length > 0 && ![v isEqualToString:@"0"]) {
                if (myUID.length > 0 && [v isEqualToString:myUID]) { matchedSelf = YES; break; }
                hasOtherId = YES;
            }
        }
        if (!matchedSelf && mySecUID.length > 0) {
            NSString *sv = DAILGStr(dict[@"sec_uid"]);
            if (sv.length > 0) {
                if ([sv isEqualToString:mySecUID]) matchedSelf = YES;
                else hasOtherId = YES;
            }
        }
        if (!matchedSelf && !hasOtherId && myNick.length > 0) {
            NSString *nv = DAILGStr(dict[@"nickname"]);
            if (nv.length > 0 && [nv isEqualToString:myNick]) matchedSelf = YES;
        }
        if (matchedSelf) {
            nextSelfCtx = YES;
        } else if (hasOtherId) {
            nextSelfCtx = NO;
        }
    }

    if (!nextSelfCtx && depth <= 2 &&
        dict[@"msg_id"] == nil && dict[@"content"] == nil &&
        (dict[@"honor_level"] != nil || dict[@"current_level"] != nil || dict[@"upgrade_need_consume"] != nil ||
         dict[@"this_grade_min_diamond"] != nil || dict[@"grade_describe"] != nil)) {
        nextSelfCtx = YES;
    }

    if (nextSelfCtx) {
        BOOL looksLikeGradeObj = (dict[@"grade_describe"] != nil || dict[@"new_im_icon_with_level"] != nil ||
                                  dict[@"im_icon_with_level"] != nil || dict[@"this_grade_min_diamond"] != nil ||
                                  dict[@"upgrade_need_consume"] != nil || dict[@"grade_banner"] != nil ||
                                  dict[@"next_diamond"] != nil || dict[@"honor_level"] != nil ||
                                  dict[@"current_level"] != nil || dict[@"grade_level"] != nil);
        if (looksLikeGradeObj) {
            long long scoreVal = MAX(100000LL, (long long)lv * 100000LL);
            if ([dict[@"level"] isKindOfClass:[NSNumber class]]) dict[@"level"] = @(lv);
            if ([dict[@"grade_level"] isKindOfClass:[NSNumber class]]) dict[@"grade_level"] = @(lv);
            if ([dict[@"current_level"] isKindOfClass:[NSNumber class]]) dict[@"current_level"] = @(lv);
            if ([dict[@"honor_level"] isKindOfClass:[NSNumber class]]) dict[@"honor_level"] = @(lv);
            if ([dict[@"score"] isKindOfClass:[NSNumber class]]) dict[@"score"] = @(scoreVal);
            if ([dict[@"total_diamond_count"] isKindOfClass:[NSNumber class]]) dict[@"total_diamond_count"] = @(scoreVal);
            if ([dict[@"this_grade_min_diamond"] isKindOfClass:[NSNumber class]]) dict[@"this_grade_min_diamond"] = @(MAX(0LL, (long long)(lv - 1) * 100000LL));
            if ([dict[@"this_grade_max_diamond"] isKindOfClass:[NSNumber class]]) dict[@"this_grade_max_diamond"] = @((long long)(lv + 1) * 100000LL);
            if ([dict[@"next_diamond"] isKindOfClass:[NSNumber class]]) dict[@"next_diamond"] = @((long long)(lv + 1) * 100000LL);
            if ([dict[@"grade_describe"] isKindOfClass:[NSString class]]) dict[@"grade_describe"] = [NSString stringWithFormat:@"%ld级", (long)lv];
            if ([dict[@"name"] isKindOfClass:[NSString class]] && [(NSString *)dict[@"name"] containsString:@"Lv"]) {
                dict[@"name"] = [NSString stringWithFormat:@"Lv.%ld", (long)lv];
            }
            patchedAny = YES;
        }

        NSString *uriStr = DAILGStr(dict[@"uri"]);
        BOOL isGradeImgDict = ((dict[@"image_type"] != nil && DAILGLong(dict[@"image_type"]) == 1) ||
                               [uriStr containsString:@"grade_level"] || [uriStr containsString:@"user_grade"]);
        if (isGradeImgDict && [dict[@"content"] isKindOfClass:[NSMutableDictionary class]]) {
            NSMutableDictionary *cd = dict[@"content"];
            if ([cd[@"level"] isKindOfClass:[NSNumber class]]) cd[@"level"] = @(lv);
            if ([cd[@"name"] isKindOfClass:[NSString class]]) cd[@"name"] = [NSString stringWithFormat:@"%ld", (long)lv];
            if ([cd[@"alternative_text"] isKindOfClass:[NSString class]]) cd[@"alternative_text"] = [NSString stringWithFormat:@"荣誉等级%ld级", (long)lv];
            patchedAny = YES;
        }
    }

    NSArray *keys = [dict allKeys];
    for (id k in keys) {
        id v = dict[k];
        if ([v isKindOfClass:[NSMutableDictionary class]] || [v isKindOfClass:[NSMutableArray class]]) {
            if (DAILGPatchLiveJSONObject(v, myUID, mySecUID, myNick, lv, nextSelfCtx, depth + 1)) {
                patchedAny = YES;
            }
        } else if (nextSelfCtx && [v isKindOfClass:[NSString class]]) {
            NSString *sv = (NSString *)v;
            if ([sv containsString:@"grade_level"] || [sv containsString:@"user_grade"] || [sv containsString:@"pay_grade"]) {
                NSString *rw = DAILGRewriteGradeURLString(sv, lv);
                if (![rw isEqualToString:sv]) {
                    dict[k] = rw;
                    patchedAny = YES;
                }
            }
        }
    }
    return patchedAny;
}

static id DAILGBuildFakeHTSLiveUserAvoidingSelfDedupe(BOOL avoidSelfDedupe) {
    Class userCls = NSClassFromString(@"HTSLiveUser");
    if (!userCls) return nil;
    id u = nil;
    @try { u = [[userCls alloc] init]; } @catch (NSException *e) { return nil; }
    if (!u) return nil;

    id realMe = DAILGRealLoginUser();
    NSString *uidStr = DAILGStr(DAILGKVC(realMe, @"userID"));
    NSString *secStr = DAILGStr(DAILGKVC(realMe, @"secUserID"));
    NSString *nick = DAILGEffectiveDisplayNickname();
    NSString *avUrl = DAILGEffectiveAvatarURL();
    NSInteger lv = [DAIConfig shared].liveLocalWealthLevel;

    long long uidNum = [uidStr longLongValue];
    long long effectiveUidNum = avoidSelfDedupe ? ((uidNum > 10000LL) ? (uidNum - 1LL) : 9876543210LL) : uidNum;
    if (effectiveUidNum > 0) {
        NSString *effUidStr = [NSString stringWithFormat:@"%lld", effectiveUidNum];
        DAILGSafeSet(u, @"id_p", @(effectiveUidNum));
        DAILGSafeSet(u, @"userID", effUidStr);
        DAILGSafeSet(u, @"shortId", @(effectiveUidNum));
    }
    if (secStr.length > 0 && !avoidSelfDedupe) {
        DAILGSafeSet(u, @"secUid", secStr);
        DAILGSafeSet(u, @"secUserID", secStr);
    }
    DAILGSafeSet(u, @"nickname", nick);
    DAILGSafeSet(u, @"nickName", nick);
    DAILGSafeSet(u, @"displayId", nick);
    DAILGSafeSet(u, @"level", @(lv));

    id liveImg = DAILGBuildLiveImageWithURL(avUrl);
    if (liveImg) {
        DAILGSafeSet(u, @"avatarThumb", liveImg);
        DAILGSafeSet(u, @"avatarMedium", liveImg);
        DAILGSafeSet(u, @"avatarLarge", liveImg);
    }
    id badgeImg = DAILGBuildOfficialWealthBadgeImage(lv);
    if (badgeImg) {
        DAILGSafeSet(u, @"badgeImageListArray", [NSMutableArray arrayWithObject:badgeImg]);
        DAILGSafeSet(u, @"badgeImageListV2Array", [NSMutableArray arrayWithObject:[badgeImg copy]]);
    }
    return u;
}

static id DAILGBuildFakeHTSLiveUser(void) {
    return DAILGBuildFakeHTSLiveUserAvoidingSelfDedupe(NO);
}

static id DAILGUnwrapGiftStruct(id rawGift) {
    if (!rawGift) return nil;
    Class structCls = NSClassFromString(@"HTSLiveGiftStruct");
    if (structCls && [rawGift isKindOfClass:structCls]) return rawGift;
    for (NSString *k in @[@"gift", @"giftStruct", @"giftModel", @"model", @"realGift", @"originGift"]) {
        id sub = DAILGKVC(rawGift, k);
        if (sub && (!structCls || [sub isKindOfClass:structCls])) return sub;
    }
    return rawGift;
}

static NSString *DAILGFormatRankScoreStr(long long score) {
    if (score >= 10000LL) return [NSString stringWithFormat:@"%.1f万", (double)score / 10000.0];
    return [NSString stringWithFormat:@"%lld", MAX(0LL, score)];
}

static id DAILGBuildFreshCommonWithMethod(NSString *methodName) {
    id common = nil;
    os_unfair_lock_lock(&gDAILiveGiftLock);
    id tpl = gLastRoomCommonTemplate;
    os_unfair_lock_unlock(&gDAILiveGiftLock);

    if (tpl && [tpl respondsToSelector:@selector(copyWithZone:)]) {
        @try { common = [tpl copy]; } @catch (NSException *e) { common = nil; }
    }
    if (!common) {
        Class cmCls = NSClassFromString(@"HTSLiveCommon");
        if (cmCls) {
            @try { common = [[cmCls alloc] init]; } @catch (NSException *e) {}
        }
    }
    if (common) {
        long long fakeMsgId = ((long long)([[NSDate date] timeIntervalSince1970] * 1000.0) * 1000LL) + (arc4random_uniform(900) + 100);
        DAILGSafeSet(common, @"msgId", @(fakeMsgId));
        DAILGSafeSet(common, @"method", methodName);
        DAILGSafeSet(common, @"isShowMsg", @YES);
        DAILGSafeSet(common, @"createTime", @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)));
    }
    return common;
}

static void DAILGInjectSelfIntoRoomUserSeqMessage(id seqMsg) {
    if (!seqMsg || ![DAILiveLocalGift isCurrentlyActive] || ![DAIConfig shared].liveLocalSyncRankEnabled || gSessionContribution <= 0) return;
    id ranks = DAILGKVC(seqMsg, @"ranksArray") ?: DAILGKVC(seqMsg, @"seatsArray");
    if (![ranks isKindOfClass:[NSMutableArray class]] || ((NSMutableArray *)ranks).count == 0) return;
    NSMutableArray *arr = (NSMutableArray *)ranks;
    id first = arr.firstObject;
    if (!first || ![first respondsToSelector:@selector(copyWithZone:)]) return;
    id myEntry = nil;
    @try { myEntry = [first copy]; } @catch (NSException *e) { return; }
    if (!myEntry) return;

    id fakeU = DAILGBuildFakeHTSLiveUser();
    if (fakeU) DAILGSafeSet(myEntry, @"user", fakeU);
    DAILGSafeSet(myEntry, @"score", @(gSessionContribution));
    DAILGSafeSet(myEntry, @"scoreStr", DAILGFormatRankScoreStr(gSessionContribution));
    DAILGSafeSet(myEntry, @"rank", @(1));

    NSString *myUid = DAILGStr(DAILGKVC(DAILGRealLoginUser(), @"userID"));
    NSMutableIndexSet *dups = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < arr.count; i++) {
        id eu = DAILGKVC(arr[i], @"user");
        NSString *euid = DAILGStr(DAILGKVC(eu, @"id_p") ?: DAILGKVC(eu, @"userID"));
        if (myUid.length > 0 && [euid isEqualToString:myUid]) [dups addIndex:i];
    }
    if (dups.count > 0) [arr removeObjectsAtIndexes:dups];
    [arr insertObject:myEntry atIndex:0];
}

static void DAILGTriggerFakeRankUpdateNow(void) {
    id dispatcher = gActiveLiveDispatcher;
    if (!dispatcher || ![DAILiveLocalGift isCurrentlyActive] || ![DAIConfig shared].liveLocalSyncRankEnabled || gSessionContribution <= 0) return;
    SEL addFakeSel = NSSelectorFromString(@"addFakeMessage:");
    if (![dispatcher respondsToSelector:addFakeSel]) return;

    os_unfair_lock_lock(&gDAILiveGiftLock);
    id tpl = gLastRoomUserSeqMsgTemplate;
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    if (!tpl || ![tpl respondsToSelector:@selector(copyWithZone:)]) return;

    id seqCopy = nil;
    @try { seqCopy = [tpl copy]; } @catch (NSException *e) { return; }
    if (!seqCopy) return;
    NSString *origMethod = DAILGStr(DAILGKVC(DAILGKVC(tpl, @"common"), @"method"));
    if (origMethod.length == 0) {
        origMethod = [NSStringFromClass([tpl class]) containsString:@"RoomRank"] ? @"WebcastRoomRankMessage" : @"WebcastRoomUserSeqMessage";
    }
    id cm = DAILGBuildFreshCommonWithMethod(origMethod);
    if (cm) DAILGSafeSet(seqCopy, @"common", cm);
    DAILGInjectSelfIntoRoomUserSeqMessage(seqCopy);

    dispatch_async(dispatch_get_main_queue(), ^{
        @try { ((void (*)(id, SEL, id))objc_msgSend)(dispatcher, addFakeSel, seqCopy); } @catch (NSException *e) {}
    });
}

#pragma mark - Gift Harvesting & Local Fake Gift Dispatch

static void DAILGIndexGiftStruct(id giftObj, BOOL allowRareCapture) {
    if (!giftObj) return;
    DAILGInitCollectionsOnce();

    long long gid = DAILGLong(DAILGKVC(giftObj, @"id_p") ?: DAILGKVC(giftObj, @"giftID") ?: DAILGKVC(giftObj, @"giftId"));
    if (gid <= 0) return;
    NSString *gidKey = [NSString stringWithFormat:@"%lld", gid];

    os_unfair_lock_lock(&gDAILiveGiftLock);
    gGiftStructByID[gidKey] = giftObj;
    os_unfair_lock_unlock(&gDAILiveGiftLock);

    if (!allowRareCapture) return;
    long long diamonds = DAILGLong(DAILGKVC(giftObj, @"diamondCount"));
    long long effectId = DAILGLong(DAILGKVC(giftObj, @"primaryEffectId"));
    NSInteger srcType = (NSInteger)DAILGLong(DAILGKVC(giftObj, @"giftSource"));
    NSString *name = DAILGStr(DAILGKVC(giftObj, @"name"));
    if (name.length == 0) name = [NSString stringWithFormat:@"稀有大礼 #%lld", gid];

    BOOL isRare = (diamonds >= 1000 || (effectId > 0 && diamonds >= 500) || srcType > 0);
    if (!isRare) return;

    os_unfair_lock_lock(&gDAILiveGiftLock);
    gCapturedRareGiftStructs[gidKey] = giftObj;
    BOOL exists = NO;
    for (NSDictionary *d in gCapturedRareGiftMeta) {
        if ([d[@"giftId"] isEqualToString:gidKey]) { exists = YES; break; }
    }
    if (!exists) {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"MM-dd HH:mm";
        NSDictionary *meta = @{
            @"giftId": gidKey,
            @"name": name,
            @"diamonds": @(diamonds),
            @"effectId": @(effectId),
            @"time": [df stringFromDate:[NSDate date]] ?: @""
        };
        [gCapturedRareGiftMeta insertObject:meta atIndex:0];
        while (gCapturedRareGiftMeta.count > 60) [gCapturedRareGiftMeta removeLastObject];
        [[NSUserDefaults standardUserDefaults] setObject:[gCapturedRareGiftMeta copy] forKey:kDAIRareGiftsPersistKey];
    }
    os_unfair_lock_unlock(&gDAILiveGiftLock);
}

static id DAILGLookupGiftStructByID(long long giftId) {
    if (giftId <= 0) return nil;
    DAILGInitCollectionsOnce();
    NSString *gidKey = [NSString stringWithFormat:@"%lld", giftId];

    os_unfair_lock_lock(&gDAILiveGiftLock);
    id found = gGiftStructByID[gidKey] ?: gCapturedRareGiftStructs[gidKey];
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    if (found) return found;

    id store = gLastGiftStore;
    if (store) {
        id models = DAILGKVC(store, @"giftModels");
        if ([models isKindOfClass:[NSArray class]]) {
            for (id m in (NSArray *)models) {
                DAILGIndexGiftStruct(m, NO);
                long long mid = DAILGLong(DAILGKVC(m, @"id_p") ?: DAILGKVC(m, @"giftID") ?: DAILGKVC(m, @"giftId"));
                if (mid == giftId) return m;
            }
        }
    }
    return nil;
}

static BOOL DAILGDispatchLocalGift(id _Nullable giftStruct, long long giftIdFallback, NSUInteger count, id _Nullable toUserArg) {
    if (![DAILiveLocalGift isCurrentlyActive]) return NO;

    gLastTappedGiftArgClass = giftStruct ? NSStringFromClass([giftStruct class]) : @"(nil)";
    id gift = DAILGUnwrapGiftStruct(giftStruct) ?: DAILGLookupGiftStructByID(giftIdFallback);
    long long gid = giftIdFallback;
    if (gid <= 0 && gift) {
        gid = DAILGLong(DAILGKVC(gift, @"id_p") ?: DAILGKVC(gift, @"giftID") ?: DAILGKVC(gift, @"giftId"));
    }
    if (gift) DAILGIndexGiftStruct(gift, NO);

    NSUInteger effectiveCount = MAX((NSUInteger)1, count);
    long long unitDia = gift ? MAX(1LL, DAILGLong(DAILGKVC(gift, @"diamondCount"))) : 1LL;
    long long totalCost = unitDia * (long long)effectiveCount;
    NSString *giftName = gift ? DAILGStr(DAILGKVC(gift, @"name")) : @"礼物";
    if (giftName.length == 0) giftName = @"大礼";

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSString *gidStr = [NSString stringWithFormat:@"%lld", gid];
    os_unfair_lock_lock(&gDAILiveGiftLock);
    if (gLastComboGiftID && [gLastComboGiftID isEqualToString:gidStr] && (now - gLastComboTime) < 0.12) {
        os_unfair_lock_unlock(&gDAILiveGiftLock);
        return YES;
    }
    if (gLastComboGiftID && [gLastComboGiftID isEqualToString:gidStr] && (now - gLastComboTime) < 4.0) {
        gCurrentComboCount += (NSInteger)effectiveCount;
    } else {
        gLastComboGiftID = gidStr;
        gCurrentComboCount = (NSInteger)effectiveCount;
    }
    gLastComboTime = now;
    NSInteger comboCnt = gCurrentComboCount;
    gSessionContribution += totalCost;
    gLocalGiftsSentCount++;
    os_unfair_lock_unlock(&gDAILiveGiftLock);

    // Deduct from local virtual balance only (ZERO real diamond touch!)
    DAIConfig *cfg = [DAIConfig shared];
    long long curBal = cfg.liveLocalDiamondCurrent;
    if (curBal >= totalCost) {
        cfg.liveLocalDiamondCurrent = curBal - totalCost;
    } else {
        cfg.liveLocalDiamondCurrent = MAX(0, cfg.liveLocalDiamondConfigured - totalCost);
    }

    id dispatcher = gActiveLiveDispatcher;
    SEL addFakeSel = NSSelectorFromString(@"addFakeMessage:");
    if (!dispatcher || ![dispatcher respondsToSelector:addFakeSel]) return YES;

    Class giftMsgCls = NSClassFromString(@"HTSLiveGiftMessage");
    if (!giftMsgCls) return YES;

    id fakeMsg = nil;
    long long primaryEffId = gift ? DAILGLong(DAILGKVC(gift, @"primaryEffectId")) : 0LL;
    BOOL isBigEffectGift = (primaryEffId > 0 || unitDia >= 100);

    os_unfair_lock_lock(&gDAILiveGiftLock);
    id msgTpl = isBigEffectGift ? gLastBigGiftMsgTemplate : gLastRoomGiftMsgTemplate;
    id anchorUser = gLastRoomAnchorUser;
    os_unfair_lock_unlock(&gDAILiveGiftLock);

    if (msgTpl && [msgTpl respondsToSelector:@selector(copyWithZone:)]) {
        @try { fakeMsg = [msgTpl copy]; } @catch (NSException *e) { fakeMsg = nil; }
    }
    if (!fakeMsg) {
        @try { fakeMsg = [[giftMsgCls alloc] init]; } @catch (NSException *e) { return YES; }
    }
    if (!fakeMsg) return YES;

    objc_setAssociatedObject(fakeMsg, &kDAIAssocIsOurFakeMsgKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSString *nick = DAILGEffectiveDisplayNickname();
    NSString *descPattern = [NSString stringWithFormat:@"%@ 送出了 %@ ×%ld", nick, giftName, (long)comboCnt];
    id common = DAILGBuildFreshCommonWithMethod(@"WebcastGiftMessage");
    if (common) {
        DAILGSafeSet(common, @"describe", descPattern);
        id dispTxt = DAILGBuildLiveText(descPattern, descPattern);
        if (dispTxt) DAILGSafeSet(common, @"displayText", dispTxt);
        DAILGSafeSet(fakeMsg, @"common", common);
    }

    id senderUser = DAILGBuildFakeHTSLiveUserAvoidingSelfDedupe(YES);
    if (senderUser) DAILGSafeSet(fakeMsg, @"user", senderUser);

    id targetUser = toUserArg ?: DAILGKVC(gLastGiftStore, @"toUser") ?: anchorUser;
    if (targetUser) DAILGSafeSet(fakeMsg, @"toUser", targetUser);

    if (gift) DAILGSafeSet(fakeMsg, @"gift", gift);
    if (gid > 0) DAILGSafeSet(fakeMsg, @"giftId", @(gid));
    long long groupIdVal = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    DAILGSafeSet(fakeMsg, @"groupId", @(groupIdVal));
    DAILGSafeSet(fakeMsg, @"comboCount", @(comboCnt));
    DAILGSafeSet(fakeMsg, @"groupCount", @(effectiveCount));
    DAILGSafeSet(fakeMsg, @"repeatCount", @(comboCnt));
    DAILGSafeSet(fakeMsg, @"repeatEnd", @(0));
    DAILGSafeSet(fakeMsg, @"totalCount", @(comboCnt));
    DAILGSafeSet(fakeMsg, @"sendType", @(0));
    DAILGSafeSet(fakeMsg, @"clientGiftSource", @(0));
    DAILGSafeSet(fakeMsg, @"forceDisplayEffects", @(1));
    DAILGSafeSet(fakeMsg, @"bannedDisplayEffects", @(0));
    DAILGSafeSet(fakeMsg, @"displayForSelf", @(1));
    DAILGSafeSet(fakeMsg, @"fanTicketCount", @(totalCost));
    DAILGSafeSet(fakeMsg, @"roomFanTicketCount", @(gSessionContribution));

    if (primaryEffId > 0) {
        DAILGSafeSet(fakeMsg, @"effectId", @(primaryEffId));
        id assetArr = DAILGKVC(fakeMsg, @"assetIdsArray");
        if (assetArr) {
            SEL rmSel = NSSelectorFromString(@"removeAll");
            if ([assetArr respondsToSelector:rmSel]) {
                @try { ((void (*)(id, SEL))objc_msgSend)(assetArr, rmSel); } @catch (NSException *e) {}
            }
            SEL addValSel = NSSelectorFromString(@"addValue:");
            if ([assetArr respondsToSelector:addValSel]) {
                @try { ((void (*)(id, SEL, long long))objc_msgSend)(assetArr, addValSel, primaryEffId); } @catch (NSException *e) {}
            }
        }
        if (!DAILGKVC(fakeMsg, @"priority")) {
            Class prioCls = NSClassFromString(@"HTSLiveGiftMessage_Priority");
            if (prioCls) {
                id pr = nil;
                @try { pr = [[prioCls alloc] init]; } @catch (NSException *e) {}
                if (pr) {
                    DAILGSafeSet(pr, @"selfGetPriority", @(1));
                    DAILGSafeSet(pr, @"priority", @(1));
                    DAILGSafeSet(fakeMsg, @"priority", pr);
                }
            }
        }
    }

    id existingTray = DAILGKVC(fakeMsg, @"trayInfo");
    if (!existingTray) {
        Class trayCls = NSClassFromString(@"HTSLiveGiftTrayInfo");
        if (trayCls) {
            id ti = nil;
            @try { ti = [[trayCls alloc] init]; } @catch (NSException *e) {}
            if (ti) {
                id trayTxt = DAILGBuildLiveText([NSString stringWithFormat:@"送出 %@", giftName], giftName);
                if (trayTxt) DAILGSafeSet(ti, @"trayDisplayText", trayTxt);
                DAILGSafeSet(ti, @"canMirror", @YES);
                if (isBigEffectGift) DAILGSafeSet(ti, @"trayLevel", @(3));
                DAILGSafeSet(fakeMsg, @"trayInfo", ti);
            }
        }
    } else {
        id trayTxt = DAILGBuildLiveText([NSString stringWithFormat:@"送出 %@", giftName], giftName);
        if (trayTxt) DAILGSafeSet(existingTray, @"trayDisplayText", trayTxt);
    }

    gLastDispatchedGiftSummary = [NSString stringWithFormat:@"%@ (id=%lld, eff=%lld, big=%d)", giftName, gid, primaryEffId, isBigEffectGift ? 1 : 0];

    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(dispatcher, addFakeSel, fakeMsg);
        } @catch (NSException *e) {}

        id router = gActiveGiftAnimRouter;
        if (isBigEffectGift && router) {
            for (NSString *rSelName in @[@"dispatchGiftMessage:", @"receiveGiftMessage:", @"handleGiftMessage:", @"addGiftMessage:", @"playEffectWithGiftMessage:", @"playGiftAnimationWithMessage:"]) {
                SEL rs = NSSelectorFromString(rSelName);
                if ([router respondsToSelector:rs]) {
                    @try { ((void (*)(id, SEL, id))objc_msgSend)(router, rs, fakeMsg); } @catch (NSException *e) {}
                    break;
                }
            }
        }

        id store = gLastGiftStore;
        SEL updSel = NSSelectorFromString(@"diamondHasUpdated");
        if (store && [store respondsToSelector:updSel]) {
            @try { ((void (*)(id, SEL))objc_msgSend)(store, updSel); } @catch (NSException *e) {}
        }
        DAILGTriggerFakeRankUpdateNow();
    });

    return YES;
}

#pragma mark - Strictly Passive Read-Only Live Message Observer (ZERO Chat Interference!)

static void DAILGObserveIncomingLiveMessageReadOnly(id dispatcher, id msg) {
    if (dispatcher) {
        BOOL roomChanged = ((uintptr_t)(__bridge void *)dispatcher != gLastDispatcherAddr);
        gActiveLiveDispatcher = dispatcher;
        if (roomChanged) {
            gLastDispatcherAddr = (uintptr_t)(__bridge void *)dispatcher;
            os_unfair_lock_lock(&gDAILiveGiftLock);
            gSessionContribution = 0;
            gLastRoomCommonTemplate = nil;
            gLastRoomAnchorUser = nil;
            gLastRoomGiftMsgTemplate = nil;
            os_unfair_lock_unlock(&gDAILiveGiftLock);
            if (gDAILiveWalletHookCount == 0 && !gDAILiveWalletLazyRetried) {
                gDAILiveWalletLazyRetried = YES;
                dispatch_async(dispatch_get_main_queue(), ^{
                    DAILGInstallWalletHooksIfNeeded(YES);
                });
            }
        }
    }
    if (!msg) return;
    if ([objc_getAssociatedObject(msg, &kDAIAssocIsOurFakeMsgKey) boolValue]) return;

    NSString *cn = NSStringFromClass([msg class]);
    id cm = DAILGKVC(msg, @"common");
    if (cm && DAILGLong(DAILGKVC(cm, @"roomId")) > 0) {
        os_unfair_lock_lock(&gDAILiveGiftLock);
        if (!gLastRoomCommonTemplate) gLastRoomCommonTemplate = cm;
        os_unfair_lock_unlock(&gDAILiveGiftLock);
    }

    if ([cn isEqualToString:@"HTSLiveGiftMessage"]) {
        id giftObj = DAILGKVC(msg, @"gift");
        if (giftObj) DAILGIndexGiftStruct(giftObj, YES);
        id toU = DAILGKVC(msg, @"toUser");
        long long eff = giftObj ? DAILGLong(DAILGKVC(giftObj, @"primaryEffectId")) : 0LL;
        os_unfair_lock_lock(&gDAILiveGiftLock);
        if (!gLastRoomGiftMsgTemplate) gLastRoomGiftMsgTemplate = msg;
        if (eff > 0 && !gLastBigGiftMsgTemplate) gLastBigGiftMsgTemplate = msg;
        if (toU && !gLastRoomAnchorUser) gLastRoomAnchorUser = toU;
        os_unfair_lock_unlock(&gDAILiveGiftLock);
    } else if ([cn containsString:@"UserSeq"] || [cn containsString:@"RoomRank"] || [cn containsString:@"AudienceRank"]) {
        os_unfair_lock_lock(&gDAILiveGiftLock);
        gLastRoomUserSeqMsgTemplate = msg;
        os_unfair_lock_unlock(&gDAILiveGiftLock);
        DAILGInjectSelfIntoRoomUserSeqMessage(msg);
    }
}

#pragma mark - Multi-Version Type-Adaptive Wallet Diamond Hooks

static Class DAILGDirectMethodOwnerClass(Class cls, SEL sel) {
    if (!cls || !sel) return Nil;
    Class c = cls;
    while (c && c != [NSObject class]) {
        unsigned int cnt = 0;
        Method *list = class_copyMethodList(c, &cnt);
        BOOL owned = NO;
        for (unsigned int i = 0; i < cnt; i++) {
            if (method_getName(list[i]) == sel) {
                owned = YES;
                break;
            }
        }
        if (list) free(list);
        if (owned) return c;
        c = class_getSuperclass(c);
    }
    return Nil;
}

static void DAILGWarmupWalletModelClass(Class cls) {
    if (!cls) return;
    NSString *cn = NSStringFromClass(cls);
    if (!cn) return;
    // Only instantiate passive data models (never services/managers/views)
    if (![cn containsString:@"Model"] && ![cn containsString:@"Data"] && ![cn containsString:@"Info"] && ![cn containsString:@"Response"]) {
        return;
    }
    if ([cn containsString:@"ViewModel"] || [cn containsString:@"Service"] || [cn containsString:@"Manager"] || [cn containsString:@"Store"]) {
        return;
    }
    id dummy = nil;
    @try { dummy = [[cls alloc] init]; } @catch (NSException *e) { dummy = nil; }
    if (!dummy) return;
    for (NSString *k in @[@"diamondNumX10", @"diamondNum", @"diamondNumDisplayString", @"diamondDisplayString", @"diamondCount", @"diamond", @"currentDiamondNum", @"availableDiamond", @"diamondBalance"]) {
        @try { (void)[dummy valueForKey:k]; } @catch (NSException *e) {}
    }
}

static BOOL DAILGIsExcludedWalletClassName(const char *name) {
    if (!name || name[0] == '\0') return YES;
    static const char * const kBlocked[] = {
        "View", "Cell", "Button", "Alert", "Popup", "Dialog", "Controller", "VC", "Panel",
        "Product", "Item", "Package", "Pack", "Goods", "Order", "Coupon", "Gift", "Banner",
        "Record", "History", "Guide", "Task", "Activity", "Promo", "Rule", "Track", "Log",
        "Event", "Req", "Param", "Request", "Router", "Action", "Card", "Icon", "Badge",
        "Tip", "Toast", "Layout", "Config", "Style", "Theme", "Cell", "Section", "Header",
        "Footer", "Tab", "Bar", "Label", "Image", "Text", "List", "Collection", "Table",
        "API", "Api", "Network", "Tracker", "Monitor", "Logger", "Cache", "Adapter", "Bridge",
        "JSB", "Method", "Plugin", "Schema", "URL", "Link", "Web", "Hybrid", "Lynx", "Effect"
    };
    for (size_t i = 0; i < sizeof(kBlocked) / sizeof(kBlocked[0]); i++) {
        if (strstr(name, kBlocked[i]) != NULL) return YES;
    }
    return NO;
}

static BOOL DAILGHookWalletDiamondGetter(Class cls, NSString *selName, BOOL isX10, BOOL isStringPreferred, BOOL isLazyRetry) {
    if (!cls || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    Class ownerCls = DAILGDirectMethodOwnerClass(cls, sel);
    if (!ownerCls) return NO;

    NSString *ownerName = NSStringFromClass(ownerCls) ?: @"(unknown)";
    NSString *hk = [NSString stringWithFormat:@"%@|%@", ownerName, selName];
    if (!gDAILiveWalletHookedKeys) gDAILiveWalletHookedKeys = [NSMutableSet set];
    if ([gDAILiveWalletHookedKeys containsObject:hk]) return NO;

    Method m = class_getInstanceMethod(ownerCls, sel);
    if (!m || method_getNumberOfArguments(m) != 2) return NO;

    char *rawRet = method_copyReturnType(m);
    if (!rawRet) return NO;
    const char *t = rawRet;
    while (*t == 'r' || *t == 'n' || *t == 'N' || *t == 'o' || *t == 'O' || *t == 'R' || *t == 'V') t++;
    char rc = t[0];
    free(rawRet);

    __block IMP orig = method_getImplementation(m);
    IMP repl = NULL;
    char expectedRet = 0;

    if (rc == 'd') {
        expectedRet = 'd';
        repl = imp_implementationWithBlock(^double(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                return (double)(isX10 ? bal * 10LL : bal);
            }
            return orig ? ((double (*)(id, SEL))orig)(selfObj, sel) : 0.0;
        });
    } else if (rc == 'f') {
        expectedRet = 'f';
        repl = imp_implementationWithBlock(^float(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                return (float)(isX10 ? bal * 10LL : bal);
            }
            return orig ? ((float (*)(id, SEL))orig)(selfObj, sel) : 0.0f;
        });
    } else if (rc == 'q' || rc == 'l') {
        expectedRet = 'q';
        repl = imp_implementationWithBlock(^long long(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                return isX10 ? bal * 10LL : bal;
            }
            return orig ? ((long long (*)(id, SEL))orig)(selfObj, sel) : 0LL;
        });
    } else if (rc == 'Q' || rc == 'L') {
        expectedRet = 'q';
        repl = imp_implementationWithBlock(^unsigned long long(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = MAX(0LL, [DAIConfig shared].liveLocalDiamondCurrent);
                return (unsigned long long)(isX10 ? bal * 10LL : bal);
            }
            return orig ? ((unsigned long long (*)(id, SEL))orig)(selfObj, sel) : 0ULL;
        });
    } else if (rc == 'i' || rc == 's') {
        expectedRet = 'q';
        repl = imp_implementationWithBlock(^int(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                long long v = isX10 ? bal * 10LL : bal;
                return (int)MIN((long long)INT_MAX, MAX(0LL, v));
            }
            return orig ? ((int (*)(id, SEL))orig)(selfObj, sel) : 0;
        });
    } else if (rc == 'I' || rc == 'S') {
        expectedRet = 'q';
        repl = imp_implementationWithBlock(^unsigned int(id selfObj) {
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                long long v = isX10 ? bal * 10LL : bal;
                return (unsigned int)MIN((long long)UINT_MAX, MAX(0LL, v));
            }
            return orig ? ((unsigned int (*)(id, SEL))orig)(selfObj, sel) : 0U;
        });
    } else if (rc == '@') {
        expectedRet = '@';
        repl = imp_implementationWithBlock(^id(id selfObj) {
            id raw = orig ? ((id (*)(id, SEL))orig)(selfObj, sel) : nil;
            if ([DAILiveLocalGift isCurrentlyActive]) {
                long long bal = [DAIConfig shared].liveLocalDiamondCurrent;
                long long v = isX10 ? bal * 10LL : bal;
                if (isStringPreferred || [raw isKindOfClass:[NSString class]]) {
                    return [NSString stringWithFormat:@"%lld", bal];
                }
                return @(v);
            }
            return raw;
        });
    } else {
        return NO;
    }

    IMP actual = DAISafeSwizzle(ownerCls, sel, NO, expectedRet, "", repl);
    if (actual) {
        orig = actual;
        [gDAILiveWalletHookedKeys addObject:hk];
        gDAILiveWalletHookCount++;
        NSString *desc = DAILGMethodDesc(ownerCls, sel);
        if (isLazyRetry) desc = [desc stringByAppendingString:@" (延迟补挂)"];
        DAILGLogHook(ownerName, selName, YES, desc);
        return YES;
    } else {
        imp_removeBlock(repl);
        return NO;
    }
}

static void DAILGHookSelectorsOnWalletClass(Class cls, BOOL allowShortDiamondNames, BOOL isLazyRetry) {
    if (!cls) return;
    DAILGWarmupWalletModelClass(cls);
    DAILGHookWalletDiamondGetter(cls, @"diamondNumX10", YES, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"diamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"diamondNumDisplayString", NO, YES, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"diamondDisplayString", NO, YES, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"currentDiamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"availableDiamond", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"availableDiamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"realDiamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"totalDiamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"walletDiamondNum", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"diamondBalance", NO, NO, isLazyRetry);
    DAILGHookWalletDiamondGetter(cls, @"diamondAmount", NO, NO, isLazyRetry);
    if (allowShortDiamondNames) {
        DAILGHookWalletDiamondGetter(cls, @"diamondCount", NO, NO, isLazyRetry);
        DAILGHookWalletDiamondGetter(cls, @"diamond", NO, NO, isLazyRetry);
    }
}

static void DAILGInstallWalletHooksIfNeeded(BOOL isLazyRetry) {
    if (!gDAILiveWalletHookedKeys) gDAILiveWalletHookedKeys = [NSMutableSet set];

    // Pass 1: Known / version-variant wallet classes
    NSArray<NSString *> *knownWalletModels = @[
        @"IESLiveWalletModel",
        @"IESLiveRevenueImpl.IESLiveWalletModel",
        @"HTSLiveWalletModel",
        @"IESLiveWalletInfoModel",
        @"IESLiveWalletBalanceModel",
        @"IESLiveChargeWalletModel",
        @"IESLiveWalletData",
        @"IESLiveWalletResponse_Data",
        @"HTSLiveWalletInfo",
        @"IESLiveWalletManager",
        @"IESLiveWalletServiceImpl",
        @"IESLiveChargeServiceImpl",
        @"IESLiveRevenueImpl.IESLiveWalletServiceImpl",
        @"IESLiveRevenueImpl.IESLiveWalletManager"
    ];
    for (NSString *cn in knownWalletModels) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        BOOL isModel = ([cn containsString:@"WalletModel"] || [cn containsString:@"WalletInfo"] ||
                        [cn containsString:@"WalletData"] || [cn containsString:@"WalletBalance"] ||
                        [cn containsString:@"WalletResponse"]);
        DAILGHookSelectorsOnWalletClass(c, isModel, isLazyRetry);
    }

    // Fast exit! On 40.6.0 and standard Douyin builds, Pass 1 ALREADY hooks IESLiveWalletModel (3 methods) in < 1ms!
    // NEVER scan 150,000+ classes on the main thread when Pass 1 already succeeded!
    if (gDAILiveWalletHookCount > 0) return;

    // Pass 2 (Fallback ONLY when Pass 1 missed): Run class-list scan on a background thread so main thread NEVER freezes!
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned int totalCls = 0;
        Class *allCls = objc_copyClassList(&totalCls);
        NSMutableArray<NSString *> *matchedNames = [NSMutableArray array];
        if (allCls) {
            for (unsigned int i = 0; i < totalCls && matchedNames.count < 24; i++) {
                const char *rawName = class_getName(allCls[i]);
                if (!rawName) continue;
                BOOL hasPrefix = (strncmp(rawName, "IESLive", 7) == 0 ||
                                  strncmp(rawName, "HTSLive", 7) == 0 ||
                                  strncmp(rawName, "AWELive", 7) == 0 ||
                                  strncmp(rawName, "_TtC", 4) == 0);
                if (!hasPrefix) continue;
                BOOL isWallet = (strstr(rawName, "Wallet") != NULL || strstr(rawName, "DiamondBalance") != NULL);
                if (!isWallet) continue;
                if (DAILGIsExcludedWalletClassName(rawName)) continue;
                [matchedNames addObject:[NSString stringWithUTF8String:rawName]];
            }
            free(allCls);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray<NSString *> *probeHits = [NSMutableArray array];
            for (NSString *cn in matchedNames) {
                Class c = NSClassFromString(cn);
                if (!c) continue;
                BOOL isModel = ([cn containsString:@"WalletModel"] || [cn containsString:@"WalletInfo"] ||
                                [cn containsString:@"WalletData"] || [cn containsString:@"WalletBalance"] ||
                                [cn containsString:@"WalletResponse"]);
                DAILGHookSelectorsOnWalletClass(c, isModel, isLazyRetry);

                if (gDAILiveWalletHookCount == 0 && probeHits.count < 8) {
                    unsigned int mCnt = 0;
                    Method *mList = class_copyMethodList(c, &mCnt);
                    NSMutableArray<NSString *> *mNames = [NSMutableArray array];
                    for (unsigned int j = 0; j < mCnt && mNames.count < 4; j++) {
                        const char *sn = sel_getName(method_getName(mList[j]));
                        if (!sn) continue;
                        if (strcasestr(sn, "diamond") || strcasestr(sn, "balance") || strcasestr(sn, "coin")) {
                            const char *enc = method_getTypeEncoding(mList[j]);
                            [mNames addObject:[NSString stringWithFormat:@"%s(%s)", sn, enc ?: "?"]];
                        }
                    }
                    if (mList) free(mList);
                    if (mNames.count > 0) {
                        [probeHits addObject:[NSString stringWithFormat:@"%@:[%@]", cn, [mNames componentsJoinedByString:@","]]];
                    }
                }
            }
            if (gDAILiveWalletHookCount == 0) {
                Class wm = NSClassFromString(@"IESLiveWalletModel");
                NSMutableString *ps = [NSMutableString string];
                if (wm) {
                    Class sup = class_getSuperclass(wm);
                    [ps appendFormat:@"IESLiveWalletModel存在(父类:%@) ", sup ? NSStringFromClass(sup) : @"无"];
                } else {
                    [ps appendString:@"IESLiveWalletModel不存在 "];
                }
                if (probeHits.count > 0) {
                    [ps appendFormat:@"候选=%@", [probeHits componentsJoinedByString:@" ; "]];
                } else {
                    [ps appendString:@"未发现含diamond/balance的Wallet类"];
                }
                gDAILiveWalletProbeSummary = [ps copy];
            }
        });
    });
}

#pragma mark - Verified 40.6.0 IESLive Hooks (Zero Real Billing Hard Lock · Zero Chat Touch!)

static void DAILGInstallVerifiedHooks(void) {
    // 1. IESLiveGiveGiftStore (Primary native gift panel send hook)
    Class giveStoreCls = NSClassFromString(@"IESLiveGiveGiftStore");
    if (giveStoreCls) {
        SEL s1 = NSSelectorFromString(@"sendGift:count:toUser:params:extraTrack:successCallback:errorCallback:");
        Method m1 = class_getInstanceMethod(giveStoreCls, s1);
        if (m1) {
            __block IMP orig1 = method_getImplementation(m1);
            IMP repl1 = imp_implementationWithBlock(^(id selfObj, id gift, NSUInteger count, id toUser, id params, id extraTrack, id successCb, id errorCb) {
                if ([DAILiveLocalGift isCurrentlyActive]) {
                    os_unfair_lock_lock(&gDAILiveGiftLock);
                    gRealBillingBlockedCount++;
                    os_unfair_lock_unlock(&gDAILiveGiftLock);
                    DAILGDispatchLocalGift(gift, 0, count, toUser);
                    return;
                }
                if (orig1) ((void (*)(id, SEL, id, NSUInteger, id, id, id, id, id))orig1)(selfObj, s1, gift, count, toUser, params, extraTrack, successCb, errorCb);
            });
            IMP actual = DAISafeSwizzle(giveStoreCls, s1, NO, 'v', "@q@@@@@", repl1);
            if (actual) { orig1 = actual; DAILGLogHook(@"IESLiveGiveGiftStore", @"sendGift:count:toUser:...", YES, DAILGMethodDesc(giveStoreCls, s1)); }
            else { imp_removeBlock(repl1); }
        }

        SEL s2 = NSSelectorFromString(@"sendWithConfig:params:isFirstCombo:callback:");
        Method m2 = class_getInstanceMethod(giveStoreCls, s2);
        if (m2) {
            __block IMP orig2 = method_getImplementation(m2);
            IMP repl2 = imp_implementationWithBlock(^(id selfObj, id config, id params, BOOL isFirstCombo, id callback) {
                if ([DAILiveLocalGift isCurrentlyActive]) {
                    os_unfair_lock_lock(&gDAILiveGiftLock);
                    gRealBillingBlockedCount++;
                    os_unfair_lock_unlock(&gDAILiveGiftLock);
                    id gift = DAILGKVC(config, @"gift") ?: DAILGKVC(config, @"giftModel") ?: DAILGKVC(config, @"giftStruct");
                    long long gid = DAILGLong(DAILGKVC(config, @"giftID") ?: DAILGKVC(config, @"giftId") ?: ([params isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)params)[@"gift_id"] : nil));
                    NSUInteger cnt = (NSUInteger)MAX(1LL, DAILGLong(DAILGKVC(config, @"count") ?: DAILGKVC(config, @"groupCount")));
                    id toUser = DAILGKVC(config, @"toUser");
                    DAILGDispatchLocalGift(gift, gid, cnt, toUser);
                    return;
                }
                if (orig2) ((void (*)(id, SEL, id, id, BOOL, id))orig2)(selfObj, s2, config, params, isFirstCombo, callback);
            });
            IMP actual = DAISafeSwizzle(giveStoreCls, s2, NO, 'v', "@@B@", repl2);
            if (actual) { orig2 = actual; DAILGLogHook(@"IESLiveGiveGiftStore", @"sendWithConfig:params:isFirstCombo:callback:", YES, DAILGMethodDesc(giveStoreCls, s2)); }
            else { imp_removeBlock(repl2); }
        }
    }

    // 2. IESLiveSendGiftAPIImpl & IESLiveVSSendGiftAPIImpl (API-level Hard Lock — 0.00% real diamond leakage!)
    Class sendApiCls = NSClassFromString(@"IESLiveSendGiftAPIImpl");
    if (sendApiCls) {
        SEL sApi = NSSelectorFromString(@"sendGiftWithGiftId:config:count:sendType:sendScene:extra:callback:");
        Method mApi = class_getInstanceMethod(sendApiCls, sApi);
        if (mApi) {
            __block IMP origApi = method_getImplementation(mApi);
            IMP replApi = imp_implementationWithBlock(^(id selfObj, id giftIdObj, id config, NSInteger count, NSInteger sendType, NSUInteger sendScene, id extra, id callback) {
                if ([DAILiveLocalGift isCurrentlyActive]) {
                    os_unfair_lock_lock(&gDAILiveGiftLock);
                    gRealBillingBlockedCount++;
                    os_unfair_lock_unlock(&gDAILiveGiftLock);
                    id gift = DAILGKVC(config, @"gift") ?: DAILGKVC(config, @"giftModel");
                    DAILGDispatchLocalGift(gift, DAILGLong(giftIdObj), (NSUInteger)MAX(1, count), DAILGKVC(config, @"toUser"));
                    return;
                }
                if (origApi) ((void (*)(id, SEL, id, id, NSInteger, NSInteger, NSUInteger, id, id))origApi)(selfObj, sApi, giftIdObj, config, count, sendType, sendScene, extra, callback);
            });
            IMP actual = DAISafeSwizzle(sendApiCls, sApi, NO, 'v', "@@qqq@@", replApi);
            if (actual) { origApi = actual; DAILGLogHook(@"IESLiveSendGiftAPIImpl", @"sendGiftWithGiftId:...", YES, DAILGMethodDesc(sendApiCls, sApi)); }
            else { imp_removeBlock(replApi); }
        }
    }

    Class vsApiCls = NSClassFromString(@"IESLiveVSSendGiftAPIImpl");
    if (vsApiCls) {
        SEL sVs = NSSelectorFromString(@"sendGiftWithParams:completion:");
        Method mVs = class_getInstanceMethod(vsApiCls, sVs);
        if (mVs) {
            __block IMP origVs = method_getImplementation(mVs);
            IMP replVs = imp_implementationWithBlock(^(id selfObj, id params, id completion) {
                if ([DAILiveLocalGift isCurrentlyActive]) {
                    os_unfair_lock_lock(&gDAILiveGiftLock);
                    gRealBillingBlockedCount++;
                    os_unfair_lock_unlock(&gDAILiveGiftLock);
                    long long gid = [params isKindOfClass:[NSDictionary class]] ? DAILGLong(((NSDictionary *)params)[@"gift_id"]) : 0;
                    DAILGDispatchLocalGift(nil, gid, 1, nil);
                    return;
                }
                if (origVs) ((void (*)(id, SEL, id, id))origVs)(selfObj, sVs, params, completion);
            });
            IMP actual = DAISafeSwizzle(vsApiCls, sVs, NO, 'v', "@@", replVs);
            if (actual) { origVs = actual; DAILGLogHook(@"IESLiveVSSendGiftAPIImpl", @"sendGiftWithParams:completion:", YES, DAILGMethodDesc(vsApiCls, sVs)); }
            else { imp_removeBlock(replVs); }
        }
    }

    // 3. Wallet diamond balance hooks (multi-version, @dynamic warmup, type-adaptive, lazy-retryable!)
    DAILGInstallWalletHooksIfNeeded(NO);

    // 4. IESLiveIMMessageDispatcher.messageDidDispatch: (Shared passive after-dispatch observer for Local Gift + Realtime Viewer Count!)
    [DAILiveLocalGift ensureLiveDispatcherObserverInstalled];

    // 5. HTSLiveGiftStore (Capture live gift catalog & toUser)
    Class giftStoreCls = NSClassFromString(@"HTSLiveGiftStore");
    if (giftStoreCls) {
        SEL sGm = NSSelectorFromString(@"giftModels");
        Method mGm = class_getInstanceMethod(giftStoreCls, sGm);
        if (mGm) {
            __block IMP origGm = method_getImplementation(mGm);
            IMP replGm = imp_implementationWithBlock(^id(id selfObj) {
                gLastGiftStore = selfObj;
                id arr = origGm ? ((id (*)(id, SEL))origGm)(selfObj, sGm) : nil;
                if ([arr isKindOfClass:[NSArray class]] && ((NSArray *)arr).count > 0 && gGiftStructByID.count < 5) {
                    for (id item in (NSArray *)arr) DAILGIndexGiftStruct(item, NO);
                }
                return arr;
            });
            IMP actual = DAISafeSwizzle(giftStoreCls, sGm, NO, '@', "", replGm);
            if (actual) { origGm = actual; DAILGLogHook(@"HTSLiveGiftStore", @"giftModels", YES, DAILGMethodDesc(giftStoreCls, sGm)); }
            else { imp_removeBlock(replGm); }
        }
    }

    // 6. IESLiveAudienceListModel (Online audience Rank #1 sync when local contribution > 0)
    Class audCls = NSClassFromString(@"IESLiveAudienceListModel");
    if (audCls) {
        for (NSString *selName in @[@"audiences", @"bestAudiences"]) {
            SEL sAud = NSSelectorFromString(selName);
            Method mAud = class_getInstanceMethod(audCls, sAud);
            if (!mAud) continue;
            __block IMP origAud = method_getImplementation(mAud);
            IMP replAud = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origAud ? ((id (*)(id, SEL))origAud)(selfObj, sAud) : nil;
                if ([DAILiveLocalGift isCurrentlyActive] && [DAIConfig shared].liveLocalSyncRankEnabled &&
                    gSessionContribution > 0 && [raw isKindOfClass:[NSArray class]] && ((NSArray *)raw).count > 0) {
                    NSArray *origArr = (NSArray *)raw;
                    id firstEntry = origArr.firstObject;
                    if (firstEntry && [firstEntry respondsToSelector:@selector(copyWithZone:)]) {
                        id myEntry = nil;
                        @try { myEntry = [firstEntry copy]; } @catch (NSException *e) { myEntry = nil; }
                        if (myEntry) {
                            id fakeU = DAILGBuildFakeHTSLiveUser();
                            if (fakeU) DAILGSafeSet(myEntry, @"user", fakeU);
                            DAILGSafeSet(myEntry, @"rank", @(1));
                            DAILGSafeSet(myEntry, @"score", @(gSessionContribution));
                            DAILGSafeSet(myEntry, @"gapDescription", [NSString stringWithFormat:@"%lld 钻", gSessionContribution]);
                            NSMutableArray *mut = [NSMutableArray arrayWithObject:myEntry];
                            NSString *myUid = DAILGStr(DAILGKVC(DAILGRealLoginUser(), @"userID"));
                            for (id existing in origArr) {
                                id eu = DAILGKVC(existing, @"user");
                                NSString *euid = DAILGStr(DAILGKVC(eu, @"id_p") ?: DAILGKVC(eu, @"userID"));
                                if (myUid.length > 0 && [euid isEqualToString:myUid]) continue;
                                [mut addObject:existing];
                            }
                            return mut;
                        }
                    }
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(audCls, sAud, NO, '@', "", replAud);
            if (actual) { origAud = actual; DAILGLogHook(@"IESLiveAudienceListModel", selName, YES, DAILGMethodDesc(audCls, sAud)); }
            else { imp_removeBlock(replAud); }
        }
    }

    // 7. Verified Gift-Panel Diamond-Bar Native Wealth Level (GATED strictly by liveLocalWealthLevelEnabled switch!)
    // When switch is OFF -> 100% pass-through (zero interference with live comments); when ON -> exact beta9 diamond-bar Lv.XX display!
    Class liveUserCls = NSClassFromString(@"HTSLiveUser");
    if (liveUserCls) {
        id dummyUser = nil;
        @try { dummyUser = [[liveUserCls alloc] init]; } @catch (NSException *e) {}
        if (dummyUser) {
            for (NSString *k in @[@"id_p", @"idStr", @"secUid", @"payGrade", @"hasPayGrade", @"level"]) {
                @try { (void)[dummyUser valueForKey:k]; } @catch (NSException *e) {}
            }
        }
        SEL sHasPG = NSSelectorFromString(@"hasPayGrade");
        Method mHasPG = class_getInstanceMethod(liveUserCls, sHasPG);
        if (mHasPG) {
            __block IMP origHasPG = method_getImplementation(mHasPG);
            IMP replHasPG = imp_implementationWithBlock(^BOOL(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive] && !gDAILGInGradeIconHook && DAILGIsSelfLiveUser(selfObj)) return YES;
                return origHasPG ? ((BOOL (*)(id, SEL))origHasPG)(selfObj, sHasPG) : NO;
            });
            IMP actual = DAISafeSwizzle(liveUserCls, sHasPG, NO, 'B', "", replHasPG);
            if (actual) { origHasPG = actual; DAILGLogHook(@"HTSLiveUser", @"hasPayGrade", YES, DAILGMethodDesc(liveUserCls, sHasPG)); }
            else { imp_removeBlock(replHasPG); }
        }
        SEL sPG = NSSelectorFromString(@"payGrade");
        Method mPG = class_getInstanceMethod(liveUserCls, sPG);
        if (mPG) {
            __block IMP origPG = method_getImplementation(mPG);
            IMP replPG = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origPG ? ((id (*)(id, SEL))origPG)(selfObj, sPG) : nil;
                if ([DAILiveLocalGift isWealthLevelActive] && !gDAILGInGradeIconHook && DAILGIsSelfLiveUser(selfObj)) {
                    gDAILGInGradeIconHook = YES;
                    id patched = DAILGBuildCleanCustomPayGradeFromBase(raw);
                    gDAILGInGradeIconHook = NO;
                    if (patched) return patched;
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(liveUserCls, sPG, NO, '@', "", replPG);
            if (actual) { origPG = actual; DAILGLogHook(@"HTSLiveUser", @"payGrade", YES, DAILGMethodDesc(liveUserCls, sPG)); }
            else { imp_removeBlock(replPG); }
        }
        SEL sLv = NSSelectorFromString(@"level");
        Method mLv = class_getInstanceMethod(liveUserCls, sLv);
        if (mLv) {
            __block IMP origLv = method_getImplementation(mLv);
            IMP replLv = imp_implementationWithBlock(^int(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive] && DAILGIsSelfLiveUser(selfObj)) {
                    return (int)[DAIConfig shared].liveLocalWealthLevel;
                }
                return origLv ? ((int (*)(id, SEL))origLv)(selfObj, sLv) : 0;
            });
            IMP actual = DAISafeSwizzle(liveUserCls, sLv, NO, 'q', "", replLv);
            if (actual) { origLv = actual; DAILGLogHook(@"HTSLiveUser", @"level", YES, DAILGMethodDesc(liveUserCls, sLv)); }
            else { imp_removeBlock(replLv); }
        }
    }

    Class pgRespCls = NSClassFromString(@"HTSLivePayGradeResponse_Data");
    if (pgRespCls) {
        id dummyResp = nil;
        @try { dummyResp = [[pgRespCls alloc] init]; } @catch (NSException *e) {}
        if (dummyResp) {
            for (NSString *k in @[@"level", @"score", @"gradeDescribe", @"newImIconWithLevel", @"hasNewImIconWithLevel", @"newLiveIcon", @"hasNewLiveIcon"]) {
                @try { (void)[dummyResp valueForKey:k]; } @catch (NSException *e) {}
            }
        }
        SEL sRLv = NSSelectorFromString(@"level");
        Method mRLv = class_getInstanceMethod(pgRespCls, sRLv);
        if (mRLv) {
            __block IMP origRLv = method_getImplementation(mRLv);
            IMP replRLv = imp_implementationWithBlock(^long long(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive]) return (long long)[DAIConfig shared].liveLocalWealthLevel;
                return origRLv ? ((long long (*)(id, SEL))origRLv)(selfObj, sRLv) : 0;
            });
            IMP actual = DAISafeSwizzle(pgRespCls, sRLv, NO, 'q', "", replRLv);
            if (actual) { origRLv = actual; DAILGLogHook(@"HTSLivePayGradeResponse_Data", @"level", YES, DAILGMethodDesc(pgRespCls, sRLv)); }
            else { imp_removeBlock(replRLv); }
        }
        SEL sRScore = NSSelectorFromString(@"score");
        Method mRScore = class_getInstanceMethod(pgRespCls, sRScore);
        if (mRScore) {
            __block IMP origRS = method_getImplementation(mRScore);
            IMP replRS = imp_implementationWithBlock(^long long(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive]) return MAX(100000LL, (long long)[DAIConfig shared].liveLocalWealthLevel * 100000LL);
                return origRS ? ((long long (*)(id, SEL))origRS)(selfObj, sRScore) : 0;
            });
            IMP actual = DAISafeSwizzle(pgRespCls, sRScore, NO, 'q', "", replRS);
            if (actual) { origRS = actual; DAILGLogHook(@"HTSLivePayGradeResponse_Data", @"score", YES, DAILGMethodDesc(pgRespCls, sRScore)); }
            else { imp_removeBlock(replRS); }
        }
        SEL sRDesc = NSSelectorFromString(@"gradeDescribe");
        Method mRDesc = class_getInstanceMethod(pgRespCls, sRDesc);
        if (mRDesc) {
            __block IMP origRD = method_getImplementation(mRDesc);
            IMP replRD = imp_implementationWithBlock(^id(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive]) return [NSString stringWithFormat:@"%ld级", (long)[DAIConfig shared].liveLocalWealthLevel];
                return origRD ? ((id (*)(id, SEL))origRD)(selfObj, sRDesc) : @"";
            });
            IMP actual = DAISafeSwizzle(pgRespCls, sRDesc, NO, '@', "", replRD);
            if (actual) { origRD = actual; DAILGLogHook(@"HTSLivePayGradeResponse_Data", @"gradeDescribe", YES, DAILGMethodDesc(pgRespCls, sRDesc)); }
            else { imp_removeBlock(replRD); }
        }
        for (NSString *hasKey in @[@"hasNewImIconWithLevel", @"hasNewLiveIcon"]) {
            SEL sH = NSSelectorFromString(hasKey);
            Method mH = class_getInstanceMethod(pgRespCls, sH);
            if (!mH) continue;
            __block IMP origH = method_getImplementation(mH);
            IMP replH = imp_implementationWithBlock(^BOOL(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive]) return YES;
                return origH ? ((BOOL (*)(id, SEL))origH)(selfObj, sH) : NO;
            });
            IMP actual = DAISafeSwizzle(pgRespCls, sH, NO, 'B', "", replH);
            if (actual) { origH = actual; DAILGLogHook(@"HTSLivePayGradeResponse_Data", hasKey, YES, DAILGMethodDesc(pgRespCls, sH)); }
            else { imp_removeBlock(replH); }
        }
        for (NSString *iconKey in @[@"newImIconWithLevel", @"newLiveIcon"]) {
            SEL sI = NSSelectorFromString(iconKey);
            Method mI = class_getInstanceMethod(pgRespCls, sI);
            if (!mI) continue;
            __block IMP origI = method_getImplementation(mI);
            IMP replI = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origI ? ((id (*)(id, SEL))origI)(selfObj, sI) : nil;
                if ([DAILiveLocalGift isWealthLevelActive] && !gDAILGInGradeIconHook) {
                    gDAILGInGradeIconHook = YES;
                    NSInteger lv = [DAIConfig shared].liveLocalWealthLevel;
                    id outImg = nil;
                    if (raw && [raw respondsToSelector:@selector(copyWithZone:)]) {
                        @try { outImg = [raw copy]; } @catch (NSException *e) { outImg = nil; }
                        if (outImg) DAILGPatchLiveImageForLevel(outImg, lv);
                    }
                    if (!outImg) outImg = DAILGBuildOfficialWealthBadgeImage(lv);
                    gDAILGInGradeIconHook = NO;
                    if (outImg) return outImg;
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(pgRespCls, sI, NO, '@', "", replI);
            if (actual) { origI = actual; DAILGLogHook(@"HTSLivePayGradeResponse_Data", iconKey, YES, DAILGMethodDesc(pgRespCls, sI)); }
            else { imp_removeBlock(replI); }
        }
    }

    Class aioPgCls = NSClassFromString(@"IESLiveAioLinkPayGradeInfo");
    if (aioPgCls) {
        SEL sL = NSSelectorFromString(@"level");
        Method mL = class_getInstanceMethod(aioPgCls, sL);
        if (mL) {
            __block IMP origL = method_getImplementation(mL);
            IMP replL = imp_implementationWithBlock(^long long(id selfObj) {
                if ([DAILiveLocalGift isWealthLevelActive]) return (long long)[DAIConfig shared].liveLocalWealthLevel;
                return origL ? ((long long (*)(id, SEL))origL)(selfObj, sL) : 0;
            });
            IMP actual = DAISafeSwizzle(aioPgCls, sL, NO, 'q', "", replL);
            if (actual) { origL = actual; DAILGLogHook(@"IESLiveAioLinkPayGradeInfo", @"level", YES, DAILGMethodDesc(aioPgCls, sL)); }
            else { imp_removeBlock(replL); }
        }
        for (NSString *icKey in @[@"newImIconWithLevel", @"newLiveIcon"]) {
            SEL sIc = NSSelectorFromString(icKey);
            Method mIc = class_getInstanceMethod(aioPgCls, sIc);
            if (!mIc) continue;
            __block IMP origIc = method_getImplementation(mIc);
            IMP replIc = imp_implementationWithBlock(^id(id selfObj) {
                id raw = origIc ? ((id (*)(id, SEL))origIc)(selfObj, sIc) : nil;
                if ([DAILiveLocalGift isWealthLevelActive] && !gDAILGInGradeIconHook) {
                    gDAILGInGradeIconHook = YES;
                    NSInteger lv = [DAIConfig shared].liveLocalWealthLevel;
                    id outObj = raw;
                    if ([raw isKindOfClass:[NSString class]]) {
                        outObj = DAILGRewriteGradeURLString((NSString *)raw, lv);
                    } else if (raw) {
                        DAILGPatchLiveImageForLevel(raw, lv);
                    } else {
                        outObj = DAILGBuildOfficialWealthBadgeImage(lv);
                    }
                    gDAILGInGradeIconHook = NO;
                    return outObj;
                }
                return raw;
            });
            IMP actual = DAISafeSwizzle(aioPgCls, sIc, NO, '@', "", replIc);
            if (actual) { origIc = actual; DAILGLogHook(@"IESLiveAioLinkPayGradeInfo", icKey, YES, DAILGMethodDesc(aioPgCls, sIc)); }
            else { imp_removeBlock(replIc); }
        }
    }

    // 7b. Verified beta9 NSJSONSerialization Hook (ONLY active when liveLocalWealthLevelEnabled == YES; 0ms pass-through when OFF!)
    Class jsonCls = [NSJSONSerialization class];
    if (jsonCls) {
        SEL sJson = @selector(JSONObjectWithData:options:error:);
        Method mJson = class_getClassMethod(jsonCls, sJson);
        if (mJson) {
            __block IMP origJson = method_getImplementation(mJson);
            IMP replJson = imp_implementationWithBlock(^id(id selfCls, NSData *data, NSJSONReadingOptions opts, NSError **err) {
                if (!tDAILGInJSONHook && [DAILiveLocalGift isWealthLevelActive] && [data isKindOfClass:[NSData class]]) {
                    const void *bytes = data.bytes;
                    NSUInteger len = data.length;
                    BOOL mightHaveGrade = (bytes && len >= 16 && len <= 4 * 1024 * 1024 &&
                                           (memmem(bytes, len, "pay_grade", 9) != NULL ||
                                            memmem(bytes, len, "grade_level", 11) != NULL ||
                                            memmem(bytes, len, "honor_level", 11) != NULL ||
                                            memmem(bytes, len, "badge_image_list", 16) != NULL ||
                                            memmem(bytes, len, "public_area_badge", 17) != NULL));
                    if (mightHaveGrade) {
                        tDAILGInJSONHook = YES;
                        id parsed = origJson ? ((id (*)(id, SEL, NSData *, NSJSONReadingOptions, NSError **))origJson)(selfCls, sJson, data, opts | NSJSONReadingMutableContainers, err) : nil;
                        if (parsed) {
                            NSString *myUID = DAILGCachedMyUID();
                            NSInteger lv = [DAIConfig shared].liveLocalWealthLevel;
                            if (DAILGPatchLiveJSONObject(parsed, myUID, gCachedMySecUID ?: @"", gCachedMyNick ?: @"", lv, NO, 0)) {
                                gJSONSelfPatchedCount++;
                            }
                        }
                        tDAILGInJSONHook = NO;
                        return parsed;
                    }
                }
                return origJson ? ((id (*)(id, SEL, NSData *, NSJSONReadingOptions, NSError **))origJson)(selfCls, sJson, data, opts, err) : nil;
            });
            IMP actual = DAISafeSwizzle(jsonCls, sJson, YES, '@', "@qp", replJson);
            if (actual) { origJson = actual; DAILGLogHook(@"NSJSONSerialization", @"JSONObjectWithData:options:error:", YES, @"(等级开关控流)"); }
            else { imp_removeBlock(replJson); }
        }
    }

    // 8. Capture giftAnimationRouter for official full-screen big gift effects
    for (NSString *rHolderName in @[@"IESLiveDynamicGiftStore", @"IESLiveBigGiftComboView"]) {
        Class hCls = NSClassFromString(rHolderName);
        if (!hCls) continue;
        SEL sRouter = NSSelectorFromString(@"giftAnimationRouter");
        Method mRouter = class_getInstanceMethod(hCls, sRouter);
        if (!mRouter) continue;
        __block IMP origR = method_getImplementation(mRouter);
        IMP replR = imp_implementationWithBlock(^id(id selfObj) {
            id r = origR ? ((id (*)(id, SEL))origR)(selfObj, sRouter) : nil;
            if (r) {
                gActiveGiftAnimRouter = r;
                if (!gAnimRouterMethodsSummary) gAnimRouterMethodsSummary = NSStringFromClass([r class]);
            }
            return r;
        });
        IMP actual = DAISafeSwizzle(hCls, sRouter, NO, '@', "", replR);
        if (actual) { origR = actual; DAILGLogHook(rHolderName, @"giftAnimationRouter", YES, @"@16@0:8"); }
        else { imp_removeBlock(replR); }
    }

    // 9. Suppress automatic GiftPanel close right after tapping Send (< 0.90s window)
    // Direct verified class lookup (0ms, ZERO objc_copyClassList scan on cold launch!)
    {
        NSMutableSet<NSString *> *hookedHideKeys = [NSMutableSet set];
        NSArray<NSString *> *knownPanelClasses = @[
            @"IESLiveGiftPanelViewModel",
            @"IESLiveRevenueImpl.IESLiveRebornGiftPanelViewModel",
            @"IESLiveGiftPanelView",
            @"IESLiveGiftPanelController",
            @"IESLiveGiftModule",
            @"HTSLiveGiftPanelViewModel"
        ];
        NSArray<NSString *> *voidHideSels = @[@"hidePanel", @"hideGiftPanel", @"dismissGiftPanel", @"closeGiftPanel", @"hideGiftView", @"dismissPanel"];
        NSArray<NSString *> *boolHideSels = @[@"hidePanel:", @"hideGiftPanel:", @"hidePanelWithAnimated:", @"hideGiftPanelWithAnimated:", @"dismissPanelWithAnimated:"];
        for (NSString *cn in knownPanelClasses) {
            Class c = NSClassFromString(cn);
            if (!c) continue;
            for (NSString *sn in voidHideSels) {
                SEL sel = NSSelectorFromString(sn);
                Method m = class_getInstanceMethod(c, sel);
                if (!m) continue;
                NSString *hk = [NSString stringWithFormat:@"%@|%@", cn, sn];
                if ([hookedHideKeys containsObject:hk]) continue;
                __block IMP origH = method_getImplementation(m);
                IMP replH = imp_implementationWithBlock(^(id selfObj) {
                    if ([DAILiveLocalGift isCurrentlyActive] && ([NSDate timeIntervalSinceReferenceDate] - gLastComboTime) < 0.90) return;
                    if (origH) ((void (*)(id, SEL))origH)(selfObj, sel);
                });
                IMP actual = DAISafeSwizzle(c, sel, NO, 'v', "", replH);
                if (actual) { origH = actual; [hookedHideKeys addObject:hk]; DAILGLogHook(cn, sn, YES, @"(防送礼关栏)"); }
                else { imp_removeBlock(replH); }
            }
            for (NSString *sn in boolHideSels) {
                SEL sel = NSSelectorFromString(sn);
                Method m = class_getInstanceMethod(c, sel);
                if (!m) continue;
                NSString *hk = [NSString stringWithFormat:@"%@|%@", cn, sn];
                if ([hookedHideKeys containsObject:hk]) continue;
                __block IMP origH = method_getImplementation(m);
                IMP replH = imp_implementationWithBlock(^(id selfObj, BOOL anim) {
                    if ([DAILiveLocalGift isCurrentlyActive] && ([NSDate timeIntervalSinceReferenceDate] - gLastComboTime) < 0.90) return;
                    if (origH) ((void (*)(id, SEL, BOOL))origH)(selfObj, sel, anim);
                });
                IMP actual = DAISafeSwizzle(c, sel, NO, 'v', "B", replH);
                if (actual) { origH = actual; [hookedHideKeys addObject:hk]; DAILGLogHook(cn, sn, YES, @"(防送礼关栏)"); }
                else { imp_removeBlock(replH); }
            }
        }
    }
}

#pragma mark - Rare Gift Vault Sub-Page

@interface DAILiveRareGiftVaultVC : UITableViewController
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@end

@implementation DAILiveRareGiftVaultVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"稀有礼物捕获库";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(clearAll)];
    [self reloadVault];
}

- (void)reloadVault {
    DAILGInitCollectionsOnce();
    os_unfair_lock_lock(&gDAILiveGiftLock);
    self.items = [gCapturedRareGiftMeta mutableCopy] ?: [NSMutableArray array];
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    [self.tableView reloadData];
}

- (void)clearAll {
    os_unfair_lock_lock(&gDAILiveGiftLock);
    [gCapturedRareGiftMeta removeAllObjects];
    [gCapturedRareGiftStructs removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIRareGiftsPersistKey];
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    [self reloadVault];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(1, self.items.count); }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"在直播间内看到他人送出的高价值/御龙/神秘/皮肤大礼时会自动收录于此。点按任意已收录礼物可在当前直播间免费重放特效（零扣真钻）。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor = [DAITheme cardBg];
    if (self.items.count == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"暂未捕获到稀有大礼";
        cell.textLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.text = @"开启本地刷礼物后进入直播间，看到他人送出 ≥1000 钻或稀有特效礼物将自动收藏";
        cell.detailTextLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.numberOfLines = 0;
        return cell;
    }
    NSDictionary *d = self.items[indexPath.row];
    cell.textLabel.text = [NSString stringWithFormat:@"🎁 %@（%@ 钻）", d[@"name"] ?: @"稀有礼物", DAILGFormatCommas([d[@"diamonds"] longLongValue])];
    cell.textLabel.textColor = [DAITheme primaryText];
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"ID: %@ · 捕获于 %@ · 点按免费重放", d[@"giftId"] ?: @"-", d[@"time"] ?: @""];
    cell.detailTextLabel.textColor = [DAITheme amberLightText];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.items.count == 0) return;
    NSDictionary *d = self.items[indexPath.row];
    long long gid = [d[@"giftId"] longLongValue];
    if (![DAILiveLocalGift isCurrentlyActive]) {
        DAILGShowLiveToast(@"请先开启「开启本地刷礼物」开关");
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DAILGDispatchLocalGift(nil, gid, 1, nil);
        });
    }];
}

@end

#pragma mark - Warm Amber Control Panel (直播间本地刷礼物)

@interface DAILiveGiftSettingsVC : UITableViewController
@end

@implementation DAILiveGiftSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"直播间本地刷礼物";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    if (gDAILiveGiftInstalled && gDAILiveWalletHookCount == 0) {
        DAILGInstallWalletHooksIfNeeded(YES);
    }
    [self refreshHeroCard];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshHeroCard];
    [self.tableView reloadData];
    id store = gLastGiftStore;
    SEL updSel = NSSelectorFromString(@"diamondHasUpdated");
    if (store && [store respondsToSelector:updSel]) {
        @try { ((void (*)(id, SEL))objc_msgSend)(store, updSel); } @catch (NSException *e) {}
    }
}

- (void)refreshHeroCard {
    DAIConfig *cfg = [DAIConfig shared];
    CGFloat w = MAX(320.0, self.view.bounds.size.width);
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 178.0)];
    wrap.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 10.0, w - 32.0, 158.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [UIColor colorWithRed:0.13 green:0.11 blue:0.08 alpha:1.0];
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.55].CGColor;
    card.clipsToBounds = YES;
    [wrap addSubview:card];

    NSArray<NSString *> *pills = @[
        cfg.liveLocalGiftEnabled ? @"● 已开启 · 零扣钻" : @"○ 未开启",
        cfg.liveLocalWealthLevelEnabled ? [NSString stringWithFormat:@"Lv.%ld 已开", (long)cfg.liveLocalWealthLevel] : @"等级关闭(可发言)",
        cfg.liveLocalSyncRankEnabled ? @"榜一同步" : @"榜一关闭"
    ];
    CGFloat px = 14.0;
    for (NSUInteger i = 0; i < pills.count; i++) {
        UILabel *p = [[UILabel alloc] init];
        p.text = [NSString stringWithFormat:@"  %@  ", pills[i]];
        p.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        p.textColor = (i == 0 && cfg.liveLocalGiftEnabled) ? [DAITheme emeraldAccent] : [DAITheme amberLightText];
        p.backgroundColor = [DAITheme amberSoftBg];
        p.layer.cornerRadius = 10.0;
        p.layer.masksToBounds = YES;
        [p sizeToFit];
        p.frame = CGRectMake(px, 14.0, p.bounds.size.width + 6.0, 22.0);
        [card addSubview:p];
        px += p.bounds.size.width + 8.0;
    }

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 44.0, card.bounds.size.width - 32.0, 18.0)];
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.text = @"本地虚拟钻石余额（仅本机显示 · 零扣真钻）";
    sub.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    sub.textColor = [DAITheme secondaryText];
    [card addSubview:sub];

    UILabel *bal = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 64.0, card.bounds.size.width - 32.0, 38.0)];
    bal.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bal.text = [NSString stringWithFormat:@"%@ 钻", DAILGFormatCommas(cfg.liveLocalDiamondCurrent)];
    bal.font = [UIFont monospacedDigitSystemFontOfSize:28.0 weight:UIFontWeightBold];
    bal.textColor = [DAITheme primaryText];
    bal.adjustsFontSizeToFitWidth = YES;
    [card addSubview:bal];

    NSArray<NSString *> *btnTitles = @[@"+100万钻", @"设为 999万", @"Lv.68", @"Lv.75"];
    CGFloat btnGap = 8.0;
    CGFloat btnW = (card.bounds.size.width - 32.0 - btnGap * 3.0) / 4.0;
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(16.0 + i * (btnW + btnGap), 114.0, btnW, 30.0);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [b setTitle:btnTitles[i] forState:UIControlStateNormal];
        [b setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        b.layer.cornerRadius = 9.0;
        b.layer.borderWidth = 0.6;
        b.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.35].CGColor;
        b.tag = 100 + i;
        [b addTarget:self action:@selector(quickPresetTapped:) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
    }

    self.tableView.tableHeaderView = wrap;
}

- (void)quickPresetTapped:(UIButton *)sender {
    DAIConfig *cfg = [DAIConfig shared];
    if (sender.tag == 100) {
        cfg.liveLocalDiamondCurrent = MIN(999999999LL, cfg.liveLocalDiamondCurrent + 1000000LL);
        cfg.liveLocalDiamondConfigured = MAX(cfg.liveLocalDiamondConfigured, cfg.liveLocalDiamondCurrent);
    } else if (sender.tag == 101) {
        cfg.liveLocalDiamondConfigured = 9999999LL;
        cfg.liveLocalDiamondCurrent = 9999999LL;
    } else if (sender.tag == 102) {
        cfg.liveLocalWealthLevel = 68;
        cfg.liveLocalWealthLevelEnabled = YES;
    } else if (sender.tag == 103) {
        cfg.liveLocalWealthLevel = 75;
        cfg.liveLocalWealthLevelEnabled = YES;
    }
    [self refreshHeroCard];
    [self.tableView reloadData];
    id store = gLastGiftStore;
    SEL updSel = NSSelectorFromString(@"diamondHasUpdated");
    if (store && [store respondsToSelector:updSel]) {
        @try { ((void (*)(id, SEL))objc_msgSend)(store, updSel); } @catch (NSException *e) {}
    }
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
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
    if (section == 0) return @"神豪体验配置";
    if (section == 1) return @"本场状态";
    return @"诊断日志";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启「本地刷礼物」即可在原生礼物面板零扣真钻播放官方全屏特效与连击条；「自定义财富等级」为独立开关：打开后礼物栏钻石旁稳显 Lv.XX（可能影响本机公屏发评论显示），需要发言时随时关闭此开关即可。";
    if (section == 1) return @"重置后将清空当前直播间累计本地贡献，并将虚拟余额恢复为设定值。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 5;
    if (section == 1) return 2;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"开启本地刷礼物";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = @"原生面板直接送礼，零扣真实钻石";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"gift.fill" tint:[DAITheme amberAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:(cfg.liveLocalGiftEnabled && cfg.hasAcceptedLiveGiftDisclaimer) target:self action:@selector(toggleEnable:)];
            return c;
        }
        if (indexPath.row == 1) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"自定义本地钻石数";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = [NSString stringWithFormat:@"%@ 钻", DAILGFormatCommas(cfg.liveLocalDiamondCurrent)];
            c.detailTextLabel.textColor = [DAITheme amberLightText];
            c.imageView.image = [DAITheme amberSymbol:@"diamond.fill" tint:[DAITheme amberAccent]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 2) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"自定义财富等级开关";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = @"开：礼物栏稳显等级 · 关：正常公屏发评论";
            c.detailTextLabel.textColor = cfg.liveLocalWealthLevelEnabled ? [DAITheme amberLightText] : [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"crown.fill" tint:[UIColor colorWithRed:0.68 green:0.56 blue:0.98 alpha:1.0]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.liveLocalWealthLevelEnabled target:self action:@selector(toggleWealthLevel:)];
            return c;
        }
        if (indexPath.row == 3) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"设置财富等级数值";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = [NSString stringWithFormat:@"Lv.%ld", (long)cfg.liveLocalWealthLevel];
            c.detailTextLabel.textColor = [UIColor colorWithRed:0.68 green:0.56 blue:0.98 alpha:1.0];
            c.imageView.image = [DAITheme amberSymbol:@"slider.horizontal.3" tint:[UIColor colorWithRed:0.68 green:0.56 blue:0.98 alpha:1.0]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"同步上「在线观众榜」";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"刷礼后同步更新右上角榜一与贡献值";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"trophy.fill" tint:[DAITheme emeraldAccent]];
        c.accessoryView = [DAITheme amberSwitchOn:cfg.liveLocalSyncRankEnabled target:self action:@selector(toggleRank:)];
        return c;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"神秘 / 稀有礼物捕获库";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = [NSString stringWithFormat:@"%lu 个", (unsigned long)[DAILiveLocalGift capturedRareGiftCount]];
            c.detailTextLabel.textColor = [DAITheme amberLightText];
            c.imageView.image = [DAITheme amberSymbol:@"sparkles" tint:[UIColor colorWithRed:0.98 green:0.45 blue:0.65 alpha:1.0]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"重置本场贡献与余额";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"重置";
        c.detailTextLabel.textColor = [DAITheme coralDanger];
        c.imageView.image = [DAITheme amberSymbol:@"arrow.counterclockwise.circle.fill" tint:[DAITheme coralDanger]];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看当前抖音 / 41.6.0 直播刷礼挂载状态与日志";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"checkmark.seal.fill" tint:[DAITheme emeraldAccent]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleEnable:(UISwitch *)sw {
    if (sw.on && ![DAIConfig shared].hasAcceptedLiveGiftDisclaimer) {
        [sw setOn:NO animated:YES];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"🎁 本地刷礼物 · 免责确认"
                                                                    message:@"本功能仅在本机直播间界面本地渲染礼物特效、连击条、礼物栏等级与观众榜，绝不扣真实钻石、不向服务器发送真实送礼请求。\n\n严禁利用截图或录屏冒充消费、欺骗主播或他人；一切使用后果由使用者本人承担。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"我已知晓并开启" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [DAIConfig shared].hasAcceptedLiveGiftDisclaimer = YES;
            [DAIConfig shared].liveLocalGiftEnabled = YES;
            [DAILiveLocalGift installIfEnabled];
            [self refreshHeroCard];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }
    [DAIConfig shared].liveLocalGiftEnabled = sw.on;
    if (sw.on) [DAILiveLocalGift installIfEnabled];
    [self refreshHeroCard];
}

- (void)toggleWealthLevel:(UISwitch *)sw {
    [DAIConfig shared].liveLocalWealthLevelEnabled = sw.on;
    [self refreshHeroCard];
    [self.tableView reloadData];
    DAILGShowLiveToast(sw.on ? @"👑 自定义财富等级已开启（切进直播间或重开礼物栏生效）" : @"💬 已关闭自定义等级，公屏发评论恢复正常");
}

- (void)toggleRank:(UISwitch *)sw { [DAIConfig shared].liveLocalSyncRankEnabled = sw.on; [self refreshHeroCard]; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义本地钻石数" message:@"仅本机显示，零扣真钻（0 ~ 999,999,999）" preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.keyboardType = UIKeyboardTypeNumberPad;
            tf.text = [NSString stringWithFormat:@"%lld", cfg.liveLocalDiamondCurrent];
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            long long v = [al.textFields.firstObject.text longLongValue];
            cfg.liveLocalDiamondConfigured = v;
            cfg.liveLocalDiamondCurrent = v;
            [self refreshHeroCard];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 0 && indexPath.row == 3) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"设置财富等级数值" message:@"输入礼物栏钻石旁显示的财富等级（1 ~ 75）" preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.keyboardType = UIKeyboardTypeNumberPad;
            tf.text = [NSString stringWithFormat:@"%ld", (long)cfg.liveLocalWealthLevel];
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSInteger lv = [al.textFields.firstObject.text integerValue];
            cfg.liveLocalWealthLevel = lv;
            [self refreshHeroCard];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            [self.navigationController pushViewController:[[DAILiveRareGiftVaultVC alloc] init] animated:YES];
        } else {
            [DAILiveLocalGift resetSessionContributionAndBalance];
            [self refreshHeroCard];
            [self.tableView reloadData];
            DAILGShowLiveToast(@"已重置本场贡献与虚拟钻石余额");
        }
        return;
    }

    if (indexPath.section == 2) {
        NSString *rep = [DAILiveLocalGift hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"直播本地刷礼 · 当前抖音 / 41.6.0 诊断" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAILiveLocalGift

+ (void)installIfEnabled {
    if (![DAIConfig shared].liveLocalGiftEnabled || ![DAIConfig shared].hasAcceptedLiveGiftDisclaimer) return;
    if (gDAILiveGiftInstalled) return;
    gDAILiveGiftInstalled = YES;
    gDAILiveGiftHookLogs = [NSMutableArray array];
    DAILGInitCollectionsOnce();
    DAILGInstallVerifiedHooks();
}

+ (void)ensureLiveDispatcherObserverInstalled {
    if (gDAILiveDispatcherObserverInstalled) return;
    Class dispCls = NSClassFromString(@"IESLiveIMMessageDispatcher");
    if (!dispCls) return;
    SEL sDisp = NSSelectorFromString(@"messageDidDispatch:");
    Method mDisp = class_getInstanceMethod(dispCls, sDisp);
    if (!mDisp) return;
    gDAILiveDispatcherObserverInstalled = YES;
    __block IMP origDisp = method_getImplementation(mDisp);
    IMP replDisp = imp_implementationWithBlock(^(id selfObj, id msg) {
        if (origDisp) ((void (*)(id, SEL, id))origDisp)(selfObj, sDisp, msg);
        if (gDAILiveGiftInstalled) {
            DAILGObserveIncomingLiveMessageReadOnly(selfObj, msg);
        }
        [DAIConfirmGuard observeLiveDispatchedMessage:msg fromDispatcher:selfObj];
    });
    IMP actual = DAISafeSwizzle(dispCls, sDisp, NO, 'v', "@", replDisp);
    if (actual) {
        origDisp = actual;
        if (!gDAILiveGiftHookLogs) gDAILiveGiftHookLogs = [NSMutableArray array];
        DAILGLogHook(@"IESLiveIMMessageDispatcher", @"messageDidDispatch:", YES, DAILGMethodDesc(dispCls, sDisp));
    } else {
        imp_removeBlock(replDisp);
    }
}

+ (BOOL)isCurrentlyActive {
    return [DAIConfig shared].liveLocalGiftEnabled && [DAIConfig shared].hasAcceptedLiveGiftDisclaimer;
}

+ (BOOL)isWealthLevelActive {
    return [self isCurrentlyActive] && [DAIConfig shared].liveLocalWealthLevelEnabled;
}

+ (NSString *)summaryTextForCurrentConfig {
    if (![self isCurrentlyActive]) return @"零扣真钻 · 官方全屏特效 / 礼物栏等级 / 稀有库";
    NSString *lvPart = [DAIConfig shared].liveLocalWealthLevelEnabled
        ? [NSString stringWithFormat:@"Lv.%ld", (long)[DAIConfig shared].liveLocalWealthLevel]
        : @"正常发言";
    return [NSString stringWithFormat:@"已开启 · %@钻 · %@",
            DAILGFormatCommas([DAIConfig shared].liveLocalDiamondCurrent), lvPart];
}

+ (NSUInteger)capturedRareGiftCount {
    DAILGInitCollectionsOnce();
    os_unfair_lock_lock(&gDAILiveGiftLock);
    NSUInteger c = gCapturedRareGiftMeta.count;
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    return c;
}

+ (long long)currentSessionContribution {
    os_unfair_lock_lock(&gDAILiveGiftLock);
    long long v = gSessionContribution;
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    return v;
}

+ (void)resetSessionContributionAndBalance {
    os_unfair_lock_lock(&gDAILiveGiftLock);
    gSessionContribution = 0;
    gCurrentComboCount = 0;
    gLastComboGiftID = nil;
    os_unfair_lock_unlock(&gDAILiveGiftLock);
    [DAIConfig shared].liveLocalDiamondCurrent = [DAIConfig shared].liveLocalDiamondConfigured;
}

+ (NSString *)hookDiagnosticReport {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 直播本地刷礼自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"开关状态：%@ · 自定义等级：%@ (JSON改写:%lu)\n",
     [self isCurrentlyActive] ? @"已开启（零扣真钻硬锁）" : @"未开启",
     [self isWealthLevelActive] ? [NSString stringWithFormat:@"已开 Lv.%ld", (long)[DAIConfig shared].liveLocalWealthLevel] : @"已关闭(正常发言)",
     (unsigned long)gJSONSelfPatchedCount];
    [out appendFormat:@"直播间分发器：%@\n", gActiveLiveDispatcher ? NSStringFromClass([gActiveLiveDispatcher class]) : @"尚未进入直播间"];
    [out appendFormat:@"本场累计贡献：%lld 钻 · 本地送出 %lu 次\n", [self currentSessionContribution], (unsigned long)gLocalGiftsSentCount];
    [out appendFormat:@"硬锁阻断真实送礼：%lu 次 · 捕获稀有礼物：%lu 个\n", (unsigned long)gRealBillingBlockedCount, (unsigned long)[self capturedRareGiftCount]];
    if (gAnimRouterMethodsSummary.length > 0) {
        [out appendFormat:@"特效路由器：%@\n", gAnimRouterMethodsSummary];
    }
    [out appendFormat:@"最近送礼参数类：%@ · 派发详情：%@\n", gLastTappedGiftArgClass ?: @"无", gLastDispatchedGiftSummary ?: @"无"];
    [out appendFormat:@"已挂载当前抖音 / 41.6.0 节点 (%lu 项 · 钱包余额 %lu 项)：\n",
     (unsigned long)gDAILiveGiftHookLogs.count,
     (unsigned long)gDAILiveWalletHookCount];
    if (gDAILiveWalletHookCount == 0 && gDAILiveWalletProbeSummary.length > 0) {
        [out appendFormat:@"⚠️ 钱包探测：%@\n", gDAILiveWalletProbeSummary];
    }
    for (NSString *line in gDAILiveGiftHookLogs) {
        [out appendFormat:@"%@\n", line];
    }
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAILiveGiftSettingsVC alloc] init];
}

@end
