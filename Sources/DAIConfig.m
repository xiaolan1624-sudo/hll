#import "DAIConfig.h"
#import <Security/Security.h>

static NSString * const kDAIKeychainService = @"com.hujianjian.douyinhelper.secrets.v1";

static NSString *DAIKeychainLoadOrMigrate(NSString *accountKey, NSUserDefaults *defaults) {
    if (accountKey.length == 0) return @"";
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kDAIKeychainService,
        (__bridge id)kSecAttrAccount: accountKey,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecSuccess && result) {
        NSData *data = (__bridge_transfer NSData *)result;
        NSString *val = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (val.length > 0) return val;
    }
    // 自动迁移旧版保存在 NSUserDefaults 里的密钥并清除明文残余
    NSString *legacy = [defaults stringForKey:accountKey];
    if (legacy.length > 0) {
        NSData *data = [legacy dataUsingEncoding:NSUTF8StringEncoding];
        if (data.length > 0) {
            NSDictionary *addQuery = @{
                (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                (__bridge id)kSecAttrService: kDAIKeychainService,
                (__bridge id)kSecAttrAccount: accountKey,
                (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                (__bridge id)kSecValueData: data
            };
            SecItemDelete((__bridge CFDictionaryRef)@{
                (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                (__bridge id)kSecAttrService: kDAIKeychainService,
                (__bridge id)kSecAttrAccount: accountKey
            });
            if (SecItemAdd((__bridge CFDictionaryRef)addQuery, NULL) == errSecSuccess) {
                [defaults removeObjectForKey:accountKey];
            }
        }
        return legacy;
    }
    return @"";
}

static void DAIKeychainSave(NSString *accountKey, NSString *value, NSUserDefaults *defaults) {
    if (accountKey.length == 0) return;
    NSDictionary *baseQuery = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kDAIKeychainService,
        (__bridge id)kSecAttrAccount: accountKey
    };
    [defaults removeObjectForKey:accountKey];
    if (value.length == 0) {
        SecItemDelete((__bridge CFDictionaryRef)baseQuery);
        return;
    }
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *updateAttrs = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    };
    OSStatus st = SecItemUpdate((__bridge CFDictionaryRef)baseQuery, (__bridge CFDictionaryRef)updateAttrs);
    if (st == errSecItemNotFound) {
        NSMutableDictionary *addQuery = [baseQuery mutableCopy];
        addQuery[(__bridge id)kSecValueData] = data;
        addQuery[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        st = SecItemAdd((__bridge CFDictionaryRef)addQuery, NULL);
    }
    // 极端非越狱自签容器若 Keychain 权限受限，兜底写入 defaults 防止功能不可用
    if (st != errSecSuccess) {
        [defaults setObject:value forKey:accountKey];
    }
}

static NSString * const kDAIPlaybackHighestQualityKey = @"dai_v120_playback_highest_quality";
static NSString * const kDAIPlaybackCleanScreenKey    = @"dai_v120_playback_clean_screen";
static NSString * const kDAIPlaybackCleanKeepProgKey  = @"dai_v120_playback_clean_keep_progress";
static NSString * const kDAIPlaybackCleanShowPauseKey = @"dai_v120_playback_clean_show_on_pause";
static NSString * const kDAIPlaybackBlockNowPlayKey   = @"dai_v120_playback_block_nowplaying";
static NSString * const kDAIAuthorFollowConfirmedKey  = @"dai_v120_author_follow_confirmed";
static NSString * const kDAIPrivacyBlockReadKey       = @"dai_v120_privacy_block_read_receipt";
static NSString * const kDAIPrivacyHideTypingKey      = @"dai_v120_privacy_hide_typing";
static NSString * const kDAICommentCopyStripAtKey     = @"dai_v120_comment_copy_strip_at";
static NSString * const kDAIBlockDouyinUpdateKey      = @"dai_v120_block_douyin_update";
static NSString * const kDAIDirectSaveNoWatermarkKey  = @"dai_v120_direct_save_nowatermark";
static NSString * const kDAIPlaybackLongPressRateKey  = @"dai_v101_playback_longpress_rate";
static NSString * const kDAICommentMediaSaveKey       = @"dai_v101_comment_media_save";
static NSString * const kDAIJokerShowCloneBtnKey      = @"dai_v101_joker_show_clone_btn";
static NSString * const kDAIBottomBarCleanerOnKey     = @"dai_v101_bottom_cleaner_on";
static NSString * const kDAIBottomBarHideShopKey      = @"dai_v101_bottom_hide_shop";
static NSString * const kDAIBottomBarHideNearbyKey    = @"dai_v101_bottom_hide_nearby";
static NSString * const kDAIBottomBarHideFriendsKey   = @"dai_v101_bottom_hide_friends";
static NSString * const kDAIBottomBarHidePlusKey      = @"dai_v101_bottom_hide_plus";
static NSString * const kDAIBottomBarHideMsgKey       = @"dai_v101_bottom_hide_msg";
static NSString * const kDAIBottomBarHideRedDotKey    = @"dai_v101_bottom_hide_reddot";
static NSString * const kDAIBottomBarReplaceIconsKey  = @"dai_v103_bottom_replace_icons";
static NSString * const kDAILiveCleanScreenKey        = @"dai_v101_live_clean_screen";
static NSString * const kDAILiveHideWidgetsKey        = @"dai_v101_live_hide_widgets";
static NSString * const kDAILiveHideShoppingCartKey   = @"dai_v103_live_hide_cart";
static NSString * const kDAILiveHideRedEnvelopeKey    = @"dai_v103_live_hide_red_envelope";
static NSString * const kDAILiveHideHourRankKey       = @"dai_v103_live_hide_hour_rank";
static NSString * const kDAILiveHighestQualityKey     = @"dai_v101_live_highest_quality";

static NSString * const kDAIPluginEnabledKey         = @"dai_v2_plugin_enabled";
static NSString * const kDAINoticeAcceptedKey        = @"dai_v3_notice_accepted";

static NSString * const kDAICleanerExcludeMutualKey  = @"dai_v31_cleaner_exclude_mutual";
static NSString * const kDAICleanerInactiveDaysKey   = @"dai_v31_cleaner_inactive_days";
static NSString * const kDAIMusicAuddTokenKey        = @"dai_v31_music_audd_token";
static NSString * const kDAIJokerEnabledKey          = @"dai_v31_joker_enabled";
static NSString * const kDAIJokerAutoRestoreKey      = @"dai_v105_joker_auto_restore";
static NSString * const kDAIJokerPullRestoreKey      = @"dai_v105_joker_pull_restore";
static NSString * const kDAIJokerDisclaimerKey       = @"dai_v102_joker_disclaimer_accepted";
static NSString * const kDAIWorkParserEndpointKey    = @"dai_v102_work_parser_endpoint";
static NSString * const kDAIWorkParserApiKeyKey      = @"dai_v102_work_parser_api_key";

static NSString * const kDAILiveGiftEnabledKey       = @"dai_v103_live_gift_enabled";
static NSString * const kDAILiveGiftConfiguredDiaKey = @"dai_v103_live_gift_cfg_diamonds";
static NSString * const kDAILiveGiftCurrentDiaKey    = @"dai_v103_live_gift_cur_diamonds";
static NSString * const kDAILiveGiftWealthLevelEnabledKey = @"dai_v103_live_gift_wealth_level_enabled";
static NSString * const kDAILiveGiftWealthLevelKey   = @"dai_v103_live_gift_wealth_level";
static NSString * const kDAILiveGiftSyncRankKey      = @"dai_v103_live_gift_sync_rank";
static NSString * const kDAILiveGiftEnterBannerKey   = @"dai_v103_live_gift_enter_banner";
static NSString * const kDAIConfirmFollowKey         = @"dai_v104_confirm_follow";
static NSString * const kDAIConfirmLikeKey           = @"dai_v104_confirm_like";
static NSString * const kDAIConfirmCollectKey        = @"dai_v104_confirm_collect";
static NSString * const kDAILiveRealtimeCountKey     = @"dai_v104_live_realtime_count";
static NSString * const kDAIAutoSparkEnabledKey      = @"dai_v104_auto_spark_enabled";
static NSString * const kDAIAutoSparkMsgTextKey      = @"dai_v104_auto_spark_msg_text";
static NSString * const kDAIAutoSparkTimeWinOnKey    = @"dai_v104_auto_spark_time_win_on";
static NSString * const kDAIAutoSparkStartMinKey     = @"dai_v104_auto_spark_start_min";
static NSString * const kDAIAutoSparkEndMinKey       = @"dai_v104_auto_spark_end_min";
static NSString * const kDAIAutoSparkShowToastKey    = @"dai_v104_auto_spark_show_toast";
static NSString * const kDAIAutoSparkShowAllDoneKey  = @"dai_v104_auto_spark_show_all_done";
static NSString * const kDAIVideoMetaEnabledKey      = @"dai_v104_video_meta_enabled";
static NSString * const kDAIMiniAppAdSkipEnabledKey  = @"dai_v100_miniapp_ad_skip_enabled";
static NSString * const kDAIMiniAppAdSkipModeKey     = @"dai_v100_miniapp_ad_skip_mode";
static NSString * const kDAIMiniAppAdSkipToastKey    = @"dai_v100_miniapp_ad_skip_toast";
static NSString * const kDAIAutoCheckUpdateKey       = @"dai_v100_auto_check_update";
static NSString * const kDAITopBarCleanerEnabledKey  = @"dai_v101_topbar_cleaner_enabled";
static NSString * const kDAITopBarHideRedDotKey      = @"dai_v101_topbar_hide_reddot";
static NSString * const kDAITopBarCustomKeywordsKey  = @"dai_v101_topbar_custom_keywords";
static NSString * const kDAITopBarTabPrefixKey       = @"dai_v101_topbar_rm_";
static NSString * const kDAIAutoCleanCacheEnabledKey = @"dai_v101_auto_clean_cache_enabled";
static NSString * const kDAIAutoCleanCacheToastKey   = @"dai_v101_auto_clean_cache_toast";
static NSString * const kDAIGlassThemeEnabledKey     = @"dai_v103_glass_theme_enabled";
static NSString * const kDAIGlassMessageEnabledKey   = @"dai_v103_glass_msg_enabled";
static NSString * const kDAIGlassProfileEnabledKey   = @"dai_v103_glass_profile_enabled";
static NSString * const kDAIGlassTabBarEnabledKey    = @"dai_v103_glass_tabbar_enabled";
static NSString * const kDAIGlassMaterialStyleKey    = @"dai_v103_glass_material_style";
static NSString * const kDAIGlassAppearanceModeKey   = @"dai_v103_glass_appearance_mode";
static NSString * const kDAIGlassWallpaperPresetKey  = @"dai_v103_glass_wallpaper_preset";
static NSString * const kDAIGlassOpacityLevelKey     = @"dai_v103_glass_opacity_level";
static NSString * const kDAIGlassMsgQuickBarKey     = @"dai_v103_glass_msg_quickbar";
static NSString * const kDAIGlassProfHideVisitorKey = @"dai_v103_glass_prof_hide_visitor";
static NSString * const kDAIGlassProfHideShortKey   = @"dai_v103_glass_prof_hide_short";
static NSString * const kDAIGlassProfHideBannerKey  = @"dai_v103_glass_prof_hide_banner";
static NSString * const kDAIGlassCustomFontNameKey  = @"dai_v103_glass_font_psname";
static NSString * const kDAIGlassCustomFontDispKey  = @"dai_v103_glass_font_disp";
static NSString * const kDAIGlassFontScaleKey       = @"dai_v103_glass_font_scale";
static NSString * const kDAIGlassTextColorPresetKey = @"dai_v103_glass_text_color";
static NSString * const kDAICustomProfStatsOnKey    = @"dai_v103_custom_prof_on";
static NSString * const kDAICustomProfLikesKey      = @"dai_v103_custom_prof_likes";
static NSString * const kDAICustomProfFollowKey     = @"dai_v103_custom_prof_follow";
static NSString * const kDAICustomProfFansKey       = @"dai_v103_custom_prof_fans";
static NSString * const kDAICustomProfFanLvKey      = @"dai_v103_custom_prof_fanlv";
static NSString * const kDAILiveGiftDisclaimerKey    = @"dai_v103_live_gift_disclaimer";

static NSString * const kDAIPlaybackAutoPlayKey      = @"dai_v44_playback_autoplay";
static NSString * const kDAIPlaybackDefaultRateKey   = @"dai_v44_playback_default_rate";
static NSString * const kDAIPlaybackFullscreenKey    = @"dai_v451_playback_fullscreen";
static NSString * const kDAIPlaybackPinchGuardKey    = @"dai_v44_playback_pinch_guard";
static NSString * const kDAIPlaybackPauseCommentKey  = @"dai_v102_playback_pause_comment";
static NSString * const kDAIPlaybackAlwaysProgressKey = @"dai_v103_playback_always_progress";
static NSString * const kDAIPlaybackFilterAdsKey     = @"dai_v44_playback_filter_ads";
static NSString * const kDAIPlaybackFilterLiveKey    = @"dai_v44_playback_filter_live";
static NSString * const kDAIPlaybackLowLikesMinKey   = @"dai_v44_playback_low_likes_min";

static NSString * const kDAIRecallGuardEnabledKey    = @"dai_v451_recall_guard_enabled";
static NSString * const kDAIRecallShowToastKey       = @"dai_v45_recall_show_toast";

static NSString * const kDAIRunModeKey               = @"dai_v2_run_mode";
static NSString * const kDAISingleProviderKey        = @"dai_v2_single_provider";
static NSString * const kDAIParallelGeminiKey        = @"dai_v2_parallel_gemini";
static NSString * const kDAIParallelGPTKey           = @"dai_v2_parallel_gpt";
static NSString * const kDAIParallelDeepSeekKey      = @"dai_v2_parallel_deepseek";
static NSString * const kDAIRelayExtractorKey        = @"dai_v2_relay_extractor";
static NSString * const kDAIRelayWriterKey           = @"dai_v2_relay_writer";

static NSString * const kDAIGeminiBaseURLKey         = @"dai_gemini_base_url";
static NSString * const kDAIGeminiApiKeyKey          = @"dai_gemini_api_key";
static NSString * const kDAIGeminiModelKey           = @"dai_gemini_model";
static NSString * const kDAIGeminiOpenAICompatKey    = @"dai_v2_gemini_openai_compat";
static NSString * const kDAISendVideoGeminiKey       = @"dai_send_video_gemini";
static NSString * const kDAIMaxVideoMBKey            = @"dai_max_video_mb";

static NSString * const kDAIGPTBaseURLKey            = @"dai_gpt_base_url";
static NSString * const kDAIGPTApiKeyKey             = @"dai_gpt_api_key";
static NSString * const kDAIGPTModelKey              = @"dai_gpt_model";
static NSString * const kDAISendShotGPTKey           = @"dai_send_shot_gpt";

static NSString * const kDAIDeepSeekBaseURLKey       = @"dai_v2_deepseek_base_url";
static NSString * const kDAIDeepSeekApiKeyKey        = @"dai_v2_deepseek_api_key";
static NSString * const kDAIDeepSeekModelKey         = @"dai_v2_deepseek_model";
static NSString * const kDAIDeepSeekSendShotKey      = @"dai_v2_deepseek_send_shot";
static NSString * const kDAIDeepSeekThinkingKey      = @"dai_v2_deepseek_thinking";

static NSString * const kDAITemplateIdKey            = @"dai_v2_template_id";
static NSString * const kDAICustomPromptKey          = @"dai_custom_prompt";

static NSString * const kDAIButtonSizeKey            = @"dai_v2_button_size";
static NSString * const kDAIButtonAutoDockKey        = @"dai_v2_button_autodock";
static NSString * const kDAIConfirmAnalyzeKey        = @"dai_v2_confirm_analyze";
static NSString * const kDAICardWidthKey             = @"dai_v2_card_width";
static NSString * const kDAICardHeightKey            = @"dai_v2_card_height";

static NSString * const kDAIFetchedModelsPrefix      = @"dai_v2_fetched_models_";
static NSString * const kDAIHistoryKey               = @"dai_v2_history_items";

static NSString * const kDAIDefaultGeminiURL         = @"https://generativelanguage.googleapis.com";
static NSString * const kDAIDefaultGPTURL            = @"https://api.openai.com/v1";
static NSString * const kDAIDefaultDeepSeekURL       = @"https://api.deepseek.com/v1";

@implementation DAIModelOption
+ (instancetype)optionWithId:(NSString *)modelId tier:(NSString *)tier subtitle:(NSString *)subtitle vision:(BOOL)vision video:(BOOL)video {
    DAIModelOption *opt = [[DAIModelOption alloc] init];
    opt.modelId = modelId;
    opt.tierLabel = tier;
    opt.subtitle = subtitle;
    opt.supportsVision = vision;
    opt.supportsVideo = video;
    return opt;
}
@end

@implementation DAIURLPreset
+ (instancetype)presetWithTitle:(NSString *)title url:(NSString *)url openAICompat:(BOOL)compat {
    DAIURLPreset *p = [[DAIURLPreset alloc] init];
    p.title = title;
    p.urlString = url;
    p.isOpenAICompat = compat;
    return p;
}
@end

@implementation DAIPromptTemplate
+ (instancetype)templateWithId:(NSString *)tid title:(NSString *)title prompt:(NSString *)prompt {
    DAIPromptTemplate *t = [[DAIPromptTemplate alloc] init];
    t.templateId = tid;
    t.title = title;
    t.promptText = prompt;
    return t;
}
@end

@implementation DAIHistoryItem
- (NSDictionary *)toDictionary {
    return @{
        @"itemId": self.itemId ?: @"",
        @"createdAt": self.createdAt ?: @"",
        @"videoTitle": self.videoTitle ?: @"",
        @"authorName": self.authorName ?: @"",
        @"providerSummary": self.providerSummary ?: @"",
        @"contentText": self.contentText ?: @""
    };
}
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    DAIHistoryItem *item = [[DAIHistoryItem alloc] init];
    item.itemId = [dict[@"itemId"] isKindOfClass:[NSString class]] ? dict[@"itemId"] : [[NSUUID UUID] UUIDString];
    item.createdAt = [dict[@"createdAt"] isKindOfClass:[NSString class]] ? dict[@"createdAt"] : @"";
    item.videoTitle = [dict[@"videoTitle"] isKindOfClass:[NSString class]] ? dict[@"videoTitle"] : @"未命名视频";
    item.authorName = [dict[@"authorName"] isKindOfClass:[NSString class]] ? dict[@"authorName"] : @"";
    item.providerSummary = [dict[@"providerSummary"] isKindOfClass:[NSString class]] ? dict[@"providerSummary"] : @"";
    item.contentText = [dict[@"contentText"] isKindOfClass:[NSString class]] ? dict[@"contentText"] : @"";
    return item;
}
@end

