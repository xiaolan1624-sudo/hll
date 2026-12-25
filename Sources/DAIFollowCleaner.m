#import "DAIFollowCleaner.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>

typedef NS_ENUM(NSInteger, DAICleanerCategory) {
    DAICleanerCategoryZombie = 0,   // 已注销 / 封禁
    DAICleanerCategoryInactive = 1  // 长期停更
};

@interface DAIFollowTargetItem : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *secUid;
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, copy) NSString *reasonText;
@property (nonatomic, copy) NSString *lastUpdateText;
@property (nonatomic, assign) DAICleanerCategory category;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, strong, nullable) id rawUserModel;
@end

@implementation DAIFollowTargetItem
@end

#pragma mark - Helpers (Verified against Douyin 40.6.0 / DY778)

static id DAICleanKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAICleanStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static NSString *DAICleanExtractAvatarURL(id obj) {
    if (!obj) return @"";
    if ([obj isKindOfClass:[NSString class]]) return [(NSString *)obj hasPrefix:@"http"] ? obj : @"";
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSArray *list = obj[@"url_list"];
        if ([list isKindOfClass:[NSArray class]] && list.count > 0 && [list.firstObject isKindOfClass:[NSString class]]) {
            return list.firstObject;
        }
    }
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList"]) {
        id list = DAICleanKVC(obj, k);
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return @"";
}

static UIViewController *DAIFindHomeVCForLogin(UIViewController *vc) {
    if (!vc) return nil;
    NSString *cn = NSStringFromClass([vc class]);
    if ([cn containsString:@"UserHomeViewController"]) return vc;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *c in [(UITabBarController *)vc viewControllers]) {
            UIViewController *hit = DAIFindHomeVCForLogin(c);
            if (hit) return hit;
        }
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *c in [(UINavigationController *)vc viewControllers]) {
            UIViewController *hit = DAIFindHomeVCForLogin(c);
            if (hit) return hit;
        }
    }
    for (UIViewController *c in vc.childViewControllers) {
        UIViewController *hit = DAIFindHomeVCForLogin(c);
        if (hit) return hit;
    }
    return nil;
}

/// Verified Douyin 40.6.0 current login user lookup (+[AWEUserService sharedService] -> currentLoginUser)
static id DAIGetCurrentDouyinLoginUser(void) {
    NSArray<NSString *> *clsNames = @[@"AWEUserService", @"DYUserServiceImp", @"AWEAccountManager", @"IESLiveUserServiceImpl"];
    NSArray<NSString *> *singletonSels = @[@"sharedService", @"sharedInstance", @"defaultService", @"sharedManager", @"defaultManager"];
    NSArray<NSString *> *userSels = @[@"currentLoginUser", @"currentUser", @"user"];

    for (NSString *cn in clsNames) {
        Class cls = NSClassFromString(cn);
        if (!cls) continue;
        for (NSString *ss in singletonSels) {
            SEL s = NSSelectorFromString(ss);
            if (![cls respondsToSelector:s]) continue;
            id inst = nil;
            @try { inst = ((id (*)(id, SEL))objc_msgSend)(cls, s); } @catch (NSException *e) {}
            if (!inst) continue;
            for (NSString *us in userSels) {
                id u = DAICleanKVC(inst, us);
                if (u && DAICleanStr(DAICleanKVC(u, @"userID")).length > 0) {
                    return u;
                }
            }
        }
    }

    // Fallback: inspect live AWEUserHomeViewControllerV2
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    UIViewController *homeVC = DAIFindHomeVCForLogin(win.rootViewController);
    if (homeVC) {
        for (NSString *k in @[@"user", @"userModel", @"userForTabVC"]) {
            id u = DAICleanKVC(homeVC, k);
            if (u && DAICleanStr(DAICleanKVC(u, @"userID")).length > 0) return u;
        }
    }
    return nil;
}

/// Signed Douyin native GET via AWENetworkService (verified in Douyin 40.6.0 / DY778)
static void DAICleanerNativeGet(NSString *urlString, NSDictionary *params, void (^completion)(NSDictionary * _Nullable json, NSError * _Nullable err)) {
    Class netCls = NSClassFromString(@"AWENetworkService");
    if (netCls) {
        SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
        if ([netCls respondsToSelector:sel]) {
            @try {
                ((id (*)(id, SEL, NSString *, NSDictionary *, void (^)(id, NSError *)))objc_msgSend)(
                    netCls, sel, urlString, params, ^(id resp, NSError *err) {
                        NSDictionary *dict = [resp isKindOfClass:[NSDictionary class]] ? resp : nil;
                        if (completion) completion(dict, err);
                    });
                return;
            } @catch (NSException *e) {}
        }
    }

    // Fallback: NSURLSession with Douyin cookies
    NSURLComponents *comps = [NSURLComponents componentsWithString:urlString];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSString *k in params) {
        [items addObject:[NSURLQueryItem queryItemWithName:k value:[NSString stringWithFormat:@"%@", params[k]]]];
    }
    comps.queryItems = items;
    if (!comps.URL) {
        if (completion) completion(nil, [NSError errorWithDomain:@"DAICleaner" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"请求地址无效"}]);
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:comps.URL];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err || data.length == 0) {
            if (completion) completion(nil, err);
            return;
        }
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (completion) completion([obj isKindOfClass:[NSDictionary class]] ? obj : nil, nil);
    }] resume];
}

#pragma mark - Controller

@interface DAIFollowCleanerViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray<DAIFollowTargetItem *> *zombieItems;
@property (nonatomic, strong) NSMutableArray<DAIFollowTargetItem *> *inactiveItems;
@property (nonatomic, strong) NSMutableArray<id> *pendingPostCheckUsers;
@property (nonatomic, strong) NSMutableSet<NSString *> *seenUIDs;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *avatarCache;

