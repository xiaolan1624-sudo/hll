#import "DAIMediaSaver.h"
#import "DAIAuthorGate.h"
#import "DAIConfig.h"
#import "DAISafeHook.h"
#import "DAITheme.h"
#import "DAIGlassTheme.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import "DAIVideoMetaLabel.h"
#import <Photos/Photos.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

static BOOL gDAINativeSaveHooksInstalled = NO;
static NSMutableArray<NSString *> *gDAINativeSaveLogs = nil;
static CFAbsoluteTime gDAILastNativeInterceptTime = 0;

#pragma mark - Parsed Media Snapshot

@interface DAIParsedMediaInfo : NSObject
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *captionText;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, copy) NSString *videoURL;
@property (nonatomic, strong) NSArray<NSString *> *videoURLs;
@property (nonatomic, strong) NSArray<NSDictionary *> *qualityOptions; // @{@"label":..., @"urls":@[...]}
@property (nonatomic, strong) NSArray<NSArray<NSString *> *> *albumImageCandidateLists;
@property (nonatomic, strong) NSArray<NSArray<NSString *> *> *albumLiveVideoCandidateLists;
@property (nonatomic, strong) NSArray<NSString *> *albumImageURLs;
@property (nonatomic, copy) NSString *musicTitle;
@property (nonatomic, copy) NSString *musicURL;
@property (nonatomic, assign) NSInteger durationSeconds;
@end

@implementation DAIParsedMediaInfo
@end

#pragma mark - Helpers

static id DAIMSKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        return ((NSDictionary *)obj)[key];
    }
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAIMSStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static BOOL DAIMSBool(id v) {
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return NO;
}

static long long DAIMSLongLong(id v) {
    if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    return 0;
}

static NSString *DAIMSNormalizeVideoURL(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]]) return @"";
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![s hasPrefix:@"http://"] && ![s hasPrefix:@"https://"]) return @"";
    if ([s containsString:@"/playwm/"]) {
        s = [s stringByReplacingOccurrencesOfString:@"/playwm/" withString:@"/play/"];
    }
    return s;
}

static void DAIMSAppendURLsFromObj(id urlObj, NSMutableArray<NSString *> *outList, BOOL isVideo) {
    if (!urlObj || !outList) return;
    void (^addOne)(NSString *) = ^(NSString *s) {
        NSString *u = isVideo ? DAIMSNormalizeVideoURL(s) : ([s isKindOfClass:[NSString class]] ? s : @"");
        if (u.length > 0 && ([u hasPrefix:@"http://"] || [u hasPrefix:@"https://"]) && ![outList containsObject:u]) {
            [outList addObject:u];
        }
    };
    if ([urlObj isKindOfClass:[NSString class]]) {
        addOne((NSString *)urlObj);
        return;
    }
    if ([urlObj isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)urlObj) {
            if ([item isKindOfClass:[NSString class]]) addOne((NSString *)item);
        }
        return;
    }
    if ([urlObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)urlObj;
        for (NSString *k in @[@"url_list", @"URLList", @"urlList", @"originURLList"]) {
            id l = d[k];
            if ([l isKindOfClass:[NSArray class]]) {
                for (id s in (NSArray *)l) if ([s isKindOfClass:[NSString class]]) addOne((NSString *)s);
            }
        }
        return;
    }
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList", @"playerURLList", @"downloadURLList"]) {
        id list = DAIMSKVC(urlObj, k);
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:[NSString class]]) addOne((NSString *)item);
            }
        }
    }
}

static NSString *DAIMSExtractURL(id urlObj) {
    NSMutableArray<NSString *> *tmp = [NSMutableArray array];
    DAIMSAppendURLsFromObj(urlObj, tmp, NO);
    return tmp.firstObject ?: @"";
}

static NSString *DAIMSDetectAudioExt(NSData *data, NSURLResponse *resp, NSString *urlStr) {
    if (data.length >= 12) {
        const uint8_t *b = (const uint8_t *)data.bytes;
        if ((b[0] == 'I' && b[1] == 'D' && b[2] == '3') || (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0)) return @"mp3";
        if (b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p') return @"m4a";
    }
    NSString *low = urlStr.lowercaseString ?: @"";
    if ([low containsString:@".mp3"]) return @"mp3";
    return @"m4a";
}

static NSURLSession *DAIMSCreateCleanSessionWithDelegate(id<NSURLSessionDelegate> _Nullable delegate) {
    // 参考 huami1314/DYYY：使用宿主 defaultSessionConfiguration，保留正常 TLS/DNS/CDN 连通性
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForRequest = 30.0;
    cfg.timeoutIntervalForResource = 120.0;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.HTTPMaximumConnectionsPerHost = 6;
    return [NSURLSession sessionWithConfiguration:cfg delegate:delegate delegateQueue:nil];
}

static NSMutableURLRequest *DAIMSRequestForURLString(NSString *urlStr, BOOL withWebReferer) {
    NSURL *u = [NSURL URLWithString:urlStr];
    if (!u) return nil;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    if (withWebReferer) {
        [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148" forHTTPHeaderField:@"User-Agent"];
    } else {
        [req setValue:@"*/*" forHTTPHeaderField:@"Accept"];
    }
    return req;
}

static UIImage * _Nullable DAIMSDecodeImageFromRawData(NSData *data) {
    if (data.length < 32) return nil;
    // 排除误返回的 HTML / JSON 报错页
    const uint8_t *b = (const uint8_t *)data.bytes;
    if (b[0] == '<' || b[0] == '{' || b[0] == '[') return nil;

    UIImage *img = [UIImage imageWithData:data];
    if (img) return img;

    // 兜底使用 ImageIO 原生解码（兼容抖音 CDN 下发的 WebP / HEIC / HEIF 图集）
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (src) {
        CGImageRef cgImg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        if (cgImg) {
            img = [UIImage imageWithCGImage:cgImg];
            CGImageRelease(cgImg);
        }
        CFRelease(src);
    }
    return img;
}

static BOOL DAIMSFileLooksLikeValidVideo(NSString *path, NSString **outReason) {
    if (path.length == 0) {
        if (outReason) *outReason = @"路径为空";
        return NO;
    }
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    unsigned long long fsize = [attrs fileSize];
    if (fsize < 16384ULL) {
        if (outReason) *outReason = [NSString stringWithFormat:@"文件过小(%lluB)", fsize];
        return NO;
    }
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [fh readDataOfLength:64];
    [fh closeFile];
    if (head.length < 12) {
        if (outReason) *outReason = @"文件头不完整";
        return NO;
    }
    const uint8_t *b = (const uint8_t *)head.bytes;
    // Reject obvious HTML/JSON error pages returned with HTTP 200
    if (b[0] == '<' || b[0] == '{' || b[0] == '[') {
        if (outReason) *outReason = @"节点返回网页/错误响应";
        return NO;
    }
    // Look for ISO BMFF / MP4 / MOV box tags ('ftyp', 'moov', 'mdat', 'wide', 'free', 'skip')
    for (NSUInteger i = 0; i + 8 <= head.length; i++) {
        if ((b[i+4] == 'f' && b[i+5] == 't' && b[i+6] == 'y' && b[i+7] == 'p') ||
            (b[i+4] == 'm' && b[i+5] == 'o' && b[i+6] == 'o' && b[i+7] == 'v') ||
            (b[i+4] == 'm' && b[i+5] == 'd' && b[i+6] == 'a' && b[i+7] == 't') ||
            (b[i+4] == 'w' && b[i+5] == 'i' && b[i+6] == 'd' && b[i+7] == 'e')) {
            return YES;
        }
    }
    // Check MPEG-TS / FLV / WebM just in case (AVAsset will handle or reject cleanly)
    if (b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF && b[3] == 0xA3) return YES;
    if (b[0] == 'F' && b[1] == 'L' && b[2] == 'V') return YES;
    if (outReason) *outReason = @"非有效视频格式";
    return NO;
}

static void DAIMSEnsurePhotoPermission(void (^completion)(BOOL granted)) {
    if (@available(iOS 14.0, *)) {
        // CRITICAL FIX: Use PHAccessLevelAddOnly so users who granted "仅添加照片" can save without being blocked!
        PHAuthorizationStatus st = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
        if (st == PHAuthorizationStatusAuthorized || st == PHAuthorizationStatusLimited) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(YES); });
            return;
        }
        if (st == PHAuthorizationStatusDenied || st == PHAuthorizationStatusRestricted) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO); });
            return;
        }
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited);
            });
        }];
        return;
    }
    PHAuthorizationStatus st = [PHPhotoLibrary authorizationStatus];
    if (st == PHAuthorizationStatusAuthorized) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(YES); });
        return;
    }
    if (st == PHAuthorizationStatusDenied || st == PHAuthorizationStatusRestricted) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO); });
        return;
    }
    [PHPhotoLibrary requestAuthorization:^(PHAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(status == PHAuthorizationStatusAuthorized);
        });
    }];
}

static void DAIMSSuccessHaptic(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
        [gen notificationOccurred:UINotificationFeedbackTypeSuccess];
    });
}

#pragma mark - Amber Frosted Media Saver Card (Multi-CDN Fallback + Auto Remux + Guaranteed Save)

@interface DAIMediaSaverCardView : UIView <NSURLSessionDownloadDelegate, UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) DAIParsedMediaInfo *media;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIButton *primarySaveBtn;
@property (nonatomic, strong) UIButton *qualityOrPickerBtn;
@property (nonatomic, strong, nullable) UIView *albumPickerOverlay;
@property (nonatomic, strong, nullable) UICollectionView *albumPickerGrid;
@property (nonatomic, strong, nullable) UIButton *albumPickerConfirmBtn;
@property (nonatomic, strong, nullable) NSMutableIndexSet *pickerSelectedIndices;
@property (nonatomic, strong, nullable) NSArray<NSString *> *activeVideoCandidates;
@property (nonatomic, assign) NSInteger selectedQualityIndex;
@property (nonatomic, strong, nullable) NSURLSession *activeDownloadSession;
@property (nonatomic, strong, nullable) AVAssetExportSession *activeExportSession;
@property (nonatomic, copy, nullable) NSString *pendingTempVideoPath;
@property (nonatomic, copy, nullable) NSString *shareableFallbackPath;
@property (nonatomic, assign) NSInteger currentCandidateIdx;
@property (nonatomic, assign) BOOL currentCandidateUsedReferer;
@property (nonatomic, assign) BOOL isBusy;
@property (nonatomic, assign) BOOL didSavePrimarySuccessfully;
@property (nonatomic, assign) NSInteger saveGeneration;
@end