@implementation DAIConfig

+ (instancetype)shared {
    static DAIConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DAIConfig alloc] init];
    });
    return instance;
}

+ (NSString *)pluginDisplayName {
    return @"全都能抖音助手";
}

+ (NSString *)pluginVersion {
    return @DAI_VERSION;
}

+ (NSString *)buildTimeString {
    return @DAI_BUILD_TIME;
}

+ (NSString *)repoURLString {
    return kDAIRepoURLString;
}

+ (NSString *)downloadPasscode {
    return kDAIDownloadPasscode;
}

- (NSUserDefaults *)defaults {
    return [NSUserDefaults standardUserDefaults];
}

static NSString *DAITrim(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *DAISanitizeKey(NSString *s) {
    NSString *k = DAITrim(s);
    if (k.length > 7 && [[k substringToIndex:7].lowercaseString isEqualToString:@"bearer "]) {
        k = DAITrim([k substringFromIndex:7]);
    }
    return k;
}

#pragma mark - Master & Notice

- (BOOL)pluginEnabled {
    if ([[self defaults] objectForKey:kDAIPluginEnabledKey] == nil) {
        return NO; // 默认关闭，需在抖音设置中开启
    }
    return [[self defaults] boolForKey:kDAIPluginEnabledKey];
}

- (void)setPluginEnabled:(BOOL)pluginEnabled {
    [[self defaults] setBool:pluginEnabled forKey:kDAIPluginEnabledKey];
}

- (BOOL)hasAcceptedNotice {
    return [[self defaults] boolForKey:kDAINoticeAcceptedKey];
}

- (void)setHasAcceptedNotice:(BOOL)hasAcceptedNotice {
    [[self defaults] setBool:hasAcceptedNotice forKey:kDAINoticeAcceptedKey];
}

#pragma mark - v3.1 Cleaner, Music & Joker Config

- (BOOL)cleanerExcludeMutualAndClose {
    if ([[self defaults] objectForKey:kDAICleanerExcludeMutualKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAICleanerExcludeMutualKey];
}
- (void)setCleanerExcludeMutualAndClose:(BOOL)v { [[self defaults] setBool:v forKey:kDAICleanerExcludeMutualKey]; }

- (NSInteger)cleanerInactiveDays {
    NSInteger d = [[self defaults] integerForKey:kDAICleanerInactiveDaysKey];
    return (d == 90 || d == 180 || d == 365) ? d : 180;
}
- (void)setCleanerInactiveDays:(NSInteger)d {
    [[self defaults] setInteger:(d > 0 ? d : 180) forKey:kDAICleanerInactiveDaysKey];
}

- (NSString *)musicAuddToken {
    return DAIKeychainLoadOrMigrate(kDAIMusicAuddTokenKey, [self defaults]);
}
- (void)setMusicAuddToken:(NSString *)token {
    DAIKeychainSave(kDAIMusicAuddTokenKey, DAITrim(token), [self defaults]);
}

- (BOOL)jokerEnabled {
    return [[self defaults] boolForKey:kDAIJokerEnabledKey];
}
- (void)setJokerEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIJokerEnabledKey];
    [[self defaults] synchronize];
}

