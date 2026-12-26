#import "DAIVideoExtractor.h"
#import "DAIConfig.h"
#import <objc/runtime.h>
#import <string.h>

@implementation DAIVideoContext

- (NSString *)formattedMetadataPrompt {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (self.authorName.length > 0) {
        if (self.authorID.length > 0) {
            [lines addObject:[NSString stringWithFormat:@"作者：%@（抖音号：%@）", self.authorName, self.authorID]];
        } else {
            [lines addObject:[NSString stringWithFormat:@"作者：%@", self.authorName]];
        }
    }
    if (self.formattedCreateTime.length > 0) {
        [lines addObject:[NSString stringWithFormat:@"发布时间：%@", self.formattedCreateTime]];
    }
    if (self.durationSeconds > 0) {
        [lines addObject:[NSString stringWithFormat:@"视频时长：%ld 秒", (long)self.durationSeconds]];
    }
    if (self.adTagSummary.length > 0 && (self.isSponsoredAd || self.hasCommerceAnchor)) {
        [lines addObject:[NSString stringWithFormat:@"商业属性：%@", self.adTagSummary]];
    }
    if (self.descText.length > 0) {
        [lines addObject:[NSString stringWithFormat:@"视频文案：%@", self.descText]];
    }
    if (lines.count == 0) {
        [lines addObject:@"（未能直接读取到文字文案，请主要结合附带的画面截图或视频流进行理解）"];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@end

@implementation DAIVideoExtractor

+ (nullable UIWindow *)activeKeyWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (scene.activationState == UISceneActivationStateForegroundActive &&
                [scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                for (UIWindow *w in ws.windows) {
                    if (w.isKeyWindow && !w.hidden) {
                        return w;
                    }
                }
                for (UIWindow *w in ws.windows) {
                    if (!w.hidden && w.windowLevel == UIWindowLevelNormal) {
                        return w;
                    }
                }
            }
        }
    }
    UIWindow *fallback = [UIApplication sharedApplication].keyWindow;
    return fallback ?: [UIApplication sharedApplication].windows.firstObject;
}

+ (nullable UIViewController *)topMostViewController {
    UIWindow *window = [self activeKeyWindow];
    UIViewController *vc = window.rootViewController;
    int depth = 0;
    while (vc && depth++ < 16) {
        if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
            vc = vc.presentedViewController;
        } else if ([vc isKindOfClass:[UINavigationController class]]) {
            UIViewController *top = ((UINavigationController *)vc).topViewController;
            if (top) vc = top; else break;
        } else if ([vc isKindOfClass:[UITabBarController class]]) {
            UIViewController *sel = ((UITabBarController *)vc).selectedViewController;
            if (sel) vc = sel; else break;
        } else {
            break;
        }
    }
    return vc;
}

static id DAISafeValueForKey(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    SEL sel = NSSelectorFromString(key);
    if (![obj respondsToSelector:sel]) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *DAISafeStringForKeys(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        id val = DAISafeValueForKey(obj, k);
        if ([val isKindOfClass:[NSString class]] && ((NSString *)val).length > 0) {
            return (NSString *)val;
        }
    }
    return nil;
}

static long long DAISafeLongLongForKeys(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        id val = DAISafeValueForKey(obj, k);
        if ([val respondsToSelector:@selector(longLongValue)]) {
            long long v = [val longLongValue];
            if (v > 0) return v;
        }
    }
    return 0;
}

static BOOL DAISafeBoolForKeys(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        id val = DAISafeValueForKey(obj, k);
        if ([val respondsToSelector:@selector(boolValue)] && [val boolValue]) {
            return YES;
        }
    }
    return NO;
}

static BOOL DAILooksLikeAwemeModel(id obj) {
    if (!obj) return NO;
    NSString *cls = NSStringFromClass([obj class]);
    if ([cls containsString:@"AwemeModel"] || [cls containsString:@"FeedItem"]) {
        return YES;
    }
    BOOL hasDesc = [obj respondsToSelector:NSSelectorFromString(@"descriptionString")] ||
                   [obj respondsToSelector:NSSelectorFromString(@"desc")] ||
                   [obj respondsToSelector:NSSelectorFromString(@"itemTitle")];
    BOOL hasVideo = [obj respondsToSelector:NSSelectorFromString(@"video")] ||
                    [obj respondsToSelector:NSSelectorFromString(@"awemeID")] ||
                    [obj respondsToSelector:NSSelectorFromString(@"itemID")];
    return hasDesc && hasVideo;
}

