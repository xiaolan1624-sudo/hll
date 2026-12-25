#import <Foundation/Foundation.h>
#import "DAIConfig.h"
#import "DAIVideoExtractor.h"

NS_ASSUME_NONNULL_BEGIN

@interface DAIModelTabResult : NSObject
@property (nonatomic, assign) DAIProvider provider;
@property (nonatomic, copy) NSString *tabTitle;
@property (nonatomic, copy) NSString *modelId;
@property (nonatomic, copy) NSString *text;
+ (instancetype)resultWithProvider:(DAIProvider)provider title:(NSString *)title modelId:(NSString *)modelId text:(NSString *)text;
@end

@interface DAIAnalysisResult : NSObject
@property (nonatomic, strong) NSArray<DAIModelTabResult *> *tabs;
@end

typedef void (^DAIStatusBlock)(NSString *statusMessage);
typedef void (^DAICompletionBlock)(DAIAnalysisResult *result);

@interface DAIApiClient : NSObject

+ (void)analyzeVideoContext:(DAIVideoContext *)context
                   onStatus:(nullable DAIStatusBlock)statusBlock
                 completion:(DAICompletionBlock)completion;

+ (void)askFollowUpQuestion:(NSString *)question
                   provider:(DAIProvider)provider
               videoContext:(nullable DAIVideoContext *)context
         previousTranscript:(NSString *)previousTranscript
                 completion:(void (^)(NSString *replyText))completion;

+ (void)testConnectionForProvider:(DAIProvider)provider
                       completion:(void (^)(BOOL success, NSString *detailMessage))completion;

+ (void)fetchModelsForProvider:(DAIProvider)provider
                    completion:(void (^)(BOOL success, NSArray<NSString *> *models, NSString * _Nullable errorMessage))completion;

@end

NS_ASSUME_NONNULL_END
