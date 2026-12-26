#import "DAILongPressInjector.h"
#import "DAIAuthorGate.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIPlaybackEnhance.h"
#import "DAITheme.h"
#import "DAIConfig.h"
#import "DAIVideoExtractor.h"
#import "DAIWorkInspector.h"
#import "DAIMediaSaver.h"
#import "DAIMusicRecognizer.h"
#import "DAISettingsController.h"
#import "DAIFloatingCard.h"
#import "DAIApiClient.h"
#import <objc/runtime.h>
#import <objc/message.h>

static const NSInteger kDAILongPressHeaderTag = 948811;
static BOOL gDAILongPressInstalled = NO;

typedef NS_ENUM(NSInteger, DAILongPressActionType) {
    DAILongPressActionWorkData = 1,
    DAILongPressActionMediaSaver = 2,
    DAILongPressActionRecognizeMusic = 3,
    DAILongPressActionAIAnalyze = 4,
    DAILongPressActionCleanScreen = 5,
    DAILongPressActionOpenHub = 6
};

#pragma mark - Helper: Run AI Analysis Directly (Works Even With Floating Ball Off)

static void DAILPTriggerAIAnalysisDirectly(void) {
    UIWindow *window = [DAIVideoExtractor activeKeyWindow];
    if (!window) return;

    DAIVideoContext *ctx = [DAIVideoExtractor extractCurrentVideoContextExcludingViews:@[]];
    DAIFloatingCard *card = [DAIFloatingCard showInWindow:window];
    card.currentVideoContext = ctx;
    [card showLoadingWithStatus:@"正在提取当前视频信息…"];

    __weak typeof(card) weakCard = card;
    card.onRetryTapped = ^{
        DAILPTriggerAIAnalysisDirectly();
    };
    card.onSettingsTapped = ^{
        [DAISettingsController presentFromTopViewController];
    };
    card.onHistoryTapped = ^{
        [DAISettingsController presentHistoryFromTopViewController];
    };

    [DAIApiClient analyzeVideoContext:ctx onStatus:^(NSString *statusMessage) {
        [weakCard showLoadingWithStatus:statusMessage];
    } completion:^(DAIAnalysisResult *result) {
        [weakCard showResult:result];
    }];
}

#pragma mark - Native-Matched Long-Press Quick Card View

@interface DAILongPressMenuRowButton : UIControl
@property (nonatomic, assign) DAILongPressActionType actionType;
@property (nonatomic, strong) UIView *highlightOverlay;
@end

@implementation DAILongPressMenuRowButton

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.highlightOverlay.alpha = highlighted ? 1.0 : 0.0;
}

@end

@interface DAILongPressCardHeaderView : UIView
@property (nonatomic, weak) UIViewController *hostPanelVC;
- (instancetype)initWithWidth:(CGFloat)width hostPanelVC:(UIViewController *)panelVC;
@end

@implementation DAILongPressCardHeaderView

