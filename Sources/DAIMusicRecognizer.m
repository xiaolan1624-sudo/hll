#import "DAIMusicRecognizer.h"
#import "DAIConfig.h"
#import "DAIVideoExtractor.h"
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

@interface DAIMusicResult : NSObject
@property (nonatomic, copy) NSString *songTitle;
@property (nonatomic, copy) NSString *artistName;
@property (nonatomic, copy, nullable) NSString *albumName;
@property (nonatomic, copy, nullable) NSString *artworkURLString;
@property (nonatomic, copy, nullable) NSString *appleMusicURLString;
@property (nonatomic, copy) NSString *sourceBadge;
@end

@implementation DAIMusicResult
@end

#pragma mark - Lightweight Floating Music Result Card

@interface DAIMusicCardView : UIView
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIStackView *actionsStack;
@property (nonatomic, strong, nullable) DAIMusicResult *result;
@property (nonatomic, copy, nullable) void (^onForceFingerprint)(void);
@end

@implementation DAIMusicCardView

+ (instancetype)showInWindow:(UIWindow *)window {
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[DAIMusicCardView class]]) {
            [(DAIMusicCardView *)sub dismiss];
        }
    }
    DAIMusicCardView *v = [[DAIMusicCardView alloc] initWithFrame:window.bounds];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:v];
    [window bringSubviewToFront:v];
    v.alpha = 0;
    v.card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0.6 options:0 animations:^{
        v.alpha = 1;
        v.card.transform = CGAffineTransformIdentity;
    } completion:nil];
    return v;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.42];
        UIView *bg = [[UIView alloc] initWithFrame:frame];
        bg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [bg addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)]];
        [self addSubview:bg];

        UIView *card = [[UIView alloc] init];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        card.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.15 alpha:0.94];
        card.layer.cornerRadius = 22.0;
        card.layer.borderWidth = 1.0;
        card.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
        card.clipsToBounds = YES;
        self.card = card;
        [self addSubview:card];

        self.coverView = [[UIImageView alloc] init];
        self.coverView.translatesAutoresizingMaskIntoConstraints = NO;
        self.coverView.contentMode = UIViewContentModeScaleAspectFill;
        self.coverView.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.08];
        self.coverView.layer.cornerRadius = 14.0;
        self.coverView.clipsToBounds = YES;
        if (@available(iOS 13.0, *)) {
            self.coverView.image = [UIImage systemImageNamed:@"music.note"];
            self.coverView.tintColor = [UIColor colorWithRed:0.45 green:0.84 blue:0.98 alpha:1.0];
        }
        [card addSubview:self.coverView];

        self.badgeLabel = [[UILabel alloc] init];
        self.badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.badgeLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        self.badgeLabel.textColor = [UIColor colorWithRed:0.42 green:0.90 blue:0.74 alpha:1.0];
        [card addSubview:self.badgeLabel];

        self.titleLabel = [[UILabel alloc] init];
        self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.titleLabel.font = [UIFont boldSystemFontOfSize:17.0];
        self.titleLabel.textColor = [UIColor whiteColor];
        self.titleLabel.numberOfLines = 2;
        [card addSubview:self.titleLabel];

        self.artistLabel = [[UILabel alloc] init];
        self.artistLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.artistLabel.font = [UIFont systemFontOfSize:13.5];
        self.artistLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        self.artistLabel.numberOfLines = 2;
        [card addSubview:self.artistLabel];

        UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
        [closeBtn setTitleColor:[UIColor colorWithWhite:0.78 alpha:1.0] forState:UIControlStateNormal];
        closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        [closeBtn addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:closeBtn];

        self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
        self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
        self.spinner.color = [UIColor whiteColor];
        self.spinner.hidesWhenStopped = YES;
        [card addSubview:self.spinner];

        self.statusLabel = [[UILabel alloc] init];
        self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.statusLabel.font = [UIFont systemFontOfSize:13.5];
        self.statusLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
        self.statusLabel.textAlignment = NSTextAlignmentCenter;
        self.statusLabel.numberOfLines = 0;
        [card addSubview:self.statusLabel];

        self.actionsStack = [[UIStackView alloc] init];
        self.actionsStack.translatesAutoresizingMaskIntoConstraints = NO;
        self.actionsStack.axis = UILayoutConstraintAxisVertical;
        self.actionsStack.spacing = 9.0;
        self.actionsStack.hidden = YES;
        [card addSubview:self.actionsStack];

        [NSLayoutConstraint activateConstraints:@[
            [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [card.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.86],
            [card.widthAnchor constraintLessThanOrEqualToConstant:350.0],

            [closeBtn.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
            [closeBtn.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
            [closeBtn.widthAnchor constraintEqualToConstant:30],
            [closeBtn.heightAnchor constraintEqualToConstant:30],

            [self.coverView.topAnchor constraintEqualToAnchor:card.topAnchor constant:20],
            [self.coverView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
            [self.coverView.widthAnchor constraintEqualToConstant:68],
            [self.coverView.heightAnchor constraintEqualToConstant:68],

            [self.badgeLabel.topAnchor constraintEqualToAnchor:self.coverView.topAnchor],
            [self.badgeLabel.leadingAnchor constraintEqualToAnchor:self.coverView.trailingAnchor constant:12],
            [self.badgeLabel.trailingAnchor constraintEqualToAnchor:closeBtn.leadingAnchor constant:-6],

            [self.titleLabel.topAnchor constraintEqualToAnchor:self.badgeLabel.bottomAnchor constant:4],
            [self.titleLabel.leadingAnchor constraintEqualToAnchor:self.badgeLabel.leadingAnchor],
            [self.titleLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],

            [self.artistLabel.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:4],
            [self.artistLabel.leadingAnchor constraintEqualToAnchor:self.badgeLabel.leadingAnchor],
            [self.artistLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],

            [self.spinner.topAnchor constraintEqualToAnchor:self.coverView.bottomAnchor constant:22],
            [self.spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],

            [self.statusLabel.topAnchor constraintEqualToAnchor:self.spinner.bottomAnchor constant:10],
            [self.statusLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
            [self.statusLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],

            [self.actionsStack.topAnchor constraintEqualToAnchor:self.coverView.bottomAnchor constant:18],
            [self.actionsStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
            [self.actionsStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
            [self.actionsStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-18]
        ]];
    }
    return self;
}

- (void)showLoading:(NSString *)status {
    self.badgeLabel.text = [NSString stringWithFormat:@"🎵 %@一键识曲", [DAIConfig pluginDisplayName]];
    self.titleLabel.text = @"正在识别背景音乐…";
    self.artistLabel.text = @"支持原声指纹识别";
    self.statusLabel.hidden = NO;
    self.statusLabel.text = status;
    self.actionsStack.hidden = YES;
    [self.spinner startAnimating];
    [self rebuildFailureActionHeightPlaceholder];
}

- (void)rebuildFailureActionHeightPlaceholder {
    for (UIView *v in self.actionsStack.arrangedSubviews) {
        [self.actionsStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    UIView *spacer = [[UIView alloc] init];
    [spacer.heightAnchor constraintEqualToConstant:72].active = YES;
    [self.actionsStack addArrangedSubview:spacer];
}

- (void)showError:(NSString *)message {
    [self.spinner stopAnimating];
    self.badgeLabel.text = @"🎵 识曲未命中";
    self.titleLabel.text = @"未能识别该原声歌曲";
    self.artistLabel.text = @"";
    self.statusLabel.hidden = NO;
    self.statusLabel.text = message;
    self.actionsStack.hidden = YES;
}

- (UIButton *)styledButtonTitle:(NSString *)title color:(UIColor *)bg action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:13.5];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 11.0;
    [b.heightAnchor constraintEqualToConstant:38.0].active = YES;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)showResult:(DAIMusicResult *)res allowForceFingerprint:(BOOL)allowForce {
    self.result = res;
    [self.spinner stopAnimating];
    self.statusLabel.hidden = YES;
    self.actionsStack.hidden = NO;

    self.badgeLabel.text = res.sourceBadge ?: @"🎵 识别成功";
    self.titleLabel.text = res.songTitle ?: @"未知歌曲";
    NSString *sub = res.artistName.length > 0 ? res.artistName : @"未知歌手";
    if (res.albumName.length > 0) sub = [NSString stringWithFormat:@"%@ · %@", sub, res.albumName];
    self.artistLabel.text = sub;

    if (res.artworkURLString.length > 0) {
        NSURL *u = [NSURL URLWithString:res.artworkURLString];
        if (u) {
            NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
            cfg.protocolClasses = @[];
            NSURLSession *s = [NSURLSession sessionWithConfiguration:cfg];
            [[s dataTaskWithURL:u completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable r, NSError * _Nullable e) {
                UIImage *img = data ? [UIImage imageWithData:data] : nil;
                if (img) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        self.coverView.image = img;
                    });
                }
                [s finishTasksAndInvalidate];
            }] resume];
        }
    }

    for (UIView *v in self.actionsStack.arrangedSubviews) {
        [self.actionsStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }

    UIButton *copyBtn = [self styledButtonTitle:@"一键复制歌名与歌手" color:[UIColor colorWithRed:0.29 green:0.49 blue:0.44 alpha:1.0] action:@selector(copySongTapped:)];
    [self.actionsStack addArrangedSubview:copyBtn];

    UIStackView *platforms = [[UIStackView alloc] init];
    platforms.axis = UILayoutConstraintAxisHorizontal;
    platforms.distribution = UIStackViewDistributionFillEqually;
    platforms.spacing = 8.0;

    [platforms addArrangedSubview:[self styledButtonTitle:@"网易云" color:[UIColor colorWithRed:0.84 green:0.18 blue:0.18 alpha:1.0] action:@selector(openNetease)]];
    [platforms addArrangedSubview:[self styledButtonTitle:@"QQ 音乐" color:[UIColor colorWithRed:0.14 green:0.70 blue:0.42 alpha:1.0] action:@selector(openQQMusic)]];
    [platforms addArrangedSubview:[self styledButtonTitle:@"Apple" color:[UIColor colorWithRed:0.96 green:0.26 blue:0.42 alpha:1.0] action:@selector(openAppleMusic)]];
    [self.actionsStack addArrangedSubview:platforms];

    if (allowForce && self.onForceFingerprint) {
        UIButton *fpBtn = [self styledButtonTitle:@"用 Shazam 指纹重新听歌识曲" color:[[UIColor whiteColor] colorWithAlphaComponent:0.12] action:@selector(forceFpTapped)];
        [self.actionsStack addArrangedSubview:fpBtn];
    }
}

- (NSString *)searchKeywordEncoded {
    NSString *kw = self.result.artistName.length > 0
        ? [NSString stringWithFormat:@"%@ %@", self.result.songTitle ?: @"", self.result.artistName]
        : (self.result.songTitle ?: @"");
    return [kw stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: @"";
}

- (void)openScheme:(NSString *)schemeURL fallbackWeb:(NSString *)webURL {
    NSURL *u1 = [NSURL URLWithString:schemeURL];
    NSURL *u2 = [NSURL URLWithString:webURL];
    if (u1) {
        [[UIApplication sharedApplication] openURL:u1 options:@{} completionHandler:^(BOOL success) {
            if (!success && u2) {
                [[UIApplication sharedApplication] openURL:u2 options:@{} completionHandler:nil];
            }
        }];
    } else if (u2) {
        [[UIApplication sharedApplication] openURL:u2 options:@{} completionHandler:nil];
    }
}

- (void)openNetease {
    NSString *q = [self searchKeywordEncoded];
    [self openScheme:[NSString stringWithFormat:@"orpheus://search?keyword=%@", q]
         fallbackWeb:[NSString stringWithFormat:@"https://music.163.com/#/search/m/?s=%@", q]];
}

- (void)openQQMusic {
    NSString *q = [self searchKeywordEncoded];
    NSString *web = [NSString stringWithFormat:@"https://y.qq.com/n/ryqq/search?w=%@", q];
    NSString *encWeb = [web stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: @"";
    [self openScheme:[NSString stringWithFormat:@"qqmusic://qq.com/ui/openUrl?p=%@", encWeb]
         fallbackWeb:web];
}

- (void)openAppleMusic {
    if (self.result.appleMusicURLString.length > 0) {
        [self openScheme:self.result.appleMusicURLString fallbackWeb:self.result.appleMusicURLString];
        return;
    }
    NSString *q = [self searchKeywordEncoded];
    [self openScheme:[NSString stringWithFormat:@"music://music.apple.com/search?term=%@", q]
         fallbackWeb:[NSString stringWithFormat:@"https://music.apple.com/cn/search?term=%@", q]];
}

- (void)copySongTapped:(UIButton *)sender {
    NSString *text = self.result.artistName.length > 0
        ? [NSString stringWithFormat:@"%@ - %@", self.result.songTitle ?: @"", self.result.artistName]
        : (self.result.songTitle ?: @"");
    [UIPasteboard generalPasteboard].string = text;
    [sender setTitle:@"✓ 已复制歌名" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [sender setTitle:@"一键复制歌名与歌手" forState:UIControlStateNormal];
    });
}

- (void)forceFpTapped {
    if (self.onForceFingerprint) self.onForceFingerprint();
}

- (void)dismiss {
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0;
        self.card.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

#pragma mark - ShazamKit Runtime Delegate Bridge

@interface DAIShazamBridge : NSObject
@property (nonatomic, strong, nullable) id activeSession;
@property (nonatomic, copy, nullable) void (^onMatch)(DAIMusicResult * _Nullable res, NSString * _Nullable errMsg);
@property (nonatomic, assign) BOOL finished;
@end

@implementation DAIShazamBridge

- (void)session:(id)session didFindMatch:(id)match {
    NSArray *items = nil;
    @try { items = [match valueForKey:@"mediaItems"]; } @catch (NSException *e) {}
    id first = ([items isKindOfClass:[NSArray class]]) ? items.firstObject : nil;
    if (!first) {
        [self finishWithResult:nil error:@"Shazam 未匹配到曲库结果"];
        return;
    }
    DAIMusicResult *res = [[DAIMusicResult alloc] init];
    @try { res.songTitle = [first valueForKey:@"title"]; } @catch (NSException *e) {}
    @try { res.artistName = [first valueForKey:@"artist"]; } @catch (NSException *e) {}
    @try {
        NSURL *art = [first valueForKey:@"artworkURL"];
        if ([art isKindOfClass:[NSURL class]]) res.artworkURLString = art.absoluteString;
    } @catch (NSException *e) {}
    @try {
        NSURL *am = [first valueForKey:@"appleMusicURL"];
        if ([am isKindOfClass:[NSURL class]]) res.appleMusicURLString = am.absoluteString;
    } @catch (NSException *e) {}
    res.sourceBadge = @"🎵 ShazamKit 系统指纹识别";
    [self finishWithResult:res error:nil];
}

- (void)session:(id)session didNotFindMatchForSignature:(id)signature error:(NSError *)error {
    NSString *msg = error ? [NSString stringWithFormat:@"Shazam 识别失败：%@", error.localizedDescription] : @"未在曲库中匹配到该歌曲";
    [self finishWithResult:nil error:msg];
}

- (void)finishWithResult:(nullable DAIMusicResult *)res error:(nullable NSString *)err {
    if (self.finished) return;
    self.finished = YES;
    void (^cb)(DAIMusicResult *, NSString *) = self.onMatch;
    self.onMatch = nil;
    self.activeSession = nil;
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(res, err);
        });
    }
}

@end

#pragma mark - Main Recognizer Controller

@implementation DAIMusicRecognizer

static DAIShazamBridge *gActiveShazamBridge = nil;

static id DAIMusicKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAIMusicStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static NSString *DAIMusicExtractURL(id urlModel) {
    if (!urlModel) return nil;
    if ([urlModel isKindOfClass:[NSString class]]) return [(NSString *)urlModel hasPrefix:@"http"] ? urlModel : nil;
    if ([urlModel isKindOfClass:[NSDictionary class]]) {
        NSArray *list = urlModel[@"url_list"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in list) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) return item;
            }
        }
    }
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList", @"playerURLList"]) {
        id list = DAIMusicKVC(urlModel, k);
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return nil;
}

