#import "DAIFloatingButton.h"
#import "DAIAuthorGate.h"
#import "DAIFloatingBallIcon.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"
#import "DAIApiClient.h"
#import "DAIFloatingCard.h"
#import "DAISettingsController.h"
#import "DAIMusicRecognizer.h"
#import "DAIJokerProfile.h"
#import "DAIMediaSaver.h"
#import "DAIWorkInspector.h"
#import "DAILiveLocalGift.h"
#import "DAIPlaybackEnhance.h"
#import "DAIRecallGuard.h"
#import "DAIConfirmGuard.h"
#import "DAIAutoSpark.h"
#import <objc/message.h>

static NSString * const kDAIBtnCenterXKey = @"dai_btn_center_x";
static NSString * const kDAIBtnCenterYKey = @"dai_btn_center_y";

static UIImage *DAIEmbeddedBearIconImage(void) {
    static UIImage *cachedImg = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSData *data = [NSData dataWithBytes:assets_floating_ball_icon_circle_png
                                      length:(NSUInteger)assets_floating_ball_icon_circle_png_len];
        cachedImg = [UIImage imageWithData:data];
    });
    return cachedImg;
}

#pragma mark - Universal Quick-Launch Hub Overlay (全功能快捷菜单)

@interface DAIQuickHubOverlayView : UIView
@property (nonatomic, strong) UIView *backdropView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, copy, nullable) void (^onSelectAction)(NSString *actionKey);
@end

@implementation DAIQuickHubOverlayView

static __weak DAIQuickHubOverlayView *gActiveQuickHub = nil;

+ (void)dismissIfVisible {
    DAIQuickHubOverlayView *cur = gActiveQuickHub;
    if (cur) [cur dismissAnimated];
}

+ (void)presentInWindow:(UIWindow *)window onSelect:(void (^)(NSString *actionKey))onSelect {
    if (!window) return;
    if (gActiveQuickHub) {
        [gActiveQuickHub dismissAnimated];
        return;
    }
    DAIQuickHubOverlayView *ov = [[DAIQuickHubOverlayView alloc] initWithFrame:window.bounds];
    ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    ov.onSelectAction = onSelect;
    gActiveQuickHub = ov;
    [window addSubview:ov];
    [ov animateIn];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backdropView = [[UIView alloc] initWithFrame:self.bounds];
        self.backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backdropView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.56];
        self.backdropView.alpha = 0.0;
        UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissAnimated)];
        [self.backdropView addGestureRecognizer:bgTap];
        [self addSubview:self.backdropView];

        [self buildHubCard];
    }
    return self;
}

- (void)buildHubCard {
    DAIConfig *cfg = [DAIConfig shared];
    BOOL liveGiftOn = [DAILiveLocalGift isCurrentlyActive];
    BOOL jokerOn = [DAIJokerProfile isCurrentlyActive] || cfg.jokerEnabled;
    BOOL recallOn = cfg.recallGuardEnabled;
    BOOL playbackOn = ([cfg activePlaybackFeatureCount] > 0);

    CGFloat cardW = MIN(self.bounds.size.width - 36.0, 344.0);
    CGFloat headerH = 58.0;
    CGFloat gridTop = headerH + 8.0;
    CGFloat padX = 14.0;
    CGFloat gap = 10.0;
    CGFloat cellW = floor((cardW - padX * 2.0 - gap * 2.0) / 3.0);
    CGFloat cellH = 74.0;
    CGFloat gridH = cellH * 3.0 + gap * 2.0;
    CGFloat footerTop = gridTop + gridH + 14.0;
    CGFloat footerH = 42.0;
    CGFloat cardH = footerTop + footerH + 14.0;

    self.cardView = [[UIView alloc] initWithFrame:CGRectMake(floor((self.bounds.size.width - cardW) * 0.5),
                                                             floor((self.bounds.size.height - cardH) * 0.5),
                                                             cardW, cardH)];
    self.cardView.backgroundColor = [UIColor colorWithRed:0.09 green:0.09 blue:0.11 alpha:0.97];
    self.cardView.layer.cornerRadius = 22.0;
    self.cardView.layer.borderWidth = 1.1;
    self.cardView.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.55].CGColor;
    self.cardView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.cardView.layer.shadowOpacity = 0.52;
    self.cardView.layer.shadowOffset = CGSizeMake(0, 12);
    self.cardView.layer.shadowRadius = 24.0;
    self.cardView.alpha = 0.0;
    self.cardView.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [self addSubview:self.cardView];

