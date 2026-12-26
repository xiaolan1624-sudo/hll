#import "DAITopBarCleaner.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

#pragma mark - Tab Spec Catalog

typedef struct {
    __unsafe_unretained NSString *key;
    __unsafe_unretained NSString *displayTitle;
    __unsafe_unretained NSString *subtitle;
    __unsafe_unretained NSString *symbolName;
} DAITopTabToggleSpec;

static NSArray<NSDictionary<NSString *, id> *> *DAITBCTabSpecs(void) {
    static NSArray *specs = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        specs = @[
            @{@"key": @"experience", @"title": @"移除「经验」", @"sub": @"经验 / 种草图文频道", @"icon": @"sparkles.rectangle.stack.fill",
              @"titles": @[@"经验", @"种草"], @"ids": @[@"experience", @"hangout", @"homepage_hangout", @"homepage_experience"]},
            @{@"key": @"hotspot", @"title": @"移除「热点」", @"sub": @"热点 / 热榜频道", @"icon": @"flame.fill",
              @"titles": @[@"热点", @"热榜"], @"ids": @[@"hotspot", @"trending", @"homepage_hotspot", @"homepage_trending"]},
            @{@"key": @"live", @"title": @"移除「直播」", @"sub": @"顶栏直播入口", @"icon": @"video.fill",
              @"titles": @[@"直播"], @"ids": @[@"homepage_live", @"live_tab", @"tab_live", @"xlive"]},
            @{@"key": @"follow", @"title": @"移除「关注」", @"sub": @"顶栏关注页签", @"icon": @"person.2.fill",
              @"titles": @[@"关注"], @"ids": @[@"homepage_follow", @"follow"]},
            @{@"key": @"city", @"title": @"移除「同城」（含城市名）", @"sub": @"自动识别同城及定位城市名（如重庆/北京等）", @"icon": @"mappin.and.ellipse",
              @"titles": @[@"同城", @"附近"], @"ids": @[@"homepage_fresh", @"nearby", @"fresh", @"same_city", @"city"]},
            @{@"key": @"groupon", @"title": @"移除「团购」", @"sub": @"团购 / 本地生活频道", @"icon": @"tag.fill",
              @"titles": @[@"团购", @"本地"], @"ids": @[@"groupon", @"homepage_groupon", @"local_life", @"nearby_groupon"]},
            @{@"key": @"mall", @"title": @"移除「商城」", @"sub": @"抖音商城入口", @"icon": @"bag.fill",
              @"titles": @[@"商城", @"购物"], @"ids": @[@"homepage_mall", @"mall", @"shop", @"ecom_mall"]},
            @{@"key": @"friend", @"title": @"移除「朋友」", @"sub": @"顶栏朋友页签", @"icon": @"person.3.fill",
              @"titles": @[@"朋友"], @"ids": @[@"homepage_familiar", @"familiar", @"friend"]},
            @{@"key": @"featured", @"title": @"移除「精选 / 长视频」", @"sub": @"精选 / 放映厅 / 长视频", @"icon": @"play.rectangle.fill",
              @"titles": @[@"精选", @"长视频", @"放映厅"], @"ids": @[@"mediumvideo", @"homepage_mediumvideo", @"lvideo", @"pad_cinema", @"featured"]},
            @{@"key": @"playlet", @"title": @"移除「短剧」", @"sub": @"短剧 / 剧场频道", @"icon": @"film.fill",
              @"titles": @[@"短剧", @"剧场"], @"ids": @[@"playlet", @"homepage_playlet", @"series", @"theater"]},
            @{@"key": @"explore", @"title": @"移除「探索 / 发现」", @"sub": @"探索 / 社区 / 发现页签", @"icon": @"safari.fill",
              @"titles": @[@"探索", @"社区", @"发现"], @"ids": @[@"explore", @"homepage_explore", @"discover", @"community"]},
            @{@"key": @"game", @"title": @"移除「游戏 / 体育 / 学习」", @"sub": @"游戏、体育、学习、音乐等垂类频道", @"icon": @"gamecontroller.fill",
              @"titles": @[@"游戏", @"体育", @"学习", @"知识", @"音乐", @"二次元", @"美食"], @"ids": @[@"game", @"sports", @"learning", @"knowledge", @"music", @"acg"]}
        ];
    });
    return specs;
}

static NSSet<NSString *> *DAITBCKnownNonCityTitles(void) {
    static NSSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"推荐", @"关注", @"朋友", @"商城", @"团购", @"直播", @"热点", @"热榜", @"经验", @"种草",
            @"精选", @"长视频", @"放映厅", @"短剧", @"剧场", @"探索", @"社区", @"发现", @"游戏",
            @"体育", @"学习", @"知识", @"音乐", @"二次元", @"美食", @"时尚", @"汽车", @"财经",
            @"科技", @"军事", @"影视", @"健康", @"三农", @"购物", @"本地", @"消息", @"首页", @"我"
        ]];
    });
    return set;
}