static id DAIExtractAwemeModelFromObject(id obj, int depth) {
    if (!obj || depth > 4) return nil;
    if (DAILooksLikeAwemeModel(obj)) return obj;

    NSArray<NSString *> *modelKeys = @[
        @"currentAwemeModel", @"awemeModel", @"currentPlayModel", @"currentAweme",
        @"currPlaybackModel", @"currentModel", @"model", @"aweme", @"itemModel", @"feedItem"
    ];
    for (NSString *k in modelKeys) {
        id candidate = DAISafeValueForKey(obj, k);
        if (candidate && DAILooksLikeAwemeModel(candidate)) {
            return candidate;
        }
    }

    NSArray<NSString *> *subControllerKeys = @[
        @"currentCell", @"currentFeedCell", @"currentPlayVideoViewController",
        @"playVideoViewController", @"interactionController", @"currentViewController",
        @"selectedViewController", @"topViewController", @"viewModel", @"panelViewModel",
        @"longPressPanelViewModel", @"panelContext", @"shareContext", @"awemeContext",
        @"feedViewModel", @"itemContext", @"context"
    ];
    for (NSString *k in subControllerKeys) {
        id sub = DAISafeValueForKey(obj, k);
        if (sub && sub != obj) {
            id found = DAIExtractAwemeModelFromObject(sub, depth + 1);
            if (found) return found;
        }
    }
    return nil;
}

static BOOL DAIViewIntersectsScreenCenter(UIView *view, UIWindow *window) {
    if (!view || view.hidden || view.alpha < 0.05 || !view.window) return NO;
    CGRect frameInWin = [view convertRect:view.bounds toView:window];
    CGPoint center = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds));
    return CGRectContainsPoint(frameInWin, center) && frameInWin.size.width > 120 && frameInWin.size.height > 120;
}

static void DAICollectVisibleControllers(UIViewController *vc, UIWindow *window, NSMutableArray<UIViewController *> *outList) {
    if (!vc) return;
    if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
        DAICollectVisibleControllers(vc.presentedViewController, window, outList);
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        DAICollectVisibleControllers(((UITabBarController *)vc).selectedViewController, window, outList);
    } else if ([vc isKindOfClass:[UINavigationController class]]) {
        DAICollectVisibleControllers(((UINavigationController *)vc).topViewController, window, outList);
    }
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded && DAIViewIntersectsScreenCenter(child.view, window)) {
            DAICollectVisibleControllers(child, window, outList);
        }
    }
    if (vc.isViewLoaded && DAIViewIntersectsScreenCenter(vc.view, window)) {
        [outList addObject:vc];
    }
}