// Header: user-selected circular icon + title + version + close
    UIImageView *av = [[UIImageView alloc] initWithFrame:CGRectMake(16.0, 13.0, 34.0, 34.0)];
    av.image = DAIEmbeddedBearIconImage();
    av.contentMode = UIViewContentModeScaleAspectFill;
    av.layer.cornerRadius = 17.0;
    av.layer.masksToBounds = YES;
    av.layer.borderWidth = 1.2;
    av.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.82].CGColor;
    av.layer.shadowColor = [UIColor whiteColor].CGColor;
    av.layer.shadowOpacity = 0.26;
    av.layer.shadowRadius = 5.0;
    av.layer.shadowOffset = CGSizeZero;
    [self.cardView addSubview:av];

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(58.0, 12.0, cardW - 110.0, 20.0)];
    titleLbl.text = [DAIConfig pluginDisplayName];
    titleLbl.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
    titleLbl.textColor = [DAITheme primaryText];
    [self.cardView addSubview:titleLbl];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(58.0, 33.0, cardW - 110.0, 15.0)];
    subLbl.text = [NSString stringWithFormat:@"v%@ · 快捷功能中心", [DAIConfig pluginVersion]];
    subLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    subLbl.textColor = [DAITheme amberLightText];
    [self.cardView addSubview:subLbl];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 44.0, 14.0, 30.0, 30.0);
    closeBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    closeBtn.layer.cornerRadius = 15.0;
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[DAITheme secondaryText] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    [closeBtn addTarget:self action:@selector(dismissAnimated) forControlEvents:UIControlEventTouchUpInside];
    [self.cardView addSubview:closeBtn];

    UIView *div = [[UIView alloc] initWithFrame:CGRectMake(16.0, headerH - 0.5, cardW - 32.0, 0.5)];
    div.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    [self.cardView addSubview:div];

    // 3x3 All Plugin Features Grid
    NSArray<NSDictionary *> *items = @[
        @{@"key": @"work",     @"title": @"作品数据",   @"icon": @"chart.bar.doc.horizontal.fill", @"tint": [DAITheme amberAccent],                                  @"on": @NO},
        @{@"key": @"save",     @"title": @"无水印保存", @"icon": @"arrow.down.circle.fill",        @"tint": [DAITheme emeraldAccent],                                @"on": @NO},
        @{@"key": @"music",    @"title": @"一键识曲",   @"icon": @"music.note",                    @"tint": [UIColor colorWithRed:0.98 green:0.45 blue:0.65 alpha:1.0], @"on": @NO},
        @{@"key": @"ai",       @"title": @"AI 分析",   @"icon": @"sparkles",                      @"tint": [DAITheme amberLightText],                               @"on": @NO},
        @{@"key": @"live",     @"title": @"本地刷礼",   @"icon": @"gift.fill",                     @"tint": [DAITheme amberAccent],                                  @"on": @(liveGiftOn)},
        @{@"key": @"joker",    @"title": @"伪装主页",   @"icon": @"person.2.crop.square.stack.fill", @"tint": [UIColor colorWithRed:0.65 green:0.55 blue:0.98 alpha:1.0], @"on": @(jokerOn)},
        @{@"key": @"recall",   @"title": @"消息防撤回", @"icon": @"lock.shield.fill",              @"tint": [DAITheme emeraldAccent],                                @"on": @(recallOn)},
        @{@"key": @"playback", @"title": @"播放增强",   @"icon": @"bolt.circle.fill",              @"tint": [DAITheme amberAccent],                                  @"on": @(playbackOn)},
        @{@"key": @"cleaner",  @"title": @"关注清理",   @"icon": @"person.crop.circle.badge.minus",@"tint": [DAITheme coralDanger],                                  @"on": @NO}
    ];

    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *item = items[i];
        NSInteger row = (NSInteger)(i / 3);
        NSInteger col = (NSInteger)(i % 3);
        CGFloat x = padX + col * (cellW + gap);
        CGFloat y = gridTop + row * (cellH + gap);

        UIButton *tile = [UIButton buttonWithType:UIButtonTypeCustom];
        tile.frame = CGRectMake(x, y, cellW, cellH);
        tile.backgroundColor = [UIColor colorWithRed:0.14 green:0.14 blue:0.17 alpha:1.0];
        tile.layer.cornerRadius = 14.0;
        tile.layer.borderWidth = [item[@"on"] boolValue] ? 1.0 : 0.6;
        tile.layer.borderColor = [item[@"on"] boolValue]
            ? [[DAITheme emeraldAccent] colorWithAlphaComponent:0.65].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
        tile.tag = 500 + (NSInteger)i;
        tile.accessibilityIdentifier = item[@"key"];
        [tile addTarget:self action:@selector(tileTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(floor((cellW - 24.0) * 0.5), 14.0, 24.0, 24.0)];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.image = [DAITheme amberSymbol:item[@"icon"] tint:item[@"tint"]];
        iv.userInteractionEnabled = NO;
        [tile addSubview:iv];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(4.0, 44.0, cellW - 8.0, 20.0)];
        lbl.text = item[@"title"];
        lbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme primaryText];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.adjustsFontSizeToFitWidth = YES;
        lbl.userInteractionEnabled = NO;
        [tile addSubview:lbl];

        if ([item[@"on"] boolValue]) {
            UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(cellW - 14.0, 8.0, 6.0, 6.0)];
            dot.backgroundColor = [DAITheme emeraldAccent];
            dot.layer.cornerRadius = 3.0;
            dot.userInteractionEnabled = NO;
            [tile addSubview:dot];
        }

        [self.cardView addSubview:tile];
    }

    // Bottom Quick Strip: 自动续火花 + 防误触 + 全部设置
    BOOL sparkOn = cfg.autoSparkEnabled;
    BOOL confirmOn = ([DAIConfirmGuard hasAnyConfirmEnabled] || cfg.liveRealtimeViewerCountEnabled);
    CGFloat smallGap = 8.0;
    CGFloat thirdW = floor((cardW - padX * 2.0 - smallGap * 2.0) / 3.0);

    NSArray<NSDictionary *> *stripItems = @[
        @{@"key": @"spark",   @"title": @"🔥 续火花", @"on": @(sparkOn),   @"col": [DAITheme coralDanger]},
        @{@"key": @"confirm", @"title": @"🛡️ 防误触", @"on": @(confirmOn), @"col": [DAITheme emeraldAccent]},
        @{@"key": @"settings",@"title": @"⚙️ 设置",   @"on": @NO,          @"col": [DAITheme amberAccent]}
    ];
    for (NSUInteger i = 0; i < stripItems.count; i++) {
        NSDictionary *si = stripItems[i];
        BOOL isOn = [si[@"on"] boolValue];
        BOOL isSet = (i == 2);
        UIColor *col = si[@"col"];
        CGFloat x = padX + i * (thirdW + smallGap);
        CGFloat w = isSet ? (cardW - padX - x) : thirdW;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(x, footerTop, w, footerH);
        b.backgroundColor = isSet ? [DAITheme amberSoftBg] : (isOn ? [col colorWithAlphaComponent:0.16] : [UIColor colorWithRed:0.14 green:0.14 blue:0.17 alpha:1.0]);
        b.layer.cornerRadius = 11.0;
        b.layer.borderWidth = (isOn || isSet) ? 0.9 : 0.7;
        b.layer.borderColor = (isOn || isSet) ? [col colorWithAlphaComponent:0.58].CGColor : [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
        [b setTitle:si[@"title"] forState:UIControlStateNormal];
        [b setTitleColor:(isSet ? [DAITheme amberLightText] : (isOn ? col : [DAITheme primaryText])) forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.accessibilityIdentifier = si[@"key"];
        [b addTarget:self action:@selector(tileTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.cardView addSubview:b];
    }
}

- (void)tileTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier ?: @"";
    void (^cb)(NSString *) = [self.onSelectAction copy];
    [self dismissAnimatedWithCompletion:^{
        if (cb && key.length > 0) cb(key);
    }];
}

- (void)animateIn {
    [UIView animateWithDuration:0.24 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.6 options:0 animations:^{
        self.backdropView.alpha = 1.0;
        self.cardView.alpha = 1.0;
        self.cardView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismissAnimated {
    [self dismissAnimatedWithCompletion:nil];
}

- (void)dismissAnimatedWithCompletion:(void (^ _Nullable)(void))completion {
    if (gActiveQuickHub == self) gActiveQuickHub = nil;
    [UIView animateWithDuration:0.16 animations:^{
        self.backdropView.alpha = 0.0;
        self.cardView.alpha = 0.0;
        self.cardView.transform = CGAffineTransformMakeScale(0.92, 0.92);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
        if (completion) completion();
    }];
}

@end


#pragma mark - Liquid Glass Quick Speed Picker (长按悬浮窗 · 琉璃液态倍速菜单)

@interface DAISpeedPickerOverlayView : UIView
@property (nonatomic, strong) UIView *backdropView;
@property (nonatomic, strong) UIView *shadowHost;
@property (nonatomic, strong) UIVisualEffectView *glassCard;
@end

@implementation DAISpeedPickerOverlayView

static __weak DAISpeedPickerOverlayView *gActiveSpeedPicker = nil;

+ (void)dismissIfVisible {
    DAISpeedPickerOverlayView *cur = gActiveSpeedPicker;
    if (cur) [cur dismissAnimated];
}

+ (BOOL)isDarkStyleForView:(UIView *)refView {
    NSInteger mode = [DAIConfig shared].glassAppearanceMode;
    if (mode == 1) return NO;
    if (mode == 2) return YES;
    if (@available(iOS 13.0, *)) {
        UITraitCollection *tc = refView ? refView.traitCollection : [UIScreen mainScreen].traitCollection;
        return (tc.userInterfaceStyle == UIUserInterfaceStyleDark);
    }
    return NO;
}

+ (UIVisualEffect *)buildLiquidGlassEffectDark:(BOOL)isDark {
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls) {
        id eff = nil;
        SEL styleSel = NSSelectorFromString(@"effectWithStyle:");
        if ([glassCls respondsToSelector:styleSel]) {
            // style 1 = clear iOS 26 liquid glass refraction (matching Glass Studio cards & pill!)
            @try { eff = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassCls, styleSel, 1); } @catch (NSException *e) { eff = nil; }
        }
        if (!eff) {
            @try { eff = [[glassCls alloc] init]; } @catch (NSException *e) { eff = nil; }
        }
        if (eff) {
            SEL tintSel = NSSelectorFromString(@"setTintColor:");
            if ([eff respondsToSelector:tintSel]) {
                UIColor *tint = isDark
                    ? [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:0.20]
                    : [UIColor colorWithRed:0.98 green:0.99 blue:1.00 alpha:0.16];
                @try { ((void (*)(id, SEL, id))objc_msgSend)(eff, tintSel, tint); } @catch (NSException *e) {}
            }
            return (UIVisualEffect *)eff;
        }
    }
    if (@available(iOS 13.0, *)) {
        return [UIBlurEffect effectWithStyle:(isDark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight)];
    }
    return [UIBlurEffect effectWithStyle:(isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight)];
}

+ (void)presentInWindow:(UIWindow *)window {
    if (!window) return;
    if (gActiveSpeedPicker) {
        [gActiveSpeedPicker dismissAnimated];
        return;
    }
    DAISpeedPickerOverlayView *ov = [[DAISpeedPickerOverlayView alloc] initWithFrame:window.bounds];
    ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gActiveSpeedPicker = ov;
    [window addSubview:ov];
    [ov animateIn];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backdropView = [[UIView alloc] initWithFrame:self.bounds];
        self.backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backdropView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.14];
        self.backdropView.alpha = 0.0;
        UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissAnimated)];
        [self.backdropView addGestureRecognizer:bgTap];
        [self addSubview:self.backdropView];

        [self buildGlassMenu];
    }
    return self;
}

