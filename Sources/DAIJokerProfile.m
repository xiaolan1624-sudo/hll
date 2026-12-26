#import "DAIJokerProfile.h"
#import "DAIAuthorGate.h"
#import "DAIGlassTheme.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSString * const kDAIJokerDataKey       = @"dai_v120_joker_profile_data";
static NSString * const kDAIJokerAvatarPathKey = @"dai_v120_joker_avatar_path";
static NSString * const kDAIJokerCoverPathKey  = @"dai_v101_joker_cover_path";
static const NSInteger  kDAIJokerCloneBtnTag   = 0x4A4B4342; // 'JKCB'
static const char       kDAIJokerCloneUserKey  = 0;

static BOOL gDAIJokerInstalled = NO;
static NSDictionary<NSString *, NSString *> *gCachedJokerData = nil;
static NSString *gCachedJokerAvatarPath = nil;
static NSString *gCachedJokerCoverPath = nil;
static NSString *gCapturedSelfUID = nil;
static __weak id gCapturedSelfUserObj = nil;
static NSHashTable<UIView *> *gDAICloneButtons = nil;
static NSString *gPendingAutoCloneUID = nil;
static NSString *gPendingAutoCloneSecUID = nil;
static CFAbsoluteTime gPendingAutoCloneExpireAt = 0;
static id DAIJKVC(id obj, NSString *key);

static id DAIJReadFirstAlias(id object, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        id value = DAIJKVC(object, key);
        if (value && value != [NSNull null]) return value;
    }
    return nil;
}

static id DAIJKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    SEL sel = NSSelectorFromString(key);
    if (![obj respondsToSelector:sel]) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static void DAIJRefreshCache(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *d = [ud dictionaryForKey:kDAIJokerDataKey];
    gCachedJokerData = [d isKindOfClass:[NSDictionary class]] ? [d copy] : @{};
    gCachedJokerAvatarPath = [ud stringForKey:kDAIJokerAvatarPathKey] ?: @"";
    gCachedJokerCoverPath = [ud stringForKey:kDAIJokerCoverPathKey] ?: @"";
}

static NSString *DAIJStorageDir(void) {
    NSString *appSupport = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
    NSString *dir = [appSupport stringByAppendingPathComponent:@"HJJHelper"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSString *DAIJAvatarStoragePath(void) {
    return [DAIJStorageDir() stringByAppendingPathComponent:@"joker_avatar.jpg"];
}

static NSString *DAIJCoverStoragePath(void) {
    return [DAIJStorageDir() stringByAppendingPathComponent:@"joker_cover.jpg"];
}

static NSString *DAIJResolveCurrentLoginUID(void) {
    if (gCapturedSelfUID.length > 2) return gCapturedSelfUID;
    for (NSString *clsName in @[@"AWEUserContextManager", @"AWEAccountManager", @"AWEUserService", @"AWEUserCenter"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        id mgr = nil;
        for (NSString *selName in @[@"sharedInstance", @"sharedManager", @"defaultManager"]) {
            SEL s = NSSelectorFromString(selName);
            if ([cls respondsToSelector:s]) {
                @try { mgr = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (__unused NSException *e) {}
                if (mgr) break;
            }
        }
        if (!mgr) continue;
        for (NSString *uKey in @[@"currentUser", @"user", @"loginUser", @"currentLoginUser"]) {
            id u = DAIJKVC(mgr, uKey);
            if (!u) continue;
            for (NSString *idKey in @[@"userID", @"uid", @"userId"]) {
                id raw = DAIJKVC(u, idKey);
                NSString *uid = [raw description];
                if (uid.length > 2) {
                    gCapturedSelfUID = [uid copy];
                    gCapturedSelfUserObj = u;
                    return gCapturedSelfUID;
                }
            }
        }
    }
    return nil;
}

static BOOL DAIJIsSelfUser(id userObj) {
    if (!userObj) return NO;
    if (gCapturedSelfUserObj && userObj == gCapturedSelfUserObj) return YES;

    static const char kCheckingAssocKey = 0;
    if (objc_getAssociatedObject(userObj, &kCheckingAssocKey)) return NO;
    objc_setAssociatedObject(userObj, &kCheckingAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    BOOL isSelf = NO;
    @try {
        for (NSString *selName in @[@"isMe", @"isCurrentUser"]) {
            SEL s = NSSelectorFromString(selName);
            if ([userObj respondsToSelector:s]) {
                if (((BOOL (*)(id, SEL))objc_msgSend)(userObj, s)) {
                    isSelf = YES;
                    break;
                }
            }
        }
        if (!isSelf) {
            NSString *selfUID = DAIJResolveCurrentLoginUID();
            if (selfUID.length > 2) {
                for (NSString *idKey in @[@"userID", @"uid", @"userId"]) {
                    NSString *objUID = [DAIJKVC(userObj, idKey) description];
                    if (objUID.length > 2 && [objUID isEqualToString:selfUID]) {
                        isSelf = YES;
                        break;
                    }
                }
            }
        }
    } @catch (__unused NSException *e) {
        isSelf = NO;
    }

    objc_setAssociatedObject(userObj, &kCheckingAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isSelf;
}

static BOOL DAIJHasAnyOverrideEnabled(void) {
    DAIConfig *cfg = [DAIConfig shared];
    return cfg.jokerEnabled || cfg.customProfileStatsEnabled;
}

static NSString *DAIJStringOverride(NSString *key) {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.jokerEnabled) return nil;
    NSString *v = gCachedJokerData[key];
    return ([v isKindOfClass:[NSString class]] && v.length > 0) ? v : nil;
}

static NSNumber *DAIJNumberOverride(NSString *jokerKey, NSString *customStatsText) {
    DAIConfig *cfg = [DAIConfig shared];
    if (cfg.customProfileStatsEnabled && customStatsText.length > 0) {
        long long v = [customStatsText longLongValue];
        if (v >= 0) return @(v);
    }
    if (cfg.jokerEnabled) {
        NSString *raw = gCachedJokerData[jokerKey];
        if ([raw isKindOfClass:[NSString class]] && raw.length > 0) {
            long long v = [raw longLongValue];
            if (v >= 0) return @(v);
        }
    }
    return nil;
}

#pragma mark - AWEUserModel Getters Hooks

static void DAIJCheckPendingAutoCloneForUser(id userObj);

static id DAIJ_Hook_Nickname(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (gPendingAutoCloneUID.length > 0 || gPendingAutoCloneSecUID.length > 0) {
        DAIJCheckPendingAutoCloneForUser(self);
    }
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSString *v = DAIJStringOverride(@"nickname");
        if (v) return v;
    }
    return origVal;
}

static id DAIJ_Hook_UniqueID(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (!origVal && sel_isEqual(_cmd, NSSelectorFromString(@"uniqueID"))) {
        origVal = DAIJReadFirstAlias(self, @[@"uniqueId", @"shortID", @"shortId", @"secUserID"]);
    }
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSString *v = DAIJStringOverride(@"uniqueId");
        if (v) return v;
    }
    return origVal;
}

static id DAIJ_Hook_Signature(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSString *v = DAIJStringOverride(@"signature");
        if (v) return v;
    }
    return origVal;
}

static id DAIJ_Hook_IPLocation(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (!origVal) origVal = DAIJReadFirstAlias(self, @[@"IPLocation", @"ip_location", @"cityName", @"city"]);
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSString *v = DAIJStringOverride(@"ipLocation");
        if (v) return v;
    }
    return origVal;
}

static id DAIJ_Hook_FollowerCount(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSNumber *n = DAIJNumberOverride(@"followerCount", [DAIConfig shared].customProfileFollowersText);
        if (n) return n;
    }
    return origVal;
}