@implementation DAIMediaSaverCardView

+ (instancetype)showInWindow:(UIWindow *)window media:(DAIParsedMediaInfo *)media {
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[DAIMediaSaverCardView class]]) {
            [(DAIMediaSaverCardView *)sub dismiss];
        }
    }
    DAIMediaSaverCardView *v = [[DAIMediaSaverCardView alloc] initWithFrame:window.bounds media:media];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:v];
    [window bringSubviewToFront:v];
    v.alpha = 0;
    v.card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.6 options:0 animations:^{
        v.alpha = 1;
        v.card.transform = CGAffineTransformIdentity;
    } completion:nil];
    return v;
}

- (instancetype)initWithFrame:(CGRect)frame media:(DAIParsedMediaInfo *)media {
    if (self = [super initWithFrame:frame]) {
        _media = media;
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.68];

        UIView *dim = [[UIView alloc] initWithFrame:frame];
        dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)]];
        [self addSubview:dim];

        // 94% 高不透明度深炭磨砂底板，彻底解决背景画面穿透看不清文字的问题
        UIView *card = [[UIView alloc] init];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        card.backgroundColor = [UIColor colorWithRed:0.095 green:0.105 blue:0.140 alpha:0.94];
        card.layer.cornerRadius = 22.0;
        card.layer.borderWidth = 1.0;
        card.layer.borderColor = [UIColor colorWithRed:0.961 green:0.620 blue:0.043 alpha:0.45].CGColor;
        card.clipsToBounds = YES;
        self.card = card;
        [self addSubview:card];
        self.selectedQualityIndex = -1;
        self.activeVideoCandidates = media.videoURLs;

        UIStackView *root = [[UIStackView alloc] init];
        root.translatesAutoresizingMaskIntoConstraints = NO;
        root.axis = UILayoutConstraintAxisVertical;
        root.spacing = 12.0;
        root.alignment = UIStackViewAlignmentFill;
        [card addSubview:root];

        // 1. Header Row
        UIStackView *hdr = [[UIStackView alloc] init];
        hdr.axis = UILayoutConstraintAxisHorizontal;
        hdr.alignment = UIStackViewAlignmentCenter;
        hdr.spacing = 10.0;

        self.avatarView = [[UIImageView alloc] init];
        self.avatarView.backgroundColor = [DAITheme cardHighlightBg];
        self.avatarView.layer.cornerRadius = 21.0;
        self.avatarView.clipsToBounds = YES;
        self.avatarView.contentMode = UIViewContentModeScaleAspectFill;
        self.avatarView.image = [DAITheme amberSymbol:@"person.crop.circle.fill" tint:[DAITheme amberAccent]];
        [self.avatarView.widthAnchor constraintEqualToConstant:42].active = YES;
        [self.avatarView.heightAnchor constraintEqualToConstant:42].active = YES;

        UIStackView *titleCol = [[UIStackView alloc] init];
        titleCol.axis = UILayoutConstraintAxisVertical;
        titleCol.spacing = 3.0;

        UILabel *badge = [[UILabel alloc] init];
        badge.text = [NSString stringWithFormat:@"📥 %@无水印解析 · 多线路增强版", [DAIConfig pluginDisplayName]];
        badge.font = [UIFont boldSystemFontOfSize:11.5];
        badge.textColor = [DAITheme amberLightText];

        UILabel *authorLbl = [[UILabel alloc] init];
        authorLbl.text = media.authorName.length > 0 ? [NSString stringWithFormat:@"@%@", media.authorName] : @"当前抖音作品";
        authorLbl.font = [UIFont boldSystemFontOfSize:16.0];
        authorLbl.textColor = [DAITheme primaryText];
        authorLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        [titleCol addArrangedSubview:badge];
        [titleCol addArrangedSubview:authorLbl];

        UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
        [closeBtn setTitleColor:[DAITheme secondaryText] forState:UIControlStateNormal];
        closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
        [closeBtn.widthAnchor constraintEqualToConstant:32].active = YES;
        [closeBtn.heightAnchor constraintEqualToConstant:32].active = YES;
        [closeBtn addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];

        [hdr addArrangedSubview:self.avatarView];
        [hdr addArrangedSubview:titleCol];
        [hdr addArrangedSubview:closeBtn];
        [root addArrangedSubview:hdr];

        // 2. Media Info Box
        UIView *infoBox = [[UIView alloc] init];
        infoBox.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
        infoBox.layer.cornerRadius = 12.0;

        BOOL isAlbum = (media.albumImageURLs.count > 0);
        NSString *typeLine = isAlbum
            ? [NSString stringWithFormat:@"🖼 高清图集 · 共 %lu 张原图", (unsigned long)media.albumImageURLs.count]
            : [NSString stringWithFormat:@"🎬 无水印视频%@%@",
               media.durationSeconds > 0 ? [NSString stringWithFormat:@" · %ld 秒", (long)media.durationSeconds] : @"",
               media.videoURLs.count > 0 ? [NSString stringWithFormat:@" · %lu 条无水印线路就绪", (unsigned long)media.videoURLs.count] : @" · 未检测到视频流"];
        NSString *cap = media.captionText.length > 0 ? media.captionText : @"（该作品无文字配文）";
        if (cap.length > 68) cap = [[cap substringToIndex:68] stringByAppendingString:@"…"];

        UILabel *infoLbl = [[UILabel alloc] init];
        infoLbl.translatesAutoresizingMaskIntoConstraints = NO;
        infoLbl.numberOfLines = 3;
        infoLbl.font = [UIFont systemFontOfSize:12.5];
        infoLbl.textColor = [DAITheme primaryText];
        infoLbl.text = [NSString stringWithFormat:@"%@\n%@", typeLine, cap];
        [infoBox addSubview:infoLbl];
        [NSLayoutConstraint activateConstraints:@[
            [infoLbl.topAnchor constraintEqualToAnchor:infoBox.topAnchor constant:10],
            [infoLbl.bottomAnchor constraintEqualToAnchor:infoBox.bottomAnchor constant:-10],
            [infoLbl.leadingAnchor constraintEqualToAnchor:infoBox.leadingAnchor constant:12],
            [infoLbl.trailingAnchor constraintEqualToAnchor:infoBox.trailingAnchor constant:-12]
        ]];
        [root addArrangedSubview:infoBox];

        // 3. Progress Bar + Status Label
        self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.progressView.progressTintColor = [DAITheme amberAccent];
        self.progressView.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        self.progressView.hidden = YES;
        [root addArrangedSubview:self.progressView];

        self.statusLabel = [[UILabel alloc] init];
        self.statusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        self.statusLabel.textColor = [DAITheme amberLightText];
        self.statusLabel.numberOfLines = 3;
        self.statusLabel.textAlignment = NSTextAlignmentCenter;
        self.statusLabel.text = (isAlbum || media.videoURLs.count > 0)
            ? @"已解析本机无水印资源（优先 H.264 兼容流 + 自动切线路）"
            : @"未在当前页面检测到可下载视频，请先返回视频播放页再试";
        [root addArrangedSubview:self.statusLabel];

        // 4. Primary Action Button
        self.primarySaveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        self.primarySaveBtn.backgroundColor = [DAITheme amberAccent];
        [self.primarySaveBtn setTitleColor:[UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
        self.primarySaveBtn.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
        self.primarySaveBtn.layer.cornerRadius = 13.0;
        [self.primarySaveBtn.heightAnchor constraintEqualToConstant:46].active = YES;
        if (isAlbum) {
            NSInteger liveCnt = 0;
            for (NSArray *lv in media.albumLiveVideoCandidateLists) {
                if (lv.count > 0) liveCnt++;
            }
            NSString *liveTag = liveCnt > 0 ? [NSString stringWithFormat:@" · 含 %ld 张实况 LivePhoto", (long)liveCnt] : @"";
            [self.primarySaveBtn setTitle:[NSString stringWithFormat:@"📸 一键保存全部图集（%lu 张%@）", (unsigned long)media.albumImageURLs.count, liveTag] forState:UIControlStateNormal];
            [self.primarySaveBtn addTarget:self action:@selector(primaryButtonTapped) forControlEvents:UIControlEventTouchUpInside];
        } else {
            [self.primarySaveBtn setTitle:@"🎬 一键无水印保存视频到相册" forState:UIControlStateNormal];
            [self.primarySaveBtn addTarget:self action:@selector(primaryButtonTapped) forControlEvents:UIControlEventTouchUpInside];
            if (media.videoURLs.count == 0) {
                self.primarySaveBtn.enabled = NO;
                self.primarySaveBtn.alpha = 0.45;
            }
        }
        [root addArrangedSubview:self.primarySaveBtn];

        // 4.5 Quality Picker (video) OR Album Grid Multi-Select Picker (album)
        if (isAlbum && media.albumImageURLs.count > 1) {
            UIButton *pickBtn = [self secondaryButtonWithTitle:@"☑️ 打开图集多选器（挑图 / 实况单独存）" action:@selector(openAlbumPickerTapped)];
            [pickBtn.heightAnchor constraintEqualToConstant:40].active = YES;
            self.qualityOrPickerBtn = pickBtn;
            [root addArrangedSubview:pickBtn];
        } else if (!isAlbum && media.qualityOptions.count > 1) {
            UIButton *qBtn = [self secondaryButtonWithTitle:[NSString stringWithFormat:@"🎞 切换下载画质（共 %lu 档可选）", (unsigned long)media.qualityOptions.count] action:@selector(openQualityPickerTapped)];
            [qBtn.heightAnchor constraintEqualToConstant:40].active = YES;
            self.qualityOrPickerBtn = qBtn;
            [root addArrangedSubview:qBtn];
        }

        // 5. Secondary Row: 仅展示当前作品真实可用的按钮（拿不到地址的按钮直接隐藏，绝不放灰掉的假按钮）
        BOOL hasMusic = (media.musicURL.length > 0);
        BOOL hasAvatar = (media.avatarURL.length > 0);
        if (hasMusic || hasAvatar) {
            UIStackView *row2 = [[UIStackView alloc] init];
            row2.axis = UILayoutConstraintAxisHorizontal;
            row2.distribution = UIStackViewDistributionFillEqually;
            row2.spacing = 10.0;
            [row2.heightAnchor constraintEqualToConstant:40].active = YES;
            if (hasMusic) {
                UIButton *musicBtn = [self secondaryButtonWithTitle:@"🎵 提取原声音乐" action:@selector(saveMusicTapped)];
                [row2 addArrangedSubview:musicBtn];
            }
            if (hasAvatar) {
                UIButton *avatarBtn = [self secondaryButtonWithTitle:@"🖼 保存高清头像" action:@selector(saveAvatarTapped)];
                [row2 addArrangedSubview:avatarBtn];
            }
            [root addArrangedSubview:row2];
        }

        // 6. Utility Row: Copy Caption + Copy Clean Link
        UIStackView *row3 = [[UIStackView alloc] init];
        row3.axis = UILayoutConstraintAxisHorizontal;
        row3.distribution = UIStackViewDistributionFillEqually;
        row3.spacing = 10.0;
        [row3.heightAnchor constraintEqualToConstant:38].active = YES;

        UIButton *capBtn = [self subtleButtonWithTitle:@"📋 复制作品文案" action:@selector(copyCaptionTapped)];
        UIButton *linkBtn = [self subtleButtonWithTitle:@"🔗 复制纯净链接" action:@selector(copyCleanLinkTapped)];
        [row3 addArrangedSubview:capBtn];
        [row3 addArrangedSubview:linkBtn];
        [root addArrangedSubview:row3];

        [NSLayoutConstraint activateConstraints:@[
            [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [card.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:20],
            [card.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-20],
            [root.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
            [root.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
            [root.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
            [root.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16]
        ]];

        // Load avatar preview asynchronously
        if (media.avatarURL.length > 0) {
            NSURLRequest *req = DAIMSRequestForURLString(media.avatarURL, NO);
            if (req) {
                NSURLSession *s = DAIMSCreateCleanSessionWithDelegate(nil);
                __weak typeof(self) weakSelf = self;
                [[s dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
                    [s finishTasksAndInvalidate];
                    if (data.length > 0) {
                        UIImage *img = [UIImage imageWithData:data];
                        if (img) {
                            dispatch_async(dispatch_get_main_queue(), ^{ weakSelf.avatarView.image = img; });
                        }
                    }
                }] resume];
            }
        }
    }
    return self;
}

- (UIButton *)secondaryButtonWithTitle:(NSString *)title action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.backgroundColor = [DAITheme amberSoftBg];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    b.layer.cornerRadius = 11.0;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UIButton *)subtleButtonWithTitle:(NSString *)title action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[DAITheme primaryText] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    b.layer.cornerRadius = 10.0;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)setStatus:(NSString *)text color:(UIColor *)color progress:(float)p showProgress:(BOOL)showProg {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.statusLabel.text = text;
        self.statusLabel.textColor = color ?: [DAITheme amberLightText];
        self.progressView.hidden = !showProg;
        if (showProg) [self.progressView setProgress:p animated:YES];
    });
}

