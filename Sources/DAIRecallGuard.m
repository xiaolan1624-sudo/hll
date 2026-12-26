#import "DAIRecallGuard.h"
#import "DAIRecallStore.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <string.h>

#pragma mark - Storage Keys & Runtime Caches

static NSString * const kDAIRecallArchiveKey = @"dai_v45_recall_archive_list";
static NSString * const kDAIRecallContentCacheKey = @"dai_v45_recall_content_cache";
static const NSInteger kDAIRecallBadgeTag = 948791;
static const char kDAIAssocSavedContentKey = 0;
static const char kDAIAssocWasRecalledKey = 0;
static BOOL gDAIRVaultFlushScheduled = NO;
static BOOL gDAIRecallInstalled = NO;
static NSMutableArray<NSString *> *gDAIRecallHookLogs = nil;
static dispatch_queue_t gDAIRecallStateQueue = nil;
static NSMutableDictionary<NSString *, NSDictionary *> *gDAIMemoryContentMap = nil; // msgKey -> original content dict
static NSMutableSet<NSString *> *gDAIRecalledKeySet = nil;                           // all normalized recalled IDs
static NSMutableSet<NSString *> *gDAIRecalledSummaryTexts = nil;                     // fallback exact texts (only when cell hides IDs)
static NSMutableSet<NSString *> *gDAIToastedKeySet = nil;                            // dedupe toast per msgKey
static BOOL gDAIRUpdatingCellBadge = NO;
static NSString *gDAILastSeenCellClass = nil;
static BOOL gDAILastCellHadIDs = NO;
static NSUInteger gDAIBadgesAttachedCount = 0;
static __weak UIView *gDAIActiveRecallToastBanner = nil;
static uint64_t gDAIRecallToastGen = 0;

static NSString *DAIRMessageVaultFilePath(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
    return [caches stringByAppendingPathComponent:@"dai_im_msg_vault_v103.plist"];
}

static NSDictionary *DAIRSanitizeDictForPlist(NSDictionary *dict);

static void DAIRFlushVaultNowSync(BOOL backgroundWrite) {
    if (gDAIMemoryContentMap.count == 0) return;
    NSMutableDictionary *toSave = [NSMutableDictionary dictionary];
    NSArray *keys = gDAIMemoryContentMap.allKeys;
    NSUInteger start = (keys.count > 260) ? (keys.count - 260) : 0;
    for (NSUInteger i = start; i < keys.count; i++) {
        NSString *k = keys[i];
        NSDictionary *v = gDAIMemoryContentMap[k];
        if ([v isKindOfClass:[NSDictionary class]]) {
            toSave[k] = DAIRSanitizeDictForPlist(v);
        }
    }
    NSString *path = DAIRMessageVaultFilePath();
    if (backgroundWrite) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [toSave writeToFile:path atomically:YES];
        });
    } else {
        [toSave writeToFile:path atomically:YES];
    }
}

static void DAIRScheduleAsyncVaultFlush(void) {
    if (gDAIRVaultFlushScheduled) return;
    gDAIRVaultFlushScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), gDAIRecallStateQueue, ^{
        gDAIRVaultFlushScheduled = NO;
        DAIRFlushVaultNowSync(YES);
    });
}

// Direct lock-free static IMPs captured BEFORE method_setImplementation (zero race, zero dict lookup on TIMX background threads!)
static IMP gOrig_TIMX_SetContent = NULL;
static IMP gOrig_TIMX_Content = NULL;
static IMP gOrig_TIMX_SetRecalled = NULL;
static IMP gOrig_TIMX_Recalled = NULL;
static IMP gOrig_TIMX_ApplyAttr1 = NULL;
static IMP gOrig_TIMX_ApplyAttr2 = NULL;
static IMP gOrig_IMVM_SetupMsg = NULL;

static void DAIRAddNormalizedIDString(NSString *raw, NSMutableSet<NSString *> *dest) {
    if (![raw isKindOfClass:[NSString class]]) return;
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0 || [s isEqualToString:@"0"]) return;
    [dest addObject:s];
    if ([s hasPrefix:@"s:"] || [s hasPrefix:@"i:"] || [s hasPrefix:@"m:"] || [s hasPrefix:@"c:"]) {
        NSString *bare = [s substringFromIndex:2];
        if (bare.length > 0 && ![bare isEqualToString:@"0"]) {
            [dest addObject:[NSString stringWithFormat:@"id:%@", bare]];
        }
    } else if (![s hasPrefix:@"id:"] && ![s hasPrefix:@"ptr:"]) {
        [dest addObject:[NSString stringWithFormat:@"id:%@", s]];
    }
}

static void DAIRInitStateOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gDAIRecallStateQueue = dispatch_queue_create("com.hujianjian.recall.state", DISPATCH_QUEUE_SERIAL);
        gDAIMemoryContentMap = [NSMutableDictionary dictionary];
        gDAIRecalledKeySet = [NSMutableSet set];
        gDAIRecalledSummaryTexts = [NSMutableSet set];
        gDAIToastedKeySet = [NSMutableSet set];

        // Reload persisted recent IM message vault + SQLite recall records asynchronously (0ms main-thread disk I/O!)
        dispatch_async(gDAIRecallStateQueue, ^{
            NSDictionary *vaultMap = [NSDictionary dictionaryWithContentsOfFile:DAIRMessageVaultFilePath()];
            if ([vaultMap isKindOfClass:[NSDictionary class]]) {
                for (NSString *k in vaultMap) {
                    id v = vaultMap[k];
                    if ([v isKindOfClass:[NSDictionary class]]) {
                        gDAIMemoryContentMap[k] = v;
                    }
                }
            }
            [[DAIRecallStore shared] migrateFromLegacyDefaultsIfNeeded];
            NSArray<NSDictionary *> *sqlItems = [[DAIRecallStore shared] recentKnownRecordsForWarmup:400];
            for (NSDictionary *item in sqlItems) {
                NSString *mk = item[@"msgKey"];
                if ([mk isKindOfClass:[NSString class]] && mk.length > 0) {
                    DAIRAddNormalizedIDString(mk, gDAIRecalledKeySet);
                    DAIRAddNormalizedIDString(mk, gDAIToastedKeySet);
                }
                NSArray *allIds = item[@"allIds"];
                if ([allIds isKindOfClass:[NSArray class]]) {
                    for (id aid in allIds) {
                        if ([aid isKindOfClass:[NSString class]]) {
                            DAIRAddNormalizedIDString((NSString *)aid, gDAIRecalledKeySet);
                            DAIRAddNormalizedIDString((NSString *)aid, gDAIToastedKeySet);
                        }
                    }
                }
                NSString *sum = item[@"summary"];
                if ([sum isKindOfClass:[NSString class]] && sum.length > 0 && ![sum hasPrefix:@"["]) {
                    [gDAIRecalledSummaryTexts addObject:sum];
                }
            }
        });

        // Flush vault asynchronously whenever app moves to background (NEVER dispatch_sync on main thread!)
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification * _Nonnull note) {
            dispatch_async(gDAIRecallStateQueue, ^{ DAIRFlushVaultNowSync(YES); });
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification * _Nonnull note) {
            dispatch_async(gDAIRecallStateQueue, ^{ DAIRFlushVaultNowSync(YES); });
        }];

        // Reload persisted recalled content snapshots (last 60) so re-entering chat after restart still shows original
        NSDictionary *savedMap = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDAIRecallContentCacheKey];
        if ([savedMap isKindOfClass:[NSDictionary class]]) {
            for (NSString *k in savedMap) {
                id v = savedMap[k];
                if ([v isKindOfClass:[NSDictionary class]]) {
                    gDAIMemoryContentMap[k] = v;
                    DAIRAddNormalizedIDString(k, gDAIRecalledKeySet);
                    DAIRAddNormalizedIDString(k, gDAIToastedKeySet);
                }
            }
        }
        NSArray *arch = [[NSUserDefaults standardUserDefaults] arrayForKey:kDAIRecallArchiveKey];
        if ([arch isKindOfClass:[NSArray class]]) {
            for (id item in arch) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    NSString *mk = item[@"msgKey"];
                    if ([mk isKindOfClass:[NSString class]] && mk.length > 0) {
                        DAIRAddNormalizedIDString(mk, gDAIRecalledKeySet);
                        DAIRAddNormalizedIDString(mk, gDAIToastedKeySet);
                    }
                    NSArray *allIds = item[@"allIds"];
                    if ([allIds isKindOfClass:[NSArray class]]) {
                        for (id aid in allIds) {
                            if ([aid isKindOfClass:[NSString class]]) {
                                DAIRAddNormalizedIDString((NSString *)aid, gDAIRecalledKeySet);
                                DAIRAddNormalizedIDString((NSString *)aid, gDAIToastedKeySet);
                            }
                        }
                    }
                    NSString *sum = item[@"summary"];
                    if ([sum isKindOfClass:[NSString class]] && sum.length > 0 && ![sum hasPrefix:@"["]) {
                        [gDAIRecalledSummaryTexts addObject:sum];
                    }
                }
            }
        }
    });
}