@property (nonatomic, strong, nullable) id followingManager; // AWEUserFollowingManager
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL cancelRequested;
@property (nonatomic, assign) BOOL isUnfollowing;
@property (nonatomic, assign) NSInteger scannedCount;
@property (nonatomic, assign) NSInteger skippedProtectedCount;
@property (nonatomic, assign) NSInteger postCheckedCount;
@property (nonatomic, assign) NSInteger postTotalToCheck;
@property (nonatomic, copy) NSString *currentAccountSummary;
@property (nonatomic, copy) NSString *statusText;

@property (nonatomic, strong) UILabel *accountLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *scanButton;
@property (nonatomic, strong) UIButton *selectAllButton;
@property (nonatomic, strong) UIButton *unfollowButton;
@property (nonatomic, strong) UISwitch *excludeSwitch;
@property (nonatomic, strong) UISegmentedControl *daysSegment;
@end

@implementation DAIFollowCleanerViewController

+ (void)presentFromViewController:(nullable UIViewController *)presenter {
    UIViewController *host = presenter ?: [DAIVideoExtractor topMostViewController];
    if (!host) return;
    DAIFollowCleanerViewController *vc = [[DAIFollowCleanerViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [host presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"关注清理 · 僵尸与停更号";
    [DAITheme applyAmberStyleToViewController:self];
    self.zombieItems = [NSMutableArray array];
    self.inactiveItems = [NSMutableArray array];
    self.pendingPostCheckUsers = [NSMutableArray array];
    self.seenUIDs = [NSMutableSet set];
    self.avatarCache = [[NSCache alloc] init];
    self.avatarCache.countLimit = 200;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(closeTapped)];
    [self refreshCurrentAccountInfo];
    [self buildAutoLayoutUI];
    [self updateButtonsState];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.cancelRequested = YES;
}

- (void)closeTapped {
    self.cancelRequested = YES;
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)refreshCurrentAccountInfo {
    id loginUser = DAIGetCurrentDouyinLoginUser();
    if (loginUser) {
        NSString *nick = DAICleanStr(DAICleanKVC(loginUser, @"nickname"));
        NSString *uid = DAICleanStr(DAICleanKVC(loginUser, @"userID"));
        long long followingCnt = [DAICleanKVC(loginUser, @"followingCount") longLongValue] ?: [DAICleanKVC(loginUser, @"followCount") longLongValue];
        if (followingCnt > 0) {
            self.currentAccountSummary = [NSString stringWithFormat:@"✅ 已识别账号：%@（关注 %lld 人）", nick.length > 0 ? nick : uid, followingCnt];
        } else {
            self.currentAccountSummary = [NSString stringWithFormat:@"✅ 已识别账号：%@", nick.length > 0 ? nick : uid];
        }
        self.statusText = @"点击下方「开始扫描」，分页检测已注销/封禁与长期停更号";
    } else {
        self.currentAccountSummary = @"⚠️ 暂未检测到登录态（请确认抖音已登录，或先切到「我」主页再重试）";
        self.statusText = @"等待检测登录账号…";
    }
}

- (void)buildAutoLayoutUI {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [DAITheme cardBg];
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 0.8;
    card.layer.borderColor = [DAITheme cardBorder].CGColor;
    card.clipsToBounds = YES;
    [self.view addSubview:card];

    UIStackView *vStack = [[UIStackView alloc] init];
    vStack.translatesAutoresizingMaskIntoConstraints = NO;
    vStack.axis = UILayoutConstraintAxisVertical;
    vStack.spacing = 12;
    vStack.alignment = UIStackViewAlignmentFill;
    [card addSubview:vStack];

    // Row 1: Current Account
    self.accountLabel = [[UILabel alloc] init];
    self.accountLabel.font = [UIFont boldSystemFontOfSize:14];
    self.accountLabel.textColor = [UIColor labelColor];
    self.accountLabel.numberOfLines = 1;
    self.accountLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.accountLabel.text = self.currentAccountSummary;
    [vStack addArrangedSubview:self.accountLabel];

    // Row 2: Exclude Mutual & Close Friends
    UIStackView *row2 = [[UIStackView alloc] init];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.alignment = UIStackViewAlignmentCenter;
    row2.spacing = 8;

    UILabel *exLbl = [[UILabel alloc] init];
    exLbl.text = @"自动排除互关 / 密友 / 特别关注";
    exLbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    exLbl.textColor = [UIColor labelColor];
    exLbl.adjustsFontSizeToFitWidth = YES;
    exLbl.minimumScaleFactor = 0.85;
    [exLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    self.excludeSwitch = [[UISwitch alloc] init];
    self.excludeSwitch.on = [DAIConfig shared].cleanerExcludeMutualAndClose;
    self.excludeSwitch.onTintColor = [DAITheme amberAccent];
    [self.excludeSwitch addTarget:self action:@selector(excludeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.excludeSwitch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.excludeSwitch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    [row2 addArrangedSubview:exLbl];
    [row2 addArrangedSubview:self.excludeSwitch];
    [vStack addArrangedSubview:row2];

    // Row 3: Inactive Days Segment
    UIStackView *row3 = [[UIStackView alloc] init];
    row3.axis = UILayoutConstraintAxisHorizontal;
    row3.alignment = UIStackViewAlignmentCenter;
    row3.spacing = 8;

    UILabel *daysLbl = [[UILabel alloc] init];
    daysLbl.text = @"停更判定天数";
    daysLbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    daysLbl.textColor = [UIColor labelColor];
    [daysLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    self.daysSegment = [[UISegmentedControl alloc] initWithItems:@[@"90天", @"180天", @"365天"]];
    NSInteger curDays = [DAIConfig shared].cleanerInactiveDays;
    self.daysSegment.selectedSegmentIndex = (curDays == 90) ? 0 : (curDays == 365 ? 2 : 1);
    [self.daysSegment addTarget:self action:@selector(daysChanged:) forControlEvents:UIControlEventValueChanged];
    [self.daysSegment.widthAnchor constraintEqualToConstant:186].active = YES;

    [row3 addArrangedSubview:daysLbl];
    [row3 addArrangedSubview:self.daysSegment];
    [vStack addArrangedSubview:row3];

    // Row 4: Live Progress Banner
    UIView *statusBox = [[UIView alloc] init];
    statusBox.backgroundColor = [UIColor tertiarySystemFillColor];
    statusBox.layer.cornerRadius = 10;
    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.font = [UIFont systemFontOfSize:12.5];
    self.statusLabel.textColor = [UIColor secondaryLabelColor];
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.text = self.statusText;
    [statusBox addSubview:self.statusLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.statusLabel.topAnchor constraintEqualToAnchor:statusBox.topAnchor constant:8],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:statusBox.bottomAnchor constant:-8],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:statusBox.leadingAnchor constant:10],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:statusBox.trailingAnchor constant:-10]
    ]];
    [vStack addArrangedSubview:statusBox];

    // Row 5: Three Equal-Width Action Buttons
    UIStackView *btnRow = [[UIStackView alloc] init];
    btnRow.axis = UILayoutConstraintAxisHorizontal;
    btnRow.distribution = UIStackViewDistributionFillEqually;
    btnRow.spacing = 10;
    [btnRow.heightAnchor constraintEqualToConstant:44].active = YES;

    self.scanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.scanButton.backgroundColor = [DAITheme amberAccent];
    [self.scanButton setTitle:@"开始扫描" forState:UIControlStateNormal];
    [self.scanButton setTitleColor:[UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    self.scanButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    self.scanButton.layer.cornerRadius = 11;
    [self.scanButton addTarget:self action:@selector(scanOrStopTapped) forControlEvents:UIControlEventTouchUpInside];

    self.selectAllButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.selectAllButton.backgroundColor = [DAITheme cardHighlightBg];
    [self.selectAllButton setTitle:@"全选/取消" forState:UIControlStateNormal];
    [self.selectAllButton setTitleColor:[DAITheme primaryText] forState:UIControlStateNormal];
    self.selectAllButton.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    self.selectAllButton.layer.cornerRadius = 11;
    [self.selectAllButton addTarget:self action:@selector(toggleSelectAllTapped) forControlEvents:UIControlEventTouchUpInside];

    self.unfollowButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.unfollowButton.backgroundColor = [DAITheme coralDanger];
    [self.unfollowButton setTitle:@"批量取关" forState:UIControlStateNormal];
    [self.unfollowButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.unfollowButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    self.unfollowButton.layer.cornerRadius = 11;
    [self.unfollowButton addTarget:self action:@selector(batchUnfollowTapped) forControlEvents:UIControlEventTouchUpInside];

    [btnRow addArrangedSubview:self.scanButton];
    [btnRow addArrangedSubview:self.selectAllButton];
    [btnRow addArrangedSubview:self.unfollowButton];
    [vStack addArrangedSubview:btnRow];

    // Results TableView pinned cleanly below the Top Control Card
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = 62;
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self.view addSubview:self.tableView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],

        [vStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [vStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [vStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [vStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],

        [self.tableView.topAnchor constraintEqualToAnchor:card.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

- (void)excludeChanged:(UISwitch *)sw {
    [DAIConfig shared].cleanerExcludeMutualAndClose = sw.isOn;
}

- (void)daysChanged:(UISegmentedControl *)seg {
    NSInteger days = (seg.selectedSegmentIndex == 0) ? 90 : (seg.selectedSegmentIndex == 2 ? 365 : 180);
    [DAIConfig shared].cleanerInactiveDays = days;
    [self.tableView reloadData];
}

- (NSArray<DAIFollowTargetItem *> *)allSelectedItems {
    NSMutableArray *arr = [NSMutableArray array];
    for (DAIFollowTargetItem *it in self.zombieItems) if (it.selected) [arr addObject:it];
    for (DAIFollowTargetItem *it in self.inactiveItems) if (it.selected) [arr addObject:it];
    return arr;
}

- (void)updateButtonsState {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.accountLabel.text = self.currentAccountSummary;
        self.statusLabel.text = self.statusText;
        if (self.isScanning) {
            [self.scanButton setTitle:@"停止扫描" forState:UIControlStateNormal];
            self.scanButton.backgroundColor = [UIColor systemOrangeColor];
            [self.scanButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else {
            [self.scanButton setTitle:@"开始扫描" forState:UIControlStateNormal];
            self.scanButton.backgroundColor = [DAITheme amberAccent];
            [self.scanButton setTitleColor:[UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
        }
        NSInteger selCnt = [self allSelectedItems].count;
        [self.unfollowButton setTitle:(selCnt > 0 ? [NSString stringWithFormat:@"取关(%ld)", (long)selCnt] : @"批量取关")
                             forState:UIControlStateNormal];
        self.unfollowButton.enabled = (!self.isScanning && !self.isUnfollowing && selCnt > 0);
        self.unfollowButton.alpha = self.unfollowButton.enabled ? 1.0 : 0.45;
        self.selectAllButton.enabled = (!self.isUnfollowing && (self.zombieItems.count + self.inactiveItems.count > 0));
    });
}

#pragma mark - Phase 1: Native Paginated Following List Scan (AWEUserFollowingManager + AWENetworkService)

- (void)scanOrStopTapped {
    if (self.isUnfollowing) return;
    if (self.isScanning) {
        self.cancelRequested = YES;
        self.statusText = [NSString stringWithFormat:@"已停止扫描 · 已扫 %ld 人，命中 %lu（注销 %lu / 停更 %lu）",
                           (long)self.scannedCount,
                           (unsigned long)(self.zombieItems.count + self.inactiveItems.count),
                           (unsigned long)self.zombieItems.count,
                           (unsigned long)self.inactiveItems.count];
        self.isScanning = NO;
        [self updateButtonsState];
        [self.tableView reloadData];
        return;
    }

    [self refreshCurrentAccountInfo];
    id loginUser = DAIGetCurrentDouyinLoginUser();
    NSString *myUID = DAICleanStr(DAICleanKVC(loginUser, @"userID"));
    NSString *mySecUID = DAICleanStr(DAICleanKVC(loginUser, @"secUserID"));
    if (myUID.length == 0 && mySecUID.length == 0) {
        self.statusText = @"❌ 仍未获取到当前登录账号，请先回到抖音「我」主页刷新一次后再点开始扫描";
        [self updateButtonsState];
        return;
    }

    [self.zombieItems removeAllObjects];
    [self.inactiveItems removeAllObjects];
    [self.pendingPostCheckUsers removeAllObjects];
    [self.seenUIDs removeAllObjects];
    self.scannedCount = 0;
    self.skippedProtectedCount = 0;
    self.postCheckedCount = 0;
    self.postTotalToCheck = 0;
    self.isScanning = YES;
    self.cancelRequested = NO;
    self.statusText = @"阶段 1/2：正在读取关注列表…";
    [self.tableView reloadData];
    [self updateButtonsState];

    // Primary path: Douyin native AWEUserFollowingManager (same engine as DY778!)
    Class mgrCls = NSClassFromString(@"AWEUserFollowingManager");
    SEL fetchSel = NSSelectorFromString(@"fetchUserFollowingWithCompletion:");
    if (mgrCls) {
        id mgr = [[mgrCls alloc] init];
        if (mgr && [mgr respondsToSelector:fetchSel]) {
            self.followingManager = mgr;
            [self fetchNextPageWithNativeManagerPageIndex:1 myUID:myUID mySecUID:mySecUID];
            return;
        }
    }

    // Fallback path: Douyin native signed AWENetworkService
    [self fetchFollowingViaAWENetworkMaxTime:0 myUID:myUID mySecUID:mySecUID];
}

- (void)fetchNextPageWithNativeManagerPageIndex:(NSInteger)pageIdx myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested || !self.followingManager) {
        [self finishScanWithNote:@"已停止扫描"];
        return;
    }
    SEL fetchSel = NSSelectorFromString(@"fetchUserFollowingWithCompletion:");
    __weak typeof(self) weakSelf = self;
    __block BOOL pageHandled = NO;

    // 7-second safety watchdog: if AWEUserFollowingManager doesn't respond, fall back to signed AWENetworkService
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.cancelRequested || pageHandled) return;
        pageHandled = YES;
        if (pageIdx == 1 && strongSelf.scannedCount == 0) {
            strongSelf.statusText = @"阶段 1/2：原生管理器超时，自动切换抖音签名接口扫描…";
            [strongSelf updateButtonsState];
            [strongSelf fetchFollowingViaAWENetworkMaxTime:0 myUID:myUID mySecUID:mySecUID];
        } else {
            [strongSelf startPhase2InactiveCheck];
        }
    });

    @try {
        void (^cb)(id, id) = ^(id arg1, id arg2) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf.cancelRequested || pageHandled) return;
                pageHandled = YES;

                // Handle either (resp, err) or (err, resp) or array directly
                id resp = nil;
                if ([arg1 isKindOfClass:[NSArray class]] || DAICleanKVC(arg1, @"userList") || DAICleanKVC(arg1, @"followings")) {
                    resp = arg1;
                } else if ([arg2 isKindOfClass:[NSArray class]] || DAICleanKVC(arg2, @"userList") || DAICleanKVC(arg2, @"followings")) {
                    resp = arg2;
                }

                NSArray *users = nil;
                if ([resp isKindOfClass:[NSArray class]]) {
                    users = (NSArray *)resp;
                } else if (resp) {
                    users = DAICleanKVC(resp, @"userList") ?: DAICleanKVC(resp, @"followings");
                }
                if (![users isKindOfClass:[NSArray class]] || users.count == 0) {
                    id mgrUsers = DAICleanKVC(strongSelf.followingManager, @"userList") ?: DAICleanKVC(strongSelf.followingManager, @"followingList") ?: DAICleanKVC(strongSelf.followingManager, @"dataSource");
                    if ([mgrUsers isKindOfClass:[NSArray class]]) users = (NSArray *)mgrUsers;
                }
                if (![users isKindOfClass:[NSArray class]]) users = @[];

                if (pageIdx == 1 && users.count == 0) {
                    strongSelf.statusText = @"阶段 1/2：切换抖音原生签名接口分页扫描…";
                    [strongSelf updateButtonsState];
                    [strongSelf fetchFollowingViaAWENetworkMaxTime:0 myUID:myUID mySecUID:mySecUID];
                    return;
                }

                NSInteger newlyAdded = 0;
                for (id userObj in users) {
                    if ([userObj isKindOfClass:[NSDictionary class]]) {
                        if ([strongSelf ingestUserDict:(NSDictionary *)userObj]) newlyAdded++;
                    } else {
                        if ([strongSelf ingestUserModel:userObj]) newlyAdded++;
                    }
                }

                BOOL hasMore = [DAICleanKVC(resp, @"hasMore") boolValue] || [DAICleanKVC(strongSelf.followingManager, @"hasMore") boolValue];
                strongSelf.statusText = [NSString stringWithFormat:@"阶段 1/2：已扫描 %ld 人（已命中注销 %lu · 待查停更 %lu · 已排除保护 %ld）",
                                         (long)strongSelf.scannedCount,
                                         (unsigned long)strongSelf.zombieItems.count,
                                         (unsigned long)strongSelf.pendingPostCheckUsers.count,
                                         (long)strongSelf.skippedProtectedCount];
                [strongSelf.tableView reloadData];
                [strongSelf updateButtonsState];

                if (hasMore && users.count > 0 && newlyAdded > 0 && pageIdx < 120) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [strongSelf fetchNextPageWithNativeManagerPageIndex:pageIdx + 1 myUID:myUID mySecUID:mySecUID];
                    });
                } else {
                    [strongSelf startPhase2InactiveCheck];
                }
            });
        };
        ((void (*)(id, SEL, id))objc_msgSend)(self.followingManager, fetchSel, cb);
    } @catch (NSException *e) {
        pageHandled = YES;
        [self fetchFollowingViaAWENetworkMaxTime:0 myUID:myUID mySecUID:mySecUID];
    }
}