- (void)markPrimarySaveCompletedWithMessage:(NSString *)msg {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.isBusy = NO;
        self.didSavePrimarySuccessfully = YES;
        self.statusLabel.text = msg;
        self.statusLabel.textColor = [DAITheme emeraldAccent];
        [self.progressView setProgress:1.0 animated:YES];
        self.progressView.progressTintColor = [DAITheme emeraldAccent];
        self.primarySaveBtn.backgroundColor = [DAITheme emeraldAccent];
        [self.primarySaveBtn setTitleColor:[UIColor colorWithRed:0.05 green:0.10 blue:0.08 alpha:1.0] forState:UIControlStateNormal];
        [self.primarySaveBtn setTitle:@"✅ 已保存到系统相册（点此关闭）" forState:UIControlStateNormal];
        DAIMSSuccessHaptic();

        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            weakSelf.progressView.hidden = YES;
        });
    });
}

- (void)cleanupTempVideoFile:(NSString * _Nullable)path {
    if (path.length > 0 && ![path isEqualToString:self.shareableFallbackPath]) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    }
}

#pragma mark - Save Actions

- (void)primaryButtonTapped {
    if (self.didSavePrimarySuccessfully) {
        [self dismiss];
        return;
    }
    if (self.shareableFallbackPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:self.shareableFallbackPath]) {
        NSURL *u = [NSURL fileURLWithPath:self.shareableFallbackPath];
        UIViewController *topVC = [DAIVideoExtractor topMostViewController];
        if (topVC && u) {
            UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
            [topVC presentViewController:act animated:YES completion:nil];
            return;
        }
    }
    if (self.media.albumImageURLs.count > 0) {
        [self saveAlbumTapped];
    } else {
        [self saveVideoTapped];
    }
}

- (void)saveVideoTapped {
    if (self.isBusy || self.media.videoURLs.count == 0) return;
    self.isBusy = YES;
    self.saveGeneration++;
    self.currentCandidateIdx = 0;
    self.currentCandidateUsedReferer = NO;
    self.shareableFallbackPath = nil;
    self.progressView.progressTintColor = [DAITheme amberAccent];
    self.primarySaveBtn.backgroundColor = [DAITheme amberAccent];
    [self.primarySaveBtn setTitle:@"正在下载无水印视频…" forState:UIControlStateNormal];
    [self setStatus:@"正在检查相册写入权限…" color:[DAITheme amberLightText] progress:0.04 showProgress:YES];

    DAIMSEnsurePhotoPermission(^(BOOL granted) {
        if (!granted) {
            self.isBusy = NO;
            [self.primarySaveBtn setTitle:@"🎬 一键无水印保存视频到相册" forState:UIControlStateNormal];
            [self setStatus:@"❌ 未获得相册权限，请在系统设置→抖音→照片中设为「仅添加照片」或「所有照片」" color:[DAITheme coralDanger] progress:0 showProgress:NO];
            return;
        }
        [self startDownloadForCurrentCandidate];
    });
}

- (void)openQualityPickerTapped {
    if (self.isBusy || self.media.qualityOptions.count == 0) return;
    UIViewController *topVC = [DAIVideoExtractor topMostViewController];
    if (!topVC) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择视频下载画质"
                                                                   message:@"优先推荐 H.264 兼容性最佳，HEVC/高码率体积更清晰"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"默认智能线路（自动回退）" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        self.selectedQualityIndex = -1;
        self.activeVideoCandidates = self.media.videoURLs;
        [self.qualityOrPickerBtn setTitle:[NSString stringWithFormat:@"🎞 画质：默认智能（共 %lu 档）", (unsigned long)self.media.qualityOptions.count] forState:UIControlStateNormal];
    }]];
    for (NSInteger i = 0; i < (NSInteger)self.media.qualityOptions.count; i++) {
        NSDictionary *opt = self.media.qualityOptions[(NSUInteger)i];
        NSString *lbl = opt[@"label"] ?: @"高清档位";
        [sheet addAction:[UIAlertAction actionWithTitle:lbl style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            self.selectedQualityIndex = i;
            NSArray *urls = opt[@"urls"];
            if ([urls isKindOfClass:[NSArray class]] && urls.count > 0) {
                self.activeVideoCandidates = urls;
                [self.qualityOrPickerBtn setTitle:[NSString stringWithFormat:@"🎞 已选画质：%@", lbl] forState:UIControlStateNormal];
                [self saveVideoTapped];
            }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.qualityOrPickerBtn ?: self.card;
    [topVC presentViewController:sheet animated:YES completion:nil];
}

- (void)startDownloadForCurrentCandidate {
    NSArray<NSString *> *cands = self.activeVideoCandidates.count > 0 ? self.activeVideoCandidates : self.media.videoURLs;
    if (self.currentCandidateIdx < 0 || self.currentCandidateIdx >= (NSInteger)cands.count) {
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"视频下载失败：全部 %lu 条线路均耗尽", (unsigned long)cands.count]];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.isBusy = NO;
            [self.primarySaveBtn setTitle:@"🎬 重试无水印保存视频" forState:UIControlStateNormal];
            [self setStatus:@"❌ 所有线路均下载失败（可能链接已过期，请滑走再滑回该视频后重试）" color:[DAITheme coralDanger] progress:0 showProgress:NO];
        });
        return;
    }

    NSString *urlStr = cands[self.currentCandidateIdx];
    NSUInteger total = cands.count;
    NSString *lineTag = total > 1
        ? [NSString stringWithFormat:@"线路 %ld/%lu", (long)(self.currentCandidateIdx + 1), (unsigned long)total]
        : @"直链";
    [self setStatus:[NSString stringWithFormat:@"正在连接%@下载无水印视频…", lineTag]
              color:[DAITheme amberLightText]
           progress:0.08
       showProgress:YES];

    NSURLRequest *req = DAIMSRequestForURLString(urlStr, self.currentCandidateUsedReferer);
    if (!req) {
        [self advanceToNextCandidateWithReason:@"链接格式异常"];
        return;
    }
    [self.activeDownloadSession invalidateAndCancel];
    self.activeDownloadSession = DAIMSCreateCleanSessionWithDelegate(self);
    NSURLSessionDownloadTask *task = [self.activeDownloadSession downloadTaskWithRequest:req];
    [task resume];
}

