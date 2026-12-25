#import "DAIWorkInspector.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIVideoExtractor.h"
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - Model & Safe KVC Helpers

@interface DAIWorkDetailSnapshot : NSObject
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *douyinID;
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *secUID;
@property (nonatomic, copy) NSString *avatarURL;

@property (nonatomic, copy) NSString *fetchTimeStr;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, copy) NSString *ipLocation;
@property (nonatomic, copy) NSString *publishTimeStr;

@property (nonatomic, assign) long long playCount;
@property (nonatomic, assign) long long diggCount;
@property (nonatomic, assign) long long commentCount;
@property (nonatomic, assign) long long collectCount;
@property (nonatomic, assign) long long shareCount;
@property (nonatomic, assign) long long downloadCount;

@property (nonatomic, copy) NSString *workURL;
@property (nonatomic, copy) NSString *profileURL;

@property (nonatomic, assign) BOOL isPhotoAlbum;
@property (nonatomic, copy) NSString *videoDownloadURL;
@property (nonatomic, strong) NSArray<NSString *> *albumImageURLs;
@property (nonatomic, assign) BOOL playCountResolvedFromDetail;
@property (nonatomic, copy) NSString *playCountSourceHint;
@end

@implementation DAIWorkDetailSnapshot
@end

static id DAIWKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        return ((NSDictionary *)obj)[key];
    }
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAIWStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

static long long DAIWLong(id v) {
    if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    return 0;
}

static NSString *DAIWFirstHTTPFromObj(id obj) {
    if (!obj) return @"";
    if ([obj isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)obj;
        return ([s hasPrefix:@"http://"] || [s hasPrefix:@"https://"]) ? s : @"";
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)obj) {
            NSString *u = DAIWFirstHTTPFromObj(item);
            if (u.length > 0) return u;
        }
        return @"";
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        for (NSString *k in @[@"url_list", @"origin_url_list", @"urlList", @"originURLList", @"url"]) {
            NSString *u = DAIWFirstHTTPFromObj(d[k]);
            if (u.length > 0) return u;
        }
        return @"";
    }
    for (NSString *k in @[@"originURLList", @"URLList", @"urlList", @"origin_url_list", @"url_list"]) {
        id arr = DAIWKVC(obj, k);
        NSString *u = DAIWFirstHTTPFromObj(arr);
        if (u.length > 0) return u;
    }
    return @"";
}

static NSString *DAIWFormatEpoch(long long epoch) {
    if (epoch <= 0) return @"";
    if (epoch > 100000000000LL) epoch /= 1000LL; // handle ms timestamps
    NSDate *dt = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)epoch];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    df.timeZone = [NSTimeZone localTimeZone];
    return [df stringFromDate:dt] ?: @"";
}

static NSString *DAIWNowTimeString(void) {
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    df.timeZone = [NSTimeZone localTimeZone];
    return [df stringFromDate:[NSDate date]] ?: @"";
}

static NSString *DAIWFormatShortBadge(long long n) {
    if (n >= 100000000LL) return [NSString stringWithFormat:@"%.2f亿", (double)n / 100000000.0];
    if (n >= 10000LL) return [NSString stringWithFormat:@"%.1f万", (double)n / 10000.0];
    return @"";
}

static NSString *DAIWCleanIPLocation(NSString *raw) {
    if (raw.length == 0) return @"";
    NSString *s = [raw stringByReplacingOccurrencesOfString:@"IP属地：" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@"IP属地:" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@"发布于" withString:@""];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

#pragma mark - Extract Snapshot From Live AWEAwemeModel

static DAIWorkDetailSnapshot *DAIWExtractFromContext(DAIVideoContext *ctx) {
    DAIWorkDetailSnapshot *s = [[DAIWorkDetailSnapshot alloc] init];
    s.fetchTimeStr = DAIWNowTimeString();
    id aweme = ctx.rawAwemeModel;

    s.itemID = ctx.awemeID.length > 0 ? ctx.awemeID : DAIWStr(DAIWKVC(aweme, @"itemID") ?: DAIWKVC(aweme, @"awemeID") ?: DAIWKVC(aweme, @"aweme_id"));
    s.caption = ctx.descText.length > 0 ? ctx.descText : DAIWStr(DAIWKVC(aweme, @"descriptionString") ?: DAIWKVC(aweme, @"descriptionSimpleString") ?: DAIWKVC(aweme, @"desc") ?: DAIWKVC(aweme, @"itemTitle"));
    s.videoDownloadURL = ctx.videoURLString ?: @"";

    // Author fields
    id author = DAIWKVC(aweme, @"author");
    s.nickname = ctx.authorName.length > 0 ? ctx.authorName : DAIWStr(DAIWKVC(author, @"nickname"));
    for (NSString *k in @[@"uniqueIDForShow", @"uniqueID", @"uniqueId", @"unique_id", @"shortID", @"short_id"]) {
        NSString *v = DAIWStr(DAIWKVC(author, k));
        if (v.length > 0 && ![v isEqualToString:@"0"]) { s.douyinID = v; break; }
    }
    s.uid = DAIWStr(DAIWKVC(author, @"userID") ?: DAIWKVC(author, @"uid"));
    for (NSString *k in @[@"secUid", @"secUserID", @"sec_uid"]) {
        NSString *v = DAIWStr(DAIWKVC(author, k));
        if (v.length > 0) { s.secUID = v; break; }
    }
    for (NSString *k in @[@"avatarLarger", @"avatar300", @"avatarMedium", @"avatarThumb", @"avatar_larger", @"avatar_medium"]) {
        NSString *u = DAIWFirstHTTPFromObj(DAIWKVC(author, k));
        if (u.length > 0) { s.avatarURL = u; break; }
    }

    // Publish time & IP location
    long long cTime = DAIWLong(DAIWKVC(aweme, @"createTime") ?: DAIWKVC(aweme, @"create_time") ?: DAIWKVC(aweme, @"publishTime"));
    s.publishTimeStr = DAIWFormatEpoch(cTime);

    for (NSString *k in @[@"ipAttribution", @"ip_attribution", @"ipLocation", @"ip_location", @"ipLabel"]) {
        NSString *ip = DAIWCleanIPLocation(DAIWStr(DAIWKVC(aweme, k)));
        if (ip.length > 0) { s.ipLocation = ip; break; }
    }
    if (s.ipLocation.length == 0) {
        id poi = DAIWKVC(aweme, @"poiInfo");
        NSString *city = DAIWStr(DAIWKVC(poi, @"city"));
        if (city.length > 0) s.ipLocation = city;
    }

    // Statistics
    id stats = DAIWKVC(aweme, @"statistics");
    if (stats) {
        s.playCount = DAIWLong(DAIWKVC(stats, @"playCount") ?: DAIWKVC(stats, @"play_count") ?: DAIWKVC(stats, @"play_count_exact") ?: DAIWKVC(stats, @"play_count_fuzzy"));
        s.diggCount = DAIWLong(DAIWKVC(stats, @"diggCount") ?: DAIWKVC(stats, @"digg_count"));
        s.commentCount = DAIWLong(DAIWKVC(stats, @"commentCount") ?: DAIWKVC(stats, @"comment_count"));
        s.collectCount = DAIWLong(DAIWKVC(stats, @"collectCount") ?: DAIWKVC(stats, @"collect_count"));
        s.shareCount = DAIWLong(DAIWKVC(stats, @"shareCount") ?: DAIWKVC(stats, @"share_count"));
        s.downloadCount = DAIWLong(DAIWKVC(stats, @"downloadCount") ?: DAIWKVC(stats, @"download_count"));
    }

    // Album images detection
    NSMutableArray<NSString *> *albumURLs = [NSMutableArray array];
    for (NSString *imgKey in @[@"albumImages", @"images"]) {
        id arr = DAIWKVC(aweme, imgKey);
        if ([arr isKindOfClass:[NSArray class]] && [(NSArray *)arr count] > 0) {
            for (id imgObj in (NSArray *)arr) {
                NSString *u = DAIWFirstHTTPFromObj(imgObj);
                if (u.length == 0) u = DAIWFirstHTTPFromObj(DAIWKVC(imgObj, @"urlList") ?: DAIWKVC(imgObj, @"originURLList"));
                if (u.length > 0) [albumURLs addObject:u];
            }
            if (albumURLs.count > 0) break;
        }
    }
    s.albumImageURLs = albumURLs;
    s.isPhotoAlbum = (albumURLs.count > 0 || DAIWLong(DAIWKVC(aweme, @"awemeType")) == 68);

    // Fallback video URL directly from model if needed
    if (s.videoDownloadURL.length == 0) {
        id videoObj = DAIWKVC(aweme, @"video");
        for (NSString *vk in @[@"playURL", @"h264URL", @"downloadURL", @"play_addr"]) {
            NSString *u = DAIWFirstHTTPFromObj(DAIWKVC(videoObj, vk));
            if (u.length > 0) { s.videoDownloadURL = u; break; }
        }
    }

    // Links
    if (s.itemID.length > 0) {
        s.workURL = [NSString stringWithFormat:@"https://www.iesdouyin.com/share/video/%@", s.itemID];
    } else {
        s.workURL = @"";
    }
    if (s.secUID.length > 0) {
        s.profileURL = [NSString stringWithFormat:@"https://www.douyin.com/user/%@", s.secUID];
    } else {
        s.profileURL = @"";
    }

    return s;
}

static NSString * const kDAITikHubDashboardURL = @"https://user.tikhub.io";

static long long DAIWExtractPlayCountFromObjDeep(id obj, NSInteger depth) {
    if (!obj || depth > 6) return 0;
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)obj) {
            long long found = DAIWExtractPlayCountFromObjDeep(item, depth + 1);
            if (found > 0) return found;
        }
        return 0;
    }
    if (![obj isKindOfClass:[NSDictionary class]]) return 0;
    NSDictionary *dict = (NSDictionary *)obj;
    for (NSString *k in @[@"play_count_exact", @"play_count", @"playCount", @"play_count_fuzzy", @"view_count", @"views"]) {
        id v = dict[k];
        if ([v isKindOfClass:[NSNumber class]] && [v longLongValue] > 0) return [v longLongValue];
        if ([v isKindOfClass:[NSString class]]) {
            NSString *clean = [(NSString *)v stringByReplacingOccurrencesOfString:@"," withString:@""];
            long long parsed = [clean longLongValue];
            if (parsed > 0) return parsed;
        }
    }
    for (NSString *subKey in @[@"statistics_list", @"statistics", @"data", @"result", @"aweme_detail", @"aweme_list", @"video_info", @"item"]) {
        id sub = dict[subKey];
        if (sub) {
            long long found = DAIWExtractPlayCountFromObjDeep(sub, depth + 1);
            if (found > 0) return found;
        }
    }
    return 0;
}

