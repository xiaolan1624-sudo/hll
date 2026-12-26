#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

#ifndef DAI_VERSION
#define DAI_VERSION "1.0.2"
#endif

#ifndef DAI_BUILD_TIME
#define DAI_BUILD_TIME "2026-12-26"
#endif

static NSString * const kDAIRepoURLString          = @"https://t.me/+KdN9fu3vm6thOWU1";
static NSString * const kDAIDownloadPasscode       = @"";
static NSString * const kDAITelegramChannelURL     = @"https://t.me/+KdN9fu3vm6thOWU1";
// 预留国内更新服务器 JSON 地址（后续提供服务器后填入此处即可启用自动更新检测）
static NSString * const kDAICustomUpdateServerURL  = @"";

// 作者抖音关注解锁配置（已从分享链解析精准 UID / sec_uid / 抖音号）
static NSString * const kDAIAuthorDisplayName      = @"TOPgghY";
static NSString * const kDAIAuthorDouyinUID        = @"1464185543989342";
static NSString * const kDAIAuthorDouyinSecUID     = @"MS4wLjABAAAA199sw-DLLDguG5p-4i5X-zjNCkaGaeZmFCNgXlkvGUwuJ6axWhpU7uO39zBAQfo3";
static NSString * const kDAIAuthorDouyinHandle     = @"TOPgghY";
static NSString * const kDAIAuthorShareURL         = @"https://v.douyin.com/47sg8uVAz8I/";

typedef NS_ENUM(NSInteger, DAIProvider) {
    DAIProviderGemini = 0,
    DAIProviderGPT = 1,
    DAIProviderDeepSeek = 2
};

typedef NS_ENUM(NSInteger, DAIRunMode) {
    DAIRunModeSingle = 0,       // 单模型直出
    DAIRunModeParallel = 1,     // 多模型并行对比
    DAIRunModeRelay = 2         // 双模型接力学习（看视频/画面 -> 深度整理）
};

typedef NS_ENUM(NSInteger, DAIButtonSizeStyle) {
    DAIButtonSizeSmall = 0,     // 42pt
    DAIButtonSizeMedium = 1,    // 48pt
    DAIButtonSizeLarge = 2      // 54pt
};

@interface DAIModelOption : NSObject
@property (nonatomic, copy) NSString *modelId;
@property (nonatomic, copy) NSString *tierLabel;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, assign) BOOL supportsVision;
@property (nonatomic, assign) BOOL supportsVideo;
+ (instancetype)optionWithId:(NSString *)modelId tier:(NSString *)tier subtitle:(NSString *)subtitle vision:(BOOL)vision video:(BOOL)video;
@end

@interface DAIURLPreset : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *urlString;
@property (nonatomic, assign) BOOL isOpenAICompat;
+ (instancetype)presetWithTitle:(NSString *)title url:(NSString *)url openAICompat:(BOOL)compat;
@end

@interface DAIPromptTemplate : NSObject
@property (nonatomic, copy) NSString *templateId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *promptText;
+ (instancetype)templateWithId:(NSString *)tid title:(NSString *)title prompt:(NSString *)prompt;
@end

@interface DAIHistoryItem : NSObject
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *createdAt;
@property (nonatomic, copy) NSString *videoTitle;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *providerSummary;
@property (nonatomic, copy) NSString *contentText;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

@interface DAIConfig : NSObject

+ (instancetype)shared;

// Plugin metadata
+ (NSString *)pluginDisplayName;
+ (NSString *)pluginVersion;
+ (NSString *)buildTimeString;
+ (NSString *)repoURLString;
+ (NSString *)downloadPasscode;

// Master enable switch (default NO - must be enabled in Douyin Settings)
@property (nonatomic, assign) BOOL pluginEnabled;
@property (nonatomic, assign) BOOL hasAcceptedNotice;

// v3.1 Cleaner, Music Recognition & Joker Profile Simulation
@property (nonatomic, assign) BOOL cleanerExcludeMutualAndClose;
@property (nonatomic, assign) NSInteger cleanerInactiveDays; // 90 / 180 / 365
@property (nonatomic, copy) NSString *musicAuddToken;
@property (nonatomic, assign) BOOL jokerEnabled;
@property (nonatomic, assign) BOOL jokerAutoRestoreOnRestart;
@property (nonatomic, assign) BOOL jokerPullRefreshRestore;
@property (nonatomic, assign) BOOL hasAcceptedJokerDisclaimer;

// v1.0.2 Custom external work parser endpoint & optional API Key
@property (nonatomic, copy) NSString *workParserEndpoint;
@property (nonatomic, copy) NSString *workParserApiKey;

