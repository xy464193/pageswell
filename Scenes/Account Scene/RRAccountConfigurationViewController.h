#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface RRAccountConfigurationViewController : UITableViewController
- (instancetype)initWithAccount:(NSDictionary<NSString *, NSString *> *)account;
@end

NS_ASSUME_NONNULL_END
