#import "DAITheme.h"
#import "DAIConfig.h"

static const NSInteger kDAIGlassBackdropTag = 0x51444E42; // 'QDNB'
static NSString * const kDAIRemoteThemeColorsKey = @"dai_remote_active_theme_colors";

static UIColor * _Nullable DAIColorFromHexString(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]]) return nil;
    NSString *s = [[hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length != 6 && s.length != 8) return nil;
    unsigned long long val = 0;
    if (![[NSScanner scannerWithString:s] scanHexLongLong:&val]) return nil;
    if (s.length == 6) {
        return [UIColor colorWithRed:((val >> 16) & 0xFF) / 255.0
                               green:((val >> 8) & 0xFF) / 255.0
                                blue:(val & 0xFF) / 255.0
                               alpha:1.0];
    }
    return [UIColor colorWithRed:((val >> 24) & 0xFF) / 255.0
                           green:((val >> 16) & 0xFF) / 255.0
                            blue:((val >> 8) & 0xFF) / 255.0
                           alpha:(val & 0xFF) / 255.0];
}

static UIColor * _Nullable DAIRemoteThemeColorForKey(NSString *key) {
    NSDictionary *dict = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDAIRemoteThemeColorsKey];
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    return DAIColorFromHexString(dict[key]);
}

@implementation DAITheme

+ (UIColor *)canvasBg {
    UIColor *remote = DAIRemoteThemeColorForKey(@"background");
    if (remote) return [remote colorWithAlphaComponent:0.90];
    return [UIColor colorWithRed:0.067 green:0.075 blue:0.102 alpha:0.90];
}

+ (UIColor *)cardBg {
    UIColor *remote = DAIRemoteThemeColorForKey(@"surface");
    if (remote) return [remote colorWithAlphaComponent:0.92];
    return [UIColor colorWithRed:0.125 green:0.135 blue:0.172 alpha:0.92];
}

+ (UIColor *)cardHighlightBg {
    return [UIColor colorWithRed:0.185 green:0.198 blue:0.248 alpha:0.94];
}

+ (UIColor *)cardBorder {
    return [UIColor colorWithWhite:1.0 alpha:0.16];
}

+ (UIColor *)amberAccent {
    return DAIRemoteThemeColorForKey(@"accent") ?: [UIColor colorWithRed:0.961 green:0.620 blue:0.043 alpha:1.0];
}

+ (UIColor *)amberSoftBg {
    return [[self amberAccent] colorWithAlphaComponent:0.20];
}

+ (UIColor *)amberLightText {
    return [UIColor colorWithRed:0.988 green:0.847 blue:0.360 alpha:1.0];
}

+ (UIColor *)primaryText {
    return [UIColor colorWithRed:0.985 green:0.990 blue:1.000 alpha:1.0];
}

+ (UIColor *)secondaryText {
    return [UIColor colorWithRed:0.760 green:0.805 blue:0.870 alpha:0.92];
}

+ (UIColor *)emeraldAccent {
    return [UIColor colorWithRed:0.090 green:0.800 blue:0.560 alpha:1.0];
}

+ (UIColor *)coralDanger {
    return [UIColor colorWithRed:0.980 green:0.310 blue:0.420 alpha:1.0];
}

+ (void)attachGlassBackdropToView:(UIView *)container {
    if (!container) return;
    UIView *existing = [container viewWithTag:kDAIGlassBackdropTag];
    if (existing) {
        UIView *veil = [existing viewWithTag:kDAIGlassBackdropTag + 1];
        if (veil) veil.backgroundColor = [self canvasBg];
        return;
    }

    UIView *wrap = [[UIView alloc] initWithFrame:container.bounds];
    wrap.tag = kDAIGlassBackdropTag;
    wrap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    wrap.userInteractionEnabled = NO;
    wrap.backgroundColor = [UIColor clearColor];

    // 采用高可读深色磨砂材质 + 90% 深炭衬底，确保文字在任何背景上都清晰锐利
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    blur.frame = wrap.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [wrap addSubview:blur];

    UIView *tintVeil = [[UIView alloc] initWithFrame:wrap.bounds];
    tintVeil.tag = kDAIGlassBackdropTag + 1;
    tintVeil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tintVeil.backgroundColor = [self canvasBg];
    [wrap addSubview:tintVeil];

    [container insertSubview:wrap atIndex:0];
}

+ (void)applyLiquidGlassBackdropToNavigationController:(nullable UINavigationController *)nav {
    if (!nav) return;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.view.backgroundColor = [UIColor clearColor];
    [self attachGlassBackdropToView:nav.view];

    UINavigationBarAppearance *app = [[UINavigationBarAppearance alloc] init];
    [app configureWithOpaqueBackground];
    app.backgroundColor = [UIColor colorWithRed:0.075 green:0.082 blue:0.110 alpha:0.94];
    app.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    app.titleTextAttributes = @{
        NSForegroundColorAttributeName: [self primaryText],
        NSFontAttributeName: [UIFont boldSystemFontOfSize:17.0]
    };
    nav.navigationBar.standardAppearance = app;
    nav.navigationBar.scrollEdgeAppearance = app;
    nav.navigationBar.compactAppearance = app;
    nav.navigationBar.translucent = YES;
    nav.navigationBar.tintColor = [self amberAccent];
}