static NSString *DAIExtractURLFromURLModel(id urlModel) {
    if (!urlModel) return nil;
    if ([urlModel isKindOfClass:[NSString class]]) {
        return [(NSString *)urlModel hasPrefix:@"http"] ? urlModel : nil;
    }
    NSArray<NSString *> *listKeys = @[@"originURLList", @"URLList", @"urlList", @"playerURLList"];
    for (NSString *k in listKeys) {
        id list = DAISafeValueForKey(urlModel, k);
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return nil;
}

+ (nullable id)currentVisibleAwemeModel {
    UIWindow *window = [self activeKeyWindow];
    if (!window || !window.rootViewController) return nil;
    NSMutableArray<UIViewController *> *visibleVCs = [NSMutableArray array];
    DAICollectVisibleControllers(window.rootViewController, window, visibleVCs);
    for (UIViewController *vc in visibleVCs) {
        NSString *className = NSStringFromClass([vc class]);
        BOOL isLongPressPanel = [className isEqualToString:@"AWELongPressPanelViewController"] ||
                                [className isEqualToString:@"AWELongPressPanelTableViewController"];
        // Prefer the model owned by the currently presented long-press panel before feed fallback.
        if (isLongPressPanel) {
            id panelModel = DAIExtractAwemeModelFromObject(vc, 0);
            if (panelModel) return panelModel;
        }
        id m = DAIExtractAwemeModelFromObject(vc, 0);
        if (m) return m;
    }
    return nil;
}

+ (nullable NSData *)captureWindowJPEGExcludingViews:(nullable NSArray<UIView *> *)excludedViews {
    UIWindow *window = [self activeKeyWindow];
    if (!window) return nil;

    NSMutableArray<NSNumber *> *savedHidden = [NSMutableArray array];
    for (UIView *v in excludedViews) {
        [savedHidden addObject:@(v.hidden)];
        v.hidden = YES;
    }

    CGSize winSize = window.bounds.size;
    CGFloat maxWidth = 960.0;
    CGFloat scale = (winSize.width > 0) ? MIN(1.0, maxWidth / winSize.width) : 1.0;
    CGSize targetSize = CGSizeMake(floor(winSize.width * scale), floor(winSize.height * scale));

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:targetSize format:fmt];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        [window drawViewHierarchyInRect:CGRectMake(0, 0, targetSize.width, targetSize.height) afterScreenUpdates:NO];
    }];

    for (NSUInteger i = 0; i < excludedViews.count; i++) {
        excludedViews[i].hidden = [savedHidden[i] boolValue];
    }

    return image ? UIImageJPEGRepresentation(image, 0.72) : nil;
}

