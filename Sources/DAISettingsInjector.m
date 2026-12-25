#import "DAISettingsInjector.h"
#import "DAIConfig.h"
#import "DAISettingsController.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSString * const kDAISettingItemID = @"DouyinAIHelper_MainSettingEntry";
static const NSInteger kDAIFallbackCardTag = 948721;

@implementation DAISettingsInjector

static IMP gOrigSectionDataArray = NULL;
static IMP gOrigBaseSectionDataArray = NULL;
static IMP gOrigVCViewDidAppear = NULL;

+ (void)install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [self installViewModelHook];
        [self installViewControllerFallbackHook];
    });
}

#pragma mark - Safe KVC / Selector Helpers

static id DAIGetProp(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    SEL sel = NSSelectorFromString(key);
    if (![obj respondsToSelector:sel]) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

static void DAISetProp(id obj, NSString *setterName, id _Nullable val) {
    if (!obj) return;
    SEL sel = NSSelectorFromString(setterName);
    if (![obj respondsToSelector:sel]) return;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(obj, sel, val);
    } @catch (NSException *e) {}
}

static void DAISetIntProp(id obj, NSString *setterName, NSInteger val) {
    if (!obj) return;
    SEL sel = NSSelectorFromString(setterName);
    if (![obj respondsToSelector:sel]) return;
    @try {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(obj, sel, val);
    } @catch (NSException *e) {}
}

static void DAISetBoolProp(id obj, NSString *setterName, BOOL val) {
    if (!obj) return;
    SEL sel = NSSelectorFromString(setterName);
    if (![obj respondsToSelector:sel]) return;
    @try {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, sel, val);
    } @catch (NSException *e) {}
}

static NSArray *DAIItemsOfSection(id sec) {
    id arr = DAIGetProp(sec, @"itemArray");
    if ([arr isKindOfClass:[NSArray class]]) return arr;
    arr = DAIGetProp(sec, @"items");
    if ([arr isKindOfClass:[NSArray class]]) return arr;
    return nil;
}

