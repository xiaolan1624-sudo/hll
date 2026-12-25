#import "DAIJokerProfile.h"
#import "DAIGlassTheme.h"

static UIViewController *DAIMakeClosedSourceNoticeVC(NSString *title) {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = title;
    vc.view.backgroundColor = [UIColor systemBackgroundColor];
    UILabel *lbl = [[UILabel alloc] init];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    lbl.numberOfLines = 0;
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor secondaryLabelColor];
    lbl.text = [NSString stringWithFormat:@"「%@」为官方完整版闭源扩展模块。\n\n如需完整体验，请前往官方频道获取预编译安装包：\nhttps://t.me/HJJHleper", title];
    [vc.view addSubview:lbl];
    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:28.0],
        [lbl.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-28.0],
        [lbl.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor]
    ]];
    return vc;
}

@implementation DAIJokerProfile
+ (void)install {}
+ (void)syncWithConfig {}
+ (BOOL)isCurrentlyActive { return NO; }
+ (nullable NSString *)activeTargetSummary { return nil; }
+ (void)restoreOriginalProfileWithToast:(BOOL)showToast {}
+ (void)triggerFromCurrentScreenAuthor {}
+ (void)promptTargetInputFromViewController:(UIViewController *)presenter onActivated:(nullable void (^)(void))onActivated {
    if (!presenter) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"官方完整版专属模块"
                                                                message:@"「伪装主页」为官方完整版闭源模块，请前往 https://t.me/HJJHleper 获取完整版安装包。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"好的" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:al animated:YES completion:nil];
}
+ (void)presentDisclaimerGateFromViewController:(UIViewController *)presenter onAccepted:(nullable void (^)(void))onAccepted {
    [self promptTargetInputFromViewController:presenter onActivated:onAccepted];
}
@end

@implementation DAIGlassTheme
+ (void)installIfEnabled {}
+ (void)refreshAllVisibleTargets {}
+ (NSString *)summaryTextForCurrentConfig { return @"官方完整版闭源模块"; }
+ (UIViewController *)createSettingsViewController { return DAIMakeClosedSourceNoticeVC(@"琉璃主题"); }
+ (UIViewController *)createCustomProfileStatsViewController { return DAIMakeClosedSourceNoticeVC(@"主页数据自定义"); }
+ (NSString *)customProfileStatsSummaryText { return @"官方完整版闭源模块"; }
@end
