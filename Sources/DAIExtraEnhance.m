#import "DAIExtraEnhance.h"
#import "DAIAuthorGate.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIDiagnosticLog.h"
#import "DAIVideoExtractor.h"
#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL gDAIExtraInstalled = NO;
static NSMutableArray<NSString *> *gDAIExtraHookLogs = nil;
static IMP gOrig_UIPasteboard_SetString = NULL;
static IMP gOrig_UIVC_ViewDidAppear = NULL;
static const char kDAICommentLPAttachedKey = 0;

static void DAIExtraLogNode(NSString *group, NSString *clsName, NSString *selName, BOOL ok, NSString * _Nullable note) {
    if (!gDAIExtraHookLogs) gDAIExtraHookLogs = [NSMutableArray array];
    NSString *line = [NSString stringWithFormat:@"%@ [%@] %@.%@%@",
                      ok ? @"✅" : @"⚪",
                      group,
                      clsName,
                      selName,
                      note.length > 0 ? [NSString stringWithFormat:@" (%@)", note] : @""];
    [gDAIExtraHookLogs addObject:line];
}

#pragma mark - 1. Comment Copy Strip @Mention Prefix

static NSString *DAIStripLeadingAtMentionIfNeeded(NSString *raw) {
    if (![DAIConfig shared].commentCopyStripAt || ![raw isKindOfClass:[NSString class]] || raw.length < 3) {
        return raw;
    }
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![trimmed hasPrefix:@"@"]) return raw;
    NSRange spaceRange = [trimmed rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" :：\t\n"]];
    if (spaceRange.location != NSNotFound && spaceRange.location > 1 && spaceRange.location < 28 && spaceRange.location + 1 < trimmed.length) {
        NSString *rest = [[trimmed substringFromIndex:spaceRange.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (rest.length > 0) return rest;
    }
    return raw;
}

static void DAI_Hook_Pasteboard_SetString(id self, SEL _cmd, NSString *str) {
    if (!gOrig_UIPasteboard_SetString) return;
    NSString *finalStr = DAIStripLeadingAtMentionIfNeeded(str);
    ((void (*)(id, SEL, NSString *))gOrig_UIPasteboard_SetString)(self, _cmd, finalStr);
}

#pragma mark - 2. Block Douyin Official Version Update Prompt

static void DAI_Hook_BlockUpdateVoid0(id self, SEL _cmd) {
    if ([DAIConfig shared].blockDouyinUpdateEnabled) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void DAI_Hook_BlockUpdateVoid1(id self, SEL _cmd, id arg1) {
    if ([DAIConfig shared].blockDouyinUpdateEnabled) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg1);
}

static void DAI_Hook_BlockUpdateVoid2(id self, SEL _cmd, id arg1, id arg2) {
    if ([DAIConfig shared].blockDouyinUpdateEnabled) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, arg1, arg2);
}

#pragma mark - 3. Privacy: Block Read Receipt & Typing Indicator

static void DAI_Hook_BlockReadReceiptVoid1(id self, SEL _cmd, id arg1) {
    if ([DAIConfig shared].privacyBlockReadReceipt) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg1);
}

static void DAI_Hook_BlockReadReceiptVoid2(id self, SEL _cmd, id arg1, id arg2) {
    if ([DAIConfig shared].privacyBlockReadReceipt) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, arg1, arg2);
}

