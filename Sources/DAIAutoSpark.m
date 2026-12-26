#import "DAIAutoSpark.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

#pragma mark - Storage Keys & Models

static NSString * const kDAISparkTargetsStoreKey = @"dai_v104_spark_targets_by_uid";
static NSString * const kDAISparkSentLedgerKey   = @"dai_v104_spark_sent_ledger";

@interface DAISparkFriend : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *secUid;
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *remarkName;
@property (nonatomic, copy) NSString *uniqueId;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, assign) BOOL selected;
- (NSString *)displayTitle;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)d;
@end

@implementation DAISparkFriend
- (NSString *)displayTitle {
    if (self.remarkName.length > 0 && self.nickname.length > 0 && ![self.remarkName isEqualToString:self.nickname]) {
        return [NSString stringWithFormat:@"%@（%@）", self.remarkName, self.nickname];
    }
    if (self.remarkName.length > 0) return self.remarkName;
    return self.nickname.length > 0 ? self.nickname : (self.uid ?: @"");
}
- (NSDictionary *)toDictionary {
    return @{
        @"uid": self.uid ?: @"",
        @"secUid": self.secUid ?: @"",
        @"nickname": self.nickname ?: @"",
        @"remarkName": self.remarkName ?: @"",
        @"uniqueId": self.uniqueId ?: @"",
        @"avatarURL": self.avatarURL ?: @""
    };
}
+ (nullable instancetype)fromDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    NSString *u = [d[@"uid"] isKindOfClass:[NSString class]] ? d[@"uid"] : @"";
    if (u.length == 0) return nil;
    DAISparkFriend *f = [[DAISparkFriend alloc] init];
    f.uid = u;
    f.secUid = [d[@"secUid"] isKindOfClass:[NSString class]] ? d[@"secUid"] : @"";
    f.nickname = ([d[@"nickname"] isKindOfClass:[NSString class]] && [d[@"nickname"] length] > 0) ? d[@"nickname"] : u;
    f.remarkName = [d[@"remarkName"] isKindOfClass:[NSString class]] ? d[@"remarkName"] : @"";
    f.uniqueId = [d[@"uniqueId"] isKindOfClass:[NSString class]] ? d[@"uniqueId"] : @"";
    f.avatarURL = [d[@"avatarURL"] isKindOfClass:[NSString class]] ? d[@"avatarURL"] : @"";
    f.selected = YES;
    return f;
}
@end

#pragma mark - Runtime State

static os_unfair_lock gSparkLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSDictionary *> *gSparkToastQueue = nil;
static BOOL gSparkToastShowing = NO;
static __weak UIView *gActiveSparkToastView = nil;
static BOOL gSparkBatchRunning = NO;
static BOOL gColdLaunchCheckConsumed = NO;
static BOOL gColdLaunchCheckInFlight = NO;
static NSInteger gColdLaunchUIDWaitRetries = 0;
static NSMutableArray<NSString *> *gSparkSendTraces = nil;
static NSString *gSparkIMClassProbeSummary = nil;
static BOOL gSparkIMCaptureInstalled = NO;
static __weak id gCapturedTIMXRootObject = nil;
static __weak id gCapturedTIMXSender = nil;
static __weak id gCapturedAWEIMSendCtrl = nil;
static NSUInteger gSparkCaptureHookCount = 0;

static void DAISparkInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gSparkToastQueue = [NSMutableArray array];
        gSparkSendTraces = [NSMutableArray array];
    });
}

static void DAISparkRecordTrace(NSString *line) {
    if (line.length == 0) return;
    DAISparkInitOnce();
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *entry = [NSString stringWithFormat:@"[%@] %@", [df stringFromDate:[NSDate date]], line];
    os_unfair_lock_lock(&gSparkLock);
    [gSparkSendTraces insertObject:entry atIndex:0];
    while (gSparkSendTraces.count > 18) [gSparkSendTraces removeLastObject];
    os_unfair_lock_unlock(&gSparkLock);
}

#pragma mark - Safe KVC & Login User Helpers (Verified 40.6.0)

static id DAISparkKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static void DAISparkSafeSet(id obj, NSString *key, id value) {
    if (!obj || key.length == 0 || !value) return;
    NSString *setter = [NSString stringWithFormat:@"set%@%@:", [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
    if (![obj respondsToSelector:NSSelectorFromString(setter)]) return;
    @try { [obj setValue:value forKey:key]; } @catch (NSException *e) {}
}

static NSString *DAISparkStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static NSString *DAISparkExtractAvatarURL(id obj) {
    if (!obj) return @"";
    if ([obj isKindOfClass:[NSString class]]) return [(NSString *)obj hasPrefix:@"http"] ? obj : @"";
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSArray *list = obj[@"url_list"];
        if ([list isKindOfClass:[NSArray class]] && list.count > 0 && [list.firstObject isKindOfClass:[NSString class]]) {
            return list.firstObject;
        }
    }
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList"]) {
        id list = DAISparkKVC(obj, k);
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return @"";
}

static UIViewController *DAISparkFindHomeVC(UIViewController *vc) {
    if (!vc) return nil;
    NSString *cn = NSStringFromClass([vc class]);
    if ([cn containsString:@"UserHomeViewController"]) return vc;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *c in [(UITabBarController *)vc viewControllers]) {
            UIViewController *hit = DAISparkFindHomeVC(c);
            if (hit) return hit;
        }
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *c in [(UINavigationController *)vc viewControllers]) {
            UIViewController *hit = DAISparkFindHomeVC(c);
            if (hit) return hit;
        }
    }
    for (UIViewController *c in vc.childViewControllers) {
        UIViewController *hit = DAISparkFindHomeVC(c);
        if (hit) return hit;
    }
    return nil;
}

static id DAISparkCurrentLoginUser(void) {
    NSArray<NSString *> *clsNames = @[@"AWEUserService", @"DYUserServiceImp", @"AWEAccountManager", @"IESLiveUserServiceImpl"];
    NSArray<NSString *> *singletonSels = @[@"sharedService", @"sharedInstance", @"defaultService", @"sharedManager", @"defaultManager"];
    NSArray<NSString *> *userSels = @[@"currentLoginUser", @"currentUser", @"user"];
    for (NSString *cn in clsNames) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        for (NSString *ss in singletonSels) {
            SEL s = NSSelectorFromString(ss);
            if (![cls respondsToSelector:s]) continue;
            id inst = nil;
            @try { inst = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (NSException *e) {}
            if (!inst) continue;
            for (NSString *us in userSels) {
                id u = DAISparkKVC(inst, us);
                if (u && DAISparkStr(DAISparkKVC(u, @"userID")).length > 0) return u;
            }
        }
    }
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    UIViewController *homeVC = DAISparkFindHomeVC(win.rootViewController);
    if (homeVC) {
        for (NSString *k in @[@"user", @"userModel", @"userForTabVC"]) {
            id u = DAISparkKVC(homeVC, k);
            if (u && DAISparkStr(DAISparkKVC(u, @"userID")).length > 0) return u;
        }
    }
    return nil;
}

static NSString *DAISparkCurrentMyUID(void) {
    return DAISparkStr(DAISparkKVC(DAISparkCurrentLoginUser(), @"userID"));
}

static NSString *DAISparkCurrentMySecUID(void) {
    return DAISparkStr(DAISparkKVC(DAISparkCurrentLoginUser(), @"secUserID"));
}

static NSString *DAISparkTodayDateKey(void) {
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyy-MM-dd";
    return [df stringFromDate:[NSDate date]];
}

static NSString *DAISparkNowHHMM(void) {
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm";
    return [df stringFromDate:[NSDate date]];
}

static NSString *DAISparkFormatMinute(NSInteger totalMinutes) {
    NSInteger m = MAX(0, MIN(1439, totalMinutes));
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(m / 60), (long)(m % 60)];
}

static NSString *DAISparkWindowDisplayText(void) {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.autoSparkTimeWindowEnabled) return @"全天允许";
    return [NSString stringWithFormat:@"%@ - %@",
            DAISparkFormatMinute(cfg.autoSparkStartMinute),
            DAISparkFormatMinute(cfg.autoSparkEndMinute)];
}

static BOOL DAISparkIsNowInsideAllowedWindow(void) {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.autoSparkTimeWindowEnabled) return YES;
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *comps = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:[NSDate date]];
    NSInteger nowMin = comps.hour * 60 + comps.minute;
    NSInteger startMin = cfg.autoSparkStartMinute;
    NSInteger endMin = cfg.autoSparkEndMinute;
    if (startMin <= endMin) {
        return (nowMin >= startMin && nowMin <= endMin);
    }
    // Overnight window (e.g., 22:00 - 02:00)
    return (nowMin >= startMin || nowMin <= endMin);
}

#pragma mark - Per-Account Selected Targets & Daily Ledger Persistence

static NSArray<DAISparkFriend *> *DAISparkLoadTargetsForUID(NSString *myUID) {
    NSString *acct = myUID.length > 0 ? myUID : @"default";
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDAISparkTargetsStoreKey];
    NSArray *raw = [all[acct] isKindOfClass:[NSArray class]] ? all[acct] : @[];
    NSMutableArray<DAISparkFriend *> *out = [NSMutableArray array];
    for (id item in raw) {
        DAISparkFriend *f = [DAISparkFriend fromDictionary:item];
        if (f) [out addObject:f];
    }
    return out;
}

static void DAISparkSaveTargetsForUID(NSString *myUID, NSArray<DAISparkFriend *> *targets) {
    NSString *acct = myUID.length > 0 ? myUID : @"default";
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *all = [[ud dictionaryForKey:kDAISparkTargetsStoreKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *arr = [NSMutableArray array];
    for (DAISparkFriend *f in targets) {
        if (f.uid.length > 0) [arr addObject:[f toDictionary]];
    }
    all[acct] = arr;
    [ud setObject:all forKey:kDAISparkTargetsStoreKey];
    [ud synchronize];
}

static NSDictionary<NSString *, NSString *> *DAISparkLoadTodaySentMap(NSString *myUID) {
    NSString *acct = myUID.length > 0 ? myUID : @"default";
    NSString *key = [NSString stringWithFormat:@"%@|%@", acct, DAISparkTodayDateKey()];
    NSDictionary *ledger = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDAISparkSentLedgerKey];
    NSDictionary *dayMap = [ledger[key] isKindOfClass:[NSDictionary class]] ? ledger[key] : @{};
    return dayMap;
}

static void DAISparkMarkTargetSentToday(NSString *myUID, NSString *targetUID) {
    if (targetUID.length == 0) return;
    NSString *acct = myUID.length > 0 ? myUID : @"default";
    NSString *today = DAISparkTodayDateKey();
    NSString *key = [NSString stringWithFormat:@"%@|%@", acct, today];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *ledger = [[ud dictionaryForKey:kDAISparkSentLedgerKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    // Prune stale days if ledger grows beyond 14 entries
    if (ledger.count > 14) {
        NSArray *keys = [ledger.allKeys sortedArrayUsingSelector:@selector(compare:)];
        while (keys.count > 10 && ledger.count > 10) {
            NSString *oldest = keys.firstObject;
            if (![oldest isEqualToString:key]) [ledger removeObjectForKey:oldest];
            keys = [keys subarrayWithRange:NSMakeRange(1, keys.count - 1)];
        }
    }
    NSMutableDictionary *dayMap = [ledger[key] isKindOfClass:[NSDictionary class]]
        ? [ledger[key] mutableCopy] : [NSMutableDictionary dictionary];
    dayMap[targetUID] = DAISparkNowHHMM();
    ledger[key] = dayMap;
    [ud setObject:ledger forKey:kDAISparkSentLedgerKey];
    [ud synchronize];
}

static void DAISparkResetTodaySentForUID(NSString *myUID) {
    NSString *acct = myUID.length > 0 ? myUID : @"default";
    NSString *key = [NSString stringWithFormat:@"%@|%@", acct, DAISparkTodayDateKey()];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *ledger = [[ud dictionaryForKey:kDAISparkSentLedgerKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    [ledger removeObjectForKey:key];
    [ud setObject:ledger forKey:kDAISparkSentLedgerKey];
    [ud synchronize];
}

#pragma mark - Strictly Sequential Non-Overlapping Top Toast Banner Queue

static void DAISparkPumpToastQueue(void);

static void DAISparkDismissCurrentToast(UIView *banner) {
    if (!banner || banner.tag == 99) return;
    banner.tag = 99; // marking dismissing
    [UIView animateWithDuration:0.20 animations:^{
        banner.alpha = 0.0;
        banner.transform = CGAffineTransformMakeTranslation(0, -18.0);
    } completion:^(BOOL finished) {
        [banner removeFromSuperview];
        if (gActiveSparkToastView == banner) gActiveSparkToastView = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            gSparkToastShowing = NO;
            DAISparkPumpToastQueue();
        });
    }];
}

static void DAISparkPumpToastQueue(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAISparkInitOnce();
        if (gSparkToastShowing || gSparkToastQueue.count == 0) return;

        NSDictionary *item = gSparkToastQueue.firstObject;
        [gSparkToastQueue removeObjectAtIndex:0];

        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) {
            gSparkToastShowing = NO;
            return;
        }

        gSparkToastShowing = YES;
        NSString *text = item[@"text"] ?: @"";
        UIColor *accent = item[@"accent"] ?: [DAITheme amberAccent];
        NSTimeInterval dur = [item[@"duration"] doubleValue];
        if (dur < 1.2) dur = 1.9;

        CGFloat maxW = MIN(win.bounds.size.width - 36.0, 340.0);
        UIView *banner = [[UIView alloc] init];
        banner.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.13 alpha:0.95];
        banner.layer.cornerRadius = 15.0;
        banner.layer.borderWidth = 1.0;
        banner.layer.borderColor = [accent colorWithAlphaComponent:0.65].CGColor;
        banner.layer.shadowColor = [UIColor blackColor].CGColor;
        banner.layer.shadowOpacity = 0.36;
        banner.layer.shadowOffset = CGSizeMake(0, 6);
        banner.layer.shadowRadius = 14.0;
        banner.userInteractionEnabled = YES;

        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = text;
        lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme primaryText];
        lbl.numberOfLines = 2;
        lbl.textAlignment = NSTextAlignmentCenter;
        CGSize sz = [lbl sizeThatFits:CGSizeMake(maxW - 28.0, 48.0)];
        CGFloat bw = MAX(148.0, MIN(maxW, sz.width + 28.0));
        CGFloat bh = MAX(36.0, sz.height + 16.0);
        CGFloat topY = MAX(24.0, win.safeAreaInsets.top) + 8.0;

        banner.frame = CGRectMake(floor((win.bounds.size.width - bw) * 0.5), topY, bw, bh);
        lbl.frame = CGRectMake(14.0, 8.0, bw - 28.0, bh - 16.0);
        [banner addSubview:lbl];

        banner.alpha = 0.0;
        banner.transform = CGAffineTransformMakeTranslation(0, -18.0);
        [win addSubview:banner];
        [win bringSubviewToFront:banner];
        gActiveSparkToastView = banner;

        [UIView animateWithDuration:0.24 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:0.6 options:0 animations:^{
            banner.alpha = 1.0;
            banner.transform = CGAffineTransformIdentity;
        } completion:nil];

        __weak UIView *weakBanner = banner;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dur * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DAISparkDismissCurrentToast(weakBanner);
        });
    });
}