static void DAIWQueryParserURLsSequentially(NSArray<NSString *> *urlList,
                                            NSUInteger index,
                                            NSString *rawKey,
                                            NSString *apiKeyHeaderVal,
                                            BOOL isTikHubMode,
                                            DAIWorkDetailSnapshot *snap,
                                            void (^completion)(BOOL updated, NSString * _Nullable note)) {
    if (index >= urlList.count) {
        snap.playCountResolvedFromDetail = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(NO, isTikHubMode ? @"TikHub 暂未返回播放量（请检查 Key 或额度）" : @"解析接口未返回播放量");
        });
        return;
    }

    NSURL *reqURL = [NSURL URLWithString:urlList[index]];
    if (!reqURL) {
        DAIWQueryParserURLsSequentially(urlList, index + 1, rawKey, apiKeyHeaderVal, isTikHubMode, snap, completion);
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:reqURL];
    req.timeoutInterval = 12.0;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (rawKey.length > 0) {
        [req setValue:apiKeyHeaderVal forHTTPHeaderField:@"Authorization"];
        if (!isTikHubMode) {
            [req setValue:rawKey forHTTPHeaderField:@"X-API-Key"];
        }
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = 12.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        BOOL changed = NO;
        NSString *errNote = nil;
        NSInteger statusCode = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;

        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *root = (NSDictionary *)obj;
                long long pc = DAIWExtractPlayCountFromObjDeep(root, 0);
                if (pc > 0) {
                    snap.playCount = pc;
                    snap.playCountSourceHint = isTikHubMode ? @"TikHub 精确" : @"解析接口";
                    changed = YES;
                }
                // Also inspect nested payload or statistics_list[0] for IP / stats enrichment
                NSDictionary *payload = root;
                for (NSString *k in @[@"data", @"result", @"aweme_detail", @"video_info", @"item"]) {
                    if ([payload[k] isKindOfClass:[NSDictionary class]]) {
                        payload = payload[k];
                    }
                }
                NSDictionary *st = nil;
                if ([payload[@"statistics_list"] isKindOfClass:[NSArray class]] && ((NSArray *)payload[@"statistics_list"]).count > 0 && [((NSArray *)payload[@"statistics_list"]).firstObject isKindOfClass:[NSDictionary class]]) {
                    st = ((NSArray *)payload[@"statistics_list"]).firstObject;
                } else if ([payload[@"statistics"] isKindOfClass:[NSDictionary class]]) {
                    st = payload[@"statistics"];
                } else {
                    st = payload;
                }
                if ([st isKindOfClass:[NSDictionary class]]) {
                    long long dc = DAIWLong(st[@"digg_count"] ?: st[@"diggCount"]);
                    long long cc = DAIWLong(st[@"comment_count"] ?: st[@"commentCount"]);
                    long long colc = DAIWLong(st[@"collect_count"] ?: st[@"collectCount"]);
                    long long sc = DAIWLong(st[@"share_count"] ?: st[@"shareCount"]);
                    long long dlc = DAIWLong(st[@"download_count"] ?: st[@"downloadCount"]);
                    if (dc > snap.diggCount) { snap.diggCount = dc; changed = YES; }
                    if (cc > snap.commentCount) { snap.commentCount = cc; changed = YES; }
                    if (colc > snap.collectCount) { snap.collectCount = colc; changed = YES; }
                    if (sc > snap.shareCount) { snap.shareCount = sc; changed = YES; }
                    if (dlc > snap.downloadCount) { snap.downloadCount = dlc; changed = YES; }
                }
                if (snap.ipLocation.length == 0) {
                    NSString *ip = DAIWCleanIPLocation(DAIWStr(payload[@"ip_location"] ?: payload[@"ip_attribution"] ?: payload[@"ip"] ?: payload[@"ip_label"]));
                    if (ip.length > 0) { snap.ipLocation = ip; changed = YES; }
                }
                if (statusCode == 401 || statusCode == 403) {
                    errNote = @"API Key 无效或余额不足（401/403）";
                }
            }
        }

        if (snap.playCount > 0 || errNote.length > 0) {
            snap.playCountResolvedFromDetail = YES;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(changed, errNote);
            });
            return;
        }
        // Try next fallback URL (e.g. TikHub .dev mirror or fetch_one_video)
        DAIWQueryParserURLsSequentially(urlList, index + 1, rawKey, apiKeyHeaderVal, isTikHubMode, snap, completion);
    }] resume];
}