// v1.0.3 Live Room Local Gift Simulation (100% local rendering, zero real diamond deduction)
@property (nonatomic, assign) BOOL liveLocalGiftEnabled;
@property (nonatomic, assign) long long liveLocalDiamondConfigured;
@property (nonatomic, assign) long long liveLocalDiamondCurrent;
@property (nonatomic, assign) BOOL liveLocalWealthLevelEnabled;
@property (nonatomic, assign) NSInteger liveLocalWealthLevel; // 1 ~ 75
@property (nonatomic, assign) BOOL liveLocalSyncRankEnabled;
@property (nonatomic, assign) BOOL liveLocalEnterBannerEnabled;
@property (nonatomic, assign) BOOL hasAcceptedLiveGiftDisclaimer;

// v1.0.4 Anti-Misclick Confirmations (Follow / Like / Collect) & Live Real-Time Viewer Count
@property (nonatomic, assign) BOOL confirmFollowEnabled;
@property (nonatomic, assign) BOOL confirmLikeEnabled;
@property (nonatomic, assign) BOOL confirmCollectEnabled;
@property (nonatomic, assign) BOOL liveRealtimeViewerCountEnabled;

// v1.0.4 Auto Spark (自动续火花)
@property (nonatomic, assign) BOOL autoSparkEnabled;
@property (nonatomic, copy) NSString *autoSparkMessageText;
@property (nonatomic, assign) BOOL autoSparkTimeWindowEnabled;
@property (nonatomic, assign) NSInteger autoSparkStartMinute; // 0..1439 (default 08:00 = 480)
@property (nonatomic, assign) NSInteger autoSparkEndMinute;   // 0..1439 (default 23:00 = 1380)
@property (nonatomic, assign) BOOL autoSparkShowToast;
@property (nonatomic, assign) BOOL autoSparkShowAllDoneToast;

// Feed Video Exact Publish Time & IP/Location Label (播放页固定位置精确发布时间+属地)
@property (nonatomic, assign) BOOL videoMetaLabelEnabled;

// Mini-Program Rewarded Video Ad Skip & Auto Update Checker (秒过小程序激励视频 + 启动自动检查更新)
@property (nonatomic, assign) BOOL miniAppAdSkipEnabled;
@property (nonatomic, assign) NSInteger miniAppAdSkipMode; // 1 = 稳健秒过 (default), 2 = 极速直过
@property (nonatomic, assign) BOOL miniAppAdSkipShowToast;
@property (nonatomic, assign) BOOL autoCheckUpdateEnabled;

// v1.0.1 Customizable Home Top Bar Tab Remover (顶栏移除 · 自定义开关)
@property (nonatomic, assign) BOOL topBarCleanerEnabled;
@property (nonatomic, assign) BOOL topBarHideRedDot;
@property (nonatomic, copy) NSString *topBarCustomKeywords;
- (BOOL)topBarRemoveTabForKey:(NSString *)tabKey;
- (void)setTopBarRemoveTab:(BOOL)remove forKey:(NSString *)tabKey;

// v1.0.1 Cold-Launch Auto Cache Cleaner (启动自动清理缓存 · 仅冷启动触发 1 次)
@property (nonatomic, assign) BOOL autoCleanCacheEnabled;
@property (nonatomic, assign) BOOL autoCleanCacheShowToast;

// Glass Studio Theme (虎渐渐 · 琉璃主题 — 消息页 / 个人主页 / 底栏药丸，零侵入首页视频流)
@property (nonatomic, assign) BOOL glassThemeEnabled;
@property (nonatomic, assign) BOOL glassMessagePageEnabled;
@property (nonatomic, assign) BOOL glassProfilePageEnabled;
@property (nonatomic, assign) BOOL glassTabBarEnabled;
@property (nonatomic, assign) NSInteger glassMaterialStyle;    // 0 = 清透液态, 1 = 柔和液态, 2 = 经典磨砂
@property (nonatomic, assign) NSInteger glassAppearanceMode;   // 0 = 跟随系统, 1 = 浅色, 2 = 深色
@property (nonatomic, assign) NSInteger glassWallpaperPreset;  // 0 = 晨雾粉蓝, 1 = 暮云琥珀, 2 = 极光深海, 3 = 自定义相册壁纸
@property (nonatomic, assign) double glassOpacityLevel;        // 0.15 ~ 0.90 (default 0.55)
@property (nonatomic, assign) BOOL glassMessageQuickBarEnabled;
@property (nonatomic, assign) BOOL glassProfileHideVisitor;
@property (nonatomic, assign) BOOL glassProfileHideShortcuts;
@property (nonatomic, assign) BOOL glassProfileHideBannerCard;
@property (nonatomic, copy) NSString *glassCustomFontName;        // PostScript name
@property (nonatomic, copy) NSString *glassCustomFontDisplayName; // File display name
@property (nonatomic, assign) double glassFontScale;              // 0.85 ~ 1.20 (default 1.0)
@property (nonatomic, assign) NSInteger glassTextColorPreset;     // 0=原版, 1=深墨黑, 2=雪白, 3=琥珀金, 4=冰川蓝, 5=樱花粉