static void DAISparkEnqueueToast(NSString *text, UIColor * _Nullable accent, NSTimeInterval duration) {
    if (text.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        DAISparkInitOnce();
        [gSparkToastQueue addObject:@{
            @"text": text,
            @"accent": accent ?: [DAITheme amberAccent],
            @"duration": @(duration)
        }];
        DAISparkPumpToastQueue();
    });
}

#pragma mark - 40.6.0 Native IM Runtime Discovery & Multi-Strategy Sender

static NSString *DAISparkConversationID(NSString *myUID, NSString *targetUID) {
    if (myUID.length == 0 || targetUID.length == 0) return @"";
    long long a = myUID.longLongValue;
    long long b = targetUID.longLongValue;
    NSString *lo = (a > 0 && b > 0) ? ((a <= b) ? myUID : targetUID) : (([myUID compare:targetUID] <= 0) ? myUID : targetUID);
    NSString *hi = (a > 0 && b > 0) ? ((a <= b) ? targetUID : myUID) : (([myUID compare:targetUID] <= 0) ? targetUID : myUID);
    return [NSString stringWithFormat:@"0:1:%@:%@", lo, hi];
}

static id DAISparkResolveSingleton(Class cls) {
    if (!cls) return nil;
    for (NSString *sn in @[@"sharedInstance", @"sharedManager", @"sharedService", @"defaultManager", @"defaultService", @"sharedSender", @"shared"]) {
        SEL s = NSSelectorFromString(sn);
        if ([cls respondsToSelector:s]) {
            @try {
                id obj = ((id (*)(id, SEL))objc_msgSend)(cls, s);
                if (obj) return obj;
            } @catch (NSException *e) {}
        }
    }
    return nil;
}

static void DAISparkProbeIMClassesOnce(void) {
    if (gSparkIMClassProbeSummary) return;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    // Inspect exact 40.6.0 confirmed IM classes (both class methods AND instance methods!)
    NSArray<NSString *> *keyClasses = @[
        @"AWEIMSendMessageController",
        @"AWEIMShareAndForwardMessageSender",
        @"AWEIMShareModel",
        @"AWEIMMessageConversation",
        @"AWEIMTextMessage",
        @"TIMXOConversation",
        @"TIMXMessageSender",
        @"TIMXConversationORMCacheServiceIMPL",
        @"IESIMClient",
        @"IESIMConversationDataManager",
        @"TIMXSDKInstance",
        @"TIMXOSDKInstance"
    ];
    for (NSString *cn in keyClasses) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        NSMutableArray<NSString *> *cmList = [NSMutableArray array];
        unsigned int cmc = 0;
        Method *cml = class_copyMethodList(object_getClass(c), &cmc);
        for (unsigned int j = 0; j < cmc && cmList.count < 8; j++) {
            NSString *sn = NSStringFromSelector(method_getName(cml[j]));
            NSString *low = sn.lowercaseString;
            if ([low containsString:@"share"] || [low containsString:@"inst"] || [low containsString:@"conv"] ||
                [low containsString:@"root"] || [low containsString:@"send"] || [low containsString:@"default"] ||
                [low containsString:@"model"] || [low containsString:@"create"]) {
                [cmList addObject:[NSString stringWithFormat:@"+%@", sn]];
            }
        }
        if (cml) free(cml);

        NSMutableArray<NSString *> *imList = [NSMutableArray array];
        unsigned int imc = 0;
        Method *iml = class_copyMethodList(c, &imc);
        for (unsigned int j = 0; j < imc && imList.count < 8; j++) {
            NSString *sn = NSStringFromSelector(method_getName(iml[j]));
            NSString *low = sn.lowercaseString;
            if ([low containsString:@"initwith"] || [low containsString:@"sendmessage"] || [low containsString:@"rootobject"] ||
                [low containsString:@"conversationwith"] || [low containsString:@"sendtext"]) {
                [imList addObject:[NSString stringWithFormat:@"-%@", sn]];
            }
        }
        if (iml) free(iml);

        [lines addObject:[NSString stringWithFormat:@"%@ [%@ | %@]", cn,
                          [cmList componentsJoinedByString:@","],
                          [imList componentsJoinedByString:@","]]];
    }
    gSparkIMClassProbeSummary = lines.count > 0 ? [lines componentsJoinedByString:@"\n"] : @"(未探测到关键 IM 类)";
}

static id DAISparkResolveTIMXRootObject(void) {
    id captured = gCapturedTIMXRootObject;
    if (captured) return captured;
    NSArray<NSString *> *holders = @[
        @"IESIMClient", @"TIMXSDKInstance", @"TIMXOSDKInstance",
        @"AWEIMClient", @"IESIMSDKManager", @"TIMXInstance",
        @"IESIMConversationDataManager", @"AWEIMManager"
    ];
    for (NSString *cn in holders) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        for (NSString *cs in @[@"rootObject", @"currentRootObject", @"sharedRootObject", @"defaultRootObject"]) {
            SEL s = NSSelectorFromString(cs);
            if ([cls respondsToSelector:s]) {
                @try {
                    id r = ((id (*)(id, SEL))objc_msgSend)(cls, s);
                    if (r) return r;
                } @catch (NSException *e) {}
            }
        }
        id inst = DAISparkResolveSingleton(cls);
        if (!inst) continue;
        for (NSString *pk in @[@"rootObject", @"timxRootObject", @"sdkRootObject", @"imRootObject", @"timRootObject", @"client", @"sdkInstance"]) {
            id v = DAISparkKVC(inst, pk);
            if (!v) continue;
            NSString *vcn = NSStringFromClass([v class]) ?: @"";
            if ([vcn containsString:@"RootObject"]) return v;
            id nested = DAISparkKVC(v, @"rootObject") ?: DAISparkKVC(v, @"timxRootObject");
            if (nested) return nested;
        }
    }
    // Check HTSServiceCenter / TIMXRootObject shared getters
    Class rootCls = NSClassFromString(@"TIMXRootObject");
    if (rootCls) {
        id r = DAISparkResolveSingleton(rootCls);
        if (r) return r;
    }
    return nil;
}

static id DAISparkObtainTIMXConversation(NSString *convID, NSString *targetUID, NSString * _Nullable secUid) {
    if (convID.length == 0) return nil;
    id rootObj = DAISparkResolveTIMXRootObject();

    // 1. TIMX multi-root factory (+instanceWithRootObject:identifier: / +conversationWithIdentifier:rootObject:)
    if (rootObj) {
        for (NSString *cn in @[@"TIMXOConversation", @"IESIMConversation", @"TIMXConversation"]) {
            Class cls = NSClassFromString(cn);
            if (!cls) continue;
            for (NSString *sn in @[@"instanceWithRootObject:identifier:", @"conversationWithRootObject:identifier:"]) {
                SEL s = NSSelectorFromString(sn);
                if ([cls respondsToSelector:s]) {
                    @try {
                        id conv = ((id (*)(id, SEL, id, id))objc_msgSend)(cls, s, rootObj, convID);
                        if (conv) return conv;
                    } @catch (NSException *e) {}
                }
            }
            for (NSString *sn in @[@"conversationWithIdentifier:rootObject:", @"conversationWithIdentifier:inRootObject:"]) {
                SEL s = NSSelectorFromString(sn);
                if ([cls respondsToSelector:s]) {
                    @try {
                        id conv = ((id (*)(id, SEL, id, id))objc_msgSend)(cls, s, convID, rootObj);
                        if (conv) return conv;
                    } @catch (NSException *e) {}
                }
            }
        }
        // TIMXConversationORMCacheServiceIMPL (confirmed present in 40.6.0!)
        Class cacheCls = NSClassFromString(@"TIMXConversationORMCacheServiceIMPL");
        if (cacheCls) {
            id cacheInst = nil;
            SEL sInst = NSSelectorFromString(@"instanceWithRootObject:");
            if ([cacheCls respondsToSelector:sInst]) {
                @try { cacheInst = ((id (*)(id, SEL, id))objc_msgSend)(cacheCls, sInst, rootObj); } @catch (NSException *e) {}
            }
            if (!cacheInst) cacheInst = DAISparkResolveSingleton(cacheCls);
            if (cacheInst) {
                for (NSString *qSel in @[@"conversationWithIdentifier_QueryFromCache:", @"conversationWithIdentifier_QueryFromDB:"]) {
                    SEL qs = NSSelectorFromString(qSel);
                    if ([cacheInst respondsToSelector:qs]) {
                        @try {
                            id c = ((id (*)(id, SEL, id))objc_msgSend)(cacheInst, qs, convID);
                            if (c) return c;
                        } @catch (NSException *e) {}
                    }
                }
            }
        }
    }

    // 2. Direct TIMXOConversation / IESIMConversation class & manager singletons
    for (NSString *cn in @[@"TIMXOConversation", @"IESIMConversation", @"TIMXConversation"]) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        SEL s1 = NSSelectorFromString(@"conversationWithIdentifier:");
        if ([cls respondsToSelector:s1]) {
            @try {
                id conv = ((id (*)(id, SEL, id))objc_msgSend)(cls, s1, convID);
                if (conv) return conv;
            } @catch (NSException *e) {}
        }
    }
    for (NSString *mgrName in @[@"TIMXOConversationManager", @"IESIMConversationDataManager", @"AWEIMConversationManager", @"IESIMConversationService"]) {
        id mgr = DAISparkResolveSingleton(NSClassFromString(mgrName));
        if (!mgr) continue;
        for (NSString *sn in @[@"conversationWithIdentifier:", @"conversationWithID:", @"conversationWithOtherUserID:"]) {
            SEL s = NSSelectorFromString(sn);
            if ([mgr respondsToSelector:s]) {
                NSString *arg = [sn containsString:@"OtherUser"] ? targetUID : convID;
                @try {
                    id conv = ((id (*)(id, SEL, id))objc_msgSend)(mgr, s, arg);
                    if (conv) return conv;
                } @catch (NSException *e) {}
            }
        }
    }
    return nil;
}

static id DAISparkObtainAWEConversation(NSString *convID, NSString *targetUID, NSString * _Nullable secUid) {
    if (convID.length == 0) return nil;
    Class aweConvCls = NSClassFromString(@"AWEIMMessageConversation");
    if (aweConvCls) {
        for (NSString *sn in @[@"conversationWithIdentifier:", @"conversationWithConversationID:", @"conversationWithID:"]) {
            SEL s = NSSelectorFromString(sn);
            if ([aweConvCls respondsToSelector:s]) {
                @try {
                    id conv = ((id (*)(id, SEL, id))objc_msgSend)(aweConvCls, s, convID);
                    if (conv) return conv;
                } @catch (NSException *e) {}
            }
        }
        for (NSString *initSn in @[@"initWithConversationID:", @"initWithConversationId:", @"initWithIdentifier:"]) {
            SEL s = NSSelectorFromString(initSn);
            if ([aweConvCls instancesRespondToSelector:s]) {
                @try {
                    id conv = ((id (*)(id, SEL, id))objc_msgSend)([aweConvCls alloc], s, convID);
                    if (conv) return conv;
                } @catch (NSException *e) {}
            }
        }
    }
    return nil;
}

