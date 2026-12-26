#import "DAIGlassTheme.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIPlaybackEnhance.h"
#import "DAIVideoExtractor.h"
#import "DAIJokerProfile.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <zlib.h>

static const NSInteger kDAIGlassPillTag = 0x484A474C; // 'HJGL'
static const NSInteger kDAIGlassSurfaceTag = 0x484A4753; // 'HJGS'
static const NSInteger kDAIHostWallpaperTag = 0x51444E57; // 'QDNW'
static const char kDAIBottomBarHiddenByUsKey = 0;
static const char kDAIBottomBarOriginalIconKey = 0;
static BOOL gDAIGlassHooksInstalled = NO;
static NSHashTable<UIView *> *gDAIGlassTabBars = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIGlassTabBarLayoutByClass = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIGlassTabBarDidMoveByClass = nil;
static NSMutableDictionary<NSString *, NSValue *> *gOrigDAIWallpaperLayoutByClass = nil;
static NSString *gDAILastBottomBarSnapshot = nil;
static BOOL gDAIBottomBarLoggedOnce = NO;
static BOOL gResettingSkins = NO;

static void DAIGlassInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gDAIGlassTabBars = [NSHashTable weakObjectsHashTable];
        gOrigDAIGlassTabBarLayoutByClass = [NSMutableDictionary dictionary];
        gOrigDAIGlassTabBarDidMoveByClass = [NSMutableDictionary dictionary];
        gOrigDAIWallpaperLayoutByClass = [NSMutableDictionary dictionary];
    });
}

static IMP DAIGlassPreviousTabBarIMP(NSMutableDictionary<NSString *, NSValue *> *map, id instance) {
    Class cls = object_getClass(instance);
    while (cls) {
        NSValue *value = map[NSStringFromClass(cls)];
        if (value) return (IMP)value.pointerValue;
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

static IMP DAIWallpaperPreviousIMP(id instance) {
    // 只按实际被精确挂载的顶层 VC 类取原 IMP；绝不沿父类查找。
    NSValue *value = gOrigDAIWallpaperLayoutByClass[NSStringFromClass([instance class])];
    if (value) return (IMP)value.pointerValue;
    return NULL;
}

#pragma mark - Native UIGlassEffect (iOS 26/27+) & Optical Blur Fallback

static UIVisualEffect *DAIGlassCreateEffect(NSInteger materialStyle) {
    // 使用高可读系统深色磨砂材质，避免 iOS 26/27 纯透明 UIGlassEffect 导致底栏“消失”和文字透底看不清
    UIBlurEffectStyle blurStyle = UIBlurEffectStyleSystemChromeMaterialDark;
    NSInteger appearance = [DAIConfig shared].glassAppearanceMode;
    if (appearance == 1) {
        NSArray<NSNumber *> *lightStyles = @[@(UIBlurEffectStyleSystemUltraThinMaterialLight), @(UIBlurEffectStyleSystemThinMaterialLight), @(UIBlurEffectStyleSystemMaterialLight), @(UIBlurEffectStyleSystemChromeMaterialLight)];
        blurStyle = (UIBlurEffectStyle)[lightStyles[(NSUInteger)MAX(0, MIN(3, materialStyle))] integerValue];
    } else {
        NSArray<NSNumber *> *darkStyles = @[@(UIBlurEffectStyleSystemUltraThinMaterialDark), @(UIBlurEffectStyleSystemThinMaterialDark), @(UIBlurEffectStyleSystemMaterialDark), @(UIBlurEffectStyleSystemChromeMaterialDark)];
        blurStyle = (UIBlurEffectStyle)[darkStyles[(NSUInteger)MAX(0, MIN(3, materialStyle))] integerValue];
    }
    return [UIBlurEffect effectWithStyle:blurStyle];
}

static UIColor *DAIGlassPresetTint(void) {
    NSString *skin=[NSUserDefaults.standardUserDefaults stringForKey:@"qdn_active_douyin_skin_id"] ?: @"";
    if ([skin isEqualToString:@"kuromi_pink"]) return [UIColor colorWithRed:.38 green:.22 blue:.48 alpha:.34];
    if ([skin isEqualToString:@"cinnamoroll_cloud"]) return [UIColor colorWithRed:.48 green:.78 blue:.90 alpha:.34];
    if ([skin isEqualToString:@"my_melody_sakura"]) return [UIColor colorWithRed:.92 green:.52 blue:.67 alpha:.32];
    NSString *preset=[NSUserDefaults.standardUserDefaults stringForKey:@"qdn_glass_preset_id"] ?: @"off";
    if ([preset isEqualToString:@"dew"]) return [UIColor colorWithRed:.78 green:.94 blue:1 alpha:.25];
    if ([preset isEqualToString:@"sleepy"]) return [UIColor colorWithRed:.38 green:.43 blue:.66 alpha:.30];
    if ([preset isEqualToString:@"cinema"]) return [UIColor colorWithRed:.08 green:.10 blue:.16 alpha:.46];
    if ([preset isEqualToString:@"prism"]) return [UIColor colorWithRed:.72 green:.62 blue:1 alpha:.26];
    return [UIColor colorWithRed:.07 green:.08 blue:.11 alpha:.78];
}

static void DAICollectTextsInView(UIView *v, NSInteger depth, NSMutableArray<NSString *> *out) {
    if (!v || depth > 5) return;
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)v).text;
        if (t.length > 0) [out addObject:t];
    } else if ([v isKindOfClass:[UIButton class]]) {
        NSString *t = [((UIButton *)v) titleForState:UIControlStateNormal];
        if (t.length > 0) [out addObject:t];
    }
    if (v.accessibilityLabel.length > 0) [out addObject:v.accessibilityLabel];
    for (UIView *sub in v.subviews) {
        DAICollectTextsInView(sub, depth + 1, out);
    }
}

