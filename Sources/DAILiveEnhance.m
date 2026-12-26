#import "DAILiveEnhance.h"
#import "DAIAuthorGate.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL gDAILiveEnhanceInstalled = NO;
static NSMutableArray<NSString *> *gDAILiveEnhanceLogs = nil;
static NSHashTable<UIView *> *gDAILiveInteractionRoots = nil;
static const char kDAILiveHiddenByUsKey = 0;

static BOOL DAILiveFlag(NSString *key, BOOL legacyValue) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    return [defaults objectForKey:key] ? [defaults boolForKey:key] : legacyValue;
}

static void DAILiveLogNode(NSString *group, NSString *clsName, NSString *selName, BOOL ok) {
    if (!gDAILiveEnhanceLogs) gDAILiveEnhanceLogs = [NSMutableArray array];
    [gDAILiveEnhanceLogs addObject:[NSString stringWithFormat:@"%@ [%@] %@.%@", ok ? @"✅" : @"⚪", group, clsName, selName]];
}

static BOOL DAILiveViewContainsPlayerSurface(UIView *v, NSInteger depth) {
    if (!v || depth > 5) return NO;
    NSString *cls = NSStringFromClass([v class]);
    if ([cls containsString:@"PlayerView"] || [cls containsString:@"TVL"] ||
        [cls containsString:@"TTVideo"] || [cls containsString:@"LivePlayer"] ||
        [cls containsString:@"MetalView"] || [cls containsString:@"RenderView"]) {
        return YES;
    }
    for (UIView *sub in v.subviews) {
        if (DAILiveViewContainsPlayerSurface(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DAILiveClassMatchesEnabledWidget(NSString *clsName, DAIConfig *cfg) {
    NSString *low = clsName.lowercaseString;
    if (DAILiveFlag(@"qdn_live_hide_shop_card", cfg.liveHideShoppingCartEnabled)) {
        for (NSString *kw in @[@"shoppingcart", @"shopping_cart", @"ecomcart", @"shopcart", @"goodsbasket"]) {
            if ([low containsString:kw]) return YES;
        }
    }
    if (DAILiveFlag(@"qdn_live_hide_lucky_box", cfg.liveHideRedEnvelopeEnabled)) {
        for (NSString *kw in @[@"luckybox", @"redpacket", @"redenvelope", @"red_envelope", @"lotterygift"]) {
            if ([low containsString:kw]) return YES;
        }
    }
    if (DAILiveFlag(@"qdn_live_hide_rank_banner", cfg.liveHideHourRankBannerEnabled)) {
        for (NSString *kw in @[@"hourrank", @"hour_rank", @"activitybanner", @"taskbanner"]) {
            if ([low containsString:kw]) return YES;
        }
    }
    return NO;
}

static void DAILiveApplyTreeRules(UIView *root, NSInteger depth) {
    if (!root || depth > 7) return;
    DAIConfig *cfg = [DAIConfig shared];
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls hasPrefix:@"DAI"]) continue;

        BOOL shouldHide = DAILiveClassMatchesEnabledWidget(cls, cfg) && !DAILiveViewContainsPlayerSurface(sub, 0);

        if (shouldHide) {
            objc_setAssociatedObject(sub, &kDAILiveHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!sub.hidden) sub.hidden = YES;
        } else {
            if ([objc_getAssociatedObject(sub, &kDAILiveHiddenByUsKey) boolValue]) {
                sub.hidden = NO;
                objc_setAssociatedObject(sub, &kDAILiveHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DAILiveApplyTreeRules(sub, depth + 1);
        }
    }
}

static void DAILiveApplyToInteractionView(UIView *view) {
    if (!view || ![DAIAuthorGate isUnlocked]) return;
    DAILiveApplyTreeRules(view, 0);
}

static void DAI_Hook_LiveOverlayLayout(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIView class]]) return;
    if (!gDAILiveInteractionRoots) gDAILiveInteractionRoots = [NSHashTable weakObjectsHashTable];
    [gDAILiveInteractionRoots addObject:(UIView *)self];
    DAILiveApplyToInteractionView((UIView *)self);
}

