#import "DAIApiClient.h"

@implementation DAIModelTabResult
+ (instancetype)resultWithProvider:(DAIProvider)provider title:(NSString *)title modelId:(NSString *)modelId text:(NSString *)text {
    DAIModelTabResult *r = [[DAIModelTabResult alloc] init];
    r.provider = provider;
    r.tabTitle = title ?: @"AI";
    r.modelId = modelId ?: @"";
    r.text = text ?: @"";
    return r;
}
@end

@implementation DAIAnalysisResult
@end

@implementation DAIApiClient

+ (NSURLSession *)makeCleanSessionWithRequestTimeout:(NSTimeInterval)reqTimeout resourceTimeout:(NSTimeInterval)resTimeout {
    // Use ephemeralSessionConfiguration with empty protocolClasses to bypass Douyin's TTNet / custom NSURLProtocol hooks
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.protocolClasses = @[];
    cfg.timeoutIntervalForRequest = reqTimeout;
    cfg.timeoutIntervalForResource = resTimeout;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.waitsForConnectivity = NO;
    return [NSURLSession sessionWithConfiguration:cfg];
}

+ (NSURLSession *)sharedSession {
    static NSURLSession *session = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        session = [self makeCleanSessionWithRequestTimeout:60.0 resourceTimeout:120.0];
    });
    return session;
}

+ (NSURLSession *)fastTestSession {
    static NSURLSession *session = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        session = [self makeCleanSessionWithRequestTimeout:15.0 resourceTimeout:18.0];
    });
    return session;
}

+ (NSString *)formatNetworkError:(NSError *)error providerName:(NSString *)providerName safeURL:(NSString *)safeURL modelId:(NSString *)modelId {
    NSString *hint = @"请检查网络连接、代理/科学上网或中转站 Base URL 是否正确。";
    if (error.code == NSURLErrorTimedOut) {
        hint = @"连接超时：国内直连 Google/OpenAI 官方接口通常需开启代理，或更换可直连的中转站 Base URL。";
    } else if (error.code == NSURLErrorCannotFindHost || error.code == NSURLErrorDNSLookupFailed) {
        hint = @"域名解析失败：请检查 Base URL 是否拼写正确，或检查代理 DNS 设置。";
    } else if (error.code == NSURLErrorCannotConnectToHost) {
        hint = @"无法连接到服务器：目标地址被拒绝或端口不可达，请检查中转地址与网络。";
    } else if (error.code == NSURLErrorSecureConnectionFailed || error.code == NSURLErrorServerCertificateUntrusted) {
        hint = @"HTTPS/TLS 握手失败：请检查代理证书或中转站 HTTPS 是否正常。";
    }
    return [NSString stringWithFormat:@"❌ %@ 请求失败 (code %ld)\n原因：%@\n接口：%@\n模型：%@\n排查：%@",
            providerName, (long)error.code, error.localizedDescription ?: @"未知网络错误", safeURL ?: @"-", modelId ?: @"-", hint];
}

+ (void)notifyStatus:(nullable DAIStatusBlock)block message:(NSString *)msg {
    if (!block) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        block(msg);
    });
}

+ (BOOL)shouldUseOpenAICompatForGemini {
    DAIConfig *cfg = [DAIConfig shared];
    if (cfg.geminiUseOpenAICompat) return YES;
    NSString *u = [cfg.geminiBaseURL lowercaseString];
    return ([u containsString:@"/openai"] || [u containsString:@"/chat/completions"] || [u containsString:@"openrouter.ai"]);
}

+ (void)downloadVideoDataIfEligible:(DAIVideoContext *)ctx
                         completion:(void (^)(NSData * _Nullable videoData, NSString * _Nullable note))completion {
    DAIConfig *cfg = [DAIConfig shared];
    if (!cfg.sendVideoToGemini || [self shouldUseOpenAICompatForGemini] || ctx.videoURLString.length == 0) {
        completion(nil, nil);
        return;
    }

    NSURL *url = [NSURL URLWithString:ctx.videoURLString];
    if (!url) {
        completion(nil, nil);
        return;
    }

    NSUInteger maxBytes = (NSUInteger)cfg.maxVideoMB * 1024 * 1024;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 25.0;
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];

    NSURLSessionDataTask *task = [[self sharedSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error || data.length == 0) {
            completion(nil, @"（视频流下载受限，已自动降级为画面截图 + 文案模式）");
            return;
        }
        if (data.length > maxBytes) {
            NSString *note = [NSString stringWithFormat:@"（视频体积 %.1f MB 超过上限 %ld MB，已自动降级为画面截图 + 文案模式）",
                              data.length / (1024.0 * 1024.0), (long)cfg.maxVideoMB];
            completion(nil, note);
            return;
        }
        completion(data, nil);
    }];
    [task resume];
}