static UIImage *DAIBottomBarCustomIcon(NSString *slot) {
    NSString *path = [DAIDouyinSkinManager iconPathForSlot:slot];
    UIImage *image = path.length ? [UIImage imageWithContentsOfFile:path] : nil;
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static void DAIBottomBarHideRedDotsInView(UIView *v, BOOL hide, NSInteger depth) {
    if (!v || depth > 5) return;
    for (UIView *sub in v.subviews) {
        if (sub.tag == kDAIGlassPillTag) continue;
        NSString *clsLow = NSStringFromClass([sub class]).lowercaseString;
        BOOL looksLikeBadge = ([clsLow containsString:@"badge"] || [clsLow containsString:@"reddot"] ||
                               [clsLow containsString:@"unread"] || [clsLow containsString:@"remind"]);
        if (!looksLikeBadge && sub.bounds.size.width > 3.0 && sub.bounds.size.width <= 24.0 &&
            sub.bounds.size.height > 3.0 && sub.bounds.size.height <= 24.0 && sub.layer.cornerRadius >= 3.0) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if (sub.backgroundColor && [sub.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                if (a > 0.7 && r > 0.72 && g < 0.35 && b < 0.35) looksLikeBadge = YES;
            }
        }
        if (looksLikeBadge) {
            if (hide) {
                objc_setAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                sub.hidden = YES;
            } else if ([objc_getAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey) boolValue]) {
                sub.hidden = NO;
                objc_setAssociatedObject(sub, &kDAIBottomBarHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else {
            DAIBottomBarHideRedDotsInView(sub, hide, depth + 1);
        }
    }
}

static void DAIBottomBarSetIconInTree(UIView *view, UIImage *icon, BOOL enabled, NSInteger depth) {
    if (!view || depth > 5) return;
    UIImage *original = objc_getAssociatedObject(view, &kDAIBottomBarOriginalIconKey);
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        UIImage *current = [button imageForState:UIControlStateNormal];
        if (!original && current) {
            original = current;
            objc_setAssociatedObject(view, &kDAIBottomBarOriginalIconKey, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (enabled && icon) [button setImage:icon forState:UIControlStateNormal];
        else if (original) [button setImage:original forState:UIControlStateNormal];
        return;
    }
    if ([view isKindOfClass:[UIImageView class]]) {
        UIImageView *imageView = (UIImageView *)view;
        if (!original && imageView.image) {
            original = imageView.image;
            objc_setAssociatedObject(view, &kDAIBottomBarOriginalIconKey, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (enabled && icon) imageView.image = icon;
        else if (original) imageView.image = original;
        return;
    }
    for (UIView *sub in view.subviews) DAIBottomBarSetIconInTree(sub, icon, enabled, depth + 1);
}

static void DAIGlassApplyBottomBarCleaner(UIView *bar) {
    if (![bar isKindOfClass:[UIView class]]) return;
    CGFloat barW = bar.bounds.size.width;
    if (barW < 180.0) return;

    DAIConfig *cfg = [DAIConfig shared];
    BOOL enabled = cfg.bottomBarCleanerEnabled;

    // 扫描底栏按钮项（忽略背景/毛玻璃/分割线，兼容子容器包装）
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    void (^collectCandidates)(UIView *, NSInteger) = ^(UIView *parent, NSInteger depth) {
        if (depth > 2) return;
        for (UIView *sub in parent.subviews) {
            if (sub.tag == kDAIGlassPillTag || [sub isKindOfClass:[UIVisualEffectView class]]) continue;
            NSString *cls = NSStringFromClass([sub class]);
            NSString *low = cls.lowercaseString;
            if ([low containsString:@"background"] || [low containsString:@"skin"] || [low containsString:@"blur"] || [low containsString:@"line"] || [low containsString:@"shadow"]) {
                continue;
            }
            CGFloat w = sub.bounds.size.width;
            CGFloat h = sub.bounds.size.height;
            if (w >= 24.0 && w <= barW * 0.45 && h >= 22.0) {
                [candidates addObject:sub];
            } else if (w > barW * 0.65 && h >= 28.0 && sub.subviews.count >= 3 && depth < 2) {
                // TabBar 内部可能多包一层 containerView
                for (UIView *inner in sub.subviews) {
                    CGFloat iw = inner.bounds.size.width;
                    CGFloat ih = inner.bounds.size.height;
                    if (iw >= 24.0 && iw <= barW * 0.45 && ih >= 22.0) {
                        [candidates addObject:inner];
                    }
                }
            }
        }
    };
    collectCandidates(bar, 0);

    if (candidates.count < 2) return;

    // 按中心 X 从左到右排序，确保重排后不乱序
    [candidates sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX(a.frame);
        CGFloat bx = CGRectGetMidX(b.frame);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSMutableArray<NSString *> *snapParts = [NSMutableArray array];
    NSMutableArray<UIView *> *visibleAfter = [NSMutableArray array];
    BOOL anyHiddenByUs = NO;

    for (NSUInteger i = 0; i < candidates.count; i++) {
        UIView *btn = candidates[i];
        NSString *cls = NSStringFromClass([btn class]);
        NSString *clsLow = cls.lowercaseString;
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        DAICollectTextsInView(btn, 0, texts);
        NSString *joined = [[texts componentsJoinedByString:@"|"] lowercaseString];

        [snapParts addObject:[NSString stringWithFormat:@"%@[%@]", cls, texts.firstObject ?: @"无文字"]];

        BOOL isHome = ([joined containsString:@"首页"] || [clsLow containsString:@"homepage"]);
        BOOL isMe = ([joined containsString:@"我"] && ![joined containsString:@"朋友"] && ![joined containsString:@"消息"]);
        BOOL isPlus = ([clsLow containsString:@"plus"] || [clsLow containsString:@"shoot"] || [clsLow containsString:@"camera"] ||
                       [clsLow containsString:@"publish"] || [clsLow containsString:@"record"] || [clsLow containsString:@"addbutton"] ||
                       [joined containsString:@"拍摄"] || [joined containsString:@"发布"] ||
                       (texts.count == 0 && candidates.count >= 4 && i == candidates.count / 2));

        BOOL isKnownDouyinButton = [cls containsString:@"AWENormalModeTabBarGeneralButton"] ||
                                   [cls containsString:@"AWENormalModeTabBarGeneralPlusInnerButton"];
        if (isKnownDouyinButton) {
            NSString *slot = isPlus ? @"publish" : (isHome ? @"home" : (isMe ? @"me" : ([joined containsString:@"朋友"] ? @"friend" : ([joined containsString:@"消息"] ? @"message" : nil))));
            UIImage *custom = slot ? DAIBottomBarCustomIcon(slot) : nil;
            NSString *symbol = isPlus ? @"plus" : (isHome ? @"house.fill" : (isMe ? @"person.crop.circle.fill" : ([joined containsString:@"朋友"] ? @"person.2.fill" : ([joined containsString:@"消息"] ? @"bubble.left.and.bubble.right.fill" : nil))));
            UIImage *replacement = custom ?: (symbol.length ? [UIImage systemImageNamed:symbol] : nil);
            DAIBottomBarSetIconInTree(btn, replacement, (custom != nil || cfg.bottomBarReplaceIcons), 0);
        }

        BOOL shouldHide = NO;
        if (enabled && !isHome && !isMe) {
            if (cfg.bottomBarHideShop && ([joined containsString:@"商城"] || [clsLow containsString:@"mall"] || [clsLow containsString:@"shop"] || [clsLow containsString:@"ecom"])) shouldHide = YES;
            if (cfg.bottomBarHideNearby && ([joined containsString:@"同城"] || [joined containsString:@"团购"] || [clsLow containsString:@"nearby"])) shouldHide = YES;
            if (cfg.bottomBarHideFriends && ([joined containsString:@"朋友"] || [clsLow containsString:@"friend"])) shouldHide = YES;
            if (cfg.bottomBarHideMessage && ([joined containsString:@"消息"] || [clsLow containsString:@"message"] || [clsLow containsString:@"inbox"])) shouldHide = YES;
            if (cfg.bottomBarHideShootPlus && isPlus) shouldHide = YES;
        }

        if (shouldHide) {
            objc_setAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            btn.hidden = YES;
            anyHiddenByUs = YES;
        } else {
            if ([objc_getAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey) boolValue]) {
                btn.hidden = NO;
                objc_setAssociatedObject(btn, &kDAIBottomBarHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!btn.hidden) [visibleAfter addObject:btn];
        }
    }

    DAIBottomBarHideRedDotsInView(bar, (enabled && cfg.bottomBarHideRedDot), 0);

    // 若隐藏了部分底栏按钮，把剩余按钮均匀重排消除空洞
    if (enabled && anyHiddenByUs && visibleAfter.count >= 2) {
        UIView *commonParent = visibleAfter.firstObject.superview;
        BOOL sameParent = (commonParent != nil);
        for (UIView *v in visibleAfter) {
            if (v.superview != commonParent) { sameParent = NO; break; }
        }
        if (sameParent && commonParent.bounds.size.width > 120.0) {
            CGFloat totalW = commonParent.bounds.size.width;
            CGFloat slotW = floor(totalW / (CGFloat)visibleAfter.count);
            for (NSUInteger i = 0; i < visibleAfter.count; i++) {
                UIView *v = visibleAfter[i];
                CGRect f = v.frame;
                f.origin.x = floor((CGFloat)i * slotW);
                f.size.width = (i == visibleAfter.count - 1) ? (totalW - f.origin.x) : slotW;
                v.frame = f;
            }
        }
    }

    gDAILastBottomBarSnapshot = [NSString stringWithFormat:@"%@ (%lu 项): %@",
                                 NSStringFromClass([bar class]),
                                 (unsigned long)candidates.count,
                                 [snapParts componentsJoinedByString:@" , "]];
    if (!gDAIBottomBarLoggedOnce) {
        gDAIBottomBarLoggedOnce = YES;
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"底栏探测命中：%@", gDAILastBottomBarSnapshot]];
    }
}

static NSString *DAIWallpaperRoleForClassName(NSString *className) {
    if ([className isEqualToString:@"AWEUserHomeViewControllerV2"]) return @"profile";
    if ([className isEqualToString:@"AWEIMMessageListViewController"] ||
        [className isEqualToString:@"IESIMMessageListViewController"]) return @"message";
    return nil;
}

static void DAIApplyCustomWallpaperToViewController(UIViewController *vc) {
    if (![vc isKindOfClass:[UIViewController class]] || !vc.isViewLoaded) return;
    NSString *role = DAIWallpaperRoleForClassName(NSStringFromClass([vc class]));
    if (!role) return;
    NSString *path = [DAIDouyinSkinManager wallpaperPathForRole:role];
    if (path.length == 0) path = [[NSUserDefaults standardUserDefaults] stringForKey:[role isEqualToString:@"profile"] ? @"qdn_custom_wallpaper_profile_path" : @"qdn_custom_wallpaper_message_path"];
    if (path.length == 0) path = [[NSUserDefaults standardUserDefaults] stringForKey:@"dai_v103_custom_wallpaper_path"];
    UIImage *image = path.length > 0 ? [UIImage imageWithContentsOfFile:path] : nil;
    UIView *root = vc.view;
    UIView *old = [root viewWithTag:kDAIHostWallpaperTag];
    if (!image) {
        [old removeFromSuperview];
        return;
    }
    UIImageView *wallpaper = [old isKindOfClass:[UIImageView class]] ? (UIImageView *)old : nil;
    if (!wallpaper) {
        wallpaper = [[UIImageView alloc] initWithFrame:root.bounds];
        wallpaper.tag = kDAIHostWallpaperTag;
        wallpaper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        wallpaper.contentMode = UIViewContentModeScaleAspectFill;
        wallpaper.clipsToBounds = YES;
        wallpaper.userInteractionEnabled = NO;
        [root insertSubview:wallpaper atIndex:0];
    }
    wallpaper.image = image;
    wallpaper.alpha = 0.32;
    [root sendSubviewToBack:wallpaper];
}

static void DAI_Hook_HostWallpaperViewDidLayout(id self, SEL _cmd) {
    IMP orig = DAIWallpaperPreviousIMP(self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIViewController class]]) return;
    if (!DAIWallpaperRoleForClassName(NSStringFromClass([self class]))) return;
    DAIApplyCustomWallpaperToViewController((UIViewController *)self);
}

static void DAIGlassUpdateTabBarAppearance(UIView *bar) {
    if (![bar isKindOfClass:[UIView class]]) return;
    DAIGlassApplyBottomBarCleaner(bar);
    DAIConfig *cfg = [DAIConfig shared];
    BOOL wantPill = (cfg.glassThemeEnabled && cfg.glassTabBarEnabled);
    UIView *pill = [bar viewWithTag:kDAIGlassPillTag];

    if (!wantPill) {
        [pill removeFromSuperview];
        return;
    }

    UIVisualEffectView *glassView = nil;
    if ([pill isKindOfClass:[UIVisualEffectView class]]) {
        glassView = (UIVisualEffectView *)pill;
        glassView.effect = DAIGlassCreateEffect(cfg.glassMaterialStyle);
    } else {
        [pill removeFromSuperview];
        glassView = [DAIGlassTheme makeGlassEffectViewWithCornerRadius:22.0 style:cfg.glassMaterialStyle];
        glassView.tag = kDAIGlassPillTag;
        glassView.userInteractionEnabled = NO;
        [bar insertSubview:glassView atIndex:0];
    }

    CGFloat w = bar.bounds.size.width;
    CGFloat h = bar.bounds.size.height;
    if (w > 40.0 && h > 20.0) {
        CGFloat safeBottom = bar.safeAreaInsets.bottom;
        CGFloat pillH = MIN(56.0, MAX(44.0, h - safeBottom - 6.0));
        CGFloat pillY = MAX(2.0, (h - safeBottom - pillH) * 0.5);
        glassView.frame = CGRectMake(12.0, pillY, w - 24.0, pillH);
        glassView.layer.cornerRadius = pillH * 0.5;
    }
    CGFloat opacity = (CGFloat)MAX(0.80, MIN(0.96, cfg.glassOpacityLevel));
    glassView.alpha = opacity;
    // Keep contrast while letting each preset contribute its own restrained tint.
    glassView.contentView.backgroundColor = DAIGlassPresetTint();
    // Keep the glass above native backgrounds and below every known interactive tab item.
    glassView.userInteractionEnabled = NO;
    [bar sendSubviewToBack:glassView];
    for (UIView *candidate in bar.subviews) {
        NSString *name=NSStringFromClass(candidate.class);
        if ([name containsString:@"AWENormalModeTabBarGeneralButton"] || [name containsString:@"AWENormalModeTabBarGeneralPlusInnerButton"]) [bar bringSubviewToFront:candidate];
    }
}

static void DAI_Hook_GlassTabBarLayout(id self, SEL _cmd) {
    DAIGlassInitOnce();
    IMP orig = DAIGlassPreviousTabBarIMP(gOrigDAIGlassTabBarLayoutByClass, self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIView class]]) return;
    DAIGlassInitOnce();
    [gDAIGlassTabBars addObject:(UIView *)self];
    DAIGlassUpdateTabBarAppearance((UIView *)self);
}

static void DAI_Hook_GlassTabBarDidMove(id self, SEL _cmd) {
    DAIGlassInitOnce();
    IMP orig = DAIGlassPreviousTabBarIMP(gOrigDAIGlassTabBarDidMoveByClass, self);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UIView class]]) return;
    DAIGlassInitOnce();
    [gDAIGlassTabBars addObject:(UIView *)self];
    DAIGlassUpdateTabBarAppearance((UIView *)self);
}

