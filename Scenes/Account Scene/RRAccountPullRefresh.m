#import "RRAccountPullRefresh.h"
#import "../../Functions/Custom/RRReaderTheme.h"

@interface RRAccountPullRefresh ()
@property (nonatomic, weak) UIScrollView *scrollView;
@property (nonatomic, copy) dispatch_block_t refresh;
@property (nonatomic, assign) BOOL readyToRefresh;
@end

@implementation RRAccountPullRefresh

- (instancetype)initWithScrollView:(UIScrollView *)scrollView refresh:(dispatch_block_t)refresh
{
    self = [super init];
    if (self) {
        _scrollView = scrollView;
        _refresh = [refresh copy];
        _indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _indicator.color = RRReaderMutedColor();
        _indicator.transform = CGAffineTransformMakeScale(0.65, 0.65);
        _indicator.accessibilityLabel = NSLocalizedString(@"reader.syncing-2", nil);
        _indicator.isAccessibilityElement = YES;
        scrollView.refreshControl = nil;
        scrollView.alwaysBounceVertical = YES;
        [scrollView.panGestureRecognizer addTarget:self action:@selector(handlePull:)];
    }
    return self;
}

- (void)dealloc
{
    [self.scrollView.panGestureRecognizer removeTarget:self action:@selector(handlePull:)];
}

- (void)handlePull:(UIPanGestureRecognizer *)gesture
{
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            self.readyToRefresh = NO;
            break;
        case UIGestureRecognizerStateChanged: {
            UIScrollView *scroll = self.scrollView;
            CGFloat overscroll = -scroll.adjustedContentInset.top - scroll.contentOffset.y;
            self.readyToRefresh = !self.indicator.isAnimating && overscroll >= 55;
            break;
        }
        case UIGestureRecognizerStateEnded: {
            BOOL shouldRefresh = self.readyToRefresh && !self.indicator.isAnimating;
            self.readyToRefresh = NO;
            if (shouldRefresh) self.refresh();
            break;
        }
        default:
            break;
    }
}

- (void)setRefreshing:(BOOL)refreshing
{
    if (refreshing) [self.indicator startAnimating];
    else [self.indicator stopAnimating];
}

- (UIAccessibilityCustomAction *)accessibilityAction
{
    __weak typeof(self) weakSelf = self;
    return [[UIAccessibilityCustomAction alloc] initWithName:NSLocalizedString(@"reader.sync-account", nil) actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.indicator.isAnimating) return NO;
        strongSelf.refresh();
        return YES;
    }];
}

@end