static NSSet<NSString *> *DAITBCMajorChineseCities(void) {
    static NSSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"北京", @"上海", @"天津", @"重庆", @"广州", @"深圳", @"成都", @"杭州", @"武汉", @"西安",
            @"南京", @"苏州", @"郑州", @"长沙", @"沈阳", @"青岛", @"宁波", @"东莞", @"无锡", @"佛山",
            @"合肥", @"大连", @"福州", @"厦门", @"哈尔滨", @"济南", @"温州", @"南宁", @"长春", @"泉州",
            @"石家庄", @"贵阳", @"南昌", @"金华", @"常州", @"南通", @"嘉兴", @"太原", @"徐州", @"惠州",
            @"珠海", @"中山", @"台州", @"烟台", @"兰州", @"绍兴", @"海口", @"扬州", @"昆明", @"乌鲁木齐",
            @"呼和浩特", @"拉萨", @"银川", @"西宁", @"香港", @"澳门", @"台湾", @"洛阳", @"潍坊", @"保定",
            @"唐山", @"廊坊", @"沧州", @"邯郸", @"临沂", @"济宁", @"淄博", @"威海", @"芜湖", @"阜阳",
            @"赣州", @"宜昌", @"襄阳", @"岳阳", @"株洲", @"衡阳", @"绵阳", @"宜宾", @"泸州", @"德阳",
            @"南充", @"达州", @"遵义", @"柳州", @"桂林", @"三亚", @"湛江", @"茂名", @"揭阳", @"汕头",
            @"江门", @"肇庆", @"清远", @"梅州", @"湖州", @"丽水", @"衢州", @"舟山", @"盐城", @"泰州",
            @"镇江", @"连云港", @"淮安", @"宿迁", @"吉林", @"鞍山", @"大庆", @"齐齐哈尔", @"包头", @"鄂尔多斯",
            @"大同", @"咸阳", @"宝鸡", @"榆林", @"新乡", @"南阳", @"商丘", @"周口", @"驻马店", @"信阳",
            @"平顶山", @"开封", @"许昌", @"安阳", @"焦作", @"漯河", @"漳州", @"莆田", @"宁德", @"龙岩",
            @"三明", @"南平", @"九江", @"上饶", @"宜春", @"吉安", @"抚州", @"荆州", @"黄冈", @"孝感",
            @"十堰", @"黄石", @"常德", @"郴州", @"永州", @"邵阳", @"怀化", @"益阳", @"湘潭", @"娄底",
            @"眉山", @"乐山", @"自贡", @"内江", @"遂宁", @"广安", @"广元", @"攀枝花", @"曲靖", @"大理",
            @"丽江", @"红河", @"玉溪", @"毕节", @"六盘水", @"黔南", @"黔东南", @"玉林", @"百色", @"北海",
            @"河北", @"山西", @"辽宁", @"黑龙江", @"江苏", @"浙江", @"安徽", @"福建", @"江西", @"山东",
            @"河南", @"湖北", @"湖南", @"广东", @"海南", @"四川", @"贵州", @"云南", @"陕西", @"甘肃",
            @"青海", @"内蒙古", @"广西", @"西藏", @"宁夏", @"新疆"
        ]];
    });
    return set;
}

#pragma mark - Runtime State

static BOOL gTBCInstalled = NO;
static os_unfair_lock gTBCLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *gTBCHookLogs = nil;
static NSMutableSet<NSString *> *gTBCDiscoveredTabs = nil;
static NSMutableSet<NSString *> *gTBCHiddenTabs = nil;
static NSHashTable<UIView *> *gTBCTrackedTopBars = nil;
static const char kDAITBCWasHiddenKey = 0;
static const char kDAITBCOrigFrameKey = 0;
static const char kDAITBCRedDotHiddenKey = 0;

static void DAITBCInitStateOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gTBCHookLogs = [NSMutableArray array];
        gTBCDiscoveredTabs = [NSMutableSet set];
        gTBCHiddenTabs = [NSMutableSet set];
        gTBCTrackedTopBars = [NSHashTable weakObjectsHashTable];
    });
}

static void DAITBCLogHook(NSString *clsName, NSString *selName, NSString *note) {
    DAITBCInitStateOnce();
    os_unfair_lock_lock(&gTBCLock);
    [gTBCHookLogs addObject:[NSString stringWithFormat:@"✅ %@.%@ %@", clsName, selName, note ?: @""]];
    os_unfair_lock_unlock(&gTBCLock);
}

static id DAITBCKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAITBCStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return @"";
}

#pragma mark - Matching Logic (Always Protects 「推荐」)

static BOOL DAITBCIsRecommendTab(NSString *title, NSString *cid) {
    if ([title isEqualToString:@"推荐"]) return YES;
    NSString *low = cid.lowercaseString;
    if ([low isEqualToString:@"homepage_hot"] || [low isEqualToString:@"hot"] || [low isEqualToString:@"recommend"]) return YES;
    return NO;
}

static BOOL DAITBCLooksLikeChineseCityName(NSString *title) {
    if (title.length < 2 || title.length > 5) return NO;
    if ([DAITBCKnownNonCityTitles() containsObject:title]) return NO;
    if ([DAITBCMajorChineseCities() containsObject:title]) return YES;
    // Strip trailing 市/省/区/县/州/盟 and check again or match suffix
    if ([title hasSuffix:@"市"] || [title hasSuffix:@"县"] || [title hasSuffix:@"区"] || [title hasSuffix:@"州"] || [title hasSuffix:@"盟"] || [title hasSuffix:@"旗"]) {
        BOOL allCJK = YES;
        for (NSUInteger i = 0; i < title.length; i++) {
            unichar ch = [title characterAtIndex:i];
            if (ch < 0x4E00 || ch > 0x9FFF) { allCJK = NO; break; }
        }
        if (allCJK) return YES;
    }
    return NO;
}

static NSArray<NSString *> *DAITBCCustomKeywordsList(void) {
    NSString *raw = [DAIConfig shared].topBarCustomKeywords;
    if (raw.length == 0) return @[];
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",，、;； \t\n\r|/"];
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:sep];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in parts) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length > 0 && ![t isEqualToString:@"推荐"]) {
            [out addObject:t];
        }
    }
    return out;
}