static id DAISparkBuildAWEIMTextMessage(NSString *text, NSString *targetUID, NSString *secUid, NSString *convID) {
    Class txtCls = NSClassFromString(@"AWEIMTextMessage");
    if (!txtCls) return nil;
    id msg = nil;
    NSDictionary *cDict = @{@"text": text ?: @"🔥", @"aweType": @(0)};
    SEL initDict = NSSelectorFromString(@"initWithContentDict:");
    if ([txtCls instancesRespondToSelector:initDict]) {
        @try { msg = ((id (*)(id, SEL, id))objc_msgSend)([txtCls alloc], initDict, cDict); } @catch (NSException *e) { msg = nil; }
    }
    if (!msg) {
        @try { msg = [[txtCls alloc] init]; } @catch (NSException *e) { msg = nil; }
        if (msg) DAISparkSafeSet(msg, @"content", text ?: @"🔥");
    }
    if (!msg) return nil;
    NSString *myUID = DAISparkCurrentMyUID();
    NSString *mySec = DAISparkCurrentMySecUID();
    DAISparkSafeSet(msg, @"aweType", @(0));
    DAISparkSafeSet(msg, @"messageType", @(7));
    if (myUID.length > 0) {
        DAISparkSafeSet(msg, @"fromUid", myUID);
        DAISparkSafeSet(msg, @"sender", myUID);
    }
    if (mySec.length > 0) DAISparkSafeSet(msg, @"secFromUid", mySec);
    if (targetUID.length > 0) {
        DAISparkSafeSet(msg, @"toUid", targetUID);
        DAISparkSafeSet(msg, @"toUserID", targetUID);
    }
    if (secUid.length > 0) DAISparkSafeSet(msg, @"secToUid", secUid);
    if (convID.length > 0) {
        DAISparkSafeSet(msg, @"conversationID", convID);
        DAISparkSafeSet(msg, @"belongingConversationIdentifier", convID);
    }
    return msg;
}

static id DAISparkBuildTIMXSendModel(NSString *text, NSString *convID) {
    for (NSString *cn in @[@"TIMXOMessageNewProperty", @"TIMXSendMessageModel", @"TIMXMessageNewProperty", @"IESIMSendMessageInput"]) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        id prop = nil;
        @try { prop = [[cls alloc] init]; } @catch (NSException *e) { prop = nil; }
        if (!prop) continue;
        NSDictionary *dict = @{@"text": text ?: @"🔥", @"aweType": @(0)};
        DAISparkSafeSet(prop, @"content", dict);
        DAISparkSafeSet(prop, @"messageType", @(7));
        DAISparkSafeSet(prop, @"type", @(7));
        if (convID.length > 0) {
            DAISparkSafeSet(prop, @"belongingConversationIdentifier", convID);
            DAISparkSafeSet(prop, @"conversationID", convID);
        }
        return prop;
    }
    return nil;
}

static id DAISparkBuildAWEIMShareModelForTarget(DAISparkFriend *target, NSString *convID) {
    Class smCls = NSClassFromString(@"AWEIMShareModel");
    if (!smCls) return nil;
    id sm = nil;
    // Try building AWEIMUser first if initWithIMUser: exists
    Class imUserCls = NSClassFromString(@"AWEIMUser");
    id imUser = nil;
    if (imUserCls) {
        @try { imUser = [[imUserCls alloc] init]; } @catch (NSException *e) {}
        if (imUser) {
            DAISparkSafeSet(imUser, @"uid", target.uid);
            DAISparkSafeSet(imUser, @"userID", target.uid);
            if (target.secUid.length > 0) {
                DAISparkSafeSet(imUser, @"secUserID", target.secUid);
                DAISparkSafeSet(imUser, @"secUid", target.secUid);
            }
            DAISparkSafeSet(imUser, @"nickname", target.nickname);
            DAISparkSafeSet(imUser, @"followStatus", @(2));
        }
    }
    if (imUser) {
        for (NSString *initSn in @[@"initWithIMUser:", @"initWithUser:"]) {
            SEL s = NSSelectorFromString(initSn);
            if ([smCls instancesRespondToSelector:s]) {
                @try { sm = ((id (*)(id, SEL, id))objc_msgSend)([smCls alloc], s, imUser); } @catch (NSException *e) { sm = nil; }
                if (sm) break;
            }
        }
    }
    if (!sm) {
        @try { sm = [[smCls alloc] init]; } @catch (NSException *e) { return nil; }
    }
    if (!sm) return nil;
    DAISparkSafeSet(sm, @"name", target.nickname);
    DAISparkSafeSet(sm, @"toUserID", target.uid);
    DAISparkSafeSet(sm, @"toUid", target.uid);
    if (target.secUid.length > 0) DAISparkSafeSet(sm, @"secUserID", target.secUid);
    if (convID.length > 0) {
        DAISparkSafeSet(sm, @"toSessionID", convID);
        DAISparkSafeSet(sm, @"conversationID", convID);
    }
    DAISparkSafeSet(sm, @"type", @(1));
    if (imUser) DAISparkSafeSet(sm, @"toUser", imUser);
    return sm;
}

static BOOL DAISparkIsValidMessageIDReturn(id res) {
    if (!res) return NO;
    if ([res isKindOfClass:[NSError class]]) return NO;
    if ([res isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)res stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return (s.length >= 4 && ![s isEqualToString:@"0"] && ![s isEqualToString:@"(null)"]);
    }
    // Check if it's a message/result object with a non-empty identifier/messageID and no error
    id err = DAISparkKVC(res, @"error");
    if (err && ![err isKindOfClass:[NSNull class]]) return NO;
    NSString *mid = DAISparkStr(DAISparkKVC(res, @"identifier") ?: DAISparkKVC(res, @"messageID") ?: DAISparkKVC(res, @"clientMessageID"));
    return (mid.length >= 4 && ![mid isEqualToString:@"0"]);
}

static BOOL DAISparkTryInvokeTIMXConversationSend(id conv, NSString *text, NSString *convID, NSString **outMethodUsed, NSString **outErrNote) {
    if (!conv) return NO;
    id prop = DAISparkBuildTIMXSendModel(text, convID);
    if (prop) {
        SEL s1 = NSSelectorFromString(@"sendMessage:isSaveDB:error:");
        Method m1 = class_getInstanceMethod([conv class], s1);
        if (m1 && method_getNumberOfArguments(m1) == 5) {
            NSError *err = nil;
            @try {
                id res = ((id (*)(id, SEL, id, BOOL, NSError **))objc_msgSend)(conv, s1, prop, YES, &err);
                if (!err && DAISparkIsValidMessageIDReturn(res)) {
                    if (outMethodUsed) *outMethodUsed = [NSString stringWithFormat:@"%@.sendMessage:isSaveDB:error:(%@)", NSStringFromClass([conv class]), res];
                    return YES;
                }
                if (err && outErrNote) *outErrNote = [NSString stringWithFormat:@"TIMXConv1:%@", err.localizedDescription ?: @"err"];
            } @catch (NSException *e) {}
        }
        SEL s2 = NSSelectorFromString(@"sendMessage:error:");
        Method m2 = class_getInstanceMethod([conv class], s2);
        if (m2 && method_getNumberOfArguments(m2) == 4) {
            char arg3[16] = {0};
            method_getArgumentType(m2, 3, arg3, sizeof(arg3));
            if (arg3[0] == '^') {
                NSError *err = nil;
                @try {
                    id res = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(conv, s2, prop, &err);
                    if (!err && DAISparkIsValidMessageIDReturn(res)) {
                        if (outMethodUsed) *outMethodUsed = [NSString stringWithFormat:@"%@.sendMessage:error:(%@)", NSStringFromClass([conv class]), res];
                        return YES;
                    }
                    if (err && outErrNote) *outErrNote = [NSString stringWithFormat:@"TIMXConv2:%@", err.localizedDescription ?: @"err"];
                } @catch (NSException *e) {}
            }
        }
    }
    return NO;
}