- (void)advanceToNextCandidateWithReason:(NSString *)reason {
    if (!self.currentCandidateUsedReferer) {
        // First retry same URL with Douyin Web Referer in case CDN expects it
        self.currentCandidateUsedReferer = YES;
        [self setStatus:[NSString stringWithFormat:@"当前请求受限(%@)，自动切换请求头重试…", reason ?: @"403"]
                  color:[DAITheme amberLightText]
               progress:0.08
           showProgress:YES];
        [self startDownloadForCurrentCandidate];
        return;
    }
    self.currentCandidateUsedReferer = NO;
    self.currentCandidateIdx++;
    if (self.currentCandidateIdx < (NSInteger)self.media.videoURLs.count) {
        [self setStatus:[NSString stringWithFormat:@"节点受限(%@)，自动切换备用线路 %ld/%lu…",
                         reason ?: @"异常",
                         (long)(self.currentCandidateIdx + 1),
                         (unsigned long)self.media.videoURLs.count]
                  color:[DAITheme amberLightText]
               progress:0.08
           showProgress:YES];
    }
    [self startDownloadForCurrentCandidate];
}

#pragma mark - NSURLSessionDownloadDelegate (HTTP Validation + Auto Remux + Real PhotoKit Save)

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (session != self.activeDownloadSession) return;
    if (totalBytesExpectedToWrite > 0) {
        float ratio = (float)totalBytesWritten / (float)totalBytesExpectedToWrite;
        float barProg = 0.08f + ratio * 0.78f;
        double gotMB = (double)totalBytesWritten / (1024.0 * 1024.0);
        double totMB = (double)totalBytesExpectedToWrite / (1024.0 * 1024.0);
        NSString *msg = [NSString stringWithFormat:@"正在下载无水印视频 %.1f / %.1f MB (%d%%)…", gotMB, totMB, (int)roundf(ratio * 100.0f)];
        [self setStatus:msg color:[DAITheme amberLightText] progress:barProg showProgress:YES];
    } else {
        double gotMB = (double)totalBytesWritten / (1024.0 * 1024.0);
        NSString *msg = [NSString stringWithFormat:@"正在下载无水印视频 %.1f MB…", gotMB];
        [self setStatus:msg color:[DAITheme amberLightText] progress:0.45 showProgress:YES];
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    if (session != self.activeDownloadSession) return;

    NSInteger statusCode = 200;
    if ([downloadTask.response isKindOfClass:[NSHTTPURLResponse class]]) {
        statusCode = ((NSHTTPURLResponse *)downloadTask.response).statusCode;
    }

    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_video_%u.mp4", arc4random()]];
    NSURL *dstURL = [NSURL fileURLWithPath:tmpPath];
    [[NSFileManager defaultManager] removeItemAtURL:dstURL error:nil];
    NSError *mvErr = nil;
    if (statusCode >= 200 && statusCode < 300) {
        [[NSFileManager defaultManager] moveItemAtURL:location toURL:dstURL error:&mvErr];
    }
    [session finishTasksAndInvalidate];
    self.activeDownloadSession = nil;

    if (statusCode < 200 || statusCode >= 300) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self advanceToNextCandidateWithReason:[NSString stringWithFormat:@"HTTP %ld", (long)statusCode]];
        });
        return;
    }

    NSString *invalidReason = nil;
    if (mvErr || !DAIMSFileLooksLikeValidVideo(tmpPath, &invalidReason)) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self advanceToNextCandidateWithReason:invalidReason ?: @"文件校验失败"];
        });
        return;
    }

    self.pendingTempVideoPath = tmpPath;
    [self setStatus:@"下载完成，正在校验编码并写入相册…" color:[DAITheme amberLightText] progress:0.90 showProgress:YES];

    NSInteger gen = self.saveGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isBusy || self.saveGeneration != gen) {
            [self cleanupTempVideoFile:tmpPath];
            return;
        }
        [self.primarySaveBtn setTitle:@"正在写入系统相册…" forState:UIControlStateNormal];

        if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(tmpPath)) {
            [self writeVideoAtPathToPhotoLibrary:tmpPath allowRemuxRetry:YES generation:gen];
        } else {
            // Incompatible container/codec (common with ByteVC1 / fMP4) -> remux/transcode to standard MP4!
            [self remuxAndSaveVideoAtPath:tmpPath generation:gen];
        }
    });
}

- (void)writeVideoAtPathToPhotoLibrary:(NSString *)videoPath allowRemuxRetry:(BOOL)allowRemux generation:(NSInteger)gen {
    NSURL *fileURL = [NSURL fileURLWithPath:videoPath];
    __weak typeof(self) weakSelf = self;
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
        [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:fileURL];
    } completionHandler:^(BOOL success, NSError * _Nullable saveErr) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                [[NSFileManager defaultManager] removeItemAtPath:videoPath error:nil];
                return;
            }
            if (strongSelf.saveGeneration != gen) {
                [strongSelf cleanupTempVideoFile:videoPath];
                return;
            }
            if (success) {
                [strongSelf cleanupTempVideoFile:videoPath];
                strongSelf.pendingTempVideoPath = nil;
                [strongSelf markPrimarySaveCompletedWithMessage:@"✅ 无水印高清视频已保存到系统相册！"];
                return;
            }
            if (allowRemux) {
                // Retry once via AVAssetExportSession standard MP4 remux (fixes fMP4/HEVC quirks)
                [strongSelf remuxAndSaveVideoAtPath:videoPath generation:gen];
                return;
            }
            // Final fallback: try UISaveVideoAtPathToSavedPhotosAlbum or offer system share sheet!
            if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(videoPath)) {
                UISaveVideoAtPathToSavedPhotosAlbum(videoPath, strongSelf, @selector(dai_video:didFinishSavingWithError:contextInfo:), NULL);
            } else {
                [strongSelf offerShareFallbackForVideoPath:videoPath errorMessage:saveErr.localizedDescription];
            }
        });
    }];
}

- (void)remuxAndSaveVideoAtPath:(NSString *)srcPath generation:(NSInteger)gen {
    [self setStatus:@"检测到特殊封装/编码，正在自动转为相册兼容 MP4…" color:[DAITheme amberLightText] progress:0.93 showProgress:YES];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:srcPath] options:nil];
    NSArray<NSString *> *presets = [AVAssetExportSession exportPresetsCompatibleWithAsset:asset];
    NSString *chosenPreset = nil;
    if ([presets containsObject:AVAssetExportPresetPassthrough]) {
        chosenPreset = AVAssetExportPresetPassthrough;
    } else if ([presets containsObject:AVAssetExportPresetHighestQuality]) {
        chosenPreset = AVAssetExportPresetHighestQuality;
    } else if ([presets containsObject:AVAssetExportPreset1920x1080]) {
        chosenPreset = AVAssetExportPreset1920x1080;
    } else if (presets.count > 0) {
        chosenPreset = presets.firstObject;
    }

    if (!chosenPreset) {
        // Current CDN stream isn't playable by AVFoundation (e.g. proprietary ByteVC1); try next candidate URL!
        [self cleanupTempVideoFile:srcPath];
        self.pendingTempVideoPath = nil;
        if (self.currentCandidateIdx + 1 < (NSInteger)self.media.videoURLs.count) {
            self.currentCandidateUsedReferer = YES; // force advance to next URL
            [self advanceToNextCandidateWithReason:@"特殊编码"];
        } else {
            self.isBusy = NO;
            [self.primarySaveBtn setTitle:@"🎬 重试无水印保存视频" forState:UIControlStateNormal];
            [self setStatus:@"❌ 该线路视频编码不被 iOS 相册支持，请尝试重新打开视频后再保存" color:[DAITheme coralDanger] progress:0 showProgress:NO];
        }
        return;
    }

    [self exportAsset:asset preset:chosenPreset srcPath:srcPath isSecondPass:NO generation:gen];
}

- (void)exportAsset:(AVURLAsset *)asset preset:(NSString *)preset srcPath:(NSString *)srcPath isSecondPass:(BOOL)secondPass generation:(NSInteger)gen {
    AVAssetExportSession *exp = [[AVAssetExportSession alloc] initWithAsset:asset presetName:preset];
    if (!exp) {
        [self offerShareFallbackForVideoPath:srcPath errorMessage:@"封装器初始化失败"];
        return;
    }
    NSString *outPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_remux_%u.mp4", arc4random()]];
    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    exp.outputURL = [NSURL fileURLWithPath:outPath];
    exp.outputFileType = ([exp.supportedFileTypes containsObject:AVFileTypeMPEG4]) ? AVFileTypeMPEG4 : exp.supportedFileTypes.firstObject;
    exp.shouldOptimizeForNetworkUse = YES;
    self.activeExportSession = exp;

    __weak typeof(self) weakSelf = self;
    [exp exportAsynchronouslyWithCompletionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.saveGeneration != gen) {
                [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
                [[NSFileManager defaultManager] removeItemAtPath:srcPath error:nil];
                return;
            }
            strongSelf.activeExportSession = nil;
            if (exp.status == AVAssetExportSessionStatusCompleted && [[NSFileManager defaultManager] fileExistsAtPath:outPath]) {
                if (![srcPath isEqualToString:outPath]) {
                    [[NSFileManager defaultManager] removeItemAtPath:srcPath error:nil];
                }
                strongSelf.pendingTempVideoPath = outPath;
                [strongSelf writeVideoAtPathToPhotoLibrary:outPath allowRemuxRetry:NO generation:gen];
            } else if (!secondPass && ![preset isEqualToString:AVAssetExportPresetHighestQuality]) {
                // Passthrough failed -> try full H.264/HEVC re-encode via HighestQuality
                [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
                [strongSelf setStatus:@"正在转码为标准 MP4 以兼容系统相册…" color:[DAITheme amberLightText] progress:0.95 showProgress:YES];
                [strongSelf exportAsset:asset preset:AVAssetExportPresetHighestQuality srcPath:srcPath isSecondPass:YES generation:gen];
            } else {
                [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
                [strongSelf offerShareFallbackForVideoPath:srcPath errorMessage:exp.error.localizedDescription ?: @"视频封装不兼容"];
            }
        });
    }];
}