- (void)buildGlassMenu {
    BOOL isDark = [DAISpeedPickerOverlayView isDarkStyleForView:self];
    NSArray<NSDictionary *> *speeds = @[
        @{@"rate": @(0.75), @"title": @"0.75x 倍速"},
        @{@"rate": @(1.0),  @"title": @"1x 倍速（默认）"},
        @{@"rate": @(1.2),  @"title": @"1.2x 倍速"},
        @{@"rate": @(1.5),  @"title": @"1.5x 倍速"},
        @{@"rate": @(2.0),  @"title": @"2x 倍速"},
        @{@"rate": @(2.5),  @"title": @"2.5x 倍速"},
        @{@"rate": @(3.0),  @"title": @"3x 倍速"}
    ];

    CGFloat cardW = 232.0;
    CGFloat headerH = 48.0;
    CGFloat rowH = 46.0;
    CGFloat cardH = headerH + speeds.count * rowH + 12.0;
    CGRect cardFrame = CGRectMake(floor((self.bounds.size.width - cardW) * 0.5),
                                  floor((self.bounds.size.height - cardH) * 0.40),
                                  cardW, cardH);

    self.shadowHost = [[UIView alloc] initWithFrame:cardFrame];
    self.shadowHost.backgroundColor = [UIColor clearColor];
    self.shadowHost.layer.shadowColor = [UIColor blackColor].CGColor;
    self.shadowHost.layer.shadowOpacity = isDark ? 0.42 : 0.20;
    self.shadowHost.layer.shadowOffset = CGSizeMake(0, 12);
    self.shadowHost.layer.shadowRadius = 24.0;
    self.shadowHost.alpha = 0.0;
    self.shadowHost.transform = CGAffineTransformMakeScale(0.90, 0.90);
    [self addSubview:self.shadowHost];

    self.glassCard = [[UIVisualEffectView alloc] initWithEffect:[DAISpeedPickerOverlayView buildLiquidGlassEffectDark:isDark]];
    self.glassCard.frame = self.shadowHost.bounds;
    self.glassCard.layer.cornerRadius = 26.0;
    self.glassCard.clipsToBounds = YES;
    self.glassCard.layer.borderWidth = 0.95;
    self.glassCard.layer.borderColor = isDark
        ? [UIColor colorWithWhite:1.0 alpha:0.28].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.88].CGColor;
    [self.shadowHost addSubview:self.glassCard];

    // Subtle translucent crystal sheen for clear readability over live video
    UIView *frost = [[UIView alloc] initWithFrame:self.glassCard.bounds];
    frost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    frost.backgroundColor = isDark
        ? [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:0.22]
        : [UIColor colorWithRed:0.98 green:0.99 blue:1.00 alpha:0.22];
    frost.userInteractionEnabled = NO;
    [self.glassCard.contentView addSubview:frost];

    UIColor *fgColor = isDark ? [UIColor colorWithWhite:0.98 alpha:0.96] : [UIColor colorWithRed:0.08 green:0.10 blue:0.14 alpha:0.95];
    UIColor *subColor = isDark ? [UIColor colorWithWhite:0.86 alpha:0.75] : [UIColor colorWithRed:0.16 green:0.18 blue:0.24 alpha:0.72];
    UIColor *selPillBg = isDark ? [UIColor colorWithWhite:1.0 alpha:0.16] : [UIColor colorWithWhite:1.0 alpha:0.46];

    // Header: ‹ 返回
    UIButton *backBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    backBtn.frame = CGRectMake(0, 0, cardW, headerH);
    backBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    backBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 18.0, 0, 18.0);
    [backBtn setTitle:@"‹  返回" forState:UIControlStateNormal];
    [backBtn setTitleColor:subColor forState:UIControlStateNormal];
    backBtn.titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
    [backBtn addTarget:self action:@selector(dismissAnimated) forControlEvents:UIControlEventTouchUpInside];
    [self.glassCard.contentView addSubview:backBtn];

    UIView *div = [[UIView alloc] initWithFrame:CGRectMake(16.0, headerH - 0.5, cardW - 32.0, 0.5)];
    div.backgroundColor = isDark ? [UIColor colorWithWhite:1.0 alpha:0.14] : [UIColor colorWithWhite:0.0 alpha:0.10];
    [self.glassCard.contentView addSubview:div];

    double curRate = [DAIConfig shared].playbackDefaultRate;
    for (NSUInteger i = 0; i < speeds.count; i++) {
        NSDictionary *item = speeds[i];
        double r = [item[@"rate"] doubleValue];
        BOOL isSelected = (fabs(curRate - r) < 0.03);

        UIButton *rowBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        rowBtn.frame = CGRectMake(8.0, headerH + 6.0 + i * rowH, cardW - 16.0, rowH - 2.0);
        rowBtn.layer.cornerRadius = 13.0;
        rowBtn.backgroundColor = isSelected ? selPillBg : [UIColor clearColor];
        rowBtn.tag = 700 + (NSInteger)i;
        rowBtn.accessibilityValue = [NSString stringWithFormat:@"%.2f", r];
        [rowBtn addTarget:self action:@selector(speedRowTapped:) forControlEvents:UIControlEventTouchUpInside];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 0, rowBtn.bounds.size.width - 42.0, rowBtn.bounds.size.height)];
        lbl.text = item[@"title"];
        lbl.font = [UIFont systemFontOfSize:16.0 weight:(isSelected ? UIFontWeightSemibold : UIFontWeightMedium)];
        lbl.textColor = fgColor;
        lbl.userInteractionEnabled = NO;
        [rowBtn addSubview:lbl];

        if (isSelected) {
            UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(rowBtn.bounds.size.width - 20.0, floor((rowBtn.bounds.size.height - 7.0) * 0.5), 7.0, 7.0)];
            dot.backgroundColor = fgColor;
            dot.layer.cornerRadius = 3.5;
            dot.userInteractionEnabled = NO;
            [rowBtn addSubview:dot];
        }

        [self.glassCard.contentView addSubview:rowBtn];
    }
}