static BOOL DAIExtraInstallReadReceiptModeHook(Class cls) {
    SEL selector = NSSelectorFromString(@"markAllMessagesAsReadWithMode:completion:");
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 4) return NO;
    char ret[16] = {0}, modeType[16] = {0}, completionType[16] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    method_getArgumentType(method, 2, modeType, sizeof(modeType));
    method_getArgumentType(method, 3, completionType, sizeof(completionType));
    if (ret[0] != 'v' || (completionType[0] != '@' && completionType[0] != '#')) return NO;
    char modeCode = modeType[0];
    __block IMP original = NULL;
    IMP replacement = NULL;
    if (modeCode == 'q' || modeCode == 'Q' || modeCode == 'l' || modeCode == 'L') {
        replacement = imp_implementationWithBlock(^(id self, NSInteger mode, id completion) {
            if ([DAIConfig shared].privacyBlockReadReceipt) return;
            if (original) ((void (*)(id, SEL, NSInteger, id))original)(self, selector, mode, completion);
        });
    } else if (modeCode == 'i' || modeCode == 'I' || modeCode == 's' || modeCode == 'S') {
        replacement = imp_implementationWithBlock(^(id self, int mode, id completion) {
            if ([DAIConfig shared].privacyBlockReadReceipt) return;
            if (original) ((void (*)(id, SEL, int, id))original)(self, selector, mode, completion);
        });
    } else if (modeCode == 'B' || modeCode == 'c' || modeCode == 'C') {
        replacement = imp_implementationWithBlock(^(id self, BOOL mode, id completion) {
            if ([DAIConfig shared].privacyBlockReadReceipt) return;
            if (original) ((void (*)(id, SEL, BOOL, id))original)(self, selector, mode, completion);
        });
    } else {
        return NO;
    }
    IMP prior = DAISafeSwizzleAllowInherited(cls, selector, NO, 'v', modeCode == 'B' || modeCode == 'c' || modeCode == 'C' ? "B@" : "q@", replacement);
    if (prior) original = prior; else imp_removeBlock(replacement);
    if (prior) {
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"TIMXOConversation 读回执 mode ABI：%@ (%s)", NSStringFromClass(cls), method_getTypeEncoding(method) ?: "?"]];
    }
    return prior != NULL;
}

static void DAI_Hook_BlockTypingVoid0(id self, SEL _cmd) {
    if ([DAIConfig shared].privacyHideTypingStatus) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void DAI_Hook_BlockTypingVoid1(id self, SEL _cmd, id arg1) {
    if ([DAIConfig shared].privacyHideTypingStatus) return;
    IMP orig = DAISafeOrigIMP([self class], _cmd, NO);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg1);
}

#pragma mark - 4. Comment Image / Sticker Watermark-Free Saver (Supports Static & Animated GIF/WebP)

static id DAIExtraKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    SEL s = NSSelectorFromString(key);
    if (![obj respondsToSelector:s]) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DAIExtraExtractURLFromImageView(UIImageView *iv) {
    if (!iv) return nil;
    for (NSString *k in @[@"bd_webImageURL", @"yy_imageURL", @"sd_imageURL", @"imageURL", @"currentImageURL", @"url"]) {
        id v = DAIExtraKVC(iv, k);
        if ([v isKindOfClass:[NSURL class]] && [[(NSURL *)v absoluteString] hasPrefix:@"http"]) {
            return [(NSURL *)v absoluteString];
        }
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v hasPrefix:@"http"]) {
            return (NSString *)v;
        }
    }
    return nil;
}

static NSData *DAIExtraExtractRawDataFromImageView(UIImageView *iv) {
    if (!iv) return nil;
    // 支持 BDImage / YYImage 动图原始字节数据（保留 GIF/WebP 动效）
    UIImage *img = iv.image;
    if (img) {
        for (NSString *k in @[@"animatedImageData", @"bd_imageData", @"rawData", @"imageData"]) {
            id d = DAIExtraKVC(img, k);
            if ([d isKindOfClass:[NSData class]] && [(NSData *)d length] > 100) return (NSData *)d;
        }
    }
    for (NSString *k in @[@"animatedImageData", @"imageData"]) {
        id d = DAIExtraKVC(iv, k);
        if ([d isKindOfClass:[NSData class]] && [(NSData *)d length] > 100) return (NSData *)d;
    }
    return nil;
}

static void DAIExtraShowSaveToast(NSString *msg, BOOL isSuccess) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = msg;
        lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        lbl.textColor = [UIColor whiteColor];
        lbl.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.15 alpha:0.92];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.layer.cornerRadius = 13.0;
        lbl.layer.masksToBounds = YES;
        lbl.layer.borderWidth = 0.8;
        lbl.layer.borderColor = (isSuccess ? [DAITheme emeraldAccent] : [DAITheme coralDanger]).CGColor;
        CGSize sz = [lbl sizeThatFits:CGSizeMake(win.bounds.size.width - 56.0, 44.0)];
        CGFloat w = MIN(win.bounds.size.width - 36.0, MAX(170.0, ceil(sz.width) + 28.0));
        CGFloat h = MAX(36.0, ceil(sz.height) + 14.0);
        CGFloat y = win.safeAreaInsets.top + 52.0;
        lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y - 8.0, w, h);
        lbl.alpha = 0.0;
        [win addSubview:lbl];
        [UIView animateWithDuration:0.2 animations:^{
            lbl.alpha = 1.0;
            lbl.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), y, w, h);
        } completion:^(__unused BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.2 animations:^{ lbl.alpha = 0.0; } completion:^(__unused BOOL f2) { [lbl removeFromSuperview]; }];
            });
        }];
    });
}

