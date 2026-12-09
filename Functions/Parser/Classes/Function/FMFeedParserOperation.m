// Original integration copyright 2019 orzer. Original operation interface retained; independent Foundation transport/parse implementation.
#import "FMFeedParserOperation+ext.h"
#import "FMParser.h"
#import "../../../Custom/RRPW109SimulatorAudit.h"
static const NSUInteger PWResponseLimit=16*1024*1024;
static BOOL PWFeedURLAllowed(NSURL *url) { return url.host.length && !url.user && !url.password && [@[@"http",@"https"] containsObject:url.scheme.lowercaseString ?: @""]; }
static NSError *PWTransportError(NSInteger code) { return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil]; }
@implementation FMFeedParserOperation
- (instancetype)init { if ((self=[super init])) self.timeout=8; return self; }
// Claim the terminal transition once. Successful parse results are published as a batch
// before isFinished; cancellation after that claim cannot retract callbacks already committed.
- (void)finishWithResult:(NSDictionary *)result error:(NSError *)error {
    BOOL cancelled;
    NSURLSession *transport;
    @synchronized (self) {
        if (self.terminalClaimed) return;
        self.terminalClaimed=YES;
        cancelled=self.cancelled;
        transport=self.transport;
        self.transport=nil; self.task=nil; self.received=nil;
    }
    [transport finishTasksAndInvalidate];
    @try {
        if (cancelled) { if(self.parseCanncelBlock) self.parseCanncelBlock(); }
        else if (!result || error) { if(self.parseErrorBlock) self.parseErrorBlock(error ?: PWTransportError(NSURLErrorCannotParseResponse)); }
        else {
            if(self.type!=FMParseTypeItems && self.parseInfoBlock) self.parseInfoBlock(result[@"info"]);
            if(self.type!=FMParseTypeInfo && self.parseItemBlock) for(MWFeedItem *item in result[@"items"]) self.parseItemBlock(item);
            if(self.parseFinishBlock) self.parseFinishBlock();
        }
    } @finally { self.state=RPAsyncOperationStateFinished; }
}
- (NSURLSessionConfiguration *)configurationForFeedRequest { return [NSURLSessionConfiguration defaultSessionConfiguration]; }
- (void)start {
    @synchronized (self) {
        if (self.terminalClaimed) return;
        if (!self.cancelled) {
            self.state=RPAsyncOperationStateExecuting;
            if (self.terminalClaimed) return;
            if (!self.cancelled && PWFeedURLAllowed(self.feedURL)) {
                NSURLSessionConfiguration *c=[self configurationForFeedRequest];
                c.requestCachePolicy=NSURLRequestReloadIgnoringLocalCacheData;
                c.timeoutIntervalForRequest=self.timeout;
                c.timeoutIntervalForResource=MAX(self.timeout,30.0);
                RRPW109AuditConfigureSession(c);
                self.received=[NSMutableData new];
                self.transport=[NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:nil];
                NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:self.feedURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:self.timeout];
                [request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_11_5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/51.0.2704.106 Safari/537.36" forHTTPHeaderField:@"User-Agent"];
                self.task=[self.transport dataTaskWithRequest:request];
                [self.task resume]; return;
            }
        }
    }
    [self finishWithResult:nil error:PWTransportError(NSURLErrorBadURL)];
}
- (void)cancel {
    NSURLSessionDataTask *task;
    @synchronized (self) { [super cancel]; task=self.task; }
    [task cancel];
    // A queued cancelled operation will be finalized by start. An executing operation
    // must complete even if the network delegate never returns.
    if (self.isExecuting) [self finishWithResult:nil error:PWTransportError(NSURLErrorCancelled)];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(PWFeedURLAllowed(request.URL) ? request : nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    BOOL allow=NO;
    @synchronized (self) {
        NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        allow=!self.terminalClaimed && !self.cancelled && status>=200 && status<300 && response.expectedContentLength<=(int64_t)PWResponseLimit;
        if(!allow) self.responseError=PWTransportError(NSURLErrorBadServerResponse);
    }
    completionHandler(allow ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    BOOL overflow=NO;
    @synchronized (self) {
        if(self.terminalClaimed) return;
        overflow=data.length>PWResponseLimit-self.received.length;
        if(overflow) self.responseError=PWTransportError(NSURLErrorDataLengthExceedsMaximum);
        else [self.received appendData:data];
    }
    if(overflow) [task cancel];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSData *data;
    @synchronized (self) { if(self.terminalClaimed) return; data=[self.received copy]; error=self.responseError ?: error; }
    NSDictionary *result=nil;
    if (!error && !self.cancelled) result=[FMParser parseData:data subscriptionURL:self.feedURL documentURL:task.response.URL ?: self.feedURL transportEncoding:task.response.textEncodingName error:&error];
    [self finishWithResult:result error:error];
}
@end