#pragma mark - Low-Level Calls

+ (void)callGeminiNativeWithPrompt:(NSString *)prompt
                         videoData:(nullable NSData *)videoData
                    screenshotJPEG:(nullable NSData *)screenshotJPEG
                           session:(NSURLSession *)session
                        completion:(void (^)(BOOL ok, NSString *text))completion {
    DAIConfig *cfg = [DAIConfig shared];
    if (cfg.geminiApiKey.length == 0) {
        completion(NO, @"⚠️ 尚未配置 Gemini API Key。\n请到抖音「设置 → AI 学习助手 → Google Gemini」填写 Key。");
        return;
    }

    NSString *base = [DAIConfig normalizedGeminiRootURL:cfg.geminiBaseURL];
    NSString *encodedKey = [cfg.geminiApiKey stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *safeURL = [NSString stringWithFormat:@"%@/v1beta/models/%@:generateContent", base, cfg.geminiModel];
    NSString *urlStr = [NSString stringWithFormat:@"%@?key=%@", safeURL, encodedKey];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(NO, [NSString stringWithFormat:@"⚠️ Gemini Base URL 格式无效：%@", base]);
        return;
    }

    NSMutableArray *parts = [NSMutableArray array];
    [parts addObject:@{ @"text": prompt }];

    if (videoData.length > 0) {
        [parts addObject:@{
            @"inline_data": @{
                @"mime_type": @"video/mp4",
                @"data": [videoData base64EncodedStringWithOptions:0]
            }
        }];
    } else if (screenshotJPEG.length > 0) {
        [parts addObject:@{
            @"inline_data": @{
                @"mime_type": @"image/jpeg",
                @"data": [screenshotJPEG base64EncodedStringWithOptions:0]
            }
        }];
    }

    NSDictionary *body = @{
        @"contents": @[
            @{ @"role": @"user", @"parts": parts }
        ]
    };

    NSError *jsonErr = nil;
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jsonErr];
    if (jsonErr || !bodyData) {
        completion(NO, @"⚠️ Gemini 请求体编码失败。");
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = bodyData;

    [[session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            completion(NO, [self formatNetworkError:error providerName:@"Gemini" safeURL:safeURL modelId:cfg.geminiModel]);
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;

        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *errMsg = [json isKindOfClass:[NSDictionary class]] ? json[@"error"][@"message"] : nil;
            if (!errMsg && data) errMsg = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            completion(NO, [NSString stringWithFormat:@"❌ Gemini 返回错误 (HTTP %ld)\n接口：%@\n模型：%@\n详情：%@", (long)http.statusCode, safeURL, cfg.geminiModel, errMsg ?: @"未知错误"]);
            return;
        }

        NSArray *candidates = [json isKindOfClass:[NSDictionary class]] ? json[@"candidates"] : nil;
        NSDictionary *first = [candidates isKindOfClass:[NSArray class]] ? candidates.firstObject : nil;
        NSArray *respParts = [first isKindOfClass:[NSDictionary class]] ? first[@"content"][@"parts"] : nil;
        NSMutableString *outText = [NSMutableString string];
        if ([respParts isKindOfClass:[NSArray class]]) {
            for (NSDictionary *p in respParts) {
                if (![p isKindOfClass:[NSDictionary class]]) continue;
                NSString *t = p[@"text"];
                if ([t isKindOfClass:[NSString class]]) {
                    [outText appendString:t];
                }
            }
        }
        if (outText.length > 0) {
            completion(YES, outText);
        } else {
            completion(NO, @"⚠️ Gemini 未返回有效文本内容。");
        }
    }] resume];
}

