#import "DAIUpdateChecker.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"
#import "DAIDiagnosticLog.h"

static NSString * const kDAIUpdateSkippedVersionKey = @"dai_v101_update_skipped_version";

static BOOL gUpdateColdCheckStarted = NO;
static BOOL gUpdateManualCheckInFlight = NO;
static __weak UIAlertController *gActiveUpdateAlert = nil;

static NSString *DAICleanVersionString(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]]) return @"";
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"v"] || [s hasPrefix:@"V"]) {
        s = [s substringFromIndex:1];
    }
    return s;
}

static BOOL DAIIsVersionNewer(NSString *remoteVer, NSString *localVer) {
    NSString *r = DAICleanVersionString(remoteVer);
    NSString *l = DAICleanVersionString(localVer);
    if (r.length == 0 || l.length == 0) return NO;
    NSArray<NSString *> *rp = [r componentsSeparatedByString:@"."];
    NSArray<NSString *> *lp = [l componentsSeparatedByString:@"."];
    NSUInteger n = MAX(rp.count, lp.count);
    for (NSUInteger i = 0; i < n; i++) {
        NSInteger rv = (i < rp.count) ? [rp[i] integerValue] : 0;
        NSInteger lv = (i < lp.count) ? [lp[i] integerValue] : 0;
        if (rv > lv) return YES;
        if (rv < lv) return NO;
    }
    return NO;
}

static UIViewController * _Nullable DAIResolvePresentableHost(UIViewController * _Nullable preferred) {
    if (preferred && preferred.viewIfLoaded.window && !preferred.isBeingDismissed && !preferred.presentedViewController) {
        return preferred;
    }
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (top && top.viewIfLoaded.window && !top.isBeingDismissed && !top.presentedViewController) {
        return top;
    }
    return nil;
}

static void DAIFetchCustomServerUpdate(BOOL forceFresh,
                                       void (^completion)(NSDictionary * _Nullable info, NSString * _Nullable errSummary)) {
    NSString *serverURL = kDAICustomUpdateServerURL;
    if (serverURL.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, @"NOT_CONFIGURED");
        });
        return;
    }

    long bucket = forceFresh
        ? (long)[[NSDate date] timeIntervalSince1970]
        : (long)([[NSDate date] timeIntervalSince1970] / 60);
    NSString *sep = [serverURL containsString:@"?"] ? @"&" : @"?";
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@t=%ld", serverURL, sep, bucket]];
    if (!u) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, @"服务器地址格式无效");
        });
        return;
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = 6.0;
    cfg.timeoutIntervalForResource = 8.0;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:[NSString stringWithFormat:@"QuanDouNengDouyinHelper/%@", [DAIConfig pluginVersion]] forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        if (!err && code >= 200 && code < 300 && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = (NSDictionary *)obj;
                NSString *ver = DAICleanVersionString([d[@"version"] isKindOfClass:[NSString class]] ? d[@"version"] : @"");
                if (ver.length > 0) {
                    NSString *notes = [d[@"notes"] isKindOfClass:[NSString class]] ? d[@"notes"] : @"• 优化体验与兼容性适配";
                    NSString *url = [d[@"url"] isKindOfClass:[NSString class]] ? d[@"url"] : kDAITelegramChannelURL;
                    NSDictionary *parsed = @{
                        @"version": ver,
                        @"notes": notes,
                        @"url": url,
                        @"force": @([d[@"force"] boolValue])
                    };
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (completion) completion(parsed, nil);
                    });
                    return;
                }
            }
        }
        NSString *reason = err ? (err.localizedDescription ?: @"连接超时") : [NSString stringWithFormat:@"HTTP %ld", (long)code];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, reason);
        });
    }] resume];
}

