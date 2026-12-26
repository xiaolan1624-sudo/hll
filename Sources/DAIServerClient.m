#import "DAIServerClient.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

// 唯一服务器地址常量：后续 Muse 切换 HTTPS 域名时只改这一行即可
static NSString * const kDYSServerBaseURL = @"http://103.236.77.192:26038";
static const NSInteger kDAILocalBuildNumber = 4; // v1.0.4 -> build 4

static NSString * const kDAIServerLastSyncTSKey         = @"dai_server_last_sync_ts";
static NSString * const kDAIServerSkippedVerKey         = @"dai_server_skipped_version";
static NSString * const kDAIServerReadAnnouncementKey   = @"dai_server_read_announcement_id";
static NSString * const kDAIServerCachedFeatureFlagsKey = @"dai_server_cached_feature_flags";
static NSString * const kDAIRemoteThemeColorsKey        = @"dai_remote_active_theme_colors";
static NSString * const kDAIRemoteThemeIdKey            = @"dai_remote_active_theme_id";
static NSString * const kDAIRemoteThemeNameKey          = @"dai_remote_active_theme_name";

static BOOL gServerColdSyncStarted = NO;

#pragma mark - Sandbox Directories & SHA256 Helpers

static NSString *DAIServerRootDir(void) {
    NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng"];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *sub in @[@"Themes", @"Backups", @"Logs", @"Backups/Packages"]) {
        [fm createDirectoryAtPath:[root stringByAppendingPathComponent:sub] withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return root;
}

static NSString *DAISHA256HexForData(NSData *data) {
    if (data.length == 0) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSString *DAISHA256HexForString(NSString *str) {
    if (str.length == 0) return @"";
    return DAISHA256HexForData([str dataUsingEncoding:NSUTF8StringEncoding]);
}

static NSString *DAICleanVer(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]]) return @"";
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"v"] || [s hasPrefix:@"V"]) s = [s substringFromIndex:1];
    return s;
}

static BOOL DAIIsRemoteNewer(NSString *remoteVer, NSInteger remoteBuild) {
    NSString *r = DAICleanVer(remoteVer);
    NSString *l = DAICleanVer([DAIConfig pluginVersion]);
    if (r.length == 0 || [r isEqualToString:@"0.0.0"]) return NO;
    NSArray<NSString *> *rp = [r componentsSeparatedByString:@"."];
    NSArray<NSString *> *lp = [l componentsSeparatedByString:@"."];
    NSUInteger n = MAX(rp.count, lp.count);
    for (NSUInteger i = 0; i < n; i++) {
        NSInteger rv = (i < rp.count) ? [rp[i] integerValue] : 0;
        NSInteger lv = (i < lp.count) ? [lp[i] integerValue] : 0;
        if (rv > lv) return YES;
        if (rv < lv) return NO;
    }
    return (remoteBuild > kDAILocalBuildNumber);
}

static NSString *DAIServerResolveURL(NSString *pathOrURL) {
    if (![pathOrURL isKindOfClass:[NSString class]] || pathOrURL.length == 0) return @"";
    if ([pathOrURL hasPrefix:@"http://"] || [pathOrURL hasPrefix:@"https://"]) return pathOrURL;
    NSString *base = kDYSServerBaseURL;
    while ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    if ([pathOrURL hasPrefix:@"/"]) return [base stringByAppendingString:pathOrURL];
    return [NSString stringWithFormat:@"%@/%@", base, pathOrURL];
}

#pragma mark - Resilient Async JSON Fetch (10s Timeout, Up To 2 Retries)

static void DAIServerFetchJSON(NSString *urlString,
                               NSInteger retriesLeft,
                               void (^completion)(NSDictionary * _Nullable json, NSString * _Nullable errMsg)) {
    NSURL *u = [NSURL URLWithString:urlString];
    if (!u) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"URL无效"); });
        return;
    }
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 10.0;
    cfg.timeoutIntervalForResource = 12.0;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:[NSString stringWithFormat:@"QuanDouNeng/%@", [DAIConfig pluginVersion]] forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        if (!err && code == 200 && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion((NSDictionary *)obj, nil); });
                return;
            }
        }
        if (retriesLeft > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                DAIServerFetchJSON(urlString, retriesLeft - 1, completion);
            });
            return;
        }
        NSString *reason = err ? (err.localizedDescription ?: @"网络超时") : [NSString stringWithFormat:@"HTTP %ld", (long)code];
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"服务器请求失败 %@ (%@)", urlString, reason]];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, reason); });
    }] resume];
}