static id DAIJ_Hook_FollowingCount(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSNumber *n = DAIJNumberOverride(@"followingCount", [DAIConfig shared].customProfileFollowingText);
        if (n) return n;
    }
    return origVal;
}

static id DAIJ_Hook_TotalFavorited(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (!origVal) origVal = DAIJReadFirstAlias(self, @[@"totalFavoritedCount", @"favoritedCount", @"total_favorited"]);
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSNumber *n = DAIJNumberOverride(@"totalFavorited", [DAIConfig shared].customProfileLikesText);
        if (n) return n;
    }
    return origVal;
}

static id DAIJ_Hook_AwemeCount(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (DAIJHasAnyOverrideEnabled() && DAIJIsSelfUser(self)) {
        NSNumber *n = DAIJNumberOverride(@"awemeCount", nil);
        if (n) return n;
    }
    return origVal;
}

static id DAIJBuildLocalImageURLModel(id origModel, NSString *localPath) {
    if (localPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:localPath]) {
        return origModel;
    }
    NSString *fileURLStr = [NSURL fileURLWithPath:localPath].absoluteString;
    if (fileURLStr.length == 0) return origModel;
    Class urlCls = origModel ? [origModel class] : NSClassFromString(@"AWEURLModel");
    if (!urlCls) return origModel;
    id fake = [[urlCls alloc] init];
    NSArray *list = @[fileURLStr];
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList"]) {
        @try { [fake setValue:list forKey:k]; } @catch (__unused NSException *e) {}
    }
    @try { [fake setValue:fileURLStr forKey:@"URI"]; } @catch (__unused NSException *e) {}
    return fake;
}

static id DAIJ_Hook_Avatar(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if ([DAIConfig shared].jokerEnabled && DAIJIsSelfUser(self)) {
        return DAIJBuildLocalImageURLModel(origVal, gCachedJokerAvatarPath);
    }
    return origVal;
}

static id DAIJ_Hook_CoverURL(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id origVal = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (!origVal) {
        BOOL white = sel_isEqual(_cmd, NSSelectorFromString(@"whiteCoverURL"));
        origVal = DAIJReadFirstAlias(self, white ? @[@"whiteCoverUrl", @"whiteCover", @"whiteCoverImage"] : @[@"coverUrl", @"cover", @"coverImage"]);
    }
    if ([DAIConfig shared].jokerEnabled && DAIJIsSelfUser(self)) {
        if ([origVal isKindOfClass:[NSArray class]] && gCachedJokerCoverPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:gCachedJokerCoverPath]) {
            id first = ((NSArray *)origVal).firstObject;
            id built = DAIJBuildLocalImageURLModel(first, gCachedJokerCoverPath);
            if (built) return @[built];
        }
        return DAIJBuildLocalImageURLModel(origVal, gCachedJokerCoverPath);
    }
    return origVal;
}

static NSNumber *DAIJScalarOverride(id self, NSString *key) {
    if (!DAIJHasAnyOverrideEnabled() || !DAIJIsSelfUser(self)) return nil;
    NSString *custom = nil;
    if ([key isEqualToString:@"followerCount"]) custom = [DAIConfig shared].customProfileFollowersText;
    else if ([key isEqualToString:@"followingCount"]) custom = [DAIConfig shared].customProfileFollowingText;
    else if ([key isEqualToString:@"totalFavorited"]) custom = [DAIConfig shared].customProfileLikesText;
    return DAIJNumberOverride(key, custom);
}