- (void)fetchFollowingViaAWENetworkMaxTime:(long long)maxTime myUID:(NSString *)myUID mySecUID:(NSString *)mySecUID {
    if (self.cancelRequested) {
        [self finishScanWithNote:@"已停止扫描"];
        return;
    }
    NSMutableDictionary *params = [@{
        @"count": @"20",
        @"max_time": [NSString stringWithFormat:@"%lld", maxTime],
        @"offset": @"0",
        @"source_type": @"2"
    } mutableCopy];
    if (myUID.length > 0) params[@"user_id"] = myUID;
    if (mySecUID.length > 0) params[@"sec_user_id"] = mySecUID;

    __weak typeof(self) weakSelf = self;
    DAICleanerNativeGet(@"https://aweme.snssdk.com/aweme/v1/user/following/list/", params, ^(NSDictionary *json, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.cancelRequested) return;
            if (!json) {
                [strongSelf finishScanWithNote:[NSString stringWithFormat:@"拉取关注列表受限：%@", err.localizedDescription ?: @"空响应"]];
                return;
            }
            NSArray *list = [json[@"followings"] isKindOfClass:[NSArray class]] ? json[@"followings"] : ([json[@"user_list"] isKindOfClass:[NSArray class]] ? json[@"user_list"] : @[]);
            NSInteger newlyAdded = 0;
            for (NSDictionary *u in list) {
                if ([u isKindOfClass:[NSDictionary class]] && [strongSelf ingestUserDict:u]) newlyAdded++;
            }
            BOOL hasMore = [json[@"has_more"] boolValue];
            long long nextMax = [json[@"min_time"] longLongValue];
            strongSelf.statusText = [NSString stringWithFormat:@"阶段 1/2：已扫描 %ld 人（已命中注销 %lu · 待查停更 %lu）",
                                     (long)strongSelf.scannedCount,
                                     (unsigned long)strongSelf.zombieItems.count,
                                     (unsigned long)strongSelf.pendingPostCheckUsers.count];
            [strongSelf.tableView reloadData];
            [strongSelf updateButtonsState];

            if (hasMore && nextMax > 0 && nextMax != maxTime && newlyAdded > 0 && strongSelf.scannedCount < 3000) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [strongSelf fetchFollowingViaAWENetworkMaxTime:nextMax myUID:myUID mySecUID:mySecUID];
                });
            } else {
                [strongSelf startPhase2InactiveCheck];
            }
        });
    });
}

