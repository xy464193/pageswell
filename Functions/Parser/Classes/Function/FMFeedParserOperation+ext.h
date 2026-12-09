// Original integration copyright 2019 orzer. Pageswell operation transport state.
#import "FMFeedParserOperation.h"
@interface FMFeedParserOperation () <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSURLSession *transport;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) NSMutableData *received;
@property (nonatomic, strong) NSError *responseError;
@property (nonatomic) BOOL terminalClaimed;
@end