static BOOL DAIJInstallScalarGetter(Class cls, SEL selector, NSString *overrideKey) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    char code = type[0];
    __block IMP original = NULL;
    IMP replacement = NULL;
    if (code == 'q' || code == 'l') {
        replacement = imp_implementationWithBlock(^long long(id self) {
            long long base = original ? ((long long (*)(id, SEL))original)(self, selector) : 0;
            NSNumber *override = DAIJScalarOverride(self, overrideKey);
            return override ? override.longLongValue : base;
        });
    } else if (code == 'Q' || code == 'L') {
        replacement = imp_implementationWithBlock(^unsigned long long(id self) {
            unsigned long long base = original ? ((unsigned long long (*)(id, SEL))original)(self, selector) : 0;
            NSNumber *override = DAIJScalarOverride(self, overrideKey);
            return override ? override.unsignedLongLongValue : base;
        });
    } else if (code == 'i' || code == 's') {
        replacement = imp_implementationWithBlock(^int(id self) {
            int base = original ? ((int (*)(id, SEL))original)(self, selector) : 0;
            NSNumber *override = DAIJScalarOverride(self, overrideKey);
            return override ? override.intValue : base;
        });
    } else if (code == 'I' || code == 'S') {
        replacement = imp_implementationWithBlock(^unsigned int(id self) {
            unsigned int base = original ? ((unsigned int (*)(id, SEL))original)(self, selector) : 0;
            NSNumber *override = DAIJScalarOverride(self, overrideKey);
            return override ? override.unsignedIntValue : base;
        });
    } else {
        return NO;
    }
    IMP prior = DAISafeSwizzleAllowInherited(cls, selector, NO, 'q', "", replacement);
    if (prior) original = prior;
    else imp_removeBlock(replacement);
    return prior != NULL;
}

static NSString *DAIJKindForGetterName(NSString *name) {
    NSString *lower = name.lowercaseString;
    if ([lower isEqualToString:@"uniqueid"] || [lower isEqualToString:@"shortid"] || [lower isEqualToString:@"secuserid"]) return @"uid";
    if ([lower isEqualToString:@"iplocation"] || [lower isEqualToString:@"ip_location"]) return @"ip";
    if ([lower isEqualToString:@"followercount"] || [lower isEqualToString:@"followerscount"] || [lower isEqualToString:@"fanscount"]) return @"followers";
    if ([lower isEqualToString:@"followingcount"] || [lower isEqualToString:@"followcount"]) return @"following";
    if ([lower isEqualToString:@"totalfavorited"] || [lower isEqualToString:@"totalfavoritedcount"] || [lower isEqualToString:@"favoritedcount"] || [lower isEqualToString:@"total_favorited"]) return @"likes";
    if ([lower isEqualToString:@"awmecount"] || [lower isEqualToString:@"workcount"] || [lower isEqualToString:@"workscount"]) return @"works";
    if ([lower isEqualToString:@"coverurl"] || [lower isEqualToString:@"coverurllist"] || [lower isEqualToString:@"whitecoverurl"] || [lower isEqualToString:@"coverandheadimageinfo"]) return @"cover";
    return nil;
}

static NSInteger DAIJInstallUserGetterAliases(Class userClass) {
    NSInteger hooked = 0;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (Class scanClass = userClass; scanClass && scanClass != [NSObject class]; scanClass = class_getSuperclass(scanClass)) {
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(scanClass, &methodCount);
        for (unsigned int i = 0; i < methodCount; i++) {
            Method method = methods[i];
            SEL selector = method_getName(method);
            NSString *name = NSStringFromSelector(selector);
            NSString *kind = DAIJKindForGetterName(name);
            if (!kind || [seen containsObject:name] || method_getNumberOfArguments(method) != 2) continue;
            [seen addObject:name];

            char ret[32] = {0};
            method_getReturnType(method, ret, sizeof(ret));
            BOOL ok = NO;
            if (ret[0] == '@' || ret[0] == '#') {
                IMP hook = (IMP)DAIJ_Hook_UniqueID;
                if ([kind isEqualToString:@"ip"]) hook = (IMP)DAIJ_Hook_IPLocation;
                else if ([kind isEqualToString:@"followers"]) hook = (IMP)DAIJ_Hook_FollowerCount;
                else if ([kind isEqualToString:@"following"]) hook = (IMP)DAIJ_Hook_FollowingCount;
                else if ([kind isEqualToString:@"likes"]) hook = (IMP)DAIJ_Hook_TotalFavorited;
                else if ([kind isEqualToString:@"works"]) hook = (IMP)DAIJ_Hook_AwemeCount;
                else if ([kind isEqualToString:@"cover"]) hook = (IMP)DAIJ_Hook_CoverURL;
                ok = DAISafeSwizzleAllowInherited(userClass, selector, NO, '@', "", hook) != NULL;
            } else if ([kind isEqualToString:@"followers"] || [kind isEqualToString:@"following"] || [kind isEqualToString:@"likes"] || [kind isEqualToString:@"works"]) {
                NSString *key = [kind isEqualToString:@"followers"] ? @"followerCount" : ([kind isEqualToString:@"following"] ? @"followingCount" : ([kind isEqualToString:@"likes"] ? @"totalFavorited" : @"awemeCount"));
                ok = DAIJInstallScalarGetter(userClass, selector, key);
            }
            if (ok) hooked++;
        }
        if (methods) free(methods);
    }
    return hooked;
}

#pragma mark - Douyin 41.6.0 Profile VC Capture, Refresh & Top-Right One-Tap Clone Button

static NSString *DAIJFirstURLStringFromModel(id urlModel) {
    if (!urlModel) return nil;
    if ([urlModel isKindOfClass:[NSArray class]]) {
        return DAIJFirstURLStringFromModel(((NSArray *)urlModel).firstObject);
    }
    if ([urlModel isKindOfClass:[NSString class]]) return (NSString *)urlModel;
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList"]) {
        id arr = DAIJKVC(urlModel, k);
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return nil;
}