static void DAIWEnrichSnapshotViaExternalParserEndpoint(DAIWorkDetailSnapshot *snap, void (^completion)(BOOL updated, NSString * _Nullable note)) {
    NSString *endpoint = [[DAIConfig shared].workParserEndpoint stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *apiKey = [[DAIConfig shared].workParserApiKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!snap || snap.itemID.length == 0 || (endpoint.length == 0 && apiKey.length == 0)) {
        if (completion) completion(NO, nil);
        return;
    }

    NSString *shareURL = [NSString stringWithFormat:@"https://www.douyin.com/video/%@", snap.itemID];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encodedURL = [shareURL stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: shareURL;
    NSString *rawKey = apiKey;
    if (rawKey.length > 7 && [[rawKey substringToIndex:7].lowercaseString isEqualToString:@"bearer "]) {
        rawKey = [[rawKey substringFromIndex:7] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    NSString *encodedKey = [rawKey stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: rawKey;
    NSString *authVal = (apiKey.length > 7 && [[apiKey substringToIndex:7].lowercaseString isEqualToString:@"bearer "])
        ? apiKey
        : [NSString stringWithFormat:@"Bearer %@", rawKey];

    // Built-in TikHub single-key mode when endpoint is empty and API Key is provided!
    if (endpoint.length == 0 && rawKey.length > 0) {
        NSArray<NSString *> *tikhubURLs = @[
            [NSString stringWithFormat:@"https://api.tikhub.io/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids=%@", snap.itemID],
            [NSString stringWithFormat:@"https://api.tikhub.dev/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids=%@", snap.itemID],
            [NSString stringWithFormat:@"https://api.tikhub.io/api/v1/douyin/app/v3/fetch_one_video?aweme_id=%@", snap.itemID]
        ];
        DAIWQueryParserURLsSequentially(tikhubURLs, 0, rawKey, authVal, YES, snap, completion);
        return;
    }

    NSString *reqURLStr = endpoint;
    BOOL hasUrlPlaceholder = ([reqURLStr containsString:@"{url}"] || [reqURLStr containsString:@"{aweme_id}"]);
    if ([reqURLStr containsString:@"{url}"]) {
        reqURLStr = [reqURLStr stringByReplacingOccurrencesOfString:@"{url}" withString:encodedURL];
    }
    if ([reqURLStr containsString:@"{aweme_id}"]) {
        reqURLStr = [reqURLStr stringByReplacingOccurrencesOfString:@"{aweme_id}" withString:snap.itemID];
    }
    if ([reqURLStr containsString:@"{key}"]) {
        reqURLStr = [reqURLStr stringByReplacingOccurrencesOfString:@"{key}" withString:encodedKey];
    }
    if ([reqURLStr containsString:@"{api_key}"]) {
        reqURLStr = [reqURLStr stringByReplacingOccurrencesOfString:@"{api_key}" withString:encodedKey];
    }

    if (!hasUrlPlaceholder) {
        if ([reqURLStr hasSuffix:@"="]) {
            reqURLStr = [reqURLStr stringByAppendingString:encodedURL];
        } else if ([reqURLStr containsString:@"?"]) {
            reqURLStr = [NSString stringWithFormat:@"%@&url=%@", reqURLStr, encodedURL];
        } else {
            reqURLStr = [NSString stringWithFormat:@"%@?url=%@", reqURLStr, encodedURL];
        }
    }

    DAIWQueryParserURLsSequentially(@[reqURLStr], 0, rawKey, authVal, NO, snap, completion);
}

#pragma mark - Enrich Missing PlayCount / Detail via Native Signed AWENetworkService

static void DAIWEnrichSnapshotViaNativeDetailAPI(DAIWorkDetailSnapshot *snap, void (^completion)(BOOL updated)) {
    if (!snap || snap.itemID.length == 0) {
        if (completion) completion(NO);
        return;
    }

    Class netCls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:completion:");
    if (!netCls || ![netCls respondsToSelector:sel]) {
        if (completion) completion(NO);
        return;
    }

    NSString *url = @"https://aweme.snssdk.com/aweme/v1/aweme/detail/";
    NSDictionary *params = @{ @"aweme_id": snap.itemID };

    void (^cb)(id, NSError *) = ^(id resp, NSError *err) {
        BOOL changed = NO;
        if ([resp isKindOfClass:[NSDictionary class]]) {
            NSDictionary *detail = resp[@"aweme_detail"];
            if ([detail isKindOfClass:[NSDictionary class]]) {
                NSDictionary *st = detail[@"statistics"];
                if ([st isKindOfClass:[NSDictionary class]]) {
                    long long pc = DAIWLong(st[@"play_count"] ?: st[@"play_count_exact"]);
                    long long dc = DAIWLong(st[@"digg_count"]);
                    long long cc = DAIWLong(st[@"comment_count"]);
                    long long colc = DAIWLong(st[@"collect_count"]);
                    long long sc = DAIWLong(st[@"share_count"]);
                    long long dlc = DAIWLong(st[@"download_count"]);
                    if (pc > snap.playCount) { snap.playCount = pc; changed = YES; }
                    if (dc > snap.diggCount) { snap.diggCount = dc; changed = YES; }
                    if (cc > snap.commentCount) { snap.commentCount = cc; changed = YES; }
                    if (colc > snap.collectCount) { snap.collectCount = colc; changed = YES; }
                    if (sc > snap.shareCount) { snap.shareCount = sc; changed = YES; }
                    if (dlc > snap.downloadCount) { snap.downloadCount = dlc; changed = YES; }
                }
                if (snap.ipLocation.length == 0) {
                    NSString *ip = DAIWCleanIPLocation(DAIWStr(detail[@"ip_label"] ?: detail[@"ip_attribution"]));
                    if (ip.length > 0) { snap.ipLocation = ip; changed = YES; }
                }
                if (snap.publishTimeStr.length == 0) {
                    long long ct = DAIWLong(detail[@"create_time"]);
                    if (ct > 0) { snap.publishTimeStr = DAIWFormatEpoch(ct); changed = YES; }
                }
                NSDictionary *au = detail[@"author"];
                if ([au isKindOfClass:[NSDictionary class]]) {
                    if (snap.douyinID.length == 0) {
                        NSString *did = DAIWStr(au[@"unique_id"] ?: au[@"short_id"]);
                        if (did.length > 0 && ![did isEqualToString:@"0"]) { snap.douyinID = did; changed = YES; }
                    }
                    if (snap.uid.length == 0) {
                        NSString *u = DAIWStr(au[@"uid"]);
                        if (u.length > 0) { snap.uid = u; changed = YES; }
                    }
                    if (snap.secUID.length == 0) {
                        NSString *su = DAIWStr(au[@"sec_uid"]);
                        if (su.length > 0) {
                            snap.secUID = su;
                            snap.profileURL = [NSString stringWithFormat:@"https://www.douyin.com/user/%@", su];
                            changed = YES;
                        }
                    }
                }
            }
        }
        snap.playCountResolvedFromDetail = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(changed);
        });
    };

    @try {
        ((id (*)(id, SEL, id, id, id))objc_msgSend)(netCls, sel, url, params, cb);
    } @catch (NSException *e) {
        snap.playCountResolvedFromDetail = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(NO);
        });
    }
}

#pragma mark - Warm Amber Work Detail Modal ViewController

@interface DAIWorkInspectorViewController : UIViewController
@property (nonatomic, strong) DAIWorkDetailSnapshot *snap;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIButton *downloadBtn;
@property (nonatomic, strong) UIButton *exportInfoBtn;
@property (nonatomic, strong) UIButton *saveAvatarBtn;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *nicknameLabel;
@property (nonatomic, strong) UILabel *authorMetaLabel;
@property (nonatomic, strong) UILabel *playValLabel;
@property (nonatomic, strong) UILabel *playSubLabel;
@property (nonatomic, strong) UILabel *diggValLabel;
@property (nonatomic, strong) UILabel *commentValLabel;
@property (nonatomic, strong) UILabel *collectValLabel;
@property (nonatomic, strong) UILabel *shareValLabel;
@property (nonatomic, strong) UILabel *downloadValLabel;
@property (nonatomic, strong) UILabel *detailMetaLabel;
@property (nonatomic, strong) UILabel *workLinkLabel;
@property (nonatomic, strong) UILabel *profileLinkLabel;
@property (nonatomic, strong) UIButton *parserEndpointBtn;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, assign) BOOL isDownloading;
@property (nonatomic, copy, nullable) NSString *pendingTempVideoPath;
@end