static void DAIPresentUpdateAlert(NSDictionary *info, UIViewController * _Nullable presenter, BOOL manualCheck) {
    if (gActiveUpdateAlert && gActiveUpdateAlert.presentingViewController) return;
    UIViewController *host = DAIResolvePresentableHost(presenter);
    if (!host) return;

    NSString *remoteVer = info[@"version"] ?: @"";
    NSString *localVer = [DAIConfig pluginVersion];
    NSString *notes = info[@"notes"] ?: @"• 新版本已发布";
    NSString *targetURL = info[@"url"] ?: kDAITelegramChannelURL;
    BOOL isForce = [info[@"force"] boolValue];

    NSString *msg = [NSString stringWithFormat:@"当前版本：v%@  →  最新：v%@\n\n%@", localVer, remoteVer, notes];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"发现新版本 v%@", remoteVer]
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"前往更新 / TG 频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:targetURL];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    if (!isForce) {
        [al addAction:[UIAlertAction actionWithTitle:@"稍后再说" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            if (!manualCheck) {
                [[NSUserDefaults standardUserDefaults] setObject:remoteVer forKey:kDAIUpdateSkippedVersionKey];
            }
        }]];
    }
    gActiveUpdateAlert = al;
    [host presentViewController:al animated:YES completion:nil];
}

@implementation DAIUpdateChecker

+ (void)checkOnColdLaunchIfEnabled {
    if (gUpdateColdCheckStarted) return;
    gUpdateColdCheckStarted = YES;

    if (![DAIConfig shared].autoCheckUpdateEnabled) return;
    // 国内更新服务器暂未配置时零外联请求
    if (kDAICustomUpdateServerURL.length == 0) {
        [DAIDiagnosticLog recordEvent:@"更新检测：国内更新服务器待配置，跳过静默请求"];
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DAIFetchCustomServerUpdate(NO, ^(NSDictionary * _Nullable info, NSString * _Nullable errSummary) {
            if (!info) return;
            NSString *remoteVer = info[@"version"] ?: @"";
            if (!DAIIsVersionNewer(remoteVer, [DAIConfig pluginVersion])) return;
            NSString *skipped = [[NSUserDefaults standardUserDefaults] stringForKey:kDAIUpdateSkippedVersionKey] ?: @"";
            if (![info[@"force"] boolValue] && [skipped isEqualToString:remoteVer]) return;
            DAIPresentUpdateAlert(info, nil, NO);
        });
    });
}

+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter {
    [self checkManuallyFromViewController:presenter completion:nil];
}

+ (void)checkManuallyFromViewController:(nullable UIViewController *)presenter
                             completion:(nullable void (^)(void))completion {
    if (gUpdateManualCheckInFlight) return;
    gUpdateManualCheckInFlight = YES;

    __weak UIViewController *weakPresenter = presenter;
    DAIFetchCustomServerUpdate(YES, ^(NSDictionary * _Nullable info, NSString * _Nullable errSummary) {
        gUpdateManualCheckInFlight = NO;
        if (completion) completion();

        UIViewController *host = DAIResolvePresentableHost(weakPresenter);
        if (!host) return;

        if ([errSummary isEqualToString:@"NOT_CONFIGURED"]) {
            NSString *msg = [NSString stringWithFormat:@"当前版本：%@ v%@\n\n国内更新下发服务器暂未接入，请先加入官方 TG 频道获取最新版本与更新公告：\n%@",
                             [DAIConfig pluginDisplayName], [DAIConfig pluginVersion], kDAITelegramChannelURL];
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"更新提示" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"打开 TG 频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSURL *u = [NSURL URLWithString:kDAITelegramChannelURL];
                if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
            }]];
            [al addAction:[UIAlertAction actionWithTitle:@"复制频道链接" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [UIPasteboard generalPasteboard].string = kDAITelegramChannelURL;
            }]];
            [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:al animated:YES completion:nil];
            return;
        }

        if (!info) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"检查更新提示"
                                                                        message:[NSString stringWithFormat:@"暂未连上更新服务器（%@），可前往 TG 频道查看最新动态。", errSummary ?: @"网络异常"]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"打开 TG 频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSURL *u = [NSURL URLWithString:kDAITelegramChannelURL];
                if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
            }]];
            [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:al animated:YES completion:nil];
            return;
        }

        NSString *remoteVer = info[@"version"] ?: @"";
        if (DAIIsVersionNewer(remoteVer, [DAIConfig pluginVersion])) {
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIUpdateSkippedVersionKey];
            DAIPresentUpdateAlert(info, host, YES);
        } else {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"已是最新版本"
                                                                        message:[NSString stringWithFormat:@"当前版本：v%@\n服务器最新：v%@", [DAIConfig pluginVersion], remoteVer]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"好的" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:al animated:YES completion:nil];
        }
    });
}

@end