static void DAISparkSendNativeIMMessage(DAISparkFriend *target, NSString *text, void (^completion)(BOOL ok, NSString *detail)) {
    DAISparkProbeIMClassesOnce();
    NSString *myUID = DAISparkCurrentMyUID();
    if (myUID.length == 0 || target.uid.length == 0) {
        if (completion) completion(NO, @"未获取到登录账号或好友 UID");
        return;
    }
    NSString *convID = DAISparkConversationID(myUID, target.uid);
    NSString *msgText = text.length > 0 ? text : @"🔥";

    id rootObj = DAISparkResolveTIMXRootObject();
    id timxConv = DAISparkObtainTIMXConversation(convID, target.uid, target.secUid);
    id aweConv = DAISparkObtainAWEConversation(convID, target.uid, target.secUid);
    id aweMsg = DAISparkBuildAWEIMTextMessage(msgText, target.uid, target.secUid, convID);
    NSMutableArray<NSString *> *attemptNotes = [NSMutableArray array];

    // Priority 1 (Most Reliable Real DB + Server Path): Native TIMXOConversation.sendMessage:isSaveDB:error:
    NSString *usedMethod = nil;
    NSString *timxErr = nil;
    if (timxConv && DAISparkTryInvokeTIMXConversationSend(timxConv, msgText, convID, &usedMethod, &timxErr)) {
        DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, usedMethod]);
        if (completion) completion(YES, usedMethod);
        return;
    }
    if (timxErr) [attemptNotes addObject:timxErr];

    // Priority 2 (Verified 40.6.0): TIMXMessageSender.sendMessageWithTemplate_refactor:error:
    id tSender = gCapturedTIMXSender;
    if (!tSender && rootObj) {
        Class timxSenderCls = NSClassFromString(@"TIMXMessageSender");
        SEL sInst = NSSelectorFromString(@"instanceWithRootObject:");
        if (timxSenderCls && [timxSenderCls respondsToSelector:sInst]) {
            @try { tSender = ((id (*)(id, SEL, id))objc_msgSend)(timxSenderCls, sInst, rootObj); } @catch (NSException *e) {}
        }
    }
    if (tSender) {
        id prop = DAISparkBuildTIMXSendModel(msgText, convID);
        SEL sRef = NSSelectorFromString(@"sendMessageWithTemplate_refactor:error:");
        if (prop && [tSender respondsToSelector:sRef]) {
            NSError *err = nil;
            @try {
                id res = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(tSender, sRef, prop, &err);
                if (!err && DAISparkIsValidMessageIDReturn(res)) {
                    NSString *desc = [NSString stringWithFormat:@"TIMXMessageSender.sendMessageWithTemplate_refactor:(%@)", res];
                    DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, desc]);
                    if (completion) completion(YES, desc);
                    return;
                }
                [attemptNotes addObject:[NSString stringWithFormat:@"TIMXSender(res=%@,err=%@)", res ?: @"nil", err.localizedDescription ?: @"nil"]];
            } @catch (NSException *e) {}
        }
    }

    // Priority 3 (Verified 40.6.0): Real singleton / passively-captured AWEIMSendMessageController (NEVER hollow alloc/init!)
    Class sendCtrlCls = NSClassFromString(@"AWEIMSendMessageController");
    id realCtrl = gCapturedAWEIMSendCtrl ?: (sendCtrlCls ? DAISparkResolveSingleton(sendCtrlCls) : nil);
    if (realCtrl && aweMsg) {
        if (aweConv) {
            SEL sFull = NSSelectorFromString(@"sendMessage:conversation:forwardMessage:mentionUsers:");
            Method mFull = class_getInstanceMethod([realCtrl class], sFull);
            if (mFull && method_getNumberOfArguments(mFull) == 6) {
                @try {
                    id res = ((id (*)(id, SEL, id, id, BOOL, id))objc_msgSend)(realCtrl, sFull, aweMsg, aweConv, NO, nil);
                    if (DAISparkIsValidMessageIDReturn(res)) {
                        NSString *desc = [NSString stringWithFormat:@"AWEIMSendMessageController.sendMessage:conv:(%@)", res];
                        DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, desc]);
                        if (completion) completion(YES, desc);
                        return;
                    }
                    [attemptNotes addObject:[NSString stringWithFormat:@"CtrlFull(res=%@)", res ?: @"nil"]];
                } @catch (NSException *e) {}
            }
        }
        SEL sSimple = NSSelectorFromString(@"sendMessage:");
        Method mSimple = class_getInstanceMethod([realCtrl class], sSimple);
        if (mSimple && method_getNumberOfArguments(mSimple) == 3) {
            @try {
                id res = ((id (*)(id, SEL, id))objc_msgSend)(realCtrl, sSimple, aweMsg);
                if (DAISparkIsValidMessageIDReturn(res)) {
                    NSString *desc = [NSString stringWithFormat:@"AWEIMSendMessageController.sendMessage:(%@)", res];
                    DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, desc]);
                    if (completion) completion(YES, desc);
                    return;
                }
                [attemptNotes addObject:[NSString stringWithFormat:@"CtrlSimple(res=%@)", res ?: @"nil"]];
            } @catch (NSException *e) {}
        }
    }

    // Priority 4 (Async Verified Fallback — ZERO false-positive timeout!):
    // Try IESIMSendMessageModel + asyncSendMessage:completion: ONLY on real singleton/captured service,
    // and fall back to AWEIMShareAndForwardMessageSender if not available; NEVER lie YES on timeout!
    void (^tryShareSenderFallback)(void) = ^{
        Class shareSenderCls = NSClassFromString(@"AWEIMShareAndForwardMessageSender");
        id sm = shareSenderCls ? DAISparkBuildAWEIMShareModelForTarget(target, convID) : nil;
        id sObj = shareSenderCls ? DAISparkResolveSingleton(shareSenderCls) : nil;
        if (!sObj && shareSenderCls) {
            @try { sObj = [[shareSenderCls alloc] init]; } @catch (NSException *e) { sObj = nil; }
        }
        SEL sShare = NSSelectorFromString(@"sendMessageToShareList:text:shareImpl:createGroup:completion:");
        Method mShare = sObj ? class_getInstanceMethod([sObj class], sShare) : NULL;
        if (sObj && sm && mShare && method_getNumberOfArguments(mShare) == 7) {
            id shareImplObj = nil;
            Class implCls = NSClassFromString(@"AWEIMShareImpl") ?: NSClassFromString(@"AWEShareImpl");
            if (implCls) {
                shareImplObj = DAISparkResolveSingleton(implCls);
            }
            __block BOOL done = NO;
            void (^cb)(id) = ^(id errOrResp) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (done) return;
                    done = YES;
                    // Strictly reject NSError or nil (if callback uses BOOL NO == 0x0, nil must NOT be misread as YES!)
                    BOOL ok = (errOrResp != nil && ![errOrResp isKindOfClass:[NSError class]]);
                    if (ok && [errOrResp respondsToSelector:@selector(boolValue)] && ![errOrResp isKindOfClass:[NSString class]]) {
                        ok = [errOrResp boolValue];
                    }
                    if (ok) {
                        NSString *desc = [NSString stringWithFormat:@"ShareSender(%@)", NSStringFromClass([errOrResp class])];
                        DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, desc]);
                        if (completion) completion(YES, desc);
                    } else {
                        NSString *reason = [errOrResp isKindOfClass:[NSError class]]
                            ? (((NSError *)errOrResp).localizedDescription ?: @"NSError")
                            : @"回调返回失败/空";
                        NSString *desc = [NSString stringWithFormat:@"ShareSender未发出(%@)", reason];
                        DAISparkRecordTrace([NSString stringWithFormat:@"❌ %@ -> %@", target.nickname, desc]);
                        if (completion) completion(NO, desc);
                    }
                });
            };
            @try {
                ((void (*)(id, SEL, id, id, id, BOOL, id))objc_msgSend)(sObj, sShare, @[sm], msgText, shareImplObj, NO, cb);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (!done) {
                        done = YES;
                        NSString *desc = [NSString stringWithFormat:@"ShareSender超时未回调(root=%@,timx=%@,ctrl=%@)",
                                          rootObj ? @"YES" : @"nil", timxConv ? @"YES" : @"nil", realCtrl ? @"YES" : @"nil"];
                        DAISparkRecordTrace([NSString stringWithFormat:@"❌ %@ -> %@", target.nickname, desc]);
                        if (completion) completion(NO, desc);
                    }
                });
                return;
            } @catch (NSException *e) {}
        }

        NSString *failMsg = [NSString stringWithFormat:@"未命中真实IM通道(root=%@,timx=%@,aweConv=%@,ctrl=%@ %@)",
                             rootObj ? NSStringFromClass([rootObj class]) : @"nil",
                             timxConv ? NSStringFromClass([timxConv class]) : @"nil",
                             aweConv ? @"YES" : @"nil",
                             realCtrl ? @"YES" : @"nil",
                             attemptNotes.count > 0 ? [attemptNotes componentsJoinedByString:@";"] : @""];
        DAISparkRecordTrace([NSString stringWithFormat:@"❌ %@ -> %@", target.nickname, failMsg]);
        if (completion) completion(NO, failMsg);
    };

    Class iesSendModelCls = NSClassFromString(@"IESIMSendMessageModel");
    if (iesSendModelCls && aweMsg) {
        id smObj = nil;
        @try { smObj = [[iesSendModelCls alloc] init]; } @catch (NSException *e) { smObj = nil; }
        if (smObj) {
            DAISparkSafeSet(smObj, @"originSendMessage", aweMsg);
            DAISparkSafeSet(smObj, @"message", aweMsg);
            DAISparkSafeSet(smObj, @"conversationID", convID);
            DAISparkSafeSet(smObj, @"scene", @"AutoMessage");
            for (NSString *svcName in @[@"AWEIMSendMessageController", @"IESIMSendMessageService", @"IESIMMessageSender", @"AWEIMMessageSender"]) {
                Class sc = NSClassFromString(svcName);
                if (!sc) continue;
                id svc = ([svcName isEqualToString:@"AWEIMSendMessageController"] && gCapturedAWEIMSendCtrl)
                    ? gCapturedAWEIMSendCtrl
                    : DAISparkResolveSingleton(sc);
                SEL sAsync = NSSelectorFromString(@"asyncSendMessage:completion:");
                Method mAsync = svc ? class_getInstanceMethod([svc class], sAsync) : NULL;
                if (svc && mAsync && method_getNumberOfArguments(mAsync) == 4) {
                    __block BOOL asyncDone = NO;
                    void (^cb)(id) = ^(id resp) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (asyncDone) return;
                            asyncDone = YES;
                            BOOL isErr = (!resp || [resp isKindOfClass:[NSError class]] || (DAISparkKVC(resp, @"error") != nil));
                            if (!isErr) {
                                NSString *desc = [NSString stringWithFormat:@"%@.asyncSendMessage:(%@)", svcName, resp];
                                DAISparkRecordTrace([NSString stringWithFormat:@"✅ %@ -> %@", target.nickname, desc]);
                                if (completion) completion(YES, desc);
                            } else {
                                [attemptNotes addObject:[NSString stringWithFormat:@"%@.async失败(%@)", svcName, resp ?: @"nil"]];
                                tryShareSenderFallback();
                            }
                        });
                    };
                    @try {
                        ((void (*)(id, SEL, id, id))objc_msgSend)(svc, sAsync, smObj, cb);
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            if (!asyncDone) {
                                asyncDone = YES;
                                [attemptNotes addObject:[NSString stringWithFormat:@"%@.async超时", svcName]];
                                tryShareSenderFallback();
                            }
                        });
                        return;
                    } @catch (NSException *e) {}
                }
            }
        }
    }

    tryShareSenderFallback();
}

#pragma mark - Batch Runner (Auto Check + Sequential Sending + Non-Overlapping Toasts)

static void DAISparkSendBatchSequentially(NSArray<DAISparkFriend *> *targets, NSUInteger idx, BOOL isTestMode, NSString *myUID, NSInteger totalSelectedCount, NSInteger sentCountSoFar) {
    if (idx >= targets.count) {
        gSparkBatchRunning = NO;
        DAIConfig *cfg = [DAIConfig shared];
        if (!isTestMode && cfg.autoSparkShowAllDoneToast && sentCountSoFar > 0) {
            DAISparkEnqueueToast([NSString stringWithFormat:@"✅ 今日火花已全部发送完毕（共 %ld 位）", (long)totalSelectedCount],
                                 [DAITheme emeraldAccent], 2.2);
        } else if (isTestMode) {
            DAISparkEnqueueToast([NSString stringWithFormat:@"🔥 测试发送结束：成功 %ld / %lu 位", (long)sentCountSoFar, (unsigned long)targets.count],
                                 sentCountSoFar > 0 ? [DAITheme emeraldAccent] : [DAITheme coralDanger], 2.2);
        }
        return;
    }

    DAISparkFriend *f = targets[idx];
    NSString *msgText = [DAIConfig shared].autoSparkMessageText;
    DAISparkSendNativeIMMessage(f, msgText, ^(BOOL ok, NSString *detail) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSInteger nextSent = sentCountSoFar;
            if (ok) {
                nextSent++;
                if (!isTestMode) {
                    DAISparkMarkTargetSentToday(myUID, f.uid);
                }
                if (isTestMode || [DAIConfig shared].autoSparkShowToast) {
                    NSString *prefix = isTestMode ? @"🔥 测试发送成功" : @"🔥 续火花成功";
                    DAISparkEnqueueToast([NSString stringWithFormat:@"%@ → %@", prefix, [f displayTitle]],
                                         [DAITheme emeraldAccent], 1.85);
                }
            } else {
                if (isTestMode || [DAIConfig shared].autoSparkShowToast) {
                    DAISparkEnqueueToast([NSString stringWithFormat:@"⚠️ 向「%@」发送失败（点自检查看）", [f displayTitle]],
                                         [DAITheme coralDanger], 2.0);
                }
            }
            // Safe 1.2 ~ 1.8s interval between friends
            double delay = isTestMode ? 1.15 : (1.35 + ((double)arc4random_uniform(50) / 100.0));
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                DAISparkSendBatchSequentially(targets, idx + 1, isTestMode, myUID, totalSelectedCount, nextSent);
            });
        });
    });
}

#pragma mark - Mutual Friends Scanner & Picker VC (全量多源扫描 + 实时搜索 + 手动添加 + 底部测试发送)

@interface DAIAutoSparkTargetsVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *selectedCountLabel;
@property (nonatomic, strong) UIButton *testSendButton;
@property (nonatomic, strong) NSMutableArray<DAISparkFriend *> *friends;
@property (nonatomic, strong) NSArray<DAISparkFriend *> *filteredFriends;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DAISparkFriend *> *friendByUID;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedUIDs;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *avatarCache;
@property (nonatomic, strong, nullable) id followingManager;
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL cancelRequested;
@property (nonatomic, assign) NSInteger scannedFollowingTotal;
@property (nonatomic, assign) NSInteger scanGeneration;
@end

@implementation DAIAutoSparkTargetsVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"发送对象 · 互关好友";
    [DAITheme applyAmberStyleToViewController:self];
    self.friends = [NSMutableArray array];
    self.filteredFriends = @[];
    self.friendByUID = [NSMutableDictionary dictionary];
    self.selectedUIDs = [NSMutableSet set];
    self.avatarCache = [[NSCache alloc] init];
    self.avatarCache.countLimit = 300;

    // Seed previously selected friends so selections are never lost
    NSString *myUID = DAISparkCurrentMyUID();
    NSArray<DAISparkFriend *> *saved = DAISparkLoadTargetsForUID(myUID);
    for (DAISparkFriend *f in saved) {
        [self.selectedUIDs addObject:f.uid];
        self.friendByUID[f.uid] = f;
        [self.friends addObject:f];
    }

    UIBarButtonItem *rescanBtn = [[UIBarButtonItem alloc] initWithTitle:@"重扫" style:UIBarButtonItemStylePlain target:self action:@selector(startScanMutualFriends)];
    UIBarButtonItem *addBtn = [[UIBarButtonItem alloc] initWithTitle:@"添加" style:UIBarButtonItemStylePlain target:self action:@selector(promptAddFriendManually)];
    UIBarButtonItem *toggleAllBtn = [[UIBarButtonItem alloc] initWithTitle:@"全选" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelectAll)];
    self.navigationItem.rightBarButtonItems = @[rescanBtn, addBtn, toggleAllBtn];

    [self buildUI];
    [self rebuildFilteredList];
    [self refreshBottomBar];
    // Auto-start full multi-source scan immediately on open!
    [self startScanMutualFriends];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.cancelRequested = YES;
    [self persistSelection];
}

