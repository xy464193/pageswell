#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface RRAccountPullRefresh : NSObject
@property (nonatomic, strong, readonly) UIActivityIndicatorView *indicator;
- (instancetype)initWithScrollView:(UIScrollView *)scrollView refresh:(dispatch_block_t)refresh;
- (void)setRefreshing:(BOOL)refreshing;
- (UIAccessibilityCustomAction *)accessibilityAction;
@end

NS_ASSUME_NONNULL_END