- (void)speedRowTapped:(UIButton *)sender {
    double rate = [sender.accessibilityValue doubleValue];
    if (rate >= 0.75 && rate <= 3.0) {
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [fb impactOccurred];
        }
        [DAIPlaybackEnhance applyPlaybackSpeedRate:rate];
    }
    [self dismissAnimated];
}

- (void)animateIn {
    [UIView animateWithDuration:0.24 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.6 options:0 animations:^{
        self.backdropView.alpha = 1.0;
        self.shadowHost.alpha = 1.0;
        self.shadowHost.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismissAnimated {
    if (gActiveSpeedPicker == self) gActiveSpeedPicker = nil;
    [UIView animateWithDuration:0.16 animations:^{
        self.backdropView.alpha = 0.0;
        self.shadowHost.alpha = 0.0;
        self.shadowHost.transform = CGAffineTransformMakeScale(0.90, 0.90);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

#pragma mark - Bear Avatar Floating Ball (快捷悬浮窗)

@interface DAIFloatingButton ()
@property (nonatomic, strong) UIImageView *avatarImageView;
@property (nonatomic, strong) CAGradientLayer *ringGradientLayer;
@property (nonatomic, strong) CAShapeLayer *ringMaskLayer;
@property (nonatomic, strong, nullable) NSTimer *idleTimer;
@property (nonatomic, assign) BOOL isDockedIdle;
@end

@implementation DAIFloatingButton

static DAIFloatingButton *gFloatingButton = nil;

+ (CGFloat)diameterForStyle:(DAIButtonSizeStyle)style {
    switch (style) {
        case DAIButtonSizeSmall:  return 44.0;
        case DAIButtonSizeLarge:  return 58.0;
        case DAIButtonSizeMedium:
        default:                  return 50.0;
    }
}

+ (void)syncVisibilityWithConfig {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAIConfig *cfg = [DAIConfig shared];
        if (!cfg.pluginEnabled) {
            [DAIQuickHubOverlayView dismissIfVisible];
            [DAISpeedPickerOverlayView dismissIfVisible];
            if (gFloatingButton) {
                [gFloatingButton cancelIdleTimer];
                [gFloatingButton removeFromSuperview];
            }
            return;
        }

        UIWindow *window = [DAIVideoExtractor activeKeyWindow];
        if (!window) return;

        CGFloat d = [self diameterForStyle:cfg.buttonSizeStyle];
        if (!gFloatingButton) {
            gFloatingButton = [[DAIFloatingButton alloc] initWithFrame:CGRectMake(0, 0, d, d)];
        }
        if (gFloatingButton.superview != window) {
            [window addSubview:gFloatingButton];
            [gFloatingButton restoreSavedPositionInWindow:window];
        }
        [window bringSubviewToFront:gFloatingButton];
        [gFloatingButton applyStyleLive];
        [gFloatingButton scheduleIdleDock];
    });
}

+ (void)applyAppearanceFromConfig {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gFloatingButton) {
            [self syncVisibilityWithConfig];
            return;
        }
        if (![DAIConfig shared].pluginEnabled) {
            [self syncVisibilityWithConfig];
            return;
        }
        [gFloatingButton applyStyleLive];
    });
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.clipsToBounds = NO;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.45;
        self.layer.shadowOffset = CGSizeMake(0, 4);
        self.layer.shadowRadius = 9.0;

        // Custom circular bear avatar embedded directly in dylib
        self.avatarImageView = [[UIImageView alloc] initWithImage:DAIEmbeddedBearIconImage()];
        self.avatarImageView.contentMode = UIViewContentModeScaleAspectFill;
        self.avatarImageView.clipsToBounds = YES;
        self.avatarImageView.layer.borderWidth = 0.85;
        self.avatarImageView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.78].CGColor;
        self.avatarImageView.userInteractionEnabled = NO;
        self.avatarImageView.backgroundColor = [UIColor colorWithRed:0.16 green:0.13 blue:0.10 alpha:1.0];
        [self addSubview:self.avatarImageView];

        // Warm amber outer border ring
        self.ringGradientLayer = [CAGradientLayer layer];
        self.ringGradientLayer.colors = @[
            (id)[UIColor colorWithRed:0.99 green:0.86 blue:0.48 alpha:1.0].CGColor,
            (id)[DAITheme amberAccent].CGColor,
            (id)[UIColor colorWithRed:0.86 green:0.46 blue:0.12 alpha:1.0].CGColor
        ];
        self.ringGradientLayer.startPoint = CGPointMake(0, 0);
        self.ringGradientLayer.endPoint = CGPointMake(1, 1);
        self.ringMaskLayer = [CAShapeLayer layer];
        self.ringMaskLayer.fillColor = [UIColor clearColor].CGColor;
        self.ringMaskLayer.strokeColor = [UIColor whiteColor].CGColor;
        self.ringMaskLayer.lineWidth = 2.0;
        self.ringGradientLayer.mask = self.ringMaskLayer;
        [self.layer addSublayer:self.ringGradientLayer];

        [self addTarget:self action:@selector(touchDownAnim) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchUpAnim) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.45;
        [self addGestureRecognizer:lp];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat radius = MIN(w, h) * 0.5;

    self.avatarImageView.frame = CGRectInset(self.bounds, 1.5, 1.5);
    self.avatarImageView.layer.cornerRadius = MAX(0.0, radius - 1.5);
    self.avatarImageView.layer.borderWidth = 0.85;

    self.ringGradientLayer.frame = self.bounds;
    UIBezierPath *ringPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, 1.0, 1.0) cornerRadius:MAX(0.0, radius - 1.0)];
    self.ringMaskLayer.path = ringPath.CGPath;
}