- (void)offerShareFallbackForVideoPath:(NSString *)videoPath errorMessage:(NSString * _Nullable)errMsg {
    self.isBusy = NO;
    self.shareableFallbackPath = videoPath;
    [self.primarySaveBtn setTitle:@"📤 点击通过系统分享保存视频" forState:UIControlStateNormal];
    self.primarySaveBtn.backgroundColor = [DAITheme amberAccent];
    [self setStatus:[NSString stringWithFormat:@"⚠️ 相册直接写入受限（%@），视频已下好，点上方按钮可直接存相册或文件", errMsg ?: @"格式限制"]
              color:[DAITheme amberLightText]
           progress:1.0
       showProgress:NO];
}

- (void)dai_video:(NSString *)videoPath didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    if (!error) {
        [self cleanupTempVideoFile:videoPath];
        self.pendingTempVideoPath = nil;
        [self markPrimarySaveCompletedWithMessage:@"✅ 无水印高清视频已保存到系统相册！"];
    } else {
        [self offerShareFallbackForVideoPath:videoPath errorMessage:error.localizedDescription ?: @"请检查相册权限"];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!error || session != self.activeDownloadSession) return;
    if (error.code == NSURLErrorCancelled) return;
    [session finishTasksAndInvalidate];
    self.activeDownloadSession = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isBusy) return;
        [self advanceToNextCandidateWithReason:error.localizedDescription ?: @"网络异常"];
    });
}

#pragma mark - Album Grid Multi-Select Picker & LivePhoto-Aware Batch Queue

- (void)openAlbumPickerTapped {
    if (self.isBusy || self.media.albumImageURLs.count == 0) return;
    if (self.albumPickerOverlay) [self.albumPickerOverlay removeFromSuperview];

    self.pickerSelectedIndices = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.media.albumImageURLs.count)];

    UIView *overlay = [[UIView alloc] initWithFrame:self.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.76];
    [self addSubview:overlay];
    self.albumPickerOverlay = overlay;

    UIView *sheet = [[UIView alloc] init];
    sheet.translatesAutoresizingMaskIntoConstraints = NO;
    sheet.backgroundColor = [DAITheme cardBg];
    sheet.layer.cornerRadius = 20.0;
    sheet.clipsToBounds = YES;
    [DAIGlassTheme applyGlassSurfaceToView:sheet cornerRadius:20.0];
    [overlay addSubview:sheet];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;
    titleLbl.text = [NSString stringWithFormat:@"选择要保存的图片（共 %lu 张）", (unsigned long)self.media.albumImageURLs.count];
    titleLbl.font = [UIFont boldSystemFontOfSize:15.5];
    titleLbl.textColor = [DAITheme primaryText];
    [sheet addSubview:titleLbl];

    UIButton *selAllBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    selAllBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [selAllBtn setTitle:@"全选/反选" forState:UIControlStateNormal];
    [selAllBtn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    selAllBtn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    [selAllBtn addTarget:self action:@selector(toggleAlbumPickerSelectAllTapped) forControlEvents:UIControlEventTouchUpInside];
    [sheet addSubview:selAllBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [closeBtn setTitle:@"关闭" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[DAITheme secondaryText] forState:UIControlStateNormal];
    [closeBtn addTarget:self action:@selector(dismissAlbumPickerOverlay) forControlEvents:UIControlEventTouchUpInside];
    [sheet addSubview:closeBtn];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 8.0;
    layout.minimumLineSpacing = 8.0;
    CGFloat itemW = floor((MAX(280.0, self.bounds.size.width - 72.0) - 16.0) / 3.0);
    layout.itemSize = CGSizeMake(itemW, itemW * 1.25);

    UICollectionView *grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    grid.backgroundColor = [UIColor clearColor];
    grid.dataSource = self;
    grid.delegate = self;
    [grid registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"DAIPickerCell"];
    [sheet addSubview:grid];
    self.albumPickerGrid = grid;

    UIButton *confirmBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    confirmBtn.translatesAutoresizingMaskIntoConstraints = NO;
    confirmBtn.backgroundColor = [DAITheme amberAccent];
    [confirmBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    confirmBtn.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    confirmBtn.layer.cornerRadius = 12.0;
    [confirmBtn addTarget:self action:@selector(confirmAlbumPickerSaveTapped) forControlEvents:UIControlEventTouchUpInside];
    [sheet addSubview:confirmBtn];
    self.albumPickerConfirmBtn = confirmBtn;
    [self updateAlbumPickerConfirmTitle];

    [NSLayoutConstraint activateConstraints:@[
        [sheet.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
        [sheet.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:16.0],
        [sheet.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-16.0],
        [sheet.heightAnchor constraintEqualToAnchor:overlay.heightAnchor multiplier:0.68],

        [titleLbl.topAnchor constraintEqualToAnchor:sheet.topAnchor constant:16.0],
        [titleLbl.leadingAnchor constraintEqualToAnchor:sheet.leadingAnchor constant:16.0],
        [closeBtn.centerYAnchor constraintEqualToAnchor:titleLbl.centerYAnchor],
        [closeBtn.trailingAnchor constraintEqualToAnchor:sheet.trailingAnchor constant:-16.0],
        [selAllBtn.centerYAnchor constraintEqualToAnchor:titleLbl.centerYAnchor],
        [selAllBtn.trailingAnchor constraintEqualToAnchor:closeBtn.leadingAnchor constant:-14.0],

        [grid.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:12.0],
        [grid.leadingAnchor constraintEqualToAnchor:sheet.leadingAnchor constant:14.0],
        [grid.trailingAnchor constraintEqualToAnchor:sheet.trailingAnchor constant:-14.0],
        [grid.bottomAnchor constraintEqualToAnchor:confirmBtn.topAnchor constant:-12.0],

        [confirmBtn.leadingAnchor constraintEqualToAnchor:sheet.leadingAnchor constant:16.0],
        [confirmBtn.trailingAnchor constraintEqualToAnchor:sheet.trailingAnchor constant:-16.0],
        [confirmBtn.bottomAnchor constraintEqualToAnchor:sheet.bottomAnchor constant:-16.0],
        [confirmBtn.heightAnchor constraintEqualToConstant:44.0]
    ]];
}

- (void)updateAlbumPickerConfirmTitle {
    NSUInteger cnt = self.pickerSelectedIndices.count;
    [self.albumPickerConfirmBtn setTitle:(cnt > 0 ? [NSString stringWithFormat:@"保存已选 %lu 张到相册", (unsigned long)cnt] : @"请至少勾选 1 张") forState:UIControlStateNormal];
    self.albumPickerConfirmBtn.enabled = (cnt > 0);
    self.albumPickerConfirmBtn.alpha = (cnt > 0) ? 1.0 : 0.45;
}

- (void)toggleAlbumPickerSelectAllTapped {
    if (self.pickerSelectedIndices.count == self.media.albumImageURLs.count) {
        [self.pickerSelectedIndices removeAllIndexes];
    } else {
        [self.pickerSelectedIndices addIndexesInRange:NSMakeRange(0, self.media.albumImageURLs.count)];
    }
    [self updateAlbumPickerConfirmTitle];
    [self.albumPickerGrid reloadData];
}

- (void)dismissAlbumPickerOverlay {
    [self.albumPickerOverlay removeFromSuperview];
    self.albumPickerOverlay = nil;
}

- (void)confirmAlbumPickerSaveTapped {
    if (self.isBusy || self.pickerSelectedIndices.count == 0) return;
    NSMutableArray<NSNumber *> *queue = [NSMutableArray array];
    [self.pickerSelectedIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [queue addObject:@(idx)];
    }];
    [self dismissAlbumPickerOverlay];
    [self startAlbumBatchQueue:queue];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.media.albumImageURLs.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"DAIPickerCell" forIndexPath:indexPath];
    UIImageView *iv = (UIImageView *)[cell.contentView viewWithTag:201];
    UILabel *badge = (UILabel *)[cell.contentView viewWithTag:202];
    UILabel *liveLbl = (UILabel *)[cell.contentView viewWithTag:203];
    if (!iv) {
        cell.contentView.layer.cornerRadius = 10.0;
        cell.contentView.clipsToBounds = YES;
        cell.contentView.backgroundColor = [DAITheme cardHighlightBg];
        iv = [[UIImageView alloc] initWithFrame:cell.contentView.bounds];
        iv.tag = 201;
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        iv.contentMode = UIViewContentModeScaleAspectFill;
        [cell.contentView addSubview:iv];

        badge = [[UILabel alloc] initWithFrame:CGRectMake(cell.contentView.bounds.size.width - 28, 6, 22, 22)];
        badge.tag = 202;
        badge.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        badge.layer.cornerRadius = 11.0;
        badge.clipsToBounds = YES;
        badge.textAlignment = NSTextAlignmentCenter;
        badge.font = [UIFont boldSystemFontOfSize:12.0];
        [cell.contentView addSubview:badge];

        liveLbl = [[UILabel alloc] initWithFrame:CGRectMake(6, 6, 44, 18)];
        liveLbl.tag = 203;
        liveLbl.layer.cornerRadius = 6.0;
        liveLbl.clipsToBounds = YES;
        liveLbl.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        liveLbl.textColor = [DAITheme amberLightText];
        liveLbl.font = [UIFont boldSystemFontOfSize:10.0];
        liveLbl.textAlignment = NSTextAlignmentCenter;
        liveLbl.text = @"LIVE";
        [cell.contentView addSubview:liveLbl];
    }

    BOOL sel = [self.pickerSelectedIndices containsIndex:(NSUInteger)indexPath.item];
    badge.text = sel ? @"✓" : @"";
    badge.backgroundColor = sel ? [DAITheme amberAccent] : [UIColor colorWithWhite:0.0 alpha:0.45];
    badge.textColor = [UIColor blackColor];
    cell.contentView.layer.borderWidth = sel ? 2.0 : 0.5;
    cell.contentView.layer.borderColor = sel ? [DAITheme amberAccent].CGColor : [UIColor colorWithWhite:1.0 alpha:0.15].CGColor;

    BOOL hasLive = (indexPath.item < (NSInteger)self.media.albumLiveVideoCandidateLists.count &&
                    self.media.albumLiveVideoCandidateLists[(NSUInteger)indexPath.item].count > 0);
    liveLbl.hidden = !hasLive;

    iv.image = nil;
    NSString *urlStr = self.media.albumImageURLs[(NSUInteger)indexPath.item];
    NSURLRequest *req = DAIMSRequestForURLString(urlStr, NO);
    if (req) {
        NSURLSession *s = DAIMSCreateCleanSessionWithDelegate(nil);
        [[s dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            [s finishTasksAndInvalidate];
            UIImage *img = d.length > 0 ? [UIImage imageWithData:d] : nil;
            if (img) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    UICollectionViewCell *cur = [collectionView cellForItemAtIndexPath:indexPath];
                    UIImageView *curIv = (UIImageView *)[cur.contentView viewWithTag:201];
                    curIv.image = img;
                });
            }
        }] resume];
    }
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([self.pickerSelectedIndices containsIndex:(NSUInteger)indexPath.item]) {
        [self.pickerSelectedIndices removeIndex:(NSUInteger)indexPath.item];
    } else {
        [self.pickerSelectedIndices addIndex:(NSUInteger)indexPath.item];
    }
    [self updateAlbumPickerConfirmTitle];
    [collectionView reloadItemsAtIndexPaths:@[indexPath]];
}