+ (void)callOpenAICompatWithProvider:(DAIProvider)provider
                        systemPrompt:(NSString *)systemPrompt
                          userPrompt:(NSString *)userPrompt
                      screenshotJPEG:(nullable NSData *)screenshotJPEG
                             session:(NSURLSession *)session
                          completion:(void (^)(BOOL ok, NSString *text))completion {
    DAIConfig *cfg = [DAIConfig shared];
    NSString *providerName = [DAIConfig shortNameForProvider:provider];
    NSString *apiKey = [cfg apiKeyForProvider:provider];
    NSString *modelId = [cfg modelForProvider:provider];

    if (apiKey.length == 0) {
        completion(NO, [NSString stringWithFormat:@"⚠️ 尚未配置 %@ API Key。\n请到抖音「设置 → AI 学习助手 → %@」填写 Key。", providerName, [DAIConfig displayNameForProvider:provider]]);
        return;
    }

    NSString *defaultBase = (provider == DAIProviderDeepSeek) ? @"https://api.deepseek.com/v1" :
                            (provider == DAIProviderGemini ? @"https://generativelanguage.googleapis.com/v1beta/openai" : @"https://api.openai.com/v1");
    NSString *urlStr = [DAIConfig normalizedOpenAIChatURL:[cfg baseURLForProvider:provider] defaultBase:defaultBase];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(NO, [NSString stringWithFormat:@"⚠️ %@ Base URL 格式无效，请检查设置。", providerName]);
        return;
    }

    BOOL allowImage = NO;
    NSString *textOnlyNote = nil;
    if (screenshotJPEG.length > 0) {
        if (provider == DAIProviderGPT) {
            allowImage = cfg.sendScreenshotToGPT;
        } else if (provider == DAIProviderGemini) {
            allowImage = YES;
        } else if (provider == DAIProviderDeepSeek) {
            if (cfg.deepseekSendScreenshot) {
                if ([DAIConfig deepSeekModelSupportsVision:modelId]) {
                    allowImage = YES;
                } else {
                    textOnlyNote = [NSString stringWithFormat:@"（当前 %@ 为纯文本模型，已自动仅发送文字信息；如需识图可切换至 deepseek-flash 或使用接力模式）\n\n", modelId];
                }
            }
        }
    }

    id userContent = userPrompt;
    if (allowImage && screenshotJPEG.length > 0) {
        NSString *dataURI = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", [screenshotJPEG base64EncodedStringWithOptions:0]];
        userContent = @[
            @{ @"type": @"text", @"text": userPrompt },
            @{ @"type": @"image_url", @"image_url": @{ @"url": dataURI } }
        ];
    }

    NSMutableDictionary *body = [NSMutableDictionary dictionaryWithDictionary:@{
        @"model": modelId,
        @"messages": @[
            @{ @"role": @"system", @"content": systemPrompt },
            @{ @"role": @"user", @"content": userContent }
        ]
    }];

    if (provider == DAIProviderDeepSeek && cfg.deepseekThinkingEnabled) {
        body[@"thinking"] = @{ @"type": @"enabled" };
    }

    NSError *jsonErr = nil;
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jsonErr];
    if (jsonErr || !bodyData) {
        completion(NO, [NSString stringWithFormat:@"⚠️ %@ 请求体编码失败。", providerName]);
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", apiKey] forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = bodyData;

    [[session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            completion(NO, [self formatNetworkError:error providerName:providerName safeURL:urlStr modelId:modelId]);
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;

        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *errMsg = [json isKindOfClass:[NSDictionary class]] ? json[@"error"][@"message"] : nil;
            if (!errMsg && data) errMsg = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            completion(NO, [NSString stringWithFormat:@"❌ %@ 返回错误 (HTTP %ld)\n接口：%@\n模型：%@\n详情：%@", providerName, (long)http.statusCode, urlStr, modelId, errMsg ?: @"未知错误"]);
            return;
        }

        NSArray *choices = [json isKindOfClass:[NSDictionary class]] ? json[@"choices"] : nil;
        NSDictionary *first = [choices isKindOfClass:[NSArray class]] ? choices.firstObject : nil;
        NSDictionary *message = [first isKindOfClass:[NSDictionary class]] ? first[@"message"] : nil;
        NSString *content = [message isKindOfClass:[NSDictionary class]] ? message[@"content"] : nil;
        NSString *reasoning = [message isKindOfClass:[NSDictionary class]] ? message[@"reasoning_content"] : nil;

        NSMutableString *finalOut = [NSMutableString string];
        if (textOnlyNote.length > 0) {
            [finalOut appendString:textOnlyNote];
        }
        if ([content isKindOfClass:[NSString class]] && content.length > 0) {
            [finalOut appendString:content];
        }
        if ([reasoning isKindOfClass:[NSString class]] && reasoning.length > 0) {
            [finalOut appendFormat:@"\n\n---\n### 思考过程\n%@", reasoning];
        }

        if (finalOut.length > 0) {
            completion(YES, finalOut);
        } else {
            completion(NO, [NSString stringWithFormat:@"⚠️ %@ 未返回有效文本内容。", providerName]);
        }
    }] resume];
}