- (instancetype)initWithWidth:(CGFloat)width hostPanelVC:(UIViewController *)panelVC {
    CGFloat cardW = MAX(0.0, width);
    CGFloat sideInset = 16.0;
    CGFloat rowH = 47.0;
    NSArray<NSDictionary *> *rows = @[
        @{@"type": @(DAILongPressActionWorkData),       @"icon": @"chart.bar.doc.horizontal.fill", @"title": @"作品数据",   @"sub": @"播放/点赞/属地/主页", @"color": [DAITheme amberAccent]},
        @{@"type": @(DAILongPressActionMediaSaver),     @"icon": @"arrow.down.circle.fill",        @"title": @"无水印保存", @"sub": @"视频/图集/原声/头像", @"color": [DAITheme emeraldAccent]},
        @{@"type": @(DAILongPressActionRecognizeMusic), @"icon": @"music.note",                    @"title": @"一键识曲",   @"sub": @"Shazam 声纹识曲",     @"color": [UIColor colorWithRed:0.98 green:0.45 blue:0.65 alpha:1.0]},
        @{@"type": @(DAILongPressActionAIAnalyze),      @"icon": @"sparkles",                      @"title": @"AI 分析",    @"sub": @"生成视频笔记",        @"color": [DAITheme amberLightText]},
        @{@"type": @(DAILongPressActionCleanScreen),    @"icon": @"sparkles.tv.fill",              @"title": @"一键清屏",   @"sub": ([DAIConfig shared].playbackCleanScreenEnabled ? @"当前：已清屏" : @"隐藏右侧与文案"), @"color": [UIColor systemTealColor]},
        @{@"type": @(DAILongPressActionOpenHub),        @"icon": @"slider.horizontal.3",           @"title": @"打开助手",   @"sub": [NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]], @"color": [DAITheme primaryText]}
    ];

    CGFloat topPad = 8.0;
    CGFloat bottomPad = 10.0;
    CGFloat cardH = rows.count * rowH;
    CGFloat totalH = topPad + cardH + bottomPad;

    if (self = [super initWithFrame:CGRectMake(0, 0, cardW, totalH)]) {
        self.tag = kDAILongPressHeaderTag;
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _hostPanelVC = panelVC;

        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(sideInset, topPad, cardW - sideInset * 2.0, cardH)];
        card.tag = 0xDA10;
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.backgroundColor = [UIColor colorWithRed:0.15 green:0.16 blue:0.19 alpha:0.94];
        card.layer.cornerRadius = 13.0;
        card.layer.masksToBounds = YES;
        card.layer.borderWidth = 0.7;
        card.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.28].CGColor;
        [self addSubview:card];

        for (NSUInteger i = 0; i < rows.count; i++) {
            NSDictionary *item = rows[i];
            DAILongPressMenuRowButton *btn = [[DAILongPressMenuRowButton alloc] initWithFrame:CGRectMake(0, i * rowH, card.bounds.size.width, rowH)];
            btn.tag = 5000 + (NSInteger)i;
            btn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            btn.actionType = (DAILongPressActionType)[item[@"type"] integerValue];
            [btn addTarget:self action:@selector(handleRowTapped:) forControlEvents:UIControlEventTouchUpInside];

            UIView *hl = [[UIView alloc] initWithFrame:btn.bounds];
            hl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            hl.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
            hl.alpha = 0.0;
            hl.userInteractionEnabled = NO;
            [btn addSubview:hl];
            btn.highlightOverlay = hl;

            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(16.0, (rowH - 20.0) * 0.5, 20.0, 20.0)];
            iv.tag = 6000 + (NSInteger)i;
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.image = [DAITheme amberSymbol:item[@"icon"] tint:item[@"color"]];
            iv.userInteractionEnabled = NO;
            [btn addSubview:iv];

            UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(48.0, 0, card.bounds.size.width - 150.0, rowH)];
            titleLbl.tag = 7000 + (NSInteger)i;
            titleLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            titleLbl.text = item[@"title"];
            titleLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
            titleLbl.textColor = [UIColor colorWithWhite:0.96 alpha:1.0];
            titleLbl.userInteractionEnabled = NO;
            [btn addSubview:titleLbl];

            UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(card.bounds.size.width - 134.0, 0, 120.0, rowH)];
            subLbl.tag = 8000 + (NSInteger)i;
            subLbl.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            subLbl.text = item[@"sub"];
            subLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
            subLbl.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
            subLbl.textAlignment = NSTextAlignmentRight;
            subLbl.userInteractionEnabled = NO;
            [btn addSubview:subLbl];

            if (i + 1 < rows.count) {
                UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(48.0, rowH - 0.5, card.bounds.size.width - 62.0, 0.5)];
                sep.tag = 9000 + (NSInteger)i;
                sep.autoresizingMask = UIViewAutoresizingFlexibleWidth;
                sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
                sep.userInteractionEnabled = NO;
                [btn addSubview:sep];
            }

            [card addSubview:btn];
        }
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *card = [self viewWithTag:0xDA10];
    if (!card) return;
    CGFloat rowH = 47.0;
    CGFloat cardW = MAX(0.0, self.bounds.size.width - 32.0);
    CGFloat cardTop = 8.0;
    NSInteger rowCount = 0;
    for (UIView *sub in card.subviews) if ([sub isKindOfClass:[DAILongPressMenuRowButton class]]) rowCount++;
    card.frame = CGRectMake(16.0, cardTop, cardW, rowCount * rowH);
    for (NSInteger i = 0; i < rowCount; i++) {
        DAILongPressMenuRowButton *btn = (DAILongPressMenuRowButton *)[card viewWithTag:5000 + i];
        btn.frame = CGRectMake(0, i * rowH, cardW, rowH);
        btn.highlightOverlay.frame = btn.bounds;
        UIImageView *icon = (UIImageView *)[btn viewWithTag:6000 + i];
        icon.frame = CGRectMake(16.0, (rowH - 20.0) * 0.5, 20.0, 20.0);
        UILabel *title = (UILabel *)[btn viewWithTag:7000 + i];
        title.frame = CGRectMake(48.0, 0, MAX(24.0, cardW - 48.0 - 140.0), rowH);
        UILabel *subtitle = (UILabel *)[btn viewWithTag:8000 + i];
        subtitle.frame = CGRectMake(MAX(48.0, cardW - 134.0), 0, MIN(120.0, MAX(0.0, cardW - 48.0)), rowH);
        UIView *separator = [btn viewWithTag:9000 + i];
        if (separator) separator.frame = CGRectMake(48.0, rowH - 0.5, MAX(0.0, cardW - 62.0), 0.5);
    }
}