- (void)saveAlbumTapped {
    if (self.isBusy || self.media.albumImageCandidateLists.count == 0) return;
    NSMutableArray<NSNumber *> *all = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.media.albumImageCandidateLists.count; i++) [all addObject:@(i)];
    [self startAlbumBatchQueue:all];
}

- (void)startAlbumBatchQueue:(NSArray<NSNumber *> *)queue {
    if (self.isBusy || queue.count == 0) return;
    self.isBusy = YES;
    self.progressView.progressTintColor = [DAITheme amberAccent];
    [self.primarySaveBtn setTitle:@"正在批量保存图集…" forState:UIControlStateNormal];
    [self setStatus:@"正在申请相册写入权限…" color:[DAITheme amberLightText] progress:0.05 showProgress:YES];

    DAIMSEnsurePhotoPermission(^(BOOL granted) {
        if (!granted) {
            self.isBusy = NO;
            [self.primarySaveBtn setTitle:@"📸 重试保存图集" forState:UIControlStateNormal];
            [self setStatus:@"❌ 未获得相册权限，请在系统设置→抖音→照片中允许添加照片" color:[DAITheme coralDanger] progress:0 showProgress:NO];
            return;
        }
        [self saveAlbumQueue:queue pos:0 mirrorIndex:0 savedCount:0 liveSavedCount:0 failCount:0];
    });
}

- (void)saveAlbumQueue:(NSArray<NSNumber *> *)queue
                   pos:(NSInteger)pos
           mirrorIndex:(NSInteger)mirrorIdx
            savedCount:(NSInteger)saved
        liveSavedCount:(NSInteger)liveSaved
             failCount:(NSInteger)failed {
    NSInteger total = (NSInteger)queue.count;
    if (pos >= total) {
        if (saved == 0) {
            self.isBusy = NO;
            [self.primarySaveBtn setTitle:@"📸 重试保存图集" forState:UIControlStateNormal];
            [self setStatus:@"❌ 图集下载失败，请检查网络或切换视频后重试" color:[DAITheme coralDanger] progress:0 showProgress:NO];
            return;
        }
        NSString *liveStr = liveSaved > 0 ? [NSString stringWithFormat:@"（含 %ld 张实况 LivePhoto）", (long)liveSaved] : @"";
        NSString *doneMsg = [NSString stringWithFormat:@"✅ 批量保存完成：成功 %ld 张%@%@",
                             (long)saved, liveStr,
                             failed > 0 ? [NSString stringWithFormat:@"，跳过 %ld 张", (long)failed] : @""];
        [self markPrimarySaveCompletedWithMessage:doneMsg];
        return;
    }

    NSInteger itemIdx = [queue[(NSUInteger)pos] integerValue];
    if (itemIdx < 0 || itemIdx >= (NSInteger)self.media.albumImageCandidateLists.count) {
        [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved liveSavedCount:liveSaved failCount:failed + 1];
        return;
    }

    NSArray<NSString *> *mirrors = self.media.albumImageCandidateLists[(NSUInteger)itemIdx];
    if (mirrorIdx >= (NSInteger)mirrors.count) {
        [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved liveSavedCount:liveSaved failCount:failed + 1];
        return;
    }

    NSArray<NSString *> *liveMirrors = (itemIdx < (NSInteger)self.media.albumLiveVideoCandidateLists.count)
        ? self.media.albumLiveVideoCandidateLists[(NSUInteger)itemIdx]
        : @[];
    BOOL isLive = (liveMirrors.count > 0);
    float prog = (float)pos / (float)MAX(1, total);
    [self setStatus:[NSString stringWithFormat:@"正在保存%@ %ld / %ld…", isLive ? @"实况 LivePhoto" : @"高清原图", (long)(pos + 1), (long)total]
              color:[DAITheme amberLightText]
           progress:prog
       showProgress:YES];

    NSURLRequest *req = DAIMSRequestForURLString(mirrors[(NSUInteger)mirrorIdx], NO);
    NSURLSession *sess = DAIMSCreateCleanSessionWithDelegate(nil);
    [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [sess finishTasksAndInvalidate];
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
        UIImage *img = (code >= 200 && code < 300 && data.length > 256) ? DAIMSDecodeImageFromRawData(data) : nil;
        if (!img) {
            // 带 Web Referer 重试同一线路一次再切下一镜像
            NSURLRequest *retryReq = DAIMSRequestForURLString(mirrors[(NSUInteger)mirrorIdx], YES);
            NSURLSession *retrySess = DAIMSCreateCleanSessionWithDelegate(nil);
            [[retrySess dataTaskWithRequest:retryReq completionHandler:^(NSData * _Nullable rData, NSURLResponse * _Nullable rResp, NSError * _Nullable rErr) {
                [retrySess finishTasksAndInvalidate];
                NSInteger rCode = [rResp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)rResp).statusCode : 0;
                UIImage *rImg = (rCode >= 200 && rCode < 300 && rData.length > 256) ? DAIMSDecodeImageFromRawData(rData) : nil;
                if (!rImg) {
                    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"图集节点失败 idx=%ld code=%ld/%ld bytes=%lu err=%@",
                                                   (long)mirrorIdx, (long)code, (long)rCode, (unsigned long)rData.length, rErr.localizedDescription ?: @"decode_nil"]];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self saveAlbumQueue:queue pos:pos mirrorIndex:mirrorIdx + 1 savedCount:saved liveSavedCount:liveSaved failCount:failed];
                    });
                    return;
                }
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    [PHAssetChangeRequest creationRequestForAssetFromImage:rImg];
                } completionHandler:^(BOOL success, NSError * _Nullable saveErr) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved + (success ? 1 : 0) liveSavedCount:liveSaved failCount:failed + (success ? 0 : 1)];
                    });
                }];
            }] resume];
            return;
        }

        // 若该图集项附带实况视频流，下载配对视频并用 PHAssetCreationRequest 写入真实 LivePhoto
        if (isLive) {
            NSURLRequest *vReq = DAIMSRequestForURLString(liveMirrors.firstObject, NO);
            NSURLSession *vSess = DAIMSCreateCleanSessionWithDelegate(nil);
            [[vSess downloadTaskWithRequest:vReq completionHandler:^(NSURL * _Nullable loc, NSURLResponse * _Nullable vResp, NSError * _Nullable vErr) {
                [vSess finishTasksAndInvalidate];
                NSInteger vCode = [vResp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)vResp).statusCode : 200;
                NSString *tmpImg = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_lp_%u.jpg", arc4random()]];
                NSString *tmpVid = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_lp_%u.mov", arc4random()]];
                BOOL hasPairedVid = (!vErr && loc && vCode >= 200 && vCode < 300 &&
                                     [[NSFileManager defaultManager] moveItemAtURL:loc toURL:[NSURL fileURLWithPath:tmpVid] error:nil]);
                NSData *jpgData = UIImageJPEGRepresentation(img, 0.95) ?: data;
                [jpgData writeToFile:tmpImg atomically:YES];

                if (hasPairedVid) {
                    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                        PHAssetCreationRequest *cr = [PHAssetCreationRequest creationRequestForAsset];
                        [cr addResourceWithType:PHAssetResourceTypePhoto fileURL:[NSURL fileURLWithPath:tmpImg] options:nil];
                        [cr addResourceWithType:PHAssetResourceTypePairedVideo fileURL:[NSURL fileURLWithPath:tmpVid] options:nil];
                    } completionHandler:^(BOOL ok, NSError * _Nullable lpErr) {
                        [[NSFileManager defaultManager] removeItemAtPath:tmpImg error:nil];
                        [[NSFileManager defaultManager] removeItemAtPath:tmpVid error:nil];
                        if (ok) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved + 1 liveSavedCount:liveSaved + 1 failCount:failed];
                            });
                        } else {
                            // 配对 LivePhoto 失败时自动回退保存高清静图，绝不丢图
                            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                                [PHAssetChangeRequest creationRequestForAssetFromImage:img];
                            } completionHandler:^(BOOL ok2, NSError * _Nullable err2) {
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved + (ok2 ? 1 : 0) liveSavedCount:liveSaved failCount:failed + (ok2 ? 0 : 1)];
                                });
                            }];
                        }
                    }];
                    return;
                }
                [[NSFileManager defaultManager] removeItemAtPath:tmpImg error:nil];
                [[NSFileManager defaultManager] removeItemAtPath:tmpVid error:nil];
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    [PHAssetChangeRequest creationRequestForAssetFromImage:img];
                } completionHandler:^(BOOL ok2, NSError * _Nullable err2) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved + (ok2 ? 1 : 0) liveSavedCount:liveSaved failCount:failed + (ok2 ? 0 : 1)];
                    });
                }];
            }] resume];
            return;
        }

        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:img];
        } completionHandler:^(BOOL success, NSError * _Nullable saveErr) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self saveAlbumQueue:queue pos:pos + 1 mirrorIndex:0 savedCount:saved + (success ? 1 : 0) liveSavedCount:liveSaved failCount:failed + (success ? 0 : 1)];
            });
        }];
    }] resume];
}