#pragma mark - Liquid Glass Settings Controller

@interface DAIGlassPreviewContainer : UIView
@property (nonatomic, strong) CAGradientLayer *gradientLayer;
@end

// Beauty hub and ZIP skin manager (implemented here so the project Makefile stays unchanged).
static NSURL *DAIThemesRootURL(void) {
    NSURL *docs = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *root = [[docs URLByAppendingPathComponent:@"QuanDouNeng" isDirectory:YES] URLByAppendingPathComponent:@"Themes" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}
static uint16_t DAIReadLE16(const uint8_t *p) { return (uint16_t)p[0] | ((uint16_t)p[1] << 8); }
static uint32_t DAIReadLE32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
typedef int (*DAIZInflateInit2)(z_streamp, int, const char *, int);
typedef int (*DAIZInflate)(z_streamp, int);
typedef int (*DAIZInflateEnd)(z_streamp);
static BOOL DAIInflateRaw(const uint8_t *src, NSUInteger srcLen, uint8_t *dst, NSUInteger dstLen) {
    static void *libz; static DAIZInflateInit2 init2; static DAIZInflate inflateFn; static DAIZInflateEnd endFn; static dispatch_once_t once;
    dispatch_once(&once, ^{ libz = dlopen("/usr/lib/libz.1.dylib", RTLD_LAZY); if (libz) { init2=(DAIZInflateInit2)dlsym(libz,"inflateInit2_"); inflateFn=(DAIZInflate)dlsym(libz,"inflate"); endFn=(DAIZInflateEnd)dlsym(libz,"inflateEnd"); } });
    if (!init2 || !inflateFn || !endFn || srcLen > UINT_MAX || dstLen > UINT_MAX) return NO;
    z_stream stream = {0}; stream.next_in=(Bytef *)src; stream.avail_in=(uInt)srcLen; stream.next_out=dst; stream.avail_out=(uInt)dstLen;
    if (init2(&stream, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) return NO;
    int result=inflateFn(&stream,Z_FINISH); endFn(&stream); return result==Z_STREAM_END && stream.total_out==dstLen;
}
static BOOL DAIExtractSkinZip(NSData *data, NSURL *root, NSError **error) {
    const uint8_t *b=data.bytes; NSUInteger len=data.length; if (len<22) return NO;
    NSUInteger lower=len>65557?len-65557:0, eocd=NSNotFound;
    for (NSInteger i=(NSInteger)len-22;i>=(NSInteger)lower;i--) if (b[i]==0x50&&b[i+1]==0x4b&&b[i+2]==5&&b[i+3]==6) { eocd=(NSUInteger)i; break; }
    if (eocd==NSNotFound || eocd+22>len) return NO;
    uint16_t count=DAIReadLE16(b+eocd+10); uint32_t cdSize=DAIReadLE32(b+eocd+12), cdOffset=DAIReadLE32(b+eocd+16);
    if ((uint64_t)cdOffset+cdSize>len || count>4096) return NO;
    NSUInteger pos=cdOffset; NSFileManager *fm=NSFileManager.defaultManager;
    for (uint16_t i=0;i<count;i++) {
        if (pos+46>len || b[pos]!=0x50||b[pos+1]!=0x4b||b[pos+2]!=1||b[pos+3]!=2) return NO;
        uint16_t flags=DAIReadLE16(b+pos+8), method=DAIReadLE16(b+pos+10), fn=DAIReadLE16(b+pos+28), ex=DAIReadLE16(b+pos+30), cm=DAIReadLE16(b+pos+32);
        uint32_t cs=DAIReadLE32(b+pos+20), us=DAIReadLE32(b+pos+24), local=DAIReadLE32(b+pos+42);
        if ((flags&1) || us>128*1024*1024 || pos+46+(NSUInteger)fn+ex+cm>len || local+30>len) return NO;
        NSString *name=[[NSString alloc] initWithBytes:b+pos+46 length:fn encoding:NSUTF8StringEncoding];
        if (!name) name=[[NSString alloc] initWithBytes:b+pos+46 length:fn encoding:NSISOLatin1StringEncoding];
        if (!name || [name hasPrefix:@"/"] || [name containsString:@".."] || [name containsString:@"\\"] || [name containsString:@":"]) return NO;
        pos+=46+(NSUInteger)fn+ex+cm;
        NSURL *dest=[root URLByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) { [fm createDirectoryAtURL:dest withIntermediateDirectories:YES attributes:nil error:error]; continue; }
        if (local+30>len || b[local]!=0x50||b[local+1]!=0x4b||b[local+2]!=3||b[local+3]!=4) return NO;
        NSUInteger dataOff=(NSUInteger)local+30+DAIReadLE16(b+local+26)+DAIReadLE16(b+local+28);
        if (dataOff+cs>len) return NO;
        NSData *out=nil;
        if (method==0) out=[data subdataWithRange:NSMakeRange(dataOff,cs)];
        else if (method==8) { NSMutableData *m=[NSMutableData dataWithLength:us]; if (DAIInflateRaw(b+dataOff,cs,m.mutableBytes,us)) out=m; }
        else return NO;
        if (!out) return NO;
        [fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error];
        if (![out writeToURL:dest options:NSDataWritingAtomic error:error]) return NO;
    }
    return YES;
}

@implementation DAIDouyinSkinManager
+ (NSArray<NSDictionary<NSString *,id> *> *)builtInAtmosphereSkins {
    return @[@{@"id":@"kuromi_pink",@"name":@"库洛米·暗黑粉紫氛围",@"tint":@"#765087",@"accent":@"#F19AC7"},
             @{@"id":@"cinnamoroll_cloud",@"name":@"玉桂狗·奶油云朵蓝氛围",@"tint":@"#83C8E3",@"accent":@"#E6F9FF"},
             @{@"id":@"my_melody_sakura",@"name":@"美乐蒂·樱花粉糖氛围",@"tint":@"#EF9EB6",@"accent":@"#FFD8E4"}];
}
+ (NSString *)activeSkinID { return [NSUserDefaults.standardUserDefaults stringForKey:@"qdn_active_douyin_skin_id"] ?: @""; }
+ (NSString *)iconPathForSlot:(NSString *)slot { if ([slot length]==0) return nil; NSString *p=[[[DAIThemesRootURL() URLByAppendingPathComponent:self.activeSkinID isDirectory:YES] URLByAppendingPathComponent:@"icons" isDirectory:YES] URLByAppendingPathComponent:[slot stringByAppendingPathExtension:@"png"]].path; return [NSFileManager.defaultManager fileExistsAtPath:p]?p:nil; }
+ (NSString *)wallpaperPathForRole:(NSString *)role { NSString *n=[role isEqualToString:@"profile"]?@"wallpaper_profile.jpg":@"wallpaper_message.jpg"; NSString *p=[[DAIThemesRootURL() URLByAppendingPathComponent:self.activeSkinID isDirectory:YES] URLByAppendingPathComponent:n].path; return [NSFileManager.defaultManager fileExistsAtPath:p]?p:nil; }
+ (void)installGlassPreset:(NSString *)presetID {
    NSSet *valid=[NSSet setWithArray:@[@"off",@"dew",@"sleepy",@"cinema",@"prism"]]; NSString *chosen=[valid containsObject:presetID]?presetID:@"off";
    [NSUserDefaults.standardUserDefaults setObject:chosen forKey:@"qdn_glass_preset_id"];
    DAIConfig *cfg=[DAIConfig shared];
    if ([chosen isEqualToString:@"off"]) { cfg.glassTabBarEnabled=NO; cfg.glassThemeEnabled=NO; }
    else { cfg.glassThemeEnabled=YES; cfg.glassTabBarEnabled=YES; NSDictionary *styles=@{@"dew":@0,@"sleepy":@1,@"cinema":@3,@"prism":@2}; cfg.glassMaterialStyle=[styles[chosen] integerValue]; }
    [DAIGlassTheme refreshAllVisibleTargets];
}
+ (BOOL)installAndApplySkinZipAtPath:(NSString *)path themeID:(NSString *)themeID name:(NSString *)name error:(NSError **)error {
    if (path.length==0) return NO; NSString *safeID=[themeID stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"./\\:"]];
    if (safeID.length==0 || [safeID containsString:@".."] || [safeID containsString:@"/"] || [safeID containsString:@"\\"]) return NO;
    NSData *zip=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error]; if (!zip) return NO;
    NSURL *root=[DAIThemesRootURL() URLByAppendingPathComponent:safeID isDirectory:YES]; [NSFileManager.defaultManager removeItemAtURL:root error:nil];
    if (![NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    if (!DAIExtractSkinZip(zip,root,error)) { [NSFileManager.defaultManager removeItemAtURL:root error:nil]; return NO; }
    NSData *manifestData=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"theme.json"]]; id manifest=manifestData?[NSJSONSerialization JSONObjectWithData:manifestData options:0 error:error]:nil;
    if (![manifest isKindOfClass:NSDictionary.class]) { [NSFileManager.defaultManager removeItemAtURL:root error:nil]; return NO; }
    NSString *manifestID=[manifest[@"id"] isKindOfClass:NSString.class]?manifest[@"id"]:safeID;
    if (![manifestID isEqualToString:safeID]) { NSURL *target=[DAIThemesRootURL() URLByAppendingPathComponent:manifestID isDirectory:YES]; if ([manifestID containsString:@".."]||[manifestID containsString:@"/"]||[manifestID containsString:@"\\"]) return NO; [NSFileManager.defaultManager removeItemAtURL:target error:nil]; if (![NSFileManager.defaultManager moveItemAtURL:root toURL:target error:error]) return NO; }
    [NSUserDefaults.standardUserDefaults setObject:manifestID forKey:@"qdn_active_douyin_skin_id"];
    NSString *preset=[manifest[@"glass_preset"] isKindOfClass:NSString.class]?manifest[@"glass_preset"]:nil; if (preset) [self installGlassPreset:preset];
    NSNumber *alpha=[manifest[@"comment_alpha"] isKindOfClass:NSNumber.class]?manifest[@"comment_alpha"]:nil; if (alpha) [NSUserDefaults.standardUserDefaults setDouble:MAX(.5,MIN(.95,alpha.doubleValue)) forKey:@"qdn_comment_alpha"];
    [DAIGlassTheme refreshAllVisibleTargets]; [DAIGlassTheme syncCustomWallpaper]; return YES;
}
+ (void)resetAllSkins { if(gResettingSkins)return;gResettingSkins=YES;NSUserDefaults *d=NSUserDefaults.standardUserDefaults;[d removeObjectForKey:@"qdn_active_douyin_skin_id"];[d removeObjectForKey:@"qdn_comment_alpha"];[d removeObjectForKey:@"qdn_glass_preset_id"];[d removeObjectForKey:@"qdn_custom_wallpaper_profile_path"];[d removeObjectForKey:@"qdn_custom_wallpaper_message_path"];[d removeObjectForKey:@"dai_v103_custom_wallpaper_path"];for(NSString *role in @[@"profile",@"message"])[NSFileManager.defaultManager removeItemAtPath:[[DAIThemesRootURL() URLByAppendingPathComponent:[NSString stringWithFormat:@"qdn_wallpaper_%@.jpg",role]] path] error:nil];[d synchronize];[DAIConfig shared].glassThemeEnabled=NO;[DAIConfig shared].glassTabBarEnabled=NO;[[NSNotificationCenter defaultCenter]postNotificationName:@"QDNResetAllUIAndSkinsNotification" object:nil];[DAIGlassTheme refreshAllVisibleTargets];[DAIGlassTheme syncCustomWallpaper];gResettingSkins=NO; }
+ (void)importZipAtURL:(NSURL *)url completion:(void (^)(BOOL,NSString *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ BOOL scoped=[url startAccessingSecurityScopedResource]; NSString *tmp=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"zip"]]; NSError *e=nil; BOOL copied=[NSFileManager.defaultManager copyItemAtURL:url toURL:[NSURL fileURLWithPath:tmp] error:&e]; if (scoped) [url stopAccessingSecurityScopedResource]; BOOL ok=NO; if (copied) ok=[self installAndApplySkinZipAtPath:tmp themeID:NSUUID.UUID.UUIDString.lowercaseString name:url.lastPathComponent error:&e]; [NSFileManager.defaultManager removeItemAtPath:tmp error:nil]; dispatch_async(dispatch_get_main_queue(),^{ completion(ok,ok?@"皮肤包已导入并应用":(e.localizedDescription?:@"皮肤 ZIP 无效")); }); });
}
+ (void)refreshCloudThemesWithCompletion:(void (^)(NSArray<NSDictionary<NSString *,id> *> *,NSError *))completion {
    NSURL *u=[NSURL URLWithString:@"http://103.236.77.192:26038/themes/index.json"]; [[[NSURLSession sharedSession] dataTaskWithURL:u completionHandler:^(NSData *d,NSURLResponse *r,NSError *e){ id j=d?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil; NSArray *a=[j isKindOfClass:NSDictionary.class]?j[@"themes"]:nil; dispatch_async(dispatch_get_main_queue(),^{completion(a,e);});}] resume];
}
@end