+ (void)applyAmberStyleToViewController:(UIViewController *)vc {
    if (!vc) return;
    vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    UINavigationController *nav = vc.navigationController;
    if (nav) {
        [self applyLiquidGlassBackdropToNavigationController:nav];
        vc.view.backgroundColor = [UIColor clearColor];
    } else {
        vc.view.backgroundColor = [UIColor clearColor];
        [self attachGlassBackdropToView:vc.view];
    }
}

+ (void)applyAmberStyleToTableView:(UITableView *)tableView {
    if (!tableView) return;
    tableView.backgroundColor = [UIColor clearColor];
    tableView.backgroundView = nil;
    tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    tableView.tintColor = [self amberAccent];
}

+ (void)styleCell:(UITableViewCell *)cell {
    if (!cell) return;
    cell.backgroundColor = [self cardBg];
    cell.textLabel.textColor = [self primaryText];
    cell.detailTextLabel.textColor = [self secondaryText];
    cell.tintColor = [self amberAccent];
    UIView *selBg = [[UIView alloc] init];
    selBg.backgroundColor = [self cardHighlightBg];
    cell.selectedBackgroundView = selBg;
}

+ (UISwitch *)amberSwitchOn:(BOOL)isOn target:(id)target action:(SEL)action {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = isOn;
    sw.onTintColor = [self amberAccent];
    sw.tintColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    [sw addTarget:target action:action forControlEvents:UIControlEventValueChanged];
    return sw;
}

+ (nullable UIImage *)amberSymbol:(NSString *)symbolName tint:(nullable UIColor *)tint {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
    if (img) {
        return [img imageWithTintColor:(tint ?: [self amberAccent]) renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    return nil;
}

+ (UIView *)buildHubHeroHeaderWithWidth:(CGFloat)width versionText:(NSString *)versionText statusPills:(NSArray<NSString *> *)pills {
    CGFloat w = (width > 120) ? width : [UIScreen mainScreen].bounds.size.width;
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 134)];
    wrap.backgroundColor = [UIColor clearColor];
    wrap.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    CGFloat cardW = MAX(200.0, w - 32.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 12.0, cardW, 114.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [self cardBg];
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 0.8;
    card.layer.borderColor = [self cardBorder].CGColor;
    card.clipsToBounds = YES;
    [wrap addSubview:card];

    UIView *accentBar = [[UIView alloc] initWithFrame:CGRectMake(14.0, 16.0, 4.5, 82.0)];
    accentBar.backgroundColor = [self amberAccent];
    accentBar.layer.cornerRadius = 2.25;
    [card addSubview:accentBar];

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(30.0, 15.0, 180.0, 26.0)];
    titleLbl.text = [NSString stringWithFormat:@"✦ %@", [DAIConfig pluginDisplayName]];
    titleLbl.font = [UIFont boldSystemFontOfSize:19.0];
    titleLbl.textColor = [self primaryText];
    [titleLbl sizeToFit];
    [card addSubview:titleLbl];

    UILabel *badge = [[UILabel alloc] init];
    badge.text = [NSString stringWithFormat:@" %@ ", versionText ?: @"v1.0.2"];
    badge.font = [UIFont boldSystemFontOfSize:11.0];
    badge.textColor = [self amberLightText];
    badge.backgroundColor = [self amberSoftBg];
    badge.layer.cornerRadius = 9.0;
    badge.clipsToBounds = YES;
    [badge sizeToFit];
    CGFloat bw = badge.bounds.size.width + 8.0;
    badge.frame = CGRectMake(CGRectGetMaxX(titleLbl.frame) + 8.0, CGRectGetMidY(titleLbl.frame) - 10.0, bw, 20.0);
    badge.textAlignment = NSTextAlignmentCenter;
    [card addSubview:badge];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(30.0, 46.0, cardW - 44.0, 18.0)];
    subLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subLbl.text = @"高对比深色磨砂面板 · 适配抖音 41.6.0 · 零越狱依赖";
    subLbl.font = [UIFont systemFontOfSize:11.8];
    subLbl.textColor = [self secondaryText];
    [card addSubview:subLbl];

    NSArray<NSString *> *usePills = (pills.count > 0) ? pills : @[@"无水印下载", @"云端主题", @"防撤回", @"伪装主页"];
    CGFloat px = 30.0;
    for (NSString *p in usePills) {
        UILabel *pl = [[UILabel alloc] init];
        pl.text = [NSString stringWithFormat:@" %@ ", p];
        pl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        pl.textColor = [self primaryText];
        pl.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        pl.layer.cornerRadius = 10.0;
        pl.clipsToBounds = YES;
        pl.textAlignment = NSTextAlignmentCenter;
        [pl sizeToFit];
        CGFloat pw = pl.bounds.size.width + 10.0;
        if (px + pw > cardW - 12.0) break;
        pl.frame = CGRectMake(px, 74.0, pw, 22.0);
        [card addSubview:pl];
        px += pw + 6.0;
    }

    return wrap;
}

@end