static BOOL DAISectionsLookLikeMainSettings(NSArray *sections) {
    if (![sections isKindOfClass:[NSArray class]] || sections.count == 0) return NO;
    for (id sec in sections) {
        NSArray *items = DAIItemsOfSection(sec);
        for (id item in items) {
            id title = DAIGetProp(item, @"title");
            if ([title isKindOfClass:[NSString class]]) {
                NSString *t = (NSString *)title;
                if ([t containsString:@"账号与安全"] || [t containsString:@"隐私设置"] || [t containsString:@"通用设置"]) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

static BOOL DAISectionsAlreadyHaveEntry(NSArray *sections) {
    for (id sec in sections) {
        NSArray *items = DAIItemsOfSection(sec);
        for (id item in items) {
            id ident = DAIGetProp(item, @"identifier");
            id title = DAIGetProp(item, @"title");
            if ([ident isKindOfClass:[NSString class]] && [(NSString *)ident isEqualToString:kDAISettingItemID]) {
                return YES;
            }
            if ([title isKindOfClass:[NSString class]] && ([(NSString *)title isEqualToString:[DAIConfig pluginDisplayName]] || [(NSString *)title isEqualToString:@"虎渐渐抖音助手"] || [(NSString *)title isEqualToString:@"AI 学习助手"])) {
                return YES;
            }
        }
    }
    return NO;
}

static UIImage *DAIMakeSettingsRowIcon(void) {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium];
        UIImage *img = [UIImage systemImageNamed:@"sparkles" withConfiguration:cfg];
        if (img) {
            return [img imageWithTintColor:[UIColor labelColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
    }
    return nil;
}

static NSArray *DAIInjectEntryIntoSections(NSArray *origSections) {
    if (!DAISectionsLookLikeMainSettings(origSections)) return origSections;
    if (DAISectionsAlreadyHaveEntry(origSections)) return origSections;

    Class secCls = NSClassFromString(@"AWESettingSectionModel");
    Class itemCls = NSClassFromString(@"AWESettingItemModel");

    // Fallback to runtime classes of existing section/item objects
    if (!secCls && origSections.count > 0) {
        secCls = [origSections.firstObject class];
    }
    if (!itemCls && origSections.count > 0) {
        NSArray *existingItems = DAIItemsOfSection(origSections.firstObject);
        if (existingItems.count > 0) {
            itemCls = [existingItems.firstObject class];
        }
    }
    if (!secCls || !itemCls) return origSections;

    id item = [[itemCls alloc] init];
    if (!item) return origSections;

    DAISetProp(item, @"setIdentifier:", kDAISettingItemID);
    DAISetProp(item, @"setTitle:", [DAIConfig pluginDisplayName]);
    NSString *statusStr = [DAIConfig shared].authorFollowConfirmed ? ([DAIConfig shared].pluginEnabled ? @"已解锁" : @"点此配置") : @"关注解锁";
    DAISetProp(item, @"setDetail:", [NSString stringWithFormat:@"v%@ · %@", [DAIConfig pluginVersion], statusStr]);
    DAISetIntProp(item, @"setType:", 0);
    DAISetBoolProp(item, @"setIsEnable:", YES);

    UIImage *icon = DAIMakeSettingsRowIcon();
    if (icon) {
        DAISetProp(item, @"setIconImage:", icon);
    }

    void (^tapAction)(void) = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [DAISettingsController presentFromTopViewController];
        });
    };
    if ([item respondsToSelector:NSSelectorFromString(@"setCellTappedBlock:")]) {
        DAISetProp(item, @"setCellTappedBlock:", tapAction);
    } else if ([item respondsToSelector:NSSelectorFromString(@"setTappedBlock:")]) {
        DAISetProp(item, @"setTappedBlock:", tapAction);
    }

    id section = [[secCls alloc] init];
    if (!section) return origSections;
    DAISetIntProp(section, @"setType:", 0);
    DAISetProp(section, @"setSectionHeaderTitle:", @"");
    if ([section respondsToSelector:NSSelectorFromString(@"setItemArray:")]) {
        DAISetProp(section, @"setItemArray:", @[item]);
    } else if ([section respondsToSelector:NSSelectorFromString(@"setItems:")]) {
        DAISetProp(section, @"setItems:", @[item]);
    } else {
        return origSections;
    }

    NSMutableArray *mutable = [origSections mutableCopy];
    [mutable insertObject:section atIndex:0];
    return mutable;
}

#pragma mark - Strategy A: Swizzle AWESettingsViewModel.sectionDataArray

static id DAISwizzledSectionDataArray(id self, SEL _cmd) {
    id result = ((id (*)(id, SEL))gOrigSectionDataArray)(self, _cmd);
    if ([result isKindOfClass:[NSArray class]]) {
        return DAIInjectEntryIntoSections((NSArray *)result);
    }
    return result;
}

static id DAISwizzledBaseSectionDataArray(id self, SEL _cmd) {
    id result = ((id (*)(id, SEL))gOrigBaseSectionDataArray)(self, _cmd);
    if ([result isKindOfClass:[NSArray class]]) {
        return DAIInjectEntryIntoSections((NSArray *)result);
    }
    return result;
}

+ (void)installViewModelHook {
    SEL sel = NSSelectorFromString(@"sectionDataArray");
    NSArray<NSString *> *primaryClasses = @[@"AWESettingsViewModel", @"AWESettingViewModel", @"AWESettingsTableViewModel"];
    BOOL hookedPrimary = NO;

    for (NSString *clsName in primaryClasses) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        Method m = class_getInstanceMethod(cls, sel);
        if (m) {
            gOrigSectionDataArray = method_setImplementation(m, (IMP)DAISwizzledSectionDataArray);
            hookedPrimary = YES;
            break;
        }
    }

    if (!hookedPrimary) {
        Class baseCls = NSClassFromString(@"AWESettingBaseViewModel");
        if (baseCls) {
            Method m = class_getInstanceMethod(baseCls, sel);
            if (m) {
                gOrigBaseSectionDataArray = method_setImplementation(m, (IMP)DAISwizzledBaseSectionDataArray);
            }
        }
    }
}

#pragma mark - Strategy B: TableView Header Fallback if ViewModel Hook Didn't Match

static UITableView *DAIFindFirstTableViewInView(UIView *view) {
    if ([view isKindOfClass:[UITableView class]]) return (UITableView *)view;
    for (UIView *sub in view.subviews) {
        UITableView *tv = DAIFindFirstTableViewInView(sub);
        if (tv) return tv;
    }
    return nil;
}

static BOOL DAIViewContainsText(UIView *view, NSString *needle) {
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)view).text;
        if (t && [t containsString:needle]) return YES;
    }
    for (UIView *sub in view.subviews) {
        if (DAIViewContainsText(sub, needle)) return YES;
    }
    return NO;
}