- (BOOL)jokerAutoRestoreOnRestart {
    if ([[self defaults] objectForKey:kDAIJokerAutoRestoreKey] == nil) return NO; // default NO: persist disguise across app restarts!
    return [[self defaults] boolForKey:kDAIJokerAutoRestoreKey];
}
- (void)setJokerAutoRestoreOnRestart:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIJokerAutoRestoreKey];
    [[self defaults] synchronize];
}

- (BOOL)jokerPullRefreshRestore {
    if ([[self defaults] objectForKey:kDAIJokerPullRestoreKey] == nil) return NO; // 默认关闭，避免下拉刷新误关伪装
    return [[self defaults] boolForKey:kDAIJokerPullRestoreKey];
}
- (void)setJokerPullRefreshRestore:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIJokerPullRestoreKey];
    [[self defaults] synchronize];
}

- (BOOL)hasAcceptedJokerDisclaimer {
    return [[self defaults] boolForKey:kDAIJokerDisclaimerKey];
}
- (void)setHasAcceptedJokerDisclaimer:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIJokerDisclaimerKey];
    [[self defaults] synchronize];
}

- (NSString *)workParserEndpoint {
    return [[self defaults] stringForKey:kDAIWorkParserEndpointKey] ?: @"";
}
- (void)setWorkParserEndpoint:(NSString *)url {
    [[self defaults] setObject:DAITrim(url) forKey:kDAIWorkParserEndpointKey];
}

- (NSString *)workParserApiKey {
    return DAIKeychainLoadOrMigrate(kDAIWorkParserApiKeyKey, [self defaults]);
}
- (void)setWorkParserApiKey:(NSString *)key {
    DAIKeychainSave(kDAIWorkParserApiKeyKey, DAITrim(key), [self defaults]);
}

#pragma mark - v1.0.3 Live Room Local Gift Simulation

- (BOOL)liveLocalGiftEnabled {
    return [[self defaults] boolForKey:kDAILiveGiftEnabledKey];
}
- (void)setLiveLocalGiftEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveGiftEnabledKey];
}

- (long long)liveLocalDiamondConfigured {
    if ([[self defaults] objectForKey:kDAILiveGiftConfiguredDiaKey] == nil) return 9999999;
    long long v = [[self defaults] integerForKey:kDAILiveGiftConfiguredDiaKey];
    return MAX(0, v);
}
- (void)setLiveLocalDiamondConfigured:(long long)v {
    [[self defaults] setInteger:(NSInteger)MAX(0, MIN(999999999LL, v)) forKey:kDAILiveGiftConfiguredDiaKey];
}

- (long long)liveLocalDiamondCurrent {
    if ([[self defaults] objectForKey:kDAILiveGiftCurrentDiaKey] == nil) return self.liveLocalDiamondConfigured;
    long long v = [[self defaults] integerForKey:kDAILiveGiftCurrentDiaKey];
    return MAX(0, v);
}
- (void)setLiveLocalDiamondCurrent:(long long)v {
    [[self defaults] setInteger:(NSInteger)MAX(0, MIN(999999999LL, v)) forKey:kDAILiveGiftCurrentDiaKey];
}

- (BOOL)liveLocalWealthLevelEnabled {
    return [[self defaults] boolForKey:kDAILiveGiftWealthLevelEnabledKey];
}
- (void)setLiveLocalWealthLevelEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveGiftWealthLevelEnabledKey];
}

- (NSInteger)liveLocalWealthLevel {
    if ([[self defaults] objectForKey:kDAILiveGiftWealthLevelKey] == nil) return 75;
    NSInteger lv = [[self defaults] integerForKey:kDAILiveGiftWealthLevelKey];
    return MAX(1, MIN(75, lv));
}
- (void)setLiveLocalWealthLevel:(NSInteger)lv {
    [[self defaults] setInteger:MAX(1, MIN(75, lv)) forKey:kDAILiveGiftWealthLevelKey];
}

- (BOOL)liveLocalSyncRankEnabled {
    if ([[self defaults] objectForKey:kDAILiveGiftSyncRankKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAILiveGiftSyncRankKey];
}
- (void)setLiveLocalSyncRankEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveGiftSyncRankKey];
}

- (BOOL)liveLocalEnterBannerEnabled {
    if ([[self defaults] objectForKey:kDAILiveGiftEnterBannerKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAILiveGiftEnterBannerKey];
}
- (void)setLiveLocalEnterBannerEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveGiftEnterBannerKey];
}

- (BOOL)confirmFollowEnabled {
    return [[self defaults] boolForKey:kDAIConfirmFollowKey];
}
- (void)setConfirmFollowEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIConfirmFollowKey];
}

- (BOOL)confirmLikeEnabled {
    return [[self defaults] boolForKey:kDAIConfirmLikeKey];
}
- (void)setConfirmLikeEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIConfirmLikeKey];
}

- (BOOL)confirmCollectEnabled {
    return [[self defaults] boolForKey:kDAIConfirmCollectKey];
}
- (void)setConfirmCollectEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIConfirmCollectKey];
}

- (BOOL)liveRealtimeViewerCountEnabled {
    return [[self defaults] boolForKey:kDAILiveRealtimeCountKey];
}
- (void)setLiveRealtimeViewerCountEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveRealtimeCountKey];
}

#pragma mark - v1.0.4 Auto Spark (自动续火花)

- (BOOL)autoSparkEnabled {
    return [[self defaults] boolForKey:kDAIAutoSparkEnabledKey];
}
- (void)setAutoSparkEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoSparkEnabledKey];
}

- (NSString *)autoSparkMessageText {
    NSString *v = [[self defaults] stringForKey:kDAIAutoSparkMsgTextKey];
    return v.length > 0 ? v : @"🔥";
}
- (void)setAutoSparkMessageText:(NSString *)v {
    NSString *t = DAITrim(v);
    [[self defaults] setObject:(t.length > 0 ? t : @"🔥") forKey:kDAIAutoSparkMsgTextKey];
}

- (BOOL)autoSparkTimeWindowEnabled {
    return [[self defaults] boolForKey:kDAIAutoSparkTimeWinOnKey];
}
- (void)setAutoSparkTimeWindowEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoSparkTimeWinOnKey];
}

- (NSInteger)autoSparkStartMinute {
    if ([[self defaults] objectForKey:kDAIAutoSparkStartMinKey] == nil) return 8 * 60;
    NSInteger m = [[self defaults] integerForKey:kDAIAutoSparkStartMinKey];
    return MAX(0, MIN(1439, m));
}
- (void)setAutoSparkStartMinute:(NSInteger)v {
    [[self defaults] setInteger:MAX(0, MIN(1439, v)) forKey:kDAIAutoSparkStartMinKey];
}

- (NSInteger)autoSparkEndMinute {
    if ([[self defaults] objectForKey:kDAIAutoSparkEndMinKey] == nil) return 23 * 60;
    NSInteger m = [[self defaults] integerForKey:kDAIAutoSparkEndMinKey];
    return MAX(0, MIN(1439, m));
}
- (void)setAutoSparkEndMinute:(NSInteger)v {
    [[self defaults] setInteger:MAX(0, MIN(1439, v)) forKey:kDAIAutoSparkEndMinKey];
}

- (BOOL)autoSparkShowToast {
    if ([[self defaults] objectForKey:kDAIAutoSparkShowToastKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIAutoSparkShowToastKey];
}
- (void)setAutoSparkShowToast:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoSparkShowToastKey];
}

- (BOOL)autoSparkShowAllDoneToast {
    if ([[self defaults] objectForKey:kDAIAutoSparkShowAllDoneKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIAutoSparkShowAllDoneKey];
}
- (void)setAutoSparkShowAllDoneToast:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoSparkShowAllDoneKey];
}

#pragma mark - v1.0.4 Feed Video Exact Publish Time & IP/Location Label

- (BOOL)videoMetaLabelEnabled {
    if ([[self defaults] objectForKey:kDAIVideoMetaEnabledKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIVideoMetaEnabledKey];
}
- (void)setVideoMetaLabelEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIVideoMetaEnabledKey];
}

#pragma mark - Mini-Program Rewarded Video Ad Skip & Auto Update Checker

- (BOOL)miniAppAdSkipEnabled {
    return [[self defaults] boolForKey:kDAIMiniAppAdSkipEnabledKey];
}
- (void)setMiniAppAdSkipEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIMiniAppAdSkipEnabledKey];
}

- (NSInteger)miniAppAdSkipMode {
    NSInteger m = [[self defaults] integerForKey:kDAIMiniAppAdSkipModeKey];
    return (m == 2) ? 2 : 1;
}
- (void)setMiniAppAdSkipMode:(NSInteger)m {
    [[self defaults] setInteger:((m == 2) ? 2 : 1) forKey:kDAIMiniAppAdSkipModeKey];
}

- (BOOL)miniAppAdSkipShowToast {
    if ([[self defaults] objectForKey:kDAIMiniAppAdSkipToastKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIMiniAppAdSkipToastKey];
}
- (void)setMiniAppAdSkipShowToast:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIMiniAppAdSkipToastKey];
}

#pragma mark - v1.0.1 Customizable Home Top Bar Tab Remover

- (BOOL)topBarCleanerEnabled {
    return [[self defaults] boolForKey:kDAITopBarCleanerEnabledKey];
}
- (void)setTopBarCleanerEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAITopBarCleanerEnabledKey];
}

- (BOOL)topBarHideRedDot {
    return [[self defaults] boolForKey:kDAITopBarHideRedDotKey];
}
- (void)setTopBarHideRedDot:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAITopBarHideRedDotKey];
}