@implementation DAIWorkInspectorViewController

- (instancetype)initWithSnapshot:(DAIWorkDetailSnapshot *)snap {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _snap = snap;
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];

    UIControl *backdrop = [[UIControl alloc] init];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [backdrop addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:backdrop];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];

    [self buildAmberCardUI];
    [self bindSnapshotToUI];
    [self loadAvatarAsync];
    [self runEnrichmentPipeline];
}

- (void)runEnrichmentPipeline {
    if (self.snap.itemID.length == 0) {
        self.snap.playCountResolvedFromDetail = YES;
        [self bindSnapshotToUI];
        return;
    }

    NSString *extEndpoint = [DAIConfig shared].workParserEndpoint;
    NSString *extKey = [DAIConfig shared].workParserApiKey;
    BOOL hasExtParser = (extEndpoint.length > 0 || extKey.length > 0);
    __weak typeof(self) weakSelf = self;

    // 1. If user configured a TikHub API Key (single-key mode) or custom external parser endpoint, query it for exact playCount!
    if (hasExtParser && self.snap.playCount <= 0) {
        self.snap.playCountResolvedFromDetail = NO;
        [self bindSnapshotToUI];
        DAIWEnrichSnapshotViaExternalParserEndpoint(self.snap, ^(BOOL updated, NSString * _Nullable note) {
            if (!weakSelf) return;
            [weakSelf bindSnapshotToUI];
            if (updated) {
                [weakSelf showInlineToast:@"✅ 已获取到真实精确播放量"];
            } else if (note.length > 0) {
                [weakSelf showInlineToast:note];
            }
        });
    }

    // 2. Also enrich missing IP / author / native stats via Douyin's signed detail API
    if (self.snap.playCount <= 0 || self.snap.ipLocation.length == 0 || self.snap.secUID.length == 0) {
        DAIWEnrichSnapshotViaNativeDetailAPI(self.snap, ^(BOOL updated) {
            if (!weakSelf) return;
            if (!hasExtParser) {
                weakSelf.snap.playCountResolvedFromDetail = YES;
            }
            [weakSelf bindSnapshotToUI];
        });
    } else if (!hasExtParser) {
        self.snap.playCountResolvedFromDetail = YES;
        [self bindSnapshotToUI];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.cardView.transform = CGAffineTransformMakeScale(0.94, 0.94);
    self.cardView.alpha = 0.0;
    [UIView animateWithDuration:0.26 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.5 options:0 animations:^{
        self.cardView.transform = CGAffineTransformIdentity;
        self.cardView.alpha = 1.0;
    } completion:nil];
}

- (UIView *)buildStatTileWithTitle:(NSString *)title accent:(UIColor *)accent valOut:(UILabel * __strong *)valOut subOut:(UILabel * __strong _Nullable *)subOut {
    UIView *tile = [[UIView alloc] init];
    tile.translatesAutoresizingMaskIntoConstraints = NO;
    tile.backgroundColor = [DAITheme cardBg];
    tile.layer.cornerRadius = 12.0;
    tile.layer.borderWidth = 0.8;
    tile.layer.borderColor = [[DAITheme cardBorder] colorWithAlphaComponent:0.9].CGColor;

    UILabel *tLbl = [[UILabel alloc] init];
    tLbl.translatesAutoresizingMaskIntoConstraints = NO;
    tLbl.text = title;
    tLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    tLbl.textColor = [DAITheme secondaryText];
    tLbl.textAlignment = NSTextAlignmentCenter;

    UILabel *vLbl = [[UILabel alloc] init];
    vLbl.translatesAutoresizingMaskIntoConstraints = NO;
    vLbl.text = @"0";
    vLbl.font = [UIFont monospacedDigitSystemFontOfSize:15.5 weight:UIFontWeightBold];
    vLbl.textColor = accent ?: [DAITheme primaryText];
    vLbl.textAlignment = NSTextAlignmentCenter;
    vLbl.adjustsFontSizeToFitWidth = YES;
    vLbl.minimumScaleFactor = 0.65;

    [tile addSubview:tLbl];
    [tile addSubview:vLbl];

    if (subOut) {
        UILabel *sLbl = [[UILabel alloc] init];
        sLbl.translatesAutoresizingMaskIntoConstraints = NO;
        sLbl.text = @"";
        sLbl.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
        sLbl.textColor = [DAITheme amberLightText];
        sLbl.textAlignment = NSTextAlignmentCenter;
        [tile addSubview:sLbl];
        *subOut = sLbl;
        [NSLayoutConstraint activateConstraints:@[
            [tLbl.topAnchor constraintEqualToAnchor:tile.topAnchor constant:7],
            [tLbl.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:4],
            [tLbl.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-4],
            [vLbl.topAnchor constraintEqualToAnchor:tLbl.bottomAnchor constant:2],
            [vLbl.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:4],
            [vLbl.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-4],
            [sLbl.topAnchor constraintEqualToAnchor:vLbl.bottomAnchor constant:1],
            [sLbl.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:4],
            [sLbl.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-4],
            [sLbl.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor constant:-6]
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            [tLbl.topAnchor constraintEqualToAnchor:tile.topAnchor constant:8],
            [tLbl.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:4],
            [tLbl.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-4],
            [vLbl.topAnchor constraintEqualToAnchor:tLbl.bottomAnchor constant:3],
            [vLbl.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:4],
            [vLbl.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-4],
            [vLbl.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor constant:-8]
        ]];
    }
    if (valOut) *valOut = vLbl;
    return tile;
}

- (void)buildAmberCardUI {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [DAITheme canvasBg];
    card.layer.cornerRadius = 20.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.55].CGColor;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.55;
    card.layer.shadowRadius = 22.0;
    card.layer.shadowOffset = CGSizeMake(0, 10);
    card.clipsToBounds = YES;
    [self.view addSubview:card];
    self.cardView = card;

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.90],
        [card.widthAnchor constraintLessThanOrEqualToConstant:390.0],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.heightAnchor multiplier:0.84]
    ]];

    // Top Action Bar (Close X | 下载原画 | 复制信息)
    UIView *topBar = [[UIView alloc] init];
    topBar.translatesAutoresizingMaskIntoConstraints = NO;
    topBar.backgroundColor = [DAITheme cardBg];
    [card addSubview:topBar];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    [closeBtn setTitleColor:[DAITheme coralDanger] forState:UIControlStateNormal];
    closeBtn.backgroundColor = [[DAITheme coralDanger] colorWithAlphaComponent:0.14];
    closeBtn.layer.cornerRadius = 15.0;
    closeBtn.layer.borderWidth = 1.0;
    closeBtn.layer.borderColor = [[DAITheme coralDanger] colorWithAlphaComponent:0.5].CGColor;
    [closeBtn addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:closeBtn];

    UIButton *dlBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    dlBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [dlBtn setTitle:@"⬇ 下载原画" forState:UIControlStateNormal];
    dlBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [dlBtn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    dlBtn.backgroundColor = [DAITheme amberSoftBg];
    dlBtn.layer.cornerRadius = 15.0;
    dlBtn.layer.borderWidth = 1.0;
    dlBtn.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.65].CGColor;
    dlBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [dlBtn addTarget:self action:@selector(handleDownloadOriginal) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:dlBtn];
    self.downloadBtn = dlBtn;

    UIButton *cpBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    cpBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [cpBtn setTitle:@"📋 复制信息" forState:UIControlStateNormal];
    cpBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [cpBtn setTitleColor:[DAITheme emeraldAccent] forState:UIControlStateNormal];
    cpBtn.backgroundColor = [[DAITheme emeraldAccent] colorWithAlphaComponent:0.14];
    cpBtn.layer.cornerRadius = 15.0;
    cpBtn.layer.borderWidth = 1.0;
    cpBtn.layer.borderColor = [[DAITheme emeraldAccent] colorWithAlphaComponent:0.6].CGColor;
    cpBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [cpBtn addTarget:self action:@selector(handleCopyAllInfo) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:cpBtn];
    self.exportInfoBtn = cpBtn;

    [NSLayoutConstraint activateConstraints:@[
        [topBar.topAnchor constraintEqualToAnchor:card.topAnchor],
        [topBar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [topBar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [topBar.heightAnchor constraintEqualToConstant:52.0],

        [closeBtn.leadingAnchor constraintEqualToAnchor:topBar.leadingAnchor constant:14.0],
        [closeBtn.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor],
        [closeBtn.widthAnchor constraintEqualToConstant:30.0],
        [closeBtn.heightAnchor constraintEqualToConstant:30.0],

        [cpBtn.trailingAnchor constraintEqualToAnchor:topBar.trailingAnchor constant:-14.0],
        [cpBtn.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor],
        [cpBtn.heightAnchor constraintEqualToConstant:30.0],

        [dlBtn.trailingAnchor constraintEqualToAnchor:cpBtn.leadingAnchor constant:-8.0],
        [dlBtn.centerYAnchor constraintEqualToAnchor:topBar.centerYAnchor],
        [dlBtn.heightAnchor constraintEqualToConstant:30.0]
    ]];

    // Scrollable Content Area
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = YES;
    [card addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    [scroll addSubview:stack];

    NSLayoutConstraint *scrollHeight = [scroll.heightAnchor constraintEqualToAnchor:stack.heightAnchor constant:28.0];
    scrollHeight.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:topBar.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        scrollHeight,

        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:14.0],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-14.0],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-14.0],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-28.0]
    ]];

    // 1. Author Header Box
    UIView *authorBox = [[UIView alloc] init];
    authorBox.translatesAutoresizingMaskIntoConstraints = NO;
    authorBox.backgroundColor = [DAITheme cardBg];
    authorBox.layer.cornerRadius = 14.0;
    authorBox.layer.borderWidth = 0.8;
    authorBox.layer.borderColor = [DAITheme cardBorder].CGColor;
    [stack addArrangedSubview:authorBox];

    UIImageView *av = [[UIImageView alloc] init];
    av.translatesAutoresizingMaskIntoConstraints = NO;
    av.contentMode = UIViewContentModeScaleAspectFill;
    av.clipsToBounds = YES;
    av.layer.cornerRadius = 27.0;
    av.layer.borderWidth = 1.5;
    av.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.7].CGColor;
    av.backgroundColor = [DAITheme cardHighlightBg];
    [authorBox addSubview:av];
    self.avatarView = av;

    UIButton *saveAvBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    saveAvBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [saveAvBtn setTitle:@"保存头像" forState:UIControlStateNormal];
    saveAvBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [saveAvBtn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    [saveAvBtn addTarget:self action:@selector(handleSaveAvatar) forControlEvents:UIControlEventTouchUpInside];
    [authorBox addSubview:saveAvBtn];
    self.saveAvatarBtn = saveAvBtn;

    UILabel *nickLbl = [[UILabel alloc] init];
    nickLbl.translatesAutoresizingMaskIntoConstraints = NO;
    nickLbl.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    nickLbl.textColor = [DAITheme primaryText];
    nickLbl.numberOfLines = 1;
    [authorBox addSubview:nickLbl];
    self.nicknameLabel = nickLbl;

    UILabel *metaLbl = [[UILabel alloc] init];
    metaLbl.translatesAutoresizingMaskIntoConstraints = NO;
    metaLbl.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    metaLbl.textColor = [DAITheme secondaryText];
    metaLbl.numberOfLines = 0;
    metaLbl.userInteractionEnabled = YES;
    [metaLbl addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCopyAuthorIDs)]];
    [authorBox addSubview:metaLbl];
    self.authorMetaLabel = metaLbl;

    [NSLayoutConstraint activateConstraints:@[
        [av.topAnchor constraintEqualToAnchor:authorBox.topAnchor constant:12.0],
        [av.leadingAnchor constraintEqualToAnchor:authorBox.leadingAnchor constant:12.0],
        [av.widthAnchor constraintEqualToConstant:54.0],
        [av.heightAnchor constraintEqualToConstant:54.0],

        [saveAvBtn.topAnchor constraintEqualToAnchor:av.bottomAnchor constant:4.0],
        [saveAvBtn.centerXAnchor constraintEqualToAnchor:av.centerXAnchor],
        [saveAvBtn.bottomAnchor constraintLessThanOrEqualToAnchor:authorBox.bottomAnchor constant:-10.0],

        [nickLbl.topAnchor constraintEqualToAnchor:authorBox.topAnchor constant:12.0],
        [nickLbl.leadingAnchor constraintEqualToAnchor:av.trailingAnchor constant:12.0],
        [nickLbl.trailingAnchor constraintEqualToAnchor:authorBox.trailingAnchor constant:-12.0],

        [metaLbl.topAnchor constraintEqualToAnchor:nickLbl.bottomAnchor constant:5.0],
        [metaLbl.leadingAnchor constraintEqualToAnchor:nickLbl.leadingAnchor],
        [metaLbl.trailingAnchor constraintEqualToAnchor:nickLbl.trailingAnchor],
        [metaLbl.bottomAnchor constraintEqualToAnchor:authorBox.bottomAnchor constant:-12.0]
    ]];

    // 2. 6-Metric Grid (2 rows x 3 columns)
    UILabel *playV = nil, *playSub = nil, *diggV = nil, *commV = nil, *colV = nil, *shV = nil, *dlV = nil;
    UIView *tPlay = [self buildStatTileWithTitle:@"播放量" accent:[DAITheme amberAccent] valOut:&playV subOut:&playSub];
    UIView *tDigg = [self buildStatTileWithTitle:@"点赞量" accent:[DAITheme coralDanger] valOut:&diggV subOut:nil];
    UIView *tComm = [self buildStatTileWithTitle:@"评论量" accent:[DAITheme primaryText] valOut:&commV subOut:nil];
    UIView *tColl = [self buildStatTileWithTitle:@"收藏量" accent:[DAITheme amberLightText] valOut:&colV subOut:nil];
    UIView *tShar = [self buildStatTileWithTitle:@"分享量" accent:[DAITheme emeraldAccent] valOut:&shV subOut:nil];
    UIView *tDown = [self buildStatTileWithTitle:@"下载量" accent:[DAITheme secondaryText] valOut:&dlV subOut:nil];
    self.playValLabel = playV;
    self.playSubLabel = playSub;
    self.diggValLabel = diggV;
    self.commentValLabel = commV;
    self.collectValLabel = colV;
    self.shareValLabel = shV;
    self.downloadValLabel = dlV;

    UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[tPlay, tDigg, tComm]];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 8.0;

    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[tColl, tShar, tDown]];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 8.0;

    [stack addArrangedSubview:row1];
    [stack addArrangedSubview:row2];

    // 3. Detailed Work Metadata Box (获取时间 / 作品ID / 作品文案 / 发布属地 / 发布时间)
    UIView *detailBox = [[UIView alloc] init];
    detailBox.translatesAutoresizingMaskIntoConstraints = NO;
    detailBox.backgroundColor = [DAITheme cardBg];
    detailBox.layer.cornerRadius = 14.0;
    detailBox.layer.borderWidth = 0.8;
    detailBox.layer.borderColor = [DAITheme cardBorder].CGColor;
    [stack addArrangedSubview:detailBox];

    UILabel *detLbl = [[UILabel alloc] init];
    detLbl.translatesAutoresizingMaskIntoConstraints = NO;
    detLbl.numberOfLines = 0;
    [detailBox addSubview:detLbl];
    self.detailMetaLabel = detLbl;

    [NSLayoutConstraint activateConstraints:@[
        [detLbl.topAnchor constraintEqualToAnchor:detailBox.topAnchor constant:12.0],
        [detLbl.leadingAnchor constraintEqualToAnchor:detailBox.leadingAnchor constant:12.0],
        [detLbl.trailingAnchor constraintEqualToAnchor:detailBox.trailingAnchor constant:-12.0],
        [detLbl.bottomAnchor constraintEqualToAnchor:detailBox.bottomAnchor constant:-12.0]
    ]];

    // 4. Work Link & Profile Link Box (Tap to copy individually!)
    UIView *linkBox = [[UIView alloc] init];
    linkBox.translatesAutoresizingMaskIntoConstraints = NO;
    linkBox.backgroundColor = [DAITheme cardBg];
    linkBox.layer.cornerRadius = 14.0;
    linkBox.layer.borderWidth = 0.8;
    linkBox.layer.borderColor = [DAITheme cardBorder].CGColor;
    [stack addArrangedSubview:linkBox];

    UIStackView *linkStack = [[UIStackView alloc] init];
    linkStack.translatesAutoresizingMaskIntoConstraints = NO;
    linkStack.axis = UILayoutConstraintAxisVertical;
    linkStack.spacing = 10.0;
    [linkBox addSubview:linkStack];

    [NSLayoutConstraint activateConstraints:@[
        [linkStack.topAnchor constraintEqualToAnchor:linkBox.topAnchor constant:12.0],
        [linkStack.leadingAnchor constraintEqualToAnchor:linkBox.leadingAnchor constant:12.0],
        [linkStack.trailingAnchor constraintEqualToAnchor:linkBox.trailingAnchor constant:-12.0],
        [linkStack.bottomAnchor constraintEqualToAnchor:linkBox.bottomAnchor constant:-12.0]
    ]];

    UILabel *wl = [[UILabel alloc] init];
    wl.numberOfLines = 0;
    wl.userInteractionEnabled = YES;
    [wl addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCopyWorkLink)]];
    [linkStack addArrangedSubview:wl];
    self.workLinkLabel = wl;

    UIView *sep = [[UIView alloc] init];
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    sep.backgroundColor = [DAITheme cardBorder];
    [sep.heightAnchor constraintEqualToConstant:0.6].active = YES;
    [linkStack addArrangedSubview:sep];

    UILabel *pl = [[UILabel alloc] init];
    pl.numberOfLines = 0;
    pl.userInteractionEnabled = YES;
    [pl addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCopyProfileLink)]];
    [linkStack addArrangedSubview:pl];
    self.profileLinkLabel = pl;

    // 5. External Parser Endpoint & API Key Config Button
    UIButton *epBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    epBtn.translatesAutoresizingMaskIntoConstraints = NO;
    epBtn.backgroundColor = [DAITheme amberSoftBg];
    [epBtn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    epBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    epBtn.layer.cornerRadius = 11.0;
    epBtn.layer.borderWidth = 0.8;
    epBtn.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.45].CGColor;
    [epBtn.heightAnchor constraintEqualToConstant:38.0].active = YES;
    [epBtn addTarget:self action:@selector(handleConfigureParserEndpoint) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:epBtn];
    self.parserEndpointBtn = epBtn;

    // Inline Toast Banner at bottom of card
    UILabel *toast = [[UILabel alloc] init];
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    toast.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    toast.textColor = [DAITheme amberLightText];
    toast.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.94];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 12.0;
    toast.layer.masksToBounds = YES;
    toast.layer.borderWidth = 0.8;
    toast.layer.borderColor = [[DAITheme amberAccent] colorWithAlphaComponent:0.7].CGColor;
    toast.alpha = 0.0;
    [card addSubview:toast];
    self.toastLabel = toast;

    [NSLayoutConstraint activateConstraints:@[
        [toast.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [toast.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14.0],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:card.widthAnchor constant:-32.0],
        [toast.heightAnchor constraintGreaterThanOrEqualToConstant:32.0]
    ]];
}