// Custom Native Profile Stats (自定义主页点赞/关注/粉丝/灯牌等级，100%原生渲染)
@property (nonatomic, assign) BOOL customProfileStatsEnabled;
@property (nonatomic, copy) NSString *customProfileLikesText;
@property (nonatomic, copy) NSString *customProfileFollowingText;
@property (nonatomic, copy) NSString *customProfileFollowersText;
@property (nonatomic, assign) NSInteger customProfileFanLevel;        // 0=原版, 1~99 => Lv.N

// v4.4 Verified Playback & Feed Enhancements (40.6.0 / 41.6.0)
@property (nonatomic, assign) BOOL playbackAutoPlayNext;
@property (nonatomic, assign) double playbackDefaultRate; // 1.0 / 1.25 / 1.5 / 2.0
@property (nonatomic, assign) BOOL playbackHomeFullscreen;
@property (nonatomic, assign) BOOL playbackPinchGuard;
@property (nonatomic, assign) BOOL playbackPauseOnComment;
@property (nonatomic, assign) BOOL playbackAlwaysShowProgress;
@property (nonatomic, assign) BOOL playbackFilterAds;
@property (nonatomic, assign) BOOL playbackFilterLive;
@property (nonatomic, assign) NSInteger playbackLowLikesMin; // 0 = off, 500 / 1000 / 5000 / 10000
@property (nonatomic, assign) BOOL playbackHighestQuality;
@property (nonatomic, assign) BOOL playbackCleanScreenEnabled;
@property (nonatomic, assign) BOOL playbackCleanKeepProgress;
@property (nonatomic, assign) BOOL playbackCleanShowOnPause;
@property (nonatomic, assign) BOOL playbackBlockNowPlaying;
@property (nonatomic, assign) double playbackLongPressRate; // 0 = 原生(2.0x), 1.5 / 2.0 / 2.5 / 3.0 / 4.0
- (NSInteger)activePlaybackFeatureCount;

// 隐私、评论、更新、关注作者解锁与下载增强
@property (nonatomic, assign) BOOL authorFollowConfirmed;
@property (nonatomic, assign) BOOL privacyBlockReadReceipt;
@property (nonatomic, assign) BOOL privacyHideTypingStatus;
@property (nonatomic, assign) BOOL commentCopyStripAt;
@property (nonatomic, assign) BOOL commentMediaSaveEnabled;
@property (nonatomic, assign) BOOL blockDouyinUpdateEnabled;
@property (nonatomic, assign) BOOL directSaveNoWatermarkEnabled;
@property (nonatomic, assign) BOOL jokerShowCloneButton;

// 底部导航栏指定按钮隐藏
@property (nonatomic, assign) BOOL bottomBarCleanerEnabled;
@property (nonatomic, assign) BOOL bottomBarHideShop;
@property (nonatomic, assign) BOOL bottomBarHideNearby;
@property (nonatomic, assign) BOOL bottomBarHideFriends;
@property (nonatomic, assign) BOOL bottomBarHideShootPlus;
@property (nonatomic, assign) BOOL bottomBarHideMessage;
@property (nonatomic, assign) BOOL bottomBarHideRedDot;
@property (nonatomic, assign) BOOL bottomBarReplaceIcons;

// 直播间增强（只过滤指定挂件，不隐藏公屏文字）
@property (nonatomic, assign) BOOL liveCleanScreenEnabled;
@property (nonatomic, assign) BOOL liveHideWidgetsEnabled;
@property (nonatomic, assign) BOOL liveHideShoppingCartEnabled;
@property (nonatomic, assign) BOOL liveHideRedEnvelopeEnabled;
@property (nonatomic, assign) BOOL liveHideHourRankBannerEnabled;
@property (nonatomic, assign) BOOL liveHighestQualityEnabled;

// 配置本地 JSON 导入导出（不包含敏感 Keychain 密钥）
- (NSString *)exportSettingsJSONString;
- (BOOL)importSettingsFromJSONString:(NSString *)jsonString error:(NSError * _Nullable * _Nullable)outError;