static void DAIJShowCloneToast(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = msg;
        lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        lbl.textColor = [UIColor whiteColor];
        lbl.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.15 alpha:0.90];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.numberOfLines = 2;
        lbl.layer.cornerRadius = 14.0;
        lbl.layer.masksToBounds = YES;
        lbl.layer.borderWidth = 0.8;
        lbl.layer.borderColor = [DAITheme amberAccent].CGColor;
        CGFloat maxW = MIN(win.bounds.size.width - 36.0, 330.0);
        CGSize sz = [lbl sizeThatFits:CGSizeMake(maxW - 24.0, 56.0)];
        CGFloat w = MIN(maxW, MAX(180.0, ceil(sz.width) + 28.0));
        CGFloat h = MAX(38.0, ceil(sz.height) + 16.0);
        CGFloat y = win.safeAreaInsets.top + 52.0;
        lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y - 10.0, w, h);
        lbl.alpha = 0.0;
        [win addSubview:lbl];
        [UIView animateWithDuration:0.2 animations:^{
            lbl.alpha = 1.0;
            lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y, w, h);
        } completion:^(__unused BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.2 animations:^{ lbl.alpha = 0.0; } completion:^(__unused BOOL f2) { [lbl removeFromSuperview]; }];
            });
        }];
    });
}

static void DAIJCloneProfileFromUserModel(id targetUser) {
    if (!targetUser) {
        DAIJShowCloneToast(@"未读取到对方资料，请稍等页面加载后再点");
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *cloned = [NSMutableDictionary dictionary];
    NSString *nick = [DAIJKVC(targetUser, @"nickname") description];
    NSString *uidStr = [DAIJKVC(targetUser, @"uniqueID") description];
    if (uidStr.length == 0) uidStr = [DAIJKVC(targetUser, @"shortID") description];
    NSString *sig = [DAIJKVC(targetUser, @"signature") description];
    NSString *ipLoc = [DAIJKVC(targetUser, @"ipLocation") description];
    id fans = DAIJKVC(targetUser, @"followerCount");
    id follow = DAIJKVC(targetUser, @"followingCount");
    id likes = DAIJKVC(targetUser, @"totalFavorited");
    id works = DAIJKVC(targetUser, @"awemeCount");

    if (nick.length > 0) cloned[@"nickname"] = nick;
    if (uidStr.length > 0) cloned[@"uniqueId"] = uidStr;
    if (sig.length > 0) cloned[@"signature"] = sig;
    if (ipLoc.length > 0) cloned[@"ipLocation"] = ipLoc;
    if (fans) cloned[@"followerCount"] = [fans description];
    if (follow) cloned[@"followingCount"] = [follow description];
    if (likes) cloned[@"totalFavorited"] = [likes description];
    if (works) cloned[@"awemeCount"] = [works description];

    [[NSUserDefaults standardUserDefaults] setObject:[cloned copy] forKey:kDAIJokerDataKey];
    [DAIConfig shared].jokerEnabled = YES;

    // 异步下载对方头像与主页背景图到本地缓存
    NSString *avatarURL = DAIJFirstURLStringFromModel(DAIJKVC(targetUser, @"avatarLarger") ?: DAIJKVC(targetUser, @"avatarMedium") ?: DAIJKVC(targetUser, @"avatarThumb"));
    NSString *coverURL = DAIJFirstURLStringFromModel(DAIJKVC(targetUser, @"coverURL") ?: DAIJKVC(targetUser, @"whiteCoverURL") ?: DAIJKVC(targetUser, @"coverAndHeadImageInfo"));
    NSURLSession *sess = [NSURLSession sharedSession];
    if (avatarURL.length > 0) {
        NSURL *u = [NSURL URLWithString:avatarURL];
        if (u) {
            [[sess dataTaskWithURL:u completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
                if (!err && data.length > 100) {
                    NSString *p = DAIJAvatarStoragePath();
                    if ([data writeToFile:p atomically:YES]) {
                        [[NSUserDefaults standardUserDefaults] setObject:p forKey:kDAIJokerAvatarPathKey];
                        DAIJRefreshCache();
                    }
                }
            }] resume];
        }
    }
    if (coverURL.length > 0) {
        NSURL *u = [NSURL URLWithString:coverURL];
        if (u) {
            [[sess dataTaskWithURL:u completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
                if (!err && data.length > 100) {
                    NSString *p = DAIJCoverStoragePath();
                    if ([data writeToFile:p atomically:YES]) {
                        [[NSUserDefaults standardUserDefaults] setObject:p forKey:kDAIJokerCoverPathKey];
                        DAIJRefreshCache();
                    }
                }
            }] resume];
        }
    }

    DAIJRefreshCache();
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"伪装主页一键克隆成功：%@ (%@)", nick ?: @"未知", uidStr ?: @"-"]];
    DAIJShowCloneToast([NSString stringWithFormat:@"✦ 已克隆「%@」主页，切回「我」查看", nick.length > 0 ? nick : @"该用户"]);
}

static void DAIJCheckPendingAutoCloneForUser(id userObj) {
    if (!userObj) return;
    if (CFAbsoluteTimeGetCurrent() > gPendingAutoCloneExpireAt) {
        gPendingAutoCloneUID = nil;
        gPendingAutoCloneSecUID = nil;
        return;
    }
    NSString *uUID = [DAIJKVC(userObj, @"userID") description] ?: [DAIJKVC(userObj, @"uid") description];
    NSString *uSec = [DAIJKVC(userObj, @"secUid") description] ?: [DAIJKVC(userObj, @"sec_uid") description];
    BOOL hit = NO;
    if (gPendingAutoCloneUID.length > 2 && uUID.length > 2 && [uUID isEqualToString:gPendingAutoCloneUID]) hit = YES;
    if (!hit && gPendingAutoCloneSecUID.length > 8 && uSec.length > 8 && [uSec isEqualToString:gPendingAutoCloneSecUID]) hit = YES;
    if (hit) {
        gPendingAutoCloneUID = nil;
        gPendingAutoCloneSecUID = nil;
        gPendingAutoCloneExpireAt = 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            DAIJCloneProfileFromUserModel(userObj);
        });
    }
}