static void DAI_Hook_LiveVCViewDidLayout(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIViewController class]]) return;
    UIView *v = ((UIViewController *)self).view;
    if (!v) return;
    if (!gDAILiveInteractionRoots) gDAILiveInteractionRoots = [NSHashTable weakObjectsHashTable];
    [gDAILiveInteractionRoots addObject:v];
    DAILiveApplyToInteractionView(v);
}

#pragma mark - Live Room Auto Highest Quality (Origin / Blu-ray)

static NSString *DAILivePickHighestQualityKey(id target) {
    if (!target) return @"origin";
    NSArray *supported = nil;
    for (NSString *k in @[@"supportedQualities", @"qualities", @"qualityKeys", @"availableResolutions", @"resolutionKeys"]) {
        SEL s = NSSelectorFromString(k);
        if ([target respondsToSelector:s]) {
            @try {
                id v = [target valueForKey:k];
                if ([v isKindOfClass:[NSArray class]] && [(NSArray *)v count] > 0) {
                    supported = (NSArray *)v;
                    break;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    NSArray<NSString *> *priority = @[@"origin", @"uhd", @"hd", @"sd"];
    if (supported.count > 0) {
        for (NSString *pref in priority) {
            for (id item in supported) {
                NSString *keyStr = [item isKindOfClass:[NSString class]] ? (NSString *)item : nil;
                if (!keyStr && [item respondsToSelector:NSSelectorFromString(@"sdkKey")]) {
                    @try { keyStr = [item valueForKey:@"sdkKey"]; } @catch (__unused NSException *e) {}
                }
                if (keyStr && [keyStr.lowercaseString containsString:pref]) {
                    return keyStr;
                }
            }
        }
    }
    return @"origin";
}

static void DAI_Hook_LiveQualitySet(id self, SEL _cmd, id qualityKey) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (!orig) return;
    if (DAILiveFlag(@"qdn_live_auto_highest_quality", [DAIConfig shared].liveHighestQualityEnabled) && [DAIAuthorGate isUnlocked]) {
        NSString *best = DAILivePickHighestQualityKey(self);
        if (best.length > 0 && [qualityKey isKindOfClass:[NSString class]] && ![(NSString *)qualityKey isEqualToString:best]) {
            ((void (*)(id, SEL, id))orig)(self, _cmd, best);
            return;
        }
    }
    ((void (*)(id, SEL, id))orig)(self, _cmd, qualityKey);
}

static id DAI_Hook_LiveDefaultQualityGet(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    id raw = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (DAILiveFlag(@"qdn_live_auto_highest_quality", [DAIConfig shared].liveHighestQualityEnabled) && [DAIAuthorGate isUnlocked]) {
        NSString *best = DAILivePickHighestQualityKey(self);
        if (best.length > 0) return best;
    }
    return raw;
}

static NSString *DAILiveResolutionLabel(id item) {
    if ([item isKindOfClass:[NSString class]]) return (NSString *)item;
    if ([item isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)item;
        for (NSString *key in @[@"key", @"resolutionKey", @"qualityKey", @"name", @"title", @"resolution", @"desc"]) {
            id value = dict[key];
            if ([value isKindOfClass:[NSString class]]) return value;
        }
    }
    for (NSString *key in @[@"sdkKey", @"resolutionKey", @"qualityKey", @"key", @"name", @"title", @"resolution", @"desc"]) {
        SEL selector = NSSelectorFromString(key);
        if (![item respondsToSelector:selector]) continue;
        @try {
            id value = [item valueForKey:key];
            if ([value isKindOfClass:[NSString class]]) return value;
        } @catch (__unused NSException *exception) {}
    }
    return @"";
}

static NSInteger DAILiveResolutionScore(id item) {
    NSString *label = DAILiveResolutionLabel(item).lowercaseString;
    if ([label containsString:@"4k"] || [label containsString:@"2160"] || [label containsString:@"uhd"] || [label containsString:@"origin"]) return 500;
    if ([label containsString:@"1080"] || [label containsString:@"blue"] || [label containsString:@"蓝光"] || [label containsString:@"hd"]) return 400;
    if ([label containsString:@"720"] || [label containsString:@"high"]) return 300;
    if ([label containsString:@"540"] || [label containsString:@"standard"]) return 200;
    if ([label containsString:@"480"] || [label containsString:@"sd"] || [label containsString:@"smooth"]) return 100;
    return 0;
}

static void DAI_Hook_LiveResolutionItemsSet(id self, SEL _cmd, id items) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (!orig) return;
    if (DAILiveFlag(@"qdn_live_auto_highest_quality", [DAIConfig shared].liveHighestQualityEnabled) && [DAIAuthorGate isUnlocked] && [items isKindOfClass:[NSArray class]]) {
        NSArray *sorted = [(NSArray *)items sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            NSInteger sa = DAILiveResolutionScore(a), sb = DAILiveResolutionScore(b);
            if (sa > sb) return NSOrderedAscending;
            if (sa < sb) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        ((void (*)(id, SEL, id))orig)(self, _cmd, sorted);
        return;
    }
    ((void (*)(id, SEL, id))orig)(self, _cmd, items);
}

#pragma mark - Live Enhance Settings VC

@interface DAILiveEnhanceSettingsVC : UITableViewController
@end

@implementation DAILiveEnhanceSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"直播间增强";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"直播间单项开关" : @"41.6.0 真机挂载自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"只处理购物车、福袋红包和小时榜活动横幅；直播公屏聊天文字始终保留。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 4 : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"屏蔽直播购物车";
            cell.detailTextLabel.text = @"隐藏匹配到的商品购物车浮层";
            cell.accessoryView = [DAITheme amberSwitchOn:DAILiveFlag(@"qdn_live_hide_shop_card", cfg.liveHideShoppingCartEnabled) target:self action:@selector(toggleShoppingCart:)];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"屏蔽福袋与红包";
            cell.detailTextLabel.text = @"隐藏匹配到的抽奖、福袋与红包浮层";
            cell.accessoryView = [DAITheme amberSwitchOn:DAILiveFlag(@"qdn_live_hide_lucky_box", cfg.liveHideRedEnvelopeEnabled) target:self action:@selector(toggleRedEnvelope:)];
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"屏蔽小时榜活动横幅";
            cell.detailTextLabel.text = @"隐藏匹配到的小时榜和活动横幅";
            cell.accessoryView = [DAITheme amberSwitchOn:DAILiveFlag(@"qdn_live_hide_rank_banner", cfg.liveHideHourRankBannerEnabled) target:self action:@selector(toggleHourRank:)];
        } else {
            cell.textLabel.text = @"直播间自动最高画质（原画/蓝光）";
            cell.detailTextLabel.text = @"进直播间优先切至最高清晰度档位";
            cell.accessoryView = [DAITheme amberSwitchOn:DAILiveFlag(@"qdn_live_auto_highest_quality", cfg.liveHighestQualityEnabled) target:self action:@selector(toggleQuality:)];
        }
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"🔍 查看直播间增强 41.6.0 挂载自检";
    cell.textLabel.textColor = [DAITheme emeraldAccent];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)toggleShoppingCart:(UISwitch *)sw { [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:@"qdn_live_hide_shop_card"]; [DAILiveEnhance syncLiveUIWithConfig]; }
- (void)toggleRedEnvelope:(UISwitch *)sw { [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:@"qdn_live_hide_lucky_box"]; [DAILiveEnhance syncLiveUIWithConfig]; }
- (void)toggleHourRank:(UISwitch *)sw { [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:@"qdn_live_hide_rank_banner"]; [DAILiveEnhance syncLiveUIWithConfig]; }
- (void)toggleQuality:(UISwitch *)sw { [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:@"qdn_live_auto_highest_quality"]; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        NSString *rep = [DAILiveEnhance hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"直播间增强自检" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAILiveEnhance

+ (void)install {
    if (gDAILiveEnhanceInstalled) return;
    gDAILiveEnhanceInstalled = YES;
    gDAILiveEnhanceLogs = [NSMutableArray array];
    gDAILiveInteractionRoots = [NSHashTable weakObjectsHashTable];

    NSInteger hitCount = 0;

    // 1. Live room container VCs & interaction views
    for (NSString *vcName in @[@"IESLiveAudienceViewController",
                               @"IESLiveAudienceInteractionViewController",
                               @"IESLiveInteractionContainerViewController",
                               @"HTSLiveAudienceViewController"]) {
        Class cls = NSClassFromString(vcName);
        if (!cls) {
            DAILiveLogNode(@"直播挂件", vcName, @"(class)", NO);
            continue;
        }
        BOOL ok = (DAISafeSwizzleAllowInherited(cls, @selector(viewDidLayoutSubviews), NO, 'v', "", (IMP)DAI_Hook_LiveVCViewDidLayout) != NULL);
        if (ok) hitCount++;
        DAILiveLogNode(@"直播挂件", vcName, @"viewDidLayoutSubviews", ok);
    }

    for (NSString *vName in @[@"IESLiveContainerView", @"IESLiveShortTouchAreaView"]) {
        Class cls = NSClassFromString(vName);
        if (!cls) {
            DAILiveLogNode(@"直播视图", vName, @"(class)", NO);
            continue;
        }
        BOOL ok = (DAISafeSwizzleAllowInherited(cls, @selector(layoutSubviews), NO, 'v', "", (IMP)DAI_Hook_LiveOverlayLayout) != NULL);
        if (ok) hitCount++;
        DAILiveLogNode(@"直播视图", vName, @"layoutSubviews", ok);
    }

    // 2. Live room auto highest quality
        for (NSString *pName in @[@"IESLiveStreamPlayer", @"IESLivePlayerController", @"IESLiveStreamPlayerModel", @"IESLiveResolutionManager", @"IESLivePlaybackResolutionStateUtil"]) {
        Class cls = NSClassFromString(pName);
        if (!cls) {
            DAILiveLogNode(@"直播原画", pName, @"(class)", NO);
            continue;
        }
        for (NSString *sn in @[@"switchQualityWithKey:", @"setCurrentResolution:", @"setResolutionWithKey:"]) {
            BOOL ok = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(sn), NO, 'v', "@", (IMP)DAI_Hook_LiveQualitySet) != NULL);
            if (ok) {
                hitCount++;
                DAILiveLogNode(@"直播原画", pName, sn, YES);
            }
        }
        for (NSString *gn in @[@"defaultResolutionKey", @"defaultQualityKey"]) {
            BOOL ok = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(gn), NO, '@', "", (IMP)DAI_Hook_LiveDefaultQualityGet) != NULL);
            if (ok) {
                hitCount++;
                DAILiveLogNode(@"直播原画", pName, gn, YES);
            }
        }
    }
    Class resolutionConfig = NSClassFromString(@"IESLiveResolutionChooseViewBaseConfig");
    BOOL resolutionConfigHooked = resolutionConfig &&
        (DAISafeSwizzleAllowInherited(resolutionConfig, NSSelectorFromString(@"setResolutionItemArray:"), NO, 'v', "@", (IMP)DAI_Hook_LiveResolutionItemsSet) != NULL);
    if (resolutionConfigHooked) hitCount++;
    DAILiveLogNode(@"直播原画", @"IESLiveResolutionChooseViewBaseConfig", @"setResolutionItemArray:", resolutionConfigHooked);

    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"直播间增强挂载完成（命中 %ld 项）", (long)hitCount]];
}