- (void)applyStyleLive {
    DAIConfig *cfg = [DAIConfig shared];
    CGFloat d = [DAIFloatingButton diameterForStyle:cfg.buttonSizeStyle];
    CGPoint oldCenter = self.center;
    self.bounds = CGRectMake(0, 0, d, d);
    if (self.window) {
        self.center = [self clampedCenter:oldCenter inWindow:self.window];
    }
    [self setNeedsLayout];
    if (!cfg.buttonAutoDockFade) {
        [self wakeUpAnimated:YES];
    } else {
        [self scheduleIdleDock];
    }
}

- (void)touchDownAnim {
    [self wakeUpAnimated:YES];
    [UIView animateWithDuration:0.12 animations:^{
        self.transform = CGAffineTransformMakeScale(0.90, 0.90);
    }];
}

- (void)touchUpAnim {
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.65 initialSpringVelocity:0.8 options:0 animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
    [self scheduleIdleDock];
}

- (void)cancelIdleTimer {
    [self.idleTimer invalidate];
    self.idleTimer = nil;
}

- (void)scheduleIdleDock {
    [self cancelIdleTimer];
    if (![DAIConfig shared].buttonAutoDockFade) return;
    __weak typeof(self) weakSelf = self;
    self.idleTimer = [NSTimer scheduledTimerWithTimeInterval:3.5 repeats:NO block:^(NSTimer * _Nonnull timer) {
        [weakSelf enterIdleDock];
    }];
}