#pragma mark - Account Classification Helpers

- (BOOL)isResetNicknameFormat:(NSString *)nick {
    if (nick.length == 0) return YES;
    if ([nick containsString:@"已注销"] || [nick containsString:@"账号已注销"] || [nick containsString:@"用户已注销"] || [nick containsString:@"封禁"]) {
        return YES;
    }
    NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:@"^用户\\d{6,}$" options:0 error:nil];
    return ([rx numberOfMatchesInString:nick options:0 range:NSMakeRange(0, nick.length)] > 0);
}

- (BOOL)ingestUserModel:(id)userObj {
    if (!userObj) return NO;
    NSString *uid = DAICleanStr(DAICleanKVC(userObj, @"userID"));
    NSString *secUid = DAICleanStr(DAICleanKVC(userObj, @"secUserID"));
    NSString *dedup = uid.length > 0 ? uid : secUid;
    if (dedup.length == 0 || [self.seenUIDs containsObject:dedup]) return NO;
    [self.seenUIDs addObject:dedup];
    self.scannedCount++;

    // Mutual friend / Close friend / Special follow protection (exact DY778 properties!)
    if ([DAIConfig shared].cleanerExcludeMutualAndClose) {
        NSInteger followStatus = [DAICleanKVC(userObj, @"followStatus") integerValue];
        NSInteger followerStatus = [DAICleanKVC(userObj, @"followerStatus") integerValue];
        NSInteger closeFriend = [DAICleanKVC(userObj, @"closeFriendsStatus") integerValue];
        NSInteger specialFollow = [DAICleanKVC(userObj, @"specialFollowStatus") integerValue];
        if (followStatus == 2 || followerStatus == 1 || closeFriend > 0 || specialFollow > 0) {
            self.skippedProtectedCount++;
            return YES;
        }
    }

    NSString *nick = DAICleanStr(DAICleanKVC(userObj, @"nickname"));
    NSString *avatar = DAICleanExtractAvatarURL(DAICleanKVC(userObj, @"avatarThumb") ?: DAICleanKVC(userObj, @"avatarMedium"));
    NSInteger awemeCount = [DAICleanKVC(userObj, @"awemeCount") integerValue];
    BOOL isBlocked = [DAICleanKVC(userObj, @"isBlocked") boolValue];
    BOOL userCanceled = [DAICleanKVC(userObj, @"userCanceled") boolValue];
    id statusVal = DAICleanKVC(userObj, @"status");
    BOOL statusAbnormal = (statusVal != nil && [statusVal integerValue] == 0);
    BOOL resetNick = [self isResetNicknameFormat:nick];
    BOOL defaultAvatar = (avatar.length == 0 || [avatar containsString:@"default"] || [avatar containsString:@"300x300.jpeg"]);

    if (userCanceled || isBlocked || statusAbnormal || [nick containsString:@"已注销"] || [nick containsString:@"封禁"] || (resetNick && (awemeCount == 0 || defaultAvatar))) {
        DAIFollowTargetItem *it = [[DAIFollowTargetItem alloc] init];
        it.uid = uid;
        it.secUid = secUid;
        it.nickname = nick.length > 0 ? nick : [NSString stringWithFormat:@"异常账号(%@)", uid];
        it.avatarURL = avatar;
        it.category = DAICleanerCategoryZombie;
        it.reasonText = (userCanceled || [nick containsString:@"注销"]) ? @"账号已注销" : (isBlocked ? @"封禁/状态异常" : @"疑似注销/系统重置号");
        it.lastUpdateText = awemeCount > 0 ? [NSString stringWithFormat:@"残留作品 %ld", (long)awemeCount] : @"无有效作品";
        it.selected = YES;
        it.rawUserModel = userObj;
        [self.zombieItems addObject:it];
        return YES;
    }

    // Queue for Phase 2 latest-post recency check
    NSMutableDictionary *entry = [@{
        @"uid": uid,
        @"secUid": secUid,
        @"nickname": nick.length > 0 ? nick : uid,
        @"avatar": avatar,
        @"awemeCount": @(awemeCount)
    } mutableCopy];
    entry[@"rawUserModel"] = userObj;
    [self.pendingPostCheckUsers addObject:entry];
    return YES;
}

