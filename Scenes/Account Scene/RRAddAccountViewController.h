#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface RRAddAccountViewController : UITableViewController
- (instancetype)initWithAccountSelected:(void (^)(NSString * _Nullable accountID))accountSelected;
@end

@interface RRAccountLoginViewController : UIViewController
- (instancetype)initWithProvider:(NSString *)provider;
@end

NS_ASSUME_NONNULL_END
