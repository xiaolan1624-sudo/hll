#import "DAIGlassTheme.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIPlaybackEnhance.h"
#import "DAIVideoExtractor.h"
#import "DAIJokerProfile.h"
#import <objc/runtime.h>
#import <objc/message.h>

static const NSInteger kDAIGlassPillTag = 0x484A474C; // 'HJGL'
static const NSInteger kDAIGlassSurfaceTag = 0x484A4753; // 'HJGS'
static const NSInteger kDAIHostWallpaperTag = 0x51444E57; // 'QDNW'
static const char kDAIBottomBarHiddenByUsKey = 0;
static const char kDAIBottomBarOriginalIconKey = 0;
static BOOL gDAIGlassHooksInstalled = NO;
static NSHashTable<UIView *> *gDAIGlassTabBars = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIGlassTabBarLayoutByClass = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIGlassTabBarDidMoveByClass = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIWallpaperLayoutByClass = nil;
static NSString *gDAILastBottomBarSnapshot = nil;
static BOOL gDAIBottomBarLoggedOnce = NO;

static void DAIGlassInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gDAIGlassTabBars = [NSHashTable weakObjectsHashTable];
        gOrigDAIGlassTabBarLayoutByClass = [NSMutableDictionary dictionary];
        gOrigDAIGlassTabBarDidMoveByClass = [NSMutableDictionary dictionary];
        gOrigDAIWallpaperLayoutByClass = [NSMutableDictionary dictionary];
    });
}