- (BOOL)ingestUserDict:(NSDictionary *)u {
    NSString *uid = DAICleanStr(u[@"uid"]);
    NSString *secUid = DAICleanStr(u[@"sec_uid"]);
    NSString *dedup = uid.length > 0 ? uid : secUid;
    if (dedup.length == 0 || [self.seenUIDs containsObject:dedup]) return NO;
    [self.seenUIDs addObject:dedup];
    self.scannedCount++;

    if ([DAIConfig shared].cleanerExcludeMutualAndClose) {
        NSInteger followStatus = [u[@"follow_status"] integerValue];
        NSInteger followerStatus = [u[@"follower_status"] integerValue];
        NSInteger closeFriend = [u[@"close_friend_type"] integerValue];
        NSInteger specialFollow = [u[@"special_follow_status"] integerValue];
        if (followStatus == 2 || followerStatus == 1 || closeFriend > 0 || specialFollow > 0) {
            self.skippedProtectedCount++;
            return YES;
        }
    }

    NSString *nick = DAICleanStr(u[@"nickname"]);
    NSString *avatar = DAICleanExtractAvatarURL(u[@"avatar_thumb"] ?: u[@"avatar_medium"]);
    NSInteger awemeCount = [u[@"aweme_count"] integerValue];
    BOOL userCanceled = [u[@"user_canceled"] boolValue];
    BOOL isBlocked = [u[@"is_blocked"] boolValue];
    BOOL resetNick = [self isResetNicknameFormat:nick];
    BOOL defaultAvatar = (avatar.length == 0 || [avatar containsString:@"default"]);

    if (userCanceled || isBlocked || [nick containsString:@"已注销"] || [nick containsString:@"封禁"] || (resetNick && (awemeCount == 0 || defaultAvatar))) {
        DAIFollowTargetItem *it = [[DAIFollowTargetItem alloc] init];
        it.uid = uid;
        it.secUid = secUid;
        it.nickname = nick.length > 0 ? nick : uid;
        it.avatarURL = avatar;
        it.category = DAICleanerCategoryZombie;
        it.reasonText = (userCanceled || [nick containsString:@"注销"]) ? @"账号已注销" : @"疑似注销/异常账号";
        it.lastUpdateText = awemeCount > 0 ? [NSString stringWithFormat:@"作品 %ld", (long)awemeCount] : @"无作品";
        it.selected = YES;
        [self.zombieItems addObject:it];
        return YES;
    }

    [self.pendingPostCheckUsers addObject:@{
        @"uid": uid,
        @"secUid": secUid,
        @"nickname": nick.length > 0 ? nick : uid,
        @"avatar": avatar,
        @"awemeCount": @(awemeCount)
    }];
    return YES;
}