- (void)buildUI {
    UIView *headerBar = [[UIView alloc] init];
    headerBar.translatesAutoresizingMaskIntoConstraints = NO;
    headerBar.backgroundColor = [DAITheme cardBg];
    [self.view addSubview:headerBar];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    self.statusLabel.textColor = [DAITheme amberLightText];
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.text = @"正在准备全量扫描当前账号的互关好友…";
    [headerBar addSubview:self.statusLabel];

    self.searchBar = [[UISearchBar alloc] init];
    self.searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"搜索昵称 / 备注名 / 抖音号 / UID";
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.barStyle = UIBarStyleBlack;
    self.searchBar.tintColor = [DAITheme amberAccent];
    self.searchBar.backgroundColor = [DAITheme canvasBg];
    [self.view addSubview:self.searchBar];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self.view addSubview:self.tableView];

    // Bottom fixed bar with prominent "🔥 测试发送" button
    UIView *bottomBar = [[UIView alloc] init];
    bottomBar.translatesAutoresizingMaskIntoConstraints = NO;
    bottomBar.backgroundColor = [DAITheme cardBg];
    bottomBar.layer.borderWidth = 0.6;
    bottomBar.layer.borderColor = [DAITheme cardBorder].CGColor;
    [self.view addSubview:bottomBar];

    self.selectedCountLabel = [[UILabel alloc] init];
    self.selectedCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.selectedCountLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    self.selectedCountLabel.textColor = [DAITheme primaryText];
    [bottomBar addSubview:self.selectedCountLabel];

    self.testSendButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.testSendButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.testSendButton.backgroundColor = [DAITheme amberAccent];
    [self.testSendButton setTitle:@"🔥 测试发送" forState:UIControlStateNormal];
    [self.testSendButton setTitleColor:[UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    self.testSendButton.titleLabel.font = [UIFont boldSystemFontOfSize:14.5];
    self.testSendButton.layer.cornerRadius = 12.0;
    [self.testSendButton addTarget:self action:@selector(testSendTapped) forControlEvents:UIControlEventTouchUpInside];
    [bottomBar addSubview:self.testSendButton];

    [NSLayoutConstraint activateConstraints:@[
        [headerBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [headerBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [headerBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [self.statusLabel.topAnchor constraintEqualToAnchor:headerBar.topAnchor constant:10],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:headerBar.bottomAnchor constant:-10],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:headerBar.leadingAnchor constant:16],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:headerBar.trailingAnchor constant:-16],

        [self.searchBar.topAnchor constraintEqualToAnchor:headerBar.bottomAnchor],
        [self.searchBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:6],
        [self.searchBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-6],
        [self.searchBar.heightAnchor constraintEqualToConstant:46.0],

        [self.tableView.topAnchor constraintEqualToAnchor:self.searchBar.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:bottomBar.topAnchor],

        [bottomBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bottomBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bottomBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.selectedCountLabel.leadingAnchor constraintEqualToAnchor:bottomBar.leadingAnchor constant:16],
        [self.selectedCountLabel.centerYAnchor constraintEqualToAnchor:self.testSendButton.centerYAnchor],
        [self.selectedCountLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.testSendButton.leadingAnchor constant:-12],

        [self.testSendButton.topAnchor constraintEqualToAnchor:bottomBar.topAnchor constant:12],
        [self.testSendButton.trailingAnchor constraintEqualToAnchor:bottomBar.trailingAnchor constant:-16],
        [self.testSendButton.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12],
        [self.testSendButton.widthAnchor constraintEqualToConstant:136.0],
        [self.testSendButton.heightAnchor constraintEqualToConstant:42.0]
    ]];
}

- (void)rebuildFilteredList {
    NSString *q = [[self.searchBar.text ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if (q.length == 0) {
        self.filteredFriends = [self.friends copy];
    } else {
        NSMutableArray<DAISparkFriend *> *matched = [NSMutableArray array];
        for (DAISparkFriend *f in self.friends) {
            if ([f.nickname.lowercaseString containsString:q] ||
                [f.remarkName.lowercaseString containsString:q] ||
                [f.uniqueId.lowercaseString containsString:q] ||
                [f.uid.lowercaseString containsString:q]) {
                [matched addObject:f];
            }
        }
        self.filteredFriends = matched;
    }
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self rebuildFilteredList];
    [self.tableView reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)persistSelection {
    NSString *myUID = DAISparkCurrentMyUID();
    NSMutableArray<DAISparkFriend *> *picked = [NSMutableArray array];
    for (DAISparkFriend *f in self.friends) {
        if (f.selected) [picked addObject:f];
    }
    DAISparkSaveTargetsForUID(myUID, picked);
}

- (void)refreshBottomBar {
    NSInteger cnt = 0;
    for (DAISparkFriend *f in self.friends) {
        if (f.selected) cnt++;
    }
    self.selectedCountLabel.text = [NSString stringWithFormat:@"已勾选 %ld / %lu 位互关", (long)cnt, (unsigned long)self.friends.count];
    self.testSendButton.alpha = (cnt > 0) ? 1.0 : 0.45;
    if (self.navigationItem.rightBarButtonItems.count >= 3) {
        UIBarButtonItem *toggleBtn = self.navigationItem.rightBarButtonItems[2];
        toggleBtn.title = (cnt > 0 && cnt == (NSInteger)self.friends.count) ? @"取消全选" : @"全选";
    }
}

- (void)toggleSelectAll {
    if (self.friends.count == 0) return;
    BOOL allOn = YES;
    for (DAISparkFriend *f in self.friends) {
        if (!f.selected) { allOn = NO; break; }
    }
    for (DAISparkFriend *f in self.friends) {
        f.selected = !allOn;
        if (f.selected) [self.selectedUIDs addObject:f.uid];
        else [self.selectedUIDs removeObject:f.uid];
    }
    [self persistSelection];
    [self refreshBottomBar];
    [self.tableView reloadData];
}

- (void)promptAddFriendManually {
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"手动添加发送对象"
                                                                message:@"如果个别好友未出现在列表，可直接输入对方抖音号或数字 UID 添加并勾选："
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"输入抖音号或数字 UID";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"查找并添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *kw = [(al.textFields.firstObject.text ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (kw.length == 0) return;
        [self lookupAndAddManualFriend:kw];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)lookupAndAddManualFriend:(NSString *)keyword {
    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    if (!netCls || ![netCls respondsToSelector:sel]) {
        DAISparkEnqueueToast(@"未找到抖音网络服务，无法查询", [DAITheme coralDanger], 1.8);
        return;
    }
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    BOOL looksNumericUID = (keyword.length >= 6 && [keyword rangeOfCharacterFromSet:nonDigits].location == NSNotFound);
    __weak typeof(self) weakSelf = self;

    void (^applyUserDict)(NSDictionary *) = ^(NSDictionary *u) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || ![u isKindOfClass:[NSDictionary class]]) return;
        NSString *uid = DAISparkStr(u[@"uid"]);
        if (uid.length == 0) return;
        [s.selectedUIDs addObject:uid];
        [s ingestUserDict:u forceMutual:YES];
        DAISparkFriend *added = s.friendByUID[uid];
        if (added) added.selected = YES;
        [s persistSelection];
        [s rebuildFilteredList];
        [s refreshBottomBar];
        [s.tableView reloadData];
        DAISparkEnqueueToast([NSString stringWithFormat:@"✅ 已添加并勾选：%@", added ? [added displayTitle] : uid], [DAITheme emeraldAccent], 1.8);
    };

    if (looksNumericUID) {
        NSDictionary *p = @{@"user_id": keyword, @"source": @"other_profile"};
        @try {
            ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
                netCls, sel, @"https://aweme.snssdk.com/aweme/v1/user/profile/other/", p, ^(id resp, NSError *err) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        NSDictionary *u = [resp isKindOfClass:[NSDictionary class]] ? resp[@"user"] : nil;
                        if ([u isKindOfClass:[NSDictionary class]] && DAISparkStr(u[@"uid"]).length > 0) {
                            applyUserDict(u);
                        } else {
                            // Fall back to search by Douyin ID (numeric short_id / unique_id)
                            [weakSelf searchAndAddManualFriendByKeyword:keyword applyBlock:applyUserDict];
                        }
                    });
                });
            return;
        } @catch (NSException *e) {}
    }
    [self searchAndAddManualFriendByKeyword:keyword applyBlock:applyUserDict];
}

- (void)searchAndAddManualFriendByKeyword:(NSString *)keyword applyBlock:(void (^)(NSDictionary *))applyBlock {
    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    NSDictionary *params = @{
        @"keyword": keyword ?: @"",
        @"cursor": @"0",
        @"count": @"10",
        @"type": @"1",
        @"search_source": @"normal_search"
    };
    @try {
        ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
            netCls, sel, @"https://aweme.snssdk.com/aweme/v1/discover/search/", params, ^(id resp, NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSDictionary *dict = [resp isKindOfClass:[NSDictionary class]] ? resp : nil;
                    NSArray *list = [dict[@"user_list"] isKindOfClass:[NSArray class]] ? dict[@"user_list"] : nil;
                    NSDictionary *best = nil;
                    for (NSDictionary *entry in list) {
                        NSDictionary *u = [entry[@"user_info"] isKindOfClass:[NSDictionary class]] ? entry[@"user_info"] : entry;
                        if (![u isKindOfClass:[NSDictionary class]]) continue;
                        NSString *uniq = DAISparkStr(u[@"unique_id"]);
                        NSString *sh = DAISparkStr(u[@"short_id"]);
                        NSString *uid = DAISparkStr(u[@"uid"]);
                        if ([uniq.lowercaseString isEqualToString:keyword.lowercaseString] ||
                            [sh isEqualToString:keyword] ||
                            [uid isEqualToString:keyword]) {
                            best = u;
                            break;
                        }
                        if (!best) best = u;
                    }
                    if (best) {
                        applyBlock(best);
                    } else {
                        DAISparkEnqueueToast(@"未查到该抖音号/UID，请核对后重试", [DAITheme coralDanger], 1.9);
                    }
                });
            });
    } @catch (NSException *e) {
        DAISparkEnqueueToast(@"查询异常，请稍后重试", [DAITheme coralDanger], 1.8);
    }
}

- (void)testSendTapped {
    [self persistSelection];
    NSMutableArray<DAISparkFriend *> *picked = [NSMutableArray array];
    for (DAISparkFriend *f in self.friends) {
        if (f.selected) [picked addObject:f];
    }
    if (picked.count == 0) {
        DAISparkEnqueueToast(@"请先勾选至少 1 位互关好友再测试发送", [DAITheme amberAccent], 1.8);
        return;
    }
    if (gSparkBatchRunning) {
        DAISparkEnqueueToast(@"正在发送中，请稍候…", [DAITheme amberAccent], 1.6);
        return;
    }
    NSString *msgText = [DAIConfig shared].autoSparkMessageText;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"🔥 确认测试发送火花"
                                                                message:[NSString stringWithFormat:@"将立即向已勾选的 %lu 位互关好友各发送 1 条「%@」（测试发送不受今日次数和时段限制）。", (unsigned long)picked.count, msgText]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"立即测试发送" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        gSparkBatchRunning = YES;
        DAISparkEnqueueToast([NSString stringWithFormat:@"🔥 开始向 %lu 位好友测试发送「%@」…", (unsigned long)picked.count, msgText], [DAITheme amberAccent], 1.6);
        DAISparkSendBatchSequentially(picked, 0, YES, DAISparkCurrentMyUID(), picked.count, 0);
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

#pragma mark - Full Multi-Source Mutual Friends Scanner (IM Spotlight + Friend List + Full Following Pagination + Native Fallback)

- (void)startScanMutualFriends {
    NSString *myUID = DAISparkCurrentMyUID();
    NSString *mySecUID = DAISparkCurrentMySecUID();
    if (myUID.length == 0) {
        self.statusLabel.text = @"⚠️ 暂未获取到登录 ID，请先确认已登录抖音或切到「我」主页后重试";
        return;
    }
    self.scanGeneration++;
    NSInteger gen = self.scanGeneration;
    self.isScanning = YES;
    self.cancelRequested = NO;
    self.scannedFollowingTotal = 0;
    self.statusLabel.text = [NSString stringWithFormat:@"正在全量扫描账号 %@ 的互关好友（IM 关系链 + 好友列表 + 完整关注分页）…", myUID];

    // Pass 1: Douyin Native IM Mutual Relation API (fast, high page size, includes remark_name!)
    [self fetchIMSpotlightRelationMaxTime:0 pageIdx:1 gen:gen myUID:myUID mySecUID:mySecUID];
}

- (void)finishMutualScanWithNote:(NSString *)note {
    self.isScanning = NO;
    // Keep selected friends pinned near top for effortless review
    [self.friends sortUsingComparator:^NSComparisonResult(DAISparkFriend *a, DAISparkFriend *b) {
        if (a.selected != b.selected) return a.selected ? NSOrderedAscending : NSOrderedDescending;
        return [[a displayTitle] localizedStandardCompare:[b displayTitle]];
    }];
    self.statusLabel.text = note;
    [self rebuildFilteredList];
    [self refreshBottomBar];
    [self.tableView reloadData];
}

- (BOOL)ingestUserObj:(id)uObj forceMutual:(BOOL)forceMutual {
    if (!uObj) return NO;
    NSString *uid = DAISparkStr(DAISparkKVC(uObj, @"userID"));
    if (uid.length == 0) return NO;
    NSString *myUID = DAISparkCurrentMyUID();
    if (myUID.length > 0 && [uid isEqualToString:myUID]) return NO;

    self.scannedFollowingTotal++;
    if (!forceMutual) {
        NSInteger followStatus = [DAISparkKVC(uObj, @"followStatus") integerValue];
        NSInteger followerStatus = [DAISparkKVC(uObj, @"followerStatus") integerValue];
        NSInteger closeFriend = [DAISparkKVC(uObj, @"closeFriendType") integerValue];
        BOOL isFriend = [DAISparkKVC(uObj, @"isFriend") boolValue];
        BOOL isMutual = (followStatus == 2 || followStatus == 4 || followerStatus == 1 || closeFriend > 0 || isFriend);
        if (!isMutual) return NO;
    }

    NSString *secUid = DAISparkStr(DAISparkKVC(uObj, @"secUserID"));
    NSString *nick = DAISparkStr(DAISparkKVC(uObj, @"nickname"));
    NSString *remark = DAISparkStr(DAISparkKVC(uObj, @"alias") ?: DAISparkKVC(uObj, @"remarkName"));
    NSString *uniq = DAISparkStr(DAISparkKVC(uObj, @"uniqueID") ?: DAISparkKVC(uObj, @"shortID"));
    NSString *avatar = DAISparkExtractAvatarURL(DAISparkKVC(uObj, @"avatarThumb") ?: DAISparkKVC(uObj, @"avatarMedium"));

    DAISparkFriend *existing = self.friendByUID[uid];
    if (existing) {
        if (secUid.length > 0) existing.secUid = secUid;
        if (nick.length > 0) existing.nickname = nick;
        if (remark.length > 0) existing.remarkName = remark;
        if (uniq.length > 0) existing.uniqueId = uniq;
        if (avatar.length > 0) existing.avatarURL = avatar;
        return NO;
    }

    DAISparkFriend *f = [[DAISparkFriend alloc] init];
    f.uid = uid;
    f.secUid = secUid;
    f.nickname = nick.length > 0 ? nick : uid;
    f.remarkName = remark;
    f.uniqueId = uniq;
    f.avatarURL = avatar;
    f.selected = [self.selectedUIDs containsObject:uid];
    self.friendByUID[uid] = f;
    [self.friends addObject:f];
    return YES;
}

- (BOOL)ingestUserDict:(NSDictionary *)d forceMutual:(BOOL)forceMutual {
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    NSString *uid = DAISparkStr(d[@"uid"] ?: d[@"user_id"]);
    if (uid.length == 0) return NO;
    NSString *myUID = DAISparkCurrentMyUID();
    if (myUID.length > 0 && [uid isEqualToString:myUID]) return NO;

    self.scannedFollowingTotal++;
    if (!forceMutual) {
        NSInteger followStatus = [d[@"follow_status"] integerValue];
        NSInteger followerStatus = [d[@"follower_status"] integerValue];
        NSInteger closeFriend = [d[@"close_friend_type"] integerValue];
        BOOL isFriend = [d[@"is_friend"] boolValue];
        BOOL isMutual = (followStatus == 2 || followStatus == 4 || followerStatus == 1 || closeFriend > 0 || isFriend);
        if (!isMutual) return NO;
    }

    NSString *secUid = DAISparkStr(d[@"sec_uid"] ?: d[@"sec_user_id"]);
    NSString *nick = DAISparkStr(d[@"nickname"]);
    NSString *remark = DAISparkStr(d[@"remark_name"] ?: d[@"alias"]);
    NSString *uniq = DAISparkStr(d[@"unique_id"]);
    if (uniq.length == 0) uniq = DAISparkStr(d[@"short_id"]);
    NSString *avatar = DAISparkExtractAvatarURL(d[@"avatar_thumb"] ?: d[@"avatar_medium"] ?: d[@"avatar_168x168"]);

    DAISparkFriend *existing = self.friendByUID[uid];
    if (existing) {
        if (secUid.length > 0) existing.secUid = secUid;
        if (nick.length > 0) existing.nickname = nick;
        if (remark.length > 0) existing.remarkName = remark;
        if (uniq.length > 0) existing.uniqueId = uniq;
        if (avatar.length > 0) existing.avatarURL = avatar;
        return NO;
    }

    DAISparkFriend *f = [[DAISparkFriend alloc] init];
    f.uid = uid;
    f.secUid = secUid;
    f.nickname = nick.length > 0 ? nick : uid;
    f.remarkName = remark;
    f.uniqueId = uniq;
    f.avatarURL = avatar;
    f.selected = [self.selectedUIDs containsObject:uid];
    self.friendByUID[uid] = f;
    [self.friends addObject:f];
    return YES;
}

- (void)fetchIMSpotlightRelationMaxTime:(long long)maxTime pageIdx:(NSInteger)pageIdx gen:(NSInteger)gen myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested || self.scanGeneration != gen) return;
    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    if (!netCls || ![netCls respondsToSelector:sel]) {
        [self startNativeFollowingFallbackGen:gen myUID:myUID mySecUID:mySecUID];
        return;
    }
    NSDictionary *params = @{
        @"count": @"200",
        @"max_time": [NSString stringWithFormat:@"%lld", maxTime],
        @"min_time": @"0",
        @"with_fstatus": @"1"
    };
    __weak typeof(self) weakSelf = self;
    @try {
        ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
            netCls, sel, @"https://aweme.snssdk.com/aweme/v1/im/spotlight/relation/", params, ^(id resp, NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || s.cancelRequested || s.scanGeneration != gen) return;
                    NSDictionary *json = [resp isKindOfClass:[NSDictionary class]] ? resp : nil;
                    NSArray *list = [json[@"followings"] isKindOfClass:[NSArray class]] ? json[@"followings"]
                        : ([json[@"user_list"] isKindOfClass:[NSArray class]] ? json[@"user_list"] : @[]);
                    NSInteger added = 0;
                    for (NSDictionary *u in list) {
                        NSInteger fs = [u[@"follow_status"] integerValue];
                        NSInteger fls = [u[@"follower_status"] integerValue];
                        // IM spotlight returns mutuals (follow_status == 2) or occasionally omits status on mutual contacts
                        BOOL isMut = (fs == 2 || fs == 4 || fls == 1 || (fs == 0 && u[@"follow_status"] == nil));
                        if (isMut && [s ingestUserDict:u forceMutual:YES]) added++;
                    }
                    BOOL hasMore = [json[@"has_more"] boolValue];
                    long long nextMax = [json[@"min_time"] longLongValue];
                    if (nextMax <= 0) nextMax = [json[@"max_time"] longLongValue];
                    s.statusLabel.text = [NSString stringWithFormat:@"阶段 1/3 · IM 关系链第 %ld 页，已发现 %lu 位互关…", (long)pageIdx, (unsigned long)s.friends.count];
                    [s rebuildFilteredList];
                    [s refreshBottomBar];
                    [s.tableView reloadData];

                    if (hasMore && list.count > 0 && nextMax > 0 && nextMax != maxTime && pageIdx < 40) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [s fetchIMSpotlightRelationMaxTime:nextMax pageIdx:pageIdx + 1 gen:gen myUID:myUID mySecUID:mySecUID];
                        });
                    } else {
                        // Proceed to Pass 2: dedicated mutual friend list endpoint
                        [s fetchFriendListCursor:0 pageIdx:1 emptyStreak:0 gen:gen myUID:myUID mySecUID:mySecUID];
                    }
                });
            });
    } @catch (NSException *e) {
        [self fetchFriendListCursor:0 pageIdx:1 emptyStreak:0 gen:gen myUID:myUID mySecUID:mySecUID];
    }
}