@interface DAIBeautyHubViewController () <UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property(nonatomic,strong) UIScrollView *beautyScroll;
@property(nonatomic,strong) UILabel *beautyStatus;
@end
@implementation DAIBeautyHubViewController
- (UIButton *)beautyButton:(NSString *)title action:(dispatch_block_t)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; [b setTitle:title forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; b.titleLabel.numberOfLines=0; b.titleLabel.textAlignment=NSTextAlignmentLeft; b.backgroundColor=[UIColor colorWithRed:0.13 green:0.15 blue:0.20 alpha:1]; b.layer.cornerRadius=14; b.contentEdgeInsets=UIEdgeInsetsMake(12,14,12,14); [b addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){action();}] forControlEvents:UIControlEventTouchUpInside]; return b;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=@"美化"; self.view.backgroundColor=[UIColor colorWithRed:17.0/255 green:19.0/255 blue:26.0/255 alpha:1]; self.view.opaque=YES;
    self.beautyScroll=[UIScrollView new];self.beautyScroll.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:self.beautyScroll];[NSLayoutConstraint activateConstraints:@[[self.beautyScroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[self.beautyScroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],[self.beautyScroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],[self.beautyScroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]]];
    UIStackView *stack=[UIStackView new];stack.translatesAutoresizingMaskIntoConstraints=NO; stack.axis=UILayoutConstraintAxisVertical; stack.spacing=10; [self.beautyScroll addSubview:stack];[NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:self.beautyScroll.contentLayoutGuide.topAnchor constant:16],[stack.leadingAnchor constraintEqualToAnchor:self.beautyScroll.contentLayoutGuide.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:self.beautyScroll.contentLayoutGuide.trailingAnchor constant:-16],[stack.bottomAnchor constraintEqualToAnchor:self.beautyScroll.contentLayoutGuide.bottomAnchor constant:-16],[stack.widthAnchor constraintEqualToAnchor:self.beautyScroll.frameLayoutGuide.widthAnchor constant:-32]]];
    self.beautyStatus=[UILabel new]; self.beautyStatus.textColor=[UIColor colorWithWhite:.82 alpha:1]; self.beautyStatus.numberOfLines=0; self.beautyStatus.font=[UIFont systemFontOfSize:13]; self.beautyStatus.text=@"皮肤和玻璃效果只作用于抖音界面；插件设置始终保持深炭色。"; [stack addArrangedSubview:self.beautyStatus];
    [stack addArrangedSubview:[self beautyButton:@"抖音主题皮肤 · 云端与本地 ZIP" action:^{[self refreshCloud];}]];
    for (NSDictionary *skin in DAIDouyinSkinManager.builtInAtmosphereSkins) [stack addArrangedSubview:[self beautyButton:skin[@"name"] action:^{[NSUserDefaults.standardUserDefaults setObject:skin[@"id"] forKey:@"qdn_active_douyin_skin_id"];[DAIConfig shared].glassThemeEnabled=YES;[DAIConfig shared].glassTabBarEnabled=YES;[DAIGlassTheme refreshAllVisibleTargets];self.beautyStatus.text=[NSString stringWithFormat:@"已应用 %@",skin[@"name"]];}]];
    for (NSArray *preset in @[@[@"dew",@"露珠清透"],@[@"sleepy",@"睡眠液态"],@[@"cinema",@"曜影电影"],@[@"prism",@"棱镜透镜"]]) [stack addArrangedSubview:[self beautyButton:[NSString stringWithFormat:@"液态玻璃 · %@",preset[1]] action:^{[DAIDouyinSkinManager installGlassPreset:preset[0]]; self.beautyStatus.text=[NSString stringWithFormat:@"已应用 %@",preset[1]];}]];
    UISlider *alpha=[UISlider new]; alpha.minimumValue=.5; alpha.maximumValue=.95; alpha.value=MAX(.5,MIN(.95,(float)[NSUserDefaults.standardUserDefaults doubleForKey:@"qdn_comment_alpha"])); [alpha addTarget:self action:@selector(alphaChanged:) forControlEvents:UIControlEventValueChanged]; [stack addArrangedSubview:alpha];
    [stack addArrangedSubview:[self beautyButton:@"导入本地 ZIP 皮肤包" action:^{UIDocumentPickerViewController *p=[[UIDocumentPickerViewController alloc]initWithDocumentTypes:@[@"public.zip-archive"] inMode:UIDocumentPickerModeImport];p.delegate=self;[self presentViewController:p animated:YES completion:nil];}]];
    [stack addArrangedSubview:[self beautyButton:@"选择主页或消息页壁纸" action:^{[self chooseWallpaper];}]];
    [stack addArrangedSubview:[self beautyButton:@"清除自选壁纸" action:^{[NSUserDefaults.standardUserDefaults removeObjectForKey:@"qdn_custom_wallpaper_profile_path"];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"qdn_custom_wallpaper_message_path"];[NSUserDefaults.standardUserDefaults removeObjectForKey:@"dai_v103_custom_wallpaper_path"];for(NSString *role in @[@"profile",@"message"])[NSFileManager.defaultManager removeItemAtPath:[[DAIThemesRootURL() URLByAppendingPathComponent:[NSString stringWithFormat:@"qdn_wallpaper_%@.jpg",role]] path] error:nil];[DAIGlassTheme syncCustomWallpaper];self.beautyStatus.text=@"自选壁纸已清除";}]];
    [stack addArrangedSubview:[self beautyButton:@"底部导航栏隐藏设置" action:^{UIViewController *v=[DAIGlassTheme createBottomBarCleanerSettingsViewController];[self.navigationController pushViewController:v animated:YES];}]];
    [stack addArrangedSubview:[self beautyButton:@"顶部频道隐藏设置" action:^{Class c=NSClassFromString(@"DAITopBarCleaner");SEL s=NSSelectorFromString(@"createSettingsViewController");if(c&&[c respondsToSelector:s]){UIViewController *v=((id(*)(id,SEL))objc_msgSend)(c,s);[self.navigationController pushViewController:v animated:YES];}}]];
    [stack addArrangedSubview:[self beautyButton:@"还原抖音默认外观" action:^{[DAIDouyinSkinManager resetAllSkins];self.beautyStatus.text=@"抖音底栏、玻璃和自选壁纸已还原";}]];
}
- (void)alphaChanged:(UISlider *)s { [NSUserDefaults.standardUserDefaults setDouble:s.value forKey:@"qdn_comment_alpha"]; }
- (void)chooseWallpaper { UIAlertController *a=[UIAlertController alertControllerWithTitle:@"壁纸位置" message:@"选择要设置的抖音页面" preferredStyle:UIAlertControllerStyleActionSheet]; for(NSString *role in @[@"profile",@"message"]) [a addAction:[UIAlertAction actionWithTitle:[role isEqual:@"profile"]?@"个人主页":@"消息列表" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){objc_setAssociatedObject(self,@selector(imagePickerController:didFinishPickingMediaWithInfo:),role,OBJC_ASSOCIATION_COPY_NONATOMIC);UIImagePickerController *p=[UIImagePickerController new];p.delegate=self;p.sourceType=UIImagePickerControllerSourceTypePhotoLibrary;[self presentViewController:p animated:YES completion:nil];}]];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=self.view;a.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width*.5,self.view.bounds.size.height*.5,1,1);[self presentViewController:a animated:YES completion:nil]; }
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info { UIImage *image=info[UIImagePickerControllerOriginalImage]; NSString *role=objc_getAssociatedObject(self,@selector(imagePickerController:didFinishPickingMediaWithInfo:))?:@"profile"; NSString *path=[[DAIThemesRootURL() URLByAppendingPathComponent:[NSString stringWithFormat:@"qdn_wallpaper_%@.jpg",role]] path]; BOOL ok=[UIImageJPEGRepresentation(image,.92) writeToFile:path atomically:YES]; [NSUserDefaults.standardUserDefaults setObject:path forKey:[role isEqual:@"profile"]?@"qdn_custom_wallpaper_profile_path":@"qdn_custom_wallpaper_message_path"]; [picker dismissViewControllerAnimated:YES completion:^{[DAIGlassTheme syncCustomWallpaper]; self.beautyStatus.text=ok?@"自选壁纸已应用":@"壁纸保存失败";}]; }
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {[picker dismissViewControllerAnimated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { if(urls.firstObject)[DAIDouyinSkinManager importZipAtURL:urls.firstObject completion:^(BOOL ok,NSString *m){self.beautyStatus.text=m;}]; }
- (void)refreshCloud { [DAIDouyinSkinManager refreshCloudThemesWithCompletion:^(NSArray<NSDictionary<NSString *,id> *> *themes,NSError *error){ if(error||themes.count==0){self.beautyStatus.text=error.localizedDescription?:@"云端暂时没有皮肤";return;} UIAlertController *a=[UIAlertController alertControllerWithTitle:@"云端服务器皮肤商店" message:@"选择一套皮肤下载并应用" preferredStyle:UIAlertControllerStyleActionSheet]; for(NSDictionary *item in themes){NSString *title=item[@"name"]?:item[@"id"]?:@"Douyin Skin";[a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){NSString *raw=item[@"zip_url"]?:@"";NSURL *u=[NSURL URLWithString:raw];if(u&&!u.scheme){u=[NSURL URLWithString:raw relativeToURL:[NSURL URLWithString:@"http://103.236.77.192:26038"]].absoluteURL;}if(!u)return;[[[NSURLSession sharedSession]downloadTaskWithURL:u completionHandler:^(NSURL *tmp,NSURLResponse *r,NSError *e){NSInteger status=[(NSHTTPURLResponse *)r statusCode];NSError *installError=e;BOOL ok=tmp&&status==200&&[DAIDouyinSkinManager installAndApplySkinZipAtPath:tmp.path themeID:item[@"id"]?:NSUUID.UUID.UUIDString name:title error:&installError];dispatch_async(dispatch_get_main_queue(),^{self.beautyStatus.text=ok?[NSString stringWithFormat:@"已应用 %@",title]:(installError.localizedDescription?:[NSString stringWithFormat:@"下载失败（HTTP %ld）",(long)status]);});}] resume];}]];}[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];a.popoverPresentationController.sourceView=self.view;a.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width*.5,self.view.bounds.size.height*.5,1,1);[self presentViewController:a animated:YES completion:nil];}]; }
@end
@implementation DAIGlassPreviewContainer
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _gradientLayer = [CAGradientLayer layer];
        _gradientLayer.cornerRadius = 18.0;
        _gradientLayer.colors = @[(id)[UIColor colorWithRed:0.14 green:0.19 blue:0.32 alpha:1].CGColor,
                                  (id)[UIColor colorWithRed:0.34 green:0.20 blue:0.12 alpha:1].CGColor,
                                  (id)[UIColor colorWithRed:0.10 green:0.22 blue:0.26 alpha:1].CGColor];
        _gradientLayer.startPoint = CGPointMake(0, 0);
        _gradientLayer.endPoint = CGPointMake(1, 1);
        [self.layer insertSublayer:_gradientLayer atIndex:0];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.gradientLayer.frame = CGRectInset(self.bounds, 16.0, 10.0);
}
@end