static UIViewController * _Nullable DAIServerHostVC(UIViewController * _Nullable preferred) {
    if (preferred && preferred.viewIfLoaded.window && !preferred.isBeingDismissed && !preferred.presentedViewController) {
        return preferred;
    }
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (top && top.viewIfLoaded.window && !top.isBeingDismissed && !top.presentedViewController) {
        return top;
    }
    return nil;
}

#pragma mark - Package Download + SHA256 Verification

static void DAIServerDownloadAndVerifyPackage(NSString *downloadURL,
                                              NSString *expectedSHA256,
                                              long long expectedSize,
                                              NSString *versionStr,
                                              UIViewController * _Nullable presenter) {
    NSURL *u = [NSURL URLWithString:DAIServerResolveURL(downloadURL)];
    if (!u) return;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForRequest = 15.0;
    cfg.timeoutIntervalForResource = 120.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    [[sess dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        if (err || code != 200 || data.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *host = DAIServerHostVC(presenter);
                if (!host) return;
                UIAlertController *al = [UIAlertController alertControllerWithTitle:@"更新包下载失败"
                                                                            message:@"服务器连接异常，可点击打开浏览器下载或加入 TG 频道获取。"
                                                                     preferredStyle:UIAlertControllerStyleAlert];
                [al addAction:[UIAlertAction actionWithTitle:@"用浏览器打开链接" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
                }]];
                [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [host presentViewController:al animated:YES completion:nil];
            });
            return;
        }

        // 校验文件大小和 SHA-256
        BOOL sizeOK = (expectedSize <= 0 || (long long)data.length == expectedSize);
        NSString *actualSHA = DAISHA256HexForData(data);
        BOOL shaOK = (expectedSHA256.length == 0 || [[actualSHA lowercaseString] isEqualToString:[expectedSHA256 lowercaseString]]);
        if (!sizeOK || !shaOK) {
            [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"更新包校验失败 sizeOK=%d shaOK=%d", sizeOK, shaOK]];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *host = DAIServerHostVC(presenter);
                if (!host) return;
                UIAlertController *al = [UIAlertController alertControllerWithTitle:@"更新包校验未通过"
                                                                            message:@"下载文件 SHA-256 或大小不匹配，已自动丢弃以保护安全。"
                                                                     preferredStyle:UIAlertControllerStyleAlert];
                [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [host presentViewController:al animated:YES completion:nil];
            });
            return;
        }

        NSString *pkgDir = [DAIServerRootDir() stringByAppendingPathComponent:@"Backups/Packages"];
        NSString *fileName = u.lastPathComponent.length > 0 ? u.lastPathComponent : [NSString stringWithFormat:@"QuanDouNeng_v%@.dylib", versionStr];
        NSString *destPath = [pkgDir stringByAppendingPathComponent:fileName];
        [data writeToFile:destPath atomically:YES];
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"更新包校验通过并缓存：%@", destPath]];

        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *host = DAIServerHostVC(presenter);
            if (!host) return;
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"✅ 更新包已下载并校验通过"
                                                                        message:@"已加载的插件本体无法在运行中直接替换。你可以先将新版文件导出/分享保存，再重新注入或重启抖音生效。"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"导出 / 分享新版文件" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:destPath]] applicationActivities:nil];
                avc.popoverPresentationController.sourceView = host.view;
                [host presentViewController:avc animated:YES completion:nil];
            }]];
            [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:al animated:YES completion:nil];
        });
    }] resume];
}

#pragma mark - Remote Themes ViewController (云端主题热应用)

@interface DAIRemoteThemesViewController : UITableViewController
@property (nonatomic, strong) NSArray<NSDictionary *> *themes;
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, copy) NSString *statusMessage;
@end