- (void)fetchFriendListCursor:(long long)cursor pageIdx:(NSInteger)pageIdx emptyStreak:(NSInteger)emptyStreak gen:(NSInteger)gen myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested || self.scanGeneration != gen) return;
    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    if (!netCls || ![netCls respondsToSelector:sel]) {
        [self startNativeFollowingFallbackGen:gen myUID:myUID mySecUID:mySecUID];
        return;
    }
    NSMutableDictionary *params = [@{
        @"count": @"50",
        @"cursor": [NSString stringWithFormat:@"%lld", cursor]
    } mutableCopy];
    if (myUID.length > 0) params[@"user_id"] = myUID;
    if (mySecUID.length > 0) params[@"sec_user_id"] = mySecUID;

    __weak typeof(self) weakSelf = self;
    @try {
        ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
            netCls, sel, @"https://aweme.snssdk.com/aweme/v1/user/friend/list/", params, ^(id resp, NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || s.cancelRequested || s.scanGeneration != gen) return;
                    NSDictionary *json = [resp isKindOfClass:[NSDictionary class]] ? resp : nil;
                    NSArray *list = [json[@"friends"] isKindOfClass:[NSArray class]] ? json[@"friends"]
                        : ([json[@"user_list"] isKindOfClass:[NSArray class]] ? json[@"user_list"] : @[]);
                    NSInteger added = 0;
                    for (NSDictionary *u in list) {
                        if ([s ingestUserDict:u forceMutual:YES]) added++;
                    }
                    BOOL hasMore = [json[@"has_more"] boolValue];
                    long long nextCursor = [json[@"cursor"] longLongValue];
                    NSInteger nextEmpty = (added == 0) ? (emptyStreak + 1) : 0;
                    s.statusLabel.text = [NSString stringWithFormat:@"阶段 2/3 · 互关好友表第 %ld 页，已发现 %lu 位互关…", (long)pageIdx, (unsigned long)s.friends.count];
                    [s rebuildFilteredList];
                    [s refreshBottomBar];
                    [s.tableView reloadData];

                    if (hasMore && list.count > 0 && nextCursor > cursor && nextEmpty < 3 && pageIdx < 100) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [s fetchFriendListCursor:nextCursor pageIdx:pageIdx + 1 emptyStreak:nextEmpty gen:gen myUID:myUID mySecUID:mySecUID];
                        });
                    } else {
                        // Proceed to Pass 3: full following list with dual (min_time + offset) pagination!
                        [s fetchNetworkFollowingMaxTime:0 offset:0 pageIdx:1 stalePages:0 gen:gen myUID:myUID mySecUID:mySecUID];
                    }
                });
            });
    } @catch (NSException *e) {
        [self fetchNetworkFollowingMaxTime:0 offset:0 pageIdx:1 stalePages:0 gen:gen myUID:myUID mySecUID:mySecUID];
    }
}

- (void)fetchNetworkFollowingMaxTime:(long long)maxTime offset:(long long)offset pageIdx:(NSInteger)pageIdx stalePages:(NSInteger)stalePages gen:(NSInteger)gen myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested || self.scanGeneration != gen) return;
    NSMutableDictionary *params = [@{
        @"count": @"50",
        @"max_time": [NSString stringWithFormat:@"%lld", maxTime],
        @"offset": [NSString stringWithFormat:@"%lld", offset],
        @"source_type": @"1"
    } mutableCopy];
    if (myUID.length > 0) params[@"user_id"] = myUID;
    if (mySecUID.length > 0) params[@"sec_user_id"] = mySecUID;

    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    if (!netCls || ![netCls respondsToSelector:sel]) {
        [self startNativeFollowingFallbackGen:gen myUID:myUID mySecUID:mySecUID];
        return;
    }
    __weak typeof(self) weakSelf = self;
    @try {
        ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
            netCls, sel, @"https://aweme.snssdk.com/aweme/v1/user/following/list/", params, ^(id resp, NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || s.cancelRequested || s.scanGeneration != gen) return;
                    NSDictionary *json = [resp isKindOfClass:[NSDictionary class]] ? resp : nil;
                    NSArray *list = [json[@"followings"] isKindOfClass:[NSArray class]] ? json[@"followings"]
                        : ([json[@"user_list"] isKindOfClass:[NSArray class]] ? json[@"user_list"] : @[]);
                    NSUInteger beforeCnt = s.friends.count;
                    for (NSDictionary *u in list) {
                        [s ingestUserDict:u forceMutual:NO];
                    }
                    BOOL hasMore = [json[@"has_more"] boolValue];
                    long long respMinTime = [json[@"min_time"] longLongValue];
                    long long respOffset = [json[@"offset"] longLongValue];

                    long long nextMaxTime = (respMinTime > 0 && respMinTime != maxTime) ? respMinTime : maxTime;
                    long long nextOffset = (respOffset > offset) ? respOffset : (offset + (long long)list.count);
                    BOOL cursorMoved = ((respMinTime > 0 && respMinTime != maxTime) || (respOffset > offset) || (list.count > 0 && respMinTime == 0));
                    NSInteger nextStale = (list.count == 0) ? (stalePages + 1) : 0;

                    s.statusLabel.text = [NSString stringWithFormat:@"阶段 3/3 · 关注分页第 %ld 页（已扫 %ld 条），找到 %lu 位互关…",
                                          (long)pageIdx, (long)s.scannedFollowingTotal, (unsigned long)s.friends.count];
                    if (s.friends.count != beforeCnt) {
                        [s rebuildFilteredList];
                        [s refreshBottomBar];
                        [s.tableView reloadData];
                    }

                    if (hasMore && list.count > 0 && cursorMoved && nextStale < 2 && pageIdx < 150) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [s fetchNetworkFollowingMaxTime:nextMaxTime offset:nextOffset pageIdx:pageIdx + 1 stalePages:nextStale gen:gen myUID:myUID mySecUID:mySecUID];
                        });
                    } else if (s.friends.count == 0 && s.scannedFollowingTotal == 0) {
                        [s startNativeFollowingFallbackGen:gen myUID:myUID mySecUID:mySecUID];
                    } else {
                        [s finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 全量扫描完成：找到 %lu 位互关好友（可搜索或点右上角「添加」补录）", (unsigned long)s.friends.count]];
                    }
                });
            });
    } @catch (NSException *e) {
        if (self.friends.count == 0) {
            [self startNativeFollowingFallbackGen:gen myUID:myUID mySecUID:mySecUID];
        } else {
            [self finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：找到 %lu 位互关好友", (unsigned long)self.friends.count]];
        }
    }
}

- (void)startNativeFollowingFallbackGen:(NSInteger)gen myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    Class mgrCls = NSClassFromString(@"AWEUserFollowingManager");
    if (mgrCls) {
        SEL initSel = NSSelectorFromString(@"initWithUserID:");
        if ([mgrCls instancesRespondToSelector:initSel]) {
            @try {
                id mgr = ((id (*)(id, SEL, id))objc_msgSend)([mgrCls alloc], initSel, myUID);
                if (mgr && ([mgr respondsToSelector:NSSelectorFromString(@"fetchUserFollowingWithCompletion:")] ||
                            [mgr respondsToSelector:NSSelectorFromString(@"loadMoreWithCompletion:")])) {
                    self.followingManager = mgr;
                    [self fetchNextNativePage:1 gen:gen myUID:myUID mySecUID:mySecUID];
                    return;
                }
            } @catch (NSException *e) {}
        }
    }
    [self finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：找到 %lu 位互关好友", (unsigned long)self.friends.count]];
}