- (NSString *)topBarCustomKeywords {
    return [[self defaults] stringForKey:kDAITopBarCustomKeywordsKey] ?: @"";
}
- (void)setTopBarCustomKeywords:(NSString *)v {
    [[self defaults] setObject:DAITrim(v) forKey:kDAITopBarCustomKeywordsKey];
}

- (BOOL)topBarRemoveTabForKey:(NSString *)tabKey {
    if (tabKey.length == 0) return NO;
    return [[self defaults] boolForKey:[kDAITopBarTabPrefixKey stringByAppendingString:tabKey]];
}
- (void)setTopBarRemoveTab:(BOOL)remove forKey:(NSString *)tabKey {
    if (tabKey.length == 0) return;
    [[self defaults] setBool:remove forKey:[kDAITopBarTabPrefixKey stringByAppendingString:tabKey]];
}

#pragma mark - v1.0.1 Cold-Launch Auto Cache Cleaner

- (BOOL)autoCleanCacheEnabled {
    return [[self defaults] boolForKey:kDAIAutoCleanCacheEnabledKey];
}
- (void)setAutoCleanCacheEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoCleanCacheEnabledKey];
}

- (BOOL)autoCleanCacheShowToast {
    if ([[self defaults] objectForKey:kDAIAutoCleanCacheToastKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIAutoCleanCacheToastKey];
}
- (void)setAutoCleanCacheShowToast:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoCleanCacheToastKey];
}

#pragma mark - Glass Studio Theme (琉璃主题)

- (BOOL)glassThemeEnabled {
    return [[self defaults] boolForKey:kDAIGlassThemeEnabledKey];
}
- (void)setGlassThemeEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassThemeEnabledKey];
}

- (BOOL)glassMessagePageEnabled {
    if ([[self defaults] objectForKey:kDAIGlassMessageEnabledKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIGlassMessageEnabledKey];
}
- (void)setGlassMessagePageEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassMessageEnabledKey];
}

- (BOOL)glassProfilePageEnabled {
    if ([[self defaults] objectForKey:kDAIGlassProfileEnabledKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIGlassProfileEnabledKey];
}
- (void)setGlassProfilePageEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassProfileEnabledKey];
}

- (BOOL)glassTabBarEnabled {
    if ([[self defaults] objectForKey:kDAIGlassTabBarEnabledKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIGlassTabBarEnabledKey];
}
- (void)setGlassTabBarEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassTabBarEnabledKey];
}

- (NSInteger)glassMaterialStyle {
    NSInteger m = [[self defaults] integerForKey:kDAIGlassMaterialStyleKey];
    return (m >= 0 && m <= 2) ? m : 0;
}
- (void)setGlassMaterialStyle:(NSInteger)m {
    [[self defaults] setInteger:MAX(0, MIN(2, m)) forKey:kDAIGlassMaterialStyleKey];
}

- (NSInteger)glassAppearanceMode {
    NSInteger m = [[self defaults] integerForKey:kDAIGlassAppearanceModeKey];
    return (m >= 0 && m <= 2) ? m : 0;
}
- (void)setGlassAppearanceMode:(NSInteger)m {
    [[self defaults] setInteger:MAX(0, MIN(2, m)) forKey:kDAIGlassAppearanceModeKey];
}

- (NSInteger)glassWallpaperPreset {
    NSInteger p = [[self defaults] integerForKey:kDAIGlassWallpaperPresetKey];
    return (p >= 0 && p <= 3) ? p : 0;
}
- (void)setGlassWallpaperPreset:(NSInteger)p {
    [[self defaults] setInteger:MAX(0, MIN(3, p)) forKey:kDAIGlassWallpaperPresetKey];
}

- (double)glassOpacityLevel {
    if ([[self defaults] objectForKey:kDAIGlassOpacityLevelKey] == nil) return 0.55;
    double v = [[self defaults] doubleForKey:kDAIGlassOpacityLevelKey];
    return MAX(0.15, MIN(0.90, v));
}
- (void)setGlassOpacityLevel:(double)v {
    [[self defaults] setDouble:MAX(0.15, MIN(0.90, v)) forKey:kDAIGlassOpacityLevelKey];
}

- (BOOL)glassMessageQuickBarEnabled {
    if ([[self defaults] objectForKey:kDAIGlassMsgQuickBarKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIGlassMsgQuickBarKey];
}
- (void)setGlassMessageQuickBarEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassMsgQuickBarKey];
}

- (BOOL)glassProfileHideVisitor {
    return [[self defaults] boolForKey:kDAIGlassProfHideVisitorKey];
}
- (void)setGlassProfileHideVisitor:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassProfHideVisitorKey];
}

- (BOOL)glassProfileHideShortcuts {
    return [[self defaults] boolForKey:kDAIGlassProfHideShortKey];
}
- (void)setGlassProfileHideShortcuts:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassProfHideShortKey];
}

- (BOOL)glassProfileHideBannerCard {
    return [[self defaults] boolForKey:kDAIGlassProfHideBannerKey];
}
- (void)setGlassProfileHideBannerCard:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGlassProfHideBannerKey];
}

- (NSString *)glassCustomFontName {
    return [[self defaults] stringForKey:kDAIGlassCustomFontNameKey] ?: @"";
}
- (void)setGlassCustomFontName:(NSString *)v {
    [[self defaults] setObject:(v ?: @"") forKey:kDAIGlassCustomFontNameKey];
}

- (NSString *)glassCustomFontDisplayName {
    return [[self defaults] stringForKey:kDAIGlassCustomFontDispKey] ?: @"";
}
- (void)setGlassCustomFontDisplayName:(NSString *)v {
    [[self defaults] setObject:(v ?: @"") forKey:kDAIGlassCustomFontDispKey];
}

- (double)glassFontScale {
    if ([[self defaults] objectForKey:kDAIGlassFontScaleKey] == nil) return 1.0;
    double v = [[self defaults] doubleForKey:kDAIGlassFontScaleKey];
    return MAX(0.85, MIN(1.20, v));
}
- (void)setGlassFontScale:(double)v {
    [[self defaults] setDouble:MAX(0.85, MIN(1.20, v)) forKey:kDAIGlassFontScaleKey];
}

- (NSInteger)glassTextColorPreset {
    NSInteger m = [[self defaults] integerForKey:kDAIGlassTextColorPresetKey];
    return (m >= 0 && m <= 5) ? m : 0;
}
- (void)setGlassTextColorPreset:(NSInteger)m {
    [[self defaults] setInteger:MAX(0, MIN(5, m)) forKey:kDAIGlassTextColorPresetKey];
}

- (BOOL)customProfileStatsEnabled {
    return [[self defaults] boolForKey:kDAICustomProfStatsOnKey];
}
- (void)setCustomProfileStatsEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAICustomProfStatsOnKey];
}

- (NSString *)customProfileLikesText {
    return [[self defaults] stringForKey:kDAICustomProfLikesKey] ?: @"";
}
- (void)setCustomProfileLikesText:(NSString *)v {
    [[self defaults] setObject:(v ?: @"") forKey:kDAICustomProfLikesKey];
}

- (NSString *)customProfileFollowingText {
    return [[self defaults] stringForKey:kDAICustomProfFollowKey] ?: @"";
}
- (void)setCustomProfileFollowingText:(NSString *)v {
    [[self defaults] setObject:(v ?: @"") forKey:kDAICustomProfFollowKey];
}

- (NSString *)customProfileFollowersText {
    return [[self defaults] stringForKey:kDAICustomProfFansKey] ?: @"";
}
- (void)setCustomProfileFollowersText:(NSString *)v {
    [[self defaults] setObject:(v ?: @"") forKey:kDAICustomProfFansKey];
}

- (NSInteger)customProfileFanLevel {
    NSInteger lv = [[self defaults] integerForKey:kDAICustomProfFanLvKey];
    return (lv >= 1 && lv <= 99) ? lv : 0;
}
- (void)setCustomProfileFanLevel:(NSInteger)lv {
    [[self defaults] setInteger:MAX(0, MIN(99, lv)) forKey:kDAICustomProfFanLvKey];
}

- (BOOL)autoCheckUpdateEnabled {
    if ([[self defaults] objectForKey:kDAIAutoCheckUpdateKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIAutoCheckUpdateKey];
}
- (void)setAutoCheckUpdateEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIAutoCheckUpdateKey];
}

- (BOOL)hasAcceptedLiveGiftDisclaimer {
    return [[self defaults] boolForKey:kDAILiveGiftDisclaimerKey];
}
- (void)setHasAcceptedLiveGiftDisclaimer:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAILiveGiftDisclaimerKey];
}

#pragma mark - v4.4 Verified Playback & Feed Enhancements

- (BOOL)playbackAutoPlayNext { return [[self defaults] boolForKey:kDAIPlaybackAutoPlayKey]; }
- (void)setPlaybackAutoPlayNext:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackAutoPlayKey]; }

- (double)playbackDefaultRate {
    double r = [[self defaults] doubleForKey:kDAIPlaybackDefaultRateKey];
    return (r >= 0.75 && r <= 3.0) ? r : 1.0;
}
- (void)setPlaybackDefaultRate:(double)r {
    double clamped = (r >= 0.75 && r <= 3.0) ? r : 1.0;
    [[self defaults] setDouble:clamped forKey:kDAIPlaybackDefaultRateKey];
}

- (BOOL)playbackHomeFullscreen { return [[self defaults] boolForKey:kDAIPlaybackFullscreenKey]; }
- (void)setPlaybackHomeFullscreen:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackFullscreenKey]; }

- (BOOL)playbackPinchGuard { return [[self defaults] boolForKey:kDAIPlaybackPinchGuardKey]; }
- (void)setPlaybackPinchGuard:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackPinchGuardKey]; }

- (BOOL)playbackPauseOnComment { return [[self defaults] boolForKey:kDAIPlaybackPauseCommentKey]; }
- (void)setPlaybackPauseOnComment:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackPauseCommentKey]; }

- (BOOL)playbackAlwaysShowProgress { return [[self defaults] boolForKey:kDAIPlaybackAlwaysProgressKey]; }
- (void)setPlaybackAlwaysShowProgress:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackAlwaysProgressKey]; }

- (BOOL)playbackFilterAds { return [[self defaults] boolForKey:kDAIPlaybackFilterAdsKey]; }
- (void)setPlaybackFilterAds:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackFilterAdsKey]; }

- (BOOL)playbackFilterLive { return [[self defaults] boolForKey:kDAIPlaybackFilterLiveKey]; }
- (void)setPlaybackFilterLive:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackFilterLiveKey]; }

