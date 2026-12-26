#import "DAIFloatingCard.h"
#import "DAIConfig.h"

@interface DAIFloatingCard () <UITextFieldDelegate>
@property (nonatomic, strong) UIView *cardContainer;
@property (nonatomic, strong) UIVisualEffectView *blurBgView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *templateBtn;
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UILabel *modelMetaLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIView *followUpBar;
@property (nonatomic, strong) UITextField *followUpField;
@property (nonatomic, strong) UIButton *sendFollowUpBtn;
@property (nonatomic, strong) UIButton *actionCopyButton;
@property (nonatomic, strong) UIView *resizeHandleView;

@property (nonatomic, strong) NSLayoutConstraint *cardWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *cardHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *cardCenterXConstraint;
@property (nonatomic, strong) NSLayoutConstraint *cardCenterYConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tabHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *metaHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *followUpHeightConstraint;

@property (nonatomic, strong) NSMutableArray<DAIModelTabResult *> *mutableTabs;
@property (nonatomic, copy) NSString *currentPlainText;
@property (nonatomic, assign) BOOL isPlainMode;
@property (nonatomic, assign) BOOL isAskingFollowUp;
@property (nonatomic, assign) CGFloat preKeyboardCenterY;
@property (nonatomic, assign) BOOL keyboardAdjusted;
@end

@implementation DAIFloatingCard

+ (instancetype)showInWindow:(UIWindow *)window {
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[DAIFloatingCard class]]) {
            [(DAIFloatingCard *)sub dismiss];
        }
    }
    DAIFloatingCard *overlay = [[DAIFloatingCard alloc] initWithFrame:window.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:overlay];
    [window bringSubviewToFront:overlay];
    overlay.alpha = 0.0;
    overlay.cardContainer.transform = CGAffineTransformMakeScale(0.95, 0.95);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.5 options:0 animations:^{
        overlay.alpha = 1.0;
        overlay.cardContainer.transform = CGAffineTransformIdentity;
    } completion:nil];
    return overlay;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.42];
        self.mutableTabs = [NSMutableArray array];
        self.currentPlainText = @"";
        [self setupUI];
        [self registerKeyboardNotifications];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)registerKeyboardNotifications {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)keyboardWillShow:(NSNotification *)note {
    CGRect kbFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval dur = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (!self.keyboardAdjusted) {
        self.preKeyboardCenterY = self.cardCenterYConstraint.constant;
        self.keyboardAdjusted = YES;
    }
    CGFloat cardBottom = CGRectGetMaxY(self.cardContainer.frame);
    CGFloat overlap = cardBottom - (self.bounds.size.height - kbFrame.size.height - 12.0);
    if (overlap > 0) {
        self.cardCenterYConstraint.constant = self.preKeyboardCenterY - overlap;
        [UIView animateWithDuration:MAX(0.2, dur) animations:^{
            [self layoutIfNeeded];
        }];
    }
}

- (void)keyboardWillHide:(NSNotification *)note {
    if (!self.keyboardAdjusted) return;
    NSTimeInterval dur = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    self.cardCenterYConstraint.constant = self.preKeyboardCenterY;
    self.keyboardAdjusted = NO;
    [UIView animateWithDuration:MAX(0.2, dur) animations:^{
        [self layoutIfNeeded];
    }];
}