- (void)showInlineToast:(NSString *)msg {
    self.toastLabel.text = [NSString stringWithFormat:@"  %@  ", msg];
    [UIView animateWithDuration:0.2 animations:^{
        self.toastLabel.alpha = 1.0;
    } completion:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                self.toastLabel.alpha = 0.0;
            }];
        });
    }];
}

- (void)bindSnapshotToUI {
    DAIWorkDetailSnapshot *s = self.snap;

    NSString *kindTag = s.isPhotoAlbum ? @" [图文]" : @" [视频]";
    self.nicknameLabel.text = [NSString stringWithFormat:@"%@%@", s.nickname.length > 0 ? s.nickname : @"未知作者", kindTag];

    NSString *secShort = s.secUID.length > 26 ? [[s.secUID substringToIndex:26] stringByAppendingString:@"…"] : (s.secUID.length > 0 ? s.secUID : @"无");
    self.authorMetaLabel.text = [NSString stringWithFormat:@"抖音号: %@\nUID: %@\nsecUID: %@（点按复制）",
                                 s.douyinID.length > 0 ? s.douyinID : @"无",
                                 s.uid.length > 0 ? s.uid : @"无",
                                 secShort];

    // Metrics
    if (s.playCount > 0) {
        self.playValLabel.text = [NSString stringWithFormat:@"%lld", s.playCount];
        NSString *shortB = DAIWFormatShortBadge(s.playCount);
        self.playSubLabel.text = shortB.length > 0 ? shortB : (s.playCountSourceHint ?: @"精确播放");
    } else if (!s.playCountResolvedFromDetail) {
        self.playValLabel.text = @"查询中…";
        self.playSubLabel.text = @"";
    } else if ([DAIConfig shared].workParserEndpoint.length == 0 && [DAIConfig shared].workParserApiKey.length == 0) {
        self.playValLabel.text = @"需配 Key";
        self.playSubLabel.text = @"点底部填 Key";
    } else {
        self.playValLabel.text = @"未返回";
        self.playSubLabel.text = @"官方隐藏";
    }

    NSString *ep = [DAIConfig shared].workParserEndpoint;
    NSString *ek = [DAIConfig shared].workParserApiKey;
    NSString *epTitle = nil;
    if (ep.length == 0 && ek.length > 0) {
        epTitle = @"🔑 已启用 TikHub 单 Key 查播放量（点此修改 / 重查）";
    } else if (ep.length > 0) {
        epTitle = @"⚙ 已配置自定义解析接口（点此修改 / 重查）";
    } else {
        epTitle = @"🔑 填 1 个 TikHub Key 查精确播放量（点此配置 / 获取 Key）";
    }
    [self.parserEndpointBtn setTitle:epTitle forState:UIControlStateNormal];
    self.diggValLabel.text = [NSString stringWithFormat:@"%lld", s.diggCount];
    self.commentValLabel.text = [NSString stringWithFormat:@"%lld", s.commentCount];
    self.collectValLabel.text = [NSString stringWithFormat:@"%lld", s.collectCount];
    self.shareValLabel.text = [NSString stringWithFormat:@"%lld", s.shareCount];
    self.downloadValLabel.text = [NSString stringWithFormat:@"%lld", s.downloadCount];

    // Detailed metadata text
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 4.5;
    NSString *metaText = [NSString stringWithFormat:
                          @"获取时间: %@\n"
                          @"作品ID: %@\n"
                          @"作品文案: %@\n"
                          @"发布属地: %@\n"
                          @"发布时间: %@",
                          s.fetchTimeStr.length > 0 ? s.fetchTimeStr : @"--",
                          s.itemID.length > 0 ? s.itemID : @"--",
                          s.caption.length > 0 ? s.caption : @"（无文案）",
                          s.ipLocation.length > 0 ? s.ipLocation : @"未知",
                          s.publishTimeStr.length > 0 ? s.publishTimeStr : @"未知"];
    self.detailMetaLabel.attributedText = [[NSAttributedString alloc] initWithString:metaText attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.0],
        NSForegroundColorAttributeName: [DAITheme primaryText],
        NSParagraphStyleAttributeName: ps
    }];

    // Links
    NSString *wText = [NSString stringWithFormat:@"作品链接（点按复制）：\n%@", s.workURL.length > 0 ? s.workURL : @"无"];
    NSMutableAttributedString *wAttr = [[NSMutableAttributedString alloc] initWithString:wText attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:12.5],
        NSForegroundColorAttributeName: [DAITheme amberLightText],
        NSParagraphStyleAttributeName: ps
    }];
    [wAttr addAttribute:NSForegroundColorAttributeName value:[DAITheme secondaryText] range:NSMakeRange(0, MIN((NSUInteger)11, wText.length))];
    self.workLinkLabel.attributedText = wAttr;

    NSString *pText = [NSString stringWithFormat:@"主页链接（点按复制）：\n%@", s.profileURL.length > 0 ? s.profileURL : @"无"];
    NSMutableAttributedString *pAttr = [[NSMutableAttributedString alloc] initWithString:pText attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:12.5],
        NSForegroundColorAttributeName: [DAITheme emeraldAccent],
        NSParagraphStyleAttributeName: ps
    }];
    [pAttr addAttribute:NSForegroundColorAttributeName value:[DAITheme secondaryText] range:NSMakeRange(0, MIN((NSUInteger)11, pText.length))];
    self.profileLinkLabel.attributedText = pAttr;

    if (s.isPhotoAlbum && s.albumImageURLs.count > 0 && !self.isDownloading) {
        [self.downloadBtn setTitle:[NSString stringWithFormat:@"⬇ 保存图集(%lu)", (unsigned long)s.albumImageURLs.count] forState:UIControlStateNormal];
    }
}