#pragma mark - Phase 2: Check Latest Post Date via Signed AWENetworkService

- (void)startPhase2InactiveCheck {
    if (self.cancelRequested) {
        [self finishScanWithNote:@"已停止扫描"];
        return;
    }
    self.postTotalToCheck = self.pendingPostCheckUsers.count;
    self.postCheckedCount = 0;
    if (self.postTotalToCheck == 0) {
        [self finishScanWithNote:@"扫描完成"];
        return;
    }
    [self checkNextUserLatestPostAtIndex:0];
}

- (void)checkNextUserLatestPostAtIndex:(NSInteger)idx {
    if (self.cancelRequested || idx >= (NSInteger)self.pendingPostCheckUsers.count) {
        [self finishScanWithNote:self.cancelRequested ? @"已停止扫描" : @"扫描完成"];
        return;
    }

    NSDictionary *entry = self.pendingPostCheckUsers[idx];
    NSString *uid = entry[@"uid"];
    NSString *secUid = entry[@"secUid"];
    NSString *nick = entry[@"nickname"];
    NSString *avatar = entry[@"avatar"];
    NSInteger awemeCount = [entry[@"awemeCount"] integerValue];
    id rawModel = entry[@"rawUserModel"];

    self.postCheckedCount = idx + 1;
    self.statusText = [NSString stringWithFormat:@"阶段 2/2：检测停更进度 %ld/%ld · 命中 %lu（注销 %lu / 停更 %lu）",
                       (long)self.postCheckedCount,
                       (long)self.postTotalToCheck,
                       (unsigned long)(self.zombieItems.count + self.inactiveItems.count),
                       (unsigned long)self.zombieItems.count,
                       (unsigned long)self.inactiveItems.count];
    [self updateButtonsState];

    // Fast path: 0 public works -> immediately classify as inactive without burning a network call
    if (awemeCount == 0) {
        DAIFollowTargetItem *it = [[DAIFollowTargetItem alloc] init];
        it.uid = uid;
        it.secUid = secUid;
        it.nickname = nick;
        it.avatarURL = avatar;
        it.category = DAICleanerCategoryInactive;
        it.reasonText = @"0 公开作品 / 长期未更新";
        it.lastUpdateText = @"无公开作品";
        it.selected = NO;
        it.rawUserModel = rawModel;
        [self.inactiveItems addObject:it];
        [self.tableView reloadData];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self checkNextUserLatestPostAtIndex:idx + 1];
        });
        return;
    }

    NSMutableDictionary *params = [@{@"count": @"5", @"max_cursor": @"0"} mutableCopy];
    if (uid.length > 0) params[@"user_id"] = uid;
    if (secUid.length > 0) params[@"sec_user_id"] = secUid;

    __weak typeof(self) weakSelf = self;
    DAICleanerNativeGet(@"https://aweme.snssdk.com/aweme/v1/aweme/post/", params, ^(NSDictionary *json, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.cancelRequested) return;

            NSArray *awemes = [json[@"aweme_list"] isKindOfClass:[NSArray class]] ? json[@"aweme_list"] : nil;
            long long latestTS = 0;
            for (NSDictionary *aw in awemes) {
                if (![aw isKindOfClass:[NSDictionary class]]) continue;
                long long ts = [aw[@"create_time"] longLongValue];
                if (ts > latestTS) latestTS = ts; // Max across top 5 avoids pinned old video false positive!
            }

            NSInteger thresholdDays = [DAIConfig shared].cleanerInactiveDays;
            if (thresholdDays < 30) thresholdDays = 180;
            NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

            if (latestTS > 0) {
                NSInteger daysAgo = (NSInteger)((now - (NSTimeInterval)latestTS) / 86400.0);
                if (daysAgo >= thresholdDays) {
                    NSDateFormatter *df = [[NSDateFormatter alloc] init];
                    df.dateFormat = @"yyyy-MM-dd";
                    NSString *dateStr = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:latestTS]];

                    DAIFollowTargetItem *it = [[DAIFollowTargetItem alloc] init];
                    it.uid = uid;
                    it.secUid = secUid;
                    it.nickname = nick;
                    it.avatarURL = avatar;
                    it.category = DAICleanerCategoryInactive;
                    it.reasonText = [NSString stringWithFormat:@"停更 %ld 天（>%ld天）", (long)daysAgo, (long)thresholdDays];
                    it.lastUpdateText = [NSString stringWithFormat:@"最后更新：%@", dateStr];
                    it.selected = YES;
                    it.rawUserModel = rawModel;
                    [strongSelf.inactiveItems addObject:it];
                    [strongSelf.tableView reloadData];
                }
            }

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf checkNextUserLatestPostAtIndex:idx + 1];
            });
        });
    });
}

