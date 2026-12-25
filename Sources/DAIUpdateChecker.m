#import "DAIUpdateChecker.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"

static NSString * const kDAIUpdateSkippedVersionKey = @"dai_v100_update_skipped_version";

// Primary: Netlify Edge (instant deploy, zero GitHub dependency)
static NSString * const kDAIUpdatePrimaryURL = @"https://hjj-helper-notice.netlify.app/version.json";

// Fallback mirrors (raced concurrently only if Primary fails / is blocked on mobile carrier):
static NSArray<NSString *> *DAIUpdateFallbackURLs(void) {
    return @[
        @"https://fastly.jsdelivr.net/gh/Hujj1306/HJJhelper@main/version.json",
        @"https://gcore.jsdelivr.net/gh/Hujj1306/HJJhelper@main/version.json",
        @"https://cdn.jsdelivr.net/gh/Hujj1306/HJJhelper@main/version.json",
        @"https://raw.githubusercontent.com/Hujj1306/HJJhelper/main/version.json",
        @"https://api.github.com/repos/Hujj1306/HJJhelper/releases/latest"
    ];
}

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

/// Returns YES if remoteVer is strictly newer than localVer (e.g. 1.0.2 > 1.0.1, 1.1.0 > 1.0.9).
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

static NSDictionary * _Nullable DAIParseUpdatePayload(NSData *data, NSString *sourceLabel) {
    if (data.length == 0) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = (NSDictionary *)obj;

    // Format A: lightweight version.json { "version": "1.0.2", "notes": "...", "url": "...", "passcode": "...", "force": false }
    NSString *ver = [d[@"version"] isKindOfClass:[NSString class]] ? d[@"version"] : nil;
    NSString *notes = [d[@"notes"] isKindOfClass:[NSString class]] ? d[@"notes"] : nil;
    NSString *dlURL = [d[@"url"] isKindOfClass:[NSString class]] ? d[@"url"] : nil;
    NSString *passcode = [d[@"passcode"] isKindOfClass:[NSString class]] ? d[@"passcode"] : [DAIConfig downloadPasscode];

    // Format B: GitHub Releases API fallback { "tag_name": "v1.0.2", "body": "...", "html_url": "..." }
    if (DAICleanVersionString(ver).length == 0 && [d[@"tag_name"] isKindOfClass:[NSString class]]) {
        ver = d[@"tag_name"];
        if (notes.length == 0 && [d[@"body"] isKindOfClass:[NSString class]]) {
            notes = d[@"body"];
        }
        if (dlURL.length == 0) {
            dlURL = [DAIConfig repoURLString];
        }
    }

    NSString *cleanVer = DAICleanVersionString(ver);
    if (cleanVer.length == 0) return nil;

    NSString *cleanNotes = (notes.length > 0 ? notes : @"• 修复已知问题并优化体验");
    if (cleanNotes.length > 260) {
        cleanNotes = [[cleanNotes substringToIndex:260] stringByAppendingString:@"…"];
    }
    NSString *fallbackURL = [DAIConfig repoURLString];
    return @{
        @"version": cleanVer,
        @"notes": cleanNotes,
        @"url": (dlURL.length > 0 ? dlURL : fallbackURL),
        @"passcode": (passcode ?: @""),
        @"force": @([d[@"force"] boolValue]),
        @"source": (sourceLabel ?: @"云端")
    };
}

static NSURLSession *DAIMakeUpdateSession(NSTimeInterval reqTimeout, NSTimeInterval resTimeout) {
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    // Bypass Douyin TTNet / custom NSURLProtocol interceptors
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = reqTimeout;
    cfg.timeoutIntervalForResource = resTimeout;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.waitsForConnectivity = NO;
    return [NSURLSession sessionWithConfiguration:cfg];
}