- (NSInteger)playbackLowLikesMin {
    return MAX(0, [[self defaults] integerForKey:kDAIPlaybackLowLikesMinKey]);
}
- (void)setPlaybackLowLikesMin:(NSInteger)v {
    [[self defaults] setInteger:MAX(0, v) forKey:kDAIPlaybackLowLikesMinKey];
}

- (NSInteger)activePlaybackFeatureCount {
    NSInteger c = 0;
    if (self.playbackAutoPlayNext) c++;
    if (fabs(self.playbackDefaultRate - 1.0) > 0.05) c++;
    if (self.playbackHomeFullscreen) c++;
    if (self.playbackPinchGuard) c++;
    if (self.playbackPauseOnComment) c++;
    if (self.playbackAlwaysShowProgress) c++;
    if (self.playbackFilterAds) c++;
    if (self.playbackFilterLive) c++;
    if (self.playbackLowLikesMin > 0) c++;
    if (self.playbackHighestQuality) c++;
    if (self.playbackCleanScreenEnabled) c++;
    if (self.playbackBlockNowPlaying) c++;
    if (self.playbackLongPressRate >= 1.25) c++;
    return c;
}

#pragma mark - v4.5 Verified Private Message Anti-Recall Guard

- (BOOL)recallGuardEnabled { return [[self defaults] boolForKey:kDAIRecallGuardEnabledKey]; }
- (void)setRecallGuardEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAIRecallGuardEnabledKey]; }

- (BOOL)recallShowToast {
    if ([[self defaults] objectForKey:kDAIRecallShowToastKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIRecallShowToastKey];
}
- (void)setRecallShowToast:(BOOL)v { [[self defaults] setBool:v forKey:kDAIRecallShowToastKey]; }

#pragma mark - Run Mode & Routing

- (DAIRunMode)runMode {
    if ([[self defaults] objectForKey:kDAIRunModeKey] == nil) {
        return DAIRunModeSingle;
    }
    return (DAIRunMode)[[self defaults] integerForKey:kDAIRunModeKey];
}

- (void)setRunMode:(DAIRunMode)runMode {
    [[self defaults] setInteger:runMode forKey:kDAIRunModeKey];
}

- (DAIProvider)singleProvider {
    if ([[self defaults] objectForKey:kDAISingleProviderKey] == nil) {
        return DAIProviderGemini;
    }
    return (DAIProvider)[[self defaults] integerForKey:kDAISingleProviderKey];
}

- (void)setSingleProvider:(DAIProvider)singleProvider {
    [[self defaults] setInteger:singleProvider forKey:kDAISingleProviderKey];
}

- (BOOL)parallelEnableGemini {
    if ([[self defaults] objectForKey:kDAIParallelGeminiKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIParallelGeminiKey];
}

- (void)setParallelEnableGemini:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIParallelGeminiKey];
}

- (BOOL)parallelEnableGPT {
    if ([[self defaults] objectForKey:kDAIParallelGPTKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIParallelGPTKey];
}

- (void)setParallelEnableGPT:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIParallelGPTKey];
}

- (BOOL)parallelEnableDeepSeek {
    if ([[self defaults] objectForKey:kDAIParallelDeepSeekKey] == nil) return NO;
    return [[self defaults] boolForKey:kDAIParallelDeepSeekKey];
}

- (void)setParallelEnableDeepSeek:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIParallelDeepSeekKey];
}

- (DAIProvider)relayExtractorProvider {
    if ([[self defaults] objectForKey:kDAIRelayExtractorKey] == nil) {
        return DAIProviderGemini;
    }
    return (DAIProvider)[[self defaults] integerForKey:kDAIRelayExtractorKey];
}

- (void)setRelayExtractorProvider:(DAIProvider)v {
    [[self defaults] setInteger:v forKey:kDAIRelayExtractorKey];
}

- (DAIProvider)relayWriterProvider {
    if ([[self defaults] objectForKey:kDAIRelayWriterKey] == nil) {
        return DAIProviderDeepSeek;
    }
    return (DAIProvider)[[self defaults] integerForKey:kDAIRelayWriterKey];
}

- (void)setRelayWriterProvider:(DAIProvider)v {
    [[self defaults] setInteger:v forKey:kDAIRelayWriterKey];
}

#pragma mark - Gemini

- (NSString *)geminiBaseURL {
    NSString *v = [[self defaults] stringForKey:kDAIGeminiBaseURLKey];
    return v.length > 0 ? v : kDAIDefaultGeminiURL;
}

- (void)setGeminiBaseURL:(NSString *)geminiBaseURL {
    [[self defaults] setObject:DAITrim(geminiBaseURL) forKey:kDAIGeminiBaseURLKey];
}

- (NSString *)geminiApiKey {
    return DAIKeychainLoadOrMigrate(kDAIGeminiApiKeyKey, [self defaults]);
}

- (void)setGeminiApiKey:(NSString *)geminiApiKey {
    DAIKeychainSave(kDAIGeminiApiKeyKey, DAISanitizeKey(geminiApiKey), [self defaults]);
}

- (NSString *)geminiModel {
    NSString *v = [[self defaults] stringForKey:kDAIGeminiModelKey];
    return v.length > 0 ? v : @"gemini-4-argon";
}

- (void)setGeminiModel:(NSString *)geminiModel {
    [[self defaults] setObject:DAITrim(geminiModel) forKey:kDAIGeminiModelKey];
}

- (BOOL)geminiUseOpenAICompat {
    return [[self defaults] boolForKey:kDAIGeminiOpenAICompatKey];
}

- (void)setGeminiUseOpenAICompat:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIGeminiOpenAICompatKey];
}

- (BOOL)sendVideoToGemini {
    if ([[self defaults] objectForKey:kDAISendVideoGeminiKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAISendVideoGeminiKey];
}

- (void)setSendVideoToGemini:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAISendVideoGeminiKey];
}

- (NSInteger)maxVideoMB {
    NSInteger v = [[self defaults] integerForKey:kDAIMaxVideoMBKey];
    return v > 0 ? v : 15;
}

- (void)setMaxVideoMB:(NSInteger)maxVideoMB {
    [[self defaults] setInteger:MAX(1, MIN(maxVideoMB, 50)) forKey:kDAIMaxVideoMBKey];
}

#pragma mark - GPT

- (NSString *)gptBaseURL {
    NSString *v = [[self defaults] stringForKey:kDAIGPTBaseURLKey];
    return v.length > 0 ? v : kDAIDefaultGPTURL;
}

- (void)setGptBaseURL:(NSString *)gptBaseURL {
    [[self defaults] setObject:DAITrim(gptBaseURL) forKey:kDAIGPTBaseURLKey];
}

- (NSString *)gptApiKey {
    return DAIKeychainLoadOrMigrate(kDAIGPTApiKeyKey, [self defaults]);
}

- (void)setGptApiKey:(NSString *)gptApiKey {
    DAIKeychainSave(kDAIGPTApiKeyKey, DAISanitizeKey(gptApiKey), [self defaults]);
}

- (NSString *)gptModel {
    NSString *v = [[self defaults] stringForKey:kDAIGPTModelKey];
    return v.length > 0 ? v : @"gpt-6.2-sol";
}

- (void)setGptModel:(NSString *)gptModel {
    [[self defaults] setObject:DAITrim(gptModel) forKey:kDAIGPTModelKey];
}

- (BOOL)sendScreenshotToGPT {
    if ([[self defaults] objectForKey:kDAISendShotGPTKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAISendShotGPTKey];
}

- (void)setSendScreenshotToGPT:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAISendShotGPTKey];
}

#pragma mark - DeepSeek

- (NSString *)deepseekBaseURL {
    NSString *v = [[self defaults] stringForKey:kDAIDeepSeekBaseURLKey];
    return v.length > 0 ? v : kDAIDefaultDeepSeekURL;
}

- (void)setDeepseekBaseURL:(NSString *)deepseekBaseURL {
    [[self defaults] setObject:DAITrim(deepseekBaseURL) forKey:kDAIDeepSeekBaseURLKey];
}

- (NSString *)deepseekApiKey {
    return DAIKeychainLoadOrMigrate(kDAIDeepSeekApiKeyKey, [self defaults]);
}

- (void)setDeepseekApiKey:(NSString *)deepseekApiKey {
    DAIKeychainSave(kDAIDeepSeekApiKeyKey, DAISanitizeKey(deepseekApiKey), [self defaults]);
}

- (NSString *)deepseekModel {
    NSString *v = [[self defaults] stringForKey:kDAIDeepSeekModelKey];
    return v.length > 0 ? v : @"deepseek-v4-pro";
}

- (void)setDeepseekModel:(NSString *)deepseekModel {
    [[self defaults] setObject:DAITrim(deepseekModel) forKey:kDAIDeepSeekModelKey];
}

- (BOOL)deepseekSendScreenshot {
    if ([[self defaults] objectForKey:kDAIDeepSeekSendShotKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIDeepSeekSendShotKey];
}

- (void)setDeepseekSendScreenshot:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIDeepSeekSendShotKey];
}

- (BOOL)deepseekThinkingEnabled {
    if ([[self defaults] objectForKey:kDAIDeepSeekThinkingKey] == nil) return NO;
    return [[self defaults] boolForKey:kDAIDeepSeekThinkingKey];
}

- (void)setDeepseekThinkingEnabled:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIDeepSeekThinkingKey];
}

#pragma mark - Prompt & UI

- (NSString *)selectedTemplateId {
    NSString *v = [[self defaults] stringForKey:kDAITemplateIdKey];
    return v.length > 0 ? v : @"study_notes";
}

- (void)setSelectedTemplateId:(NSString *)v {
    [[self defaults] setObject:v ?: @"study_notes" forKey:kDAITemplateIdKey];
}

- (NSString *)customPrompt {
    NSString *v = [[self defaults] stringForKey:kDAICustomPromptKey];
    return v.length > 0 ? v : [DAIConfig defaultPrompt];
}

- (void)setCustomPrompt:(NSString *)customPrompt {
    [[self defaults] setObject:customPrompt ?: @"" forKey:kDAICustomPromptKey];
}

- (void)resetPromptToDefault {
    [[self defaults] removeObjectForKey:kDAICustomPromptKey];
    self.selectedTemplateId = @"study_notes";
}

- (DAIButtonSizeStyle)buttonSizeStyle {
    if ([[self defaults] objectForKey:kDAIButtonSizeKey] == nil) return DAIButtonSizeMedium;
    return (DAIButtonSizeStyle)[[self defaults] integerForKey:kDAIButtonSizeKey];
}