- (void)enterIdleDock {
    if (!self.window || ![DAIConfig shared].buttonAutoDockFade) return;
    self.isDockedIdle = YES;
    CGFloat w = self.window.bounds.size.width;
    BOOL onLeft = (self.center.x < w * 0.5);
    CGFloat tuckedX = onLeft ? (self.bounds.size.width * 0.28) : (w - self.bounds.size.width * 0.28);
    [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.alpha = 0.62;
        self.center = CGPointMake(tuckedX, self.center.y);
    } completion:nil];
}

- (void)wakeUpAnimated:(BOOL)animated {
    [self cancelIdleTimer];
    if (!self.window) return;
    BOOL wasDocked = self.isDockedIdle;
    self.isDockedIdle = NO;
    CGFloat w = self.window.bounds.size.width;
    CGFloat half = self.bounds.size.width * 0.5;
    BOOL onLeft = (self.center.x < w * 0.5);
    CGFloat activeX = onLeft ? (half + 8.0) : (w - half - 8.0);
    void (^updates)(void) = ^{
        self.alpha = 1.0;
        if (wasDocked) {
            self.center = CGPointMake(activeX, self.center.y);
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.6 options:0 animations:updates completion:nil];
    } else {
        updates();
    }
}

- (void)restoreSavedPositionInWindow:(UIWindow *)window {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGFloat x = [ud doubleForKey:kDAIBtnCenterXKey];
    CGFloat y = [ud doubleForKey:kDAIBtnCenterYKey];
    if (x <= 0 || y <= 0) {
        x = window.bounds.size.width - self.bounds.size.width * 0.5 - 8.0;
        y = window.bounds.size.height * 0.36;
    }
    self.center = [self clampedCenter:CGPointMake(x, y) inWindow:window];
}