@implementation DAIRemoteThemesViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"云端主题与配色";
    self.themes = @[];
    self.statusMessage = @"正在连接国内服务器获取主题列表…";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"刷新" style:UIBarButtonItemStylePlain target:self action:@selector(loadThemeList)];
    [self loadThemeList];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (void)loadThemeList {
    if (self.isLoading) return;
    self.isLoading = YES;
    self.statusMessage = @"正在加载云端主题列表…";
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    DAIServerFetchJSON(DAIServerResolveURL(@"/themes/index.json"), 2, ^(NSDictionary * _Nullable json, NSString * _Nullable errMsg) {
        if (!weakSelf) return;
        weakSelf.isLoading = NO;
        NSArray *list = [json[@"themes"] isKindOfClass:[NSArray class]] ? json[@"themes"] : @[];
        weakSelf.themes = list;
        if (list.count > 0) {
            weakSelf.statusMessage = [NSString stringWithFormat:@"已加载 %lu 套云端条目；ZIP 皮肤包可下载到本机主题目录。", (unsigned long)list.count];
        } else {
            weakSelf.statusMessage = errMsg ? [NSString stringWithFormat:@"暂未连上服务器（%@），已保留本地默认深色主题", errMsg] : @"服务器暂未上传额外主题包";
        }
        [weakSelf.tableView reloadData];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"内置主题（断网可用）" : @"Muse 服务器云端主题";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 1 ? self.statusMessage : @"插件设置界面保持统一深色；ZIP 皮肤包保存在本机主题目录，可从文件菜单分享导出。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    return MAX(1, (NSInteger)self.themes.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *activeId = [[NSUserDefaults standardUserDefaults] stringForKey:kDAIRemoteThemeIdKey] ?: @"builtin_dark";
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (indexPath.section == 0) {
        cell.textLabel.text = @"默认高对比深色磨砂（推荐）";
        cell.detailTextLabel.text = @"内置 · 90% 深炭不透明，文字最清晰";
        cell.accessoryType = [activeId isEqualToString:@"builtin_dark"] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return cell;
    }
    if (self.themes.count == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = self.isLoading ? @"加载中…" : @"暂无云端主题";
        cell.detailTextLabel.text = @"可点右上角刷新，或等待服务器上传新主题";
        return cell;
    }
    NSDictionary *t = self.themes[(NSUInteger)indexPath.row];
    NSString *tid = [t[@"id"] isKindOfClass:[NSString class]] ? t[@"id"] : @"";
    NSString *name = [t[@"name"] isKindOfClass:[NSString class]] ? t[@"name"] : tid;
    NSString *ver = [t[@"version"] isKindOfClass:[NSString class]] ? t[@"version"] : @"1.0.0";
    BOOL isZip = NO;
    for (NSString *key in @[@"zip_url", @"package_url", @"download_url"]) {
        NSString *candidate = [t[key] isKindOfClass:[NSString class]] ? t[key] : @"";
        if ([candidate.lowercaseString containsString:@".zip"]) { isZip = YES; break; }
    }
    cell.textLabel.text = name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@ · %@", ver, isZip ? @"ZIP 皮肤包 · 点按下载" : [NSString stringWithFormat:@"旧式 JSON 配色 · ID: %@", tid]];
    cell.accessoryType = [activeId isEqualToString:tid] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)downloadThemeArchiveAtURL:(NSString *)rawURL themeID:(NSString *)themeID name:(NSString *)name version:(NSString *)version {
    NSURL *url = [NSURL URLWithString:DAIServerResolveURL(rawURL)];
    if (!url || !([url.scheme.lowercaseString isEqualToString:@"http"] || [url.scheme.lowercaseString isEqualToString:@"https"])) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"主题地址无效" message:@"服务器返回的 ZIP 下载地址无法使用。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 30.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    __weak typeof(self) weakSelf = self;
    [[session downloadTaskWithURL:url completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSString *themesDir = [DAIServerRootDir() stringByAppendingPathComponent:@"Themes"];
        [[NSFileManager defaultManager] createDirectoryAtPath:themesDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."];
        NSString *safeID = [[themeID componentsSeparatedByCharactersInSet:allowed.invertedSet] componentsJoinedByString:@"_"];
        if (safeID.length == 0) safeID = @"theme";
        NSString *safeVersion = [[version componentsSeparatedByCharactersInSet:allowed.invertedSet] componentsJoinedByString:@"_"];
        NSString *destination = [themesDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@_%@.zip", safeID, safeVersion.length ? safeVersion : @"latest"]];
        NSError *moveError = nil;
        if (!error && code == 200 && location) {
            [[NSFileManager defaultManager] removeItemAtPath:destination error:nil];
            [[NSFileManager defaultManager] moveItemAtURL:location toURL:[NSURL fileURLWithPath:destination] error:&moveError];
        }
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!weakSelf) return;
            if (error || code != 200 || moveError || ![[NSFileManager defaultManager] fileExistsAtPath:destination]) {
                NSString *reason = moveError.localizedDescription ?: error.localizedDescription ?: [NSString stringWithFormat:@"HTTP %ld", (long)code];
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"下载皮肤包失败" message:reason preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [weakSelf presentViewController:alert animated:YES completion:nil];
                return;
            }
            BOOL applied = NO;
            NSError *installError = nil;
            Class skinManager = NSClassFromString(@"DAIDouyinSkinManager");
            SEL installSelector = NSSelectorFromString(@"installAndApplySkinZipAtPath:themeID:name:error:");
            if ([skinManager respondsToSelector:installSelector]) {
                @try {
                    NSMethodSignature *signature = [skinManager methodSignatureForSelector:installSelector];
                    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
                    invocation.target = skinManager;
                    invocation.selector = installSelector;
                    NSString *pathArgument = destination;
                    NSString *idArgument = themeID ?: @"";
                    NSString *nameArgument = name ?: themeID ?: @"Theme";
                    NSError *__strong errorArgument = nil;
                    NSError *__strong *errorPointer = &errorArgument;
                    [invocation setArgument:&pathArgument atIndex:2];
                    [invocation setArgument:&idArgument atIndex:3];
                    [invocation setArgument:&nameArgument atIndex:4];
                    [invocation setArgument:&errorPointer atIndex:5];
                    [invocation invoke];
                    installError = errorArgument;
                    const char *returnType = signature.methodReturnType;
                    if (returnType && (returnType[0] == 'B' || returnType[0] == 'c')) {
                        BOOL returned = NO;
                        [invocation getReturnValue:&returned];
                        applied = returned;
                    } else {
                        applied = (installError == nil);
                    }
                } @catch (NSException *exception) {
                    installError = [NSError errorWithDomain:@"QDNThemeInstall" code:1 userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Skin installation failed"}];
                }
            }
            [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"Cloud ZIP theme %@: %@", applied ? @"installed and applied" : @"saved", destination.lastPathComponent]];
            NSString *result = applied ? @"已下载并应用到抖音界面。" : (installError ? [NSString stringWithFormat:@"已下载，但应用失败：%@", installError.localizedDescription] : @"已保存到 Documents/QuanDouNeng/Themes（当前没有可用的 DAIDouyinSkinManager）。");
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:applied ? @"皮肤已应用" : @"皮肤包已下载" message:[NSString stringWithFormat:@"%@（v%@）%@", name ?: @"云端皮肤", version ?: @"latest", result] preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"分享文件" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:destination]] applicationActivities:nil];
                activity.popoverPresentationController.sourceView = weakSelf.view;
                [weakSelf presentViewController:activity animated:YES completion:nil];
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        });
    }] resume];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud removeObjectForKey:kDAIRemoteThemeColorsKey];
        [ud setObject:@"builtin_dark" forKey:kDAIRemoteThemeIdKey];
        [ud setObject:@"默认深色磨砂" forKey:kDAIRemoteThemeNameKey];
        [ud synchronize];
        [DAITheme applyAmberStyleToViewController:self];
        [DAITheme applyAmberStyleToTableView:self.tableView];
        [self.tableView reloadData];
        return;
    }
    if (self.themes.count == 0) return;

    NSDictionary *t = self.themes[(NSUInteger)indexPath.row];
    NSString *tid = [t[@"id"] isKindOfClass:[NSString class]] ? t[@"id"] : @"default";
    NSString *name = [t[@"name"] isKindOfClass:[NSString class]] ? t[@"name"] : tid;
    NSString *ver = [t[@"version"] isKindOfClass:[NSString class]] ? t[@"version"] : @"1.0.0";
    NSString *zipURL = @"";
    for (NSString *key in @[@"zip_url", @"package_url", @"download_url"]) {
        NSString *candidate = [t[key] isKindOfClass:[NSString class]] ? t[key] : @"";
        if ([candidate.lowercaseString containsString:@".zip"]) { zipURL = candidate; break; }
    }
    if (zipURL.length > 0) {
        [self downloadThemeArchiveAtURL:zipURL themeID:tid name:name version:ver];
        return;
    }
    UIAlertController *unsupported = [UIAlertController alertControllerWithTitle:@"这项不是 ZIP 皮肤包" message:@"此版本只下载并保存 ZIP 皮肤包；插件设置界面保持统一深色。请使用本地 ZIP 导入，或让服务器条目提供 zip_url。" preferredStyle:UIAlertControllerStyleAlert];
    [unsupported addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:unsupported animated:YES completion:nil];
}