+ (void)populateContext:(DAIVideoContext *)ctx fromAwemeModel:(id)foundModel {
    if (!foundModel) return;
    ctx.rawAwemeModel = foundModel;
    ctx.awemeID = DAISafeStringForKeys(foundModel, @[@"itemID", @"awemeID", @"awemeId"]);
    ctx.descText = DAISafeStringForKeys(foundModel, @[@"descriptionString", @"desc", @"itemTitle", @"caption"]);

    // Exact publish timestamp
    long long ct = DAISafeLongLongForKeys(foundModel, @[@"createTime", @"create_time", @"publishTime"]);
    if (ct > 100000000000LL) ct /= 1000LL; // handle ms
    if (ct > 1400000000LL) {
        ctx.createTimeEpoch = ct;
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        ctx.formattedCreateTime = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ct]];
    }

    // Ad / Dou+ / Commerce anchor detection
    BOOL isAd = DAISafeBoolForKeys(foundModel, @[@"isAds", @"isAd", @"isAdVideo", @"isDouPlus", @"isTop", @"withPromotionalMusic"]);
    id rawAd = DAISafeValueForKey(foundModel, @"adModel") ?: DAISafeValueForKey(foundModel, @"awemeRawAd") ?: DAISafeValueForKey(foundModel, @"rawAdData");
    if (rawAd) isAd = YES;
    long long adType = DAISafeLongLongForKeys(foundModel, @[@"adLinkType", @"adAwemeSource", @"starAtlasOrderId"]);
    if (adType > 0) isAd = YES;
    ctx.isSponsoredAd = isAd;

    BOOL hasCommerce = NO;
    id anchor = DAISafeValueForKey(foundModel, @"anchorInfo") ?: DAISafeValueForKey(foundModel, @"commonAnchor") ?: DAISafeValueForKey(foundModel, @"commerceInfo");
    if (anchor) hasCommerce = YES;
    id anchors = DAISafeValueForKey(foundModel, @"anchors");
    if ([anchors isKindOfClass:[NSArray class]] && ((NSArray *)anchors).count > 0) hasCommerce = YES;
    if (DAISafeBoolForKeys(foundModel, @[@"withGoods", @"hasGoods", @"isCommerce"])) hasCommerce = YES;
    ctx.hasCommerceAnchor = hasCommerce;

    if (isAd && hasCommerce) {
        ctx.adTagSummary = @"投流广告+带货挂载";
    } else if (isAd) {
        ctx.adTagSummary = @"投流/商业广告";
    } else if (hasCommerce) {
        ctx.adTagSummary = @"软广/组件挂载";
    } else {
        ctx.adTagSummary = @"自然流量";
    }

    id author = DAISafeValueForKey(foundModel, @"author");
    if (author) {
        ctx.authorName = DAISafeStringForKeys(author, @[@"nickname", @"nickName", @"displayName"]);
        ctx.authorID = DAISafeStringForKeys(author, @[@"uniqueID", @"shortID", @"userID"]);
    }

    long long d = DAISafeLongLongForKeys(foundModel, @[@"duration"]);
    if (d > 0) {
        ctx.durationSeconds = (NSInteger)((d > 1000) ? (d / 1000) : d);
    }

    id video = DAISafeValueForKey(foundModel, @"video");
    if (video) {
        if (ctx.durationSeconds <= 0) {
            long long vd = DAISafeLongLongForKeys(video, @[@"duration"]);
            if (vd > 0) ctx.durationSeconds = (NSInteger)((vd > 1000) ? (vd / 1000) : vd);
        }
        ctx.videoWidth  = (NSInteger)DAISafeLongLongForKeys(video, @[@"width"]);
        ctx.videoHeight = (NSInteger)DAISafeLongLongForKeys(video, @[@"height"]);

        // Bitrate & Codec
        id bitRates = DAISafeValueForKey(video, @"bitRate") ?: DAISafeValueForKey(video, @"bitRateModels");
        id firstBitrate = ([bitRates isKindOfClass:[NSArray class]]) ? ((NSArray *)bitRates).firstObject : nil;
        if (firstBitrate) {
            ctx.bitrateBps = DAISafeLongLongForKeys(firstBitrate, @[@"bitRate", @"bitrate"]);
            BOOL isByteVC1 = DAISafeBoolForKeys(firstBitrate, @[@"isByteVC1", @"isH265"]);
            ctx.codecName = isByteVC1 ? @"H.265/ByteVC1" : @"H.264";
            id playAddr = DAISafeValueForKey(firstBitrate, @"playAddr");
            if (playAddr) {
                ctx.videoFileSizeBytes = DAISafeLongLongForKeys(playAddr, @[@"dataSize", @"fileSize"]);
            }
        }
        if (ctx.codecName.length == 0) {
            BOOL isH265 = DAISafeBoolForKeys(video, @[@"isByteVC1", @"isH265", @"hasByteVC1"]);
            ctx.codecName = isH265 ? @"H.265/ByteVC1" : @"H.264";
        }

        NSArray<NSString *> *urlObjKeys = @[
            @"playURL", @"h264URL", @"downloadURL", @"playAddr", @"downloadAddr", @"bitRate"
        ];
        for (NSString *uk in urlObjKeys) {
            id urlObj = DAISafeValueForKey(video, uk);
            if ([urlObj isKindOfClass:[NSArray class]]) {
                id br = ((NSArray *)urlObj).firstObject;
                id playAddr = DAISafeValueForKey(br, @"playAddr");
                NSString *u = DAIExtractURLFromURLModel(playAddr);
                if (u.length > 0) {
                    ctx.videoURLString = u;
                    if (ctx.videoFileSizeBytes <= 0) ctx.videoFileSizeBytes = DAISafeLongLongForKeys(playAddr, @[@"dataSize", @"fileSize"]);
                    break;
                }
            } else {
                NSString *u = DAIExtractURLFromURLModel(urlObj);
                if (u.length > 0) {
                    ctx.videoURLString = u;
                    if (ctx.videoFileSizeBytes <= 0) ctx.videoFileSizeBytes = DAISafeLongLongForKeys(urlObj, @[@"dataSize", @"fileSize"]);
                    break;
                }
            }
        }

        if (ctx.videoURLString.length > 0) {
            NSURL *u = [NSURL URLWithString:ctx.videoURLString];
            ctx.cdnHost = u.host;
        }
    }
}