- (CGPoint)clampedCenter:(CGPoint)pt inWindow:(UIWindow *)window {
    CGFloat half = self.bounds.size.width * 0.5;
    CGFloat minX = half + 6.0;
    CGFloat maxX = window.bounds.size.width - half - 6.0;
    CGFloat minY = 92.0;
    CGFloat maxY = window.bounds.size.height - 110.0;
    return CGPointMake(MAX(minX, MIN(maxX, pt.x)), MAX(minY, MIN(maxY, pt.y)));
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIWindow *window = self.window;
    if (!window) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self wakeUpAnimated:NO];
    }
    CGPoint delta = [pan translationInView:window];
    self.center = [self clampedCenter:CGPointMake(self.center.x + delta.x, self.center.y + delta.y) inWindow:window];
    [pan setTranslation:CGPointZero inView:window];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat half = self.bounds.size.width * 0.5;
        CGFloat snapX = (self.center.x < window.bounds.size.width * 0.5) ? (half + 8.0) : (window.bounds.size.width - half - 8.0);
        CGPoint finalPt = [self clampedCenter:CGPointMake(snapX, self.center.y) inWindow:window];
        [UIView animateWithDuration:0.26 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.6 options:0 animations:^{
            self.center = finalPt;
            self.transform = CGAffineTransformIdentity;
        } completion:nil];
        [[NSUserDefaults standardUserDefaults] setDouble:finalPt.x forKey:kDAIBtnCenterXKey];
        [[NSUserDefaults standardUserDefaults] setDouble:finalPt.y forKey:kDAIBtnCenterYKey];
        [self scheduleIdleDock];
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        [self wakeUpAnimated:YES];
        self.transform = CGAffineTransformIdentity;
        if (![DAIAuthorGate isUnlocked]) {
            [DAIAuthorGate presentLockAlertFromViewController:nil];
            return;
        }
        [DAIQuickHubOverlayView dismissIfVisible];
        UIWindow *window = self.window ?: [DAIVideoExtractor activeKeyWindow];
        if (window) {
            [DAISpeedPickerOverlayView presentInWindow:window];
        }
    }
}