@end

#pragma mark - DAIServerClient Public API

@implementation DAIServerClient

+ (NSString *)serverBaseURLString {
    return kDYSServerBaseURL;
}

+ (void)runColdLaunchSyncIfNeeded {
    if (gServerColdSyncStarted) return;
    gServerColdSyncStarted = YES;

    // 每次冷启动异步拉一次远程公告/维护配置（延迟 4.5s，避免挡住首屏与隐私弹窗）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self fetchConfigAndShowAnnouncementIfNeeded:NO fromViewController:nil];

        // 自动检查更新按 6 小时节流
        if (![DAIConfig shared].autoCheckUpdateEnabled) return;
        double now = [[NSDate date] timeIntervalSince1970];
        double lastSync = [[NSUserDefaults standardUserDefaults] doubleForKey:kDAIServerLastSyncTSKey];
        if (lastSync > 0 && (now - lastSync) < 6.0 * 3600.0) return;
        [[NSUserDefaults standardUserDefaults] setDouble:now forKey:kDAIServerLastSyncTSKey];

        [self fetchManifestWithManualMode:NO presenter:nil completion:nil];
    });
}

+ (void)fetchManifestWithManualMode:(BOOL)manual
                          presenter:(nullable UIViewController *)presenter
                         completion:(nullable void (^)(void))completion {
    DAIServerFetchJSON(DAIServerResolveURL(@"/manifest.json"), 2, ^(NSDictionary * _Nullable json, NSString * _Nullable errMsg) {
        if (!json) {
            // 兜底尝试 /version.json
            DAIServerFetchJSON(DAIServerResolveURL(@"/version.json"), 1, ^(NSDictionary * _Nullable verJson, NSString * _Nullable err2) {
                if (completion) completion();
                if (!verJson) {
                    if (manual) {
                        UIViewController *host = DAIServerHostVC(presenter);
                        if (!host) return;
                        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"检查更新提示"
                                                                                    message:[NSString stringWithFormat:@"暂未连上更新服务器（%@），可前往 TG 频道查看最新动态。", err2 ?: errMsg ?: @"连接超时"]
                                                                             preferredStyle:UIAlertControllerStyleAlert];
                        [al addAction:[UIAlertAction actionWithTitle:@"打开 TG 频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                            NSURL *u = [NSURL URLWithString:kDAITelegramChannelURL];
                            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
                        }]];
                        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                        [host presentViewController:al animated:YES completion:nil];
                    }
                    return;
                }
                [self handlePluginPayload:verJson manual:manual presenter:presenter];
            });
            return;
        }
        if (completion) completion();
        NSDictionary *plugin = [json[@"plugin"] isKindOfClass:[NSDictionary class]] ? json[@"plugin"] : json;
        [self handlePluginPayload:plugin manual:manual presenter:presenter];
    });
}