+ (void)callProvider:(DAIProvider)provider
        systemPrompt:(NSString *)systemPrompt
          userPrompt:(NSString *)userPrompt
           videoData:(nullable NSData *)videoData
      screenshotJPEG:(nullable NSData *)screenshotJPEG
             session:(NSURLSession *)session
          completion:(void (^)(BOOL ok, NSString *text))completion {
    if (provider == DAIProviderGemini && ![self shouldUseOpenAICompatForGemini]) {
        NSString *combined = systemPrompt.length > 0 ? [NSString stringWithFormat:@"%@\n\n%@", systemPrompt, userPrompt] : userPrompt;
        [self callGeminiNativeWithPrompt:combined videoData:videoData screenshotJPEG:screenshotJPEG session:session completion:completion];
    } else {
        [self callOpenAICompatWithProvider:provider systemPrompt:systemPrompt userPrompt:userPrompt screenshotJPEG:screenshotJPEG session:session completion:completion];
    }
}

+ (void)callProvider:(DAIProvider)provider
        systemPrompt:(NSString *)systemPrompt
          userPrompt:(NSString *)userPrompt
           videoData:(nullable NSData *)videoData
      screenshotJPEG:(nullable NSData *)screenshotJPEG
          completion:(void (^)(BOOL ok, NSString *text))completion {
    [self callProvider:provider systemPrompt:systemPrompt userPrompt:userPrompt videoData:videoData screenshotJPEG:screenshotJPEG session:[self sharedSession] completion:completion];
}

#pragma mark - High-Level Analyze

+ (void)saveHistoryForContext:(DAIVideoContext *)ctx tabs:(NSArray<DAIModelTabResult *> *)tabs {
    if (tabs.count == 0) return;
    DAIModelTabResult *primary = tabs.firstObject;
    if (primary.text.length == 0 || [primary.text hasPrefix:@"❌"] || [primary.text hasPrefix:@"⚠️"]) {
        return;
    }
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"MM-dd HH:mm";

    DAIHistoryItem *item = [[DAIHistoryItem alloc] init];
    item.itemId = [[NSUUID UUID] UUIDString];
    item.createdAt = [df stringFromDate:[NSDate date]];
    NSString *title = ctx.descText.length > 0 ? ctx.descText : @"无文案视频分析";
    if (title.length > 42) title = [[title substringToIndex:42] stringByAppendingString:@"…"];
    item.videoTitle = title;
    item.authorName = ctx.authorName ?: @"";

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableString *merged = [NSMutableString string];
    for (DAIModelTabResult *t in tabs) {
        [parts addObject:[NSString stringWithFormat:@"%@(%@)", t.tabTitle, t.modelId]];
        if (tabs.count > 1) {
            [merged appendFormat:@"### %@ (%@)\n%@\n\n", t.tabTitle, t.modelId, t.text];
        } else {
            [merged appendString:t.text];
        }
    }
    item.providerSummary = [parts componentsJoinedByString:@" + "];
    item.contentText = merged;
    [[DAIConfig shared] addHistoryItem:item];
}

