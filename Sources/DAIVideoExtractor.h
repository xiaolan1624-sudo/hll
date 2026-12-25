#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DAIVideoContext : NSObject
@property (nonatomic, copy, nullable) NSString *awemeID;
@property (nonatomic, copy, nullable) NSString *descText;
@property (nonatomic, copy, nullable) NSString *authorName;
@property (nonatomic, copy, nullable) NSString *authorID;
@property (nonatomic, assign) NSInteger durationSeconds;
@property (nonatomic, copy, nullable) NSString *videoURLString;
@property (nonatomic, strong, nullable) NSData *screenshotJPEG;
@property (nonatomic, copy, nullable) NSString *sourceVCName;

// Extended geek telemetry fields (v3.0)
@property (nonatomic, assign) long long createTimeEpoch;
@property (nonatomic, copy, nullable) NSString *formattedCreateTime;
@property (nonatomic, assign) BOOL isSponsoredAd;
@property (nonatomic, assign) BOOL hasCommerceAnchor;
@property (nonatomic, copy, nullable) NSString *adTagSummary;
@property (nonatomic, assign) NSInteger videoWidth;
@property (nonatomic, assign) NSInteger videoHeight;
@property (nonatomic, assign) long long bitrateBps;
@property (nonatomic, copy, nullable) NSString *codecName;
@property (nonatomic, assign) long long videoFileSizeBytes;
@property (nonatomic, copy, nullable) NSString *cdnHost;
@property (nonatomic, weak, nullable) id rawAwemeModel;

- (NSString *)formattedMetadataPrompt;
@end

@interface DAIVideoExtractor : NSObject

+ (nullable UIWindow *)activeKeyWindow;
+ (nullable UIViewController *)topMostViewController;
+ (nullable id)currentVisibleAwemeModel;
+ (void)populateContext:(DAIVideoContext *)ctx fromAwemeModel:(id)foundModel;
+ (DAIVideoContext *)extractMetadataOnlyContext;
+ (DAIVideoContext *)extractCurrentVideoContextExcludingViews:(nullable NSArray<UIView *> *)excludedViews;
+ (NSString *)dumpRuntimeDiagnostics;

@end

NS_ASSUME_NONNULL_END