static void DAIExtraSaveDataOrImageToPhotos(NSData * _Nullable rawData, UIImage * _Nullable fallbackImg, BOOL shareInstead) {
    if (shareInstead) {
        NSData *outData = rawData ?: (fallbackImg ? UIImagePNGRepresentation(fallbackImg) : nil);
        if (!outData) {
            DAIExtraShowSaveToast(@"未获取到图片数据", NO);
            return;
        }
        NSString *ext = @"png";
        const uint8_t *b = (const uint8_t *)outData.bytes;
        if (outData.length >= 4) {
            if (b[0] == 'G' && b[1] == 'I' && b[2] == 'F') ext = @"gif";
            else if (b[0] == 0xFF && b[1] == 0xD8) ext = @"jpg";
            else if (b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F') ext = @"webp";
        }
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"comment_media_%u.%@", arc4random(), ext]];
        [outData writeToFile:path atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *top = [DAIVideoExtractor topMostViewController];
            if (!top) return;
            UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            avc.popoverPresentationController.sourceView = top.view;
            [top presentViewController:avc animated:YES completion:nil];
        });
        return;
    }

    void (^doSave)(void) = ^{
        if (rawData.length > 100) {
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                PHAssetCreationRequest *cr = [PHAssetCreationRequest creationRequestForAsset];
                [cr addResourceWithType:PHAssetResourceTypePhoto data:rawData options:nil];
            } completionHandler:^(BOOL ok, __unused NSError * _Nullable err) {
                if (ok) {
                    DAIExtraShowSaveToast(@"✅ 评论原图/表情包已无水印存入相册", YES);
                } else if (fallbackImg) {
                    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                        [PHAssetChangeRequest creationRequestForAssetFromImage:fallbackImg];
                    } completionHandler:^(BOOL ok2, __unused NSError * _Nullable err2) {
                        DAIExtraShowSaveToast(ok2 ? @"✅ 评论图片已存入相册" : @"❌ 保存相册失败", ok2);
                    }];
                } else {
                    DAIExtraShowSaveToast(@"❌ 保存相册失败", NO);
                }
            }];
        } else if (fallbackImg) {
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                [PHAssetChangeRequest creationRequestForAssetFromImage:fallbackImg];
            } completionHandler:^(BOOL ok, __unused NSError * _Nullable err) {
                DAIExtraShowSaveToast(ok ? @"✅ 评论图片已存入相册" : @"❌ 保存相册失败", ok);
            }];
        } else {
            DAIExtraShowSaveToast(@"未提取到图片", NO);
        }
    };

    if (@available(iOS 14, *)) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
            if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) doSave();
            else DAIExtraShowSaveToast(@"❌ 请在系统设置开启抖音相册权限", NO);
        }];
    } else {
        [PHPhotoLibrary requestAuthorization:^(PHAuthorizationStatus status) {
            if (status == PHAuthorizationStatusAuthorized) doSave();
            else DAIExtraShowSaveToast(@"❌ 请在系统设置开启抖音相册权限", NO);
        }];
    }
}

@interface DAICommentMediaLPHandler : NSObject
+ (instancetype)shared;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gr;
@end

@implementation DAICommentMediaLPHandler