static id DAIJExtractUserFromObjectShallow(id obj) {
    if (!obj) return nil;
    Class userCls = NSClassFromString(@"AWEUserModel");
    if (userCls && [obj isKindOfClass:userCls]) return obj;
    for (NSString *k in @[@"user", @"userModel", @"targetUser", @"currentUser", @"profileUser", @"author"]) {
        id cand = DAIJKVC(obj, k);
        if (cand && (!userCls || [cand isKindOfClass:userCls] || [cand respondsToSelector:NSSelectorFromString(@"nickname")])) {
            return cand;
        }
    }
    return nil;
}

static id DAIJExtractUserFromProfileVC(UIViewController *vc) {
    if (!vc) return nil;
    id found = DAIJExtractUserFromObjectShallow(vc);
    if (found) return found;

    for (NSString *ctxKey in @[@"context", @"headerContext", @"viewModel", @"dataController", @"profileContext", @"userContext"]) {
        id ctx = DAIJKVC(vc, ctxKey);
        found = DAIJExtractUserFromObjectShallow(ctx);
        if (found) return found;
    }

    // 扫描直接子控制器与实例变量，适配抖音 41.6.0 AWEUserHomeViewControllerV2 容器结构
    for (UIViewController *child in vc.childViewControllers) {
        found = DAIJExtractUserFromObjectShallow(child);
        if (found) return found;
    }

    Class userCls = NSClassFromString(@"AWEUserModel");
    if (userCls) {
        Class c = [vc class];
        for (int hop = 0; hop < 3 && c; hop++) {
            NSString *cn = NSStringFromClass(c);
            if (![cn hasPrefix:@"AWE"]) break;
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList(c, &count);
            for (unsigned int i = 0; i < count; i++) {
                const char *t = ivar_getTypeEncoding(ivars[i]);
                if (!t || t[0] != '@') continue;
                id ivVal = object_getIvar(vc, ivars[i]);
                if (ivVal && [ivVal isKindOfClass:userCls]) {
                    free(ivars);
                    return ivVal;
                }
            }
            if (ivars) free(ivars);
            c = class_getSuperclass(c);
        }
    }
    return nil;
}

@interface DAIJokerCloneButtonHandler : NSObject
+ (instancetype)shared;
- (void)cloneButtonTapped:(UIButton *)sender;
@end

@implementation DAIJokerCloneButtonHandler
+ (instancetype)shared {
    static DAIJokerCloneButtonHandler *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [[DAIJokerCloneButtonHandler alloc] init]; });
    return inst;
}
- (void)cloneButtonTapped:(UIButton *)sender {
    if (![DAIAuthorGate isUnlocked]) {
        [DAIAuthorGate presentLockAlertFromViewController:nil];
        return;
    }
    id targetUser = objc_getAssociatedObject(sender, &kDAIJokerCloneUserKey);
    DAIJCloneProfileFromUserModel(targetUser);
}
@end

static void DAIJUpdateCloneButtonOnProfileVC(UIViewController *vc, id foundUser) {
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    UIView *existing = [vc.view viewWithTag:kDAIJokerCloneBtnTag];
    BOOL wantShow = [DAIConfig shared].jokerShowCloneButton && [DAIAuthorGate isUnlocked] && foundUser;

    if (!wantShow) {
        if (existing) existing.hidden = YES;
        return;
    }

    UIButton *btn = [existing isKindOfClass:[UIButton class]] ? (UIButton *)existing : nil;
    if (!btn) {
        btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = kDAIJokerCloneBtnTag;
        btn.layer.cornerRadius = 15.0;
        btn.layer.masksToBounds = YES;
        btn.layer.borderWidth = 0.8;
        btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
        btn.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.13 alpha:0.86];
        [btn setTitle:@"✦ 克隆主页" forState:UIControlStateNormal];
        [btn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
        [btn addTarget:[DAIJokerCloneButtonHandler shared] action:@selector(cloneButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [vc.view addSubview:btn];
        if (!gDAICloneButtons) gDAICloneButtons = [NSHashTable weakObjectsHashTable];
        [gDAICloneButtons addObject:btn];
    }

    objc_setAssociatedObject(btn, &kDAIJokerCloneUserKey, foundUser, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    btn.hidden = NO;
    CGFloat w = 86.0;
    CGFloat h = 30.0;
    CGFloat safeTop = vc.view.safeAreaInsets.top;
    if (safeTop < 20.0) safeTop = 44.0;
    CGFloat bx = MAX(12.0, vc.view.bounds.size.width - w - 14.0);
    CGFloat by = safeTop + 56.0;
    btn.frame = CGRectMake(bx, by, w, h);
    [vc.view bringSubviewToFront:btn];
}

static void DAIJCaptureSelfFromProfileVC(UIViewController *vc) {
    if (!vc) return;
    id foundUser = DAIJExtractUserFromProfileVC(vc);
    if (!foundUser) return;

    DAIJCheckPendingAutoCloneForUser(foundUser);

    NSString *clsName = NSStringFromClass([vc class]);
    BOOL isSelfProfile = [clsName containsString:@"MyProfile"] || DAIJIsSelfUser(foundUser);
    if (isSelfProfile) {
        gCapturedSelfUserObj = foundUser;
        for (NSString *idKey in @[@"userID", @"uid", @"userId"]) {
            NSString *uid = [DAIJKVC(foundUser, idKey) description];
            if (uid.length > 2) {
                gCapturedSelfUID = [uid copy];
                break;
            }
        }
        // 不再强行触发 reloadData/refreshHeader，彻底避免主页下拉刷新背景图拉伸错位！
    }
    DAIJUpdateCloneButtonOnProfileVC(vc, foundUser);
}

static void DAIJ_Hook_MyProfileViewWillAppear(id self, SEL _cmd, BOOL animated) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    if ([self isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)self;
        DAIJCaptureSelfFromProfileVC(vc);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (vc.isViewLoaded && vc.view.window) {
                DAIJCaptureSelfFromProfileVC(vc);
            }
        });
    }
}