+ (void)analyzeVideoContext:(DAIVideoContext *)context
                   onStatus:(nullable DAIStatusBlock)statusBlock
                 completion:(DAICompletionBlock)completion {
    DAIConfig *cfg = [DAIConfig shared];
    DAIRunMode mode = cfg.runMode;
    NSString *metaText = [context formattedMetadataPrompt];
    NSString *activePrompt = [cfg activePromptText];
    NSString *basePrompt = [NSString stringWithFormat:@"%@\n\n--- 当前视频信息 ---\n%@", activePrompt, metaText];

    BOOL needsGeminiVideo = NO;
    if (mode == DAIRunModeSingle && cfg.singleProvider == DAIProviderGemini) needsGeminiVideo = YES;
    if (mode == DAIRunModeParallel && cfg.parallelEnableGemini) needsGeminiVideo = YES;
    if (mode == DAIRunModeRelay && cfg.relayExtractorProvider == DAIProviderGemini) needsGeminiVideo = YES;

    void (^runPipeline)(NSData * _Nullable videoData, NSString * _Nullable downgradeNote) = ^(NSData * _Nullable videoData, NSString * _Nullable downgradeNote) {
        NSString *prefixNote = downgradeNote.length > 0 ? [downgradeNote stringByAppendingString:@"\n\n"] : @"";
        DAIAnalysisResult *res = [[DAIAnalysisResult alloc] init];

        if (mode == DAIRunModeRelay) {
            DAIProvider p1 = cfg.relayExtractorProvider;
            DAIProvider p2 = cfg.relayWriterProvider;
            NSString *n1 = [DAIConfig shortNameForProvider:p1];
            NSString *n2 = [DAIConfig shortNameForProvider:p2];

            [self notifyStatus:statusBlock message:[NSString stringWithFormat:@"第 1 步：正由 %@ 识别视频与画面内容…", n1]];
            NSString *extractPrompt = [NSString stringWithFormat:
                @"请仔细观看/聆听附带的抖音视频或画面截图，结合以下元数据，尽可能完整、准确地还原视频里的口播要点、关键画面文字、核心论点与数据细节：\n\n%@", metaText];

            [self callProvider:p1
                  systemPrompt:@"你是精准的视频信息提取助手。"
                    userPrompt:extractPrompt
                     videoData:(p1 == DAIProviderGemini ? videoData : nil)
                screenshotJPEG:context.screenshotJPEG
                    completion:^(BOOL ok1, NSString *out1) {
                NSString *step1Text = (p1 == DAIProviderGemini) ? [prefixNote stringByAppendingString:out1] : out1;
                DAIModelTabResult *tab1 = [DAIModelTabResult resultWithProvider:p1
                                                                          title:[NSString stringWithFormat:@"%@ 识别", n1]
                                                                        modelId:[cfg modelForProvider:p1]
                                                                           text:step1Text];
                if (!ok1) {
                    res.tabs = @[tab1];
                    dispatch_async(dispatch_get_main_queue(), ^{ completion(res); });
                    return;
                }

                [self notifyStatus:statusBlock message:[NSString stringWithFormat:@"第 2 步：正由 %@ 整理深度结构化笔记…", n2]];
                NSString *relayPrompt = [NSString stringWithFormat:
                    @"%@\n\n--- 视频元数据 ---\n%@\n\n--- %@ 识别出的视频内容 ---\n%@",
                    activePrompt, metaText, n1, out1];

                [self callProvider:p2
                      systemPrompt:@"你是擅长把短视频内容整理成高密度结构化笔记的专家。"
                        userPrompt:relayPrompt
                         videoData:nil
                    screenshotJPEG:nil
                        completion:^(BOOL ok2, NSString *out2) {
                    DAIModelTabResult *tab2 = [DAIModelTabResult resultWithProvider:p2
                                                                              title:[NSString stringWithFormat:@"%@ 笔记", n2]
                                                                            modelId:[cfg modelForProvider:p2]
                                                                               text:out2];
                    res.tabs = @[tab2, tab1];
                    [self saveHistoryForContext:context tabs:res.tabs];
                    dispatch_async(dispatch_get_main_queue(), ^{ completion(res); });
                }];
            }];
            return;
        }

        NSMutableArray<NSNumber *> *providers = [NSMutableArray array];
        if (mode == DAIRunModeSingle) {
            [providers addObject:@(cfg.singleProvider)];
        } else {
            if (cfg.parallelEnableGemini)   [providers addObject:@(DAIProviderGemini)];
            if (cfg.parallelEnableGPT)      [providers addObject:@(DAIProviderGPT)];
            if (cfg.parallelEnableDeepSeek) [providers addObject:@(DAIProviderDeepSeek)];
            if (providers.count == 0) {
                [providers addObject:@(DAIProviderGemini)];
            }
        }

        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSNumber *num in providers) {
            [names addObject:[DAIConfig shortNameForProvider:(DAIProvider)num.integerValue]];
        }
        [self notifyStatus:statusBlock message:[NSString stringWithFormat:@"正在请求 %@ 分析…", [names componentsJoinedByString:@" / "]]];

        NSMutableDictionary<NSNumber *, DAIModelTabResult *> *resultMap = [NSMutableDictionary dictionary];
        dispatch_group_t group = dispatch_group_create();

        for (NSNumber *num in providers) {
            DAIProvider p = (DAIProvider)num.integerValue;
            dispatch_group_enter(group);
            [self callProvider:p
                  systemPrompt:@"你是高效、严谨的短视频学习笔记助手。"
                    userPrompt:basePrompt
                     videoData:(p == DAIProviderGemini ? videoData : nil)
                screenshotJPEG:context.screenshotJPEG
                    completion:^(BOOL ok, NSString *text) {
                NSString *finalText = (p == DAIProviderGemini) ? [prefixNote stringByAppendingString:text] : text;
                DAIModelTabResult *tab = [DAIModelTabResult resultWithProvider:p
                                                                         title:[DAIConfig shortNameForProvider:p]
                                                                       modelId:[cfg modelForProvider:p]
                                                                          text:finalText];
                @synchronized (resultMap) {
                    resultMap[num] = tab;
                }
                dispatch_group_leave(group);
            }];
        }

        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            NSMutableArray<DAIModelTabResult *> *ordered = [NSMutableArray array];
            for (NSNumber *num in providers) {
                DAIModelTabResult *t = resultMap[num];
                if (t) [ordered addObject:t];
            }
            res.tabs = ordered;
            [self saveHistoryForContext:context tabs:ordered];
            completion(res);
        });
    };

    if (needsGeminiVideo && cfg.sendVideoToGemini && ![self shouldUseOpenAICompatForGemini] && context.videoURLString.length > 0) {
        [self notifyStatus:statusBlock message:@"正在获取当前视频流给 Gemini…"];
        [self downloadVideoDataIfEligible:context completion:^(NSData * _Nullable videoData, NSString * _Nullable note) {
            runPipeline(videoData, note);
        }];
    } else {
        runPipeline(nil, nil);
    }
}