static IMP DAIGlassPreviousTabBarIMP(NSMutableDictionary<NSString *, NSValue *> *map, id instance) {
    Class cls = object_getClass(instance);
    while (cls) {
        NSValue *value = map[NSStringFromClass(cls)];
        if (value) return (IMP)value.pointerValue;
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

static IMP DAIWallpaperPreviousIMP(id instance) {
    Class cls = object_getClass(instance);
    while (cls) {
        NSValue *value = gOrigDAIWallpaperLayoutByClass[NSStringFromClass(cls)];
        if (value) return (IMP)value.pointerValue;
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

#pragma mark - Native UIGlassEffect (iOS 26/27+) & Optical Blur Fallback

static UIVisualEffect *DAIGlassCreateEffect(NSInteger materialStyle) {
    // 使用高可读系统深色磨砂材质，避免 iOS 26/27 纯透明 UIGlassEffect 导致底栏“消失”和文字透底看不清
    UIBlurEffectStyle blurStyle = UIBlurEffectStyleSystemChromeMaterialDark;
    NSInteger appearance = [DAIConfig shared].glassAppearanceMode;
    if (appearance == 1) {
        NSArray<NSNumber *> *lightStyles = @[@(UIBlurEffectStyleSystemUltraThinMaterialLight), @(UIBlurEffectStyleSystemThinMaterialLight), @(UIBlurEffectStyleSystemMaterialLight), @(UIBlurEffectStyleSystemChromeMaterialLight)];
        blurStyle = (UIBlurEffectStyle)[lightStyles[(NSUInteger)MAX(0, MIN(3, materialStyle))] integerValue];
    } else {
        NSArray<NSNumber *> *darkStyles = @[@(UIBlurEffectStyleSystemUltraThinMaterialDark), @(UIBlurEffectStyleSystemThinMaterialDark), @(UIBlurEffectStyleSystemMaterialDark), @(UIBlurEffectStyleSystemChromeMaterialDark)];
        blurStyle = (UIBlurEffectStyle)[darkStyles[(NSUInteger)MAX(0, MIN(3, materialStyle))] integerValue];
    }
    return [UIBlurEffect effectWithStyle:blurStyle];
}

static void DAICollectTextsInView(UIView *v, NSInteger depth, NSMutableArray<NSString *> *out) {
    if (!v || depth > 5) return;
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)v).text;
        if (t.length > 0) [out addObject:t];
    } else if ([v isKindOfClass:[UIButton class]]) {
        NSString *t = [((UIButton *)v) titleForState:UIControlStateNormal];
        if (t.length > 0) [out addObject:t];
    }
    if (v.accessibilityLabel.length > 0) [out addObject:v.accessibilityLabel];
    for (UIView *sub in v.subviews) {
        DAICollectTextsInView(sub, depth + 1, out);
    }
}

static void DAIBottomBarHideRedDotsInView(UIView *v, BOOL hide, NSInteger depth) {
    if (!v || depth > 5) return;
    for (UIView *sub in v.subviews) {
        if (sub.tag == kDAIGlassPillTag) continue;
        NSString *clsLow = NSStringFromClass([sub class]).lowercaseString;
        BOOL looksLikeBadge = ([clsLow containsString:@"badge"] || [clsLow containsString:@"reddot"] ||
                               [clsLow containsString:@"unread"] || [clsLow containsString:@"remind"]);
        if (!looksLikeBadge && sub.bounds.size.width > 3.0 && sub.bounds.size.width <= 24.0 &&
            sub.bounds.size.height > 3.0 && sub.bounds.size.height <= 24.0 && sub.layer.cornerRadius >= 3.0) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if (sub.backgroundColor && [sub.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                if (a > 0.7 && r > 0.72 && g < 0.35 && b < 0.35) looksLikeBadge = YES;
            }
        }
        if (looksLikeBadge) {
            if (hide) {
                objc_setAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                sub.hidden = YES;
            } else if ([objc_getAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey) boolValue]) {
                sub.hidden = NO;
                objc_setAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else {
            DAIBottomBarHideRedDotsInView(sub, hide, depth + 1);
        }
    }
}

static void DAIBottomBarSetIconInTree(UIView *view, UIImage *icon, BOOL enabled, NSInteger depth) {
    if (!view || depth > 5) return;
    UIImage *original = objc_getAssociatedObject(view, &kDAIBottomBarOriginalIconKey);
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        UIImage *current = [button imageForState:UIControlStateNormal];
        if (!original && current) {
            original = current;
            objc_setAssociatedObject(view, &kDAIBottomBarOriginalIconKey, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (enabled && icon) [button setImage:icon forState:UIControlStateNormal];
        else if (original) [button setImage:original forState:UIControlStateNormal];
        return;
    }
    if ([view isKindOfClass:[UIImageView class]]) {
        UIImageView *imageView = (UIImageView *)view;
        if (!original && imageView.image) {
            original = imageView.image;
            objc_setAssociatedObject(view, &kDAIBottomBarOriginalIconKey, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (enabled && icon) imageView.image = icon;
        else if (original) imageView.image = original;
        return;
    }
    for (UIView *sub in view.subviews) DAIBottomBarSetIconInTree(sub, icon, enabled, depth + 1);
}

static void DAIGlassApplyBottomBarCleaner(UIView *bar) {
    if (![bar isKindOfClass:[UIView class]]) return;
    CGFloat barW = bar.bounds.size.width;
    if (barW < 180.0) return;

    DAIConfig *cfg = [DAIConfig shared];
    BOOL enabled = cfg.bottomBarCleanerEnabled;

    // 扫描底栏按钮项（忽略背景/毛玻璃/分割线，兼容子容器包装）
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    void (^collectCandidates)(UIView *, NSInteger) = ^(UIView *parent, NSInteger depth) {
        if (depth > 2) return;
        for (UIView *sub in parent.subviews) {
            if (sub.tag == kDAIGlassPillTag || [sub isKindOfClass:[UIVisualEffectView class]]) continue;
            NSString *cls = NSStringFromClass([sub class]);
            NSString *low = cls.lowercaseString;
            if ([low containsString:@"background"] || [low containsString:@"skin"] || [low containsString:@"blur"] || [low containsString:@"line"] || [low containsString:@"shadow"]) {
                continue;
            }
            CGFloat w = sub.bounds.size.width;
            CGFloat h = sub.bounds.size.height;
            if (w >= 24.0 && w <= barW * 0.45 && h >= 22.0) {
                [candidates addObject:sub];
            } else if (w > barW * 0.65 && h >= 28.0 && sub.subviews.count >= 3 && depth < 2) {
                // TabBar 内部可能多包一层 containerView
                for (UIView *inner in sub.subviews) {
                    CGFloat iw = inner.bounds.size.width;
                    CGFloat ih = inner.bounds.size.height;
                    if (iw >= 24.0 && iw <= barW * 0.45 && ih >= 22.0) {
                        [candidates addObject:inner];
                    }
                }
            }
        }
    };
    collectCandidates(bar, 0);

    if (candidates.count < 2) return;

    // 按中心 X 从左到右排序，确保重排后不乱序
    [candidates sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX(a.frame);
        CGFloat bx = CGRectGetMidX(b.frame);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSMutableArray<NSString *> *snapParts = [NSMutableArray array];
    NSMutableArray<UIView *> *visibleAfter = [NSMutableArray array];
    BOOL anyHiddenByUs = NO;

    for (NSUInteger i = 0; i < candidates.count; i++) {
        UIView *btn = candidates[i];
        NSString *cls = NSStringFromClass([btn class]);
        NSString *clsLow = cls.lowercaseString;
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        DAICollectTextsInView(btn, 0, texts);
        NSString *joined = [[texts componentsJoinedByString:@"|"] lowercaseString];

        [snapParts addObject:[NSString stringWithFormat:@"%@[%@]", cls, texts.firstObject ?: @"无文字"]];

        BOOL isHome = ([joined containsString:@"首页"] || [clsLow containsString:@"homepage"]);
        BOOL isMe = ([joined containsString:@"我"] && ![joined containsString:@"朋友"] && ![joined containsString:@"消息"]);
        BOOL isPlus = ([clsLow containsString:@"plus"] || [clsLow containsString:@"shoot"] || [clsLow containsString:@"camera"] ||
                       [clsLow containsString:@"publish"] || [clsLow containsString:@"record"] || [clsLow containsString:@"addbutton"] ||
                       [joined containsString:@"拍摄"] || [joined containsString:@"发布"] ||
                       (texts.count == 0 && candidates.count >= 4 && i == candidates.count / 2));

        BOOL isKnownDouyinButton = [cls containsString:@"AWENormalModeTabBarGeneralButton"] ||
                                   [cls containsString:@"AWENormalModeTabBarGeneralPlusInnerButton"];
        if (isKnownDouyinButton) {
            NSString *symbol = nil;
            if (isPlus) symbol = @"plus";
            else if (isHome) symbol = @"house.fill";
            else if (isMe) symbol = @"person.crop.circle.fill";
            else if ([joined containsString:@"朋友"] || [clsLow containsString:@"friend"]) symbol = @"person.2.fill";
            else if ([joined containsString:@"消息"] || [clsLow containsString:@"message"]) symbol = @"bubble.left.and.bubble.right.fill";
            else if ([joined containsString:@"商城"] || [clsLow containsString:@"mall"] || [clsLow containsString:@"shop"]) symbol = @"bag.fill";
            UIImage *replacement = symbol.length ? [UIImage systemImageNamed:symbol] : nil;
            DAIBottomBarSetIconInTree(btn, replacement, cfg.bottomBarReplaceIcons, 0);
        }

        BOOL shouldHide = NO;
        if (enabled && !isHome && !isMe) {
            if (cfg.bottomBarHideShop && ([joined containsString:@"商城"] || [clsLow containsString:@"mall"] || [clsLow containsString:@"shop"] || [clsLow containsString:@"ecom"])) shouldHide = YES;
            if (cfg.bottomBarHideNearby && ([joined containsString:@"同城"] || [joined containsString:@"团购"] || [clsLow containsString:@"nearby"])) shouldHide = YES;
            if (cfg.bottomBarHideFriends && ([joined containsString:@"朋友"] || [clsLow containsString:@"friend"])) shouldHide = YES;
            if (cfg.bottomBarHideMessage && ([joined containsString:@"消息"] || [clsLow containsString:@"message"] || [clsLow containsString:@"inbox"])) shouldHide = YES;
            if (cfg.bottomBarHideShootPlus && isPlus) shouldHide = YES;
        }

        if (shouldHide) {
            objc_setAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            btn.hidden = YES;
            anyHiddenByUs = YES;
        } else {
            if ([objc_getAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey) boolValue]) {
                btn.hidden = NO;
                objc_setAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!btn.hidden) [visibleAfter addObject:btn];
        }
    }

    DAIBottomBarHideRedDotsInView(bar, (enabled && cfg.bottomBarHideRedDot), 0);

    // 若隐藏了部分底栏按钮，把剩余按钮均匀重排消除空洞
    if (enabled && anyHiddenByUs && visibleAfter.count >= 2) {
        UIView *commonParent = visibleAfter.firstObject.superview;
        BOOL sameParent = (commonParent != nil);
        for (UIView *v in visibleAfter) {
            if (v.superview != commonParent) { sameParent = NO; break; }
        }
        if (sameParent && commonParent.bounds.size.width > 120.0) {
            CGFloat totalW = commonParent.bounds.size.width;
            CGFloat slotW = floor(totalW / (CGFloat)visibleAfter.count);
            for (NSUInteger i = 0; i < visibleAfter.count; i++) {
                UIView *v = visibleAfter[i];
                CGRect f = v.frame;
                f.origin.x = floor((CGFloat)i * slotW);
                f.size.width = (i == visibleAfter.count - 1) ? (totalW - f.origin.x) : slotW;
                v.frame = f;
            }
        }
    }

    gDAILastBottomBarSnapshot = [NSString stringWithFormat:@"%@ (%lu 项): %@",
                                 NSStringFromClass([bar class]),
                                 (unsigned long)candidates.count,
                                 [snapParts componentsJoinedByString:@" , "]];
    if (!gDAIBottomBarLoggedOnce) {
        gDAIBottomBarLoggedOnce = YES;
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"底栏探测命中：%@", gDAILastBottomBarSnapshot]];
    }
}

static BOOL DAIHostVCIsWallpaperTarget(NSString *className) {
    if ([className hasPrefix:@"DAI"]) return NO;
    NSString *low = className.lowercaseString;
    return [low containsString:@"profile"] || [low containsString:@"userhome"] ||
           [low containsString:@"immessage"] || [low containsString:@"messagelist"] ||
           [low containsString:@"messagebase"];
}

static void DAIApplyCustomWallpaperToViewController(UIViewController *vc) {
    if (![vc isKindOfClass:[UIViewController class]] || !vc.isViewLoaded) return;
    NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"dai_v103_custom_wallpaper_path"];
    UIImage *image = path.length > 0 ? [UIImage imageWithContentsOfFile:path] : nil;
    UIView *root = vc.view;
    UIView *old = [root viewWithTag:kDAIHostWallpaperTag];
    if (!image) {
        [old removeFromSuperview];
        return;
    }
    UIImageView *wallpaper = [old isKindOfClass:[UIImageView class]] ? (UIImageView *)old : nil;
    if (!wallpaper) {
        wallpaper = [[UIImageView alloc] initWithFrame:root.bounds];
        wallpaper.tag = kDAIHostWallpaperTag;
        wallpaper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        wallpaper.contentMode = UIViewContentModeScaleAspectFill;
        wallpaper.clipsToBounds = YES;
        wallpaper.userInteractionEnabled = NO;
        [root insertSubview:wallpaper atIndex:0];
    }
    wallpaper.image = image;
    wallpaper.alpha = 0.32;
    root.backgroundColor = [UIColor clearColor];
    [root sendSubviewToBack:wallpaper];
}

static void DAI_Hook_HostWallpaperViewDidLayout(id self, SEL _cmd) {
    IMP orig = DAIWallpaperPreviousIMP(self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIViewController class]]) return;
    if (!DAIHostVCIsWallpaperTarget(NSStringFromClass([self class]))) return;
    DAIApplyCustomWallpaperToViewController((UIViewController *)self);
}