static BOOL DAITBCShouldRemoveTab(NSString * _Nullable titleRaw, NSString * _Nullable channelIDRaw) {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.topBarCleanerEnabled) return NO;

    NSString *title = [titleRaw ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cid = [channelIDRaw ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (title.length == 0 && cid.length == 0) return NO;

    // Hard safety lock: NEVER remove 「推荐」!
    if (DAITBCIsRecommendTab(title, cid)) return NO;

    NSString *lowCID = cid.lowercaseString;
    for (NSDictionary *spec in DAITBCTabSpecs()) {
        NSString *key = spec[@"key"];
        if (![cfg topBarRemoveTabForKey:key]) continue;

        for (NSString *t in (NSArray<NSString *> *)spec[@"titles"]) {
            if (title.length > 0 && ([title isEqualToString:t] || (t.length >= 2 && [title containsString:t]))) {
                return YES;
            }
        }
        if (lowCID.length > 0) {
            for (NSString *idKw in (NSArray<NSString *> *)spec[@"ids"]) {
                if ([lowCID isEqualToString:idKw] || [lowCID containsString:idKw]) {
                    return YES;
                }
            }
        }
        if ([key isEqualToString:@"city"] && DAITBCLooksLikeChineseCityName(title)) {
            return YES;
        }
    }

    // Custom user keywords
    for (NSString *kw in DAITBCCustomKeywordsList()) {
        if (title.length > 0 && ([title isEqualToString:kw] || [title containsString:kw])) return YES;
        if (lowCID.length > 0 && [lowCID containsString:kw.lowercaseString]) return YES;
    }
    return NO;
}

static void DAITBCRecordTabSighting(NSString *title, NSString *cid, BOOL hidden) {
    if (title.length == 0 && cid.length == 0) return;
    DAITBCInitStateOnce();
    NSString *tag = cid.length > 0 ? [NSString stringWithFormat:@"%@(%@)", title.length > 0 ? title : @"?", cid] : title;
    os_unfair_lock_lock(&gTBCLock);
    if (gTBCDiscoveredTabs.count < 40) [gTBCDiscoveredTabs addObject:tag];
    if (hidden) {
        if (gTBCHiddenTabs.count < 40) [gTBCHiddenTabs addObject:tag];
    } else {
        [gTBCHiddenTabs removeObject:tag];
    }
    os_unfair_lock_unlock(&gTBCLock);
}

#pragma mark - Layer 1: Model / Data Array Filtering

static NSString *DAITBCExtractTabTitle(id item) {
    if ([item isKindOfClass:[NSString class]]) return DAITBCStr(item);
    for (NSString *k in @[@"title", @"tabTitle", @"channelTitle", @"name", @"tabName", @"displayName", @"normalTitle", @"selectedTitle"]) {
        NSString *s = DAITBCStr(DAITBCKVC(item, k));
        if (s.length > 0 && s.length <= 12) return s;
    }
    return @"";
}

static NSString *DAITBCExtractTabID(id item) {
    for (NSString *k in @[@"tabId", @"tabID", @"channelId", @"channelID", @"referString", @"identifier", @"typeString"]) {
        NSString *s = DAITBCStr(DAITBCKVC(item, k));
        if (s.length > 0 && s.length <= 48) return s;
    }
    return @"";
}

static BOOL DAITBCArrayLooksLikeHomeTopTabs(NSArray *arr) {
    if (![arr isKindOfClass:[NSArray class]] || arr.count < 2 || arr.count > 24) return NO;
    BOOL sawRecommendOrHome = NO;
    NSInteger validTitledCount = 0;
    for (id item in arr) {
        NSString *t = DAITBCExtractTabTitle(item);
        NSString *cid = DAITBCExtractTabID(item);
        if (t.length > 0 || cid.length > 0) validTitledCount++;
        if ([t isEqualToString:@"推荐"] || [cid.lowercaseString containsString:@"homepage_hot"]) {
            sawRecommendOrHome = YES;
        }
    }
    return (sawRecommendOrHome && validTitledCount >= 2);
}

static NSArray *DAITBCFilterHomeTabArrayIfNeeded(NSArray *arr) {
    if (![DAIConfig shared].topBarCleanerEnabled) return arr;
    if (!DAITBCArrayLooksLikeHomeTopTabs(arr)) return arr;

    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:arr.count];
    BOOL changed = NO;
    for (id item in arr) {
        NSString *t = DAITBCExtractTabTitle(item);
        NSString *cid = DAITBCExtractTabID(item);
        BOOL rm = DAITBCShouldRemoveTab(t, cid);
        DAITBCRecordTabSighting(t, cid, rm);
        if (rm) {
            changed = YES;
        } else {
            [kept addObject:item];
        }
    }
    if (!changed || kept.count == 0) return arr;
    return [arr isKindOfClass:[NSMutableArray class]] ? kept : [kept copy];
}

#pragma mark - Layer 2: Real-Time Top Bar UI Hiding + Horizontal Gap Compaction

static NSString *DAITBCFirstLabelTextInView(UIView *v, NSInteger depth) {
    if (!v || depth > 5) return @"";
    if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        NSString *t = DAITBCStr([b titleForState:UIControlStateNormal] ?: b.currentTitle ?: b.titleLabel.text);
        if (t.length > 0 && t.length <= 10) return t;
    }
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = DAITBCStr(((UILabel *)v).text);
        if (t.length > 0 && t.length <= 10) return t;
    }
    for (UIView *sub in v.subviews) {
        NSString *t = DAITBCFirstLabelTextInView(sub, depth + 1);
        if (t.length > 0) return t;
    }
    return @"";
}