+ (DAIVideoContext *)extractMetadataOnlyContext {
    DAIVideoContext *ctx = [[DAIVideoContext alloc] init];
    UIWindow *window = [self activeKeyWindow];
    if (!window || !window.rootViewController) return ctx;

    NSMutableArray<UIViewController *> *visibleVCs = [NSMutableArray array];
    DAICollectVisibleControllers(window.rootViewController, window, visibleVCs);

    for (UIViewController *vc in visibleVCs) {
        id m = DAIExtractAwemeModelFromObject(vc, 0);
        if (m) {
            ctx.sourceVCName = NSStringFromClass([vc class]);
            [self populateContext:ctx fromAwemeModel:m];
            break;
        }
    }
    return ctx;
}

+ (DAIVideoContext *)extractCurrentVideoContextExcludingViews:(nullable NSArray<UIView *> *)excludedViews {
    DAIVideoContext *ctx = [self extractMetadataOnlyContext];
    ctx.screenshotJPEG = [self captureWindowJPEGExcludingViews:excludedViews];
    return ctx;
}

+ (NSString *)dumpRuntimeDiagnostics {
    NSMutableString *log = [NSMutableString string];
    NSString *appVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"unknown";
    [log appendFormat:@"=== 抖音版本：%@ ===\n", appVer];

    UIWindow *window = [self activeKeyWindow];
    if (!window || !window.rootViewController) {
        [log appendString:@"未找到活跃窗口。\n"];
        return log;
    }

    NSMutableArray<UIViewController *> *visibleVCs = [NSMutableArray array];
    DAICollectVisibleControllers(window.rootViewController, window, visibleVCs);
    [log appendFormat:@"当前命中屏幕中心的控制器 (%lu 个)：\n", (unsigned long)visibleVCs.count];

    for (UIViewController *vc in visibleVCs) {
        NSString *clsName = NSStringFromClass([vc class]);
        id model = DAIExtractAwemeModelFromObject(vc, 0);
        [log appendFormat:@"- %@ (Model: %@)\n", clsName, model ? NSStringFromClass([model class]) : @"未命中"];
    }

    DAIVideoContext *ctx = [self extractCurrentVideoContextExcludingViews:nil];
    [log appendString:@"\n=== 提取结果预览 ===\n"];
    [log appendFormat:@"来源 VC: %@\n", ctx.sourceVCName ?: @"(无)"];
    [log appendFormat:@"作品 ID: %@\n", ctx.awemeID ?: @"(无)"];
    [log appendFormat:@"作者: %@ (%@)\n", ctx.authorName ?: @"(无)", ctx.authorID ?: @"-"];
    [log appendFormat:@"发布时间: %@\n", ctx.formattedCreateTime ?: @"(未知)"];
    [log appendFormat:@"商业/投流: %@\n", ctx.adTagSummary ?: @"-"];
    [log appendFormat:@"视频参数: %ldx%ld | %@ | %.2f Mbps\n", (long)ctx.videoWidth, (long)ctx.videoHeight, ctx.codecName ?: @"-", ctx.bitrateBps / 1000000.0];
    [log appendFormat:@"CDN 节点: %@\n", ctx.cdnHost ?: @"(未知)"];
    [log appendFormat:@"时长: %ld 秒\n", (long)ctx.durationSeconds];
    [log appendFormat:@"文案: %@\n", ctx.descText ?: @"(无)"];
    [log appendFormat:@"视频流 URL: %@\n", ctx.videoURLString.length > 0 ? @"已获取" : @"(未获取，将使用截图模式)"];
    [log appendFormat:@"截图大小: %.1f KB\n", ctx.screenshotJPEG.length / 1024.0];

    // Read-only IESLive / HTSLive bucketed runtime probe (for accurate live-room feature development)
    [log appendFormat:@"\n=== %@ · 当前抖音 / 41.6.0 直播间 IESLive 分组探测 ===\n", [DAIConfig pluginDisplayName]];
    unsigned int totalCls = 0;
    Class *allCls = objc_copyClassList(&totalCls);
    if (allCls) {
        NSArray<NSDictionary *> *buckets = @[
            @{@"name": @"1.送礼面板/发送", @"kws": @[@"GiftPanel", @"SendGift", @"GiftSend", @"GiftStore", @"GiftModule"], @"max": @10},
            @{@"name": @"2.钱包/钻石余额", @"kws": @[@"Wallet", @"Diamond"], @"max": @8},
            @{@"name": @"3.消息分发器",    @"kws": @[@"MessageDispatcher", @"MessageCenter", @"RoomMessage"], @"max": @8},
            @{@"name": @"4.礼物/进场/等级模型", @"kws": @[@"HTSLiveGiftMessage", @"HTSLiveMemberMessage", @"HTSLivePayGrade", @"HTSLiveUser", @"GiftStruct", @"HTSLiveGiftStruct", @"HTSLiveRoomUserSeqMessage"], @"max": @10},
            @{@"name": @"5.特效/连击条",   @"kws": @[@"GiftTray", @"GiftEffect", @"GiftAnimation", @"GiftCombo"], @"max": @8},
            @{@"name": @"6.在线观众榜",    @"kws": @[@"AudienceList", @"OnlineRank", @"RankList", @"RoomTop"], @"max": @8}
        ];
        NSArray<NSString *> *methodHints = @[
            @"send", @"gift", @"diamond", @"balance", @"wallet", @"dispatch",
            @"receive", @"handle", @"message", @"rank", @"audience", @"grade",
            @"level", @"enter", @"play", @"effect", @"tray", @"combo", @"money", @"user"
        ];
        NSMutableArray<NSMutableArray<NSString *> *> *foundBuckets = [NSMutableArray array];
        for (NSUInteger b = 0; b < buckets.count; b++) [foundBuckets addObject:[NSMutableArray array]];

        for (unsigned int i = 0; i < totalCls; i++) {
            const char *nm = class_getName(allCls[i]);
            if (!nm) continue;
            if (strncmp(nm, "IESLive", 7) != 0 && strncmp(nm, "HTSLive", 7) != 0) continue;
            NSString *cn = [NSString stringWithUTF8String:nm];
            for (NSUInteger b = 0; b < buckets.count; b++) {
                NSArray<NSString *> *kws = buckets[b][@"kws"];
                BOOL hit = NO;
                for (NSString *kw in kws) {
                    if ([cn containsString:kw]) { hit = YES; break; }
                }
                if (hit) {
                    [foundBuckets[b] addObject:cn];
                    break;
                }
            }
        }
        free(allCls);

        for (NSUInteger b = 0; b < buckets.count; b++) {
            NSMutableArray<NSString *> *arr = foundBuckets[b];
            [arr sortUsingComparator:^NSComparisonResult(NSString *a, NSString *bStr) {
                if (a.length != bStr.length) return a.length < bStr.length ? NSOrderedAscending : NSOrderedDescending;
                return [a compare:bStr];
            }];
            NSUInteger cap = [buckets[b][@"max"] unsignedIntegerValue];
            [log appendFormat:@"\n[%@] 共 %lu 个（取最短前 %lu 个）:\n", buckets[b][@"name"], (unsigned long)arr.count, (unsigned long)MIN(cap, arr.count)];
            for (NSUInteger idx = 0; idx < MIN(cap, arr.count); idx++) {
                NSString *cn = arr[idx];
                Class c = NSClassFromString(cn);
                if (!c) continue;
                NSMutableArray<NSString *> *sels = [NSMutableArray array];
                unsigned int mc = 0;
                Method *ml = class_copyMethodList(c, &mc);
                for (unsigned int j = 0; j < mc && sels.count < 6; j++) {
                    NSString *sn = NSStringFromSelector(method_getName(ml[j]));
                    NSString *low = sn.lowercaseString;
                    for (NSString *mh in methodHints) {
                        if ([low containsString:mh]) {
                            const char *enc = method_getTypeEncoding(ml[j]);
                            [sels addObject:[NSString stringWithFormat:@"%@ [%s]", sn, enc ?: "?"]];
                            break;
                        }
                    }
                }
                if (ml) free(ml);
                if (sels.count > 0) {
                    [log appendFormat:@"• %@\n  %@\n", cn, [sels componentsJoinedByString:@"\n  "]];
                } else {
                    [log appendFormat:@"• %@\n", cn];
                }
            }
        }
    }

    return log;
}

@end