static void DAIGlassUpdateTabBarAppearance(UIView *bar) {
    if (![bar isKindOfClass:[UIView class]]) return;
    DAIGlassApplyBottomBarCleaner(bar);
    DAIConfig *cfg = [DAIConfig shared];
    BOOL wantPill = (cfg.glassThemeEnabled && cfg.glassTabBarEnabled);
    UIView *pill = [bar viewWithTag:kDAIGlassPillTag];

    if (!wantPill) {
        [pill removeFromSuperview];
        return;
    }

    UIVisualEffectView *glassView = nil;
    if ([pill isKindOfClass:[UIVisualEffectView class]]) {
        glassView = (UIVisualEffectView *)pill;
        glassView.effect = DAIGlassCreateEffect(cfg.glassMaterialStyle);
    } else {
        [pill removeFromSuperview];
        glassView = [DAIGlassTheme makeGlassEffectViewWithCornerRadius:22.0 style:cfg.glassMaterialStyle];
        glassView.tag = kDAIGlassPillTag;
        glassView.userInteractionEnabled = NO;
        [bar insertSubview:glassView atIndex:0];
    }

    CGFloat w = bar.bounds.size.width;
    CGFloat h = bar.bounds.size.height;
    if (w > 40.0 && h > 20.0) {
        CGFloat safeBottom = bar.safeAreaInsets.bottom;
        CGFloat pillH = MIN(56.0, MAX(44.0, h - safeBottom - 6.0));
        CGFloat pillY = MAX(2.0, (h - safeBottom - pillH) * 0.5);
        glassView.frame = CGRectMake(12.0, pillY, w - 24.0, pillH);
        glassView.layer.cornerRadius = pillH * 0.5;
    }
    CGFloat opacity = (CGFloat)MAX(0.80, MIN(0.96, cfg.glassOpacityLevel));
    glassView.alpha = opacity;
    // 保留清晰可见的深色磨砂胶囊，不再把底栏整个刷透明导致文字撞车
    glassView.contentView.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.78];
}