- (void)finishScanWithNote:(NSString *)note {
    self.isScanning = NO;
    self.statusText = [NSString stringWithFormat:@"%@ · 共扫描 %ld 人，命中 %lu（已注销 %lu · 长期停更 %lu · 已保护 %ld）",
                       note,
                       (long)self.scannedCount,
                       (unsigned long)(self.zombieItems.count + self.inactiveItems.count),
                       (unsigned long)self.zombieItems.count,
                       (unsigned long)self.inactiveItems.count,
                       (long)self.skippedProtectedCount];
    [self.tableView reloadData];
    [self updateButtonsState];
}

#pragma mark - Select All & Safe Batch Unfollow (AWEConcernRelation + AWENetworkService)

- (void)toggleSelectAllTapped {
    NSInteger total = self.zombieItems.count + self.inactiveItems.count;
    BOOL targetState = ([self allSelectedItems].count < total);
    for (DAIFollowTargetItem *it in self.zombieItems) it.selected = targetState;
    for (DAIFollowTargetItem *it in self.inactiveItems) it.selected = targetState;
    [self.tableView reloadData];
    [self updateButtonsState];
}

- (void)batchUnfollowTapped {
    NSArray<DAIFollowTargetItem *> *targets = [self allSelectedItems];
    if (targets.count == 0) return;

    NSString *msg = [NSString stringWithFormat:@"即将批量取关选中的 %lu 个账号。\n\n为防触发接口频控，每次取关内置 1.5～3.0 秒随机安全间隔，失败自动跳过并在完成后汇总。",
                     (unsigned long)targets.count];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"确认批量取关" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"开始安全取关" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        self.isUnfollowing = YES;
        self.cancelRequested = NO;
        [self updateButtonsState];
        [self unfollowQueue:targets index:0 successCount:0 failCount:0];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)performNativeUnfollowItem:(DAIFollowTargetItem *)item completion:(void (^)(BOOL ok))completion {
    // Primary (verified DY778 native engine): +[AWEConcernRelation unfollow:ctx completion:]
    Class relCls = NSClassFromString(@"AWEConcernRelation");
    Class ctxCls = NSClassFromString(@"AWEUserRelationContext");
    SEL unfollowSel = NSSelectorFromString(@"unfollow:completion:");
    if (relCls && ctxCls && item.rawUserModel && [relCls respondsToSelector:unfollowSel]) {
        @try {
            id ctx = [[ctxCls alloc] init];
            if ([ctx respondsToSelector:NSSelectorFromString(@"setUser:")]) {
                [ctx setValue:item.rawUserModel forKey:@"user"];
            }
            if ([ctx respondsToSelector:NSSelectorFromString(@"setNeedFakeFollow:")]) {
                [ctx setValue:@NO forKey:@"needFakeFollow"];
            }
            void (^cb)(id, NSError *) = ^(id resp, NSError *err) {
                BOOL ok = (err == nil);
                if (resp && [resp respondsToSelector:NSSelectorFromString(@"statusCode")]) {
                    NSInteger sc = [[resp valueForKey:@"statusCode"] integerValue];
                    if (sc != 0) ok = NO;
                }
                if (completion) completion(ok);
            };
            ((void (*)(id, SEL, id, id))objc_msgSend)(relCls, unfollowSel, ctx, cb);
            return;
        } @catch (NSException *e) {}
    }

    // Fallback: signed AWENetworkService commit/follow/user
    NSMutableDictionary *params = [@{@"type": @"0", @"channel_id": @"0"} mutableCopy];
    if (item.uid.length > 0) params[@"user_id"] = item.uid;
    if (item.secUid.length > 0) params[@"sec_user_id"] = item.secUid;
    DAICleanerNativeGet(@"https://aweme.snssdk.com/aweme/v1/commit/follow/user/", params, ^(NSDictionary *json, NSError *err) {
        BOOL ok = (err == nil && json != nil && [json[@"status_code"] integerValue] == 0);
        if (completion) completion(ok);
    });
}