- (void)saveMusicTapped {
    if (self.isBusy || self.media.musicURL.length == 0) return;
    self.isBusy = YES;
    [self setStatus:@"正在提取原声音频文件…" color:[DAITheme amberLightText] progress:0.35 showProgress:YES];

    NSURLRequest *req = DAIMSRequestForURLString(self.media.musicURL, NO);
    NSURLSession *sess = DAIMSCreateCleanSessionWithDelegate(nil);
    [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [sess finishTasksAndInvalidate];
        self.isBusy = NO;
        if (error || data.length < 2048) {
            [self setStatus:@"❌ 原声音频提取失败，请稍后重试" color:[DAITheme coralDanger] progress:0 showProgress:NO];
            return;
        }
        NSString *ext = DAIMSDetectAudioExt(data, response, self.media.musicURL);
        NSString *safeTitle = self.media.musicTitle.length > 0 ? self.media.musicTitle : @"抖音原声";
        NSCharacterSet *illegal = [NSCharacterSet characterSetWithCharactersInString:@"/\\?%*|\"<>:"];
        safeTitle = [[safeTitle componentsSeparatedByCharactersInSet:illegal] componentsJoinedByString:@"_"];
        if (safeTitle.length > 36) safeTitle = [safeTitle substringToIndex:36];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", safeTitle, ext]];
        [data writeToFile:path atomically:YES];
        NSURL *fileURL = [NSURL fileURLWithPath:path];

        [self setStatus:@"✅ 音频就绪，已弹出系统保存/分享菜单" color:[DAITheme emeraldAccent] progress:1.0 showProgress:NO];
        DAIMSSuccessHaptic();
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *topVC = [DAIVideoExtractor topMostViewController];
            if (!topVC) return;
            UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL] applicationActivities:nil];
            [topVC presentViewController:act animated:YES completion:nil];
        });
    }] resume];
}

- (void)saveAvatarTapped {
    if (self.isBusy || self.media.avatarURL.length == 0) return;
    self.isBusy = YES;
    [self setStatus:@"正在下载作者高清头像…" color:[DAITheme amberLightText] progress:0.35 showProgress:YES];

    DAIMSEnsurePhotoPermission(^(BOOL granted) {
        if (!granted) {
            self.isBusy = NO;
            [self setStatus:@"❌ 未获得相册权限" color:[DAITheme coralDanger] progress:0 showProgress:NO];
            return;
        }
        NSURLRequest *req = DAIMSRequestForURLString(self.media.avatarURL, NO);
        NSURLSession *sess = DAIMSCreateCleanSessionWithDelegate(nil);
        [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
            [sess finishTasksAndInvalidate];
            UIImage *img = (data.length > 0) ? [UIImage imageWithData:data] : nil;
            if (!img) {
                self.isBusy = NO;
                [self setStatus:@"❌ 高清头像下载失败" color:[DAITheme coralDanger] progress:0 showProgress:NO];
                return;
            }
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                [PHAssetChangeRequest creationRequestForAssetFromImage:img];
            } completionHandler:^(BOOL success, NSError * _Nullable saveErr) {
                self.isBusy = NO;
                if (success) DAIMSSuccessHaptic();
                [self setStatus:(success ? @"✅ 作者高清头像已保存到系统相册！" : @"❌ 头像写入相册失败")
                          color:(success ? [DAITheme emeraldAccent] : [DAITheme coralDanger])
                       progress:1.0
                   showProgress:NO];
            }];
        }] resume];
    });
}

- (void)copyCaptionTapped {
    NSString *text = self.media.captionText.length > 0 ? self.media.captionText : self.media.authorName;
    if (text.length > 0) {
        [UIPasteboard generalPasteboard].string = text;
        [self setStatus:@"✅ 已复制作者文案到剪贴板" color:[DAITheme emeraldAccent] progress:1.0 showProgress:NO];
        DAIMSSuccessHaptic();
    } else {
        [self setStatus:@"当前作品没有可复制的文案" color:[DAITheme secondaryText] progress:0 showProgress:NO];
    }
}

- (void)copyCleanLinkTapped {
    if (self.media.awemeID.length > 0) {
        NSString *clean = [NSString stringWithFormat:@"https://www.douyin.com/video/%@", self.media.awemeID];
        [UIPasteboard generalPasteboard].string = clean;
        [self setStatus:[NSString stringWithFormat:@"✅ 已复制无追踪纯净链接：%@", clean] color:[DAITheme emeraldAccent] progress:1.0 showProgress:NO];
        DAIMSSuccessHaptic();
    } else {
        [self setStatus:@"未获取到作品 ID" color:[DAITheme secondaryText] progress:0 showProgress:NO];
    }
}