static void DAILPResetDouyinLongPressStateFlags(void) {
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    if (!win || !win.rootViewController) return;
    NSMutableArray<UIViewController *> *queue = [NSMutableArray arrayWithObject:win.rootViewController];
    SEL setShowing = NSSelectorFromString(@"setIsLongPressPanelShowing:");
    NSInteger visited = 0;
    while (queue.count > 0 && visited < 80) {
        UIViewController *vc = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if ([vc respondsToSelector:setShowing]) {
            @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, setShowing, NO); } @catch (NSException *e) {}
        }
        SEL getInter = NSSelectorFromString(@"currentInteractionController");
        if ([vc respondsToSelector:getInter]) {
            @try {
                id inter = ((id (*)(id, SEL))objc_msgSend)(vc, getInter);
                if (inter && [inter respondsToSelector:setShowing]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(inter, setShowing, NO);
                }
            } @catch (NSException *e) {}
        }
        if (vc.childViewControllers.count > 0) [queue addObjectsFromArray:vc.childViewControllers];
        if (vc.presentedViewController && ![queue containsObject:vc.presentedViewController]) {
            [queue addObject:vc.presentedViewController];
        }
    }
}

static BOOL DAILPTryNativePanelDismiss(id target, void (^onDone)(void)) {
    if (!target) return NO;
    // Try Douyin's own LongPressPanel dismiss methods first so AWELongPressPanelManager resets cleanly!
    for (NSString *selName in @[@"dismissWithAnimation:completion:",
                                @"dismissPanelWithAnimated:completion:",
                                @"dismissLongPressPanelWithAnimated:completion:",
                                @"dismissAnimated:completion:",
                                @"closePanelWithAnimated:completion:"]) {
        SEL s = NSSelectorFromString(selName);
        if ([target respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(target, s, YES, onDone);
                return YES;
            } @catch (NSException *e) {}
        }
    }
    for (NSString *selName in @[@"dismissWithCompletion:", @"closePanelWithCompletion:"]) {
        SEL s = NSSelectorFromString(selName);
        if ([target respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(target, s, onDone);
                return YES;
            } @catch (NSException *e) {}
        }
    }
    for (NSString *selName in @[@"dismissPanel", @"p_dismiss", @"closePanel", @"dismiss"]) {
        SEL s = NSSelectorFromString(selName);
        if ([target respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(target, s);
                if (onDone) onDone();
                return YES;
            } @catch (NSException *e) {}
        }
    }
    return NO;
}