static void DAI_Hook_GlassTabBarLayout(id self, SEL _cmd) {
    DAIGlassInitOnce();
    IMP orig = DAIGlassPreviousTabBarIMP(gOrigDAIGlassTabBarLayoutByClass, self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIView class]]) return;
    DAIGlassInitOnce();
    [gDAIGlassTabBars addObject:(UIView *)self];
    DAIGlassUpdateTabBarAppearance((UIView *)self);
}

static void DAI_Hook_GlassTabBarDidMove(id self, SEL _cmd) {
    DAIGlassInitOnce();
    IMP orig = DAIGlassPreviousTabBarIMP(gOrigDAIGlassTabBarDidMoveByClass, self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIView class]]) return;
    DAIGlassInitOnce();
    [gDAIGlassTabBars addObject:(UIView *)self];
    DAIGlassUpdateTabBarAppearance((UIView *)self);
}

#pragma mark - Liquid Glass Settings Controller

@interface DAIGlassSettingsVC : UITableViewController
@property (nonatomic, strong) UIVisualEffectView *previewGlass;
@property (nonatomic, strong) UILabel *previewTitleLabel;
@property (nonatomic, strong) UILabel *previewSubLabel;
@property (nonatomic, strong) CAGradientLayer *previewGradientLayer;
@end

@implementation DAIGlassSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"琉璃液态主题";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self buildLivePreviewHeader];
}

- (void)buildLivePreviewHeader {
    CGFloat w = MAX(1.0, self.tableView.bounds.size.width);
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 126.0)];
    container.backgroundColor = [UIColor clearColor];

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = CGRectMake(16.0, 10.0, w - 32.0, 106.0);
    grad.cornerRadius = 18.0;
    grad.colors = @[
        (id)[UIColor colorWithRed:0.14 green:0.19 blue:0.32 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.34 green:0.20 blue:0.12 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.10 green:0.22 blue:0.26 alpha:1.0].CGColor
    ];
    grad.startPoint = CGPointMake(0, 0);
    grad.endPoint = CGPointMake(1, 1);
    [container.layer addSublayer:grad];
    self.previewGradientLayer = grad;

    DAIConfig *cfg = [DAIConfig shared];
    UIVisualEffectView *gv = [DAIGlassTheme makeGlassEffectViewWithCornerRadius:16.0 style:cfg.glassMaterialStyle];
    gv.frame = CGRectMake(28.0, 22.0, w - 56.0, 82.0);
    gv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [container addSubview:gv];
    self.previewGlass = gv;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 16.0, gv.bounds.size.width - 32.0, 24.0)];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    t.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    t.textColor = [UIColor whiteColor];
    [gv.contentView addSubview:t];
    self.previewTitleLabel = t;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 44.0, gv.bounds.size.width - 32.0, 20.0)];
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    sub.textColor = [UIColor colorWithWhite:0.92 alpha:0.85];
    [gv.contentView addSubview:sub];
    self.previewSubLabel = sub;

    self.tableView.tableHeaderView = container;
    [self updateLivePreview];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (!header || width <= 0.0) return;
    if (fabs(header.frame.size.width - width) > 0.5) {
        CGRect f = header.frame;
        f.size.width = width;
        header.frame = f;
        self.tableView.tableHeaderView = header;
    }
    self.previewGradientLayer.frame = CGRectMake(16.0, 10.0, MAX(0.0, width - 32.0), 106.0);
    self.previewGlass.frame = CGRectMake(28.0, 22.0, MAX(0.0, width - 56.0), 82.0);
    self.previewTitleLabel.frame = CGRectMake(16.0, 16.0, MAX(0.0, self.previewGlass.bounds.size.width - 32.0), 24.0);
    self.previewSubLabel.frame = CGRectMake(16.0, 44.0, MAX(0.0, self.previewGlass.bounds.size.width - 32.0), 20.0);
}