#pragma mark - Editor UI

@interface DAIJokerProfileEditorVC : UITableViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *draft;
@end

@implementation DAIJokerProfileEditorVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"伪装主页编辑器";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    DAIJRefreshCache();
    self.draft = [gCachedJokerData mutableCopy] ?: [NSMutableDictionary dictionary];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存生效"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(saveAndApply)];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSArray<NSDictionary *> *)fieldSpecs {
    return @[
        @{@"key": @"nickname",       @"title": @"主页昵称",   @"ph": @"输入自定义昵称"},
        @{@"key": @"uniqueId",       @"title": @"抖音号",     @"ph": @"输入自定义抖音号"},
        @{@"key": @"signature",      @"title": @"个人简介",   @"ph": @"输入个性签名"},
        @{@"key": @"ipLocation",     @"title": @"IP 属地",    @"ph": @"例如：IP属地：北京"},
        @{@"key": @"followerCount",  @"title": @"粉丝数",     @"ph": @"纯数字，例如 520000"},
        @{@"key": @"followingCount", @"title": @"关注数",     @"ph": @"纯数字，例如 128"},
        @{@"key": @"totalFavorited", @"title": @"获赞数",     @"ph": @"纯数字，例如 9800000"},
        @{@"key": @"awemeCount",     @"title": @"作品数",     @"ph": @"纯数字，例如 66"}
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"开关状态（仅影响本机「我」主页显示）";
    if (section == 1) return @"自定义资料字段";
    return @"头像与恢复";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return (NSInteger)[self fieldSpecs].count;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"启用伪装主页";
            cell.detailTextLabel.text = @"保存资料或克隆他人后，切回「我」主页生效";
            cell.accessoryView = [DAITheme amberSwitchOn:[DAIConfig shared].jokerEnabled target:self action:@selector(toggleEnable:)];
        } else {
            cell.textLabel.text = @"他人主页右上角显示「✦ 克隆主页」按钮";
            cell.detailTextLabel.text = @"关闭后不再在他人主页背景图右上角显示悬浮按钮";
            cell.accessoryView = [DAITheme amberSwitchOn:[DAIConfig shared].jokerShowCloneButton target:self action:@selector(toggleCloneButton:)];
        }
        return cell;
    }
    if (indexPath.section == 1) {
        NSDictionary *spec = [self fieldSpecs][(NSUInteger)indexPath.row];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = spec[@"title"];
        NSString *val = self.draft[spec[@"key"]];
        cell.detailTextLabel.text = val.length > 0 ? val : @"保持原版";
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"从相册选择自定义头像";
        BOOL hasAv = gCachedJokerAvatarPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:gCachedJokerAvatarPath];
        cell.detailTextLabel.text = hasAv ? @"已设置" : @"未设置";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"一键恢复真实主页";
        cell.textLabel.textColor = [DAITheme coralDanger];
    }
    return cell;
}

- (void)toggleEnable:(UISwitch *)sw {
    [DAIConfig shared].jokerEnabled = sw.on;
    [DAIJokerProfile syncWithConfig];
}

- (void)toggleCloneButton:(UISwitch *)sw {
    [DAIConfig shared].jokerShowCloneButton = sw.on;
    [DAIJokerProfile syncWithConfig];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        NSDictionary *spec = [self fieldSpecs][(NSUInteger)indexPath.row];
        NSString *key = spec[@"key"];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:spec[@"title"]
                                                                    message:@"留空则保持真实值。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = spec[@"ph"];
            tf.text = self.draft[key] ?: @"";
            if ([key containsString:@"Count"] || [key isEqualToString:@"totalFavorited"]) {
                tf.keyboardType = UIKeyboardTypeNumberPad;
            }
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSString *val = [al.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
            if (val.length > 0) self.draft[key] = val;
            else [self.draft removeObjectForKey:key];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
    } else if (indexPath.section == 2 && indexPath.row == 0) {
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else if (indexPath.section == 2 && indexPath.row == 1) {
        [self.draft removeAllObjects];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIJokerDataKey];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIJokerAvatarPathKey];
        [[NSFileManager defaultManager] removeItemAtPath:DAIJAvatarStoragePath() error:nil];
        [DAIJokerProfile restoreOriginalProfileWithToast:NO];
        [self.tableView reloadData];
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"已恢复真实主页"
                                                                    message:@"已关闭伪装并清空自定义资料，切回「我」主页刷新即可。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ok addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ok animated:YES completion:nil];
    }
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!img) return;
        NSData *jpg = UIImageJPEGRepresentation(img, 0.88);
        NSString *p = DAIJAvatarStoragePath();
        if (jpg && [jpg writeToFile:p atomically:YES]) {
            [[NSUserDefaults standardUserDefaults] setObject:p forKey:kDAIJokerAvatarPathKey];
            DAIJRefreshCache();
            [self.tableView reloadData];
        }
    }];
}