+ (instancetype)shared {
    static DAICommentMediaLPHandler *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [[DAICommentMediaLPHandler alloc] init]; });
    return inst;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    if (![DAIConfig shared].commentMediaSaveEnabled || ![DAIAuthorGate isUnlocked]) return;
    UIView *v = gr.view;
    if (![v isKindOfClass:[UIImageView class]]) return;
    UIImageView *iv = (UIImageView *)v;
    NSString *urlStr = DAIExtraExtractURLFromImageView(iv);
    NSData *rawData = DAIExtraExtractRawDataFromImageView(iv);
    UIImage *img = iv.image;
    if (!img && urlStr.length == 0 && rawData.length == 0) return;

    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"评论区图片 / 表情包无水印保存"
                                                                   message:(urlStr.length > 0 ? @"已捕获无水印原图地址（支持动图）" : @"已捕获清晰图像数据")
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    void (^fetchAndSave)(BOOL) = ^(BOOL shareOnly) {
        if (rawData.length > 100) {
            DAIExtraSaveDataOrImageToPhotos(rawData, img, shareOnly);
            return;
        }
        if (urlStr.length > 0) {
            NSURL *u = [NSURL URLWithString:urlStr];
            if (u) {
                NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
                cfg.protocolClasses = @[];
                NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
                [[sess dataTaskWithURL:u completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
                    [sess finishTasksAndInvalidate];
                    if (!err && data.length > 100) {
                        DAIExtraSaveDataOrImageToPhotos(data, img, shareOnly);
                    } else {
                        DAIExtraSaveDataOrImageToPhotos(nil, img, shareOnly);
                    }
                }] resume];
                return;
            }
        }
        DAIExtraSaveDataOrImageToPhotos(nil, img, shareOnly);
    };

    [sheet addAction:[UIAlertAction actionWithTitle:@"📥 无水印保存到相册" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        fetchAndSave(NO);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📤 系统分享 / 存 GIF 原文件" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        fetchAndSave(YES);
    }]];
    if (urlStr.length > 0) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"📋 复制原图链接" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = urlStr;
            DAIExtraShowSaveToast(@"✅ 原图链接已复制", YES);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = iv;
    sheet.popoverPresentationController.sourceRect = iv.bounds;
    [top presentViewController:sheet animated:YES completion:nil];
}

@end