static NSString *DAITBCAssociatedChannelIDForView(UIView *v) {
    if (!v) return @"";
    NSString *acc = DAITBCStr(v.accessibilityIdentifier);
    if (acc.length > 0 && ([acc containsString:@"homepage"] || [acc containsString:@"tab"] || [acc containsString:@"channel"])) {
        return acc;
    }
    for (NSString *k in @[@"tabId", @"tabID", @"channelID", @"channelId", @"model", @"tabModel", @"itemModel", @"channelModel"]) {
        id val = DAITBCKVC(v, k);
        if (!val) continue;
        if ([val isKindOfClass:[NSString class]]) return DAITBCStr(val);
        NSString *subID = DAITBCExtractTabID(val);
        if (subID.length > 0) return subID;
    }
    return @"";
}

static void DAITBCApplyRedDotHidingInView(UIView *root, BOOL hideRedDot, NSInteger depth) {
    if (!root || depth > 6) return;
    for (UIView *sub in root.subviews) {
        if (sub.tag >= 962600 && sub.tag <= 962699) continue;
        NSString *cn = NSStringFromClass([sub class]) ?: @"";
        BOOL isBadgeClass = ([cn containsString:@"RedDot"] || [cn containsString:@"Badge"] ||
                             [cn containsString:@"DotView"] || [cn containsString:@"RedPoint"] ||
                             [cn containsString:@"BubbleView"]);
        BOOL isTinyDot = NO;
        if (!isBadgeClass && sub.subviews.count == 0 && ![sub isKindOfClass:[UILabel class]] && ![sub isKindOfClass:[UIImageView class]]) {
            CGRect f = sub.frame;
            if (f.size.width >= 3.0 && f.size.width <= 14.0 && f.size.height >= 3.0 && f.size.height <= 14.0 && fabs(f.size.width - f.size.height) <= 3.0) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if (sub.backgroundColor && [sub.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                    if (a > 0.5 && r > 0.75 && g < 0.45 && b < 0.45) isTinyDot = YES;
                }
            }
        }
        if (isBadgeClass || isTinyDot) {
            if (hideRedDot) {
                sub.hidden = YES;
                sub.alpha = 0.0;
                objc_setAssociatedObject(sub, &kDAITBCRedDotHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else if ([objc_getAssociatedObject(sub, &kDAITBCRedDotHiddenKey) boolValue]) {
                sub.hidden = NO;
                sub.alpha = 1.0;
                objc_setAssociatedObject(sub, &kDAITBCRedDotHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else {
            DAITBCApplyRedDotHidingInView(sub, hideRedDot, depth + 1);
        }
    }
}

static BOOL DAITBCIsTopBarRegion(UIView *v) {
    if (!v || !v.window) return NO;
    CGRect winRect = [v convertRect:v.bounds toView:v.window];
    return (winRect.origin.y >= -10.0 && winRect.origin.y <= 145.0 &&
            winRect.size.height >= 20.0 && winRect.size.height <= 88.0 &&
            winRect.size.width >= 100.0);
}

static void DAITBCFindTabContainerAndItems(UIView *barView, UIView **outContainer, NSMutableArray<UIView *> *outItems) {
    // Look for a container (barView itself or an inner UIScrollView / contentView) holding >= 2 titled tab buttons/cells
    NSMutableArray<UIView *> *candidates = [NSMutableArray arrayWithObject:barView];
    for (UIView *sub in barView.subviews) {
        [candidates addObject:sub];
        for (UIView *sub2 in sub.subviews) {
            if ([sub2 isKindOfClass:[UIScrollView class]] || sub2.subviews.count >= 2) {
                [candidates addObject:sub2];
            }
            for (UIView *sub3 in sub2.subviews) {
                if ([sub3 isKindOfClass:[UIScrollView class]] || sub3.subviews.count >= 2) {
                    [candidates addObject:sub3];
                }
            }
        }
    }

    UIView *bestContainer = nil;
    NSArray<UIView *> *bestItems = nil;
    for (UIView *cand in candidates) {
        NSMutableArray<UIView *> *items = [NSMutableArray array];
        BOOL sawRecommend = NO;
        for (UIView *child in cand.subviews) {
            if (child.tag >= 962600 && child.tag <= 962699) continue;
            if (child.frame.size.width < 12.0 || child.frame.size.height < 14.0) continue;
            if (child.frame.size.width > 160.0) continue;
            NSString *t = DAITBCFirstLabelTextInView(child, 0);
            if (t.length == 0 || t.length > 8) continue;
            if ([t isEqualToString:@"推荐"]) sawRecommend = YES;
            [items addObject:child];
        }
        if (sawRecommend && items.count >= 2 && items.count > bestItems.count) {
            bestContainer = cand;
            bestItems = items;
        }
    }

    if (bestContainer && bestItems.count >= 2) {
        if (outContainer) *outContainer = bestContainer;
        [outItems addObjectsFromArray:bestItems];
    }
}

static BOOL gTBCInProcessLayout = NO;

static void DAITBCProcessTopBarView(UIView *barView) {
    if (gTBCInProcessLayout || !barView || !DAITBCIsTopBarRegion(barView)) return;
    gTBCInProcessLayout = YES;

    UIView *container = nil;
    NSMutableArray<UIView *> *tabViews = [NSMutableArray array];
    DAITBCFindTabContainerAndItems(barView, &container, tabViews);
    if (!container || tabViews.count < 2) { gTBCInProcessLayout = NO; return; }

    DAITBCInitStateOnce();
    os_unfair_lock_lock(&gTBCLock);
    [gTBCTrackedTopBars addObject:barView];
    os_unfair_lock_unlock(&gTBCLock);

    // Sort tabs left-to-right using saved original X if available
    [tabViews sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        NSValue *va = objc_getAssociatedObject(a, &kDAITBCOrigFrameKey);
        NSValue *vb = objc_getAssociatedObject(b, &kDAITBCOrigFrameKey);
        CGFloat xa = va ? [va CGRectValue].origin.x : a.frame.origin.x;
        CGFloat xb = vb ? [vb CGRectValue].origin.x : b.frame.origin.x;
        if (xa < xb) return NSOrderedAscending;
        if (xa > xb) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    DAIConfig *cfg = [DAIConfig shared];
    BOOL enabled = cfg.topBarCleanerEnabled;

    // Save original frames & compute original average gap before hiding anything
    CGFloat origMinX = CGFLOAT_MAX;
    CGFloat origMaxX = 0.0;
    NSMutableArray<UIView *> *visibleTabs = [NSMutableArray array];
    BOOL anyHidden = NO;

    for (UIView *tv in tabViews) {
        NSValue *savedVal = objc_getAssociatedObject(tv, &kDAITBCOrigFrameKey);
        CGRect origF = savedVal ? [savedVal CGRectValue] : tv.frame;
        if (!savedVal && tv.frame.size.width > 10.0) {
            objc_setAssociatedObject(tv, &kDAITBCOrigFrameKey, [NSValue valueWithCGRect:tv.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            origF = tv.frame;
        }
        origMinX = MIN(origMinX, origF.origin.x);
        origMaxX = MAX(origMaxX, CGRectGetMaxX(origF));

        NSString *title = DAITBCFirstLabelTextInView(tv, 0);
        NSString *cid = DAITBCAssociatedChannelIDForView(tv);
        BOOL shouldHide = enabled && DAITBCShouldRemoveTab(title, cid);
        DAITBCRecordTabSighting(title, cid, shouldHide);

        if (shouldHide) {
            anyHidden = YES;
            tv.hidden = YES;
            tv.alpha = 0.0;
            tv.userInteractionEnabled = NO;
            objc_setAssociatedObject(tv, &kDAITBCWasHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            if ([objc_getAssociatedObject(tv, &kDAITBCWasHiddenKey) boolValue]) {
                tv.hidden = NO;
                tv.alpha = 1.0;
                tv.userInteractionEnabled = YES;
                tv.frame = origF;
                objc_setAssociatedObject(tv, &kDAITBCWasHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [visibleTabs addObject:tv];
        }
    }

    // Compact visible sibling tabs horizontally so there are ZERO ugly gaps!
    if (anyHidden && visibleTabs.count >= 1) {
        CGFloat gap = 14.0;
        if (tabViews.count >= 2) {
            NSValue *v0 = objc_getAssociatedObject(tabViews[0], &kDAITBCOrigFrameKey);
            NSValue *v1 = objc_getAssociatedObject(tabViews[1], &kDAITBCOrigFrameKey);
            if (v0 && v1) {
                CGFloat g = [v1 CGRectValue].origin.x - CGRectGetMaxX([v0 CGRectValue]);
                if (g >= 0.0 && g <= 32.0) gap = g;
            }
        }
        CGFloat totalVisW = 0.0;
        for (NSUInteger i = 0; i < visibleTabs.count; i++) {
            NSValue *ov = objc_getAssociatedObject(visibleTabs[i], &kDAITBCOrigFrameKey);
            CGFloat w = ov ? [ov CGRectValue].size.width : visibleTabs[i].frame.size.width;
            totalVisW += w;
            if (i + 1 < visibleTabs.count) totalVisW += gap;
        }
        CGFloat containerW = container.bounds.size.width;
        CGFloat startX = (containerW > totalVisW + 8.0) ? floor((containerW - totalVisW) * 0.5) : MAX(4.0, origMinX);
        CGFloat curX = startX;
        for (UIView *tv in visibleTabs) {
            NSValue *ov = objc_getAssociatedObject(tv, &kDAITBCOrigFrameKey);
            CGRect f = ov ? [ov CGRectValue] : tv.frame;
            f.origin.x = curX;
            if (fabs(tv.frame.origin.x - f.origin.x) > 0.5 || fabs(tv.frame.size.width - f.size.width) > 0.5) {
                tv.frame = f;
            }
            curX += f.size.width + gap;
        }
        if ([container isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)container;
            if (sv.contentSize.width > containerW && curX + 12.0 <= containerW && fabs(sv.contentOffset.x) > 1.0) {
                sv.contentOffset = CGPointZero;
            }
        }
    }

    // Red-dot hiding inside top bar
    DAITBCApplyRedDotHidingInView(barView, (enabled && cfg.topBarHideRedDot), 0);
    gTBCInProcessLayout = NO;
}

#pragma mark - Hook Installation (Pure-C Superclass Walk · Off-Main-Thread Scan)

static BOOL DAITBCClassInheritsFromNoInit(Class cls, Class baseCls) {
    Class c = cls;
    while (c) {
        if (c == baseCls) return YES;
        c = class_getSuperclass(c);
    }
    return NO;
}

static NSMutableSet<NSString *> *gTBCHookedKeys = nil;
static NSString * const kDAITBCCachedClassesUDKey = @"dai_v102_tbc_cached_classes";

static Class _Nullable DAITBCOwnerClassForSelector(Class startCls, SEL sel) {
    Class c = startCls;
    while (c) {
        const char *raw = class_getName(c);
        if (!raw || strncmp(raw, "UI", 2) == 0 || strncmp(raw, "NS", 2) == 0) break;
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
    return nil;
}

static void DAITBCHookClassNamesOnMain(NSArray<NSString *> *classNames, NSUInteger *ioModelHooks, NSUInteger *ioUIHooks) {
    if (!gTBCHookedKeys) gTBCHookedKeys = [NSMutableSet set];
    NSArray<NSString *> *arrayGetters = @[
        @"topTabList", @"tabList", @"channelList", @"channelModels",
        @"tabModels", @"displayTabList", @"currentTabList", @"originTabList"
    ];
    Class uiViewCls = [UIView class];

    for (NSString *cn in classNames) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        BOOL isViewSub = DAITBCClassInheritsFromNoInit(cls, uiViewCls);

        // Layer 1: Model / manager array getters
        if (*ioModelHooks < 28 && !isViewSub) {
            for (NSString *gName in arrayGetters) {
                SEL sel = NSSelectorFromString(gName);
                Class owner = DAITBCOwnerClassForSelector(cls, sel) ?: cls;
                Method m = class_getInstanceMethod(owner, sel);
                if (!m) continue;
                NSString *ownerName = NSStringFromClass(owner);
                NSString *hk = [NSString stringWithFormat:@"%@|%@", ownerName, gName];
                if ([gTBCHookedKeys containsObject:hk]) continue;
                __block IMP orig = method_getImplementation(m);
                IMP repl = imp_implementationWithBlock(^id(id selfObj) {
                    id res = orig ? ((id (*)(id, SEL))orig)(selfObj, sel) : nil;
                    if ([res isKindOfClass:[NSArray class]]) {
                        return DAITBCFilterHomeTabArrayIfNeeded((NSArray *)res);
                    }
                    return res;
                });
                IMP actual = DAISafeSwizzle(owner, sel, NO, '@', "", repl);
                if (actual && actual != repl) {
                    orig = actual;
                    [gTBCHookedKeys addObject:hk];
                    (*ioModelHooks)++;
                    DAITBCLogHook(ownerName, gName, @"(模型过滤)");
                } else {
                    imp_removeBlock(repl);
                }
            }
        }

        // Layer 2: UI top-bar layoutSubviews compaction & real-time toggle sync
        if (*ioUIHooks < 22 && isViewSub) {
            SEL sLayout = @selector(layoutSubviews);
            Class owner = DAITBCOwnerClassForSelector(cls, sLayout);
            if (!owner) continue;
            Method mLayout = class_getInstanceMethod(owner, sLayout);
            if (mLayout) {
                NSString *ownerName = NSStringFromClass(owner);
                NSString *hk = [NSString stringWithFormat:@"%@|layoutSubviews", ownerName];
                if (![gTBCHookedKeys containsObject:hk]) {
                    __block IMP origL = method_getImplementation(mLayout);
                    IMP replL = imp_implementationWithBlock(^(UIView *selfView) {
                        if (origL) ((void (*)(id, SEL))origL)(selfView, sLayout);
                        DAITBCProcessTopBarView(selfView);
                    });
                    IMP actual = DAISafeSwizzle(owner, sLayout, NO, 'v', "", replL);
                    if (actual && actual != replL) {
                        origL = actual;
                        [gTBCHookedKeys addObject:hk];
                        (*ioUIHooks)++;
                        DAITBCLogHook(ownerName, @"layoutSubviews", @"(顶栏布局)");
                    } else {
                        imp_removeBlock(replL);
                    }
                }
            }
        }
    }
}

static void DAITBCInstallHooks(void) {
    // Pass 1 (t = 0s, < 0.3ms, ZERO objc_copyClassList): Hook known + cached classes immediately before Douyin loads topTabList!
    NSMutableArray<NSString *> *fastClasses = [NSMutableArray arrayWithArray:@[
        @"AWEFeedMultiTabSegmentedControl",
        @"AWEHPSegmentControlScrollView",
        @"AWEFeedMultiTabSegmentedMaskView",
        @"AWESlidingTabbarView",
        @"AWEHPTopTabBarContainerView",
        @"AWEHPTopBarContainerView",
        @"AWEHPTopTabContainerView",
        @"AWEHPTopTabSegmentView",
        @"AWEHPChannelTabBarView",
        @"AWEHPTopTabConfigManager",
        @"AWEHPChannelManager",
        @"AWEHPTopTabManager",
        @"AWEHPTopTabDataController"
    ]];
    NSArray<NSString *> *cached = [[NSUserDefaults standardUserDefaults] stringArrayForKey:kDAITBCCachedClassesUDKey];
    if ([cached isKindOfClass:[NSArray class]]) {
        for (NSString *c in cached) {
            if ([c isKindOfClass:[NSString class]] && ![fastClasses containsObject:c]) {
                [fastClasses addObject:c];
            }
        }
    }
    __block NSUInteger modelHooks = 0;
    __block NSUInteger uiHooks = 0;
    DAITBCHookClassNamesOnMain(fastClasses, &modelHooks, &uiHooks);

    // Pass 2 (Background utility queue): Full scan to discover & cache any version-specific AWEHPTopTab* classes
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned int totalCls = 0;
        Class *allCls = objc_copyClassList(&totalCls);
        NSMutableArray<NSString *> *matchedClassNames = [NSMutableArray array];
        if (allCls) {
            for (unsigned int i = 0; i < totalCls; i++) {
                const char *raw = class_getName(allCls[i]);
                if (!raw || strncmp(raw, "AWE", 3) != 0) continue;
                BOOL isTopTabClass = (strstr(raw, "MultiTabSegment") != NULL ||
                                      strstr(raw, "HPSegmentControl") != NULL ||
                                      strstr(raw, "HPSegmentedControl") != NULL ||
                                      strstr(raw, "HPTopTab") != NULL ||
                                      strstr(raw, "HPTopBar") != NULL ||
                                      strstr(raw, "TopTabBar") != NULL ||
                                      strstr(raw, "TopTabSegment") != NULL ||
                                      strstr(raw, "HPChannelTab") != NULL ||
                                      strcmp(raw, "AWESlidingTabbarView") == 0);
                if (isTopTabClass) {
                    [matchedClassNames addObject:[NSString stringWithUTF8String:raw]];
                }
            }
            free(allCls);
        }

        if (matchedClassNames.count > 0) {
            [[NSUserDefaults standardUserDefaults] setObject:matchedClassNames forKey:kDAITBCCachedClassesUDKey];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            DAITBCHookClassNamesOnMain(matchedClassNames, &modelHooks, &uiHooks);
            [DAITopBarCleaner refreshVisibleTopBarsNow];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [DAITopBarCleaner refreshVisibleTopBarsNow];
            });
        });
    });
}

#pragma mark - Warm Amber Settings UI (顶栏移除)

@interface DAITopBarCleanerSettingsVC : UITableViewController
@end

@implementation DAITopBarCleanerSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"顶栏移除";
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"总开关与红点";
    if (section == 1) return @"自定义移除顶栏项（支持逐项勾选）";
    if (section == 2) return @"自定义关键字";
    return @"诊断与快捷操作";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启后会自动隐藏你勾选的首页顶部页签并紧缩空隙，始终保留「推荐」防白屏。如某标签未实时刷新，重启抖音即彻底生效。";
    if (section == 1) return @"「同城」会自动识别当前城市名（如重庆、北京、上海等）；如需精准移除其他活动页签，可在下方填自定义关键字。";
    if (section == 2) return @"多个词条请用逗号或空格隔开（例：重庆, 体育, 放映厅, 双11）。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return (NSInteger)DAITBCTabSpecs().count;
    if (section == 2) return 1;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        if (indexPath.row == 0) {
            c.textLabel.text = @"开启顶栏移除";
            c.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
            c.detailTextLabel.text = @"总开关 · 随时开启/恢复全部顶栏项";
            c.imageView.image = [DAITheme amberSymbol:@"rectangle.topthird.inset.filled" tint:[DAITheme amberAccent]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.topBarCleanerEnabled target:self action:@selector(toggleMaster:)];
        } else {
            c.textLabel.text = @"隐藏顶栏红点 / 角标";
            c.detailTextLabel.text = @"移除商城、团购等右上角小红点提示";
            c.imageView.image = [DAITheme amberSymbol:@"app.badge.checkmark.fill" tint:[DAITheme coralDanger]];
            c.accessoryView = [DAITheme amberSwitchOn:cfg.topBarHideRedDot target:self action:@selector(toggleRedDot:)];
        }
        return c;
    }

    if (indexPath.section == 1) {
        NSDictionary *spec = DAITBCTabSpecs()[indexPath.row];
        NSString *key = spec[@"key"];
        BOOL on = [cfg topBarRemoveTabForKey:key];
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = spec[@"title"];
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = spec[@"sub"];
        c.detailTextLabel.textColor = on ? [DAITheme amberLightText] : [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:spec[@"icon"] tint:(on ? [DAITheme amberAccent] : [DAITheme secondaryText])];
        UISwitch *sw = [DAITheme amberSwitchOn:on target:self action:@selector(toggleTabSwitch:)];
        sw.tag = 500 + indexPath.row;
        c.accessoryView = sw;
        return c;
    }

    if (indexPath.section == 2) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"自定义移除词条";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = cfg.topBarCustomKeywords.length > 0 ? cfg.topBarCustomKeywords : @"未设置（点此输入）";
        c.detailTextLabel.textColor = cfg.topBarCustomKeywords.length > 0 ? [DAITheme amberLightText] : [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"text.badge.minus" tint:[DAITheme amberAccent]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.row == 0) {
        c.textLabel.text = @"✨ 极简预设（仅留推荐 + 关注）";
        c.textLabel.textColor = [DAITheme amberLightText];
        c.imageView.image = [DAITheme amberSymbol:@"wand.and.stars" tint:[DAITheme amberAccent]];
    } else {
        c.textLabel.text = @"🔍 查看顶栏挂载与识别标签日志";
        c.textLabel.textColor = [DAITheme emeraldAccent];
        c.imageView.image = [DAITheme amberSymbol:@"stethoscope" tint:[DAITheme emeraldAccent]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}

- (void)toggleMaster:(UISwitch *)sw {
    [DAIConfig shared].topBarCleanerEnabled = sw.on;
    if (sw.on) [DAITopBarCleaner installIfEnabled];
    [DAITopBarCleaner refreshVisibleTopBarsNow];
}

- (void)toggleRedDot:(UISwitch *)sw {
    [DAIConfig shared].topBarHideRedDot = sw.on;
    if (sw.on && [DAIConfig shared].topBarCleanerEnabled) [DAITopBarCleaner installIfEnabled];
    [DAITopBarCleaner refreshVisibleTopBarsNow];
}

- (void)toggleTabSwitch:(UISwitch *)sw {
    NSInteger idx = sw.tag - 500;
    NSArray *specs = DAITBCTabSpecs();
    if (idx < 0 || idx >= (NSInteger)specs.count) return;
    NSString *key = specs[idx][@"key"];
    DAIConfig *cfg = [DAIConfig shared];
    [cfg setTopBarRemoveTab:sw.on forKey:key];
    if (sw.on && !cfg.topBarCleanerEnabled) {
        cfg.topBarCleanerEnabled = YES;
        [DAITopBarCleaner installIfEnabled];
    }
    [DAITopBarCleaner refreshVisibleTopBarsNow];
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 2) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义移除词条"
                                                                    message:@"输入要隐藏的顶栏文字，多个用逗号或空格分隔（例如：重庆, 热点, 团购, 商城）"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"如：重庆, 经验, 热点, 团购, 商城";
            tf.text = cfg.topBarCustomKeywords;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            cfg.topBarCustomKeywords = @"";
            [DAITopBarCleaner refreshVisibleTopBarsNow];
            [self.tableView reloadData];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            cfg.topBarCustomKeywords = al.textFields.firstObject.text ?: @"";
            if (cfg.topBarCustomKeywords.length > 0 && !cfg.topBarCleanerEnabled) {
                cfg.topBarCleanerEnabled = YES;
                [DAITopBarCleaner installIfEnabled];
            }
            [DAITopBarCleaner refreshVisibleTopBarsNow];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 3 && indexPath.row == 0) {
        cfg.topBarCleanerEnabled = YES;
        cfg.topBarHideRedDot = YES;
        for (NSDictionary *spec in DAITBCTabSpecs()) {
            NSString *k = spec[@"key"];
            BOOL remove = ![k isEqualToString:@"follow"];
            [cfg setTopBarRemoveTab:remove forKey:k];
        }
        [DAITopBarCleaner installIfEnabled];
        [DAITopBarCleaner refreshVisibleTopBarsNow];
        [self.tableView reloadData];
        return;
    }

    if (indexPath.section == 3 && indexPath.row == 1) {
        NSString *rep = [DAITopBarCleaner diagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"顶栏移除 · 当前抖音 / 41.6.0 诊断" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAITopBarCleaner

+ (void)installIfEnabled {
    if (![DAIConfig shared].topBarCleanerEnabled) return;
    if (gTBCInstalled) return;
    gTBCInstalled = YES;
    DAITBCInitStateOnce();
    DAITBCInstallHooks();
}

static void DAITBCScanWindowForTopBars(UIView *v, NSInteger depth) {
    if (!v || depth > 24) return;
    NSString *cn = NSStringFromClass([v class]) ?: @"";
    if ([cn containsString:@"MultiTabSegment"] || [cn containsString:@"HPSegmentControl"] ||
        [cn containsString:@"HPSegmentedControl"] || [cn containsString:@"HPTopTab"] ||
        [cn containsString:@"HPTopBar"] || [cn containsString:@"TopTabBar"] ||
        [cn containsString:@"TopTabSegment"] || [cn containsString:@"HPChannelTab"] ||
        [cn isEqualToString:@"AWESlidingTabbarView"]) {
        DAITBCProcessTopBarView(v);
        [v setNeedsLayout];
    }
    for (UIView *sub in v.subviews) {
        DAITBCScanWindowForTopBars(sub, depth + 1);
    }
}

+ (void)refreshVisibleTopBarsNow {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAITBCInitStateOnce();
        NSArray<UIView *> *bars = nil;
        os_unfair_lock_lock(&gTBCLock);
        bars = [gTBCTrackedTopBars allObjects];
        os_unfair_lock_unlock(&gTBCLock);
        for (UIView *bar in bars) {
            if (bar.window) {
                DAITBCProcessTopBarView(bar);
                [bar setNeedsLayout];
            }
        }
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (win) {
            DAITBCScanWindowForTopBars(win, 0);
        }
    });
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.topBarCleanerEnabled) return @"自定义隐藏经验/热点/直播/同城/团购/商城与红点";
    NSInteger cnt = 0;
    for (NSDictionary *spec in DAITBCTabSpecs()) {
        if ([cfg topBarRemoveTabForKey:spec[@"key"]]) cnt++;
    }
    NSUInteger kwCnt = DAITBCCustomKeywordsList().count;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (cnt > 0) [parts addObject:[NSString stringWithFormat:@"移除 %ld 项", (long)cnt]];
    if (kwCnt > 0) [parts addObject:[NSString stringWithFormat:@"自定义 %lu 词", (unsigned long)kwCnt]];
    if (cfg.topBarHideRedDot) [parts addObject:@"去红点"];
    return parts.count > 0 ? [NSString stringWithFormat:@"已开启 · %@", [parts componentsJoinedByString:@" · "]] : @"已开启 · 点此勾选要移除的顶栏项";
}

+ (NSString *)diagnosticReport {
    DAITBCInitStateOnce();
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 顶栏移除自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    [out appendFormat:@"总开关：%@ · 隐藏红点：%@\n",
     cfg.topBarCleanerEnabled ? @"开" : @"关",
     cfg.topBarHideRedDot ? @"开" : @"关"];
    if (cfg.topBarCustomKeywords.length > 0) {
        [out appendFormat:@"自定义词条：%@\n", cfg.topBarCustomKeywords];
    }
    os_unfair_lock_lock(&gTBCLock);
    NSArray *disc = [[gTBCDiscoveredTabs allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSArray *hid = [[gTBCHiddenTabs allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSArray *logs = [gTBCHookLogs copy];
    os_unfair_lock_unlock(&gTBCLock);
    [out appendFormat:@"已识别顶栏标签 (%lu)：%@\n", (unsigned long)disc.count, disc.count > 0 ? [disc componentsJoinedByString:@"、"] : @"暂未进入首页"];
    [out appendFormat:@"当前已隐藏 (%lu)：%@\n", (unsigned long)hid.count, hid.count > 0 ? [hid componentsJoinedByString:@"、"] : @"无"];
    [out appendFormat:@"已挂载节点 (%lu)：\n", (unsigned long)logs.count];
    for (NSString *l in logs) {
        [out appendFormat:@"%@\n", l];
    }
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAITopBarCleanerSettingsVC alloc] init];
}

@end