- (void)setButtonSizeStyle:(DAIButtonSizeStyle)s {
    [[self defaults] setInteger:s forKey:kDAIButtonSizeKey];
}

- (BOOL)buttonAutoDockFade {
    if ([[self defaults] objectForKey:kDAIButtonAutoDockKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIButtonAutoDockKey];
}

- (void)setButtonAutoDockFade:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIButtonAutoDockKey];
}

- (BOOL)confirmBeforeAnalyze {
    if ([[self defaults] objectForKey:kDAIConfirmAnalyzeKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIConfirmAnalyzeKey];
}

- (void)setConfirmBeforeAnalyze:(BOOL)v {
    [[self defaults] setBool:v forKey:kDAIConfirmAnalyzeKey];
}

- (CGFloat)savedCardWidth {
    return (CGFloat)[[self defaults] doubleForKey:kDAICardWidthKey];
}

- (void)setSavedCardWidth:(CGFloat)w {
    [[self defaults] setDouble:w forKey:kDAICardWidthKey];
}

- (CGFloat)savedCardHeight {
    return (CGFloat)[[self defaults] doubleForKey:kDAICardHeightKey];
}

- (void)setSavedCardHeight:(CGFloat)h {
    [[self defaults] setDouble:h forKey:kDAICardHeightKey];
}

#pragma mark - Provider Accessors

- (NSString *)baseURLForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   return self.geminiBaseURL;
        case DAIProviderGPT:      return self.gptBaseURL;
        case DAIProviderDeepSeek: return self.deepseekBaseURL;
    }
}

- (void)setBaseURL:(NSString *)url forProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   self.geminiBaseURL = url; break;
        case DAIProviderGPT:      self.gptBaseURL = url; break;
        case DAIProviderDeepSeek: self.deepseekBaseURL = url; break;
    }
}

- (NSString *)apiKeyForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   return self.geminiApiKey;
        case DAIProviderGPT:      return self.gptApiKey;
        case DAIProviderDeepSeek: return self.deepseekApiKey;
    }
}

- (void)setApiKey:(NSString *)key forProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   self.geminiApiKey = key; break;
        case DAIProviderGPT:      self.gptApiKey = key; break;
        case DAIProviderDeepSeek: self.deepseekApiKey = key; break;
    }
}

- (NSString *)modelForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   return self.geminiModel;
        case DAIProviderGPT:      return self.gptModel;
        case DAIProviderDeepSeek: return self.deepseekModel;
    }
}

- (void)setModel:(NSString *)model forProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   self.geminiModel = model; break;
        case DAIProviderGPT:      self.gptModel = model; break;
        case DAIProviderDeepSeek: self.deepseekModel = model; break;
    }
}

- (NSArray<NSString *> *)cachedFetchedModelsForProvider:(DAIProvider)provider {
    NSString *key = [NSString stringWithFormat:@"%@%ld", kDAIFetchedModelsPrefix, (long)provider];
    NSArray *arr = [[self defaults] stringArrayForKey:key];
    return arr ?: @[];
}

- (void)setCachedFetchedModels:(NSArray<NSString *> *)models forProvider:(DAIProvider)provider {
    NSString *key = [NSString stringWithFormat:@"%@%ld", kDAIFetchedModelsPrefix, (long)provider];
    [[self defaults] setObject:models ?: @[] forKey:key];
}

#pragma mark - Display Names & Presets (Sorted Strongest -> Lightest)

+ (NSString *)displayNameForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   return @"Google Gemini";
        case DAIProviderGPT:      return @"OpenAI GPT";
        case DAIProviderDeepSeek: return @"DeepSeek";
    }
}

+ (NSString *)shortNameForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:   return @"Gemini";
        case DAIProviderGPT:      return @"GPT";
        case DAIProviderDeepSeek: return @"DeepSeek";
    }
}

+ (NSString *)displayNameForMode:(DAIRunMode)mode {
    switch (mode) {
        case DAIRunModeSingle:   return @"单模型直出";
        case DAIRunModeParallel: return @"多模型并行对比";
        case DAIRunModeRelay:    return @"双模型接力学习";
    }
}