- (void)saveAndApply {
    [[NSUserDefaults standardUserDefaults] setObject:[self.draft copy] forKey:kDAIJokerDataKey];
    [DAIConfig shared].jokerEnabled = YES;
    [DAIJokerProfile syncWithConfig];
    UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"已保存并启用"
                                                                message:@"请返回「我」主页查看效果（如未立即刷新，切一下底部 Tab 再切回「我」即可）。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ok addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:ok animated:YES completion:nil];
}

@end

#pragma mark - DAIJokerProfile Public Implementation

@implementation DAIJokerProfile

+ (void)install {
    if (gDAIJokerInstalled) return;
    gDAIJokerInstalled = YES;
    if ([DAIConfig shared].jokerAutoRestoreOnRestart) {
        [DAIConfig shared].jokerEnabled = NO;
    }
    DAIJRefreshCache();
    [[NSNotificationCenter defaultCenter] addObserverForName:@"QDNResetAllUIAndSkinsNotification" object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note) {
        gCachedJokerData = @{};
        gCachedJokerAvatarPath = @"";
        gCachedJokerCoverPath = @"";
        for (UIView *button in [gDAICloneButtons allObjects]) button.hidden = YES;
        [DAIDiagnosticLog recordEvent:@"收到全局 UI 重置通知：已隐藏伪装主页克隆按钮并清空运行时图片注入缓存"];
    }];

    NSInteger modelHooked = 0;
    Class userCls = NSClassFromString(@"AWEUserModel");
    if (userCls) {
        SEL nickname = NSSelectorFromString(@"nickname");
        if (class_getInstanceMethod(userCls, nickname) && DAISafeSwizzleAllowInherited(userCls, nickname, NO, '@', "", (IMP)DAIJ_Hook_Nickname)) modelHooked++;
        SEL signature = NSSelectorFromString(@"signature");
        if (class_getInstanceMethod(userCls, signature) && DAISafeSwizzleAllowInherited(userCls, signature, NO, '@', "", (IMP)DAIJ_Hook_Signature)) modelHooked++;
        modelHooked += DAIJInstallUserGetterAliases(userCls);
        if (DAISafeSwizzleAllowInherited(userCls, NSSelectorFromString(@"avatarThumb"), NO, '@', "", (IMP)DAIJ_Hook_Avatar)) modelHooked++;
        if (DAISafeSwizzleAllowInherited(userCls, NSSelectorFromString(@"avatarMedium"), NO, '@', "", (IMP)DAIJ_Hook_Avatar)) modelHooked++;
        if (DAISafeSwizzleAllowInherited(userCls, NSSelectorFromString(@"avatarLarger"), NO, '@', "", (IMP)DAIJ_Hook_Avatar)) modelHooked++;
    }

    NSInteger vcHooked = 0;
    for (NSString *vcName in @[@"AWEProfileHeaderMyProfileViewController",
                               @"AWEProfileHeaderContainerViewController",
                               @"AWEUserHomeViewControllerV2",
                               @"AWEUserProfileViewController",
                               @"AWEProfileHeaderViewController"]) {
        Class vcCls = NSClassFromString(vcName);
        if (!vcCls) continue;
        if (DAISafeSwizzleAllowInherited(vcCls, @selector(viewWillAppear:), NO, 'v', "B", (IMP)DAIJ_Hook_MyProfileViewWillAppear)) {
            vcHooked++;
        }
    }

    BOOL hasUID = (DAIJResolveCurrentLoginUID().length > 2);
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"伪装主页挂载完成（AWEUserModel=%ld项, 41.6主页VC=%ld项, UID=%@）",
                                   (long)modelHooked, (long)vcHooked, hasUID ? @"已获取" : @"待进主页捕获"]];
}

+ (void)syncWithConfig {
    DAIJRefreshCache();
    BOOL show = [DAIConfig shared].jokerShowCloneButton;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *btn in [gDAICloneButtons allObjects]) {
            btn.hidden = !show;
            if (show && btn.superview) [btn.superview bringSubviewToFront:btn];
        }
        if (show) DAIJCaptureSelfFromProfileVC([DAIVideoExtractor topMostViewController]);
    });
}

+ (BOOL)isCurrentlyActive {
    DAIJRefreshCache();
    return [DAIConfig shared].jokerEnabled && (gCachedJokerData.count > 0 || gCachedJokerAvatarPath.length > 0);
}

+ (nullable NSString *)activeTargetSummary {
    if (![self isCurrentlyActive]) return nil;
    NSString *nick = gCachedJokerData[@"nickname"];
    NSString *uid = gCachedJokerData[@"uniqueId"];
    if (nick.length > 0 && uid.length > 0) return [NSString stringWithFormat:@"%@ · %@", nick, uid];
    if (nick.length > 0) return nick;
    if (uid.length > 0) return uid;
    return @"自定义资料生效中";
}

+ (void)restoreOriginalProfileWithToast:(BOOL)showToast {
    [DAIConfig shared].jokerEnabled = NO;
    DAIJRefreshCache();
    if (showToast) {
        UIViewController *top = [DAIVideoExtractor topMostViewController];
        if (top) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"已恢复真实主页" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [top presentViewController:al animated:YES completion:nil];
        }
    }
}