static void DAIRLogHook(NSString *clsName, NSString *selName, BOOL ok, NSString *detail) {
    if (!gDAIRecallHookLogs) gDAIRecallHookLogs = [NSMutableArray array];
    NSString *line = [NSString stringWithFormat:@"%@ %@.%@ %@", ok ? @"✅" : @"⚪", clsName, selName, detail ?: @""];
    [gDAIRecallHookLogs addObject:line];
}

static NSString *DAIRMethodTypeDesc(Class cls, SEL sel) {
    if (!cls || !sel) return @"(类不存在)";
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return @"(方法不存在)";
    const char *enc = method_getTypeEncoding(m);
    return enc ? [NSString stringWithUTF8String:enc] : @"(未知签名)";
}

#pragma mark - Safe Property & Content Helpers

static id DAIRKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAIRStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static BOOL DAIRContentIsExplicitRecallPlaceholder(id content) {
    if (!content) return NO;
    if ([content isKindOfClass:[NSString class]]) {
        return [(NSString *)content isEqualToString:@"Recall Content Hided"];
    }
    if ([content isKindOfClass:[NSDictionary class]]) {
        id textVal = ((NSDictionary *)content)[@"text"];
        if ([textVal isKindOfClass:[NSString class]]) {
            return [(NSString *)textVal isEqualToString:@"Recall Content Hided"];
        }
    }
    return NO;
}

static BOOL DAIRContentIsValidSnapshot(id content) {
    if (![content isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *d = (NSDictionary *)content;
    if (d.count == 0) return NO;
    return !DAIRContentIsExplicitRecallPlaceholder(d);
}

static Class DAIROwnerClassForSelector(Class startCls, SEL sel) {
    Class c = startCls;
    while (c) {
        NSString *name = NSStringFromClass(c);
        if (![name hasPrefix:@"TIMX"] && ![name hasPrefix:@"TIMO"] && ![name hasPrefix:@"AWEIM"] && ![name hasPrefix:@"IESIM"]) {
            break;
        }
        unsigned int count = 0;
        Method *list = class_copyMethodList(c, &count);
        BOOL found = NO;
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(list[i]) == sel) { found = YES; break; }
        }
        if (list) free(list);
        if (found) return c;
        c = class_getSuperclass(c);
    }
    return startCls;
}

static NSString *DAIRMessageKeyForTIMX(id msg) {
    if (!msg) return @"";
    NSString *sid = DAIRStr(DAIRKVC(msg, @"serverMessageID"));
    if (sid.length > 0 && ![sid isEqualToString:@"0"]) return [NSString stringWithFormat:@"s:%@", sid];
    NSString *ident = DAIRStr(DAIRKVC(msg, @"identifier"));
    if (ident.length > 0) return [NSString stringWithFormat:@"i:%@", ident];
    NSString *mid = DAIRStr(DAIRKVC(msg, @"messageID"));
    if (mid.length > 0) return [NSString stringWithFormat:@"m:%@", mid];
    return @"";
}

static void DAIRCollectAllIDsFromObject(id obj, NSMutableSet<NSString *> *outIDs) {
    if (!obj || !outIDs) return;
    static NSArray<NSString *> *idKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        idKeys = @[@"serverMessageID", @"identifier", @"messageID", @"clientMessageID",
                   @"svrMsgId", @"msgId", @"msgID", @"awe_messageID", @"realMessageID"];
    });
    for (NSString *k in idKeys) {
        NSString *val = DAIRStr(DAIRKVC(obj, k));
        if (val.length > 0 && ![val isEqualToString:@"0"]) {
            DAIRAddNormalizedIDString(val, outIDs);
            if ([k isEqualToString:@"serverMessageID"]) [outIDs addObject:[NSString stringWithFormat:@"s:%@", val]];
            else if ([k isEqualToString:@"identifier"]) [outIDs addObject:[NSString stringWithFormat:@"i:%@", val]];
            else if ([k isEqualToString:@"messageID"]) [outIDs addObject:[NSString stringWithFormat:@"m:%@", val]];
        }
    }
}

static void DAIRScheduleVisibleChatBadgeRefresh(void);