+ (NSArray<DAIModelOption *> *)presetModelsForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:
            return @[
                [DAIModelOption optionWithId:@"gemini-4-carbon"         tier:@"S+ 旗舰" subtitle:@"适合深度科普/编程/复杂口播长视频" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-4-argon"          tier:@"S  主力" subtitle:@"适合干货教程/财经商业/综合视频·首选" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-4-neon"           tier:@"A+ 均衡" subtitle:@"适合日常知识/测评对比/多图画面" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-4-hydrogen"       tier:@"A  极速" subtitle:@"适合短平快资讯/热点速览视频" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-3.8-flash"        tier:@"A  高速" subtitle:@"适合全能听口播/看画面高速出笔记" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-3.6-flash"        tier:@"B+ 高速" subtitle:@"适合高频刷视频/高性价比总结" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-3-flash-preview"  tier:@"B+ 预览" subtitle:@"适合多模态画面与字幕信息提取" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-3.5-flash-lite"   tier:@"B  轻量" subtitle:@"适合短视频快摘要/轻量字幕整理" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-3.1-flash-lite"   tier:@"B  轻量" subtitle:@"适合极简要点提炼/低成本速看" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-2.5-pro"          tier:@"经典"   subtitle:@"适合旧中转站/长视频深度解析" vision:YES video:YES],
                [DAIModelOption optionWithId:@"gemini-2.5-flash"        tier:@"经典"   subtitle:@"适合旧中转站/日常口播总结" vision:YES video:YES]
            ];
        case DAIProviderGPT:
            return @[
                [DAIModelOption optionWithId:@"gpt-6.2-astra"  tier:@"S+ 旗舰" subtitle:@"适合深度逻辑/专业硬核/论文科普视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6-astra"    tier:@"S+ 旗舰" subtitle:@"适合复杂商业/技术架构拆解视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6.2-sol"    tier:@"S  主力" subtitle:@"适合全能学习笔记/干货总结·首选" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6.1-sol"    tier:@"S  主力" subtitle:@"适合日常知识整理/结构化提炼" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6-sol"      tier:@"A+ 均衡" subtitle:@"适合通用图文与口播总结视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6.1-terra"  tier:@"A+ 视觉" subtitle:@"适合爆款文案拆解/PPT截图/视觉写作" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-6-luna"     tier:@"A  轻量" subtitle:@"适合短视频快速划重点/高频低成本" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.5-pro"    tier:@"A+ 推理" subtitle:@"适合专业分析/代码与数理教程" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.5"        tier:@"A  主力" subtitle:@"适合综合干货/职场成长视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.4-pro"    tier:@"A  推理" subtitle:@"适合复杂推理/金融财经分析视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.4"        tier:@"A  均衡" subtitle:@"适合通用学习笔记/实操教程梳理" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.4-mini"   tier:@"B+ 轻量" subtitle:@"适合轻度干货/日常经验分享" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.4-nano"   tier:@"B  极速" subtitle:@"适合极速摘要/超短资讯视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.2-pro"    tier:@"B+ 稳定" subtitle:@"适合深度分析/长文案整理" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5.2"        tier:@"B+ 稳定" subtitle:@"适合稳定输出/常规知识视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5"          tier:@"B+ 稳定" subtitle:@"适合通用学习笔记/日常视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5-mini"     tier:@"B  轻量" subtitle:@"适合高性价比日常摘要" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-5-nano"     tier:@"B  极速" subtitle:@"适合极速提炼核心结论" vision:YES video:NO],
                [DAIModelOption optionWithId:@"o3"             tier:@"推理"   subtitle:@"适合数学解题/编程算法/硬核推理" vision:YES video:NO],
                [DAIModelOption optionWithId:@"o4-mini"        tier:@"推理"   subtitle:@"适合理科题解/高性价比逻辑推理" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-4.1"        tier:@"经典"   subtitle:@"适合精准指令遵循/脚本模板拆解" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-4o"         tier:@"经典"   subtitle:@"适合经典识图/PPT与图表截图视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"gpt-4o-mini"    tier:@"经典"   subtitle:@"适合旧中转站/轻量短视频摘要" vision:YES video:NO]
            ];
        case DAIProviderDeepSeek:
            return @[
                [DAIModelOption optionWithId:@"deepseek-v4-pro"   tier:@"S+ 旗舰" subtitle:@"适合中文深度笔记/商业思辨/接力精修·纯文本" vision:NO video:NO],
                [DAIModelOption optionWithId:@"deepseek-flash"    tier:@"S  多模态" subtitle:@"适合带图干货/PPT截图/日常识图视频" vision:YES video:NO],
                [DAIModelOption optionWithId:@"deepseek-reasoner" tier:@"经典推理" subtitle:@"适合逻辑推演/深度观点拆解·纯文本" vision:NO video:NO],
                [DAIModelOption optionWithId:@"deepseek-chat"     tier:@"经典对话" subtitle:@"适合口语文案总结/低成本日常整理·纯文本" vision:NO video:NO]
            ];
    }
}

+ (NSArray<DAIURLPreset *> *)urlPresetsForProvider:(DAIProvider)provider {
    switch (provider) {
        case DAIProviderGemini:
            return @[
                [DAIURLPreset presetWithTitle:@"Google 官方原生接口" url:@"https://generativelanguage.googleapis.com" openAICompat:NO],
                [DAIURLPreset presetWithTitle:@"Google 官方 OpenAI 兼容接口" url:@"https://generativelanguage.googleapis.com/v1beta/openai" openAICompat:YES],
                [DAIURLPreset presetWithTitle:@"OpenRouter 中转（OpenAI 兼容）" url:@"https://openrouter.ai/api/v1" openAICompat:YES]
            ];
        case DAIProviderGPT:
            return @[
                [DAIURLPreset presetWithTitle:@"OpenAI 官方接口" url:@"https://api.openai.com/v1" openAICompat:YES],
                [DAIURLPreset presetWithTitle:@"OpenRouter 中转" url:@"https://openrouter.ai/api/v1" openAICompat:YES]
            ];
        case DAIProviderDeepSeek:
            return @[
                [DAIURLPreset presetWithTitle:@"DeepSeek 官方接口" url:@"https://api.deepseek.com/v1" openAICompat:YES],
                [DAIURLPreset presetWithTitle:@"DeepSeek Beta 接口" url:@"https://api.deepseek.com/beta" openAICompat:YES],
                [DAIURLPreset presetWithTitle:@"硅基流动 SiliconFlow 中转" url:@"https://api.siliconflow.cn/v1" openAICompat:YES],
                [DAIURLPreset presetWithTitle:@"OpenRouter 中转" url:@"https://openrouter.ai/api/v1" openAICompat:YES]
            ];
    }
}

+ (NSString *)defaultPrompt {
    return @"请作为高效学习助手，基于提供的抖音视频内容（文案、画面或音视频）提炼结构化学习笔记，要求简洁清晰、去除废话：\n"
           @"### 1. 核心结论\n用 1~2 句话概括这条视频讲了什么。\n"
           @"### 2. 关键干货\n分点列出最重要的知识点、数据、方法或逻辑。\n"
           @"### 3. 可落地行动 / 避坑提醒\n观众看完可以直接照做的步骤或需要注意的坑（如无则略过）。";
}

+ (NSArray<DAIPromptTemplate *> *)promptTemplates {
    return @[
        [DAIPromptTemplate templateWithId:@"study_notes" title:@"学习笔记" prompt:[self defaultPrompt]],
        [DAIPromptTemplate templateWithId:@"viral_breakdown" title:@"爆款拆解" prompt:
         @"请作为短视频爆款编导，深度拆解这条抖音视频：\n"
         @"### 1. 黄金前 3 秒钩子\n它是如何留住用户的（痛点/反差/悬念/利益）？\n"
         @"### 2. 叙事结构与节奏\n按时间顺序梳理视频的起承转合和情绪转折点。\n"
         @"### 3. 流量密码与可复用模板\n提炼可直接套用到其他选题的开头话术或脚本公式。"],
        [DAIPromptTemplate templateWithId:@"transcript" title:@"口播逐字稿" prompt:
         @"请尽可能完整、准确地还原视频中的口播台词与画面重要字幕：\n"
         @"### 1. 完整口播/字幕整理\n按自然段分段输出，修正明显口癖但保留原意。\n"
         @"### 2. 画面补充信息\n列出画面中出现的关键图表、标题文字或演示要点。"],
        [DAIPromptTemplate templateWithId:@"fact_check" title:@"事实核查" prompt:
         @"请作为严谨的事实核查员，客观审视这条抖音视频的内容：\n"
         @"### 1. 核心主张提取\n列出视频中给出的关键结论、数据或建议。\n"
         @"### 2. 可信度与逻辑评估\n指出哪些观点有依据、哪些存在以偏概全、夸大宣传或营销话术。\n"
         @"### 3. 理性参考建议\n给出观众在采信前应进一步核实的要点。"],
        [DAIPromptTemplate templateWithId:@"custom" title:@"自定义提示词" prompt:@""]
    ];
}

- (NSString *)activePromptText {
    NSString *tid = self.selectedTemplateId;
    if ([tid isEqualToString:@"custom"]) {
        return self.customPrompt;
    }
    for (DAIPromptTemplate *t in [DAIConfig promptTemplates]) {
        if ([t.templateId isEqualToString:tid] && t.promptText.length > 0) {
            return t.promptText;
        }
    }
    return [DAIConfig defaultPrompt];
}

- (NSString *)activeTemplateTitle {
    NSString *tid = self.selectedTemplateId;
    for (DAIPromptTemplate *t in [DAIConfig promptTemplates]) {
        if ([t.templateId isEqualToString:tid]) {
            return t.title;
        }
    }
    return @"学习笔记";
}

#pragma mark - URL Normalization & Modality

+ (NSString *)stripTrailingSlashes:(NSString *)url {
    NSString *s = DAITrim(url);
    while ([s hasSuffix:@"/"]) {
        s = [s substringToIndex:s.length - 1];
    }
    if (s.length == 0) return s;
    if ([s.lowercaseString hasPrefix:@"http://"]) {
        NSURL *parsed = [NSURL URLWithString:s];
        NSString *host = parsed.host.lowercaseString ?: @"";
        BOOL isLocal = [host isEqualToString:@"localhost"] || [host isEqualToString:@"127.0.0.1"] || [host hasPrefix:@"192.168."] || [host hasPrefix:@"10."];
        if (!isLocal) {
            s = [@"https://" stringByAppendingString:[s substringFromIndex:7]];
        }
    } else if (![s.lowercaseString hasPrefix:@"https://"]) {
        s = [@"https://" stringByAppendingString:s];
    }
    return s;
}

+ (NSString *)normalizedOpenAIChatURL:(NSString *)rawURL defaultBase:(NSString *)defaultBase {
    NSString *u = [self stripTrailingSlashes:rawURL];
    if (u.length == 0) u = [self stripTrailingSlashes:defaultBase];
    if ([u hasSuffix:@"/chat/completions"]) {
        return u;
    }
    if ([u hasSuffix:@"/v1"] || [u hasSuffix:@"/beta"] || [u hasSuffix:@"/openai"] || [u hasSuffix:@"/v1beta/openai"]) {
        return [u stringByAppendingString:@"/chat/completions"];
    }
    if ([u containsString:@"/v1/"]) {
        return [u stringByAppendingString:@"/chat/completions"];
    }
    return [u stringByAppendingString:@"/v1/chat/completions"];
}

+ (NSString *)normalizedOpenAIModelsURL:(NSString *)rawURL defaultBase:(NSString *)defaultBase {
    NSString *chatURL = [self normalizedOpenAIChatURL:rawURL defaultBase:defaultBase];
    if ([chatURL hasSuffix:@"/chat/completions"]) {
        return [[chatURL substringToIndex:chatURL.length - @"/chat/completions".length] stringByAppendingString:@"/models"];
    }
    return [[self stripTrailingSlashes:chatURL] stringByAppendingString:@"/models"];
}

+ (NSString *)normalizedGeminiRootURL:(NSString *)rawURL {
    NSString *u = [self stripTrailingSlashes:rawURL];
    if (u.length == 0) return kDAIDefaultGeminiURL;
    if ([u hasSuffix:@"/v1beta"]) {
        u = [u substringToIndex:u.length - @"/v1beta".length];
    }
    return u;
}

+ (BOOL)deepSeekModelSupportsVision:(NSString *)modelId {
    NSString *low = [modelId lowercaseString];
    if ([low containsString:@"flash"] || [low containsString:@"vl"] || [low containsString:@"vision"]) {
        return YES;
    }
    return NO;
}

#pragma mark - Reset

- (void)resetPreferencesKeepingKeys:(BOOL)keepKeys {
    NSString *gKey = self.geminiApiKey;
    NSString *oKey = self.gptApiKey;
    NSString *dKey = self.deepseekApiKey;

    NSArray<NSString *> *keys = @[
        kDAIRunModeKey, kDAISingleProviderKey, kDAIParallelGeminiKey, kDAIParallelGPTKey, kDAIParallelDeepSeekKey,
        kDAIRelayExtractorKey, kDAIRelayWriterKey, kDAIGeminiBaseURLKey, kDAIGeminiModelKey, kDAIGeminiOpenAICompatKey,
        kDAISendVideoGeminiKey, kDAIMaxVideoMBKey, kDAIGPTBaseURLKey, kDAIGPTModelKey, kDAISendShotGPTKey,
        kDAIDeepSeekBaseURLKey, kDAIDeepSeekModelKey, kDAIDeepSeekSendShotKey, kDAIDeepSeekThinkingKey,
        kDAITemplateIdKey, kDAICustomPromptKey, kDAIButtonSizeKey, kDAIButtonAutoDockKey, kDAICardWidthKey, kDAICardHeightKey
    ];
    for (NSString *k in keys) {
        [[self defaults] removeObjectForKey:k];
    }
    if (!keepKeys) {
        self.geminiApiKey = @"";
        self.gptApiKey = @"";
        self.deepseekApiKey = @"";
    } else {
        self.geminiApiKey = gKey;
        self.gptApiKey = oKey;
        self.deepseekApiKey = dKey;
    }
}

#pragma mark - v1.2.0 New Feature Switches

- (BOOL)playbackHighestQuality { return [[self defaults] boolForKey:kDAIPlaybackHighestQualityKey]; }
- (void)setPlaybackHighestQuality:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackHighestQualityKey]; }

- (BOOL)playbackCleanScreenEnabled { return [[self defaults] boolForKey:kDAIPlaybackCleanScreenKey]; }
- (void)setPlaybackCleanScreenEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackCleanScreenKey]; }

- (BOOL)playbackCleanKeepProgress {
    if ([[self defaults] objectForKey:kDAIPlaybackCleanKeepProgKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIPlaybackCleanKeepProgKey];
}
- (void)setPlaybackCleanKeepProgress:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackCleanKeepProgKey]; }

- (BOOL)playbackCleanShowOnPause {
    if ([[self defaults] objectForKey:kDAIPlaybackCleanShowPauseKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIPlaybackCleanShowPauseKey];
}
- (void)setPlaybackCleanShowOnPause:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackCleanShowPauseKey]; }

- (BOOL)playbackBlockNowPlaying { return [[self defaults] boolForKey:kDAIPlaybackBlockNowPlayKey]; }
- (void)setPlaybackBlockNowPlaying:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPlaybackBlockNowPlayKey]; }

- (BOOL)authorFollowConfirmed { return [[self defaults] boolForKey:kDAIAuthorFollowConfirmedKey]; }
- (void)setAuthorFollowConfirmed:(BOOL)v { [[self defaults] setBool:v forKey:kDAIAuthorFollowConfirmedKey]; }

- (BOOL)privacyBlockReadReceipt { return [[self defaults] boolForKey:kDAIPrivacyBlockReadKey]; }
- (void)setPrivacyBlockReadReceipt:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPrivacyBlockReadKey]; }

- (BOOL)privacyHideTypingStatus { return [[self defaults] boolForKey:kDAIPrivacyHideTypingKey]; }
- (void)setPrivacyHideTypingStatus:(BOOL)v { [[self defaults] setBool:v forKey:kDAIPrivacyHideTypingKey]; }

- (BOOL)commentCopyStripAt { return [[self defaults] boolForKey:kDAICommentCopyStripAtKey]; }
- (void)setCommentCopyStripAt:(BOOL)v { [[self defaults] setBool:v forKey:kDAICommentCopyStripAtKey]; }

- (BOOL)blockDouyinUpdateEnabled { return [[self defaults] boolForKey:kDAIBlockDouyinUpdateKey]; }
- (void)setBlockDouyinUpdateEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBlockDouyinUpdateKey]; }

- (BOOL)directSaveNoWatermarkEnabled {
    if ([[self defaults] objectForKey:kDAIDirectSaveNoWatermarkKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIDirectSaveNoWatermarkKey];
}
- (void)setDirectSaveNoWatermarkEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAIDirectSaveNoWatermarkKey]; }