#pragma mark - Follow-up Q&A

+ (void)askFollowUpQuestion:(NSString *)question
                   provider:(DAIProvider)provider
               videoContext:(nullable DAIVideoContext *)context
         previousTranscript:(NSString *)previousTranscript
                 completion:(void (^)(NSString *replyText))completion {
    NSString *meta = context ? [context formattedMetadataPrompt] : @"（无附加元数据）";
    NSString *prompt = [NSString stringWithFormat:
        @"请基于下面这条抖音视频的背景信息与之前的分析记录，直接、清晰地回答用户的追问：\n\n"
        @"--- 视频元数据 ---\n%@\n\n"
        @"--- 已有分析与对话记录 ---\n%@\n\n"
        @"--- 用户最新追问 ---\n%@",
        meta, previousTranscript ?: @"", question ?: @""];

    [self callProvider:provider
          systemPrompt:@"你是耐心、专业的短视频学习助教，紧扣视频内容回答用户追问。"
            userPrompt:prompt
             videoData:nil
        screenshotJPEG:nil
            completion:^(BOOL ok, NSString *text) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(text);
        });
    }];
}

#pragma mark - Test Connection

+ (void)testConnectionForProvider:(DAIProvider)provider
                       completion:(void (^)(BOOL success, NSString *detailMessage))completion {
    NSDate *start = [NSDate date];
    __block BOOL finished = NO;

    void (^finishOnce)(BOOL, NSString *) = ^(BOOL ok, NSString *msg) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            completion(ok, msg);
        });
    };

    // Hard 18s watchdog so UI can never stay stuck on "连接中"
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(18.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!finished) {
            NSString *modelId = [[DAIConfig shared] modelForProvider:provider];
            NSString *base = [[DAIConfig shared] baseURLForProvider:provider];
            finishOnce(NO, [NSString stringWithFormat:@"❌ 连接超时（超过 18 秒无响应）\n接口：%@\n模型：%@\n排查：请确认代理/网络可访问该地址，或更换可用中转站 Base URL。", base, modelId]);
        }
    });

    [self callProvider:provider
          systemPrompt:@"Reply with OK only."
            userPrompt:@"Ping"
             videoData:nil
        screenshotJPEG:nil
               session:[self fastTestSession]
            completion:^(BOOL ok, NSString *text) {
        NSTimeInterval ms = [[NSDate date] timeIntervalSinceDate:start] * 1000.0;
        NSString *modelId = [[DAIConfig shared] modelForProvider:provider];
        if (ok) {
            NSString *preview = text.length > 60 ? [[text substringToIndex:60] stringByAppendingString:@"…"] : text;
            finishOnce(YES, [NSString stringWithFormat:@"连接成功！\n模型：%@\n耗时：%.0f ms\n返回：%@", modelId, ms, preview]);
        } else {
            finishOnce(NO, text);
        }
    }];
}