- (void)loadAvatarAsync {
    if (self.snap.avatarURL.length == 0) return;
    NSURL *u = [NSURL URLWithString:self.snap.avatarURL];
    if (!u) return;
    __weak typeof(self) weakSelf = self;
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
    [[sess dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (data.length > 0) {
            UIImage *img = [UIImage imageWithData:data];
            if (img) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    weakSelf.avatarView.image = img;
                });
            }
        }
    }] resume];
}

#pragma mark - Actions

- (NSString *)formattedFullInfoForClipboard {
    DAIWorkDetailSnapshot *s = self.snap;
    NSString *playStr = s.playCount > 0 ? [NSString stringWithFormat:@"%lld", s.playCount] : @"官方隐藏";
    return [NSString stringWithFormat:
            @"昵称: %@\n"
            @"抖音号: %@\n"
            @"UID: %@\n"
            @"secUID: %@\n\n"
            @"获取时间: %@\n\n"
            @"作品ID: %@\n"
            @"作品文案: %@\n\n"
            @"发布属地: %@\n"
            @"发布时间: %@\n\n"
            @"播放量: %@\n"
            @"点赞量: %lld\n"
            @"评论量: %lld\n"
            @"收藏量: %lld\n"
            @"分享量: %lld\n"
            @"下载量: %lld\n\n"
            @"作品链接: %@\n"
            @"主页链接: %@",
            s.nickname ?: @"",
            s.douyinID ?: @"",
            s.uid ?: @"",
            s.secUID ?: @"",
            s.fetchTimeStr ?: @"",
            s.itemID ?: @"",
            s.caption ?: @"",
            s.ipLocation.length > 0 ? s.ipLocation : @"未知",
            s.publishTimeStr.length > 0 ? s.publishTimeStr : @"未知",
            playStr,
            s.diggCount,
            s.commentCount,
            s.collectCount,
            s.shareCount,
            s.downloadCount,
            s.workURL ?: @"",
            s.profileURL ?: @""];
}