@interface DAIGlassSettingsVC : UITableViewController
@property (nonatomic, strong) UIVisualEffectView *previewGlass;
@property (nonatomic, strong) UILabel *previewTitleLabel;
@property (nonatomic, strong) UILabel *previewSubLabel;
@property (nonatomic, strong) CAGradientLayer *previewGradientLayer;
@end

@implementation DAIGlassSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"琉璃液态主题";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self buildLivePreviewHeader];
}

- (void)buildLivePreviewHeader {
    CGFloat w = MAX(1.0, self.tableView.bounds.size.width);
    DAIGlassPreviewContainer *container = [[DAIGlassPreviewContainer alloc] initWithFrame:CGRectMake(0, 0, w, 126.0)];
    container.backgroundColor = [UIColor clearColor];
    self.previewGradientLayer = container.gradientLayer;

    DAIConfig *cfg = [DAIConfig shared];
    UIVisualEffectView *gv = [DAIGlassTheme makeGlassEffectViewWithCornerRadius:16.0 style:cfg.glassMaterialStyle];
    gv.frame = CGRectMake(28.0, 22.0, w - 56.0, 82.0);
    gv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [container addSubview:gv];
    self.previewGlass = gv;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 16.0, gv.bounds.size.width - 32.0, 24.0)];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    t.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    t.textColor = [UIColor whiteColor];
    [gv.contentView addSubview:t];
    self.previewTitleLabel = t;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 44.0, gv.bounds.size.width - 32.0, 20.0)];
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    sub.textColor = [UIColor colorWithWhite:0.92 alpha:0.85];
    [gv.contentView addSubview:sub];
    self.previewSubLabel = sub;

    self.tableView.tableHeaderView = container;
    [self updateLivePreview];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (!header || width <= 0.0) return;
    if (fabs(header.frame.size.width - width) > 0.5) {
        CGRect f = header.frame;
        f.size.width = width;
        header.frame = f;
        self.tableView.tableHeaderView = header;
    }
    self.previewGradientLayer.frame = CGRectMake(16.0, 10.0, MAX(0.0, width - 32.0), 106.0);
    self.previewGlass.frame = CGRectMake(28.0, 22.0, MAX(0.0, width - 56.0), 82.0);
    self.previewTitleLabel.frame = CGRectMake(16.0, 16.0, MAX(0.0, self.previewGlass.bounds.size.width - 32.0), 24.0);
    self.previewSubLabel.frame = CGRectMake(16.0, 44.0, MAX(0.0, self.previewGlass.bounds.size.width - 32.0), 20.0);
}