- (void)handleRowTapped:(DAILongPressMenuRowButton *)sender {
    DAILongPressActionType act = sender.actionType;
    UIViewController *panel = self.hostPanelVC;

    __block BOOL actionFired = NO;
    void (^runAction)(void) = ^{
        if (actionFired) return;
        actionFired = YES;
        // Always reset Douyin's internal isLongPressPanelShowing flags so subsequent videos can long-press again!
        DAILPResetDouyinLongPressStateFlags();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.24 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DAILPResetDouyinLongPressStateFlags();
            if (![DAIAuthorGate isUnlocked]) {
                [DAIAuthorGate presentLockAlertFromViewController:nil];
                return;
            }
            switch (act) {
                case DAILongPressActionWorkData:
                    [DAIWorkInspector presentForCurrentVideo];
                    break;
                case DAILongPressActionMediaSaver:
                    [DAIMediaSaver presentForCurrentVideo];
                    break;
                case DAILongPressActionRecognizeMusic:
                    [DAIMusicRecognizer recognizeCurrentVideoMusic];
                    break;
                case DAILongPressActionAIAnalyze:
                    DAILPTriggerAIAnalysisDirectly();
                    break;
                case DAILongPressActionCleanScreen:
                    [DAIConfig shared].playbackCleanScreenEnabled = ![DAIConfig shared].playbackCleanScreenEnabled;
                    [DAIPlaybackEnhance syncLiveUIWithConfig];
                    break;
                case DAILongPressActionOpenHub:
                    [DAISettingsController presentFromTopViewController];
                    break;
            }
        });
    };

    // 1. Prefer Douyin's own panel dismiss chain (panel -> parent -> manager) so internal state resets natively!
    NSMutableArray *candidates = [NSMutableArray array];
    if (panel) [candidates addObject:panel];
    UIViewController *p = panel.parentViewController;
    while (p) {
        [candidates addObject:p];
        p = p.parentViewController;
    }
    Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
    if (mgrCls) {
        for (NSString *sh in @[@"sharedInstance", @"sharedManager", @"defaultManager"]) {
            SEL s = NSSelectorFromString(sh);
            if ([mgrCls respondsToSelector:s]) {
                @try {
                    id mgr = ((id (*)(id, SEL))objc_msgSend)(mgrCls, s);
                    if (mgr) [candidates addObject:mgr];
                } @catch (NSException *e) {}
            }
        }
    }

    BOOL dismissedNatively = NO;
    for (id cand in candidates) {
        if (DAILPTryNativePanelDismiss(cand, runAction)) {
            dismissedNatively = YES;
            break;
        }
    }

    if (!dismissedNatively) {
        // Fallback: dismiss top container and explicitly reset flags
        UIViewController *toDismiss = panel;
        while (toDismiss.parentViewController && !toDismiss.presentingViewController) {
            toDismiss = toDismiss.parentViewController;
        }
        if (toDismiss && toDismiss.presentingViewController) {
            [toDismiss dismissViewControllerAnimated:YES completion:runAction];
        } else if (panel) {
            [panel dismissViewControllerAnimated:YES completion:runAction];
        } else {
            runAction();
        }
    } else {
        // Safety net in case native dismiss doesn't invoke completion block
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            runAction();
        });
    }
}

@end

#pragma mark - TableView Finder & Safe Injection

static UITableView *DAILPFindTableViewInView(UIView *root) {
    if (![root isKindOfClass:[UIView class]]) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    UITableView *best = nil;
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([cur isKindOfClass:[UITableView class]]) {
            UITableView *tv = (UITableView *)cur;
            if (!best || tv.bounds.size.height > best.bounds.size.height) {
                best = tv;
            }
        }
        if (cur.subviews.count > 0) {
            [queue addObjectsFromArray:cur.subviews];
        }
    }
    return best;
}

