#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DAISettingsController : UITableViewController

+ (void)presentFromTopViewController;
+ (void)presentHistoryFromTopViewController;
+ (void)presentModuleWithKey:(NSString *)moduleKey;

@end

NS_ASSUME_NONNULL_END