// v4.5 Verified Private Message Anti-Recall Guard (zero normal-IM corruption)
@property (nonatomic, assign) BOOL recallGuardEnabled;
@property (nonatomic, assign) BOOL recallShowToast;

// Run mode & provider routing
@property (nonatomic, assign) DAIRunMode runMode;
@property (nonatomic, assign) DAIProvider singleProvider;
@property (nonatomic, assign) BOOL parallelEnableGemini;
@property (nonatomic, assign) BOOL parallelEnableGPT;
@property (nonatomic, assign) BOOL parallelEnableDeepSeek;
@property (nonatomic, assign) DAIProvider relayExtractorProvider;
@property (nonatomic, assign) DAIProvider relayWriterProvider;

// Gemini config
@property (nonatomic, copy) NSString *geminiBaseURL;
@property (nonatomic, copy) NSString *geminiApiKey;
@property (nonatomic, copy) NSString *geminiModel;
@property (nonatomic, assign) BOOL geminiUseOpenAICompat;
@property (nonatomic, assign) BOOL sendVideoToGemini;
@property (nonatomic, assign) NSInteger maxVideoMB;

// GPT config
@property (nonatomic, copy) NSString *gptBaseURL;
@property (nonatomic, copy) NSString *gptApiKey;
@property (nonatomic, copy) NSString *gptModel;
@property (nonatomic, assign) BOOL sendScreenshotToGPT;

// DeepSeek config
@property (nonatomic, copy) NSString *deepseekBaseURL;
@property (nonatomic, copy) NSString *deepseekApiKey;
@property (nonatomic, copy) NSString *deepseekModel;
@property (nonatomic, assign) BOOL deepseekSendScreenshot;
@property (nonatomic, assign) BOOL deepseekThinkingEnabled;

// Prompt & Templates
@property (nonatomic, copy) NSString *selectedTemplateId;
@property (nonatomic, copy) NSString *customPrompt;

// Floating Button & Card UI preferences
@property (nonatomic, assign) DAIButtonSizeStyle buttonSizeStyle;
@property (nonatomic, assign) BOOL buttonAutoDockFade;
@property (nonatomic, assign) BOOL confirmBeforeAnalyze;
@property (nonatomic, assign) CGFloat savedCardWidth;
@property (nonatomic, assign) CGFloat savedCardHeight;

// Helpers
+ (NSString *)displayNameForProvider:(DAIProvider)provider;
+ (NSString *)shortNameForProvider:(DAIProvider)provider;
+ (NSString *)displayNameForMode:(DAIRunMode)mode;
+ (NSArray<DAIModelOption *> *)presetModelsForProvider:(DAIProvider)provider;
+ (NSArray<DAIURLPreset *> *)urlPresetsForProvider:(DAIProvider)provider;
+ (NSArray<DAIPromptTemplate *> *)promptTemplates;
+ (NSString *)defaultPrompt;

- (NSString *)baseURLForProvider:(DAIProvider)provider;
- (void)setBaseURL:(NSString *)url forProvider:(DAIProvider)provider;
- (NSString *)apiKeyForProvider:(DAIProvider)provider;
- (void)setApiKey:(NSString *)key forProvider:(DAIProvider)provider;
- (NSString *)modelForProvider:(DAIProvider)provider;
- (void)setModel:(NSString *)model forProvider:(DAIProvider)provider;

- (NSArray<NSString *> *)cachedFetchedModelsForProvider:(DAIProvider)provider;
- (void)setCachedFetchedModels:(NSArray<NSString *> *)models forProvider:(DAIProvider)provider;

- (NSString *)activePromptText;
- (NSString *)activeTemplateTitle;
- (void)resetPromptToDefault;
- (void)resetPreferencesKeepingKeys:(BOOL)keepKeys;

// URL normalization & modality checks
+ (NSString *)normalizedOpenAIChatURL:(NSString *)rawURL defaultBase:(NSString *)defaultBase;
+ (NSString *)normalizedOpenAIModelsURL:(NSString *)rawURL defaultBase:(NSString *)defaultBase;
+ (NSString *)normalizedGeminiRootURL:(NSString *)rawURL;
+ (BOOL)deepSeekModelSupportsVision:(NSString *)modelId;

// History storage (recent 30)
- (NSArray<DAIHistoryItem *> *)historyItems;
- (void)addHistoryItem:(DAIHistoryItem *)item;
- (void)deleteHistoryItemAtIndex:(NSUInteger)index;
- (void)clearAllHistory;

@end

NS_ASSUME_NONNULL_END