+ (void)handlePluginPayload:(NSDictionary *)plugin manual:(BOOL)manual presenter:(nullable UIViewController *)presenter {
    NSString *remoteVer = [plugin[@"version"] isKindOfClass:[NSString class]] ? plugin[@"version"] : @"0.0.0";
    NSInteger remoteBuild = [plugin[@"build"] respondsToSelector:@selector(integerValue)] ? [plugin[@"build"] integerValue] : 0;
    NSString *dlURL = [plugin[@"download_url"] isKindOfClass:[NSString class]] ? plugin[@"download_url"] : @"";
    if (dlURL.length == 0 && [plugin[@"url"] isKindOfClass:[NSString class]]) dlURL = plugin[@"url"];
    NSString *sha256 = [plugin[@"sha256"] isKindOfClass:[NSString class]] ? plugin[@"sha256"] : @"";
    long long pkgSize = [plugin[@"size"] respondsToSelector:@selector(longLongValue)] ? [plugin[@"size"] longLongValue] : 0;
    BOOL forceUpd = [plugin[@"force_update"] respondsToSelector:@selector(boolValue)] ? [plugin[@"force_update"] boolValue] : NO;
    NSString *notes = [plugin[@"notes"] isKindOfClass:[NSString class]] ? plugin[@"notes"] : @"• 修复已知问题并优化体验";

    // 按 SERVER_API.md 约定：download_url 为空或版本为 0.0.0 时静默跳过
    if (dlURL.length == 0 || !DAIIsRemoteNewer(remoteVer, remoteBuild)) {
        if (manual) {
            UIViewController *host = DAIServerHostVC(presenter);
            if (!host) return;
            NSString *msg = (dlURL.length == 0)
                ? [NSString stringWithFormat:@"当前版本：v%@\n服务器连接正常，暂未发布新的正式更新包。", [DAIConfig pluginVersion]]
                : [NSString stringWithFormat:@"当前版本：v%@ 已是最新版本。", [DAIConfig pluginVersion]];
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"已是最新版本" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"好的" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:al animated:YES completion:nil];
        }
        return;
    }

    if (!manual && !forceUpd) {
        NSString *skipped = [[NSUserDefaults standardUserDefaults] stringForKey:kDAIServerSkippedVerKey] ?: @"";
        if ([skipped isEqualToString:remoteVer]) return;
    }

    UIViewController *host = DAIServerHostVC(presenter);
    if (!host) return;

    NSString *msg = [NSString stringWithFormat:@"当前版本：v%@ → 最新：v%@\n\n%@", [DAIConfig pluginVersion], remoteVer, notes];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"发现新版本 v%@", remoteVer]
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"下载并校验新版包" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        DAIServerDownloadAndVerifyPackage(dlURL, sha256, pkgSize, remoteVer, host);
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"用浏览器打开" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:DAIServerResolveURL(dlURL)];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    if (!forceUpd) {
        [al addAction:[UIAlertAction actionWithTitle:@"以后再说" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            if (!manual) {
                [[NSUserDefaults standardUserDefaults] setObject:remoteVer forKey:kDAIServerSkippedVerKey];
            }
        }]];
    }
    [host presentViewController:al animated:YES completion:nil];
}