- (void)handleCopyAllInfo {
    [UIPasteboard generalPasteboard].string = [self formattedFullInfoForClipboard];
    [self showInlineToast:@"✅ 已复制全部作品详细数据与主页链接"];
}

- (void)handleCopyAuthorIDs {
    NSString *txt = [NSString stringWithFormat:@"昵称: %@\n抖音号: %@\nUID: %@\nsecUID: %@",
                     self.snap.nickname ?: @"", self.snap.douyinID ?: @"", self.snap.uid ?: @"", self.snap.secUID ?: @""];
    [UIPasteboard generalPasteboard].string = txt;
    [self showInlineToast:@"✅ 已复制作者抖音号 / UID / secUID"];
}

- (void)handleCopyWorkLink {
    if (self.snap.workURL.length == 0) return;
    [UIPasteboard generalPasteboard].string = self.snap.workURL;
    [self showInlineToast:@"✅ 已复制作品链接"];
}

- (void)handleCopyProfileLink {
    if (self.snap.profileURL.length == 0) return;
    [UIPasteboard generalPasteboard].string = self.snap.profileURL;
    [self showInlineToast:@"✅ 已复制作者主页链接"];
}

- (void)handleSaveAvatar {
    if (self.snap.avatarURL.length == 0) {
        [self showInlineToast:@"未获取到头像地址"];
        return;
    }
    [self.saveAvatarBtn setTitle:@"保存中…" forState:UIControlStateNormal];
    NSURL *u = [NSURL URLWithString:self.snap.avatarURL];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        UIImage *img = data.length > 0 ? [UIImage imageWithData:data] : nil;
        if (!img) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.saveAvatarBtn setTitle:@"保存头像" forState:UIControlStateNormal];
                [weakSelf showInlineToast:@"头像下载失败"];
            });
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:img];
        } completionHandler:^(BOOL success, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.saveAvatarBtn setTitle:success ? @"已保存✓" : @"保存头像" forState:UIControlStateNormal];
                [weakSelf showInlineToast:success ? @"✅ 高清头像已保存到相册" : @"保存失败，请检查相册权限"];
            });
        }];
    }] resume];
}