- (void)fetchNextNativePage:(NSInteger)pageIdx gen:(NSInteger)gen myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested || self.scanGeneration != gen || !self.followingManager) {
        [self finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：共发现 %lu 位互关好友", (unsigned long)self.friends.count]];
        return;
    }
    SEL loadMoreSel = NSSelectorFromString(@"loadMoreWithCompletion:");
    SEL initFetchSel = NSSelectorFromString(@"fetchUserFollowingWithCompletion:");
    SEL fetchSel = (pageIdx > 1 && [self.followingManager respondsToSelector:loadMoreSel]) ? loadMoreSel : initFetchSel;
    if (![self.followingManager respondsToSelector:fetchSel]) {
        [self finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：共发现 %lu 位互关好友", (unsigned long)self.friends.count]];
        return;
    }

    __weak typeof(self) weakSelf = self;
    __block BOOL handled = NO;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.cancelRequested || s.scanGeneration != gen || handled) return;
        handled = YES;
        [s finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：找到 %lu 位互关好友", (unsigned long)s.friends.count]];
    });

    @try {
        void (^cb)(id, id) = ^(id a1, id a2) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.cancelRequested || s.scanGeneration != gen || handled) return;
                handled = YES;

                id resp = nil;
                if ([a1 isKindOfClass:[NSArray class]] || DAISparkKVC(a1, @"userList") || DAISparkKVC(a1, @"followings")) resp = a1;
                else if ([a2 isKindOfClass:[NSArray class]] || DAISparkKVC(a2, @"userList") || DAISparkKVC(a2, @"followings")) resp = a2;

                NSArray *users = [resp isKindOfClass:[NSArray class]] ? (NSArray *)resp : (DAISparkKVC(resp, @"userList") ?: DAISparkKVC(resp, @"followings"));
                if (![users isKindOfClass:[NSArray class]] || users.count == 0) {
                    id mu = DAISparkKVC(s.followingManager, @"userList") ?: DAISparkKVC(s.followingManager, @"followingList") ?: DAISparkKVC(s.followingManager, @"dataSource");
                    if ([mu isKindOfClass:[NSArray class]]) users = mu;
                }
                if (![users isKindOfClass:[NSArray class]]) users = @[];

                NSUInteger beforeCnt = s.friends.count;
                for (id item in users) {
                    if ([item isKindOfClass:[NSDictionary class]]) [s ingestUserDict:(NSDictionary *)item forceMutual:NO];
                    else [s ingestUserObj:item forceMutual:NO];
                }
                BOOL hasMore = [DAISparkKVC(resp, @"hasMore") boolValue] ||
                               [DAISparkKVC(s.followingManager, @"hasMore") boolValue] ||
                               [DAISparkKVC(s.followingManager, @"loadmoreHasMore") boolValue];
                s.statusLabel.text = [NSString stringWithFormat:@"原生扫描第 %ld 页… 找到 %lu 位互关好友", (long)pageIdx, (unsigned long)s.friends.count];
                if (s.friends.count != beforeCnt) {
                    [s rebuildFilteredList];
                    [s refreshBottomBar];
                    [s.tableView reloadData];
                }

                if (hasMore && users.count > 0 && pageIdx < 120) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [s fetchNextNativePage:pageIdx + 1 gen:gen myUID:myUID mySecUID:mySecUID];
                    });
                } else {
                    [s finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：找到 %lu 位互关好友（勾选后自动保存）", (unsigned long)s.friends.count]];
                }
            });
        };
        ((void (*)(id, SEL, id))objc_msgSend)(self.followingManager, fetchSel, cb);
    } @catch (NSException *e) {
        handled = YES;
        [self finishMutualScanWithNote:[NSString stringWithFormat:@"✅ 扫描完成：找到 %lu 位互关好友", (unsigned long)self.friends.count]];
    }
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, self.filteredFriends.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    if (self.filteredFriends.count == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        BOOL hasQuery = (self.searchBar.text.length > 0);
        cell.textLabel.text = self.isScanning ? @"正在全量扫描互关好友…" : (hasQuery ? @"未搜索到匹配的互关好友" : @"暂未扫描到互关好友");
        cell.textLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.text = hasQuery
            ? @"可清空关键词，或点右上角「添加」直接输入对方抖音号/UID"
            : @"请确保已登录抖音并有互关好友，可点右上角「重扫」或「添加」";
        cell.detailTextLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.numberOfLines = 0;
        return cell;
    }

    DAISparkFriend *f = self.filteredFriends[indexPath.row];
    NSDictionary<NSString *, NSString *> *todayMap = DAISparkLoadTodaySentMap(DAISparkCurrentMyUID());
    NSString *sentTime = todayMap[f.uid];

    cell.textLabel.text = [f displayTitle];
    cell.textLabel.textColor = [DAITheme primaryText];
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    NSString *idPart = f.uniqueId.length > 0 ? [NSString stringWithFormat:@"抖音号: %@", f.uniqueId] : [NSString stringWithFormat:@"ID: %@", f.uid];
    cell.detailTextLabel.text = sentTime.length > 0
        ? [NSString stringWithFormat:@"%@ · 今日已发 (%@)", idPart, sentTime]
        : [NSString stringWithFormat:@"%@ · 今日未发送", idPart];
    cell.detailTextLabel.textColor = sentTime.length > 0 ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
    cell.accessoryType = f.selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;

    UIImage *cached = f.avatarURL.length > 0 ? [self.avatarCache objectForKey:f.avatarURL] : nil;
    if (cached) {
        cell.imageView.image = cached;
    } else {
        cell.imageView.image = [DAITheme amberSymbol:@"person.circle.fill" tint:[DAITheme amberAccent]];
        if (f.avatarURL.length > 0) {
            NSString *urlStr = f.avatarURL;
            __weak typeof(self) weakSelf = self;
            [[[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:urlStr] completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                if (data.length == 0) return;
                UIImage *img = [UIImage imageWithData:data];
                if (!img) return;
                UIGraphicsBeginImageContextWithOptions(CGSizeMake(34, 34), NO, 0);
                [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 34, 34)] addClip];
                [img drawInRect:CGRectMake(0, 0, 34, 34)];
                UIImage *round = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
                if (!round) return;
                [weakSelf.avatarCache setObject:round forKey:urlStr];
                dispatch_async(dispatch_get_main_queue(), ^{
                    UITableViewCell *vis = [weakSelf.tableView cellForRowAtIndexPath:indexPath];
                    if (vis) {
                        vis.imageView.image = round;
                        [vis setNeedsLayout];
                    }
                });
            }] resume];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.filteredFriends.count == 0) return;
    DAISparkFriend *f = self.filteredFriends[indexPath.row];
    f.selected = !f.selected;
    if (f.selected) [self.selectedUIDs addObject:f.uid];
    else [self.selectedUIDs removeObject:f.uid];
    [self persistSelection];
    [self refreshBottomBar];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - Today Send Status Sub-Page (检测发送状态)

@interface DAIAutoSparkStatusVC : UITableViewController
@end

@implementation DAIAutoSparkStatusVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"今日发送状态";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"重置今日" style:UIBarButtonItemStylePlain target:self action:@selector(resetToday)];
}
- (void)resetToday {
    DAISparkResetTodaySentForUID(DAISparkCurrentMyUID());
    DAISparkEnqueueToast(@"已重置今日火花发送记录", [DAITheme amberAccent], 1.6);
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? [NSString stringWithFormat:@"今日勾选列表（%@）", DAISparkTodayDateKey()] : @"快捷操作";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 1;
    NSArray *t = DAISparkLoadTargetsForUID(DAISparkCurrentMyUID());
    return MAX(1, t.count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = [DAITheme cardBg];
    if (indexPath.section == 1) {
        c.textLabel.text = @"🔍 立即检测并自动补发今日未发好友";
        c.textLabel.textColor = [DAITheme amberAccent];
        c.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        return c;
    }
    NSString *myUID = DAISparkCurrentMyUID();
    NSArray<DAISparkFriend *> *targets = DAISparkLoadTargetsForUID(myUID);
    if (targets.count == 0) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"暂未勾选发送对象";
        c.textLabel.textColor = [DAITheme secondaryText];
        return c;
    }
    DAISparkFriend *f = targets[indexPath.row];
    NSDictionary *sentMap = DAISparkLoadTodaySentMap(myUID);
    NSString *tm = sentMap[f.uid];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.textLabel.text = f.nickname;
    c.textLabel.textColor = [DAITheme primaryText];
    c.detailTextLabel.text = tm.length > 0 ? [NSString stringWithFormat:@"✅ 已发 %@", tm] : @"⏳ 待发送";
    c.detailTextLabel.textColor = tm.length > 0 ? [DAITheme emeraldAccent] : [DAITheme amberLightText];
    return c;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [DAIAutoSpark checkAndSendNowForce:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.tableView reloadData];
        });
    }
}
@end

#pragma mark - Main Auto Spark Settings VC (Warm Amber Charcoal · Matching User Layout)

@interface DAIAutoSparkSettingsVC : UITableViewController
@end

@implementation DAIAutoSparkSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"自动续火花";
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
    if (section == 0) return @"用户信息";
    if (section == 1) return @"自动续火花";
    return @"当前抖音 / 41.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"自动读取当前登录抖音账号 ID，勾选好友与每日续火花记录按账号独立保存。";
    if (section == 1) return @"每天最多向每位勾选的互关好友发送 1 次；仅在「允许发送时段」内自动发送，时段外绝不发送。上号检测与逐条发送提示采用防重叠队列陆续显示。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 7;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    NSString *myUID = DAISparkCurrentMyUID();

    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"我的 ID";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = myUID.length > 0 ? myUID : @"未检测到（点此刷新）";
        c.detailTextLabel.textColor = myUID.length > 0 ? [DAITheme amberLightText] : [DAITheme coralDanger];
        c.imageView.image = [DAITheme amberSymbol:@"person.crop.circle.fill" tint:[DAITheme amberAccent]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"启用自动续火花";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = @"仅重启抖音冷启动时检测一次，切屏/网络波动不重复弹";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"flame.fill" tint:[DAITheme coralDanger]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.autoSparkEnabled target:self action:@selector(toggleEnabled:)];
            return c;
        }
        if (indexPath.row == 1) {
            NSArray *targets = DAISparkLoadTargetsForUID(myUID);
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"发送对象（互关好友）";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = targets.count > 0 ? [NSString stringWithFormat:@"已选 %lu 位", (unsigned long)targets.count] : @"去扫描勾选";
            c.detailTextLabel.textColor = targets.count > 0 ? [DAITheme emeraldAccent] : [DAITheme amberLightText];
            c.imageView.image = [DAITheme amberSymbol:@"person.2.fill" tint:[DAITheme amberAccent]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 2) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"火花消息内容";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = cfg.autoSparkMessageText;
            c.detailTextLabel.textColor = [DAITheme amberLightText];
            c.imageView.image = [DAITheme amberSymbol:@"face.smiling.fill" tint:[DAITheme amberLightText]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 3) {
            NSArray *targets = DAISparkLoadTargetsForUID(myUID);
            NSDictionary *sent = DAISparkLoadTodaySentMap(myUID);
            NSInteger done = 0;
            for (DAISparkFriend *f in targets) if (sent[f.uid]) done++;
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"检测发送状态";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = targets.count > 0 ? [NSString stringWithFormat:@"今日 %ld/%lu", (long)done, (unsigned long)targets.count] : @"查看详情";
            c.detailTextLabel.textColor = (targets.count > 0 && done == (NSInteger)targets.count) ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"eye.fill" tint:[DAITheme emeraldAccent]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 4) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"允许自动发送时段";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = DAISparkWindowDisplayText();
            c.detailTextLabel.textColor = cfg.autoSparkTimeWindowEnabled ? [DAITheme amberLightText] : [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"clock.fill" tint:[DAITheme amberAccent]];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 5) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"显示检测与发送提示";
            c.textLabel.textColor = [DAITheme primaryText];
            c.detailTextLabel.text = @"上号检测及每成功发送 1 位时顶部陆续弹出提示";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = [DAITheme amberSymbol:@"bell.fill" tint:[DAITheme amberLightText]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.autoSparkShowToast target:self action:@selector(toggleShowToast:)];
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"显示已全部发送提示";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"今日所有勾选好友均已发完时弹出完成提示";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"checkmark.circle.fill" tint:[DAITheme emeraldAccent]];
        c.accessoryView = [DAITheme amberSwitchOn:cfg.autoSparkShowAllDoneToast target:self action:@selector(toggleShowAllDone:)];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看当前抖音 / 41.6.0 自动续火花与 IM 发送自检";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"checkmark.seal.fill" tint:[DAITheme emeraldAccent]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw {
    [DAIConfig shared].autoSparkEnabled = sw.on;
    if (sw.on) {
        [DAIAutoSpark checkAndSendNowForce:YES];
    }
}
- (void)toggleShowToast:(UISwitch *)sw { [DAIConfig shared].autoSparkShowToast = sw.on; }
- (void)toggleShowAllDone:(UISwitch *)sw { [DAIConfig shared].autoSparkShowAllDoneToast = sw.on; }

- (NSInteger)parseHHMM:(NSString *)raw fallback:(NSInteger)fb {
    NSString *s = [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] stringByReplacingOccurrencesOfString:@"：" withString:@":"];
    NSArray<NSString *> *parts = [s componentsSeparatedByString:@":"];
    if (parts.count == 2) {
        NSInteger h = [parts[0] integerValue];
        NSInteger m = [parts[1] integerValue];
        if (h >= 0 && h <= 23 && m >= 0 && m <= 59) return h * 60 + m;
    }
    return fb;
}