- (void)updateLivePreview {
    DAIConfig *cfg = [DAIConfig shared];
    self.previewGlass.effect = DAIGlassCreateEffect(cfg.glassMaterialStyle);
    self.previewGlass.alpha = (CGFloat)MAX(0.15, MIN(0.95, cfg.glassOpacityLevel));
    NSString *engine = [DAIGlassTheme supportsNativeLiquidGlass] ? @"iOS 原生 UIGlassEffect 液态引擎" : @"光学磨砂玻璃引擎";
    self.previewTitleLabel.text = cfg.glassThemeEnabled ? @"✦ 琉璃液态材质 · 实时预览" : @"琉璃液态主题（未开启）";
    self.previewSubLabel.text = [NSString stringWithFormat:@"%@ · 透明度 %.0f%%", engine, cfg.glassOpacityLevel * 100.0];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"液态玻璃总控与底栏联动";
    if (section == 1) return @"材质风格与通透度";
    return @"覆盖范围";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"在 iOS 26/27 设备上自动启用原生 UIGlassEffect，低版本自动降级为光学磨砂；建议同时开启「首页全屏透明底栏联动」。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"启用琉璃液态主题";
            cell.detailTextLabel.text = [DAIGlassTheme supportsNativeLiquidGlass] ? @"已检测到原生液态玻璃 API" : @"自动使用光学磨砂质感";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassThemeEnabled target:self action:@selector(toggleMaster:)];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"底栏悬浮液态药丸";
            cell.detailTextLabel.text = @"抖音底部导航栏改为悬浮圆角液态玻璃条";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassTabBarEnabled target:self action:@selector(toggleTabBarPill:)];
        } else {
            cell.textLabel.text = @"首页全屏透明底栏联动";
            cell.detailTextLabel.text = @"视频画面铺满底栏下方，文案与进度条稳居上方";
            cell.accessoryView = [DAITheme amberSwitchOn:cfg.playbackHomeFullscreen target:self action:@selector(toggleFullscreenTabBar:)];
        }
        return cell;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"液态材质风格";
            NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
            NSInteger idx = MAX(0, MIN(3, cfg.glassMaterialStyle));
            cell.detailTextLabel.text = styles[(NSUInteger)idx];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"明暗外观模式";
            NSArray *modes = @[@"跟随系统", @"浅色通透", @"深色琉璃"];
            NSInteger idx = MAX(0, MIN(2, cfg.glassAppearanceMode));
            cell.detailTextLabel.text = modes[(NSUInteger)idx];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = [NSString stringWithFormat:@"玻璃不透明度 %.0f%%", cfg.glassOpacityLevel * 100.0];
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150.0, 32.0)];
        slider.minimumValue = 0.20f;
        slider.maximumValue = 0.95f;
        slider.value = (float)cfg.glassOpacityLevel;
        slider.minimumTrackTintColor = [DAITheme amberAccent];
        [slider addTarget:self action:@selector(opacityChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.row == 0) {
        cell.textLabel.text = @"消息页液态氛围";
        cell.detailTextLabel.text = @"对私信/消息列表应用柔和通透层次";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassMessagePageEnabled target:self action:@selector(toggleMsgGlass:)];
    } else {
        cell.textLabel.text = @"个人主页液态氛围";
        cell.detailTextLabel.text = @"对个人主页卡片与工具条应用琉璃质感";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.glassProfilePageEnabled target:self action:@selector(toggleProfGlass:)];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 0) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择液态材质风格" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
        for (NSInteger i = 0; i < (NSInteger)styles.count; i++) {
            [sheet addAction:[UIAlertAction actionWithTitle:styles[(NSUInteger)i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].glassMaterialStyle = i;
                [DAIGlassTheme refreshAllVisibleTargets];
                [self updateLivePreview];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择明暗外观模式" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *modes = @[@"跟随系统", @"浅色通透", @"深色琉璃"];
        for (NSInteger i = 0; i < (NSInteger)modes.count; i++) {
            [sheet addAction:[UIAlertAction actionWithTitle:modes[(NSUInteger)i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].glassAppearanceMode = i;
                [DAIGlassTheme refreshAllVisibleTargets];
                [self updateLivePreview];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
    }
}

- (void)toggleMaster:(UISwitch *)sw {
    [DAIConfig shared].glassThemeEnabled = sw.on;
    if (sw.on) [DAIGlassTheme installIfEnabled];
    [DAIGlassTheme refreshAllVisibleTargets];
    [self updateLivePreview];
}

- (void)toggleTabBarPill:(UISwitch *)sw {
    [DAIConfig shared].glassTabBarEnabled = sw.on;
    if (sw.on && ![DAIConfig shared].glassThemeEnabled) {
        [DAIConfig shared].glassThemeEnabled = YES;
        [DAIGlassTheme installIfEnabled];
    }
    [DAIGlassTheme refreshAllVisibleTargets];
    [self updateLivePreview];
    [self.tableView reloadData];
}

- (void)toggleFullscreenTabBar:(UISwitch *)sw {
    [DAIConfig shared].playbackHomeFullscreen = sw.on;
    [DAIPlaybackEnhance syncLiveUIWithConfig];
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleMsgGlass:(UISwitch *)sw {
    [DAIConfig shared].glassMessagePageEnabled = sw.on;
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleProfGlass:(UISwitch *)sw {
    [DAIConfig shared].glassProfilePageEnabled = sw.on;
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)opacityChanged:(UISlider *)slider {
    [DAIConfig shared].glassOpacityLevel = slider.value;
    [self updateLivePreview];
    [DAIGlassTheme refreshAllVisibleTargets];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:1]];
    if (cell) {
        cell.textLabel.text = [NSString stringWithFormat:@"玻璃不透明度 %.0f%%", slider.value * 100.0];
    }
}

@end

#pragma mark - Custom Profile Stats Settings Controller

@interface DAICustomProfileStatsVC : UITableViewController
@end

@implementation DAICustomProfileStatsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"主页数据自定义";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"开关（仅影响本机显示）";
    if (section == 1) return @"自定义获赞 / 关注 / 粉丝 / 灯牌";
    return @"更多资料模拟";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) return @"填写纯数字（如 128000），修改后切回「我」主页即可生效，不影响服务器真实数据。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 4;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"启用主页数据自定义";
        cell.detailTextLabel.text = @"原生替换本人主页获赞、关注、粉丝数";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.customProfileStatsEnabled target:self action:@selector(toggleStats:)];
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"获赞数";
            cell.detailTextLabel.text = cfg.customProfileLikesText.length > 0 ? cfg.customProfileLikesText : @"未设置";
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"关注数";
            cell.detailTextLabel.text = cfg.customProfileFollowingText.length > 0 ? cfg.customProfileFollowingText : @"未设置";
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"粉丝数";
            cell.detailTextLabel.text = cfg.customProfileFollowersText.length > 0 ? cfg.customProfileFollowersText : @"未设置";
        } else {
            cell.textLabel.text = @"粉丝团灯牌等级";
            cell.detailTextLabel.text = cfg.customProfileFanLevel > 0 ? [NSString stringWithFormat:@"Lv.%ld", (long)cfg.customProfileFanLevel] : @"原版";
        }
    } else {
        cell.textLabel.text = @"打开完整「伪装主页」资料编辑器";
        cell.detailTextLabel.text = @"昵称 / 抖音号 / 简介 / IP / 头像";
    }
    return cell;
}