static NSString *DAIRHumanSummaryFromContent(NSDictionary *content, id msg) {
    if ([content isKindOfClass:[NSDictionary class]]) {
        // 1. Plain text message
        NSString *text = DAIRStr(content[@"text"]);
        if (text.length > 0 && ![text isEqualToString:@"Recall Content Hided"]) {
            return text;
        }
        // 2. Shared video / card / title
        for (NSString *k in @[@"title", @"item_title", @"desc", @"content_title", @"aweType_desc", @"display_name", @"hint"]) {
            NSString *v = DAIRStr(content[k]);
            if (v.length > 0) {
                return [NSString stringWithFormat:@"[卡片/分享] %@", v];
            }
        }
        // 3. Emoji / Sticker / Image / Video / Audio detection
        if (content[@"display_name"] || content[@"animate_url"] || content[@"static_url"] || content[@"sticker_id"]) {
            return @"[表情包消息]";
        }
        if (content[@"resource_url"] || content[@"md5"] || content[@"origin_url"] || content[@"image_url"]) {
            return @"[图片 / 媒体消息]";
        }
        if (content[@"video_id"] || content[@"cover_url"] || content[@"aweme_id"] || content[@"itemId"]) {
            NSString *aid = DAIRStr(content[@"aweme_id"] ?: content[@"itemId"]);
            return aid.length > 0 ? [NSString stringWithFormat:@"[分享视频 #%@]", aid] : @"[视频消息]";
        }
        if (content[@"duration"] || content[@"skey"] || content[@"voice_url"]) {
            return @"[语音消息]";
        }
        // Fallback: compact JSON snippet
        @try {
            if ([NSJSONSerialization isValidJSONObject:content]) {
                NSData *jd = [NSJSONSerialization dataWithJSONObject:content options:0 error:nil];
                if (jd.length > 0) {
                    NSString *js = [[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding];
                    if (js.length > 140) js = [[js substringToIndex:140] stringByAppendingString:@"…"];
                    return js ?: @"[富文本消息]";
                }
            }
        } @catch (NSException *e) {}
    }
    return @"[非文本消息 / 媒体消息]";
}

static id DAIRReadRawContentBypassingHook(id msg) {
    if (!msg) return nil;
    if (gOrig_TIMX_Content) {
        return ((id (*)(id, SEL))gOrig_TIMX_Content)(msg, NSSelectorFromString(@"content"));
    }
    return DAIRKVC(msg, @"content");
}

static BOOL DAIRReadRawRecalledBypassingHook(id msg) {
    if (!msg) return NO;
    if (gOrig_TIMX_Recalled) {
        return ((BOOL (*)(id, SEL))gOrig_TIMX_Recalled)(msg, NSSelectorFromString(@"recalled"));
    }
    id v = DAIRKVC(msg, @"recalled");
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

static BOOL DAIRIsMessageKeyRecalled(NSString *msgKey);

static BOOL DAIRMessageMarkedRecalledFast(id msg) {
    if (!msg) return NO;
    id assoc = objc_getAssociatedObject(msg, &kDAIAssocWasRecalledKey);
    if ([assoc boolValue]) return YES;
    NSString *mk = DAIRMessageKeyForTIMX(msg);
    return (mk.length > 0 && DAIRIsMessageKeyRecalled(mk));
}

#pragma mark - Caching & Persistent Amber Vault

static void DAIRCacheValidContent(id msg, NSDictionary *content) {
    if (!msg || !DAIRContentIsValidSnapshot(content)) return;
    DAIRInitStateOnce();

    // Shallow JSON-safe copy to avoid mutation by TIMX
    NSDictionary *copyDict = [content copy];
    objc_setAssociatedObject(msg, &kDAIAssocSavedContentKey, copyDict, OBJC_ASSOCIATION_COPY_NONATOMIC);

    NSMutableSet<NSString *> *allIds = [NSMutableSet set];
    DAIRCollectAllIDsFromObject(msg, allIds);
    NSString *msgKey = DAIRMessageKeyForTIMX(msg);
    if (msgKey.length > 0) [allIds addObject:msgKey];
    if (allIds.count == 0) return;

    dispatch_async(gDAIRecallStateQueue, ^{
        for (NSString *k in allIds) {
            gDAIMemoryContentMap[k] = copyDict;
        }
        // Keep in-memory dictionary bounded to 900 keys (lightweight!)
        if (gDAIMemoryContentMap.count > 950) {
            NSArray *allKeys = gDAIMemoryContentMap.allKeys;
            NSInteger toRemove = (NSInteger)allKeys.count - 650;
            for (NSInteger i = 0; i < toRemove; i++) {
                NSString *rk = allKeys[i];
                if (![gDAIRecalledKeySet containsObject:rk]) {
                    [gDAIMemoryContentMap removeObjectForKey:rk];
                }
            }
        }
        DAIRScheduleAsyncVaultFlush();
    });
}

static NSDictionary *DAIRLookupCachedContent(id msg) {
    if (!msg) return nil;
    id assoc = objc_getAssociatedObject(msg, &kDAIAssocSavedContentKey);
    if (DAIRContentIsValidSnapshot(assoc)) return (NSDictionary *)assoc;

    NSMutableSet<NSString *> *allIds = [NSMutableSet set];
    DAIRCollectAllIDsFromObject(msg, allIds);
    NSString *msgKey = DAIRMessageKeyForTIMX(msg);
    if (msgKey.length > 0) [allIds addObject:msgKey];
    if (allIds.count == 0) return nil;
    DAIRInitStateOnce();
    __block NSDictionary *found = nil;
    dispatch_sync(gDAIRecallStateQueue, ^{
        for (NSString *k in allIds) {
            NSDictionary *v = gDAIMemoryContentMap[k];
            if (DAIRContentIsValidSnapshot(v)) { found = v; break; }
        }
    });
    return DAIRContentIsValidSnapshot(found) ? found : nil;
}

static BOOL DAIRIsMessageKeyRecalled(NSString *msgKey) {
    if (msgKey.length == 0) return NO;
    DAIRInitStateOnce();
    __block BOOL yes = NO;
    dispatch_sync(gDAIRecallStateQueue, ^{
        yes = [gDAIRecalledKeySet containsObject:msgKey];
    });
    return yes;
}

static NSString *DAIRCurrentLoginUID(void) {
    NSArray<NSString *> *clsNames = @[@"AWEUserService", @"DYUserServiceImp", @"AWEAccountManager"];
    NSArray<NSString *> *singletonSels = @[@"sharedService", @"sharedInstance", @"defaultService", @"sharedManager"];
    for (NSString *cn in clsNames) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        for (NSString *ss in singletonSels) {
            SEL s = NSSelectorFromString(ss);
            if (![cls respondsToSelector:s]) continue;
            id inst = nil;
            @try { inst = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (NSException *e) {}
            if (!inst) continue;
            id u = DAIRKVC(inst, @"currentLoginUser") ?: DAIRKVC(inst, @"currentUser");
            NSString *uid = DAIRStr(DAIRKVC(u, @"userID"));
            if (uid.length > 0 && ![uid isEqualToString:@"0"]) return uid;
        }
    }
    return @"";
}

static BOOL DAIRIsMessageSentBySelf(id msg) {
    if (!msg) return NO;
    id isSelf = DAIRKVC(msg, @"isSelf");
    if ([isSelf respondsToSelector:@selector(boolValue)] && [isSelf boolValue]) return YES;
    NSString *sender = DAIRStr(DAIRKVC(msg, @"sender"));
    if (sender.length > 0) {
        NSString *myUID = DAIRCurrentLoginUID();
        if (myUID.length > 0 && [sender isEqualToString:myUID]) return YES;
    }
    return NO;
}

static void DAIRShowRecallAmberToast(NSString *summaryText) {
    if (![DAIConfig shared].recallShowToast) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;

        // Replace any existing active toast cleanly so multiple recalls NEVER overlap/stack!
        if (gDAIActiveRecallToastBanner) {
            [gDAIActiveRecallToastBanner removeFromSuperview];
            gDAIActiveRecallToastBanner = nil;
        }
        uint64_t myGen = ++gDAIRecallToastGen;

        NSString *preview = summaryText ?: @"[消息]";
        if (preview.length > 36) preview = [[preview substringToIndex:36] stringByAppendingString:@"…"];

        UIView *banner = [[UIView alloc] init];
        banner.userInteractionEnabled = NO; // Never block taps on chat back button or navigation bar!
        banner.backgroundColor = [DAITheme cardBg];
        banner.layer.cornerRadius = 14.0;
        banner.layer.borderWidth = 1.0;
        banner.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.78].CGColor;
        banner.layer.shadowColor = [UIColor blackColor].CGColor;
        banner.layer.shadowOpacity = 0.42;
        banner.layer.shadowRadius = 10;
        banner.layer.shadowOffset = CGSizeMake(0, 4);

        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = [NSString stringWithFormat:@"🛡️ 已防撤回：%@", preview];
        lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme amberLightText];
        lbl.numberOfLines = 2;
        lbl.lineBreakMode = NSLineBreakByTruncatingTail;
        lbl.textAlignment = NSTextAlignmentCenter;

        CGFloat maxW = MIN(win.bounds.size.width - 36.0, 340.0);
        CGSize textSz = [lbl sizeThatFits:CGSizeMake(maxW - 28.0, 56.0)];
        CGFloat bw = MIN(maxW, MAX(180.0, ceil(textSz.width) + 28.0));
        CGFloat bh = MAX(38.0, ceil(textSz.height) + 16.0);
        // Sit just below the chat navigation bar & Dynamic Island so it never obscures the back button or nickname
        CGFloat topY = win.safeAreaInsets.top + 48.0;
        banner.frame = CGRectMake(floor((win.bounds.size.width - bw) * 0.5), topY - 16.0, bw, bh);
        lbl.frame = CGRectMake(14.0, 8.0, bw - 28.0, bh - 16.0);
        [banner addSubview:lbl];
        banner.alpha = 0.0;
        [win addSubview:banner];
        gDAIActiveRecallToastBanner = banner;

        [UIView animateWithDuration:0.22 animations:^{
            banner.alpha = 1.0;
            banner.frame = CGRectMake(floor((win.bounds.size.width - bw) * 0.5), topY, bw, bh);
        } completion:^(BOOL finished) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (gDAIRecallToastGen != myGen || banner.superview == nil) return;
                [UIView animateWithDuration:0.22 animations:^{
                    banner.alpha = 0.0;
                } completion:^(BOOL f2) {
                    if (gDAIActiveRecallToastBanner == banner) gDAIActiveRecallToastBanner = nil;
                    [banner removeFromSuperview];
                }];
            });
        }];
    });
}

static NSDictionary *DAIRSanitizeDictForPlist(NSDictionary *dict) {
    if (![dict isKindOfClass:[NSDictionary class]]) return @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (id k in dict) {
        if (![k isKindOfClass:[NSString class]]) continue;
        id v = dict[k];
        if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
            out[k] = v;
        } else if ([v isKindOfClass:[NSDictionary class]]) {
            out[k] = DAIRSanitizeDictForPlist(v);
        }
    }
    return out;
}