static void DAIExtraAttachCommentLPToImageViewsInView(UIView *root, NSInteger depth) {
    if (!root || depth > 8) return;
    if ([root isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)root;
        CGFloat w = iv.bounds.size.width;
        CGFloat h = iv.bounds.size.height;
        // 排除小头像/小图标，命中评论大图、表情包与全屏图片预览
        if (w >= 54.0 && h >= 54.0 && !objc_getAssociatedObject(iv, &kDAICommentLPAttachedKey)) {
            NSString *clsLow = NSStringFromClass([iv class]).lowercaseString;
            if (![clsLow containsString:@"avatar"] && ![clsLow containsString:@"icon"] && ![clsLow containsString:@"badge"]) {
                iv.userInteractionEnabled = YES;
                UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:[DAICommentMediaLPHandler shared]
                                                                                                 action:@selector(handleLongPress:)];
                lp.minimumPressDuration = 0.45;
                lp.cancelsTouchesInView = NO;
                [iv addGestureRecognizer:lp];
                objc_setAssociatedObject(iv, &kDAICommentLPAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    for (UIView *sub in root.subviews) {
        DAIExtraAttachCommentLPToImageViewsInView(sub, depth + 1);
    }
}

static void DAI_Hook_CommentMediaVCAppear(id self, SEL _cmd, BOOL animated) {
    if (gOrig_UIVC_ViewDidAppear) {
        ((void (*)(id, SEL, BOOL))gOrig_UIVC_ViewDidAppear)(self, _cmd, animated);
    }
    if (![DAIConfig shared].commentMediaSaveEnabled || ![DAIAuthorGate isUnlocked]) return;
    if (![self isKindOfClass:[UIViewController class]]) return;

    UIViewController *vc = (UIViewController *)self;
    NSString *clsName = NSStringFromClass([vc class]);
    BOOL looksLikeCommentOrPhoto =
        ([clsName containsString:@"Comment"] && ([clsName containsString:@"Image"] || [clsName containsString:@"Photo"] || [clsName containsString:@"Media"] || [clsName containsString:@"Preview"] || [clsName containsString:@"List"])) ||
        [clsName containsString:@"PhotoBrowser"] ||
        [clsName containsString:@"ImagePreview"] ||
        [clsName containsString:@"StickerPreview"];
    if (!looksLikeCommentOrPhoto) return;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (vc.isViewLoaded && vc.view.window) {
            DAIExtraAttachCommentLPToImageViewsInView(vc.view, 0);
        }
    });
}

@implementation DAIExtraEnhance

+ (void)install {
    if (gDAIExtraInstalled) return;
    gDAIExtraInstalled = YES;
    gDAIExtraHookLogs = [NSMutableArray array];

    NSInteger hitCount = 0;

    // 1. UIPasteboard comment strip-@ hook
    gOrig_UIPasteboard_SetString = DAISafeSwizzleAllowInherited([UIPasteboard class], @selector(setString:), NO, 'v', "@", (IMP)DAI_Hook_Pasteboard_SetString);
    BOOL okPB = (gOrig_UIPasteboard_SetString != NULL);
    if (okPB) hitCount++;
    DAIExtraLogNode(@"评论去@", @"UIPasteboard", @"setString:", okPB, nil);

    // 2. Comment image / sticker preview universal long-press hook
    gOrig_UIVC_ViewDidAppear = DAISafeSwizzleAllowInherited([UIViewController class], @selector(viewDidAppear:), NO, 'v', "B", (IMP)DAI_Hook_CommentMediaVCAppear);
    BOOL okCM = (gOrig_UIVC_ViewDidAppear != NULL);
    if (okCM) hitCount++;
    DAIExtraLogNode(@"评论图/表情保存", @"UIViewController", @"viewDidAppear:", okCM, @"评论与预览页自动注入长按");

    // 3. Douyin version update blocker (multi-version candidates + real-device hit log)
    for (NSString *clsName in @[@"AWEVersionUpdateManager", @"BDVersionUpdateManager", @"AWEAppUpgradeManager", @"AWEAppUpdateManager"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) {
            DAIExtraLogNode(@"屏蔽更新", clsName, @"(class)", NO, @"类不存在");
            continue;
        }
        for (NSString *selName in @[@"checkAppVersion", @"showUpdateAlert", @"startCheckVersion"]) {
            BOOL ok = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(selName), NO, 'v', "", (IMP)DAI_Hook_BlockUpdateVoid0) != NULL);
            if (ok) hitCount++;
            DAIExtraLogNode(@"屏蔽更新", clsName, selName, ok, nil);
        }
        for (NSString *selName in @[@"showUpdateAlertWithModel:", @"checkVersionWithCompletion:"]) {
            BOOL ok = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(selName), NO, 'v', "@", (IMP)DAI_Hook_BlockUpdateVoid1) != NULL);
            if (ok) hitCount++;
            DAIExtraLogNode(@"屏蔽更新", clsName, selName, ok, nil);
        }
    }

    // 41.6.0 update flow classes confirmed by the supplied device probe.
    Class workflowCls = NSClassFromString(@"AWEVersionUpdateWorkflow");
    BOOL workflowOK = workflowCls && (DAISafeSwizzleAllowInherited(workflowCls, NSSelectorFromString(@"startVersionUpdateWorkflow:completion:"), NO, 'v', "@@", (IMP)DAI_Hook_BlockUpdateVoid2) != NULL);
    if (workflowOK) hitCount++;
    DAIExtraLogNode(@"屏蔽更新", @"AWEVersionUpdateWorkflow", @"startVersionUpdateWorkflow:completion:", workflowOK, nil);

    Class popupCls = NSClassFromString(@"AWEVersionUpdatePopup");
    for (NSString *selName in @[@"showDialog", @"showInfoPanel"]) {
        BOOL ok = popupCls && (DAISafeSwizzleAllowInherited(popupCls, NSSelectorFromString(selName), NO, 'v', "", (IMP)DAI_Hook_BlockUpdateVoid0) != NULL);
        if (ok) hitCount++;
        DAIExtraLogNode(@"屏蔽更新", @"AWEVersionUpdatePopup", selName, ok, nil);
    }

    Class forceUpgradeCls = NSClassFromString(@"AWEAccountForceUpgradeManager");
    BOOL forceUpgradeOK = forceUpgradeCls && (DAISafeSwizzleAllowInherited(forceUpgradeCls, NSSelectorFromString(@"showUpgradeAPPPanelWithMessage:completion:"), NO, 'v', "@@", (IMP)DAI_Hook_BlockUpdateVoid2) != NULL);
    if (forceUpgradeOK) hitCount++;
    DAIExtraLogNode(@"屏蔽更新", @"AWEAccountForceUpgradeManager", @"showUpgradeAPPPanelWithMessage:completion:", forceUpgradeOK, nil);

    // 4. IM read-receipt & typing indicator guards (multi-version candidates + real-device hit log)
    for (NSString *clsName in @[@"TIMXOConversation", @"AWEIMConversation", @"IESIMConversation"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) {
            DAIExtraLogNode(@"防已读", clsName, @"(class)", NO, @"类不存在");
            continue;
        }
        BOOL ok1 = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(@"markAllMessagesAsReadWithCompletion:"), NO, 'v', "@", (IMP)DAI_Hook_BlockReadReceiptVoid1) != NULL);
        if (ok1) hitCount++;
        DAIExtraLogNode(@"防已读", clsName, @"markAllMessagesAsReadWithCompletion:", ok1, nil);

        BOOL ok2 = DAIExtraInstallReadReceiptModeHook(cls);
        if (ok2) hitCount++;
        DAIExtraLogNode(@"防已读", clsName, @"markAllMessagesAsReadWithMode:completion:", ok2, nil);
    }

    Class receiptFlushCls = NSClassFromString(@"TIMXOMessageReadReceiptFlushDataManager");
    BOOL receiptFlushOK = receiptFlushCls && (DAISafeSwizzleAllowInherited(receiptFlushCls, NSSelectorFromString(@"flushParticipantReadReceipts:inConversation:"), NO, 'v', "@@", (IMP)DAI_Hook_BlockReadReceiptVoid2) != NULL);
    if (receiptFlushOK) hitCount++;
    DAIExtraLogNode(@"防已读", @"TIMXOMessageReadReceiptFlushDataManager", @"flushParticipantReadReceipts:inConversation:", receiptFlushOK, nil);

    for (NSString *clsName in @[@"AWEIMMessageBaseViewController", @"AWEIMChatInputViewController", @"AWEIMTypingStatusManager", @"AWEIMInputVC"]) {
        Class cls = NSClassFromString(clsName);
        if (!cls) {
            DAIExtraLogNode(@"隐藏输入状态", clsName, @"(class)", NO, @"类不存在");
            continue;
        }
        BOOL ok1 = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(@"sendTypingStatus"), NO, 'v', "", (IMP)DAI_Hook_BlockTypingVoid0) != NULL);
        if (ok1) hitCount++;
        DAIExtraLogNode(@"隐藏输入状态", clsName, @"sendTypingStatus", ok1, nil);

        BOOL ok2 = (DAISafeSwizzleAllowInherited(cls, NSSelectorFromString(@"sendTypingStatusWithConversation:"), NO, 'v', "@", (IMP)DAI_Hook_BlockTypingVoid1) != NULL);
        if (ok2) hitCount++;
        DAIExtraLogNode(@"隐藏输入状态", clsName, @"sendTypingStatusWithConversation:", ok2, nil);
    }

    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"隐私/评论图保存/屏蔽更新挂载完成（命中 %ld 项）", (long)hitCount]];
}

+ (NSString *)hookDiagnosticReport {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 隐私/评论图/屏蔽更新挂载自检\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendFormat:@"开关：防已读=%@ · 藏输入=%@ · 评论去@=%@ · 评论图保存=%@ · 屏蔽更新=%@\n",
     [DAIConfig shared].privacyBlockReadReceipt ? @"开" : @"关",
     [DAIConfig shared].privacyHideTypingStatus ? @"开" : @"关",
     [DAIConfig shared].commentCopyStripAt ? @"开" : @"关",
     [DAIConfig shared].commentMediaSaveEnabled ? @"开" : @"关",
     [DAIConfig shared].blockDouyinUpdateEnabled ? @"开" : @"关"];
    for (NSString *line in gDAIExtraHookLogs) {
        [out appendFormat:@"%@\n", line];
    }
    return out;
}

@end