+ (BOOL)looksLikeOriginalSoundTitle:(NSString *)title {
    if (title.length == 0) return YES;
    NSString *low = title.lowercaseString;
    return ([title containsString:@"创作的原声"] ||
            [title containsString:@"原声"] ||
            [low containsString:@"original sound"] ||
            [title hasPrefix:@"@"]);
}

+ (NSString *)detectAudioExtensionFromData:(NSData *)data response:(NSURLResponse *)resp urlString:(NSString *)urlStr {
    if (data.length >= 12) {
        const uint8_t *b = (const uint8_t *)data.bytes;
        // ID3 tag or MPEG sync frame -> MP3
        if ((b[0] == 'I' && b[1] == 'D' && b[2] == '3') || (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0)) {
            return @"mp3";
        }
        // ISO BMFF (ftyp) -> m4a or mp4
        if (b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p') {
            NSString *brand = [[NSString alloc] initWithBytes:b + 8 length:4 encoding:NSASCIIStringEncoding];
            if ([brand containsString:@"M4A"] || [brand containsString:@"m4a"]) return @"m4a";
            return @"mp4";
        }
        if (b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F') return @"wav";
        if (b[0] == 'O' && b[1] == 'g' && b[2] == 'g' && b[3] == 'S') return @"ogg";
    }
    NSString *mime = resp.MIMEType.lowercaseString ?: @"";
    if ([mime containsString:@"mpeg"] || [mime containsString:@"mp3"]) return @"mp3";
    if ([mime containsString:@"mp4"] || [mime containsString:@"m4a"] || [mime containsString:@"aac"]) return @"m4a";
    if ([urlStr.lowercaseString containsString:@".mp3"]) return @"mp3";
    if ([urlStr.lowercaseString containsString:@".m4a"]) return @"m4a";
    return @"mp4";
}

+ (void)recognizeCurrentVideoMusic {
    UIWindow *win = [DAIVideoExtractor activeKeyWindow];
    if (!win) return;

    DAIVideoContext *ctx = [DAIVideoExtractor extractMetadataOnlyContext];
    DAIMusicCardView *card = [DAIMusicCardView showInWindow:win];

    id aweme = ctx.rawAwemeModel;
    id music = DAIMusicKVC(aweme, @"music");
    NSString *mTitle = DAIMusicStr(DAIMusicKVC(music, @"musicName") ?: DAIMusicKVC(music, @"title"));
    NSString *mAuthor = DAIMusicStr(DAIMusicKVC(music, @"authorName") ?: DAIMusicKVC(music, @"author"));
    NSString *mAlbum = DAIMusicStr(DAIMusicKVC(music, @"album"));
    NSString *mCover = DAIMusicExtractURL(DAIMusicKVC(music, @"coverLarge") ?: DAIMusicKVC(music, @"coverMedium") ?: DAIMusicKVC(music, @"coverThumb"));

    // Deep inspect Douyin's hidden matched PGC/Song info (often present even on "创作的原声"!)
    NSString *matchedTitle = @"";
    NSString *matchedAuthor = @"";
    id matchedPGC = DAIMusicKVC(music, @"matchedPGCSoundInfo");
    if (matchedPGC) {
        matchedTitle = DAIMusicStr(DAIMusicKVC(matchedPGC, @"title") ?: DAIMusicKVC(matchedPGC, @"mixedTitle"));
        matchedAuthor = DAIMusicStr(DAIMusicKVC(matchedPGC, @"author") ?: DAIMusicKVC(matchedPGC, @"mixedAuthor"));
    }
    if (matchedTitle.length == 0) {
        id matchedSong = DAIMusicKVC(music, @"matchedSong") ?: DAIMusicKVC(music, @"song");
        if (matchedSong) {
            matchedTitle = DAIMusicStr(DAIMusicKVC(matchedSong, @"title"));
            matchedAuthor = DAIMusicStr(DAIMusicKVC(matchedSong, @"author") ?: DAIMusicKVC(matchedSong, @"authorName"));
        }
    }

    // Build ordered candidate stream URLs (pure audio stream first, then video streams)
    NSMutableArray<NSString *> *candidateURLs = [NSMutableArray array];
    void (^addURL)(NSString *) = ^(NSString *u) {
        if (u.length > 0 && ![candidateURLs containsObject:u]) [candidateURLs addObject:u];
    };
    addURL(DAIMusicExtractURL(DAIMusicKVC(music, @"playURL")));
    addURL(DAIMusicExtractURL(DAIMusicKVC(music, @"playUrl")));
    id videoObj = DAIMusicKVC(aweme, @"video");
    addURL(DAIMusicExtractURL(DAIMusicKVC(videoObj, @"playURL")));
    addURL(DAIMusicExtractURL(DAIMusicKVC(videoObj, @"h264URL")));
    addURL(DAIMusicExtractURL(DAIMusicKVC(videoObj, @"downloadURL")));
    id clipVideo = DAIMusicKVC(aweme, @"clipVideo");
    addURL(DAIMusicExtractURL(DAIMusicKVC(clipVideo, @"playURL")));
    addURL(ctx.videoURLString);

    __weak typeof(card) weakCard = card;
    void (^runFingerprint)(void) = ^{
        if (candidateURLs.count == 0) {
            [weakCard showError:@"未能从当前视频提取到音视频流，请确认正在视频播放页。"];
            return;
        }
        [weakCard showLoading:@"正在下载前 12 秒音轨片段…"];
        [self downloadAndFingerprintCandidates:candidateURLs index:0 fallbackCover:mCover card:weakCard];
    };
    card.onForceFingerprint = runFingerprint;

    // 1. Direct standard copyrighted song title
    if (mTitle.length > 0 && ![self looksLikeOriginalSoundTitle:mTitle]) {
        DAIMusicResult *res = [[DAIMusicResult alloc] init];
        res.songTitle = mTitle;
        res.artistName = mAuthor;
        res.albumName = mAlbum;
        res.artworkURLString = mCover;
        res.sourceBadge = @"🎵 视频正版音乐信息";
        [card showResult:res allowForceFingerprint:(candidateURLs.count > 0)];
        return;
    }

    // 2. Hidden Douyin matched PGC song inside "创作的原声"
    if (matchedTitle.length > 0 && ![self looksLikeOriginalSoundTitle:matchedTitle]) {
        DAIMusicResult *res = [[DAIMusicResult alloc] init];
        res.songTitle = matchedTitle;
        res.artistName = matchedAuthor.length > 0 ? matchedAuthor : mAuthor;
        res.albumName = mAlbum;
        res.artworkURLString = mCover;
        res.sourceBadge = @"🎵 抖音原声曲库直出（可点下方重识）";
        [card showResult:res allowForceFingerprint:(candidateURLs.count > 0)];
        return;
    }

    // 3. Otherwise -> Acoustic Fingerprint Recognition!
    runFingerprint();
}

+ (void)downloadAndFingerprintCandidates:(NSArray<NSString *> *)urls
                                   index:(NSInteger)idx
                           fallbackCover:(nullable NSString *)fallbackCover
                                    card:(DAIMusicCardView *)card {
    if (idx >= (NSInteger)urls.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [card showError:@"音轨下载或解码失败，请稍后重试或切换其他视频。"];
        });
        return;
    }

    NSString *urlStr = urls[idx];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        [self downloadAndFingerprintCandidates:urls index:idx + 1 fallbackCover:fallbackCover card:card];
        return;
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = 18.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15" forHTTPHeaderField:@"User-Agent"];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [sess finishTasksAndInvalidate];
        if (error || data.length < 4096) {
            [self downloadAndFingerprintCandidates:urls index:idx + 1 fallbackCover:fallbackCover card:card];
            return;
        }

        NSString *ext = [self detectAudioExtensionFromData:data response:response urlString:urlStr];
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_music_%u.%@", arc4random(), ext]];
        [data writeToFile:tmpPath atomically:YES];
        NSURL *fileURL = [NSURL fileURLWithPath:tmpPath];

        dispatch_async(dispatch_get_main_queue(), ^{
            [card showLoading:@"正在提取音频指纹并联网匹配曲库…"];
        });

        [self recognizeFileMultiEngine:fileURL startOffsetSec:0.0 allowSecondWindow:YES completion:^(DAIMusicResult * _Nullable res, NSString * _Nullable errMsg, BOOL decodeFailed) {
            if (res) {
                if (res.artworkURLString.length == 0) res.artworkURLString = fallbackCover;
                [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
                [card showResult:res allowForceFingerprint:NO];
                return;
            }
            if (decodeFailed && idx + 1 < (NSInteger)urls.count) {
                [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
                [self downloadAndFingerprintCandidates:urls index:idx + 1 fallbackCover:fallbackCover card:card];
                return;
            }

            // Final fallback: AudD if user configured a token
            NSString *auddToken = [DAIConfig shared].musicAuddToken;
            if (auddToken.length > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [card showLoading:@"正在尝试 AudD 第三方识曲兜底…"];
                });
                [self recognizeFileWithAudD:fileURL token:auddToken completion:^(DAIMusicResult * _Nullable auddRes, NSString * _Nullable auddErr) {
                    [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
                    if (auddRes) {
                        if (auddRes.artworkURLString.length == 0) auddRes.artworkURLString = fallbackCover;
                        [card showResult:auddRes allowForceFingerprint:NO];
                    } else {
                        [card showError:auddErr ?: errMsg ?: @"未识别到匹配歌曲（可能为纯人声口播、变速翻唱或极冷门曲目）"];
                    }
                }];
            } else {
                [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
                [card showError:errMsg ?: @"未在曲库中匹配到该歌曲（可能为纯人声口播、变速DJ或极冷门翻唱）"];
            }
        }];
    }] resume];
}