- (void)dismiss {
    [self.activeDownloadSession invalidateAndCancel];
    self.activeDownloadSession = nil;
    [self.activeExportSession cancelExport];
    self.activeExportSession = nil;
    if (self.pendingTempVideoPath.length > 0) {
        [[NSFileManager defaultManager] removeItemAtPath:self.pendingTempVideoPath error:nil];
        self.pendingTempVideoPath = nil;
    }
    if (self.shareableFallbackPath.length > 0) {
        [[NSFileManager defaultManager] removeItemAtPath:self.shareableFallbackPath error:nil];
        self.shareableFallbackPath = nil;
    }
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0;
        self.card.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

#pragma mark - Main Entry

@implementation DAIMediaSaver

+ (void)presentForCurrentVideo {
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    if (!win) return;

    DAIVideoContext *ctx = [DAIVideoExtractor extractMetadataOnlyContext];
    id aweme = ctx.rawAwemeModel;
    if (!aweme) {
        aweme = [DAIVideoMetaLabel lastRenderedAwemeModel];
        if (aweme) {
            [DAIVideoExtractor populateContext:ctx fromAwemeModel:aweme];
        }
    }

    DAIParsedMediaInfo *info = [[DAIParsedMediaInfo alloc] init];
    info.awemeID = ctx.awemeID.length > 0 ? ctx.awemeID : DAIMSStr(DAIMSKVC(aweme, @"itemID") ?: DAIMSKVC(aweme, @"awemeID"));
    info.authorName = ctx.authorName ?: @"";
    info.captionText = ctx.descText ?: @"";
    info.durationSeconds = ctx.durationSeconds;

    id author = DAIMSKVC(aweme, @"author") ?: DAIMSKVC(aweme, @"authorInfo");
    if (author) {
        if (info.authorName.length == 0) info.authorName = DAIMSStr(DAIMSKVC(author, @"nickname"));
        for (NSString *avKey in @[@"avatarLarger", @"avatar300x300", @"avatarMedium", @"avatar168x168", @"avatarThumb", @"avatarURL"]) {
            NSString *u = DAIMSExtractURL(DAIMSKVC(author, avKey));
            if (u.length > 0) { info.avatarURL = u; break; }
        }
    }

    // Collect ALL unique watermark-free candidate URLs + Multi-Quality options (H.264 MP4 first for 100% iOS Photos compatibility!)
    NSMutableArray<NSString *> *videoURLs = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *qualityOpts = [NSMutableArray array];
    id videoObj = DAIMSKVC(aweme, @"video");
    if (videoObj) {
        // 1. Direct H.264 watermark-free play URLs (highest iOS Photos compatibility!)
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"h264URL"), videoURLs, YES);

        // 2. Non-ByteVC1 (H.264) bitRate models sorted highest bitrate first
        id bitRates = DAIMSKVC(videoObj, @"bitRate") ?: DAIMSKVC(videoObj, @"bitRateModels");
        NSMutableArray *h264BRs = [NSMutableArray array];
        NSMutableArray *otherBRs = [NSMutableArray array];
        if ([bitRates isKindOfClass:[NSArray class]]) {
            for (id br in (NSArray *)bitRates) {
                BOOL isVC1 = DAIMSBool(DAIMSKVC(br, @"isByteVC1")) || DAIMSBool(DAIMSKVC(br, @"isH265"));
                if (isVC1) [otherBRs addObject:br];
                else [h264BRs addObject:br];
            }
            NSComparator brSort = ^NSComparisonResult(id a, id b) {
                long long ba = DAIMSLongLong(DAIMSKVC(a, @"bitRate") ?: DAIMSKVC(a, @"bitrate"));
                long long bb = DAIMSLongLong(DAIMSKVC(b, @"bitRate") ?: DAIMSKVC(b, @"bitrate"));
                if (ba > bb) return NSOrderedAscending;
                if (ba < bb) return NSOrderedDescending;
                return NSOrderedSame;
            };
            [h264BRs sortUsingComparator:brSort];
            [otherBRs sortUsingComparator:brSort];
            NSArray *allSorted = [h264BRs arrayByAddingObjectsFromArray:otherBRs];
            for (id br in allSorted) {
                NSMutableArray<NSString *> *brUrls = [NSMutableArray array];
                DAIMSAppendURLsFromObj(DAIMSKVC(br, @"playAddr") ?: DAIMSKVC(br, @"playURL"), brUrls, YES);
                if (brUrls.count > 0) {
                    BOOL isVC1 = DAIMSBool(DAIMSKVC(br, @"isByteVC1")) || DAIMSBool(DAIMSKVC(br, @"isH265"));
                    long long bps = DAIMSLongLong(DAIMSKVC(br, @"bitRate") ?: DAIMSKVC(br, @"bitrate"));
                    NSString *gear = DAIMSStr(DAIMSKVC(br, @"gearName"));
                    NSString *mbps = bps > 0 ? [NSString stringWithFormat:@"%.1f Mbps", (double)bps / 1000000.0] : @"标清/高清";
                    NSString *label = [NSString stringWithFormat:@"%@ · %@ · %@", gear.length > 0 ? gear : @"清晰度档位", mbps, isVC1 ? @"HEVC" : @"H.264"];
                    [qualityOpts addObject:@{@"label": label, @"urls": brUrls}];
                }
            }
            for (id br in h264BRs) {
                DAIMSAppendURLsFromObj(DAIMSKVC(br, @"playAddr") ?: DAIMSKVC(br, @"playURL"), videoURLs, YES);
            }
        }

        // 3. Standard playURL / playAddr (watermark-free)
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"playURL"), videoURLs, YES);
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"playAddr"), videoURLs, YES);

        // 4. HEVC / ByteVC1 fallback bitRate models
        for (id br in otherBRs) {
            DAIMSAppendURLsFromObj(DAIMSKVC(br, @"playAddr") ?: DAIMSKVC(br, @"playURL"), videoURLs, YES);
        }

        // 5. downloadURL / downloadAddr (auto-normalized /playwm/ -> /play/)
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"downloadURL"), videoURLs, YES);
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"downloadAddr"), videoURLs, YES);
    }

    id clip = DAIMSKVC(aweme, @"clipVideo");
    if (clip) {
        DAIMSAppendURLsFromObj(DAIMSKVC(clip, @"h264URL"), videoURLs, YES);
        DAIMSAppendURLsFromObj(DAIMSKVC(clip, @"playURL"), videoURLs, YES);
    }
    if (ctx.videoURLString.length > 0) {
        DAIMSAppendURLsFromObj(ctx.videoURLString, videoURLs, YES);
    }

    info.videoURLs = videoURLs;
    info.videoURL = videoURLs.firstObject ?: @"";
    info.qualityOptions = qualityOpts;

    // Album images + LivePhoto paired video streams
    id rawImgs = DAIMSKVC(aweme, @"albumImages") ?: DAIMSKVC(aweme, @"images");
    NSMutableArray<NSArray<NSString *> *> *imgLists = [NSMutableArray array];
    NSMutableArray<NSArray<NSString *> *> *liveVidLists = [NSMutableArray array];
    NSMutableArray<NSString *> *flatFirsts = [NSMutableArray array];
    if ([rawImgs isKindOfClass:[NSArray class]]) {
        for (id imgItem in (NSArray *)rawImgs) {
            NSMutableArray<NSString *> *cands = [NSMutableArray array];
            DAIMSAppendURLsFromObj(DAIMSKVC(imgItem, @"downloadURLList"), cands, NO);
            DAIMSAppendURLsFromObj(DAIMSKVC(imgItem, @"originURLList"), cands, NO);
            DAIMSAppendURLsFromObj(DAIMSKVC(imgItem, @"URLList"), cands, NO);
            DAIMSAppendURLsFromObj(DAIMSKVC(imgItem, @"urlList"), cands, NO);
            DAIMSAppendURLsFromObj(imgItem, cands, NO);
            if (cands.count > 0 && ![flatFirsts containsObject:cands.firstObject]) {
                [imgLists addObject:cands];
                [flatFirsts addObject:cands.firstObject];

                NSMutableArray<NSString *> *lvCands = [NSMutableArray array];
                id lvObj = DAIMSKVC(imgItem, @"video") ?: DAIMSKVC(imgItem, @"livePhotoVideo") ?: DAIMSKVC(imgItem, @"clipVideo");
                if (lvObj) {
                    DAIMSAppendURLsFromObj(DAIMSKVC(lvObj, @"h264URL"), lvCands, YES);
                    DAIMSAppendURLsFromObj(DAIMSKVC(lvObj, @"playURL"), lvCands, YES);
                    DAIMSAppendURLsFromObj(DAIMSKVC(lvObj, @"playAddr"), lvCands, YES);
                    DAIMSAppendURLsFromObj(DAIMSKVC(lvObj, @"downloadURL"), lvCands, YES);
                }
                [liveVidLists addObject:lvCands];
            }
        }
    }
    // 兼容抖音 41.x 新版单张实况照片（参考 huami1314/DYYY: video + animatedImageVideoInfo）
    if (flatFirsts.count == 0 && videoObj && DAIMSKVC(aweme, @"animatedImageVideoInfo") != nil) {
        NSMutableArray<NSString *> *coverCands = [NSMutableArray array];
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"originCover"), coverCands, NO);
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"coverURL"), coverCands, NO);
        DAIMSAppendURLsFromObj(DAIMSKVC(videoObj, @"cover"), coverCands, NO);
        if (coverCands.count > 0 && videoURLs.count > 0) {
            [imgLists addObject:coverCands];
            [flatFirsts addObject:coverCands.firstObject];
            [liveVidLists addObject:videoURLs];
        }
    }
    info.albumImageCandidateLists = imgLists;
    info.albumLiveVideoCandidateLists = liveVidLists;
    info.albumImageURLs = flatFirsts;

    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"媒体保存面板打开（命中作品=%@, 视频线路=%lu, 画质档位=%lu, 图集=%lu）",
                                   aweme ? @"YES" : @"NO",
                                   (unsigned long)videoURLs.count,
                                   (unsigned long)qualityOpts.count,
                                   (unsigned long)flatFirsts.count]];

    id music = DAIMSKVC(aweme, @"music");
    if (music) {
        info.musicTitle = DAIMSStr(DAIMSKVC(music, @"musicName") ?: DAIMSKVC(music, @"title"));
        info.musicURL = DAIMSExtractURL(DAIMSKVC(music, @"playURL") ?: DAIMSKVC(music, @"playUrl"));
    }

    [DAIMediaSaverCardView showInWindow:win media:info];
}

#pragma mark - Native Douyin "Save to Album" Interception (Watermark-Free Direct Save)

static BOOL DAIMSShouldInterceptNativeSave(void) {
    if (![DAIConfig shared].directSaveNoWatermarkEnabled) return NO;
    if (![DAIAuthorGate isUnlocked]) return NO;
    return YES;
}

static void DAIMSTriggerInterceptedNoWatermarkSave(NSString *sourceTag) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - gDAILastNativeInterceptTime < 1.0) return;
    gDAILastNativeInterceptTime = now;
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"原生保存按钮已拦截转无水印：%@", sourceTag]];
    dispatch_async(dispatch_get_main_queue(), ^{
        [DAIMediaSaver presentForCurrentVideo];
    });
}

static void DAIMS_Hook_NativeSaveVoid0(id self, SEL _cmd) {
    if (DAIMSShouldInterceptNativeSave()) {
        DAIMSTriggerInterceptedNoWatermarkSave([NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)]);
        return;
    }
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void DAIMS_Hook_NativeSaveVoid1(id self, SEL _cmd, id a1) {
    if (DAIMSShouldInterceptNativeSave()) {
        DAIMSTriggerInterceptedNoWatermarkSave([NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)]);
        return;
    }
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, a1);
}

static void DAIMS_Hook_NativeSaveVoid2(id self, SEL _cmd, id a1, id a2) {
    if (DAIMSShouldInterceptNativeSave()) {
        DAIMSTriggerInterceptedNoWatermarkSave([NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)]);
        return;
    }
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, a1, a2);
}

static void DAIMSLogHookResult(NSString *clsName, NSString *selName, BOOL ok) {
    if (!gDAINativeSaveLogs) gDAINativeSaveLogs = [NSMutableArray array];
    [gDAINativeSaveLogs addObject:[NSString stringWithFormat:@"%@ [原生无水印] %@.%@", ok ? @"✅" : @"⚪", clsName, selName]];
}

+ (void)installNativeSaveHooks {
    if (gDAINativeSaveHooksInstalled) return;
    gDAINativeSaveHooksInstalled = YES;
    gDAINativeSaveLogs = [NSMutableArray array];

    NSInteger hitCount = 0;
    NSArray<NSDictionary *> *targets = @[
        @{@"cls": @"AWEShareDownloadChannel",          @"sel": @"shareWithContext:completion:", @"args": @"@@"},
        @{@"cls": @"AWEShareDownloadChannel",          @"sel": @"share",                        @"args": @""},
        @{@"cls": @"AWEDownloadShareChannel",          @"sel": @"shareWithContext:completion:", @"args": @"@@"},
        @{@"cls": @"AWEDownloadShareChannel",          @"sel": @"share",                        @"args": @""},
        @{@"cls": @"AWELongPressPanelDownloadViewModel", @"sel": @"action",                     @"args": @""},
        @{@"cls": @"AWELongPressPanelDownloadViewModel", @"sel": @"didClick",                   @"args": @""},
        @{@"cls": @"AWELongPressPanelSaveViewModel",   @"sel": @"action",                       @"args": @""},
        @{@"cls": @"AWEAwemeDownloadManager",          @"sel": @"downloadWithOptions:resultBlock:", @"args": @"@@"},
        @{@"cls": @"AWEMediaDownloadManager",          @"sel": @"downloadWithOptions:resultBlock:", @"args": @"@@"},
        @{@"cls": @"AWEVideoDownloadManager",          @"sel": @"startDownload:",               @"args": @"@"}
    ];

    for (NSDictionary *t in targets) {
        NSString *cn = t[@"cls"];
        NSString *sn = t[@"sel"];
        NSString *ac = t[@"args"];
        Class cls = NSClassFromString(cn);
        if (!cls) {
            DAIMSLogHookResult(cn, sn, NO);
            continue;
        }
        IMP repl = (ac.length == 0) ? (IMP)DAIMS_Hook_NativeSaveVoid0
                 : (ac.length == 1) ? (IMP)DAIMS_Hook_NativeSaveVoid1
                                    : (IMP)DAIMS_Hook_NativeSaveVoid2;
        BOOL ok = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(sn), NO, 'v', ac.UTF8String, repl) != NULL);
        if (ok) hitCount++;
        DAIMSLogHookResult(cn, sn, ok);
    }

    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"原生保存按钮无水印拦截挂载完成（命中 %ld / %lu 项）",
                                   (long)hitCount, (unsigned long)targets.count]];
}

+ (NSString *)nativeSaveDiagnosticReport {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 原生保存无水印拦截自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendFormat:@"开关状态：%@\n", [DAIConfig shared].directSaveNoWatermarkEnabled ? @"已开启" : @"未开启"];
    for (NSString *line in gDAINativeSaveLogs) {
        [out appendFormat:@"%@\n", line];
    }
    return out;
}

@end
