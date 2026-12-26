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

static BOOL DAILiveClassLooksLikeTextOrChat(NSString *clsName) {
    NSString *low = clsName.lowercaseString;
    for (NSString *safe in @[@"messagelist", @"publicscreen", @"chat", @"comment", @"danmaku", @"label", @"text", @"input"]) {
        if ([low containsString:safe]) return YES;
    }
    return NO;
}

static BOOL DAILiveClassLooksLikeWidgetOrPendant(NSString *clsName) {
    if (DAILiveClassLooksLikeTextOrChat(clsName)) return NO;
    NSString *low = clsName.lowercaseString;
    // 严格白名单：仅隐藏明确的福袋/电商购物车/活动卡，绝不误伤公屏聊天文字
    for (NSString *kw in @[@"luckybox", @"lottery", @"redenvelope", @"ecomcard", @"goodscard",
                           @"shoppingcard", @"activitybanner", @"hourrank", @"taskbanner", @"adcard"]) {
        if ([low containsString:kw]) return YES;
    }
    return NO;
}

static BOOL DAILiveClassLooksLikeInteractionOverlay(NSString *clsName) {
    NSString *low = clsName.lowercaseString;
    for (NSString *kw in @[@"messagelist", @"toolbar", @"giftbar", @"inputbar",
                           @"anchortop", @"audiencelist", @"ranklist", @"publicscreen", @"danmaku"]) {
        if ([low containsString:kw]) return YES;
    }
    return DAILiveClassLooksLikeWidgetOrPendant(clsName);
}

static void DAILiveApplyTreeRules(UIView *root, BOOL cleanScreen, BOOL hideWidgets, NSInteger depth) {
    if (!root || depth > 7) return;
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls hasPrefix:@"DAI"]) continue;

        BOOL shouldHide = NO;
        if (cleanScreen && DAILiveClassLooksLikeInteractionOverlay(cls) && !DAILiveViewContainsPlayerSurface(sub, 0)) {
            shouldHide = YES;
        } else if (hideWidgets && DAILiveClassLooksLikeWidgetOrPendant(cls) && !DAILiveViewContainsPlayerSurface(sub, 0)) {
            shouldHide = YES;
        }

        if (shouldHide) {
            objc_setAssociatedObject(sub, &kDAILiveHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!sub.hidden) sub.hidden = YES;
        } else {
            if ([objc_getAssociatedObject(sub, &kDAILiveHiddenByUsKey) boolValue]) {
                sub.hidden = NO;
                objc_setAssociatedObject(sub, &kDAILiveHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DAILiveApplyTreeRules(sub, cleanScreen, hideWidgets, depth + 1);
        }
    }
}

static void DAILiveApplyToInteractionView(UIView *view) {
    if (!view || ![DAIAuthorGate isUnlocked]) return;
    DAIConfig *cfg = [DAIConfig shared];
    BOOL cleanOn = cfg.liveCleanScreenEnabled;
    BOOL widgetOn = cfg.liveHideWidgetsEnabled;
    // 两个开关都关闭时仅恢复曾被本模块隐藏的视图，绝不主动隐藏直播间任何文字或容器
    DAILiveApplyTreeRules(view, cleanOn, widgetOn, 0);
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
    if ([DAIConfig shared].liveHighestQualityEnabled && [DAIAuthorGate isUnlocked]) {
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
    if ([DAIConfig shared].liveHighestQualityEnabled && [DAIAuthorGate isUnlocked]) {
        NSString *best = DAILivePickHighestQualityKey(self);
        if (best.length > 0) return best;
    }
    return raw;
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
    return section == 0 ? @"直播画面与画质优化" : @"41.6.0 真机挂载自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"直播清屏会隐藏公屏评论、底部礼物栏和浮窗，仅保留高清视频流；屏蔽挂件则保留聊天仅去掉福袋、小黄车与活动浮窗。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"直播间一键纯净清屏";
            cell.detailTextLabel.text = @"隐藏公屏聊天、礼物栏与活动挂件，沉浸看直播";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.liveCleanScreenEnabled target:self action:@selector(toggleClean:)];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"屏蔽直播间挂件 / 福袋 / 购物车";
            cell.detailTextLabel.text = @"保留正常弹幕，仅隐藏福袋、小时榜与电商浮窗";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.liveHideWidgetsEnabled target:self action:@selector(toggleWidgets:)];
        } else {
            cell.textLabel.text = @"直播间自动最高画质（原画/蓝光）";
            cell.detailTextLabel.text = @"进直播间优先切至最高清晰度档位";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.liveHighestQualityEnabled target:self action:@selector(toggleQuality:)];
        }
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"🔍 查看直播间增强 41.6.0 挂载自检";
    cell.textLabel.textColor = [DAITheme emeraldAccent];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)toggleClean:(UISwitch *)sw { [DAIConfig shared].liveCleanScreenEnabled = sw.on; [DAILiveEnhance syncLiveUIWithConfig]; }
- (void)toggleWidgets:(UISwitch *)sw { [DAIConfig shared].liveHideWidgetsEnabled = sw.on; [DAILiveEnhance syncLiveUIWithConfig]; }
- (void)toggleQuality:(UISwitch *)sw { [DAIConfig shared].liveHighestQualityEnabled = sw.on; }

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
            DAILiveLogNode(@"直播清屏/挂件", vcName, @"(class)", NO);
            continue;
        }
        BOOL ok = (DAISafeSwizzleAllowInherited(cls, @selector(viewDidLayoutSubviews), NO, 'v', "", (IMP)DAI_Hook_LiveVCViewDidLayout) != NULL);
        if (ok) hitCount++;
        DAILiveLogNode(@"直播清屏/挂件", vcName, @"viewDidLayoutSubviews", ok);
    }

    for (NSString *vName in @[@"IESLiveContainerView", @"IESLiveShortTouchAreaView", @"IESLivePublicScreenView"]) {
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
    for (NSString *pName in @[@"IESLiveStreamPlayer", @"IESLivePlayerController", @"IESLiveStreamPlayerModel", @"IESLiveResolutionManager"]) {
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
    if (cfg.liveCleanScreenEnabled) [on addObject:@"纯净清屏"];
    if (cfg.liveHideWidgetsEnabled) [on addObject:@"屏蔽挂件"];
    if (cfg.liveHighestQualityEnabled) [on addObject:@"自动原画"];
    return on.count > 0 ? [NSString stringWithFormat:@"已开启：%@", [on componentsJoinedByString:@" · "]] : @"未开启 · 支持清屏/去挂件/原画画质";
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