- (void)presentTimeWindowPicker {
    DAIConfig *cfg = [DAIConfig shared];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择允许自动发送的时间段"
                                                                   message:@"仅在所选时间段内自动续火花，时间段外绝不自动发送消息"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"全天允许（不限时段）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        cfg.autoSparkTimeWindowEnabled = NO;
        [self.tableView reloadData];
    }]];
    NSArray<NSDictionary *> *presets = @[
        @{@"t": @"08:00 - 23:00（白天至晚间）", @"s": @(8 * 60),  @"e": @(23 * 60)},
        @{@"t": @"09:00 - 21:00（常规日间）",   @"s": @(9 * 60),  @"e": @(21 * 60)},
        @{@"t": @"07:00 - 12:00（上午时段）",   @"s": @(7 * 60),  @"e": @(12 * 60)},
        @{@"t": @"18:00 - 23:59（晚间时段）",   @"s": @(18 * 60), @"e": @(23 * 60 + 59)},
        @{@"t": @"22:00 - 02:00（跨午夜时段）", @"s": @(22 * 60), @"e": @(2 * 60)}
    ];
    for (NSDictionary *p in presets) {
        [sheet addAction:[UIAlertAction actionWithTitle:p[@"t"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            cfg.autoSparkTimeWindowEnabled = YES;
            cfg.autoSparkStartMinute = [p[@"s"] integerValue];
            cfg.autoSparkEndMinute = [p[@"e"] integerValue];
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"自定义起止时间 (HH:MM)…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义允许发送时段"
                                                                    message:@"请输入 24 小时制起止时间（支持跨午夜，例如 22:00 到 02:00）"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"开始时间，如 08:00";
            tf.text = DAISparkFormatMinute(cfg.autoSparkStartMinute);
        }];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"结束时间，如 23:00";
            tf.text = DAISparkFormatMinute(cfg.autoSparkEndMinute);
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
            NSInteger sMin = [self parseHHMM:al.textFields[0].text fallback:cfg.autoSparkStartMinute];
            NSInteger eMin = [self parseHHMM:al.textFields[1].text fallback:cfg.autoSparkEndMinute];
            cfg.autoSparkTimeWindowEnabled = YES;
            cfg.autoSparkStartMinute = sMin;
            cfg.autoSparkEndMinute = eMin;
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentMessagePicker {
    DAIConfig *cfg = [DAIConfig shared];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择火花消息内容"
                                                                   message:@"默认发送 🔥 火花表情，也可选择抖音表情文案或自定义"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *preset in @[@"🔥", @"[火花]", @"🔥 续火花打卡~", @"[爱心]", @"[玫瑰]"]) {
        [sheet addAction:[UIAlertAction actionWithTitle:preset style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            cfg.autoSparkMessageText = preset;
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"自定义文字 / 表情…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义火花消息" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = cfg.autoSparkMessageText;
            tf.placeholder = @"例如 🔥 或 [火花]";
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
            cfg.autoSparkMessageText = al.textFields.firstObject.text ?: @"🔥";
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        NSString *uid = DAISparkCurrentMyUID();
        if (uid.length > 0) {
            [UIPasteboard generalPasteboard].string = uid;
            DAISparkEnqueueToast([NSString stringWithFormat:@"已复制当前登录 ID：%@", uid], [DAITheme amberAccent], 1.7);
        } else {
            DAISparkEnqueueToast(@"未检测到登录态，请先切到「我」主页再返回刷新", [DAITheme coralDanger], 1.9);
        }
        [self.tableView reloadData];
        return;
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[DAIAutoSparkTargetsVC alloc] init] animated:YES];
        } else if (indexPath.row == 2) {
            [self presentMessagePicker];
        } else if (indexPath.row == 3) {
            [self.navigationController pushViewController:[[DAIAutoSparkStatusVC alloc] init] animated:YES];
        } else if (indexPath.row == 4) {
            [self presentTimeWindowPicker];
        }
        return;
    }
    if (indexPath.section == 2) {
        NSString *rep = [DAIAutoSpark diagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自动续火花 · 当前抖音 / 41.6.0 自检" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAIAutoSpark

+ (void)installIMContextCapture {
    if (gSparkIMCaptureInstalled) return;
    gSparkIMCaptureInstalled = YES;

    // Passively capture Douyin's live authenticated TIMXRootObject / TIMXMessageSender / AWEIMSendMessageController
    // Zero overhead, read-only pass-through!
    for (NSString *clsName in @[@"TIMXConversationORMCacheServiceIMPL", @"TIMXMessageSender"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        SEL sInst = NSSelectorFromString(@"instanceWithRootObject:");
        Method m = class_getClassMethod(cls, sInst);
        if (!m) continue;
        BOOL isSender = [clsName isEqualToString:@"TIMXMessageSender"];
        __block IMP orig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^id(id selfCls, id rootObj) {
            if (rootObj) gCapturedTIMXRootObject = rootObj;
            id ret = orig ? ((id (*)(id, SEL, id))orig)(selfCls, sInst, rootObj) : nil;
            if (isSender && ret) gCapturedTIMXSender = ret;
            return ret;
        });
        IMP actual = DAISafeSwizzle(cls, sInst, YES, '@', "@", repl);
        if (actual) { orig = actual; gSparkCaptureHookCount++; }
        else { imp_removeBlock(repl); }
    }

    Class convCls = NSClassFromString(@"TIMXOConversation");
    if (convCls) {
        SEL sCI = NSSelectorFromString(@"instanceWithRootObject:identifier:");
        Method m = class_getClassMethod(convCls, sCI);
        if (m) {
            __block IMP orig = method_getImplementation(m);
            IMP repl = imp_implementationWithBlock(^id(id selfCls, id rootObj, id ident) {
                if (rootObj) gCapturedTIMXRootObject = rootObj;
                return orig ? ((id (*)(id, SEL, id, id))orig)(selfCls, sCI, rootObj, ident) : nil;
            });
            IMP actual = DAISafeSwizzle(convCls, sCI, YES, '@', "@@", repl);
            if (actual) { orig = actual; gSparkCaptureHookCount++; }
            else { imp_removeBlock(repl); }
        }
    }

    Class ctrlCls = NSClassFromString(@"AWEIMSendMessageController");
    if (ctrlCls) {
        SEL sSimple = NSSelectorFromString(@"sendMessage:");
        Method m = class_getInstanceMethod(ctrlCls, sSimple);
        if (m) {
            __block IMP orig = method_getImplementation(m);
            IMP repl = imp_implementationWithBlock(^id(id selfObj, id msg) {
                if (selfObj) gCapturedAWEIMSendCtrl = selfObj;
                return orig ? ((id (*)(id, SEL, id))orig)(selfObj, sSimple, msg) : nil;
            });
            IMP actual = DAISafeSwizzle(ctrlCls, sSimple, NO, '@', "@", repl);
            if (actual) { orig = actual; gSparkCaptureHookCount++; }
            else { imp_removeBlock(repl); }
        }
    }
}

+ (void)runColdLaunchCheckAttempt {
    if (gColdLaunchCheckConsumed) {
        gColdLaunchCheckInFlight = NO;
        return;
    }
    if (![DAIConfig shared].autoSparkEnabled) {
        gColdLaunchCheckConsumed = YES;
        gColdLaunchCheckInFlight = NO;
        return;
    }
    NSString *myUID = DAISparkCurrentMyUID();
    if (myUID.length == 0) {
        if (gColdLaunchUIDWaitRetries < 3) {
            gColdLaunchUIDWaitRetries++;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self runColdLaunchCheckAttempt];
            });
            return;
        }
        gColdLaunchCheckConsumed = YES;
        gColdLaunchCheckInFlight = NO;
        return;
    }
    // Lock permanently for this entire Douyin process lifetime BEFORE running check!
    // Switching apps, screen lock/unlock, or network fluctuations will NEVER re-trigger until Douyin is restarted.
    gColdLaunchCheckConsumed = YES;
    gColdLaunchCheckInFlight = NO;
    [self checkAndSendNowForce:NO];
}

+ (void)checkOnAppActive {
    if (gColdLaunchCheckConsumed || gColdLaunchCheckInFlight) return;
    if (![DAIConfig shared].autoSparkEnabled) {
        gColdLaunchCheckConsumed = YES;
        return;
    }
    gColdLaunchCheckInFlight = YES;

    // Wait briefly for Douyin login state & IM SDK initialization after cold launch ONLY
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self runColdLaunchCheckAttempt];
    });
}

+ (void)checkAndSendNowForce:(BOOL)forceCheck {
    DAIConfig *cfg = [DAIConfig shared];
    if (!forceCheck && !cfg.autoSparkEnabled) return;
    if (gSparkBatchRunning) return;

    NSString *myUID = DAISparkCurrentMyUID();
    if (myUID.length == 0) {
        if (forceCheck) DAISparkEnqueueToast(@"未检测到登录账号 ID，无法检测火花状态", [DAITheme coralDanger], 1.8);
        return;
    }
    NSArray<DAISparkFriend *> *targets = DAISparkLoadTargetsForUID(myUID);
    if (targets.count == 0) {
        if (forceCheck) DAISparkEnqueueToast(@"尚未勾选互关好友，请先进入「发送对象」勾选", [DAITheme amberAccent], 1.9);
        return;
    }

    if (cfg.autoSparkShowToast || forceCheck) {
        DAISparkEnqueueToast(@"🔍 正在检测今日火花发送状态…", [DAITheme amberAccent], 1.45);
    }

    NSDictionary<NSString *, NSString *> *todaySent = DAISparkLoadTodaySentMap(myUID);
    NSMutableArray<DAISparkFriend *> *unsent = [NSMutableArray array];
    for (DAISparkFriend *f in targets) {
        if (!todaySent[f.uid]) [unsent addObject:f];
    }

    if (unsent.count == 0) {
        if (cfg.autoSparkShowAllDoneToast || forceCheck) {
            DAISparkEnqueueToast([NSString stringWithFormat:@"✅ 今日全部 %lu 位好友火花已发送完毕", (unsigned long)targets.count],
                                 [DAITheme emeraldAccent], 2.0);
        }
        return;
    }

    // Enforce user's allowed sending time window strictly!
    if (!DAISparkIsNowInsideAllowedWindow()) {
        if (cfg.autoSparkShowToast || forceCheck) {
            DAISparkEnqueueToast([NSString stringWithFormat:@"⏰ 当前不在允许时段（%@），暂不自动发送", DAISparkWindowDisplayText()],
                                 [DAITheme amberLightText], 2.0);
        }
        return;
    }

    gSparkBatchRunning = YES;
    if (cfg.autoSparkShowToast || forceCheck) {
        DAISparkEnqueueToast([NSString stringWithFormat:@"🔥 检测到 %lu 位好友今日未发，开始自动续火花…", (unsigned long)unsent.count],
                             [DAITheme amberAccent], 1.6);
    }
    DAISparkSendBatchSequentially(unsent, 0, NO, myUID, targets.count, 0);
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    NSString *myUID = DAISparkCurrentMyUID();
    NSArray *targets = DAISparkLoadTargetsForUID(myUID);
    if (!cfg.autoSparkEnabled) {
        return targets.count > 0
            ? [NSString stringWithFormat:@"已关闭 · 已选 %lu 位互关好友", (unsigned long)targets.count]
            : @"扫描互关好友 · 时段控制 · 每日自动发火花";
    }
    NSDictionary *sent = DAISparkLoadTodaySentMap(myUID);
    NSInteger done = 0;
    for (DAISparkFriend *f in targets) if (sent[f.uid]) done++;
    return [NSString stringWithFormat:@"已开启 · 今日 %ld/%lu · %@", (long)done, (unsigned long)targets.count, DAISparkWindowDisplayText()];
}

+ (NSString *)diagnosticReport {
    DAISparkInitOnce();
    DAISparkProbeIMClassesOnce();
    DAIConfig *cfg = [DAIConfig shared];
    NSString *myUID = DAISparkCurrentMyUID();
    NSArray *targets = DAISparkLoadTargetsForUID(myUID);
    NSDictionary *sent = DAISparkLoadTodaySentMap(myUID);

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 自动续火花（当前抖音 / 41.6.0）自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"登录 UID：%@ · 开关：%@\n", myUID.length > 0 ? myUID : @"未检测到", cfg.autoSparkEnabled ? @"开" : @"关"];
    [out appendFormat:@"消息内容：%@ · 允许时段：%@ (%@)\n",
     cfg.autoSparkMessageText, DAISparkWindowDisplayText(), DAISparkIsNowInsideAllowedWindow() ? @"当前在时段内" : @"当前在时段外"];
    [out appendFormat:@"已选互关：%lu 位 · 今日已发：%lu 位\n", (unsigned long)targets.count, (unsigned long)sent.count];
    [out appendFormat:@"IM上下文捕获：Hook=%lu · Root=%@ · Sender=%@ · Ctrl=%@\n",
     (unsigned long)gSparkCaptureHookCount,
     gCapturedTIMXRootObject ? NSStringFromClass([gCapturedTIMXRootObject class]) : @"未捕获",
     gCapturedTIMXSender ? @"已捕获" : @"未捕获",
     gCapturedAWEIMSendCtrl ? @"已捕获" : @"未捕获"];
    os_unfair_lock_lock(&gSparkLock);
    if (gSparkSendTraces.count > 0) {
        [out appendFormat:@"最近发送记录：\n%@\n", [gSparkSendTraces componentsJoinedByString:@"\n"]];
    }
    os_unfair_lock_unlock(&gSparkLock);
    [out appendFormat:@"当前抖音 / 41.6.0 IM 发送类探测：\n%@\n", gSparkIMClassProbeSummary ?: @"无"];
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIAutoSparkSettingsVC alloc] init];
}

@end