static void DAIRArchiveRecalledMessage(id msg, NSDictionary * _Nullable originalContent) {
    if (!msg) return;
    // Ignore messages recalled by self so recalling your own message never triggers a false "已防撤回" notification!
    if (DAIRIsMessageSentBySelf(msg)) return;
    DAIRInitStateOnce();

    objc_setAssociatedObject(msg, &kDAIAssocWasRecalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableSet<NSString *> *allIds = [NSMutableSet set];
    DAIRCollectAllIDsFromObject(msg, allIds);
    NSString *msgKey = DAIRMessageKeyForTIMX(msg);
    if (msgKey.length == 0) {
        msgKey = [NSString stringWithFormat:@"ptr:%p", msg];
    }
    DAIRAddNormalizedIDString(msgKey, allIds);
    [allIds addObject:[NSString stringWithFormat:@"ptr:%p", msg]];

    NSDictionary *snapshot = DAIRContentIsValidSnapshot(originalContent) ? originalContent : DAIRLookupCachedContent(msg);
    if (DAIRContentIsValidSnapshot(snapshot)) {
        objc_setAssociatedObject(msg, &kDAIAssocSavedContentKey, [snapshot copy], OBJC_ASSOCIATION_COPY_NONATOMIC);
    }

    NSString *summary = DAIRHumanSummaryFromContent(snapshot, msg);
    NSString *sender = DAIRStr(DAIRKVC(msg, @"sender"));
    NSString *convId = DAIRStr(DAIRKVC(msg, @"belongingConversationIdentifier") ?: DAIRKVC(msg, @"conversationID"));

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"MM-dd HH:mm:ss";
    NSString *timeStr = [df stringFromDate:[NSDate date]];

    __block BOOL shouldToast = NO;
    BOOL hasValidSnapshot = DAIRContentIsValidSnapshot(snapshot);
    NSArray<NSString *> *allIdList = allIds.allObjects;
    dispatch_sync(gDAIRecallStateQueue, ^{
        BOOL alreadyToastedOrKnown = NO;
        for (NSString *k in allIdList) {
            if ([gDAIToastedKeySet containsObject:k] || [gDAIRecalledKeySet containsObject:k]) {
                alreadyToastedOrKnown = YES;
                break;
            }
        }
        for (NSString *k in allIdList) {
            [gDAIRecalledKeySet addObject:k];
            [gDAIToastedKeySet addObject:k];
        }
        if ([summary isKindOfClass:[NSString class]] && summary.length > 0 && ![summary hasPrefix:@"["]) {
            [gDAIRecalledSummaryTexts addObject:summary];
        }
        if (hasValidSnapshot) {
            gDAIMemoryContentMap[msgKey] = snapshot;
        }

        // Persist archive (up to 100 entries, deduped across allIds & msgKey)
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableArray *list = [[ud arrayForKey:kDAIRecallArchiveKey] mutableCopy] ?: [NSMutableArray array];
        BOOL exists = NO;
        for (NSUInteger i = 0; i < list.count; i++) {
            NSDictionary *entry = list[i];
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            BOOL match = [entry[@"msgKey"] isEqualToString:msgKey];
            if (!match && [entry[@"allIds"] isKindOfClass:[NSArray class]]) {
                for (NSString *eid in (NSArray *)entry[@"allIds"]) {
                    if ([allIds containsObject:eid]) { match = YES; break; }
                }
            }
            if (match) {
                NSMutableDictionary *mut = [entry mutableCopy];
                if ([entry[@"summary"] hasPrefix:@"["] && ![summary hasPrefix:@"["]) {
                    mut[@"summary"] = summary;
                }
                NSMutableSet *merged = [NSMutableSet setWithArray:allIdList];
                if ([entry[@"allIds"] isKindOfClass:[NSArray class]]) {
                    [merged addObjectsFromArray:entry[@"allIds"]];
                }
                mut[@"allIds"] = merged.allObjects;
                list[i] = mut;
                exists = YES;
                break;
            }
        }
        if (!exists && hasValidSnapshot) {
            NSDictionary *rec = @{
                @"msgKey": msgKey,
                @"allIds": allIdList ?: @[],
                @"time": timeStr ?: @"",
                @"sender": sender.length > 0 ? sender : @"对方",
                @"conversation": convId ?: @"",
                @"summary": summary ?: @"[已撤回消息]"
            };
            [list insertObject:rec atIndex:0];
            while (list.count > 100) [list removeLastObject];
        }
        [ud setObject:list forKey:kDAIRecallArchiveKey];

        // ONLY pop top notification if this is a BRAND-NEW live recall with valid cached content (never re-pop historical records!)
        if (!alreadyToastedOrKnown && !exists && hasValidSnapshot) {
            shouldToast = YES;
        }

        // Persist recalled original content dictionary for post-restart retention (last 60)
        if (hasValidSnapshot) {
            NSMutableDictionary *persisted = [[ud dictionaryForKey:kDAIRecallContentCacheKey] mutableCopy] ?: [NSMutableDictionary dictionary];
            persisted[msgKey] = DAIRSanitizeDictForPlist(snapshot);
            while (persisted.count > 60) {
                NSString *firstK = persisted.allKeys.firstObject;
                if (firstK) [persisted removeObjectForKey:firstK]; else break;
            }
            [ud setObject:persisted forKey:kDAIRecallContentCacheKey];
        }
    });

    if (hasValidSnapshot) {
        [[DAIRecallStore shared] upsertMessageKey:msgKey
                                           sender:(sender.length > 0 ? sender : @"对方")
                                     conversation:convId
                                          summary:(summary ?: @"[已撤回消息]")
                                           allIds:allIdList
                                       timeString:(timeStr ?: @"")];
    }

    if (shouldToast) {
        DAIRShowRecallAmberToast(summary);
    }
    DAIRScheduleVisibleChatBadgeRefresh();
}

#pragma mark - TIMXOMessage Hooks (Direct Lock-Free Static IMPs — ZERO Corruption!)

static void DAI_Hook_TIMX_SetContent(id self, SEL _cmd, id newContent) {
    IMP orig = gOrig_TIMX_SetContent;
    if (![DAIConfig shared].recallGuardEnabled) {
        if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, newContent);
        return;
    }

    if (DAIRContentIsValidSnapshot(newContent)) {
        DAIRCacheValidContent(self, (NSDictionary *)newContent);
        if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, newContent);
        return;
    }

    NSDictionary *saved = DAIRLookupCachedContent(self);
    if (DAIRContentIsValidSnapshot(saved) &&
        (DAIRContentIsExplicitRecallPlaceholder(newContent) || (!newContent && DAIRReadRawRecalledBypassingHook(self)))) {
        DAIRArchiveRecalledMessage(self, saved);
        if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, saved);
        return;
    }

    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, newContent);
}

static id DAI_Hook_TIMX_Content(id self, SEL _cmd) {
    IMP orig = gOrig_TIMX_Content;
    id raw = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;

    if (![DAIConfig shared].recallGuardEnabled) {
        return raw;
    }

    if (DAIRContentIsValidSnapshot(raw)) {
        DAIRCacheValidContent(self, (NSDictionary *)raw);
        return raw;
    }

    // ONLY substitute saved content if this message was explicitly marked recalled or received "Recall Content Hided"!
    if (DAIRMessageMarkedRecalledFast(self) || DAIRContentIsExplicitRecallPlaceholder(raw)) {
        NSDictionary *saved = DAIRLookupCachedContent(self);
        if (DAIRContentIsValidSnapshot(saved)) {
            return saved;
        }
    }
    return raw;
}

static void DAI_Hook_TIMX_SetRecalled(id self, SEL _cmd, BOOL recalled) {
    IMP orig = gOrig_TIMX_SetRecalled;
    if (![DAIConfig shared].recallGuardEnabled || !recalled || DAIRIsMessageSentBySelf(self)) {
        if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, recalled);
        return;
    }

    id rawContent = DAIRReadRawContentBypassingHook(self);
    NSDictionary *snapshot = DAIRContentIsValidSnapshot(rawContent) ? (NSDictionary *)rawContent : DAIRLookupCachedContent(self);
    if (DAIRContentIsValidSnapshot(snapshot)) {
        DAIRArchiveRecalledMessage(self, snapshot);
        if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, NO);
        return;
    }
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, recalled);
}

static BOOL DAI_Hook_TIMX_Recalled(id self, SEL _cmd) {
    IMP orig = gOrig_TIMX_Recalled;
    BOOL raw = orig ? ((BOOL (*)(id, SEL))orig)(self, _cmd) : NO;

    if (![DAIConfig shared].recallGuardEnabled || !raw || DAIRIsMessageSentBySelf(self)) {
        return raw;
    }

    NSDictionary *saved = DAIRLookupCachedContent(self);
    if (DAIRContentIsValidSnapshot(saved)) {
        DAIRArchiveRecalledMessage(self, saved);
        return NO;
    }
    return raw;
}

static void DAI_Hook_TIMX_ApplyAttributesCommon(id self, SEL _cmd, id model, IMP orig) {
    if (![DAIConfig shared].recallGuardEnabled) {
        if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, model);
        return;
    }

    id beforeContent = DAIRReadRawContentBypassingHook(self);
    if (DAIRContentIsValidSnapshot(beforeContent)) {
        DAIRCacheValidContent(self, (NSDictionary *)beforeContent);
    }

    // ALWAYS call original hydration natively!
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, model);

    id afterContent = DAIRReadRawContentBypassingHook(self);
    BOOL afterRecalled = DAIRReadRawRecalledBypassingHook(self);
    if (DAIRContentIsValidSnapshot(afterContent)) {
        DAIRCacheValidContent(self, (NSDictionary *)afterContent);
    }
    if (afterRecalled || DAIRContentIsExplicitRecallPlaceholder(afterContent)) {
        NSDictionary *saved = DAIRLookupCachedContent(self);
        if (DAIRContentIsValidSnapshot(saved)) {
            DAIRArchiveRecalledMessage(self, saved);
        }
    }
}

static void DAI_Hook_TIMX_ApplyAttr1(id self, SEL _cmd, id model) {
    DAI_Hook_TIMX_ApplyAttributesCommon(self, _cmd, model, gOrig_TIMX_ApplyAttr1);
}

static void DAI_Hook_TIMX_ApplyAttr2(id self, SEL _cmd, id model) {
    DAI_Hook_TIMX_ApplyAttributesCommon(self, _cmd, model, gOrig_TIMX_ApplyAttr2);
}

#pragma mark - AWEIMMessageViewModel & In-Chat Amber Badge

static BOOL DAIRHasAnyRecalledRecords(void) {
    DAIRInitStateOnce();
    __block BOOL has = NO;
    dispatch_sync(gDAIRecallStateQueue, ^{
        has = (gDAIRecalledKeySet.count > 0 || gDAIRecalledSummaryTexts.count > 0);
    });
    return has;
}

static BOOL DAIRAnyIDInRecalledSet(NSSet<NSString *> *ids) {
    if (ids.count == 0) return NO;
    DAIRInitStateOnce();
    __block BOOL hit = NO;
    dispatch_sync(gDAIRecallStateQueue, ^{
        for (NSString *k in ids) {
            if ([gDAIRecalledKeySet containsObject:k]) {
                hit = YES;
                break;
            }
        }
    });
    return hit;
}

static BOOL DAIRTextInRecalledSummarySet(NSString *text) {
    if (text.length == 0) return NO;
    DAIRInitStateOnce();
    __block BOOL hit = NO;
    dispatch_sync(gDAIRecallStateQueue, ^{
        hit = [gDAIRecalledSummaryTexts containsObject:text];
    });
    return hit;
}