- (void)setupUI {
    UIView *bgTapView = [[UIView alloc] initWithFrame:self.bounds];
    bgTapView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [bgTapView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backgroundTapped)]];
    [self addSubview:bgTapView];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.14 alpha:0.86];
    card.layer.cornerRadius = 22.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
    card.clipsToBounds = YES;
    self.cardContainer = card;
    [self addSubview:card];

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    self.blurBgView = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.blurBgView.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.blurBgView];

    // Initial dimensions (persisted if user resized previously)
    CGFloat winW = MAX(320.0, self.bounds.size.width);
    CGFloat winH = MAX(568.0, self.bounds.size.height);
    DAIConfig *cfg = [DAIConfig shared];
    CGFloat initW = (cfg.savedCardWidth >= 280.0 && cfg.savedCardWidth <= winW - 16.0) ? cfg.savedCardWidth : floor(winW * 0.90);
    CGFloat initH = (cfg.savedCardHeight >= 340.0 && cfg.savedCardHeight <= winH - 110.0) ? cfg.savedCardHeight : floor(winH * 0.64);

    self.cardWidthConstraint   = [card.widthAnchor constraintEqualToConstant:initW];
    self.cardHeightConstraint  = [card.heightAnchor constraintEqualToConstant:initH];
    self.cardCenterXConstraint = [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor constant:0];
    self.cardCenterYConstraint = [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:8];

    // Header
    UIView *header = [[UIView alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.06];
    [card addSubview:header];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCardPan:)];
    [header addGestureRecognizer:pan];

    UIView *grabPill = [[UIView alloc] init];
    grabPill.translatesAutoresizingMaskIntoConstraints = NO;
    grabPill.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.28];
    grabPill.layer.cornerRadius = 2.0;
    [header addSubview:grabPill];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.text = [DAIConfig pluginDisplayName];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:15.5];
    [header addSubview:self.titleLabel];

    self.templateBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.templateBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.templateBtn setTitle:[NSString stringWithFormat:@"%@ ▾", [cfg activeTemplateTitle]] forState:UIControlStateNormal];
    [self.templateBtn setTitleColor:[UIColor colorWithRed:0.62 green:0.86 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
    self.templateBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.templateBtn.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.10];
    self.templateBtn.layer.cornerRadius = 11.0;
    self.templateBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 8, 3, 8);
    [self.templateBtn addTarget:self action:@selector(templateSwitchTapped) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:self.templateBtn];

    UIButton *historyBtn = [self headerIconButtonWithSymbol:@"clock.arrow.circlepath" fallback:@"历史" action:@selector(historyTapped)];
    [header addSubview:historyBtn];

    UIButton *settingsBtn = [self headerIconButtonWithSymbol:@"gearshape" fallback:@"设置" action:@selector(settingsTapped)];
    [header addSubview:settingsBtn];

    UIButton *closeBtn = [self headerIconButtonWithSymbol:@"xmark" fallback:@"✕" action:@selector(dismiss)];
    [header addSubview:closeBtn];

    // Tab control
    self.tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Gemini", @"GPT"]];
    self.tabControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.tabControl.selectedSegmentIndex = 0;
    if (@available(iOS 13.0, *)) {
        self.tabControl.selectedSegmentTintColor = [UIColor colorWithRed:0.24 green:0.52 blue:0.96 alpha:1.0];
    }
    [self.tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:0.75 alpha:1.0], NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    [self.tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor], NSFontAttributeName: [UIFont boldSystemFontOfSize:12.5]} forState:UIControlStateSelected];
    [self.tabControl addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
    self.tabControl.hidden = YES;
    [card addSubview:self.tabControl];

    self.modelMetaLabel = [[UILabel alloc] init];
    self.modelMetaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.modelMetaLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.modelMetaLabel.font = [UIFont systemFontOfSize:11.5];
    self.modelMetaLabel.hidden = YES;
    [card addSubview:self.modelMetaLabel];

    // TextView
    self.textView = [[UITextView alloc] init];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.backgroundColor = [UIColor clearColor];
    self.textView.textColor = [UIColor colorWithWhite:0.94 alpha:1.0];
    self.textView.font = [UIFont systemFontOfSize:14.5];
    self.textView.editable = NO;
    self.textView.selectable = YES;
    self.textView.textContainerInset = UIEdgeInsetsMake(10, 14, 12, 14);
    [card addSubview:self.textView];

    // Spinner & status
    if (@available(iOS 13.0, *)) {
        self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    } else {
        self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    }
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.spinner.color = [UIColor whiteColor];
    self.spinner.hidesWhenStopped = YES;
    [card addSubview:self.spinner];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    self.statusLabel.font = [UIFont systemFontOfSize:14];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    [card addSubview:self.statusLabel];

    // Follow-up input bar
    self.followUpBar = [[UIView alloc] init];
    self.followUpBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.followUpBar.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.05];
    self.followUpBar.clipsToBounds = YES;
    [card addSubview:self.followUpBar];

    self.followUpField = [[UITextField alloc] init];
    self.followUpField.translatesAutoresizingMaskIntoConstraints = NO;
    self.followUpField.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.10];
    self.followUpField.textColor = [UIColor whiteColor];
    self.followUpField.font = [UIFont systemFontOfSize:13.5];
    self.followUpField.layer.cornerRadius = 15.0;
    self.followUpField.returnKeyType = UIReturnKeySend;
    self.followUpField.delegate = self;
    self.followUpField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    self.followUpField.leftViewMode = UITextFieldViewModeAlways;
    self.followUpField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"针对这条视频继续追问…" attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.60 alpha:1.0]
    }];
    [self.followUpBar addSubview:self.followUpField];

    self.sendFollowUpBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.sendFollowUpBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.sendFollowUpBtn setTitle:@"追问" forState:UIControlStateNormal];
    [self.sendFollowUpBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.sendFollowUpBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    self.sendFollowUpBtn.backgroundColor = [UIColor colorWithRed:0.29 green:0.49 blue:0.44 alpha:1.0];
    self.sendFollowUpBtn.layer.cornerRadius = 15.0;
    [self.sendFollowUpBtn addTarget:self action:@selector(sendFollowUpTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.followUpBar addSubview:self.sendFollowUpBtn];

    // Footer
    UIView *footer = [[UIView alloc] init];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    footer.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.06];
    [card addSubview:footer];

    UIButton *retryBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    retryBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [retryBtn setTitle:@"重新分析" forState:UIControlStateNormal];
    [retryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    retryBtn.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.12];
    retryBtn.layer.cornerRadius = 11;
    retryBtn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    [retryBtn addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:retryBtn];

    self.actionCopyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.actionCopyButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.actionCopyButton setTitle:@"一键复制" forState:UIControlStateNormal];
    [self.actionCopyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.actionCopyButton.backgroundColor = [UIColor colorWithRed:0.18 green:0.52 blue:0.96 alpha:1.0];
    self.actionCopyButton.layer.cornerRadius = 11;
    self.actionCopyButton.titleLabel.font = [UIFont boldSystemFontOfSize:14.5];
    [self.actionCopyButton addTarget:self action:@selector(copyTapped) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:self.actionCopyButton];

    // Bottom-right resize grip handle
    self.resizeHandleView = [[UIView alloc] init];
    self.resizeHandleView.translatesAutoresizingMaskIntoConstraints = NO;
    self.resizeHandleView.backgroundColor = [UIColor clearColor];
    [card addSubview:self.resizeHandleView];

    CAShapeLayer *grip = [CAShapeLayer layer];
    UIBezierPath *gp = [UIBezierPath bezierPath];
    [gp moveToPoint:CGPointMake(12, 26)]; [gp addLineToPoint:CGPointMake(26, 12)];
    [gp moveToPoint:CGPointMake(17, 26)]; [gp addLineToPoint:CGPointMake(26, 17)];
    [gp moveToPoint:CGPointMake(22, 26)]; [gp addLineToPoint:CGPointMake(26, 22)];
    grip.path = gp.CGPath;
    grip.strokeColor = [[UIColor whiteColor] colorWithAlphaComponent:0.55].CGColor;
    grip.lineWidth = 1.6;
    grip.lineCap = kCALineCapRound;
    [self.resizeHandleView.layer addSublayer:grip];

    UIPanGestureRecognizer *resizePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleResizePan:)];
    [self.resizeHandleView addGestureRecognizer:resizePan];

    self.tabHeightConstraint = [self.tabControl.heightAnchor constraintEqualToConstant:0];
    self.metaHeightConstraint = [self.modelMetaLabel.heightAnchor constraintEqualToConstant:0];
    self.followUpHeightConstraint = [self.followUpBar.heightAnchor constraintEqualToConstant:0];

    [NSLayoutConstraint activateConstraints:@[
        self.cardWidthConstraint,
        self.cardHeightConstraint,
        self.cardCenterXConstraint,
        self.cardCenterYConstraint,

        [self.blurBgView.topAnchor constraintEqualToAnchor:card.topAnchor],
        [self.blurBgView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.blurBgView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.blurBgView.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],

        [header.topAnchor constraintEqualToAnchor:card.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:52],

        [grabPill.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],
        [grabPill.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [grabPill.widthAnchor constraintEqualToConstant:36],
        [grabPill.heightAnchor constraintEqualToConstant:4],

        [self.titleLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:14],
        [self.titleLabel.centerYAnchor constraintEqualToAnchor:header.centerYAnchor constant:4],

        [self.templateBtn.leadingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor constant:8],
        [self.templateBtn.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],

        [closeBtn.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-10],
        [closeBtn.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [closeBtn.widthAnchor constraintEqualToConstant:30],
        [closeBtn.heightAnchor constraintEqualToConstant:30],

        [settingsBtn.trailingAnchor constraintEqualToAnchor:closeBtn.leadingAnchor constant:-4],
        [settingsBtn.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [settingsBtn.widthAnchor constraintEqualToConstant:30],
        [settingsBtn.heightAnchor constraintEqualToConstant:30],

        [historyBtn.trailingAnchor constraintEqualToAnchor:settingsBtn.leadingAnchor constant:-4],
        [historyBtn.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [historyBtn.widthAnchor constraintEqualToConstant:30],
        [historyBtn.heightAnchor constraintEqualToConstant:30],

        [self.tabControl.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:8],
        [self.tabControl.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [self.tabControl.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
        self.tabHeightConstraint,

        [self.modelMetaLabel.topAnchor constraintEqualToAnchor:self.tabControl.bottomAnchor constant:4],
        [self.modelMetaLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.modelMetaLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        self.metaHeightConstraint,

        [self.textView.topAnchor constraintEqualToAnchor:self.modelMetaLabel.bottomAnchor constant:2],
        [self.textView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.textView.bottomAnchor constraintEqualToAnchor:self.followUpBar.topAnchor],

        [self.spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:card.centerYAnchor constant:-22],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.spinner.bottomAnchor constant:12],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:24],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-24],

        [self.followUpBar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.followUpBar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.followUpBar.bottomAnchor constraintEqualToAnchor:footer.topAnchor],
        self.followUpHeightConstraint,

        [self.followUpField.leadingAnchor constraintEqualToAnchor:self.followUpBar.leadingAnchor constant:12],
        [self.followUpField.centerYAnchor constraintEqualToAnchor:self.followUpBar.centerYAnchor],
        [self.followUpField.heightAnchor constraintEqualToConstant:32],

        [self.sendFollowUpBtn.leadingAnchor constraintEqualToAnchor:self.followUpField.trailingAnchor constant:8],
        [self.sendFollowUpBtn.trailingAnchor constraintEqualToAnchor:self.followUpBar.trailingAnchor constant:-12],
        [self.sendFollowUpBtn.centerYAnchor constraintEqualToAnchor:self.followUpBar.centerYAnchor],
        [self.sendFollowUpBtn.widthAnchor constraintEqualToConstant:56],
        [self.sendFollowUpBtn.heightAnchor constraintEqualToConstant:32],

        [footer.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [footer.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [footer.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [footer.heightAnchor constraintEqualToConstant:56],

        [retryBtn.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor constant:12],
        [retryBtn.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [retryBtn.widthAnchor constraintEqualToConstant:88],
        [retryBtn.heightAnchor constraintEqualToConstant:36],

        [self.actionCopyButton.leadingAnchor constraintEqualToAnchor:retryBtn.trailingAnchor constant:10],
        [self.actionCopyButton.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor constant:-32],
        [self.actionCopyButton.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [self.actionCopyButton.heightAnchor constraintEqualToConstant:36],

        [self.resizeHandleView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.resizeHandleView.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [self.resizeHandleView.widthAnchor constraintEqualToConstant:32],
        [self.resizeHandleView.heightAnchor constraintEqualToConstant:32]
    ]];
}

- (UIButton *)headerIconButtonWithSymbol:(NSString *)symbol fallback:(NSString *)fallback action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.tintColor = [UIColor colorWithWhite:0.86 alpha:1.0];
    if (@available(iOS 13.0, *)) {
        UIImage *img = [UIImage systemImageNamed:symbol];
        if (img) {
            [btn setImage:img forState:UIControlStateNormal];
        } else {
            [btn setTitle:fallback forState:UIControlStateNormal];
        }
    } else {
        [btn setTitle:fallback forState:UIControlStateNormal];
    }
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

#pragma mark - Drag Move & Bottom-Right Resize

- (void)handleCardPan:(UIPanGestureRecognizer *)pan {
    [self endEditing:YES];
    CGPoint delta = [pan translationInView:self];
    CGFloat maxX = MAX(0, (self.bounds.size.width - self.cardWidthConstraint.constant) * 0.5 + 30.0);
    CGFloat maxY = MAX(0, (self.bounds.size.height - self.cardHeightConstraint.constant) * 0.5 + 20.0);
    self.cardCenterXConstraint.constant = MAX(-maxX, MIN(maxX, self.cardCenterXConstraint.constant + delta.x));
    self.cardCenterYConstraint.constant = MAX(-maxY, MIN(maxY, self.cardCenterYConstraint.constant + delta.y));
    [pan setTranslation:CGPointZero inView:self];
}

- (void)handleResizePan:(UIPanGestureRecognizer *)pan {
    [self endEditing:YES];
    CGPoint delta = [pan translationInView:self];
    CGFloat minW = 280.0;
    CGFloat maxW = self.bounds.size.width - 14.0;
    CGFloat minH = 340.0;
    CGFloat maxH = self.bounds.size.height - 96.0;

    CGFloat oldW = self.cardWidthConstraint.constant;
    CGFloat oldH = self.cardHeightConstraint.constant;
    CGFloat nextW = MAX(minW, MIN(maxW, oldW + delta.x));
    CGFloat nextH = MAX(minH, MIN(maxH, oldH + delta.y));

    // Anchor top-left corner roughly stable while dragging bottom-right handle
    self.cardWidthConstraint.constant = nextW;
    self.cardHeightConstraint.constant = nextH;
    self.cardCenterXConstraint.constant += (nextW - oldW) * 0.5;
    self.cardCenterYConstraint.constant += (nextH - oldH) * 0.5;
    [pan setTranslation:CGPointZero inView:self];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [DAIConfig shared].savedCardWidth = nextW;
        [DAIConfig shared].savedCardHeight = nextH;
    }
}

#pragma mark - Markdown Rich Text Renderer

- (NSAttributedString *)renderMarkdown:(NSString *)raw {
    if (raw.length == 0) return [[NSAttributedString alloc] initWithString:@""];
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    NSArray<NSString *> *lines = [raw componentsSeparatedByString:@"\n"];

    UIFont *bodyFont = [UIFont systemFontOfSize:14.5];
    UIFont *boldFont = [UIFont boldSystemFontOfSize:14.5];
    UIFont *hFont    = [UIFont boldSystemFontOfSize:16.0];
    UIColor *bodyColor = [UIColor colorWithWhite:0.93 alpha:1.0];
    UIColor *accentColor = [UIColor colorWithRed:0.55 green:0.84 blue:1.0 alpha:1.0];
    UIColor *dimColor = [UIColor colorWithWhite:0.55 alpha:1.0];

    NSMutableParagraphStyle *bodyPS = [[NSMutableParagraphStyle alloc] init];
    bodyPS.lineSpacing = 4.5;
    bodyPS.paragraphSpacing = 5.0;

    for (NSUInteger idx = 0; idx < lines.count; idx++) {
        NSString *line = lines[idx];
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *suffix = (idx + 1 < lines.count) ? @"\n" : @"";

        if ([trimmed isEqualToString:@"---"] || [trimmed isEqualToString:@"***"]) {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[@"────────────────────" stringByAppendingString:suffix] attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:12],
                NSForegroundColorAttributeName: dimColor,
                NSParagraphStyleAttributeName: bodyPS
            }]];
            continue;
        }

        if ([trimmed hasPrefix:@"### "] || [trimmed hasPrefix:@"## "] || [trimmed hasPrefix:@"# "]) {
            NSRange sp = [trimmed rangeOfString:@" "];
            NSString *heading = (sp.location != NSNotFound) ? [trimmed substringFromIndex:sp.location + 1] : trimmed;
            heading = [heading stringByReplacingOccurrencesOfString:@"**" withString:@""];
            NSMutableParagraphStyle *hPS = [[NSMutableParagraphStyle alloc] init];
            hPS.paragraphSpacingBefore = 8.0;
            hPS.paragraphSpacing = 4.0;
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[heading stringByAppendingString:suffix] attributes:@{
                NSFontAttributeName: hFont,
                NSForegroundColorAttributeName: accentColor,
                NSParagraphStyleAttributeName: hPS
            }]];
            continue;
        }

        NSString *workLine = line;
        if ([trimmed hasPrefix:@"- "] || [trimmed hasPrefix:@"* "]) {
            workLine = [@"• " stringByAppendingString:[trimmed substringFromIndex:2]];
        }

        // Inline **bold** parsing
        NSMutableAttributedString *lineAttr = [[NSMutableAttributedString alloc] init];
        NSArray<NSString *> *segs = [workLine componentsSeparatedByString:@"**"];
        for (NSUInteger s = 0; s < segs.count; s++) {
            BOOL isBold = (s % 2 == 1) && (segs.count > 2);
            [lineAttr appendAttributedString:[[NSAttributedString alloc] initWithString:segs[s] attributes:@{
                NSFontAttributeName: isBold ? boldFont : bodyFont,
                NSForegroundColorAttributeName: isBold ? [UIColor whiteColor] : bodyColor,
                NSParagraphStyleAttributeName: bodyPS
            }]];
        }
        [lineAttr appendAttributedString:[[NSAttributedString alloc] initWithString:suffix attributes:@{
            NSFontAttributeName: bodyFont,
            NSParagraphStyleAttributeName: bodyPS
        }]];
        [out appendAttributedString:lineAttr];
    }
    return out;
}

#pragma mark - State Display

- (void)showLoadingWithStatus:(NSString *)status {
    self.isPlainMode = NO;
    self.templateBtn.hidden = NO;
    [self.templateBtn setTitle:[NSString stringWithFormat:@"%@ ▾", [[DAIConfig shared] activeTemplateTitle]] forState:UIControlStateNormal];
    self.textView.attributedText = nil;
    self.textView.text = @"";
    self.currentPlainText = @"";
    self.tabControl.hidden = YES;
    self.tabHeightConstraint.constant = 0;
    self.modelMetaLabel.hidden = YES;
    self.metaHeightConstraint.constant = 0;
    self.followUpHeightConstraint.constant = 0;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = status;
    [self.spinner startAnimating];
    self.actionCopyButton.enabled = NO;
    self.actionCopyButton.alpha = 0.5;
}

- (void)showResult:(DAIAnalysisResult *)result {
    self.isPlainMode = NO;
    [self.spinner stopAnimating];
    self.statusLabel.hidden = YES;
    self.actionCopyButton.enabled = YES;
    self.actionCopyButton.alpha = 1.0;

    [self.mutableTabs removeAllObjects];
    if (result.tabs.count > 0) {
        [self.mutableTabs addObjectsFromArray:result.tabs];
    }

    [self.tabControl removeAllSegments];
    for (NSUInteger i = 0; i < self.mutableTabs.count; i++) {
        [self.tabControl insertSegmentWithTitle:self.mutableTabs[i].tabTitle atIndex:i animated:NO];
    }

    if (self.mutableTabs.count > 1) {
        self.tabControl.hidden = NO;
        self.tabHeightConstraint.constant = 30;
        self.tabControl.selectedSegmentIndex = 0;
    } else {
        self.tabControl.hidden = YES;
        self.tabHeightConstraint.constant = 0;
    }

    self.followUpHeightConstraint.constant = (self.mutableTabs.count > 0) ? 46 : 0;
    [self displayTabAtIndex:0];
}

- (void)displayTabAtIndex:(NSInteger)idx {
    if (idx < 0 || idx >= (NSInteger)self.mutableTabs.count) {
        self.currentPlainText = @"未收到返回内容。";
        self.textView.attributedText = [self renderMarkdown:self.currentPlainText];
        return;
    }
    DAIModelTabResult *tab = self.mutableTabs[idx];
    self.modelMetaLabel.hidden = NO;
    self.metaHeightConstraint.constant = 18;
    self.modelMetaLabel.text = [NSString stringWithFormat:@"当前模型：%@  ·  拖右下角可自由缩放窗口", tab.modelId];
    self.currentPlainText = tab.text ?: @"";
    self.textView.attributedText = [self renderMarkdown:self.currentPlainText];
    [self.textView setContentOffset:CGPointZero animated:NO];
}

- (void)showPlainText:(NSString *)text title:(NSString *)title {
    self.isPlainMode = YES;
    self.templateBtn.hidden = YES;
    [self.spinner stopAnimating];
    self.statusLabel.hidden = YES;
    self.tabControl.hidden = YES;
    self.tabHeightConstraint.constant = 0;
    self.modelMetaLabel.hidden = YES;
    self.metaHeightConstraint.constant = 0;
    self.followUpHeightConstraint.constant = 0;
    self.titleLabel.text = title ?: @"详情";
    self.currentPlainText = text ?: @"";
    self.textView.attributedText = [self renderMarkdown:self.currentPlainText];
    self.actionCopyButton.enabled = YES;
    self.actionCopyButton.alpha = 1.0;
}

#pragma mark - Actions

- (void)backgroundTapped {
    if ([self.followUpField isFirstResponder]) {
        [self endEditing:YES];
    } else {
        [self dismiss];
    }
}

- (void)tabChanged:(UISegmentedControl *)sender {
    [self displayTabAtIndex:sender.selectedSegmentIndex];
}

- (void)templateSwitchTapped {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"切换分析模板并重新分析" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    DAIConfig *cfg = [DAIConfig shared];
    for (DAIPromptTemplate *tpl in [DAIConfig promptTemplates]) {
        NSString *t = [tpl.templateId isEqualToString:cfg.selectedTemplateId] ? [NSString stringWithFormat:@"✓ %@", tpl.title] : tpl.title;
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            cfg.selectedTemplateId = tpl.templateId;
            [self.templateBtn setTitle:[NSString stringWithFormat:@"%@ ▾", tpl.title] forState:UIControlStateNormal];
            if (self.onRetryTapped) self.onRetryTapped();
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendFollowUpTapped];
    return YES;
}

- (void)sendFollowUpTapped {
    if (self.isAskingFollowUp || self.mutableTabs.count == 0) return;
    NSString *q = [self.followUpField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) return;

    [self endEditing:YES];
    self.followUpField.text = @"";
    self.isAskingFollowUp = YES;
    self.sendFollowUpBtn.enabled = NO;
    [self.sendFollowUpBtn setTitle:@"思考中" forState:UIControlStateNormal];

    NSInteger idx = (self.mutableTabs.count > 1 && self.tabControl.selectedSegmentIndex >= 0) ? self.tabControl.selectedSegmentIndex : 0;
    DAIModelTabResult *tab = self.mutableTabs[idx];
    NSString *prevText = tab.text ?: @"";
    NSString *withQuestion = [NSString stringWithFormat:@"%@\n\n---\n### 追问：%@\n_正在思考回答…_", prevText, q];
    self.currentPlainText = withQuestion;
    self.textView.attributedText = [self renderMarkdown:withQuestion];
    [self scrollToBottom];

    __weak typeof(self) weakSelf = self;
    [DAIApiClient askFollowUpQuestion:q
                             provider:tab.provider
                         videoContext:self.currentVideoContext
                   previousTranscript:prevText
                           completion:^(NSString *replyText) {
        weakSelf.isAskingFollowUp = NO;
        weakSelf.sendFollowUpBtn.enabled = YES;
        [weakSelf.sendFollowUpBtn setTitle:@"追问" forState:UIControlStateNormal];

        NSString *merged = [NSString stringWithFormat:@"%@\n\n---\n### 追问：%@\n%@", prevText, q, replyText ?: @""];
        tab.text = merged;
        weakSelf.currentPlainText = merged;
        weakSelf.textView.attributedText = [weakSelf renderMarkdown:merged];
        [weakSelf scrollToBottom];
    }];
}

- (void)scrollToBottom {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.textView.contentSize.height > self.textView.bounds.size.height) {
            CGPoint offset = CGPointMake(0, self.textView.contentSize.height - self.textView.bounds.size.height + 16);
            [self.textView setContentOffset:offset animated:YES];
        }
    });
}

- (void)copyTapped {
    NSString *text = self.currentPlainText.length > 0 ? self.currentPlainText : self.textView.text;
    if (text.length == 0) return;
    [UIPasteboard generalPasteboard].string = text;
    [self.actionCopyButton setTitle:@"✓ 已复制" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.actionCopyButton setTitle:@"一键复制" forState:UIControlStateNormal];
    });
}

- (void)retryTapped {
    if (self.onRetryTapped) self.onRetryTapped();
}

- (void)historyTapped {
    void (^cb)(void) = self.onHistoryTapped;
    [self dismiss];
    if (cb) cb();
}

- (void)settingsTapped {
    void (^cb)(void) = self.onSettingsTapped;
    [self dismiss];
    if (cb) cb();
}

- (void)dismiss {
    [self endEditing:YES];
    void (^cb)(void) = self.onClosed;
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0.0;
        self.cardContainer.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
        if (cb) cb();
    }];
}

@end