- (void)updateLivePreview {
    DAIConfig *cfg = [DAIConfig shared];
    self.previewGlass.effect = DAIGlassCreateEffect(cfg.glassMaterialStyle);
    self.previewGlass.alpha = (CGFloat)MAX(0.15, MIN(0.95, cfg.glassOpacityLevel));
    NSString *engine = [DAIGlassTheme supportsNativeLiquidGlass] ? @"iOS 原生 UIGlassEffect 液态引擎" : @"光学磨砂玻璃引擎";
    self.previewTitleLabel.text = cfg.glassThemeEnabled ? @"✦ 琉璃液态材质 · 实时预览" : @"琉璃液态主题（未开启）";
    self.previewSubLabel.text = [NSString stringWithFormat:@"%@ · 透明度 %.0f%%", engine, cfg.glassOpacityLevel * 100.0];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"液态玻璃总控与底栏联动";
    if (section == 1) return @"材质风格与通透度";
    return @"覆盖范围";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"在 iOS 26/27 设备上自动启用原生 UIGlassEffect，低版本自动降级为光学磨砂；建议同时开启「首页全屏透明底栏联动」。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"启用琉璃液态主题";
            cell.detailTextLabel.text = [DAIGlassTheme supportsNativeLiquidGlass] ? @"已检测到原生液态玻璃 API" : @"自动使用光学磨砂质感";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassThemeEnabled target:self action:@selector(toggleMaster:)];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"底栏悬浮液态药丸";
            cell.detailTextLabel.text = @"抖音底部导航栏改为悬浮圆角液态玻璃条";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassTabBarEnabled target:self action:@selector(toggleTabBarPill:)];
        } else {
            cell.textLabel.text = @"首页全屏透明底栏联动";
            cell.detailTextLabel.text = @"视频画面铺满底栏下方，文案与进度条稳居上方";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.playbackHomeFullscreen target:self action:@selector(toggleFullscreenTabBar:)];
        }
        return cell;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"液态材质风格";
            NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
            NSInteger idx = MAX(0, MIN(3, cfg.glassMaterialStyle));
            cell.detailTextLabel.text = styles[(NSUInteger)idx];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"明暗外观模式";
            NSArray *modes = @[@"跟随系统", @"浅色通透", @"深色琉璃"];
            NSInteger idx = MAX(0, MIN(2, cfg.glassAppearanceMode));
            cell.detailTextLabel.text = modes[(NSUInteger)idx];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = [NSString stringWithFormat:@"玻璃不透明度 %.0f%%", cfg.glassOpacityLevel * 100.0];
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150.0, 32.0)];
        slider.minimumValue = 0.20f;
        slider.maximumValue = 0.95f;
        slider.value = (float)cfg.glassOpacityLevel;
        slider.minimumTrackTintColor = [DAITheme amberAccent];
        [slider addTarget:self action:@selector(opacityChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.row == 0) {
        cell.textLabel.text = @"消息页液态氛围";
        cell.detailTextLabel.text = @"对私信/消息列表应用柔和通透层次";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassMessagePageEnabled target:self action:@selector(toggleMsgGlass:)];
    } else {
        cell.textLabel.text = @"个人主页液态氛围";
        cell.detailTextLabel.text = @"对个人主页卡片与工具条应用琉璃质感";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassProfilePageEnabled target:self action:@selector(toggleProfGlass:)];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 0) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择液态材质风格" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
        for (NSInteger i = 0; i < (NSInteger)styles.count; i++) {
            [sheet addAction:[UIAlertAction actionWithTitle:styles[(NSUInteger)i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].glassMaterialStyle = i;
                [DAIGlassTheme refreshAllVisibleTargets];
                [self updateLivePreview];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择明暗外观模式" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *modes = @[@"跟随系统", @"浅色通透", @"深色琉璃"];
        for (NSInteger i = 0; i < (NSInteger)modes.count; i++) {
            [sheet addAction:[UIAlertAction actionWithTitle:modes[(NSUInteger)i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].glassAppearanceMode = i;
                [DAIGlassTheme refreshAllVisibleTargets];
                [self updateLivePreview];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
    }
}

- (void)toggleMaster:(UISwitch *)sw {
    [DAIConfig shared].glassThemeEnabled = sw.on;
    if (sw.on) [DAIGlassTheme installIfEnabled];
    [DAIGlassTheme refreshAllVisibleTargets];
    [self updateLivePreview];
}

- (void)toggleTabBarPill:(UISwitch *)sw {
    [DAIConfig shared].glassTabBarEnabled = sw.on;
    if (sw.on && ![DAIConfig shared].glassThemeEnabled) {
        [DAIConfig shared].glassThemeEnabled = YES;
        [DAIGlassTheme installIfEnabled];
    }
    [DAIGlassTheme refreshAllVisibleTargets];
    [self updateLivePreview];
    [self.tableView reloadData];
}

- (void)toggleFullscreenTabBar:(UISwitch *)sw {
    [DAIConfig shared].playbackHomeFullscreen = sw.on;
    [DAIPlaybackEnhance syncLiveUIWithConfig];
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleMsgGlass:(UISwitch *)sw {
    [DAIConfig shared].glassMessagePageEnabled = sw.on;
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleProfGlass:(UISwitch *)sw {
    [DAIConfig shared].glassProfilePageEnabled = sw.on;
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)opacityChanged:(UISlider *)slider {
    [DAIConfig shared].glassOpacityLevel = slider.value;
    [self updateLivePreview];
    [DAIGlassTheme refreshAllVisibleTargets];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:1]];
    if (cell) {
        cell.textLabel.text = [NSString stringWithFormat:@"玻璃不透明度 %.0f%%", slider.value * 100.0];
    }
}

@end

#pragma mark - Custom Profile Stats Settings Controller

@interface DAICustomProfileStatsVC : UITableViewController
@end

@implementation DAICustomProfileStatsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"主页数据自定义";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"开关（仅影响本机显示）";
    if (section == 1) return @"自定义获赞 / 关注 / 粉丝 / 灯牌";
    return @"更多资料模拟";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) return @"填写纯数字（如 128000），修改后切回「我」主页即可生效，不影响服务器真实数据。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 4;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"启用主页数据自定义";
        cell.detailTextLabel.text = @"原生替换本人主页获赞、关注、粉丝数";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.customProfileStatsEnabled target:self action:@selector(toggleStats:)];
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"获赞数";
            cell.detailTextLabel.text = cfg.customProfileLikesText.length > 0 ? cfg.customProfileLikesText : @"未设置";
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"关注数";
            cell.detailTextLabel.text = cfg.customProfileFollowingText.length > 0 ? cfg.customProfileFollowingText : @"未设置";
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"粉丝数";
            cell.detailTextLabel.text = cfg.customProfileFollowersText.length > 0 ? cfg.customProfileFollowersText : @"未设置";
        } else {
            cell.textLabel.text = @"粉丝团灯牌等级";
            cell.detailTextLabel.text = cfg.customProfileFanLevel > 0 ? [NSString stringWithFormat:@"Lv.%ld", (long)cfg.customProfileFanLevel] : @"原版";
        }
    } else {
        cell.textLabel.text = @"打开完整「伪装主页」资料编辑器";
        cell.detailTextLabel.text = @"昵称 / 抖音号 / 简介 / IP / 头像";
    }
    return cell;
}