static void DAI_Hook_IMViewModel_SetupWithMessage(id self, SEL _cmd, id message) {
    if (gOrig_IMVM_SetupMsg) ((void (*)(id, SEL, id))gOrig_IMVM_SetupMsg)(self, _cmd, message);

    if (![DAIConfig shared].recallGuardEnabled || !message) return;
    id iesMsg = DAIRKVC(message, @"iesMessage") ?: message;
    id rawContent = DAIRReadRawContentBypassingHook(iesMsg);
    if (DAIRContentIsValidSnapshot(rawContent)) {
        DAIRCacheValidContent(iesMsg, (NSDictionary *)rawContent);
    }
    // Cross-link wrapper message IDs if iesMessage is already known recalled
    NSMutableSet<NSString *> *iesIDs = [NSMutableSet set];
    DAIRCollectAllIDsFromObject(iesMsg, iesIDs);
    if (DAIRMessageMarkedRecalledFast(iesMsg) || DAIRAnyIDInRecalledSet(iesIDs)) {
        objc_setAssociatedObject(message, &kDAIAssocWasRecalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSMutableSet<NSString *> *wrapIDs = [NSMutableSet set];
        DAIRCollectAllIDsFromObject(message, wrapIDs);
        if (wrapIDs.count > 0) {
            DAIRInitStateOnce();
            dispatch_sync(gDAIRecallStateQueue, ^{
                [gDAIRecalledKeySet unionSet:wrapIDs];
            });
        }
    }
}

static BOOL DAIRIsTraversableModelObject(id obj) {
    if (!obj) return NO;
    if ([obj isKindOfClass:[NSString class]] ||
        [obj isKindOfClass:[NSNumber class]] ||
        [obj isKindOfClass:[NSData class]] ||
        [obj isKindOfClass:[NSDate class]] ||
        [obj isKindOfClass:[NSValue class]] ||
        [obj isKindOfClass:[NSURL class]] ||
        [obj isKindOfClass:[NSArray class]] ||
        [obj isKindOfClass:[NSDictionary class]] ||
        [obj isKindOfClass:[NSSet class]] ||
        [obj isKindOfClass:[UIResponder class]] ||
        [obj isKindOfClass:[CALayer class]] ||
        [obj isKindOfClass:[UIColor class]] ||
        [obj isKindOfClass:[UIFont class]] ||
        [obj isKindOfClass:[UIImage class]]) {
        return NO;
    }
    return YES;
}

static BOOL DAIRCollectTextMatchInViewTree(UIView *view, NSInteger depth) {
    if (!view || view.hidden || view.alpha < 0.05 || view.tag == kDAIRecallBadgeTag || depth > 7) return NO;
    NSString *txt = nil;
    if ([view isKindOfClass:[UILabel class]]) {
        txt = ((UILabel *)view).text;
    } else if ([view isKindOfClass:[UITextView class]]) {
        txt = ((UITextView *)view).text;
    } else if ([view respondsToSelector:@selector(text)]) {
        id v = DAIRKVC(view, @"text");
        if ([v isKindOfClass:[NSString class]]) txt = (NSString *)v;
    } else if ([view respondsToSelector:@selector(attributedText)]) {
        id av = DAIRKVC(view, @"attributedText");
        if ([av isKindOfClass:[NSAttributedString class]]) txt = ((NSAttributedString *)av).string;
    }
    if (txt.length > 0) {
        NSString *trimmed = [txt stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length > 0 && DAIRTextInRecalledSummarySet(trimmed)) {
            return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (DAIRCollectTextMatchInViewTree(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DAIRCellMatchesRecalledMessage(UIView *cell) {
    if (!cell || !DAIRHasAnyRecalledRecords()) return NO;

    static NSArray<NSString *> *childKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        childKeys = @[
            @"message", @"viewModel", @"messageViewModel", @"props", @"presenter",
            @"rootPresenter", @"cellPresenter", @"model", @"cellModel", @"renderModel",
            @"dataModel", @"uiModel", @"context", @"uiContext", @"iesMessage",
            @"rawMessage", @"originMessage", @"timxMessage", @"imMessage", @"aweMessage",
            @"item", @"data", @"msg", @"component", @"displayModel", @"chatMessage"
        ];
    });

    gDAILastSeenCellClass = NSStringFromClass([cell class]);

    NSMutableArray *queue = [NSMutableArray arrayWithObject:cell];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    NSMutableSet<NSNumber *> *visited = [NSMutableSet setWithObject:@((uintptr_t)(__bridge void *)cell)];
    NSMutableSet<NSString *> *foundIDs = [NSMutableSet set];

    NSUInteger cursor = 0;
    while (cursor < queue.count && cursor < 28) {
        id cur = queue[cursor];
        NSInteger depth = depths[cursor].integerValue;
        cursor++;

        if ([objc_getAssociatedObject(cur, &kDAIAssocWasRecalledKey) boolValue]) {
            gDAILastCellHadIDs = YES;
            return YES;
        }

        NSString *ptrKey = [NSString stringWithFormat:@"ptr:%p", cur];
        [foundIDs addObject:ptrKey];
        NSUInteger beforeCnt = foundIDs.count;
        DAIRCollectAllIDsFromObject(cur, foundIDs);
        if (DAIRAnyIDInRecalledSet(foundIDs)) {
            gDAILastCellHadIDs = YES;
            return YES;
        }
        (void)beforeCnt;

        if (depth >= 3) continue;

        for (NSString *k in childKeys) {
            id child = DAIRKVC(cur, k);
            if (!DAIRIsTraversableModelObject(child)) continue;
            NSNumber *addr = @((uintptr_t)(__bridge void *)child);
            if (![visited containsObject:addr]) {
                [visited addObject:addr];
                [queue addObject:child];
                [depths addObject:@(depth + 1)];
            }
        }

        // On the cell itself (depth 0), also safely peek object ivars whose name looks like a message/model/props holder
        if (depth == 0) {
            Class c = [cur class];
            NSInteger hops = 0;
            while (c && hops < 4) {
                NSString *cname = NSStringFromClass(c);
                if (![cname hasPrefix:@"AWEIM"] && ![cname hasPrefix:@"IESIM"] && ![cname hasPrefix:@"TIM"]) break;
                unsigned int ivCount = 0;
                Ivar *ivars = class_copyIvarList(c, &ivCount);
                for (unsigned int i = 0; i < ivCount; i++) {
                    const char *t = ivar_getTypeEncoding(ivars[i]);
                    if (!t || t[0] != '@') continue;
                    const char *nm = ivar_getName(ivars[i]);
                    if (!nm) continue;
                    NSString *iname = [[NSString stringWithUTF8String:nm] lowercaseString];
                    if ([iname containsString:@"msg"] || [iname containsString:@"message"] ||
                        [iname containsString:@"model"] || [iname containsString:@"prop"] ||
                        [iname containsString:@"presenter"] || [iname containsString:@"vm"] ||
                        [iname containsString:@"ctx"] || [iname containsString:@"context"] ||
                        [iname containsString:@"item"] || [iname containsString:@"data"]) {
                        id ivVal = object_getIvar(cur, ivars[i]);
                        if (DAIRIsTraversableModelObject(ivVal)) {
                            NSNumber *addr = @((uintptr_t)(__bridge void *)ivVal);
                            if (![visited containsObject:addr]) {
                                [visited addObject:addr];
                                [queue addObject:ivVal];
                                [depths addObject:@1];
                            }
                        }
                    }
                }
                if (ivars) free(ivars);
                c = class_getSuperclass(c);
                hops++;
            }
        }
    }

    // Check if any real message ID (other than ptr:) was extracted
    BOOL extractedRealID = NO;
    for (NSString *k in foundIDs) {
        if (![k hasPrefix:@"ptr:"]) {
            extractedRealID = YES;
            break;
        }
    }
    gDAILastCellHadIDs = extractedRealID;

    // Fallback: ONLY if the cell exposed zero message IDs (e.g. obfuscated Swift/struct holder), check exact recalled text
    if (!extractedRealID) {
        return DAIRCollectTextMatchInViewTree(cell, 0);
    }
    return NO;
}

static CGRect DAIRFindMessageBubbleRectInView(UIView *hostView) {
    if (!hostView) return CGRectNull;
    CGFloat cw = hostView.bounds.size.width;
    CGFloat ch = hostView.bounds.size.height;
    if (cw < 40.0 || ch < 16.0) return CGRectNull;

    __block CGRect bestRect = CGRectNull;
    __block CGFloat bestScore = -1.0;

    void (^scan)(UIView *, NSInteger) = nil;
    __block void (^weakScan)(UIView *, NSInteger) = nil;
    scan = ^(UIView *v, NSInteger depth) {
        if (!v || v.hidden || v.alpha < 0.05 || v.tag == kDAIRecallBadgeTag || depth > 5) return;
        for (UIView *sub in v.subviews) {
            if (sub.hidden || sub.alpha < 0.05 || sub.tag == kDAIRecallBadgeTag) continue;
            CGRect r = [sub convertRect:sub.bounds toView:hostView];
            CGFloat rw = r.size.width;
            CGFloat rh = r.size.height;
            NSString *clsLower = [NSStringFromClass([sub class]) lowercaseString];

            BOOL isAvatarOrMeta = ([clsLower containsString:@"avatar"] || [clsLower containsString:@"head"] ||
                                   [clsLower containsString:@"time"] || [clsLower containsString:@"date"] ||
                                   [clsLower containsString:@"name"] || [clsLower containsString:@"nick"] ||
                                   [clsLower containsString:@"badge"] || [clsLower containsString:@"status"] ||
                                   [clsLower containsString:@"check"]);
            if (!isAvatarOrMeta && rw >= 24.0 && rh >= 22.0 && rw <= cw - 52.0 && rh <= ch + 2.0) {
                CGFloat score = 0.0;
                if ([clsLower containsString:@"bubble"]) score += 100.0;
                else if ([clsLower containsString:@"text"] || [clsLower containsString:@"card"] || [clsLower containsString:@"media"] || [clsLower containsString:@"content"]) score += 45.0;
                if (sub.layer.cornerRadius >= 6.0 && sub.backgroundColor && sub.backgroundColor != [UIColor clearColor]) {
                    score += 50.0;
                }
                if ([sub isKindOfClass:[UILabel class]] || [sub isKindOfClass:[UITextView class]]) {
                    score += 30.0;
                }
                // Favor views that sit in the message horizontal band (not extreme left avatar 0..52 or extreme right avatar cw-52..cw)
                BOOL isSquareAvatarShape = (fabs(rw - rh) < 4.0 && rw <= 46.0 && (CGRectGetMinX(r) < 20.0 || CGRectGetMaxX(r) > cw - 20.0));
                if (!isSquareAvatarShape && score > 0.0) {
                    score += MIN(35.0, (rw * rh) / 400.0);
                    if (score > bestScore) {
                        bestScore = score;
                        bestRect = r;
                    }
                }
            }
            if (depth < 5 && weakScan) weakScan(sub, depth + 1);
        }
    };
    weakScan = scan;
    scan(hostView, 0);
    weakScan = nil;
    return bestRect;
}

static void DAIRUpdateBadgeForCell(UIView *cell) {
    if (!cell || gDAIRUpdatingCellBadge) return;
    if (![cell isKindOfClass:[UITableViewCell class]] && ![cell isKindOfClass:[UICollectionViewCell class]]) return;

    UIView *contentView = nil;
    if ([cell isKindOfClass:[UITableViewCell class]]) {
        contentView = ((UITableViewCell *)cell).contentView;
    } else if ([cell isKindOfClass:[UICollectionViewCell class]]) {
        contentView = ((UICollectionViewCell *)cell).contentView;
    }

    UIView *existing = [contentView viewWithTag:kDAIRecallBadgeTag] ?: [cell viewWithTag:kDAIRecallBadgeTag];

    if (![DAIConfig shared].recallGuardEnabled) {
        if (existing) existing.hidden = YES;
        return;
    }

    BOOL recalled = DAIRCellMatchesRecalledMessage(cell);
    if (!recalled) {
        if (existing) existing.hidden = YES;
        return;
    }

    UIView *hostView = contentView ?: cell;
    if (CGRectGetWidth(hostView.bounds) < 20.0 || CGRectGetHeight(hostView.bounds) < 12.0) {
        hostView = cell;
    } else if (contentView && cell.subviews.lastObject != contentView && CGAffineTransformIsIdentity(contentView.transform)) {
        hostView = cell;
    }

    CGFloat cw = hostView.bounds.size.width;
    CGFloat ch = hostView.bounds.size.height;
    if (cw < 40.0 || ch < 16.0) return;

    gDAIRUpdatingCellBadge = YES;
    UILabel *badge = [existing isKindOfClass:[UILabel class]] ? (UILabel *)existing : nil;
    if (!badge) {
        badge = [[UILabel alloc] init];
        badge.tag = kDAIRecallBadgeTag;
        badge.text = @"已防撤回";
        badge.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
        badge.textColor = [UIColor colorWithRed:0.99 green:0.78 blue:0.25 alpha:1.0];
        badge.backgroundColor = [UIColor colorWithRed:0.17 green:0.12 blue:0.05 alpha:0.92];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.userInteractionEnabled = NO;
        badge.layer.cornerRadius = 9.0;
        badge.layer.masksToBounds = YES;
        badge.layer.borderWidth = 0.9;
        badge.layer.borderColor = [UIColor colorWithRed:0.96 green:0.62 blue:0.04 alpha:0.85].CGColor;
        gDAIBadgesAttachedCount++;
    }
    if (badge.superview != hostView) {
        [badge removeFromSuperview];
        [hostView addSubview:badge];
    }
    badge.hidden = NO;

    CGFloat w = 56.0;
    CGFloat h = 18.0;
    CGRect bubbleRect = DAIRFindMessageBubbleRectInView(hostView);
    CGFloat bx = MAX(10.0, cw - w - 12.0);
    CGFloat by = MAX(3.0, ch - h - 4.0);

    if (!CGRectIsNull(bubbleRect) && bubbleRect.size.width >= 20.0 && bubbleRect.size.height >= 16.0) {
        if (cw - CGRectGetMaxX(bubbleRect) >= w + 10.0) {
            // Received message on left: place Warm Amber pill right AFTER the message bubble
            bx = CGRectGetMaxX(bubbleRect) + 6.0;
            by = CGRectGetMaxY(bubbleRect) - h - 2.0;
        } else if (CGRectGetMinX(bubbleRect) >= w + 10.0) {
            // Sent message on right: place Warm Amber pill right to the left of the bubble
            bx = CGRectGetMinX(bubbleRect) - w - 6.0;
            by = CGRectGetMaxY(bubbleRect) - h - 2.0;
        } else {
            bx = MIN(cw - w - 8.0, CGRectGetMaxX(bubbleRect) - w);
            by = CGRectGetMaxY(bubbleRect) - h;
        }
    }

    bx = MAX(6.0, MIN(bx, MAX(6.0, cw - w - 6.0)));
    by = MAX(2.0, MIN(by, MAX(2.0, ch - h - 2.0)));

    CGRect targetFrame = CGRectMake(floor(bx), floor(by), w, h);
    if (fabs(badge.frame.origin.x - targetFrame.origin.x) > 0.5 ||
        fabs(badge.frame.origin.y - targetFrame.origin.y) > 0.5 ||
        fabs(badge.frame.size.width - targetFrame.size.width) > 0.5 ||
        fabs(badge.frame.size.height - targetFrame.size.height) > 0.5) {
        badge.frame = targetFrame;
    }
    [hostView bringSubviewToFront:badge];
    gDAIRUpdatingCellBadge = NO;
}

static void DAIRScanVisibleChatCellsInView(UIView *view, NSInteger depth) {
    if (!view || view.hidden || depth > 14) return;
    if ([view isKindOfClass:[UITableView class]]) {
        UITableView *tv = (UITableView *)view;
        for (UITableViewCell *cell in tv.visibleCells) {
            NSString *cn = NSStringFromClass([cell class]);
            if ([cn hasPrefix:@"AWEIM"] || [cn hasPrefix:@"IESIM"] || [cn containsString:@"Message"]) {
                DAIRUpdateBadgeForCell(cell);
            }
        }
        return;
    }
    if ([view isKindOfClass:[UICollectionView class]]) {
        UICollectionView *cv = (UICollectionView *)view;
        for (UICollectionViewCell *cell in cv.visibleCells) {
            NSString *cn = NSStringFromClass([cell class]);
            if ([cn hasPrefix:@"AWEIM"] || [cn hasPrefix:@"IESIM"] || [cn containsString:@"Message"]) {
                DAIRUpdateBadgeForCell(cell);
            }
        }
        return;
    }
    for (UIView *sub in view.subviews) {
        DAIRScanVisibleChatCellsInView(sub, depth + 1);
    }
}

static void DAIRRefreshVisibleChatBadgesNow(void) {
    if (![DAIConfig shared].recallGuardEnabled || !DAIRHasAnyRecalledRecords()) return;
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    if (!win) return;
    DAIRScanVisibleChatCellsInView(win, 0);
}

static void DAIRScheduleVisibleChatBadgeRefresh(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAIRRefreshVisibleChatBadgesNow();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DAIRRefreshVisibleChatBadgesNow();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DAIRRefreshVisibleChatBadgesNow();
        });
    });
}

