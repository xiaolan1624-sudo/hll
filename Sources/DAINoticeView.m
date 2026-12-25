#import "DAINoticeView.h"
#import "DAIConfig.h"

@interface DAINoticeView ()
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);
@property (nonatomic, assign) BOOL markAcceptedOnPrimary;
@end

@implementation DAINoticeView

static BOOL gNoticeShowing = NO;

+ (void)showFirstLaunchNoticeIfNeededInWindow:(UIWindow *)window {
    if (!window) return;
    if ([DAIConfig shared].hasAcceptedNotice) return;
    if (gNoticeShowing) return;
    [self showInWindow:window fromSettings:NO onDismiss:nil];
}

+ (void)showInWindow:(UIWindow *)window fromSettings:(BOOL)fromSettings onDismiss:(nullable void (^)(void))onDismiss {
    if (!window) return;
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[DAINoticeView class]]) {
            return;
        }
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
        self.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.46];
        [self buildUIWithFromSettings:fromSettings];
    }
    return self;
}

- (void)buildUIWithFromSettings:(BOOL)fromSettings {
    UIColor *accentTeal = [UIColor colorWithRed:0.29 green:0.49 blue:0.44 alpha:1.0]; // #4A7C6F
    UIColor *dangerRed  = [UIColor colorWithRed:0.80 green:0.24 blue:0.22 alpha:1.0]; // #CC3D38

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithWhite:0.99 alpha:1.0];
    card.layer.cornerRadius = 24.0;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.18;
    card.layer.shadowRadius = 22.0;
    card.layer.shadowOffset = CGSizeMake(0, 10);
    self.cardView = card;
    [self addSubview:card];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    stack.alignment = UIStackViewAlignmentFill;
    [card addSubview:stack];

    // Title + Subtitle
    UIStackView *headerStack = [[UIStackView alloc] init];
    headerStack.axis = UILayoutConstraintAxisVertical;
    headerStack.spacing = 4.0;
    headerStack.alignment = UIStackViewAlignmentCenter;

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = @"使用须知";
    titleLabel.font = [UIFont boldSystemFontOfSize:20];
    titleLabel.textColor = [UIColor colorWithWhite:0.10 alpha:1.0];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [headerStack addArrangedSubview:titleLabel];

    UILabel *subLabel = [[UILabel alloc] init];
    subLabel.text = [NSString stringWithFormat:@"%@ v%@ · 免费使用", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    subLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    subLabel.textColor = [UIColor colorWithRed:0.42 green:0.49 blue:0.47 alpha:1.0];
    subLabel.textAlignment = NSTextAlignmentCenter;
    [headerStack addArrangedSubview:subLabel];

    [stack addArrangedSubview:headerStack];
    [stack setCustomSpacing:16.0 afterView:headerStack];

    // Red notice
    UILabel *redLabel = [[UILabel alloc] init];
    redLabel.text = @"【免责与开源声明】本插件基于 DYYY 开源项目进行开发与拓展，完全免费开源，仅供个人学习、技术研究与正当娱乐使用，严禁倒卖、二次收费或用于任何违法违规用途。";
    redLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    redLabel.textColor = dangerRed;
    redLabel.numberOfLines = 0;
    [stack addArrangedSubview:redLabel];

    // Gray general notice
    UILabel *body1 = [self bodyLabelWithText:
        @"1. 请严格遵守平台服务协议及相关法律法规，切勿利用本插件任何功能冒充他人、实施欺骗、批量骚扰或侵犯他人合法权益；\n"
        @"2. 所有配置（API Key、自定义解析接口、撤回档案、历史笔记）均仅保存在您本机设备，插件不设任何后台数据收集服务器；\n"
        @"3. 使用本插件所产生的平台风控、账号异常或法律纠纷均由使用者本人自行承担，开发者不承担任何直接或连带责任。"];
    [stack addArrangedSubview:body1];
    [stack setCustomSpacing:16.0 afterView:body1];

    // Section title: 版本说明
    UILabel *verTitle = [[UILabel alloc] init];
    verTitle.text = @"版本说明";
    verTitle.font = [UIFont boldSystemFontOfSize:15.5];
    verTitle.textColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    [stack addArrangedSubview:verTitle];
    [stack setCustomSpacing:6.0 afterView:verTitle];

    UILabel *body2 = [self bodyLabelWithText:
        @"已在抖音 40.6.0 版本测试使用，其他版本可能存在兼容性差异。有 Bug 反馈或功能建议可关注 TG 频道 https://t.me/HJJHleper，亦可在设置中使用「运行诊断」排查。"];
    [stack addArrangedSubview:body2];
    [stack setCustomSpacing:14.0 afterView:body2];

    // Underlined Lanzou Cloud download link (auto-copies passcode on tap!)
    UIButton *repoBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    repoBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    NSString *pass = [DAIConfig downloadPasscode];
    NSString *linkTitle = pass.length > 0
        ? [NSString stringWithFormat:@"📥 蓝奏云下载最新版（提取码：%@，点击自动复制）", pass]
        : @"📥 前往蓝奏云下载最新版";
    NSAttributedString *repoAttr = [[NSAttributedString alloc] initWithString:linkTitle attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: accentTeal,
        NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle)
    }];
    [repoBtn setAttributedTitle:repoAttr forState:UIControlStateNormal];
    [repoBtn addTarget:self action:@selector(openRepoTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:repoBtn];
    [stack setCustomSpacing:14.0 afterView:repoBtn];

    // Consent text
    UILabel *consentLabel = [[UILabel alloc] init];
    consentLabel.text = @"点击“我已知晓”并继续使用，即表示本人已阅读并知悉以上内容。";
    consentLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    consentLabel.textColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    consentLabel.numberOfLines = 0;
    [stack addArrangedSubview:consentLabel];
    [stack setCustomSpacing:18.0 afterView:consentLabel];

    // Primary button: 我已知晓
    UIButton *okBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    okBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [okBtn setTitle:@"我已知晓" forState:UIControlStateNormal];
    [okBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    okBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    okBtn.backgroundColor = accentTeal;
    okBtn.layer.cornerRadius = 14.0;
    [okBtn addTarget:self action:@selector(acceptTapped) forControlEvents:UIControlEventTouchUpInside];
    [okBtn.heightAnchor constraintEqualToConstant:48.0].active = YES;
    [stack addArrangedSubview:okBtn];

    // Secondary button
    if (fromSettings) {
        UIButton *backBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [backBtn setTitle:@"返回设置" forState:UIControlStateNormal];
        [backBtn setTitleColor:[UIColor colorWithWhite:0.48 alpha:1.0] forState:UIControlStateNormal];
        backBtn.titleLabel.font = [UIFont systemFontOfSize:14.5];
        [backBtn addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [backBtn.heightAnchor constraintEqualToConstant:32.0].active = YES;
        [stack addArrangedSubview:backBtn];
    }

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [card.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.86],
        [card.widthAnchor constraintLessThanOrEqualToConstant:360.0],

        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:24.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:22.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-22.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20.0]
    ]];
}

- (UILabel *)bodyLabelWithText:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 4.0;
    label.attributedText = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14.0],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.46 alpha:1.0],
        NSParagraphStyleAttributeName: ps
    }];
    label.numberOfLines = 0;
    return label;
}

- (void)openRepoTapped {
    NSString *pass = [DAIConfig downloadPasscode];
    if (pass.length > 0) {
        [UIPasteboard generalPasteboard].string = pass;
    }
    NSURL *url = [NSURL URLWithString:[DAIConfig repoURLString]];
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
    } completion:^(BOOL finished) {
        gNoticeShowing = NO;
        [self removeFromSuperview];
        if (cb) cb();
    }];
}

@end