static void DAISwizzledVCViewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))gOrigVCViewDidAppear)(self, _cmd, animated);

    NSString *clsName = NSStringFromClass([self class]);
    if (![clsName containsString:@"Setting"] && ![self.title isEqualToString:@"设置"] && ![self.navigationItem.title isEqualToString:@"设置"]) {
        return;
    }
    if ([clsName hasPrefix:@"DAI"] || [self isKindOfClass:[DAISettingsController class]]) return;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.view.window) return;
        UITableView *tv = DAIFindFirstTableViewInView(self.view);
        if (!tv) return;
        // Verify this is Douyin's main Settings page
        if (!DAIViewContainsText(tv, @"账号与安全") && !DAIViewContainsText(tv, @"隐私设置")) return;
        // If Strategy A already injected the native row, do nothing!
        if (DAIViewContainsText(tv, [DAIConfig pluginDisplayName])) return;
        if ([tv.tableHeaderView viewWithTag:kDAIFallbackCardTag]) return;

        CGFloat width = tv.bounds.size.width > 0 ? tv.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
        UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 68)];
        wrapper.backgroundColor = [UIColor clearColor];

        UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
        card.tag = kDAIFallbackCardTag;
        card.frame = CGRectMake(16, 10, width - 32, 52);
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 12.0;
        [card addTarget:[DAISettingsInjector class] action:@selector(fallbackCardTapped) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(16, 15, 22, 22)];
        iv.image = DAIMakeSettingsRowIcon();
        iv.contentMode = UIViewContentModeScaleAspectFit;
        [card addSubview:iv];

        UILabel *titleL = [[UILabel alloc] initWithFrame:CGRectMake(48, 0, 160, 52)];
        titleL.text = [DAIConfig pluginDisplayName];
        titleL.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
        titleL.textColor = [UIColor labelColor];
        [card addSubview:titleL];

        UILabel *detailL = [[UILabel alloc] initWithFrame:CGRectMake(width - 32 - 150, 0, 122, 52)];
        detailL.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        detailL.text = [NSString stringWithFormat:@"v%@ · %@", [DAIConfig pluginVersion], [DAIConfig shared].pluginEnabled ? @"已开启" : @"未开启"];
        detailL.font = [UIFont systemFontOfSize:13.5];
        detailL.textColor = [UIColor secondaryLabelColor];
        detailL.textAlignment = NSTextAlignmentRight;
        [card addSubview:detailL];

        UILabel *arrow = [[UILabel alloc] initWithFrame:CGRectMake(width - 32 - 24, 0, 16, 52)];
        arrow.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        arrow.text = @"›";
        arrow.font = [UIFont systemFontOfSize:20];
        arrow.textColor = [UIColor tertiaryLabelColor];
        [card addSubview:arrow];

        [wrapper addSubview:card];
        tv.tableHeaderView = wrapper;
    });
}

+ (void)fallbackCardTapped {
    [DAISettingsController presentFromTopViewController];
}

+ (void)installViewControllerFallbackHook {
    Method m = class_getInstanceMethod([UIViewController class], @selector(viewDidAppear:));
    if (m) {
        gOrigVCViewDidAppear = method_setImplementation(m, (IMP)DAISwizzledVCViewDidAppear);
    }
}

@end