#pragma mark - Amber Recall Archive ViewController (SQLite + Local Search)

@interface DAIRecallArchiveViewController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, copy) NSString *searchKeyword;
@property (nonatomic, assign) NSUInteger totalStoredCount;
@property (nonatomic, assign) NSUInteger searchGeneration;
@end

@implementation DAIRecallArchiveViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"私信撤回档案馆";
    self.items = [NSMutableArray array];
    self.searchKeyword = @"";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(clearAll)];

    UISearchBar *sb = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52.0)];
    sb.delegate = self;
    sb.placeholder = @"搜索撤回内容、发送者或时间…";
    sb.searchBarStyle = UISearchBarStyleMinimal;
    sb.tintColor = [DAITheme amberAccent];
    if (@available(iOS 13.0, *)) {
        sb.searchTextField.textColor = [DAITheme primaryText];
        sb.searchTextField.backgroundColor = [DAITheme cardBg];
        sb.searchTextField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索撤回内容、发送者或时间…"
                                                                                   attributes:@{NSForegroundColorAttributeName: [DAITheme secondaryText]}];
    }
    self.searchBar = sb;
    self.tableView.tableHeaderView = sb;

    [[DAIRecallStore shared] migrateFromLegacyDefaultsIfNeeded];
    [self reloadRecords];
}