- (void)toggleStats:(UISwitch *)sw {
    [DAIConfig shared].customProfileStatsEnabled = sw.on;
    [DAIJokerProfile syncWithConfig];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2) {
        [DAIJokerProfile promptTargetInputFromViewController:self onActivated:nil];
        return;
    }
    if (indexPath.section != 1) return;
    DAIConfig *cfg = [DAIConfig shared];
    NSArray *titles = @[@"设置获赞数", @"设置关注数", @"设置粉丝数", @"设置粉丝团等级（0=原版, 1~99）"];
    NSArray *curVals = @[
        cfg.customProfileLikesText ?: @"",
        cfg.customProfileFollowingText ?: @"",
        cfg.customProfileFollowersText ?: @"",
        cfg.customProfileFanLevel > 0 ? [NSString stringWithFormat:@"%ld", (long)cfg.customProfileFanLevel] : @""
    ];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:titles[(NSUInteger)indexPath.row]
                                                                message:@"请输入纯数字，留空则恢复原版显示。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeNumberPad;
        tf.text = curVals[(NSUInteger)indexPath.row];
        tf.placeholder = @"例如 88888";
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *val = [al.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (indexPath.row == 0) cfg.customProfileLikesText = val;
        else if (indexPath.row == 1) cfg.customProfileFollowingText = val;
        else if (indexPath.row == 2) cfg.customProfileFollowersText = val;
        else cfg.customProfileFanLevel = MAX(0, MIN(99, [val integerValue]));
        if (val.length > 0 && !cfg.customProfileStatsEnabled) {
            cfg.customProfileStatsEnabled = YES;
        }
        [DAIJokerProfile syncWithConfig];
        [self.tableView reloadData];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

@end

#pragma mark - Bottom Navigation Bar Cleaner Settings Controller

@interface DAIBottomBarCleanerSettingsVC : UITableViewController
@end

@implementation DAIBottomBarCleanerSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"底栏按钮隐藏";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"底栏净化总控" : @"选择要隐藏的底部按钮（自动均分剩余间距）";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return [NSString stringWithFormat:@"永久保护「首页」与「我」防止误藏。\n当前底栏实测：%@", [DAIGlassTheme bottomBarDiagnosticSnapshot]];
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : 7;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 0) {
        cell.textLabel.text = @"启用底部导航栏净化";
        cell.detailTextLabel.text = @"开启后下方勾选的底栏按钮实时隐藏并重排";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarCleanerEnabled target:self action:@selector(toggleMaster:)];
        return cell;
    }
    if (indexPath.row == 0) {
        cell.textLabel.text = @"隐藏「商城」按钮";
        cell.detailTextLabel.text = @"移除底栏电商商城入口";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideShop target:self action:@selector(toggleShop:)];
    } else if (indexPath.row == 1) {
        cell.textLabel.text = @"隐藏「同城 / 团购」按钮";
        cell.detailTextLabel.text = @"移除同城或团购底栏入口";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideNearby target:self action:@selector(toggleNearby:)];
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"隐藏「朋友」按钮";
        cell.detailTextLabel.text = @"移除底栏朋友 Tab";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideFriends target:self action:@selector(toggleFriends:)];
    } else if (indexPath.row == 3) {
        cell.textLabel.text = @"隐藏中间「+ 拍摄」按钮";
        cell.detailTextLabel.text = @"隐藏发布拍摄加号，防止刷视频误触打开相机";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideShootPlus target:self action:@selector(togglePlus:)];
    } else if (indexPath.row == 4) {
        cell.textLabel.text = @"隐藏「消息」按钮";
        cell.detailTextLabel.text = @"纯刷视频模式下可隐藏私信 Tab";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideMessage target:self action:@selector(toggleMsg:)];
    } else if (indexPath.row == 5) {
        cell.textLabel.text = @"隐藏底栏未读红点与角标";
        cell.detailTextLabel.text = @"清理底栏所有红点提示";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideRedDot target:self action:@selector(toggleRedDot:)];
    } else {
        cell.textLabel.text = @"替换为清晰简洁的底栏图标";
        cell.detailTextLabel.text = @"仅替换识别到的 41.6.0 底栏按钮图标";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarReplaceIcons target:self action:@selector(toggleIcons:)];
    }
    return cell;
}