- (void)toggleStats:(UISwitch *)sw {
    [DAIConfig shared].customProfileStatsEnabled = sw.on;
    [DAIJokerProfile syncWithConfig];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2) {
        [DAIJokerProfile promptTargetInputFromViewController:self onActivated:nil];
        return;
    }
    if (indexPath.section != 1) return;
    DAIConfig *cfg = [DAIConfig shared];
    NSArray *titles = @[@"设置获赞数", @"设置关注数", @"设置粉丝数", @"设置粉丝团等级（0=原版, 1~99）"];
    NSArray *curVals = @[
        cfg.customProfileLikesText ?: @"",
        cfg.customProfileFollowingText ?: @"",
        cfg.customProfileFollowersText ?: @"",
        cfg.customProfileFanLevel > 0 ? [NSString stringWithFormat:@"%ld", (long)cfg.customProfileFanLevel] : @""
    ];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:titles[(NSUInteger)indexPath.row]
                                                                message:@"请输入纯数字，留空则恢复原版显示。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeNumberPad;
        tf.text = curVals[(NSUInteger)indexPath.row];
        tf.placeholder = @"例如 88888";
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *val = [al.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (indexPath.row == 0) cfg.customProfileLikesText = val;
        else if (indexPath.row == 1) cfg.customProfileFollowingText = val;
        else if (indexPath.row == 2) cfg.customProfileFollowersText = val;
        else cfg.customProfileFanLevel = MAX(0, MIN(99, [val integerValue]));
        if (val.length > 0 && !cfg.customProfileStatsEnabled) {
            cfg.customProfileStatsEnabled = YES;
        }
        [DAIJokerProfile syncWithConfig];
        [self.tableView reloadData];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

@end

#pragma mark - Bottom Navigation Bar Cleaner Settings Controller

@interface DAIBottomBarCleanerSettingsVC : UITableViewController
@end

@implementation DAIBottomBarCleanerSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"底栏按钮隐藏";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"底栏净化总控" : @"选择要隐藏的底部按钮（自动均分剩余间距）";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return [NSString stringWithFormat:@"永久保护「首页」与「我」防止误藏。\n当前底栏实测：%@", [DAIGlassTheme bottomBarDiagnosticSnapshot]];
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : 7;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 0) {
        cell.textLabel.text = @"启用底部导航栏净化";
        cell.detailTextLabel.text = @"开启后下方勾选的底栏按钮实时隐藏并重排";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarCleanerEnabled target:self action:@selector(toggleMaster:)];
        return cell;
    }
    if (indexPath.row == 0) {
        cell.textLabel.text = @"隐藏「商城」按钮";
        cell.detailTextLabel.text = @"移除底栏电商商城入口";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideShop target:self action:@selector(toggleShop:)];
    } else if (indexPath.row == 1) {
        cell.textLabel.text = @"隐藏「同城 / 团购」按钮";
        cell.detailTextLabel.text = @"移除同城或团购底栏入口";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideNearby target:self action:@selector(toggleNearby:)];
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"隐藏「朋友」按钮";
        cell.detailTextLabel.text = @"移除底栏朋友 Tab";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideFriends target:self action:@selector(toggleFriends:)];
    } else if (indexPath.row == 3) {
        cell.textLabel.text = @"隐藏中间「+ 拍摄」按钮";
        cell.detailTextLabel.text = @"隐藏发布拍摄加号，防止刷视频误触打开相机";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideShootPlus target:self action:@selector(togglePlus:)];
    } else if (indexPath.row == 4) {
        cell.textLabel.text = @"隐藏「消息」按钮";
        cell.detailTextLabel.text = @"纯刷视频模式下可隐藏私信 Tab";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideMessage target:self action:@selector(toggleMsg:)];
    } else if (indexPath.row == 5) {
        cell.textLabel.text = @"隐藏底栏未读红点与角标";
        cell.detailTextLabel.text = @"清理底栏所有红点提示";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarHideRedDot target:self action:@selector(toggleRedDot:)];
    } else {
        cell.textLabel.text = @"替换为清晰简洁的底栏图标";
        cell.detailTextLabel.text = @"仅替换识别到的 41.6.0 底栏按钮图标";
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.bottomBarReplaceIcons target:self action:@selector(toggleIcons:)];
    }
    return cell;
}

- (void)applyAndReload {
    [DAIGlassTheme installIfEnabled];
    [DAIGlassTheme refreshAllVisibleTargets];
}