- (void)reloadRecords {
    NSUInteger gen = ++self.searchGeneration;
    NSString *kw = [self.searchKeyword copy] ?: @"";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary *> *rows = [[DAIRecallStore shared] searchRecordsWithKeyword:kw limit:300];
        NSUInteger total = [[DAIRecallStore shared] totalCount];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!weakSelf || weakSelf.searchGeneration != gen) return;
            weakSelf.items = [rows mutableCopy];
            weakSelf.totalStoredCount = total;
            [weakSelf.tableView reloadData];
        });
    });
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.searchKeyword = searchText ?: @"";
    [self reloadRecords];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)clearAll {
    if (self.totalStoredCount == 0 && self.items.count == 0) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"清空撤回记录" message:@"确定清空所有已归档的被撤回私信记录（含本地 SQLite 归档）？" preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"确认清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[DAIRecallStore shared] clearAll];
        DAIRInitStateOnce();
        dispatch_sync(gDAIRecallStateQueue, ^{
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIRecallArchiveKey];
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIRecallContentCacheKey];
            [gDAIRecalledKeySet removeAllObjects];
            [gDAIRecalledSummaryTexts removeAllObjects];
            [gDAIToastedKeySet removeAllObjects];
        });
        [self reloadRecords];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.searchKeyword.length > 0) {
        return [NSString stringWithFormat:@"搜索命中 %lu / 共 %lu 条（点按复制原文，左滑可删除）",
                (unsigned long)self.items.count, (unsigned long)self.totalStoredCount];
    }
    return self.items.count > 0
        ? [NSString stringWithFormat:@"本地 SQLite 已归档 %lu 条（点按复制原文，左滑可删除）", (unsigned long)self.totalStoredCount]
        : @"暂无拦截记录";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"使用本地 SQLite WAL 数据库持久化归档（最多保留 2000 条，受缓存清理白名单保护），纯本地存储，绝不上传任何数据。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, self.items.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor = [DAITheme cardBg];
    if (self.items.count == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = self.searchKeyword.length > 0 ? @"没有匹配的撤回记录" : @"还没有拦截到对方撤回的私信";
        cell.textLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.text = self.searchKeyword.length > 0
            ? @"可尝试缩短关键词，或清空搜索框查看全部本地归档"
            : @"开启私信防撤回后，对方撤回的新消息会自动保留在聊天框并同步归档到本地 SQLite";
        cell.detailTextLabel.textColor = [DAITheme secondaryText];
        cell.detailTextLabel.numberOfLines = 0;
        return cell;
    }

    NSDictionary *rec = self.items[indexPath.row];
    cell.textLabel.text = rec[@"summary"] ?: @"[已撤回消息]";
    cell.textLabel.textColor = [DAITheme primaryText];
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · 发送者 %@", rec[@"time"] ?: @"", rec[@"sender"] ?: @"对方"];
    cell.detailTextLabel.textColor = [DAITheme amberLightText];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.items.count == 0) return;
    NSString *text = self.items[indexPath.row][@"summary"] ?: @"";
    [UIPasteboard generalPasteboard].string = text;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"已复制原文" message:text preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.items.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.row < self.items.count) {
        NSDictionary *rec = self.items[indexPath.row];
        int64_t rowId = [rec[@"rowId"] longLongValue];
        if (rowId > 0) {
            [[DAIRecallStore shared] deleteRecordWithRowId:rowId];
        }
        [self.items removeObjectAtIndex:indexPath.row];
        if (self.totalStoredCount > 0) self.totalStoredCount--;
        [self.tableView reloadData];
    }
}

@end

#pragma mark - Public API

/// Atomic pre-capture + ABI-verified swizzle: stores original IMP into *outOrig BEFORE publishing replacement!
static BOOL DAIRSwizzleDirect(Class startCls, SEL sel, char retCode, const char *argCodes, IMP repl, IMP *outOrig, Class *outOwner) {
    if (!startCls || !sel || !repl || !outOrig) return NO;
    Class owner = DAIROwnerClassForSelector(startCls, sel);
    if (outOwner) *outOwner = owner;
    Method m = class_getInstanceMethod(owner, sel);
    if (!m) return NO;
    // Capture current IMP into static slot FIRST before DAISafeSwizzle publishes replacement!
    IMP prev = method_getImplementation(m);
    if (!prev || prev == repl) return NO;
    *outOrig = prev;
    IMP actual = DAISafeSwizzle(owner, sel, NO, retCode, argCodes, repl);
    if (!actual) {
        *outOrig = NULL;
        return NO;
    }
    *outOrig = actual;
    return YES;
}

@implementation DAIRecallGuard

