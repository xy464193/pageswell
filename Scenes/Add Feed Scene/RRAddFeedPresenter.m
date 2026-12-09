#import "RRAddFeedPresenter.h"
#import "RRFeedFinder.h"

@implementation RRAddFeedPresenter

- (void)findFeedAtURL:(NSURL *)URL completion:(void (^)(NSString *))completion
{
    [RRFeedFinder findItem:URL.absoluteString result:^(BOOL isRSS, NSString *url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(isRSS ? URL.absoluteString : url);
        });
    }];
}

@end