#pragma mark - Entitlement-Free Shazam Signature Generator + Discovery API + SHSession Fallback

+ (void)recognizeFileMultiEngine:(NSURL *)fileURL
                  startOffsetSec:(double)startSec
               allowSecondWindow:(BOOL)allowSecondWindow
                      completion:(void (^)(DAIMusicResult * _Nullable res, NSString * _Nullable err, BOOL decodeFailed))completion {
    NSOperatingSystemVersion ios15 = {15, 0, 0};
    if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:ios15]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, @"本地音频指纹识曲需要 iOS 15.0 及以上系统", NO);
        });
        return;
    }

    dlopen("/System/Library/Frameworks/ShazamKit.framework/ShazamKit", RTLD_LAZY);
    Class sigGenCls = NSClassFromString(@"SHSignatureGenerator");
    if (!sigGenCls) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, @"当前系统无法加载 ShazamKit 指纹模块", NO);
        });
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:fileURL options:nil];
        AVAssetTrack *audioTrack = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
        if (!audioTrack) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"该音视频流不含可解码音轨", YES); });
            return;
        }

        double totalDur = CMTimeGetSeconds(asset.duration);
        if (isnan(totalDur) || totalDur <= 0) totalDur = 15.0;
        double clipDur = MIN(12.0, MAX(3.0, totalDur - startSec));

        NSError *readerErr = nil;
        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&readerErr];
        if (!reader || readerErr) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"音轨解码器初始化失败", YES); });
            return;
        }

        reader.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(startSec, 44100), CMTimeMakeWithSeconds(clipDur, 44100));

        NSDictionary *outputSettings = @{
            @"AVFormatIDKey": @(kAudioFormatLinearPCM),
            @"AVSampleRateKey": @(44100.0),
            @"AVNumberOfChannelsKey": @(1),
            @"AVLinearPCMBitDepthKey": @(32),
            @"AVLinearPCMIsFloatKey": @(YES),
            @"AVLinearPCMIsNonInterleaved": @(YES)
        };
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:audioTrack outputSettings:outputSettings];
        output.alwaysCopiesSampleData = YES;
        if (![reader canAddOutput:output]) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"无法创建音频 PCM 输出", YES); });
            return;
        }
        [reader addOutput:output];
        if (![reader startReading]) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"音轨解码启动失败", YES); });
            return;
        }

        Class audioFmtCls = NSClassFromString(@"AVAudioFormat");
        Class pcmBufCls = NSClassFromString(@"AVAudioPCMBuffer");
        if (!audioFmtCls || !pcmBufCls) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"当前系统不支持原生音频指纹编码", YES); });
            return;
        }
        id pcmFormat = ((id (*)(id, SEL, double, uint32_t))objc_msgSend)([audioFmtCls alloc], NSSelectorFromString(@"initStandardFormatWithSampleRate:channels:"), 44100.0, 1);
        id generator = [[sigGenCls alloc] init];
        SEL appendSel = NSSelectorFromString(@"appendBuffer:atTime:error:");
        SEL initPcmSel = NSSelectorFromString(@"initWithPCMFormat:frameCapacity:");
        SEL floatDataSel = NSSelectorFromString(@"floatChannelData");
        SEL setFrameLenSel = NSSelectorFromString(@"setFrameLength:");

        NSUInteger totalFrames = 0;
        CMSampleBufferRef sampleBuffer = NULL;
        while (reader.status == AVAssetReaderStatusReading && (sampleBuffer = [output copyNextSampleBuffer]) != NULL) {
            CMBlockBufferRef blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer);
            if (blockBuffer) {
                size_t totalLength = CMBlockBufferGetDataLength(blockBuffer);
                if (totalLength >= sizeof(float)) {
                    uint32_t frameCount = (uint32_t)(totalLength / sizeof(float));
                    id pcmBuf = ((id (*)(id, SEL, id, uint32_t))objc_msgSend)([pcmBufCls alloc], initPcmSel, pcmFormat, frameCount);
                    float * const *chData = pcmBuf ? ((float * const * (*)(id, SEL))objc_msgSend)(pcmBuf, floatDataSel) : NULL;
                    if (pcmBuf && chData && chData[0]) {
                        OSStatus st = CMBlockBufferCopyDataBytes(blockBuffer, 0, frameCount * sizeof(float), chData[0]);
                        if (st == kCMBlockBufferNoErr) {
                            ((void (*)(id, SEL, uint32_t))objc_msgSend)(pcmBuf, setFrameLenSel, frameCount);
                            totalFrames += frameCount;
                            NSError *appendErr = nil;
                            ((BOOL (*)(id, SEL, id, id, NSError **))objc_msgSend)(generator, appendSel, pcmBuf, nil, &appendErr);
                        }
                    }
                }
            }
            CFRelease(sampleBuffer);
        }

        id signature = nil;
        SEL sigSel = NSSelectorFromString(@"signature");
        if (totalFrames > 22050 && [generator respondsToSelector:sigSel]) {
            signature = ((id (*)(id, SEL))objc_msgSend)(generator, sigSel);
        }
        if (!signature) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"音频指纹生成失败（音轨过短或解码异常）", YES); });
            return;
        }

        NSData *sigData = nil;
        @try { sigData = [signature valueForKey:@"dataRepresentation"]; } @catch (NSException *e) {}
        NSInteger sampleMs = (NSInteger)((double)totalFrames / 44.1);
        if (sampleMs < 3000) sampleMs = (NSInteger)(clipDur * 1000.0);

        // Engine 1: Entitlement-free Shazam Discovery API (works on ALL sideloaded non-jailbroken IPAs!)
        [self queryShazamDiscoveryWithSignatureData:sigData sampleMs:sampleMs completion:^(DAIMusicResult * _Nullable apiRes, NSString * _Nullable apiErr) {
            if (apiRes) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(apiRes, nil, NO); });
                return;
            }

            // Engine 2: Native SHSession fallback (with 8s timeout watchdog, works if device/cert has ShazamKit entitlement)
            [self queryNativeSHSessionWithSignature:signature completion:^(DAIMusicResult * _Nullable sysRes, NSString * _Nullable sysErr) {
                if (sysRes) {
                    dispatch_async(dispatch_get_main_queue(), ^{ completion(sysRes, nil, NO); });
                    return;
                }
                // Smart retry: if video is long (>18s), try chorus segment at 35% to skip opening spoken intro!
                if (allowSecondWindow && totalDur > 18.0 && startSec < 1.0) {
                    double chorusStart = MIN(totalDur - 12.0, totalDur * 0.35);
                    [self recognizeFileMultiEngine:fileURL startOffsetSec:chorusStart allowSecondWindow:NO completion:completion];
                    return;
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, apiErr ?: sysErr ?: @"未在曲库中匹配到该歌曲（可能为纯口播/变速/冷门曲目）", NO);
                });
            }];
        }];
    });
}