+ (void)installIfEnabled {
    if (![DAIConfig shared].recallGuardEnabled) return;
    if (gDAIRecallInstalled) return;
    gDAIRecallInstalled = YES;
    gDAIRecallHookLogs = [NSMutableArray array];
    DAIRInitStateOnce();

    // 1. TIMXOMessage exact verified hooks (40.6.0, lock-free direct static IMPs)
    Class timxCls = NSClassFromString(@"TIMXOMessage");
    if (timxCls) {
        Class o = nil;
        SEL sSetContent = NSSelectorFromString(@"setContent:");
        BOOL ok1 = DAIRSwizzleDirect(timxCls, sSetContent, 'v', "@", (IMP)DAI_Hook_TIMX_SetContent, &gOrig_TIMX_SetContent, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"setContent:", ok1, DAIRMethodTypeDesc(timxCls, sSetContent));

        SEL sContent = NSSelectorFromString(@"content");
        BOOL ok2 = DAIRSwizzleDirect(timxCls, sContent, '@', "", (IMP)DAI_Hook_TIMX_Content, &gOrig_TIMX_Content, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"content", ok2, DAIRMethodTypeDesc(timxCls, sContent));

        SEL sSetRecalled = NSSelectorFromString(@"setRecalled:");
        BOOL ok3 = DAIRSwizzleDirect(timxCls, sSetRecalled, 'v', "B", (IMP)DAI_Hook_TIMX_SetRecalled, &gOrig_TIMX_SetRecalled, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"setRecalled:", ok3, DAIRMethodTypeDesc(timxCls, sSetRecalled));

        SEL sRecalled = NSSelectorFromString(@"recalled");
        BOOL ok4 = DAIRSwizzleDirect(timxCls, sRecalled, 'B', "", (IMP)DAI_Hook_TIMX_Recalled, &gOrig_TIMX_Recalled, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"recalled", ok4, DAIRMethodTypeDesc(timxCls, sRecalled));

        SEL sApp1 = NSSelectorFromString(@"applyAttributesFromModel:");
        BOOL ok5 = DAIRSwizzleDirect(timxCls, sApp1, 'v', "@", (IMP)DAI_Hook_TIMX_ApplyAttr1, &gOrig_TIMX_ApplyAttr1, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"applyAttributesFromModel:", ok5, DAIRMethodTypeDesc(timxCls, sApp1));

        SEL sApp2 = NSSelectorFromString(@"applyAttributesFromModelV2:");
        BOOL ok6 = DAIRSwizzleDirect(timxCls, sApp2, 'v', "@", (IMP)DAI_Hook_TIMX_ApplyAttr2, &gOrig_TIMX_ApplyAttr2, &o);
        DAIRLogHook(NSStringFromClass(o ?: timxCls), @"applyAttributesFromModelV2:", ok6, DAIRMethodTypeDesc(timxCls, sApp2));
    } else {
        DAIRLogHook(@"TIMXOMessage", @"(class)", NO, @"未找到该类");
    }

    // 2. AWEIMMessageViewModel observation
    Class vmCls = NSClassFromString(@"AWEIMMessageViewModel");
    if (vmCls) {
        Class o = nil;
        SEL sSetup = NSSelectorFromString(@"setupWithMessage:");
        BOOL ok = DAIRSwizzleDirect(vmCls, sSetup, 'v', "@", (IMP)DAI_Hook_IMViewModel_SetupWithMessage, &gOrig_IMVM_SetupMsg, &o);
        DAIRLogHook(NSStringFromClass(o ?: vmCls), @"setupWithMessage:", ok, DAIRMethodTypeDesc(vmCls, sSetup));
    }

    // 3. In-chat Warm Amber badge hooks (UITableView + UICollectionView + IM Cell layoutSubviews + viewDidAppear)
    NSMutableSet<NSString *> *hookedPairs = [NSMutableSet set];

    void (^hookWillDisplayTable)(Class) = ^(Class cls) {
        if (!cls) return;
        SEL sel = @selector(tableView:willDisplayCell:forRowAtIndexPath:);
        Class owner = DAIROwnerClassForSelector(cls, sel);
        NSString *pairKey = [NSString stringWithFormat:@"%@|tvDisp", NSStringFromClass(owner)];
        if ([hookedPairs containsObject:pairKey]) return;
        Method m = class_getInstanceMethod(owner, sel);
        if (!m) return;
        __block IMP capturedOrig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^(id selfObj, UITableView *tv, UITableViewCell *cell, NSIndexPath *ip) {
            if (capturedOrig) ((void (*)(id, SEL, id, id, id))capturedOrig)(selfObj, sel, tv, cell, ip);
            DAIRUpdateBadgeForCell(cell);
        });
        IMP actual = DAISafeSwizzle(owner, sel, NO, 'v', "@@@", repl);
        if (actual) {
            capturedOrig = actual;
            [hookedPairs addObject:pairKey];
            DAIRLogHook(NSStringFromClass(owner), @"tableView:willDisplayCell:forRowAtIndexPath:", YES, DAIRMethodTypeDesc(owner, sel));
        } else {
            imp_removeBlock(repl);
        }
    };

    void (^hookWillDisplayCollection)(Class) = ^(Class cls) {
        if (!cls) return;
        SEL sel = @selector(collectionView:willDisplayCell:forItemAtIndexPath:);
        Class owner = DAIROwnerClassForSelector(cls, sel);
        NSString *pairKey = [NSString stringWithFormat:@"%@|cvDisp", NSStringFromClass(owner)];
        if ([hookedPairs containsObject:pairKey]) return;
        Method m = class_getInstanceMethod(owner, sel);
        if (!m) return;
        __block IMP capturedOrig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^(id selfObj, UICollectionView *cv, UICollectionViewCell *cell, NSIndexPath *ip) {
            if (capturedOrig) ((void (*)(id, SEL, id, id, id))capturedOrig)(selfObj, sel, cv, cell, ip);
            DAIRUpdateBadgeForCell(cell);
        });
        IMP actual = DAISafeSwizzle(owner, sel, NO, 'v', "@@@", repl);
        if (actual) {
            capturedOrig = actual;
            [hookedPairs addObject:pairKey];
            DAIRLogHook(NSStringFromClass(owner), @"collectionView:willDisplayCell:forItemAtIndexPath:", YES, DAIRMethodTypeDesc(owner, sel));
        } else {
            imp_removeBlock(repl);
        }
    };

    void (^hookViewDidAppear)(Class) = ^(Class cls) {
        if (!cls) return;
        SEL sel = @selector(viewDidAppear:);
        Class owner = DAIROwnerClassForSelector(cls, sel);
        NSString *pairKey = [NSString stringWithFormat:@"%@|vda", NSStringFromClass(owner)];
        if ([hookedPairs containsObject:pairKey]) return;
        Method m = class_getInstanceMethod(owner, sel);
        if (!m) return;
        __block IMP capturedOrig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^(id selfObj, BOOL animated) {
            if (capturedOrig) ((void (*)(id, SEL, BOOL))capturedOrig)(selfObj, sel, animated);
            DAIRScheduleVisibleChatBadgeRefresh();
        });
        IMP actual = DAISafeSwizzle(owner, sel, NO, 'v', "B", repl);
        if (actual) {
            capturedOrig = actual;
            [hookedPairs addObject:pairKey];
            DAIRLogHook(NSStringFromClass(owner), @"viewDidAppear:", YES, DAIRMethodTypeDesc(owner, sel));
        } else {
            imp_removeBlock(repl);
        }
    };

    void (^hookCellLayout)(Class) = ^(Class cls) {
        if (!cls) return;
        SEL sel = @selector(layoutSubviews);
        Class owner = DAIROwnerClassForSelector(cls, sel);
        NSString *ownerName = NSStringFromClass(owner);
        if (![ownerName hasPrefix:@"AWEIM"] && ![ownerName hasPrefix:@"IESIM"]) return;
        NSString *pairKey = [NSString stringWithFormat:@"%@|layout", ownerName];
        if ([hookedPairs containsObject:pairKey]) return;
        Method m = class_getInstanceMethod(owner, sel);
        if (!m) return;
        __block IMP capturedOrig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^(id selfObj) {
            if (capturedOrig) ((void (*)(id, SEL))capturedOrig)(selfObj, sel);
            DAIRUpdateBadgeForCell((UIView *)selfObj);
        });
        IMP actual = DAISafeSwizzle(owner, sel, NO, 'v', "", repl);
        if (actual) {
            capturedOrig = actual;
            [hookedPairs addObject:pairKey];
            DAIRLogHook(ownerName, @"layoutSubviews", YES, DAIRMethodTypeDesc(owner, sel));
        } else {
            imp_removeBlock(repl);
        }
    };

    NSArray<NSString *> *listVCNames = @[
        @"AWEIMMessageListViewController",
        @"IESIMMessageListViewController",
        @"AWEIMMessageBaseViewController",
        @"AWEIMChatViewController",
        @"AWEIMMessageListComponent",
        @"AWEIMMessageListCollectionViewComponent"
    ];
    for (NSString *vcName in listVCNames) {
        Class c = NSClassFromString(vcName);
        if (!c) continue;
        hookWillDisplayTable(c);
        hookWillDisplayCollection(c);
        hookViewDidAppear(c);
    }

    NSArray<NSString *> *cellBaseNames = @[
        @"AWEIMMessageBaseTableViewCell",
        @"AWEIMMessageBaseCollectionViewCell",
        @"AWEIMReusableCommonCell",
        @"AWEIMBaseMessageTableViewCell",
        @"AWEIMMessageTableViewCell",
        @"AWEIMMessageCollectionViewCell",
        @"AWEIMUserMessageTableViewCell",
        @"AWEIMTextMessageTableViewCell",
        @"IESIMMessageBaseTableViewCell",
        @"IESIMMessageBaseCollectionViewCell"
    ];
    NSUInteger knownCellHookCount = 0;
    for (NSString *cn in cellBaseNames) {
        Class c = NSClassFromString(cn);
        if (c) {
            NSUInteger prev = hookedPairs.count;
            hookCellLayout(c);
            if (hookedPairs.count > prev) knownCellHookCount++;
        }
    }

    // Only run fallback runtime scan off-main-thread if known cell base classes missed completely!
    if (knownCellHookCount == 0) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            unsigned int totalClasses = 0;
            Class *allClasses = objc_copyClassList(&totalClasses);
            NSMutableArray<NSString *> *extraNames = [NSMutableArray array];
            Class tvCellCls = [UITableViewCell class];
            Class cvCellCls = [UICollectionViewCell class];
            if (allClasses) {
                for (unsigned int i = 0; i < totalClasses && extraNames.count < 12; i++) {
                    Class c = allClasses[i];
                    const char *rawName = class_getName(c);
                    if (!rawName) continue;
                    if (strncmp(rawName, "AWEIM", 5) != 0 && strncmp(rawName, "IESIM", 5) != 0) continue;
                    if (!strstr(rawName, "Cell")) continue;
                    if (!strstr(rawName, "Message") && !strstr(rawName, "ReusableCommon")) continue;
                    Class sup = class_getSuperclass(c);
                    BOOL isCellSubclass = NO;
                    while (sup) {
                        if (sup == tvCellCls || sup == cvCellCls) {
                            isCellSubclass = YES;
                            break;
                        }
                        sup = class_getSuperclass(sup);
                    }
                    if (isCellSubclass) [extraNames addObject:[NSString stringWithUTF8String:rawName]];
                }
                free(allClasses);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                NSUInteger extraHooked = 0;
                for (NSString *cn in extraNames) {
                    if (extraHooked >= 6) break;
                    Class c = NSClassFromString(cn);
                    if (!c) continue;
                    NSUInteger prevCnt = hookedPairs.count;
                    hookCellLayout(c);
                    if (hookedPairs.count > prevCnt) extraHooked++;
                }
            });
        });
    }
}

+ (NSUInteger)archivedRecallCount {
    [[DAIRecallStore shared] migrateFromLegacyDefaultsIfNeeded];
    return [[DAIRecallStore shared] totalCount];
}

+ (void)presentRecallArchiveFromViewController:(UIViewController *)vc {
    if (!vc) return;
    DAIRecallArchiveViewController *archVC = [[DAIRecallArchiveViewController alloc] init];
    if (vc.navigationController) {
        [vc.navigationController pushViewController:archVC animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:archVC];
        [vc presentViewController:nav animated:YES completion:nil];
    }
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.recallGuardEnabled) return @"未开启";
    NSUInteger cnt = [self archivedRecallCount];
    return cnt > 0
        ? [NSString stringWithFormat:@"已开启 · 已归档 %lu 条撤回私信", (unsigned long)cnt]
        : @"已开启 · 实时守护私信防撤回";
}

+ (NSString *)hookDiagnosticReport {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 私信防撤回挂载自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"当前状态：%@\n", [self summaryTextForCurrentConfig]];
    [out appendFormat:@"角标贴附统计：已贴附 %lu 次 · 最近消息Cell=%@ · ID提取=%@\n",
     (unsigned long)gDAIBadgesAttachedCount,
     gDAILastSeenCellClass ?: @"未进入聊天页",
     gDAILastCellHadIDs ? @"命中" : @"兜底文本匹配"];
    [out appendFormat:@"已检测 Hook 节点：%lu 项\n\n", (unsigned long)gDAIRecallHookLogs.count];
    for (NSString *line in gDAIRecallHookLogs) {
        [out appendFormat:@"%@\n", line];
    }
    [out appendString:@"\n说明：✅ 表示当前抖音运行时签名完全匹配；本模块严格原样透传所有正常消息，绝不干扰私信收发。"];
    return out;
}

@end