static void DAIFetchSingleUpdateURL(NSString *urlStr,
                                    BOOL forceFresh,
                                    NSTimeInterval timeoutSec,
                                    NSString *sourceLabel,
                                    void (^completion)(NSDictionary * _Nullable info, NSString * _Nullable errSummary)) {
    long bucket = forceFresh
        ? (long)[[NSDate date] timeIntervalSince1970]
        : (long)([[NSDate date] timeIntervalSince1970] / 60);
    NSString *sep = [urlStr containsString:@"?"] ? @"&" : @"?";
    NSString *finalStr = [NSString stringWithFormat:@"%@%@t=%ld", urlStr, sep, bucket];
    NSURL *u = [NSURL URLWithString:finalStr];
    if (!u) {
        if (completion) completion(nil, @"URL 无效");
        return;
    }

    NSURLSession *sess = DAIMakeUpdateSession(timeoutSec, timeoutSec + 1.5);
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"HuJianJianDouyinHelper-UpdateCheck/1.0.2" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        if (!err && code >= 200 && code < 300 && data.length > 0) {
            NSDictionary *parsed = DAIParseUpdatePayload(data, sourceLabel);
            if (parsed) {
                if (completion) completion(parsed, nil);
                return;
            }
            if (completion) completion(nil, [NSString stringWithFormat:@"%@ 返回数据格式异常", sourceLabel]);
            return;
        }
        NSString *reason = err
            ? [NSString stringWithFormat:@"%@ (%ld: %@)", sourceLabel, (long)err.code, err.localizedDescription ?: @"连接失败"]
            : [NSString stringWithFormat:@"%@ (HTTP %ld)", sourceLabel, (long)code];
        if (completion) completion(nil, reason);
    }] resume];
}

static void DAIFetchUpdateInfoWithFallbacks(BOOL forceFresh,
                                            void (^completion)(NSDictionary * _Nullable info, NSString * _Nullable errSummary)) {
    // Step 1: Try primary Netlify Edge endpoint first (fast 5.5s timeout)
    DAIFetchSingleUpdateURL(kDAIUpdatePrimaryURL, forceFresh, 5.5, @"主源(Netlify)", ^(NSDictionary * _Nullable info, NSString * _Nullable primaryErr) {
        if (info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(info, nil);
            });
            return;
        }

        // Step 2: Primary failed/timed out -> concurrently race all fallback CDN mirrors
        NSArray<NSString *> *fallbacks = DAIUpdateFallbackURLs();
        if (fallbacks.count == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, primaryErr);
            });
            return;
        }

        __block BOOL finished = NO;
        __block NSInteger remaining = (NSInteger)fallbacks.count;
        NSObject *lock = [[NSObject alloc] init];

        for (NSString *fbURL in fallbacks) {
            NSString *label = [fbURL containsString:@"fastly"] ? @"备用源(Fastly)"
                            : ([fbURL containsString:@"gcore"] ? @"备用源(Gcore)"
                            : ([fbURL containsString:@"jsdelivr"] ? @"备用源(jsDelivr)" : @"备用源(GitHub)"));
            DAIFetchSingleUpdateURL(fbURL, forceFresh, 6.0, label, ^(NSDictionary * _Nullable fbInfo, NSString * _Nullable fbErr) {
                BOOL shouldCallback = NO;
                NSDictionary *resultInfo = nil;
                NSString *resultErr = nil;

                @synchronized (lock) {
                    if (finished) return;
                    if (fbInfo) {
                        finished = YES;
                        shouldCallback = YES;
                        resultInfo = fbInfo;
                    } else {
                        remaining--;
                        if (remaining <= 0) {
                            finished = YES;
                            shouldCallback = YES;
                            resultErr = primaryErr ?: fbErr ?: @"全部更新源不可达";
                        }
                    }
                }

                if (shouldCallback) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (completion) completion(resultInfo, resultErr);
                    });
                }
            });
        }
    });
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

