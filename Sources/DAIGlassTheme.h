#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 虎渐渐抖音助手 · 琉璃液态玻璃主题与主页数据自定义（独立实现，适配 iOS 26/27 原生 UIGlassEffect 及低版本光学磨砂）
@interface DAIGlassTheme : NSObject

+ (void)installIfEnabled;
+ (void)refreshAllVisibleTargets;
+ (void)syncCustomWallpaper;
+ (NSString *)summaryTextForCurrentConfig;
+ (UIViewController *)createSettingsViewController;
+ (UIViewController *)createCustomProfileStatsViewController;
+ (NSString *)customProfileStatsSummaryText;

/// 底部导航栏指定按钮隐藏（隐藏商城 / 同城 / 朋友 / + 拍摄 / 消息 / 红点）
+ (UIViewController *)createBottomBarCleanerSettingsViewController;
+ (NSString *)bottomBarCleanerSummaryText;
+ (NSString *)bottomBarDiagnosticSnapshot;

/// 构造液态玻璃/光学磨砂视图（供 4 底栏设置中心、搜索栏、浮窗卡片及底栏药丸统一复用）
+ (UIVisualEffectView *)makeGlassEffectViewWithCornerRadius:(CGFloat)radius style:(NSInteger)materialStyle;
+ (BOOL)supportsNativeLiquidGlass;
+ (void)applyGlassSurfaceToView:(UIView *)view cornerRadius:(CGFloat)radius;

@end

@interface DAIBeautyHubViewController : UIViewController
@end

@interface DAIDouyinSkinManager : NSObject
+ (NSArray<NSDictionary<NSString *, id> *> *)builtInAtmosphereSkins;
+ (void)resetAllSkins;
+ (NSString * _Nullable)iconPathForSlot:(NSString *)slot;
+ (NSString * _Nullable)wallpaperPathForRole:(NSString *)role;
+ (BOOL)installAndApplySkinZipAtPath:(NSString *)path themeID:(NSString *)themeID name:(NSString *)name error:(NSError **)error;
+ (void)importZipAtURL:(NSURL *)url completion:(void (^)(BOOL success, NSString * _Nullable message))completion;
+ (void)refreshCloudThemesWithCompletion:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable themes, NSError * _Nullable error))completion;
+ (void)installGlassPreset:(NSString *)presetID;
@end

NS_ASSUME_NONNULL_END