+ (void)checkUpdateManuallyFromViewController:(nullable UIViewController *)presenter
                                   completion:(nullable void (^)(void))completion {
    [self fetchManifestWithManualMode:YES presenter:presenter completion:completion];
}

+ (void)fetchConfigAndShowAnnouncementIfNeeded:(BOOL)forceShow
                            fromViewController:(nullable UIViewController *)presenter {
    DAIServerFetchJSON(DAIServerResolveURL(@"/config.json"), 2, ^(NSDictionary * _Nullable json, __unused NSString * _Nullable errMsg) {
        if (!json) return;

        // 缓存远程 feature_flags
        if ([json[@"feature_flags"] isKindOfClass:[NSDictionary class]]) {
            [[NSUserDefaults standardUserDefaults] setObject:json[@"feature_flags"] forKey:kDAIServerCachedFeatureFlagsKey];
        }

        BOOL maintenance = [json[@"maintenance"] respondsToSelector:@selector(boolValue)] ? [json[@"maintenance"] boolValue] : NO;
        NSString *announcement = [json[@"announcement"] isKindOfClass:[NSString class]]
            ? [json[@"announcement"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            : @"";
        NSString *title = [json[@"announcement_title"] isKindOfClass:[NSString class]] && [json[@"announcement_title"] length] > 0
            ? json[@"announcement_title"]
            : (maintenance ? @"服务维护提示" : @"作者公告");

        if (maintenance && announcement.length == 0) {
            announcement = @"插件服务器正在维护中，部分在线功能暂不可用，稍后自动恢复。";
        }
        if (announcement.length == 0) return;

        // 兼容 Muse 现有 config.json：优先使用 announcement_id，没有则自动按公告正文 SHA-256 去重
        NSString *annId = [json[@"announcement_id"] isKindOfClass:[NSString class]] && [json[@"announcement_id"] length] > 0
            ? json[@"announcement_id"]
            : DAISHA256HexForString(announcement);
        NSString *lastRead = [[NSUserDefaults standardUserDefaults] stringForKey:kDAIServerReadAnnouncementKey] ?: @"";
        if (!forceShow && !maintenance && [lastRead isEqualToString:annId]) return;

        UIViewController *host = DAIServerHostVC(presenter);
        if (!host) return;
        UIAlertController *al = [UIAlertController alertControllerWithTitle:title message:announcement preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"我知道了" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [[NSUserDefaults standardUserDefaults] setObject:annId forKey:kDAIServerReadAnnouncementKey];
        }]];
        [host presentViewController:al animated:YES completion:nil];
    });
}

+ (UIViewController *)createRemoteThemesViewController {
    return [[DAIRemoteThemesViewController alloc] init];
}

+ (NSString *)activeThemeSummaryText {
    return @"Muse 云端 ZIP 下载 · 本机 Themes 文件夹";
}

+ (BOOL)featureFlagForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    if (key.length == 0) return defaultValue;
    NSDictionary *flags = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDAIServerCachedFeatureFlagsKey];
    id val = [flags isKindOfClass:[NSDictionary class]] ? flags[key] : nil;
    if ([val respondsToSelector:@selector(boolValue)]) return [val boolValue];
    return defaultValue;
}

@end