static void DAIPresentUpdatePopupWithRetry(NSDictionary *info,
                                           UIViewController * _Nullable presenter,
                                           BOOL manualCheck,
                                           NSInteger retriesLeft) {
    if (gActiveUpdateAlert && gActiveUpdateAlert.presentingViewController) {
        return;
    }

    UIViewController *host = DAIResolvePresentableHost(presenter);
    if (!host) {
        if (retriesLeft > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                DAIPresentUpdatePopupWithRetry(info, presenter, manualCheck, retriesLeft - 1);
            });
        }
        return;
    }

    NSString *remoteVer = info[@"version"] ?: @"";
    NSString *localVer = [DAIConfig pluginVersion];
    NSString *notes = info[@"notes"] ?: @"";
    NSString *dlURL = info[@"url"] ?: [DAIConfig repoURLString];
    NSString *passcode = info[@"passcode"] ?: [DAIConfig downloadPasscode];
    BOOL isForce = [info[@"force"] boolValue];

    NSString *title = [NSString stringWithFormat:@"发现新版本 v%@", remoteVer];
    NSMutableString *msg = [NSMutableString stringWithFormat:@"当前版本：v%@  →  最新：v%@\n\n%@",
                            localVer,
                            remoteVer,
                            (notes.length > 0 ? notes : @"• 修复已知问题并优化体验")];
    if (passcode.length > 0) {
        [msg appendFormat:@"\n\n蓝奏云提取码：%@（点立即更新自动复制）", passcode];
    }

    UIAlertController *al = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];

    [al addAction:[UIAlertAction actionWithTitle:@"立即更新" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (passcode.length > 0) {
            [UIPasteboard generalPasteboard].string = passcode;
        }
        NSURL *u = [NSURL URLWithString:dlURL];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];

    if (!isForce) {
        [al addAction:[UIAlertAction actionWithTitle:@"暂不更新" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            if (!manualCheck) {
                // Only silence future auto-popups for this exact version when dismissed from auto-popup
                [[NSUserDefaults standardUserDefaults] setObject:remoteVer forKey:kDAIUpdateSkippedVersionKey];
                [[NSUserDefaults standardUserDefaults] synchronize];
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

    // Wait 1.6s after active (3.1s total after cold boot): fast enough for users to see, without touching cold-launch path
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![DAIConfig shared].autoCheckUpdateEnabled) return;
        DAIFetchUpdateInfoWithFallbacks(NO, ^(NSDictionary * _Nullable info, NSString * _Nullable errSummary) {
            if (!info) return;
            NSString *remoteVer = info[@"version"] ?: @"";
            NSString *localVer = [DAIConfig pluginVersion];
            if (!DAIIsVersionNewer(remoteVer, localVer)) return;

            BOOL isForce = [info[@"force"] boolValue];
            NSString *skipped = [[NSUserDefaults standardUserDefaults] stringForKey:kDAIUpdateSkippedVersionKey] ?: @"";
            if (!isForce && [skipped isEqualToString:remoteVer]) return;

            // Retry up to 4 times if first-launch notice / Douyin splash dialog is currently presented
            DAIPresentUpdatePopupWithRetry(info, nil, NO, 4);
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
    DAIFetchUpdateInfoWithFallbacks(YES, ^(NSDictionary * _Nullable info, NSString * _Nullable errSummary) {
        gUpdateManualCheckInFlight = NO;
        if (completion) completion();

        UIViewController *targetHost = DAIResolvePresentableHost(weakPresenter);
        if (!targetHost) return;

        if (!info) {
            NSString *pass = [DAIConfig downloadPasscode];
            NSMutableString *errMsg = [NSMutableString stringWithFormat:@"暂时无法连接更新源。\n诊断：%@",
                                       (errSummary.length > 0 ? errSummary : @"网络超时或不可达")];
            if (pass.length > 0) {
                [errMsg appendFormat:@"\n\n您可直接前往蓝奏云查看最新版本（提取码：%@）。", pass];
            }
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"检查更新失败"
                                                                        message:errMsg
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"打开蓝奏云" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                if (pass.length > 0) [UIPasteboard generalPasteboard].string = pass;
                NSURL *u = [NSURL URLWithString:[DAIConfig repoURLString]];
                if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
            }]];
            [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
            [targetHost presentViewController:al animated:YES completion:nil];
            return;
        }

        NSString *remoteVer = info[@"version"] ?: @"";
        NSString *localVer = [DAIConfig pluginVersion];
        NSString *source = info[@"source"] ?: @"云端";
        if (DAIIsVersionNewer(remoteVer, localVer)) {
            // Clear any previous skip flag when user explicitly checks manually
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDAIUpdateSkippedVersionKey];
            DAIPresentUpdatePopupWithRetry(info, targetHost, YES, 2);
        } else {
            NSString *msg = [NSString stringWithFormat:@"当前版本：v%@\n线上最新：v%@\n检测线路：%@", localVer, remoteVer, source];
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"已是最新版本"
                                                                        message:msg
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"好的" style:UIAlertActionStyleCancel handler:nil]];
            [targetHost presentViewController:al animated:YES completion:nil];
        }
    });
}

@end
