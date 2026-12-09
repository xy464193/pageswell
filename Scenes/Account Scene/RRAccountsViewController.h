#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT void RRPresentAccountSheet(UIViewController *presenter, UIViewController * _Nullable root);

@interface RRAccountsViewController : UITableViewController
- (BOOL)showAccountWithID:(NSString *)accountID;
+ (BOOL)isOPMLFileURL:(NSURL *)URL;
+ (void)importOPMLAtURL:(NSURL *)URL fromController:(UIViewController *)controller;
#if DEBUG
+ (nullable UIViewController *)previewFirstAccount;
#endif
@end
NS_ASSUME_NONNULL_END