+ (void)promptTargetInputFromViewController:(UIViewController *)presenter onActivated:(nullable void (^)(void))onActivated {
    if (!presenter) return;
    DAIJokerProfileEditorVC *vc = [[DAIJokerProfileEditorVC alloc] init];
    if (presenter.navigationController) {
        [presenter.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [presenter presentViewController:nav animated:YES completion:nil];
    }
    if (onActivated) onActivated();
}

static void DAIJOpenProfileAndAutoClone(UIViewController *presenter, NSString * _Nullable uid, NSString * _Nullable secUid) {
    if (uid.length == 0 && secUid.length == 0) {
        DAIJShowCloneToast(@"未从链接中解析出有效用户 ID");
        return;
    }
    gPendingAutoCloneUID = [uid copy];
    gPendingAutoCloneSecUID = [secUid copy];
    gPendingAutoCloneExpireAt = CFAbsoluteTimeGetCurrent() + 20.0;

    NSString *scheme = nil;
    if (uid.length > 0 && secUid.length > 0) {
        scheme = [NSString stringWithFormat:@"snssdk1128://user/profile/%@?sec_uid=%@", uid, secUid];
    } else if (uid.length > 0) {
        scheme = [NSString stringWithFormat:@"snssdk1128://user/profile/%@", uid];
    } else {
        scheme = [NSString stringWithFormat:@"snssdk1128://user/profile?sec_uid=%@", secUid];
    }

    void (^jump)(void) = ^{
        Class routerCls = NSClassFromString(@"AWERouter");
        SEL sTransfer = NSSelectorFromString(@"transferToURLString:");
        if (routerCls && [routerCls respondsToSelector:sTransfer]) {
            @try {
                BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(routerCls, sTransfer, scheme);
                if (ok) {
                    DAIJShowCloneToast(@"正在打开对方主页并自动克隆…");
                    return;
                }
            } @catch (__unused NSException *e) {}
        }
        NSURL *u = [NSURL URLWithString:scheme];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    };

    if (presenter.presentingViewController) {
        [presenter dismissViewControllerAnimated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), jump);
        }];
    } else {
        jump();
    }
}

+ (void)promptShareLinkCloneFromViewController:(UIViewController *)presenter onCloned:(nullable void (^)(void))onCloned {
    if (!presenter) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"粘贴主页链接一键克隆"
                                                                message:@"支持直接粘贴抖音分享口令（含 https://v.douyin.com/... 链接）或对方纯数字 UID，解析后将自动跳转并克隆该主页资料。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"粘贴抖音主页分享链接或 UID";
        NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
        if ([clip containsString:@"douyin.com"]) {
            tf.text = clip;
        }
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"立即解析并克隆" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *raw = [al.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (raw.length == 0) return;

        // 1. 纯数字 UID 直接走站内自动克隆
        NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        if ([raw rangeOfCharacterFromSet:nonDigits].location == NSNotFound && raw.length >= 6) {
            DAIJOpenProfileAndAutoClone(presenter, raw, nil);
            if (onCloned) onCloned();
            return;
        }

        // 2. 从分享文案中提取 URL
        NSString *extractedURL = nil;
        NSDataDetector *det = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
        NSTextCheckingResult *m = [det firstMatchInString:raw options:0 range:NSMakeRange(0, raw.length)];
        if (m.URL) extractedURL = m.URL.absoluteString;
        if (extractedURL.length == 0) {
            DAIJShowCloneToast(@"未在输入内容中找到有效的抖音主页链接");
            return;
        }

        // 解析分享短链重定向，提取 sec_uid 与 social_author_id
        NSURL *url = [NSURL URLWithString:extractedURL];
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 10.0;
        NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"GET";
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];
        [[sess dataTaskWithRequest:req completionHandler:^(__unused NSData *data, NSURLResponse *resp, __unused NSError *err) {
            [sess finishTasksAndInvalidate];
            NSString *finalURL = resp.URL.absoluteString ?: extractedURL;
            NSString *secUid = nil;
            NSString *uid = nil;

            NSRegularExpression *reSec = [NSRegularExpression regularExpressionWithPattern:@"(?:share/user/|sec_uid=)([A-Za-z0-9_\\-]+)" options:0 error:nil];
            NSTextCheckingResult *r1 = [reSec firstMatchInString:finalURL options:0 range:NSMakeRange(0, finalURL.length)];
            if (r1 && r1.numberOfRanges > 1) secUid = [finalURL substringWithRange:[r1 rangeAtIndex:1]];

            NSRegularExpression *reUid = [NSRegularExpression regularExpressionWithPattern:@"social_author_id[^0-9]{1,8}([0-9]{6,22})" options:0 error:nil];
            NSTextCheckingResult *r2 = [reUid firstMatchInString:finalURL options:0 range:NSMakeRange(0, finalURL.length)];
            if (r2 && r2.numberOfRanges > 1) uid = [finalURL substringWithRange:[r2 rangeAtIndex:1]];

            dispatch_async(dispatch_get_main_queue(), ^{
                if (secUid.length > 0 || uid.length > 0) {
                    DAIJOpenProfileAndAutoClone(presenter, uid, secUid);
                    if (onCloned) onCloned();
                } else {
                    DAIJShowCloneToast(@"未能解析该链接的用户 ID，请复制「主页分享链接」重试");
                }
            });
        }] resume];
    }]];
    [presenter presentViewController:al animated:YES completion:nil];
}

+ (void)triggerFromCurrentScreenAuthor {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (top) [self promptTargetInputFromViewController:top onActivated:nil];
}

+ (void)presentDisclaimerGateFromViewController:(UIViewController *)presenter onAccepted:(nullable void (^)(void))onAccepted {
    if (!presenter) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"本机主页模拟说明"
                                                                message:@"此功能仅调整本机「我」主页的本地显示效果，不会修改抖音服务器资料或影响他人主页。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"我已知晓" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [DAIConfig shared].hasAcceptedJokerDisclaimer = YES;
        if (onAccepted) onAccepted();
    }]];
    [presenter presentViewController:al animated:YES completion:nil];
}

@end