- (void)toggleMaster:(UISwitch *)sw { [DAIConfig shared].bottomBarCleanerEnabled = sw.on; [self applyAndReload]; }
- (void)toggleShop:(UISwitch *)sw { [DAIConfig shared].bottomBarHideShop = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleNearby:(UISwitch *)sw { [DAIConfig shared].bottomBarHideNearby = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleFriends:(UISwitch *)sw { [DAIConfig shared].bottomBarHideFriends = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)togglePlus:(UISwitch *)sw { [DAIConfig shared].bottomBarHideShootPlus = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleMsg:(UISwitch *)sw { [DAIConfig shared].bottomBarHideMessage = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleRedDot:(UISwitch *)sw { [DAIConfig shared].bottomBarHideRedDot = sw.on; if (sw.on) [DAIConfig shared].bottomBarCleanerEnabled = YES; [self applyAndReload]; [self.tableView reloadData]; }
- (void)toggleIcons:(UISwitch *)sw { [DAIConfig shared].bottomBarReplaceIcons = sw.on; [self applyAndReload]; [self.tableView reloadData]; }

@end

#pragma mark - DAIGlassTheme Public Implementation

@implementation DAIGlassTheme

+ (BOOL)supportsNativeLiquidGlass {
    return NSClassFromString(@"UIGlassEffect") != Nil;
}

+ (UIVisualEffectView *)makeGlassEffectViewWithCornerRadius:(CGFloat)radius style:(NSInteger)materialStyle {
    UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:DAIGlassCreateEffect(materialStyle)];
    ev.contentView.backgroundColor = [UIColor colorWithRed:0.085 green:0.095 blue:0.128 alpha:0.86];
    ev.layer.cornerRadius = radius;
    ev.layer.masksToBounds = YES;
    ev.layer.borderWidth = 0.8;
    ev.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    return ev;
}

+ (void)applyGlassSurfaceToView:(UIView *)view cornerRadius:(CGFloat)radius {
    if (!view) return;
    UIView *existing = [view viewWithTag:kDAIGlassSurfaceTag];
    if (existing) [existing removeFromSuperview];
    UIVisualEffectView *gv = [self makeGlassEffectViewWithCornerRadius:radius style:[DAIConfig shared].glassMaterialStyle];
    gv.tag = kDAIGlassSurfaceTag;
    gv.frame = view.bounds;
    gv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gv.userInteractionEnabled = NO;
    [view insertSubview:gv atIndex:0];
}

+ (void)installIfEnabled {
    DAIGlassInitOnce();
    static dispatch_once_t resetObserverToken;
    dispatch_once(&resetObserverToken, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:@"QDNResetAllUIAndSkinsNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            if(gResettingSkins)return;
            gResettingSkins=YES;
            NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
            [defaults removeObjectForKey:@"qdn_active_douyin_skin_id"];
            [defaults removeObjectForKey:@"qdn_glass_preset_id"];
            [defaults removeObjectForKey:@"qdn_comment_alpha"];
            [defaults removeObjectForKey:@"qdn_custom_wallpaper_profile_path"];
            [defaults removeObjectForKey:@"qdn_custom_wallpaper_message_path"];
            [defaults removeObjectForKey:@"dai_v103_custom_wallpaper_path"];
            for(NSString *role in @[@"profile",@"message"]) [NSFileManager.defaultManager removeItemAtPath:[[DAIThemesRootURL() URLByAppendingPathComponent:[NSString stringWithFormat:@"qdn_wallpaper_%@.jpg",role]] path] error:nil];
            [DAIConfig shared].glassThemeEnabled=NO;
            [DAIConfig shared].glassTabBarEnabled=NO;
            [DAIGlassTheme refreshAllVisibleTargets];
            [DAIGlassTheme syncCustomWallpaper];
            gResettingSkins=NO;
        }];
    });
    [self syncCustomWallpaper];
    if (gDAIGlassHooksInstalled) {
        [self refreshAllVisibleTargets];
        return;
    }
    gDAIGlassHooksInstalled = YES;
    NSInteger hooked = 0;
    NSArray<NSString *> *barClasses = NSClassFromString(@"AWENormalModeTabBar") ? @[@"AWENormalModeTabBar"] : @[@"AWETabBar"];
    for (NSString *clsName in barClasses) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        IMP prevLayout = DAISafeSwizzleAllowInherited(cls, @selector(layoutSubviews), NO, 'v', "", (IMP)DAI_Hook_GlassTabBarLayout);
        if (prevLayout) {
            gOrigDAIGlassTabBarLayoutByClass[NSStringFromClass(cls)] = [NSValue valueWithPointer:prevLayout];
            hooked++;
        }
        IMP prevDidMove = DAISafeSwizzleAllowInherited(cls, @selector(didMoveToWindow), NO, 'v', "", (IMP)DAI_Hook_GlassTabBarDidMove);
        if (prevDidMove) {
            gOrigDAIGlassTabBarDidMoveByClass[NSStringFromClass(cls)] = [NSValue valueWithPointer:prevDidMove];
            hooked++;
        }
    }
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"琉璃液态主题挂载完成（命中 %ld 项，原生玻璃=%@）",
                                   (long)hooked, [self supportsNativeLiquidGlass] ? @"YES" : @"NO"]];
    [self refreshAllVisibleTargets];
}

+ (void)refreshAllVisibleTargets {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAIGlassInitOnce();
        for (UIView *tb in [gDAIGlassTabBars allObjects]) {
            DAIGlassUpdateTabBarAppearance(tb);
            [tb setNeedsLayout];
        }
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        Class tab1 = NSClassFromString(@"AWENormalModeTabBar");
        Class tab2 = NSClassFromString(@"AWETabBar");
        if (win && (tab1 || tab2)) {
            NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:win];
            while (queue.count > 0) {
                UIView *cur = queue.firstObject;
                [queue removeObjectAtIndex:0];
                if ((tab1 && [cur isKindOfClass:tab1]) || (tab2 && [cur isKindOfClass:tab2])) {
                    [gDAIGlassTabBars addObject:cur];
                    DAIGlassUpdateTabBarAppearance(cur);
                }
                if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
            }
        }
    });
}

+ (void)syncCustomWallpaper {
    DAIGlassInitOnce();
    // Explicitly swizzle only the three observed top-level page classes. Direct-only
    // swizzling prevents a child hook from chaining back into a hooked parent hook.
    NSArray<NSString *> *names = @[@"AWEUserHomeViewControllerV2", @"AWEIMMessageListViewController", @"IESIMMessageListViewController"];
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls || ![cls isSubclassOfClass:[UIViewController class]] || gOrigDAIWallpaperLayoutByClass[name]) continue;
        IMP prev = DAISafeSwizzle(cls, @selector(viewDidLayoutSubviews), NO, 'v', "", (IMP)DAI_Hook_HostWallpaperViewDidLayout);
        if (prev) gOrigDAIWallpaperLayoutByClass[name] = [NSValue valueWithPointer:prev];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [DAIVideoExtractor activeKeyWindow];
        if (!window) return;
        NSMutableArray<UIViewController *> *queue = [NSMutableArray array];
        if (window.rootViewController) [queue addObject:window.rootViewController];
        while (queue.count > 0) {
            UIViewController *vc = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if (DAIWallpaperRoleForClassName(NSStringFromClass([vc class]))) DAIApplyCustomWallpaperToViewController(vc);
            if (vc.presentedViewController) [queue addObject:vc.presentedViewController];
            if ([vc isKindOfClass:[UINavigationController class]]) [queue addObjectsFromArray:((UINavigationController *)vc).viewControllers];
            if ([vc isKindOfClass:[UITabBarController class]]) [queue addObjectsFromArray:((UITabBarController *)vc).viewControllers ?: @[]];
        }
    });
}

+ (NSString *)summaryTextForCurrentConfig {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.glassThemeEnabled) return @"未开启 · 支持原生液态玻璃与悬浮药丸底栏";
    NSArray *styles = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
    NSString *st = styles[(NSUInteger)MAX(0, MIN(3, cfg.glassMaterialStyle))];
    return [NSString stringWithFormat:@"已开启 · %@%@", st, cfg.glassTabBarEnabled ? @" · 液态药丸底栏" : @""];
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIGlassSettingsVC alloc] init];
}

+ (UIViewController *)createCustomProfileStatsViewController {
    return [[DAICustomProfileStatsVC alloc] init];
}

+ (NSString *)customProfileStatsSummaryText {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.customProfileStatsEnabled) return @"未开启 · 自定义本人获赞/关注/粉丝/灯牌";
    return [NSString stringWithFormat:@"已开启 · 粉丝 %@ · 获赞 %@",
            cfg.customProfileFollowersText.length > 0 ? cfg.customProfileFollowersText : @"原版",
            cfg.customProfileLikesText.length > 0 ? cfg.customProfileLikesText : @"原版"];
}

+ (UIViewController *)createBottomBarCleanerSettingsViewController {
    return [[DAIBottomBarCleanerSettingsVC alloc] init];
}

+ (NSString *)bottomBarCleanerSummaryText {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.bottomBarCleanerEnabled) return @"未开启 · 可隐藏商城/同城/朋友/+拍摄/消息/红点";
    NSMutableArray *parts = [NSMutableArray array];
    if (cfg.bottomBarHideShop) [parts addObject:@"商城"];
    if (cfg.bottomBarHideNearby) [parts addObject:@"同城"];
    if (cfg.bottomBarHideFriends) [parts addObject:@"朋友"];
    if (cfg.bottomBarHideShootPlus) [parts addObject:@"+拍摄"];
    if (cfg.bottomBarHideMessage) [parts addObject:@"消息"];
    if (cfg.bottomBarHideRedDot) [parts addObject:@"红点"];
    return parts.count > 0
        ? [NSString stringWithFormat:@"已隐藏：%@", [parts componentsJoinedByString:@" / "]]
        : (cfg.bottomBarReplaceIcons ? @"已开启 · 已替换识别到的底栏图标" : @"已开启 · 请选择要隐藏或替换的底栏项");
}

+ (NSString *)bottomBarDiagnosticSnapshot {
    return gDAILastBottomBarSnapshot ?: @"尚未检测到 AWENormalModeTabBar 布局";
}

@end