- (void)handleConfigureParserEndpoint {
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"精确播放量 · 解析接口配置"
                                                                message:@"只需填入 1 个 TikHub API Key 即可自动查真实播放量（内置官方 + 国内镜像双线路，接口 URL 留空即可）。\n\n如需使用自建/其他第三方接口，也可在第二栏填写自定义 URL。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"TikHub API Key（只填此项即可查播放量）";
        tf.text = [DAIConfig shared].workParserApiKey;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"自定义接口 URL（选填，留空默认用 TikHub）";
        tf.text = [DAIConfig shared].workParserEndpoint;
        tf.keyboardType = UIKeyboardTypeURL;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [al addAction:[UIAlertAction actionWithTitle:@"🔑 获取 TikHub Key（打开官网）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:kDAITikHubDashboardURL];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"保存并立即查询" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *k = al.textFields.count > 0 ? (al.textFields[0].text ?: @"") : @"";
        NSString *u = al.textFields.count > 1 ? (al.textFields[1].text ?: @"") : @"";
        [DAIConfig shared].workParserApiKey = k;
        [DAIConfig shared].workParserEndpoint = u;
        self.snap.playCount = 0;
        self.snap.playCountResolvedFromDetail = NO;
        [self bindSnapshotToUI];
        [self runEnrichmentPipeline];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"清空配置" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [DAIConfig shared].workParserEndpoint = @"";
        [DAIConfig shared].workParserApiKey = @"";
        [self bindSnapshotToUI];
        [self showInlineToast:@"已清空播放量接口配置"];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)handleDownloadOriginal {
    if (self.isDownloading) return;
    if (self.snap.isPhotoAlbum && self.snap.albumImageURLs.count > 0) {
        [self downloadAllAlbumImages];
        return;
    }
    if (self.snap.videoDownloadURL.length == 0) {
        [self showInlineToast:@"未找到当前视频无水印直链"];
        return;
    }

    self.isDownloading = YES;
    [self.downloadBtn setTitle:@"下载中…" forState:UIControlStateNormal];
    NSURL *u = [NSURL URLWithString:self.snap.videoDownloadURL];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    __weak typeof(self) weakSelf = self;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
    [[sess downloadTaskWithRequest:req completionHandler:^(NSURL *loc, NSURLResponse *resp, NSError *err) {
        [sess finishTasksAndInvalidate];
        if (err || !loc) {
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.isDownloading = NO;
                [weakSelf.downloadBtn setTitle:@"⬇ 下载原画" forState:UIControlStateNormal];
                [weakSelf showInlineToast:@"视频下载失败"];
            });
            return;
        }
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dai_orig_%@.mp4", [[NSUUID UUID] UUIDString]]];
        NSURL *dstURL = [NSURL fileURLWithPath:tmpPath];
        [[NSFileManager defaultManager] moveItemAtURL:loc toURL:dstURL error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.pendingTempVideoPath = tmpPath;
            [weakSelf.downloadBtn setTitle:@"写入相册…" forState:UIControlStateNormal];
            if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(tmpPath)) {
                UISaveVideoAtPathToSavedPhotosAlbum(tmpPath, weakSelf, @selector(dai_origVideo:didFinishSavingWithError:contextInfo:), NULL);
            } else {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:dstURL];
                } completionHandler:^(BOOL success, NSError * _Nullable saveErr) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [weakSelf dai_origVideo:tmpPath didFinishSavingWithError:(success ? nil : (saveErr ?: [NSError errorWithDomain:@"DAIOrig" code:-1 userInfo:nil])) contextInfo:NULL];
                    });
                }];
            }
        });
    }] resume];
}

- (void)dai_origVideo:(NSString *)videoPath didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    if (videoPath.length > 0) [[NSFileManager defaultManager] removeItemAtPath:videoPath error:nil];
    self.pendingTempVideoPath = nil;
    if (!self.isDownloading) return;
    self.isDownloading = NO;
    [self.downloadBtn setTitle:(!error ? @"✅ 已存相册" : @"⬇ 下载原画") forState:UIControlStateNormal];
    [self showInlineToast:(!error ? @"✅ 无水印原画视频已保存到系统相册" : @"保存失败，请检查相册写入权限")];
    if (!error) {
        UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
        [gen notificationOccurred:UINotificationFeedbackTypeSuccess];
    }
}

- (void)downloadAllAlbumImages {
    NSArray<NSString *> *urls = [self.snap.albumImageURLs copy];
    self.isDownloading = YES;
    [self.downloadBtn setTitle:[NSString stringWithFormat:@"保存 0/%lu", (unsigned long)urls.count] forState:UIControlStateNormal];
    __weak typeof(self) weakSelf = self;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.protocolClasses = @[];
        NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
        __block NSInteger savedCount = 0;
        __block NSInteger timeoutCount = 0;

        for (NSUInteger i = 0; i < urls.count; i++) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            NSURL *u = [NSURL URLWithString:urls[i]];
            if (u) {
                __block BOOL timedOut = NO;
                NSURLSessionDataTask *task = [sess dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
                    if (timedOut) {
                        dispatch_semaphore_signal(sem);
                        return;
                    }
                    UIImage *img = data.length > 0 ? [UIImage imageWithData:data] : nil;
                    if (img) {
                        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                            [PHAssetChangeRequest creationRequestForAssetFromImage:img];
                        } completionHandler:^(BOOL ok, NSError *se) {
                            if (ok && !timedOut) savedCount++;
                            dispatch_semaphore_signal(sem);
                        }];
                    } else {
                        dispatch_semaphore_signal(sem);
                    }
                }];
                [task resume];
                long waitRes = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)));
                if (waitRes != 0) {
                    timedOut = YES;
                    timeoutCount++;
                    [task cancel];
                }
            }
            NSUInteger done = i + 1;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.downloadBtn setTitle:[NSString stringWithFormat:@"保存 %lu/%lu", (unsigned long)done, (unsigned long)urls.count] forState:UIControlStateNormal];
            });
        }
        [sess finishTasksAndInvalidate];

        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.isDownloading = NO;
            [weakSelf.downloadBtn setTitle:(savedCount > 0 ? @"✅ 图集已存" : @"⬇ 下载原画") forState:UIControlStateNormal];
            NSString *extra = timeoutCount > 0 ? [NSString stringWithFormat:@"（%ld 张超时跳过）", (long)timeoutCount] : @"";
            [weakSelf showInlineToast:[NSString stringWithFormat:@"✅ 已保存 %ld/%lu 张无水印原图到相册%@", (long)savedCount, (unsigned long)urls.count, extra]];
        });
    });
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Public Entry

@implementation DAIWorkInspector

+ (void)presentForCurrentVideo {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = [DAIVideoExtractor topMostViewController];
        if (!top) return;

        DAIVideoContext *ctx = [DAIVideoExtractor extractMetadataOnlyContext];
        if (!ctx || (!ctx.rawAwemeModel && ctx.awemeID.length == 0)) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"未检测到播放中的作品"
                                                                        message:@"请先切回正在播放的视频或图集页面，再点击查看「作品详细数据」。"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
            [top presentViewController:al animated:YES completion:nil];
            return;
        }

        DAIWorkDetailSnapshot *snap = DAIWExtractFromContext(ctx);
        DAIWorkInspectorViewController *vc = [[DAIWorkInspectorViewController alloc] initWithSnapshot:snap];
        [top presentViewController:vc animated:YES completion:nil];
    });
}

@end
