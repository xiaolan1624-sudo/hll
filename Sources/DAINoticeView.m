#import "DAINoticeView.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"

@interface DAINoticeView ()
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);
@property (nonatomic, assign) BOOL markAcceptedOnPrimary;
@end

@implementation DAINoticeView

static BOOL gNoticeShowing = NO;

static BOOL DAINoticeDouyinHasBlockingDialog(UIWindow *win) {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return NO;
    if ([top isKindOfClass:[UIAlertController class]]) return YES;
    NSString *cls = NSStringFromClass([top class]).lowercaseString;
    if ([cls containsString:@"privacy"] || [cls containsString:@"agreement"] || [cls containsString:@"policy"] || [cls containsString:@"guide"]) {
        return YES;
    }
    return NO;
}

+ (void)showFirstLaunchNoticeIfNeededInWindow:(UIWindow *)window {
    if (!window) return;
    if ([DAIConfig shared].hasAcceptedNotice) return;
    if (gNoticeShowing) return;
    if (DAINoticeDouyinHasBlockingDialog(window)) {
        // 避开抖音首次启动的白色隐私保护弹窗，避免两层字叠加
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindow *w = [DAIVideoExtractor activeKeyWindow];
            if (w && ![DAIConfig shared].hasAcceptedNotice && !gNoticeShowing) {
                [self showInWindow:w fromSettings:NO onDismiss:nil];
            }
        });
        return;
    }
    [self showInWindow:window fromSettings:NO onDismiss:nil];
}

+ (void)showInWindow:(UIWindow *)window fromSettings:(BOOL)fromSettings onDismiss:(nullable void (^)(void))onDismiss {
    if (!window) return;
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[DAINoticeView class]]) return;
    }
    gNoticeShowing = YES;
    DAINoticeView *overlay = [[DAINoticeView alloc] initWithFrame:window.bounds fromSettings:fromSettings];
    overlay.dismissHandler = onDismiss;
    overlay.markAcceptedOnPrimary = YES;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:overlay];
    [window bringSubviewToFront:overlay];

    overlay.alpha = 0.0;
    overlay.cardView.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.24 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.6 options:UIViewAnimationOptionCurveEaseOut animations:^{
        overlay.alpha = 1.0;
        overlay.cardView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (instancetype)initWithFrame:(CGRect)frame fromSettings:(BOOL)fromSettings {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.74];
        [self buildUIWithFromSettings:fromSettings];
    }
    return self;
}

- (void)buildUIWithFromSettings:(BOOL)fromSettings {
    // 使用 94% 不透明深炭底板 + 细亮边，彻底杜绝底图文字透出影响阅读
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithRed:0.095 green:0.105 blue:0.138 alpha:0.95];
    card.layer.cornerRadius = 22.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.55;
    card.layer.shadowRadius = 24.0;
    card.layer.shadowOffset = CGSizeMake(0, 12);
    self.cardView = card;
    [self addSubview:card];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    stack.alignment = UIStackViewAlignmentFill;
    [card addSubview:stack];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = @"使用须知";
    titleLabel.font = [UIFont boldSystemFontOfSize:20];
    titleLabel.textColor = [DAITheme primaryText];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:titleLabel];

    UILabel *subLabel = [[UILabel alloc] init];
    subLabel.text = [NSString stringWithFormat:@"%@ · v%@", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    subLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    subLabel.textColor = [DAITheme amberLightText];
    subLabel.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:subLabel];
    [stack setCustomSpacing:14.0 afterView:subLabel];

    UILabel *warnLabel = [[UILabel alloc] init];
    warnLabel.text = @"【免责声明】本插件仅供个人学习、技术研究与正当体验使用，请勿用于任何违法违规用途。";
    warnLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    warnLabel.textColor = [DAITheme coralDanger];
    warnLabel.numberOfLines = 0;
    [stack addArrangedSubview:warnLabel];

    UILabel *body1 = [self bodyLabelWithText:
        @"1. 所有配置、密钥（Keychain 加密）、私信撤回 SQLite 归档均仅保存在本机，不上传任何账号或隐私数据；\n"
        @"2. 已适配抖音 41.6.0，若个别功能异常可在「工具关于 → 运行日志」一键复制反馈；\n"
        @"3. 使用本插件产生的任何平台风控或纠纷由使用者本人自行承担。"];
    [stack addArrangedSubview:body1];
    [stack setCustomSpacing:14.0 afterView:body1];

    UIButton *tgBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    tgBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    NSAttributedString *tgAttr = [[NSAttributedString alloc] initWithString:@"📣 加入官方 TG 反馈与更新频道（点此跳转并复制）" attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.8 weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: [DAITheme emeraldAccent],
        NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle)
    }];
    [tgBtn setAttributedTitle:tgAttr forState:UIControlStateNormal];
    [tgBtn addTarget:self action:@selector(openTelegramTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:tgBtn];
    [stack setCustomSpacing:16.0 afterView:tgBtn];

    UIButton *okBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    okBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [okBtn setTitle:@"我已知晓" forState:UIControlStateNormal];
    [okBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    okBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    okBtn.backgroundColor = [DAITheme amberAccent];
    okBtn.layer.cornerRadius = 14.0;
    [okBtn addTarget:self action:@selector(acceptTapped) forControlEvents:UIControlEventTouchUpInside];
    [okBtn.heightAnchor constraintEqualToConstant:46.0].active = YES;
    [stack addArrangedSubview:okBtn];

    if (fromSettings) {
        UIButton *backBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [backBtn setTitle:@"返回设置" forState:UIControlStateNormal];
        [backBtn setTitleColor:[DAITheme secondaryText] forState:UIControlStateNormal];
        backBtn.titleLabel.font = [UIFont systemFontOfSize:14.0];
        [backBtn addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [backBtn.heightAnchor constraintEqualToConstant:30.0].active = YES;
        [stack addArrangedSubview:backBtn];
    }

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [card.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.86],
        [card.widthAnchor constraintLessThanOrEqualToConstant:360.0],

        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:24.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20.0]
    ]];
}

- (UILabel *)bodyLabelWithText:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 4.5;
    label.attributedText = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.8],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.93 alpha:1.0],
        NSParagraphStyleAttributeName: ps
    }];
    label.numberOfLines = 0;
    return label;
}

- (void)openTelegramTapped {
    [UIPasteboard generalPasteboard].string = kDAITelegramChannelURL;
    NSURL *url = [NSURL URLWithString:kDAITelegramChannelURL];
    if (url) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (void)acceptTapped {
    if (self.markAcceptedOnPrimary) {
        [DAIConfig shared].hasAcceptedNotice = YES;
    }
    [self dismissSelf];
}

- (void)closeTapped {
    [self dismissSelf];
}

- (void)dismissSelf {
    void (^cb)(void) = self.dismissHandler;
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0.0;
        self.cardView.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(__unused BOOL finished) {
        gNoticeShowing = NO;
        [self removeFromSuperview];
        if (cb) cb();
    }];
}

@end