#pragma mark - Live Fetch Models

+ (void)fetchModelsForProvider:(DAIProvider)provider
                    completion:(void (^)(BOOL success, NSArray<NSString *> *models, NSString * _Nullable errorMessage))completion {
    DAIConfig *cfg = [DAIConfig shared];
    NSString *apiKey = [cfg apiKeyForProvider:provider];
    if (apiKey.length == 0) {
        completion(NO, @[], @"请先填写 API Key，再拉取可用模型列表。");
        return;
    }

    BOOL isGeminiNative = (provider == DAIProviderGemini && ![self shouldUseOpenAICompatForGemini]);
    NSMutableURLRequest *req = nil;

    if (isGeminiNative) {
        NSString *root = [DAIConfig normalizedGeminiRootURL:cfg.geminiBaseURL];
        NSString *encodedKey = [apiKey stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/v1beta/models?key=%@", root, encodedKey]];
        if (!url) {
            completion(NO, @[], @"Gemini Base URL 无效。");
            return;
        }
        req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"GET";
    } else {
        NSString *defaultBase = (provider == DAIProviderDeepSeek) ? @"https://api.deepseek.com/v1" :
                                (provider == DAIProviderGemini ? @"https://generativelanguage.googleapis.com/v1beta/openai" : @"https://api.openai.com/v1");
        NSString *modelsURLStr = [DAIConfig normalizedOpenAIModelsURL:[cfg baseURLForProvider:provider] defaultBase:defaultBase];
        NSURL *url = [NSURL URLWithString:modelsURLStr];
        if (!url) {
            completion(NO, @[], @"Base URL 格式无效。");
            return;
        }
        req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"GET";
        [req setValue:[NSString stringWithFormat:@"Bearer %@", apiKey] forHTTPHeaderField:@"Authorization"];
    }
    req.timeoutInterval = 15.0;

    [[[self fastTestSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, @[], [NSString stringWithFormat:@"网络请求失败：%@", error.localizedDescription]);
            });
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (http.statusCode < 200 || http.statusCode >= 300 || ![json isKindOfClass:[NSDictionary class]]) {
            NSString *errMsg = [json isKindOfClass:[NSDictionary class]] ? json[@"error"][@"message"] : nil;
            if (!errMsg && data) errMsg = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, @[], [NSString stringWithFormat:@"拉取失败 (HTTP %ld)：%@", (long)http.statusCode, errMsg ?: @"接口不支持 /models"]);
            });
            return;
        }

        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        if (isGeminiNative) {
            NSArray *arr = json[@"models"];
            if ([arr isKindOfClass:[NSArray class]]) {
                for (NSDictionary *m in arr) {
                    if (![m isKindOfClass:[NSDictionary class]]) continue;
                    NSString *name = m[@"name"];
                    NSArray *methods = m[@"supportedGenerationMethods"];
                    if ([methods isKindOfClass:[NSArray class]] && ![methods containsObject:@"generateContent"]) continue;
                    if ([name isKindOfClass:[NSString class]]) {
                        if ([name hasPrefix:@"models/"]) name = [name substringFromIndex:7];
                        if (name.length > 0) [ids addObject:name];
                    }
                }
            }
        } else {
            NSArray *arr = json[@"data"];
            if ([arr isKindOfClass:[NSArray class]]) {
                for (NSDictionary *m in arr) {
                    if (![m isKindOfClass:[NSDictionary class]]) continue;
                    NSString *mid = m[@"id"];
                    if ([mid isKindOfClass:[NSString class]] && mid.length > 0) {
                        [ids addObject:mid];
                    }
                }
            }
        }

        [ids sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [b localizedStandardCompare:a]; // 新版本号排在前面
        }];
        [[DAIConfig shared] setCachedFetchedModels:ids forProvider:provider];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (ids.count > 0) {
                completion(YES, ids, nil);
            } else {
                completion(NO, @[], @"接口返回了空的模型列表。");
            }
        });
    }] resume];
}

@end