- (void)applyAndReload {
    [DAIGlassTheme installIfEnabled];
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleMaster:(UISwitch *)sw { [DAIConfig shared].bottomBarCleanerEnabled = sw.on; [self applyAndReload]; }
- (void)toggleShop:(UISwitch *)sw { [DAIConfig shared].bottomBarHideShop = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleNearby:(UISwitch *)sw { [DAIConfig shared].bottomBarHideNearby = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleFriends:(UISwitch *)sw { [DAIConfig shared].bottomBarHideFriends = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)togglePlus:(UISwitch *)sw { [DAIConfig shared].bottomBarHideShootPlus = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleMsg:(UISwitch *)sw { [DAIConfig shared].bottomBarHideMessage = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleRedDot:(UISwitch *)sw { [DAIConfig shared].bottomBarHideRedDot = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleIcons:(UISwitch *)sw { [DAIConfig shared].bottomBarReplaceIcons = sw.on; [self applyAndReload]; [self.tableView reloadData]; }

@end

#pragma mark - DAIGlassTheme Public Implementation

@implementation DAIGlassTheme

+ (BOOL)supportsNativeLiquidGlass {
    return NSClassFromString(@"UIGlassEffect") != Nil;
}

+ (UIVisualEffectView *)makeGlassEffectViewWithCornerRadius:(CGFloat)radius style:(NSInteger)materialStyle {
    UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:DAIGlassCreateEffect(materialStyle)];
    ev.contentView.backgroundColor = [UIColor colorWithRed:0.085 green:0.095 blue:0.128 alpha:0.86];
    ev.layer.cornerRadius = radius;
    ev.layer.masksToBounds = YES;
    ev.layer.borderWidth = 0.8;
    ev.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    return ev;
}

+ (void)applyGlassSurfaceToView:(UIView *)view cornerRadius:(CGFloat)radius {
    if (!view) return;
    UIView *existing = [view viewWithTag:kDAIGlassSurfaceTag];
    if (existing) [existing removeFromSuperview];
    UIVisualEffectView *gv = [self makeGlassEffectViewWithCornerRadius:radius style:[DAIConfig shared].glassMaterialStyle];
    gv.tag = kDAIGlassSurfaceTag;
    gv.frame = view.bounds;
    gv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gv.userInteractionEnabled = NO;
    [view insertSubview:gv atIndex:0];
}

+ (void)installIfEnabled {
    DAIGlassInitOnce();
    [self syncCustomWallpaper];
    if (gDAIGlassHooksInstalled) {
        [self refreshAllVisibleTargets];
        return;
    }
    gDAIGlassHooksInstalled = YES;
    NSInteger hooked = 0;
    NSArray<NSString *> *barClasses = NSClassFromString(@"AWENormalModeTabBar") ? @[@"AWENormalModeTabBar"] : @[@"AWETabBar"];
    for (NSString *clsName in barClasses) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        IMP prevLayout = DAISafeSwizzleAllowInherited(cls, @selector(layoutSubviews), NO, 'v', "", (IMP)DAI_Hook_GlassTabBarLayout);
        if (prevLayout) {
            gOrigDAIGlassTabBarLayoutByClass[NSStringFromClass(cls)] = [NSValue valueWithPointer:prevLayout];
            hooked++;
        }
        IMP prevDidMove = DAISafeSwizzleAllowInherited(cls, @selector(didMoveToWindow), NO, 'v', "", (IMP)DAI_Hook_GlassTabBarDidMove);
        if (prevDidMove) {
            gOrigDAIGlassTabBarDidMoveByClass[NSStringFromClass(cls)] = [NSValue valueWithPointer:prevDidMove];
            hooked++;
        }
    }
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"琉璃液态主题挂载完成（命中 %ld 项，原生玻璃=%@）",
                                   (long)hooked, [self supportsNativeLiquidGlass] ? @"YES" : @"NO"]];
    [self refreshAllVisibleTargets];
}

+ (void)refreshAllVisibleTargets {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAIGlassInitOnce();
        for (UIView *tb in [gDAIGlassTabBars allObjects]) {
            DAIGlassUpdateTabBarAppearance(tb);
            [tb setNeedsLayout];
        }
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        Class tab1 = NSClassFromString(@"AWENormalModeTabBar");
        Class tab2 = NSClassFromString(@"AWETabBar");
        if (win && (tab1 || tab2)) {
            NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:win];
            while (queue.count > 0) {
                UIView *cur = queue.firstObject;
                [queue removeObjectAtIndex:0];
                if ((tab1 && [cur isKindOfClass:tab1]) || (tab2 && [cur isKindOfClass:tab2])) {
                    [gDAIGlassTabBars addObject:cur];
                    DAIGlassUpdateTabBarAppearance(cur);
                }
                if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
            }
        }
    });
}