- (void)handleTap {
    BOOL wasDocked = self.isDockedIdle;
    [self touchUpAnim];
    if (wasDocked) {
        return;
    }
    if (![DAIAuthorGate isUnlocked]) {
        [DAIAuthorGate presentLockAlertFromViewController:nil];
        return;
    }
    UIWindow *window = self.window ?: [DAIVideoExtractor activeKeyWindow];
    if (!window) return;
    __weak typeof(self) weakSelf = self;
    [DAIQuickHubOverlayView presentInWindow:window onSelect:^(NSString *actionKey) {
        [weakSelf executeQuickAction:actionKey];
    }];
}

- (void)executeQuickAction:(NSString *)actionKey {
    if ([actionKey isEqualToString:@"work"]) {
        [DAIWorkInspector presentForCurrentVideo];
    } else if ([actionKey isEqualToString:@"save"]) {
        [DAIMediaSaver presentForCurrentVideo];
    } else if ([actionKey isEqualToString:@"music"]) {
        [DAIMusicRecognizer recognizeCurrentVideoMusic];
    } else if ([actionKey isEqualToString:@"ai"]) {
        [self triggerVideoAnalysis];
    } else if ([actionKey isEqualToString:@"settings"]) {
        [DAISettingsController presentFromTopViewController];
    } else {
        // live / joker / recall / playback / cleaner
        [DAISettingsController presentModuleWithKey:actionKey];
    }
}

- (void)triggerVideoAnalysis {
    DAIVideoContext *ctx = [DAIVideoExtractor extractCurrentVideoContextExcludingViews:@[self]];
    [self triggerVideoAnalysisWithPreExtractedContext:ctx];
}

- (void)triggerVideoAnalysisWithPreExtractedContext:(DAIVideoContext *)ctx {
    UIWindow *window = [DAIVideoExtractor activeKeyWindow];
    if (!window) return;

    DAIFloatingCard *card = [DAIFloatingCard showInWindow:window];
    card.currentVideoContext = ctx;
    [card showLoadingWithStatus:@"正在提取当前视频信息…"];

    __weak typeof(self) weakSelf = self;
    __weak typeof(card) weakCard = card;
    card.onRetryTapped = ^{
        [weakSelf triggerVideoAnalysis];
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

@end