- (void)unfollowQueue:(NSArray<DAIFollowTargetItem *> *)queue
                index:(NSInteger)idx
         successCount:(NSInteger)succ
            failCount:(NSInteger)fail {
    if (self.cancelRequested || idx >= (NSInteger)queue.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.isUnfollowing = NO;
            self.statusText = [NSString stringWithFormat:@"清理完成 · 成功取关 %ld 个，跳过/失败 %ld 个", (long)succ, (long)fail];
            [self.tableView reloadData];
            [self updateButtonsState];
            UIAlertController *done = [UIAlertController alertControllerWithTitle:@"清理完成"
                                                                          message:[NSString stringWithFormat:@"本次成功取关 %ld 个账号，失败跳过 %ld 个。", (long)succ, (long)fail]
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [done addAction:[UIAlertAction actionWithTitle:@"好的" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:done animated:YES completion:nil];
        });
        return;
    }

    DAIFollowTargetItem *item = queue[idx];
    self.statusText = [NSString stringWithFormat:@"正在安全取关 %ld/%lu：%@（已成功 %ld）",
                       (long)(idx + 1), (unsigned long)queue.count, item.nickname, (long)succ];
    [self updateButtonsState];

    __weak typeof(self) weakSelf = self;
    [self performNativeUnfollowItem:item completion:^(BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSInteger nextSucc = succ + (ok ? 1 : 0);
            NSInteger nextFail = fail + (ok ? 0 : 1);
            if (ok) {
                [strongSelf.zombieItems removeObject:item];
                [strongSelf.inactiveItems removeObject:item];
                [strongSelf.tableView reloadData];
            }
            // Randomized 1.5 - 3.0s safety interval to avoid rate limiting
            double delay = 1.5 + ((double)(arc4random_uniform(1501)) / 1000.0);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf unfollowQueue:queue index:idx + 1 successCount:nextSucc failCount:nextFail];
            });
        });
    }];
}

#pragma mark - TableView DataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return [NSString stringWithFormat:@"已注销 / 封禁号（%lu）", (unsigned long)self.zombieItems.count];
    }
    return [NSString stringWithFormat:@"长期停更号 · 超过 %ld 天（%lu）",
            (long)[DAIConfig shared].cleanerInactiveDays,
            (unsigned long)self.inactiveItems.count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (section == 0) ? self.zombieItems.count : self.inactiveItems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"DAICleanerRow";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.imageView.layer.cornerRadius = 18;
        cell.imageView.clipsToBounds = YES;
        cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    }

    DAIFollowTargetItem *it = (indexPath.section == 0) ? self.zombieItems[indexPath.row] : self.inactiveItems[indexPath.row];
    cell.textLabel.text = it.nickname;
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", it.reasonText, it.lastUpdateText];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = it.selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;

    UIImage *cached = it.avatarURL.length > 0 ? [self.avatarCache objectForKey:it.avatarURL] : nil;
    if (cached) {
        cell.imageView.image = cached;
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"person.crop.circle.fill"];
        if (it.avatarURL.length > 0) {
            NSString *urlKey = it.avatarURL;
            NSURL *u = [NSURL URLWithString:urlKey];
            if (u) {
                __weak typeof(self) weakSelf = self;
                [[[NSURLSession sharedSession] dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                    if (data.length > 0) {
                        UIImage *raw = [UIImage imageWithData:data];
                        if (raw) {
                            UIGraphicsBeginImageContextWithOptions(CGSizeMake(36, 36), NO, 0);
                            [raw drawInRect:CGRectMake(0, 0, 36, 36)];
                            UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
                            UIGraphicsEndImageContext();
                            if (thumb) {
                                [weakSelf.avatarCache setObject:thumb forKey:urlKey];
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    UITableViewCell *c = [weakSelf.tableView cellForRowAtIndexPath:indexPath];
                                    if (c) { c.imageView.image = thumb; [c setNeedsLayout]; }
                                });
                            }
                        }
                    }
                }] resume];
            }
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    DAIFollowTargetItem *it = (indexPath.section == 0) ? self.zombieItems[indexPath.row] : self.inactiveItems[indexPath.row];
    it.selected = !it.selected;
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self updateButtonsState];
}

@end