+ (void)syncLiveUIWithConfig {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *v in [gDAILiveInteractionRoots allObjects]) {
            DAILiveApplyToInteractionView(v);
        }
    });
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableArray *on = [NSMutableArray array];
    if (DAILiveFlag(@"qdn_live_hide_shop_card", cfg.liveHideShoppingCartEnabled)) [on addObject:@"屏蔽购物车"];
    if (DAILiveFlag(@"qdn_live_hide_lucky_box", cfg.liveHideRedEnvelopeEnabled)) [on addObject:@"屏蔽福袋红包"];
    if (DAILiveFlag(@"qdn_live_hide_rank_banner", cfg.liveHideHourRankBannerEnabled)) [on addObject:@"屏蔽小时榜横幅"];
    if (DAILiveFlag(@"qdn_live_auto_highest_quality", cfg.liveHighestQualityEnabled)) [on addObject:@"自动原画"];
    return on.count > 0 ? [NSString stringWithFormat:@"已开启：%@", [on componentsJoinedByString:@" · "]] : @"未开启 · 聊天公屏保持可见";
}

+ (NSString *)hookDiagnosticReport {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 直播间增强挂载自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendFormat:@"当前配置：%@\n", [self summaryTextForCurrentConfig]];
    for (NSString *line in gDAILiveEnhanceLogs) {
        [out appendFormat:@"%@\n", line];
    }
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAILiveEnhanceSettingsVC alloc] init];
}

@end