+ (void)queryShazamDiscoveryWithSignatureData:(nullable NSData *)sigData
                                     sampleMs:(NSInteger)sampleMs
                                   completion:(void (^)(DAIMusicResult * _Nullable res, NSString * _Nullable err))completion {
    if (sigData.length == 0) {
        completion(nil, @"指纹数据为空");
        return;
    }

    NSString *b64 = [sigData base64EncodedStringWithOptions:0];
    NSString *uuid1 = [[NSUUID UUID] UUIDString];
    NSString *uuid2 = [[NSUUID UUID] UUIDString];
    NSString *urlStr = [NSString stringWithFormat:@"https://amp.shazam.com/discovery/v5/zh-CN/CN/iphone/-/tag/%@/%@?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&hubv5minorversion=v5.1&hidelb=true&video=v3", uuid1, uuid2];

    long long tsMs = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSDictionary *payload = @{
        @"timezone": @"Asia/Shanghai",
        @"signature": @{
            @"uri": [NSString stringWithFormat:@"data:audio/vnd.shazam.sig;base64,%@", b64],
            @"samplems": @(sampleMs)
        },
        @"timestamp": @(tsMs),
        @"context": @{},
        @"geolocation": @{}
    };
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = 14.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.HTTPMethod = @"POST";
    req.HTTPBody = body;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"zh-CN,zh;q=0.9,en;q=0.8" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"Shazam/4016 CFNetwork/1496.0.7 Darwin/23.5.0" forHTTPHeaderField:@"User-Agent"];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [sess finishTasksAndInvalidate];
        if (error || data.length == 0) {
            completion(nil, nil);
            return;
        }
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *track = [json isKindOfClass:[NSDictionary class]] ? json[@"track"] : nil;
        if ([track isKindOfClass:[NSDictionary class]] && [track[@"title"] isKindOfClass:[NSString class]]) {
            DAIMusicResult *res = [[DAIMusicResult alloc] init];
            res.songTitle = track[@"title"];
            res.artistName = [track[@"subtitle"] isKindOfClass:[NSString class]] ? track[@"subtitle"] : @"";
            NSDictionary *imgs = [track[@"images"] isKindOfClass:[NSDictionary class]] ? track[@"images"] : nil;
            NSString *cover = imgs[@"coverarthq"] ?: imgs[@"coverart"] ?: imgs[@"background"];
            if ([cover isKindOfClass:[NSString class]]) res.artworkURLString = cover;

            // Parse album name from sections metadata if present
            NSArray *sections = [track[@"sections"] isKindOfClass:[NSArray class]] ? track[@"sections"] : nil;
            for (NSDictionary *sec in sections) {
                NSArray *meta = [sec isKindOfClass:[NSDictionary class]] ? sec[@"metadata"] : nil;
                if ([meta isKindOfClass:[NSArray class]]) {
                    for (NSDictionary *m in meta) {
                        if ([m isKindOfClass:[NSDictionary class]] &&
                            ([m[@"title"] isEqualToString:@"Album"] || [m[@"title"] isEqualToString:@"专辑"])) {
                            res.albumName = DAIMusicStr(m[@"text"]);
                            break;
                        }
                    }
                }
            }
            res.sourceBadge = @"🎵 Shazam 音频指纹识别";
            completion(res, nil);
        } else {
            completion(nil, nil);
        }
    }] resume];
}