- (double)playbackLongPressRate {
    double r = [[self defaults] doubleForKey:kDAIPlaybackLongPressRateKey];
    return (r >= 1.25 && r <= 4.0) ? r : 0.0;
}
- (void)setPlaybackLongPressRate:(double)v {
    double clamped = (v >= 1.25 && v <= 4.0) ? v : 0.0;
    [[self defaults] setDouble:clamped forKey:kDAIPlaybackLongPressRateKey];
}

- (BOOL)commentMediaSaveEnabled {
    if ([[self defaults] objectForKey:kDAICommentMediaSaveKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAICommentMediaSaveKey];
}
- (void)setCommentMediaSaveEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAICommentMediaSaveKey]; }

- (BOOL)jokerShowCloneButton {
    if ([[self defaults] objectForKey:kDAIJokerShowCloneBtnKey] == nil) return YES;
    return [[self defaults] boolForKey:kDAIJokerShowCloneBtnKey];
}
- (void)setJokerShowCloneButton:(BOOL)v { [[self defaults] setBool:v forKey:kDAIJokerShowCloneBtnKey]; }

- (BOOL)bottomBarCleanerEnabled { return [[self defaults] boolForKey:kDAIBottomBarCleanerOnKey]; }
- (void)setBottomBarCleanerEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarCleanerOnKey]; }

- (BOOL)bottomBarHideShop { return [[self defaults] boolForKey:kDAIBottomBarHideShopKey]; }
- (void)setBottomBarHideShop:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHideShopKey]; }

- (BOOL)bottomBarHideNearby { return [[self defaults] boolForKey:kDAIBottomBarHideNearbyKey]; }
- (void)setBottomBarHideNearby:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHideNearbyKey]; }

- (BOOL)bottomBarHideFriends { return [[self defaults] boolForKey:kDAIBottomBarHideFriendsKey]; }
- (void)setBottomBarHideFriends:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHideFriendsKey]; }

- (BOOL)bottomBarHideShootPlus { return [[self defaults] boolForKey:kDAIBottomBarHidePlusKey]; }
- (void)setBottomBarHideShootPlus:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHidePlusKey]; }

- (BOOL)bottomBarHideMessage { return [[self defaults] boolForKey:kDAIBottomBarHideMsgKey]; }
- (void)setBottomBarHideMessage:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHideMsgKey]; }

- (BOOL)bottomBarHideRedDot { return [[self defaults] boolForKey:kDAIBottomBarHideRedDotKey]; }
- (void)setBottomBarHideRedDot:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarHideRedDotKey]; }

- (BOOL)bottomBarReplaceIcons { return [[self defaults] boolForKey:kDAIBottomBarReplaceIconsKey]; }
- (void)setBottomBarReplaceIcons:(BOOL)v { [[self defaults] setBool:v forKey:kDAIBottomBarReplaceIconsKey]; }

- (BOOL)liveCleanScreenEnabled { return [[self defaults] boolForKey:kDAILiveCleanScreenKey]; }
- (void)setLiveCleanScreenEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAILiveCleanScreenKey]; }

- (BOOL)liveHideWidgetsEnabled {
    NSUserDefaults *ud = [self defaults];
    return [ud boolForKey:kDAILiveHideWidgetsKey] || [ud boolForKey:kDAILiveHideShoppingCartKey] ||
           [ud boolForKey:kDAILiveHideRedEnvelopeKey] || [ud boolForKey:kDAILiveHideHourRankKey];
}
- (void)setLiveHideWidgetsEnabled:(BOOL)v {
    NSUserDefaults *ud = [self defaults];
    [ud setBool:v forKey:kDAILiveHideWidgetsKey];
    [ud setBool:v forKey:kDAILiveHideShoppingCartKey];
    [ud setBool:v forKey:kDAILiveHideRedEnvelopeKey];
    [ud setBool:v forKey:kDAILiveHideHourRankKey];
}
- (BOOL)liveHideShoppingCartEnabled { return [[self defaults] boolForKey:kDAILiveHideShoppingCartKey] || [[self defaults] boolForKey:kDAILiveHideWidgetsKey]; }
- (void)setLiveHideShoppingCartEnabled:(BOOL)v { [[self defaults] setBool:NO forKey:kDAILiveHideWidgetsKey]; [[self defaults] setBool:v forKey:kDAILiveHideShoppingCartKey]; }
- (BOOL)liveHideRedEnvelopeEnabled { return [[self defaults] boolForKey:kDAILiveHideRedEnvelopeKey] || [[self defaults] boolForKey:kDAILiveHideWidgetsKey]; }
- (void)setLiveHideRedEnvelopeEnabled:(BOOL)v { [[self defaults] setBool:NO forKey:kDAILiveHideWidgetsKey]; [[self defaults] setBool:v forKey:kDAILiveHideRedEnvelopeKey]; }
- (BOOL)liveHideHourRankBannerEnabled { return [[self defaults] boolForKey:kDAILiveHideHourRankKey] || [[self defaults] boolForKey:kDAILiveHideWidgetsKey]; }
- (void)setLiveHideHourRankBannerEnabled:(BOOL)v { [[self defaults] setBool:NO forKey:kDAILiveHideWidgetsKey]; [[self defaults] setBool:v forKey:kDAILiveHideHourRankKey]; }

- (BOOL)liveHighestQualityEnabled { return [[self defaults] boolForKey:kDAILiveHighestQualityKey]; }
- (void)setLiveHighestQualityEnabled:(BOOL)v { [[self defaults] setBool:v forKey:kDAILiveHighestQualityKey]; }

#pragma mark - Config JSON Backup & Restore (Excludes Sensitive API Keys)

static BOOL DAIIsBackupExcludedKey(NSString *k) {
    NSString *low = k.lowercaseString;
    if ([low containsString:@"api_key"] || [low containsString:@"apikey"] || [low containsString:@"token"]) return YES;
    if ([low containsString:@"recall_archive"] || [low containsString:@"recall_content"]) return YES;
    if ([low containsString:@"history_items"] || [low containsString:@"author_follow_confirmed"]) return YES;
    return NO;
}

- (NSString *)exportSettingsJSONString {
    NSDictionary<NSString *, id> *all = [[self defaults] dictionaryRepresentation];
    NSMutableDictionary<NSString *, id> *prefs = [NSMutableDictionary dictionary];
    for (NSString *k in all) {
        if (![k hasPrefix:@"dai_"]) continue;
        if (DAIIsBackupExcludedKey(k)) continue;
        id val = all[k];
        if ([val isKindOfClass:[NSString class]] ||
            [val isKindOfClass:[NSNumber class]] ||
            [val isKindOfClass:[NSArray class]] ||
            [val isKindOfClass:[NSDictionary class]]) {
            if ([NSJSONSerialization isValidJSONObject:@{@"v": val}]) {
                prefs[k] = val;
            }
        }
    }
    NSDictionary *payload = @{
        @"app": [DAIConfig pluginDisplayName],
        @"version": [DAIConfig pluginVersion],
        @"exportedAt": @((long long)[[NSDate date] timeIntervalSince1970]),
        @"preferences": prefs
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
    return data ? ([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"{}") : @"{}";
}

- (BOOL)importSettingsFromJSONString:(NSString *)jsonString error:(NSError * _Nullable * _Nullable)outError {
    if (![jsonString isKindOfClass:[NSString class]] || jsonString.length == 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:@"DAIConfigBackup" code:1 userInfo:@{NSLocalizedDescriptionKey: @"导入内容为空"}];
        }
        return NO;
    }
    NSData *data = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    NSError *parseErr = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseErr];
    if (parseErr || ![obj isKindOfClass:[NSDictionary class]]) {
        if (outError) {
            *outError = parseErr ?: [NSError errorWithDomain:@"DAIConfigBackup" code:2 userInfo:@{NSLocalizedDescriptionKey: @"JSON 格式无效"}];
        }
        return NO;
    }
    NSDictionary *dict = (NSDictionary *)obj;
    NSDictionary *prefs = [dict[@"preferences"] isKindOfClass:[NSDictionary class]] ? dict[@"preferences"] : dict;
    NSUserDefaults *ud = [self defaults];
    NSInteger imported = 0;
    for (id rawKey in prefs) {
        if (![rawKey isKindOfClass:[NSString class]]) continue;
        NSString *k = (NSString *)rawKey;
        if (![k hasPrefix:@"dai_"] || DAIIsBackupExcludedKey(k)) continue;
        id val = prefs[k];
        if ([val isKindOfClass:[NSString class]] ||
            [val isKindOfClass:[NSNumber class]] ||
            [val isKindOfClass:[NSArray class]] ||
            [val isKindOfClass:[NSDictionary class]]) {
            [ud setObject:val forKey:k];
            imported++;
        }
    }
    if (imported == 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:@"DAIConfigBackup" code:3 userInfo:@{NSLocalizedDescriptionKey: @"未检测到有效的插件配置字段"}];
        }
        return NO;
    }
    [ud synchronize];
    return YES;
}

#pragma mark - History

- (NSArray<DAIHistoryItem *> *)historyItems {
    NSArray *raw = [[self defaults] arrayForKey:kDAIHistoryKey];
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<DAIHistoryItem *> *out = [NSMutableArray array];
    for (id obj in raw) {
        DAIHistoryItem *item = [DAIHistoryItem fromDictionary:obj];
        if (item) [out addObject:item];
    }
    return out;
}

- (void)saveHistoryArray:(NSArray<DAIHistoryItem *> *)items {
    NSMutableArray *dicts = [NSMutableArray array];
    for (DAIHistoryItem *item in items) {
        [dicts addObject:[item toDictionary]];
    }
    [[self defaults] setObject:dicts forKey:kDAIHistoryKey];
}

- (void)addHistoryItem:(DAIHistoryItem *)item {
    if (!item || item.contentText.length == 0) return;
    NSMutableArray<DAIHistoryItem *> *list = [[self historyItems] mutableCopy];
    [list insertObject:item atIndex:0];
    while (list.count > 30) {
        [list removeLastObject];
    }
    [self saveHistoryArray:list];
}

- (void)deleteHistoryItemAtIndex:(NSUInteger)index {
    NSMutableArray<DAIHistoryItem *> *list = [[self historyItems] mutableCopy];
    if (index < list.count) {
        [list removeObjectAtIndex:index];
        [self saveHistoryArray:list];
    }
}

- (void)clearAllHistory {
    [[self defaults] removeObjectForKey:kDAIHistoryKey];
}

@end