+ (void)syncCustomWallpaper {
    DAIGlassInitOnce();
    int classCount = objc_getClassList(NULL, 0);
    if (classCount > 0) {
        Class *classes = (__unsafe_unretained Class *)calloc((size_t)classCount, sizeof(Class));
        int actualCount = objc_getClassList(classes, classCount);
        for (int i = 0; i < actualCount; i++) {
            Class cls = classes[i];
            NSString *name = cls ? NSStringFromClass(cls) : @"";
            if (!DAIHostVCIsWallpaperTarget(name) || ![cls isSubclassOfClass:[UIViewController class]]) continue;
            if (gOrigDAIWallpaperLayoutByClass[name]) continue;
            IMP prev = DAISafeSwizzleAllowInherited(cls, @selector(viewDidLayoutSubviews), NO, 'v', "", (IMP)DAI_Hook_HostWallpaperViewDidLayout);
            if (prev) gOrigDAIWallpaperLayoutByClass[name] = [NSValue valueWithPointer:prev];
        }
        free(classes);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [DAIVideoExtractor activeKeyWindow];
        if (!window) return;
        NSMutableArray<UIViewController *> *queue = [NSMutableArray array];
        if (window.rootViewController) [queue addObject:window.rootViewController];
        while (queue.count > 0) {
            UIViewController *vc = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if (DAIHostVCIsWallpaperTarget(NSStringFromClass([vc class]))) DAIApplyCustomWallpaperToViewController(vc);
            if (vc.presentedViewController) [queue addObject:vc.presentedViewController];
            if ([vc isKindOfClass:[UINavigationController class]]) [queue addObjectsFromArray:((UINavigationController *)vc).viewControllers];
            if ([vc isKindOfClass:[UITabBarController class]]) [queue addObjectsFromArray:((UITabBarController *)vc).viewControllers ?: @[]];
        }
    });
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.glassThemeEnabled) return @"未开启 · 支持原生液态玻璃与悬浮药丸底栏";
    NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
    NSString *st = styles[(NSUInteger)MAX(0, MIN(3, cfg.glassMaterialStyle))];
    return [NSString stringWithFormat:@"已开启 · %@%@", st, cfg.glassTabBarEnabled ? @" · 液态药丸底栏" : @""];
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIGlassSettingsVC alloc] init];
}

+ (UIViewController *)createCustomProfileStatsViewController {
    return [[DAICustomProfileStatsVC alloc] init];
}

+ (NSString *)customProfileStatsSummaryText {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.customProfileStatsEnabled) return @"未开启 · 自定义本人获赞/关注/粉丝/灯牌";
    return [NSString stringWithFormat:@"已开启 · 粉丝 %@ · 获赞 %@",
            cfg.customProfileFollowersText.length > 0 ? cfg.customProfileFollowersText : @"原版",
            cfg.customProfileLikesText.length > 0 ? cfg.customProfileLikesText : @"原版"];
}

+ (UIViewController *)createBottomBarCleanerSettingsViewController {
    return [[DAIBottomBarCleanerSettingsVC alloc] init];
}

+ (NSString *)bottomBarCleanerSummaryText {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.bottomBarCleanerEnabled) return @"未开启 · 可隐藏商城/同城/朋友/+拍摄/消息/红点";
    NSMutableArray *parts = [NSMutableArray array];
    if (cfg.bottomBarHideShop) [parts addObject:@"商城"];
    if (cfg.bottomBarHideNearby) [parts addObject:@"同城"];
    if (cfg.bottomBarHideFriends) [parts addObject:@"朋友"];
    if (cfg.bottomBarHideShootPlus) [parts addObject:@"+拍摄"];
    if (cfg.bottomBarHideMessage) [parts addObject:@"消息"];
    if (cfg.bottomBarHideRedDot) [parts addObject:@"红点"];
    return parts.count > 0
        ? [NSString stringWithFormat:@"已隐藏：%@", [parts componentsJoinedByString:@" / "]]
        : (cfg.bottomBarReplaceIcons ? @"已开启 · 已替换识别到的底栏图标" : @"已开启 · 请选择要隐藏或替换的底栏项");
}

+ (NSString *)bottomBarDiagnosticSnapshot {
    return gDAILastBottomBarSnapshot ?: @"尚未检测到 AWENormalModeTabBar 布局";
}

@end