static BOOL DAILPViewControllerIsLongPressPanel(UIViewController *vc) {
    if (![vc isKindOfClass:[UIViewController class]]) return NO;
    NSString *clsName = NSStringFromClass([vc class]);
    return ([clsName containsString:@"LongPressPanel"] ||
            [clsName containsString:@"LongPressMenu"]);
}

static void DAILPInjectIntoTableView(UITableView *tv, UIViewController *panelVC) {
    if (!tv || !panelVC) return;
    if (tv.tableHeaderView && (tv.tableHeaderView.tag == kDAILongPressHeaderTag || [tv.tableHeaderView viewWithTag:kDAILongPressHeaderTag] != nil)) {
        return; // Already injected
    }

    CGFloat w = tv.bounds.size.width;
    if (w < 200.0) {
        UIWindow *win = tv.window ?: [DAIVideoExtractor activeKeyWindow];
        w = win ? win.bounds.size.width : 375.0;
    }

    DAILongPressCardHeaderView *cardHeader = [[DAILongPressCardHeaderView alloc] initWithWidth:w hostPanelVC:panelVC];
    UIView *oldHeader = tv.tableHeaderView;
    if (oldHeader && oldHeader.bounds.size.height > 1.0) {
        CGFloat oldH = oldHeader.bounds.size.height;
        CGFloat newH = cardHeader.bounds.size.height;
        UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, oldH + newH)];
        wrapper.backgroundColor = [UIColor clearColor];
        wrapper.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        cardHeader.frame = CGRectMake(0, 0, w, newH);
        oldHeader.frame = CGRectMake(0, newH, w, oldH);
        [wrapper addSubview:cardHeader];
        [wrapper addSubview:oldHeader];
        tv.tableHeaderView = wrapper;
    } else {
        tv.tableHeaderView = cardHeader;
    }
}

#pragma mark - Hooks

static void DAI_Hook_LP_ViewDidLoad(id self, SEL _cmd) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    [DAILongPressInjector attachToPanelIfNeeded:(UIViewController *)self];
}

static void DAI_Hook_LP_ViewWillAppear(id self, SEL _cmd, BOOL animated) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    [DAILongPressInjector attachToPanelIfNeeded:(UIViewController *)self];
}

static void DAI_Hook_LP_ViewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    [DAILongPressInjector attachToPanelIfNeeded:(UIViewController *)self];
}

@implementation DAILongPressInjector

+ (void)install {
    if (gDAILongPressInstalled) return;
    gDAILongPressInstalled = YES;

    NSInteger hooked = 0;
    for (NSString *clsName in @[@"AWELongPressPanelTableViewController",
                                @"AWELongPressPanelViewController",
                                @"AWELongPressPanelContainerViewController"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        if (DAISafeSwizzleAllowInherited(cls, @selector(viewDidLoad), NO, 'v', "", (IMP)DAI_Hook_LP_ViewDidLoad)) hooked++;
        if (DAISafeSwizzleAllowInherited(cls, @selector(viewWillAppear:), NO, 'v', "B", (IMP)DAI_Hook_LP_ViewWillAppear)) hooked++;
        if (DAISafeSwizzleAllowInherited(cls, @selector(viewDidAppear:), NO, 'v', "B", (IMP)DAI_Hook_LP_ViewDidAppear)) hooked++;
    }
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"长按快捷卡片挂载完成（命中 %ld 项）", (long)hooked]];
}

+ (void)attachToPanelIfNeeded:(UIViewController *)vc {
    if (!DAILPViewControllerIsLongPressPanel(vc)) return;
    if (!vc.isViewLoaded || !vc.view) return;

    UITableView *tv = DAILPFindTableViewInView(vc.view);
    if (tv) {
        DAILPInjectIntoTableView(tv, vc);
    } else {
        // Retry briefly after child tableView finishes mounting
        __weak UIViewController *weakVC = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!weakVC || !weakVC.isViewLoaded) return;
            UITableView *tv2 = DAILPFindTableViewInView(weakVC.view);
            if (tv2) DAILPInjectIntoTableView(tv2, weakVC);
        });
    }
}

@end