+ (void)queryNativeSHSessionWithSignature:(id)signature completion:(void (^)(DAIMusicResult * _Nullable res, NSString * _Nullable err))completion {
    Class sessionCls = NSClassFromString(@"SHSession");
    if (!sessionCls || !signature) {
        completion(nil, nil);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        id shSession = [[sessionCls alloc] init];
        DAIShazamBridge *bridge = [[DAIShazamBridge alloc] init];
        bridge.activeSession = shSession;
        bridge.onMatch = completion;
        gActiveShazamBridge = bridge;

        ((void (*)(id, SEL, id))objc_msgSend)(shSession, NSSelectorFromString(@"setDelegate:"), bridge);
        ((void (*)(id, SEL, id))objc_msgSend)(shSession, NSSelectorFromString(@"matchSignature:"), signature);

        // 8-second safety timeout so SHSession never hangs forever
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [bridge finishWithResult:nil error:nil];
        });
    });
}

#pragma mark - Optional AudD Third-Party Fallback

+ (void)recognizeFileWithAudD:(NSURL *)fileURL token:(NSString *)token completion:(void (^)(DAIMusicResult * _Nullable res, NSString * _Nullable err))completion {
    NSData *raw = [NSData dataWithContentsOfURL:fileURL];
    if (raw.length == 0) {
        completion(nil, @"AudD 音频读取失败");
        return;
    }
    NSData *slice = (raw.length > 2600000) ? [raw subdataWithRange:NSMakeRange(0, 2600000)] : raw;

    NSString *boundary = @"----HuJianJianAudDBoundary9487";
    NSMutableData *body = [NSMutableData data];
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"api_token\"\r\n\r\n%@\r\n", boundary, token] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"return\"\r\n\r\napple_music\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"file\"; filename=\"clip.mp4\"\r\nContent-Type: audio/mp4\r\n\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:slice];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.audd.io/"]];
    req.HTTPMethod = @"POST";
    [req setValue:[NSString stringWithFormat:@"multipart/form-data; boundary=%@", boundary] forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = body;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = 20.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [sess finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error || data.length == 0) {
                completion(nil, [NSString stringWithFormat:@"AudD 请求失败：%@", error.localizedDescription ?: @"空响应"]);
                return;
            }
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSDictionary *r = [json isKindOfClass:[NSDictionary class]] ? json[@"result"] : nil;
            if ([r isKindOfClass:[NSDictionary class]] && [r[@"title"] isKindOfClass:[NSString class]]) {
                DAIMusicResult *res = [[DAIMusicResult alloc] init];
                res.songTitle = r[@"title"];
                res.artistName = [r[@"artist"] isKindOfClass:[NSString class]] ? r[@"artist"] : @"";
                res.albumName = [r[@"album"] isKindOfClass:[NSString class]] ? r[@"album"] : @"";
                res.sourceBadge = @"🎵 AudD 第三方指纹识曲";
                completion(res, nil);
            } else {
                completion(nil, @"AudD 未匹配到歌曲（或 Token 额度已用完）");
            }
        });
    }] resume];
}

@end
