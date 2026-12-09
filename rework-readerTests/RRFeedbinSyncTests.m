#import <XCTest/XCTest.h>
#import "../Functions/Custom/RRInternalDiagnostics.h"
#import "../Functions/Custom/RRReadingBehavior.h"
#import "../Functions/Custom/RRReaderTheme.h"
#import "../Functions/Custom/RRReaderPresentation.h"
#import "../Models/WebModel/RRWebStyleModel.h"
#import "../Functions/Custom/RRPW109SimulatorAudit.h"
#import "../rework-reader/AppDelegate.h"
@import BackgroundTasks;
@import CoreData;
#import "../Functions/CoreData/RRAccountStore.h"
#import "../Functions/Document/OPMLDocument.h"
#import "../Functions/Feed/RRFeedbinService.h"
#import "../Functions/Feed/RRFreshRSSService.h"
#import "../Functions/Feed/RRSyncPageGuard.h"
#import "../Functions/Function/RRBackgroundRefreshPolicy.h"
#import "../Functions/Function/RRBackgroundSubmission.h"
#import "../Functions/Function/RRFeedLoader.h"
#import "../Functions/CoreData/RRPendingActionStore.h"
#import "../Models/MainModel/RRReadStyle.h"
#import "../Models/FeedModel/RRFeedArticleModel.h"
#import "../Scenes/Account Scene/RRAccountPullRefresh.h"
#import "../Scenes/Account Scene/RRAccountConfigurationViewController.h"
#import "../Scenes/List Scene/RRListEmpty.h"
#import "../Scenes/List Scene/RRListInputer.h"
#import "../Scenes/List Scene/RRListTableOutput.h"
#import "../Cells/RRFeedArticleCell.h"
#import "../Functions/Parser/Classes/MWFeedInfo.h"
#import "../Scenes/Web Scene/RRWebHandler.h"
@import SDWebImage;

FOUNDATION_EXPORT NSString *RRReaderCachedImageHTML(NSString *html, NSURL *baseURL);

@interface AppDelegate (BackgroundRefreshTesting)
- (void)pwHandleBackgroundRefresh:(BGAppRefreshTask *)task;
@end

@interface RRBackgroundTaskDouble : NSObject
@property (nonatomic, copy) dispatch_block_t expirationHandler;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *results;
@end

@implementation RRBackgroundTaskDouble
- (void)setTaskCompletedWithSuccess:(BOOL)success { [self.results addObject:@(success)]; }
@end

@interface RRBackgroundAppDelegateDouble : AppDelegate
@property (nonatomic, copy) void (^refreshCompletion)(NSUInteger, BOOL);
@end

@implementation RRBackgroundAppDelegateDouble
- (void)pwScheduleBackgroundRefresh {}
- (void)refreshAccountsInBackground:(void (^)(NSUInteger, BOOL))completion { self.refreshCompletion = completion; }
@end

@interface RRBackgroundRefreshTaskTests : XCTestCase
@end

@implementation RRBackgroundRefreshTaskTests

- (void)testReportsSyncSuccessAndFailure
{
    RRBackgroundAppDelegateDouble *delegate = [RRBackgroundAppDelegateDouble new];
    for (NSNumber *failed in @[@NO, @YES]) {
        RRBackgroundTaskDouble *task = [RRBackgroundTaskDouble new];
        task.results = [NSMutableArray array];
        [delegate pwHandleBackgroundRefresh:(id)task];
        XCTAssertNotNil(delegate.refreshCompletion);
        delegate.refreshCompletion(0, failed.boolValue);
        delegate.refreshCompletion = nil;
        XCTAssertEqualObjects(task.results, (@[@(!failed.boolValue)]));
    }
}

- (void)testExpirationCompletesOnceEvenIfRefreshFinishesLater
{
    RRBackgroundAppDelegateDouble *delegate = [RRBackgroundAppDelegateDouble new];
    RRBackgroundTaskDouble *task = [RRBackgroundTaskDouble new];
    task.results = [NSMutableArray array];
    [delegate pwHandleBackgroundRefresh:(id)task];
    XCTAssertNotNil(task.expirationHandler);
    task.expirationHandler();
    XCTestExpectation *done = [self expectationWithDescription:@"Expiration precedes the late result"];
    dispatch_async(dispatch_get_main_queue(), ^{
        XCTAssertEqualObjects(task.results, (@[@NO]));
        delegate.refreshCompletion(0, NO);
        delegate.refreshCompletion = nil;
        XCTAssertEqualObjects(task.results, (@[@NO]));
        [done fulfill];
    });
    [self waitForExpectationsWithTimeout:2 handler:nil];
}

- (void)testExpiredOwnerCannotClearNextWake
{
    RRBackgroundAppDelegateDouble *delegate = [RRBackgroundAppDelegateDouble new];
    RRBackgroundTaskDouble *first = [RRBackgroundTaskDouble new];
    first.results = [NSMutableArray array];
    [delegate pwHandleBackgroundRefresh:(id)first];
    void (^oldCompletion)(NSUInteger, BOOL) = delegate.refreshCompletion;
    NSString *oldOwner = delegate.pwBackgroundRefreshOwner;
    XCTAssertNotNil(oldOwner);
    first.expirationHandler();
    XCTestExpectation *done = [self expectationWithDescription:@"Next owner survives late completion"];
    dispatch_async(dispatch_get_main_queue(), ^{
        XCTAssertEqualObjects(first.results, (@[@NO]));
        XCTAssertNil(delegate.pwBackgroundRefreshOwner);
        RRBackgroundTaskDouble *second = [RRBackgroundTaskDouble new];
        second.results = [NSMutableArray array];
        [delegate pwHandleBackgroundRefresh:(id)second];
        NSString *newOwner = delegate.pwBackgroundRefreshOwner;
        XCTAssertNotNil(newOwner);
        XCTAssertNotEqualObjects(oldOwner, newOwner);
        oldCompletion(0, NO);
        XCTAssertEqualObjects(delegate.pwBackgroundRefreshOwner, newOwner);
        XCTAssertEqual(second.results.count, 0u);
        delegate.refreshCompletion(0, NO);
        delegate.refreshCompletion = nil;
        XCTAssertNil(delegate.pwBackgroundRefreshOwner);
        XCTAssertEqualObjects(second.results, (@[@YES]));
        XCTAssertEqualObjects(first.results, (@[@NO]));
        [done fulfill];
    });
    [self waitForExpectationsWithTimeout:2 handler:nil];
}

@end

@interface RRLegacySubmissionDouble : NSObject <RRBackgroundSubmitting>
@property (nonatomic) NSUInteger legacyCalls;
@property (nonatomic) BOOL legacyResult;
@property (nonatomic, strong) NSError *legacyError;
@end

@implementation RRLegacySubmissionDouble
- (BOOL)submitTaskRequest:(BGTaskRequest *)request error:(NSError **)error
{
    self.legacyCalls++;
    if (error) *error = self.legacyError;
    return self.legacyResult;
}
@end

@interface RRModernSubmissionDouble : RRLegacySubmissionDouble
@property (nonatomic) NSUInteger asyncCalls;
@property (nonatomic, copy) void (^pendingCompletion)(NSError *);
@end

@implementation RRModernSubmissionDouble
- (void)submitTaskRequest:(BGTaskRequest *)request completionHandler:(void (^)(NSError *))completionHandler
{
    self.asyncCalls++;
    self.pendingCompletion = completionHandler;
}
@end

@interface RRBackgroundSubmissionTests : XCTestCase
@end

@implementation RRBackgroundSubmissionTests
- (void)testRefreshRequestUsesProductionEarliestDate
{
    NSDate *now = [NSDate dateWithTimeIntervalSince1970:1795485600];
    NSString *identifier = @"org.pageswell.test.refresh";
    BGAppRefreshTaskRequest *request = RRBackgroundMakeRefreshRequest(identifier, now);
    XCTAssertEqualObjects(request.identifier, identifier);
    XCTAssertNotNil(request.earliestBeginDate);
    XCTAssertEqualWithAccuracy([request.earliestBeginDate timeIntervalSinceDate:now], 900.0, 0.001);
}

- (void)testShortIntervalIsLimitedToIsolatedSimulatorIdentity
{
    NSString *isolated = @"org.pageswell.uiaudit.rework-reader";
    XCTAssertEqual(RRBackgroundRefreshInterval(@"org.pageswell.other", @"120"), 900.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, nil), 900.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"1"), 900.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"3600"), 900.0);
#if DEBUG && TARGET_OS_SIMULATOR
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"120"), 120.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"300"), 300.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(@"org.pageswell.pw109audit.rework-reader", @"120"), 120.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(@"org.pageswell.pw109audit.rework-reader", @"300"), 300.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(@"org.pageswell.pw109injected.rework-reader", @"120"), 120.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(@"org.pageswell.pw109injected.rework-reader", @"300"), 300.0);
#else
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"120"), 900.0);
    XCTAssertEqual(RRBackgroundRefreshInterval(isolated, @"300"), 900.0);
#endif
}

- (void)testModernSubmissionWaitsForCompletionAndDoesNotFallBackOnError
{
    RRModernSubmissionDouble *scheduler = [RRModernSubmissionDouble new];
    BGAppRefreshTaskRequest *request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"org.pageswell.test.refresh"];
    NSError *daemon = [NSError errorWithDomain:@"_DASActivitySchedulerErrorDomain" code:0 userInfo:nil];
    NSError *error = [NSError errorWithDomain:BGTaskSchedulerErrorDomain code:3 userInfo:@{NSUnderlyingErrorKey: daemon}];
    RRBackgroundSubmissionAPI api = RRBackgroundSubmissionAPIForScheduler(scheduler, YES);
    XCTAssertEqual(api, RRBackgroundSubmissionAPIAsync);
    __block NSUInteger callbacks = 0;
    RRBackgroundSubmitRequest(scheduler, request, api, ^(BOOL submitted, NSError *received, RRBackgroundSubmissionAPI used) {
        callbacks++;
        XCTAssertFalse(submitted);
        XCTAssertEqualObjects(received, error);
        XCTAssertEqual(used, RRBackgroundSubmissionAPIAsync);
    });
    XCTAssertEqual(callbacks, 0u);
    XCTAssertEqual(scheduler.asyncCalls, 1u);
    XCTAssertNotNil(scheduler.pendingCompletion);
    if (scheduler.pendingCompletion) scheduler.pendingCompletion(error);
    scheduler.pendingCompletion = nil;
    XCTAssertEqual(callbacks, 1u);
    XCTAssertEqual(scheduler.legacyCalls, 0u);
}

- (void)testModernSubmissionSuccessUsesNilError
{
    RRModernSubmissionDouble *scheduler = [RRModernSubmissionDouble new];
    BGAppRefreshTaskRequest *request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"org.pageswell.test.refresh"];
    __block BOOL completed = NO;
    RRBackgroundSubmitRequest(scheduler, request, RRBackgroundSubmissionAPIForScheduler(scheduler, YES), ^(BOOL submitted, NSError *error, RRBackgroundSubmissionAPI used) {
        completed = YES;
        XCTAssertTrue(submitted);
        XCTAssertNil(error);
        XCTAssertEqual(used, RRBackgroundSubmissionAPIAsync);
    });
    XCTAssertFalse(completed);
    XCTAssertNotNil(scheduler.pendingCompletion);
    if (scheduler.pendingCompletion) scheduler.pendingCompletion(nil);
    scheduler.pendingCompletion = nil;
    XCTAssertTrue(completed);
    XCTAssertEqual(scheduler.legacyCalls, 0u);
}

- (void)testLegacyOSKeepsLegacyAPIAndMissingModernSelectorFailsClosed
{
    RRModernSubmissionDouble *scheduler = [RRModernSubmissionDouble new];
    scheduler.legacyResult = YES;
    BGAppRefreshTaskRequest *request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"org.pageswell.test.refresh"];
    __block NSUInteger callbacks = 0;
    RRBackgroundSubmitRequest(scheduler, request, RRBackgroundSubmissionAPIForScheduler(scheduler, NO), ^(BOOL submitted, NSError *error, RRBackgroundSubmissionAPI used) {
        callbacks++;
        XCTAssertTrue(submitted);
        XCTAssertEqual(used, RRBackgroundSubmissionAPILegacy);
    });
    XCTAssertEqual(callbacks, 1u);
    XCTAssertEqual(scheduler.legacyCalls, 1u);
    XCTAssertEqual(scheduler.asyncCalls, 0u);
    RRLegacySubmissionDouble *missing = [RRLegacySubmissionDouble new];
    RRBackgroundSubmitRequest(missing, request, RRBackgroundSubmissionAPIForScheduler(missing, YES), ^(BOOL submitted, NSError *error, RRBackgroundSubmissionAPI used) {
        callbacks++;
        XCTAssertFalse(submitted);
        XCTAssertEqual(used, RRBackgroundSubmissionAPIUnavailable);
    });
    XCTAssertEqual(callbacks, 2u);
    XCTAssertEqual(missing.legacyCalls, 0u);
}

- (void)testQueueMetricsDistinguishEmptyAndUnmatchedRequests
{
    NSString *expected = @"org.pageswell.test.refresh";
    BGAppRefreshTaskRequest *matching = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:expected];
    BGProcessingTaskRequest *other = [[BGProcessingTaskRequest alloc] initWithIdentifier:@"org.pageswell.test.processing"];
    NSDictionary *empty = RRBackgroundPendingMetrics(@[], expected);
    XCTAssertEqualObjects(empty[@"pending_total"], @0);
    NSDictionary *unmatched = RRBackgroundPendingMetrics(@[other], expected);
    XCTAssertEqualObjects(unmatched[@"pending_total"], @1);
    XCTAssertEqualObjects(unmatched[@"pending_matched"], @0);
    NSDictionary *mixed = RRBackgroundPendingMetrics(@[matching, other], expected);
    XCTAssertEqualObjects(mixed[@"pending_total"], @2);
    XCTAssertEqualObjects(mixed[@"pending_matched"], @1);
    XCTAssertEqualObjects(mixed[@"pending_refresh_count"], @1);
}

- (void)testErrorMetricsPreserveZeroCodeAndDoNotExportUserInfo
{
    NSError *cause = [NSError errorWithDomain:@"_DASActivitySchedulerErrorDomain" code:0 userInfo:@{NSLocalizedDescriptionKey: @"private detail"}];
    NSError *error = [NSError errorWithDomain:BGTaskSchedulerErrorDomain code:3 userInfo:@{NSUnderlyingErrorKey: cause, @"token": @"private"}];
    NSDictionary *metrics = RRBackgroundErrorMetrics(error);
    XCTAssertEqualObjects(metrics[@"error_present"], @YES);
    XCTAssertEqualObjects(metrics[@"error_domain"], @1);
    XCTAssertEqualObjects(metrics[@"error_code"], @3);
    XCTAssertEqualObjects(metrics[@"underlying_present"], @YES);
    XCTAssertEqualObjects(metrics[@"underlying_domain"], @2);
    XCTAssertEqualObjects(metrics[@"underlying_code"], @0);
    XCTAssertEqualObjects(RRBackgroundErrorMetrics(nil)[@"error_present"], @NO);
    for (id value in metrics.allValues) XCTAssertTrue([value isKindOfClass:NSNumber.class]);
}
@end

@interface RRListEmpty (SearchTesting)
- (NSAttributedString *)buttonTitleForEmptyDataSet:(UIScrollView *)scrollView forState:(UIControlState)state;
@end

@interface RRAccountStore (Testing)
+ (void)retryRemoteCredentialCleanupInContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults removeCredential:(BOOL (^)(NSString *, NSString *))removeCredential;
+ (NSString *)deleteOnlineAccountAndCredentialWithID:(NSString *)accountID inContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults removeCredential:(BOOL (^)(NSString *, NSString *))removeCredential error:(NSError **)error;
+ (BOOL)storeLocalSubscription:(MWFeedInfo *)info folder:(NSString *)folder inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)applyRemoteFeedID:(NSString *)feedID accountID:(NSString *)accountID kind:(NSString *)kind title:(NSString *)title folders:(NSDictionary *)folders inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (void)recordSuccessfulSyncForAccountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context;
+ (NSString *)deleteOnlineAccountWithID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (NSString *)deleteAccountDataWithID:(NSString *)accountID kinds:(NSArray<NSString *> *)kinds inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)deleteLocalFeedID:(NSManagedObjectID *)feedID inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)changeLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID title:(NSString *)title remove:(BOOL)remove inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)importLocalOPMLOutlines:(NSArray<OPMLOutline *> *)outlines inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)importLocalOPMLOutlines:(NSArray<OPMLOutline *> *)outlines accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (BOOL)storeLocalSubscription:(MWFeedInfo *)info folder:(NSString *)folder accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error;
@end

@interface RRFreshRSSPullControl (PW109Testing)
- (BOOL)beginReadingSession:(NSURLSession *)session;
- (void)finishSession:(NSURLSession *)session;
- (BOOL)cancelled;
@end

@interface RRReadSessionDouble : NSObject
@property (nonatomic) NSUInteger cancellations;
@property (nonatomic) NSUInteger finishes;
@end
@implementation RRReadSessionDouble
- (void)invalidateAndCancel { self.cancellations++; }
- (void)finishTasksAndInvalidate { self.finishes++; }
@end

@interface RRFeedLoader (AccountRefreshTesting)
- (RRFreshRSSPullControl *)backgroundPullControlForAccountID:(NSString *)accountID;
- (void)performAccountRefreshWithID:(NSString *)accountID resultCompletion:(void (^)(NSNumber *savedArticles, NSError *error))completion;
@end

@interface RRAccountRefreshTestLoader : RRFeedLoader
@property (nonatomic, strong) NSMutableArray<NSString *> *startedAccounts;
@property (nonatomic, strong) NSMutableDictionary<NSString *, RRFreshRSSPullControl *> *capturedControls;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(NSError *)> *pendingRequests;
@end

@implementation RRAccountRefreshTestLoader

- (instancetype)init
{
    self = [super init];
    if (self) {
        _startedAccounts = [NSMutableArray array];
        _capturedControls = [NSMutableDictionary dictionary];
        _pendingRequests = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)performAccountRefreshWithID:(NSString *)accountID resultCompletion:(void (^)(NSNumber *, NSError *))completion
{
    [self.startedAccounts addObject:accountID];
    RRFreshRSSPullControl *control = [self backgroundPullControlForAccountID:accountID];
    if (control) self.capturedControls[accountID] = control;
    self.pendingRequests[accountID] = [^(NSError *error) { completion(@3, error); } copy];
}

@end

@interface RRFeedbinService (Testing)
+ (BOOL)storePassword:(NSString *)password forID:(NSString *)accountID;
+ (NSString *)passwordForID:(NSString *)accountID;
- (instancetype)initWithEmail:(NSString *)email password:(NSString *)password;
- (void)setSession:(NSURLSession *)session;
+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFeedbinService *)service inContext:(NSManagedObjectContext *)context completion:(void (^)(NSError *error))completion;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context;
@end

@interface RRFreshRSSService (Testing)
+ (BOOL)storeAuth:(NSString *)auth accountID:(NSString *)accountID;
+ (NSString *)authForAccountID:(NSString *)accountID;
+ (void)fetchStateIDs:(NSString *)state service:(RRFreshRSSService *)service continuation:(NSString *)continuation seen:(NSMutableSet *)seen ids:(NSMutableSet *)ids completion:(void (^)(NSSet *, NSError *))completion;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames metrics:(NSDictionary<NSString *, NSNumber *> **)metrics;
+ (NSArray<NSString *> *)folderNamesFromTagList:(id)body error:(NSError **)error;
+ (NSError *)applyReadIDs:(NSSet *)read unreadIDs:(NSSet *)unread starredIDs:(NSSet *)starred accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context;
+ (NSURL *)validatedURL:(NSString *)value;
- (void)setBaseURL:(NSURL *)url;
- (void)setSession:(NSURLSession *)session;
- (void)requestPath:(NSString *)path form:(NSDictionary<NSString *, id> *)form completion:(void (^)(id body, NSError *error))completion;
+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFreshRSSService *)service inContext:(NSManagedObjectContext *)context completion:(void (^)(NSError *error))completion;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context;
@end

static NSMutableArray<NSNumber *> *RRCapturedArticlePullModes;
static NSMutableArray<void (^)(NSError *)> *RRCapturedRemoteCompletions;

@interface RRFreshRSSWritebackTestService : RRFreshRSSService
@end

@implementation RRFreshRSSWritebackTestService
+ (void)performSyncAccountID:(NSString *)accountID pullArticles:(BOOL)pullArticles control:(RRFreshRSSPullControl *)control resultCompletion:(void (^)(NSUInteger, NSError *))completion
{
    [RRCapturedArticlePullModes addObject:@(pullArticles)];
    [RRCapturedRemoteCompletions addObject:[^(NSError *error) { completion(0, error); } copy]];
}
@end

@interface RRFeedbinWritebackTestService : RRFeedbinService
@end

@implementation RRFeedbinWritebackTestService
+ (void)performSyncAccountID:(NSString *)accountID pullArticles:(BOOL)pullArticles completion:(void (^)(NSError *))completion
{
    [RRCapturedArticlePullModes addObject:@(pullArticles)];
    [RRCapturedRemoteCompletions addObject:[completion copy]];
}
@end

static void (^RRFreshRSSRequestHandler)(NSURLProtocol *);

@interface RRFreshRSSTestProtocol : NSURLProtocol
+ (void)respondTo:(NSURLProtocol *)request body:(NSString *)body;
@end

@implementation RRFreshRSSTestProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqualToString:@"example.com"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading { RRFreshRSSRequestHandler(self); }
- (void)stopLoading {}
+ (void)respondTo:(NSURLProtocol *)request body:(NSString *)body
{
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:request.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [request.client URLProtocol:request didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [request.client URLProtocol:request didLoadData:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [request.client URLProtocolDidFinishLoading:request];
}
@end

static void (^RRFeedbinRequestHandler)(NSURLProtocol *);
@interface RRFeedbinQueueTestProtocol : NSURLProtocol
@end
@implementation RRFeedbinQueueTestProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    if (![self.request.URL.host isEqualToString:@"api.feedbin.com"] || !RRFeedbinRequestHandler) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnsupportedURL userInfo:nil]];
        return;
    }
    RRFeedbinRequestHandler(self);
}
- (void)stopLoading {}
@end

@interface RRFailingSaveContext : NSManagedObjectContext
@property (nonatomic) BOOL failNextSave;
@end
@implementation RRFailingSaveContext
- (BOOL)save:(NSError **)error
{
    if (self.failNextSave) {
        self.failNextSave = NO;
        if (error) *error = [NSError errorWithDomain:@"PageswellInjectedSaveFailure" code:1 userInfo:nil];
        return NO;
    }
    return [super save:error];
}
@end

@interface RRReaderSchemeTaskDouble : NSObject <WKURLSchemeTask>
@property(nonatomic, strong) NSURLRequest *request;
@property(nonatomic, strong) NSURLResponse *response;
@property(nonatomic, strong) NSMutableData *bytes;
@property(nonatomic, strong) NSError *failure;
@property(nonatomic, copy) void (^callback)(void);
@property(nonatomic, assign) NSUInteger terminalCount;
@end
@implementation RRReaderSchemeTaskDouble
- (void)didReceiveResponse:(NSURLResponse *)response { self.response = response; if (self.callback) self.callback(); }
- (void)didReceiveData:(NSData *)data { if (!self.bytes) self.bytes = [NSMutableData data]; [self.bytes appendData:data]; if (self.callback) self.callback(); }
- (void)didFinish { self.terminalCount++; if (self.callback) self.callback(); }
- (void)didFailWithError:(NSError *)error { self.failure = error; self.terminalCount++; if (self.callback) self.callback(); }
@end

@interface RRFeedArticleCell (RRThumbnailTesting)
- (void)updateThumbnailForArticle:(id)article;
- (void)startArticleThumbnailRequestForURL:(NSURL *)url generation:(NSUInteger)generation;
- (void)finishArticleThumbnailForURL:(NSURL *)url generation:(NSUInteger)generation image:(UIImage *)image error:(NSError *)error;
@end

@interface RRThumbnailCellDouble : RRFeedArticleCell
@property (nonatomic) NSUInteger requests;
@property (nonatomic) NSUInteger requestedGeneration;
@end
@implementation RRThumbnailCellDouble
- (void)startArticleThumbnailRequestForURL:(NSURL *)url generation:(NSUInteger)generation
{
    self.requests++;
    self.requestedGeneration = generation;
}
@end

@interface RRListTableOutput (RRThumbnailTesting)
- (void)prefetchThumbnailURL:(NSURL *)url atIndexPath:(NSIndexPath *)path;
- (id<SDWebImageOperation>)startThumbnailPrefetchForURL:(NSURL *)url completion:(SDInternalCompletionBlock)completion;
- (void)cancelThumbnailPrefetches;
@end

@interface RRThumbnailOperationDouble : NSObject <SDWebImageOperation>
@property (nonatomic) BOOL cancelled;
@property (nonatomic, copy) SDInternalCompletionBlock completion;
@end
@implementation RRThumbnailOperationDouble
- (void)cancel { self.cancelled = YES; }
@end

@interface RRThumbnailOutputDouble : RRListTableOutput
@property (nonatomic, strong) NSMutableArray<RRThumbnailOperationDouble *> *requests;
@end
@implementation RRThumbnailOutputDouble
- (id<SDWebImageOperation>)startThumbnailPrefetchForURL:(NSURL *)url completion:(SDInternalCompletionBlock)completion
{
    RRThumbnailOperationDouble *operation = [RRThumbnailOperationDouble new];
    operation.completion = completion;
    if (!self.requests) self.requests = [NSMutableArray array];
    [self.requests addObject:operation];
    return operation;
}
@end

@interface RRFeedbinSyncTests : XCTestCase
@end

@implementation RRFeedbinSyncTests

- (void)testMultipleLocalAccountsKeepSameURLAndOPMLIsolated
{
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *legacy = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [legacy setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *second = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [second setValuesForKeysWithDictionary:@{@"uuid": @"local.test-2", @"kind": @"local"}];
    NSManagedObject *remote = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [remote setValuesForKeysWithDictionary:@{@"uuid": @"feedbin-test", @"kind": @"feedbin"}];
    XCTAssertTrue([context save:&error]);

    MWFeedInfo *info = [MWFeedInfo new];
    info.url = [NSURL URLWithString:@"https://example.com/identical.xml"];
    info.title = @"Identical RSS";
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:@"Legacy only" accountID:@"local" inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:@"Second only" accountID:@"local.test-2" inContext:context error:&error]);
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    feeds.predicate = [NSPredicate predicateWithFormat:@"url == %@", info.url];
    NSArray *sameURL = [context executeFetchRequest:feeds error:&error];
    XCTAssertEqual(sameURL.count, 2u);
    XCTAssertNotEqualObjects([[sameURL.firstObject valueForKey:@"account"] valueForKey:@"uuid"],
                             [[sameURL.lastObject valueForKey:@"account"] valueForKey:@"uuid"]);
    NSString *legacyFolderID = [[[legacy valueForKey:@"hubs"] anyObject] valueForKey:@"uuid"];

    OPMLOutline *folder = [OPMLOutline new]; folder.title = @"Second import";
    OPMLOutline *feed = [OPMLOutline new]; feed.xmlUrl = info.url.absoluteString;
    folder.subOutlines = @[feed];
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[folder] accountID:@"local.test-2" inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[folder] accountID:@"local.test-2" inContext:context error:&error]);
    XCTAssertEqual([[legacy valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[second valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[legacy valueForKey:@"hubs"] count], 1u);
    XCTAssertEqual([[second valueForKey:@"hubs"] count], 2u);
    XCTAssertEqualObjects([[[legacy valueForKey:@"hubs"] anyObject] valueForKey:@"uuid"], legacyFolderID);
    XCTAssertEqual([[remote valueForKey:@"feeds"] count], 0u);
    XCTAssertNil(error);
}

- (void)testMultipleLocalSavedArticlesKeepTheirAccountIdentity
{
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *legacy = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [legacy setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *second = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [second setValuesForKeysWithDictionary:@{@"uuid": @"local.test-2", @"kind": @"local"}];
    MWFeedInfo *info = [MWFeedInfo new]; info.url = [NSURL URLWithString:@"https://example.com/same.xml"]; info.title = @"Both";
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:nil accountID:@"local" inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:nil accountID:@"local.test-2" inContext:context error:&error]);
    NSManagedObject *firstFeed = [[legacy valueForKey:@"feeds"] anyObject];
    NSManagedObject *secondFeed = [[second valueForKey:@"feeds"] anyObject];
    NSManagedObject *saved = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [saved setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"feed": firstFeed, @"liked": @YES,
                                          @"readlater": @YES, @"identifier": @"entry-1", @"link": @"https://example.com/item"}];
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRAccountStore deleteLocalFeedID:firstFeed.objectID inContext:context error:&error]);
    XCTAssertEqualObjects([saved valueForKey:@"retainedAccountID"], @"local");
    XCTAssertNil([RRAccountStore reattachLocalArticleWithIdentifier:@"entry-1" link:@"https://example.com/item" toFeed:secondFeed inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:nil accountID:@"local" inContext:context error:&error]);
    firstFeed = [[legacy valueForKey:@"feeds"] anyObject];
    XCTAssertEqualObjects([RRAccountStore reattachLocalArticleWithIdentifier:@"entry-1" link:@"https://example.com/item" toFeed:firstFeed inContext:context error:&error], saved);
    XCTAssertTrue([context save:&error]);
    XCTAssertNil([saved valueForKey:@"retainedAccountID"]);
    XCTAssertEqualObjects([saved valueForKey:@"feed"], firstFeed);
}

- (void)testLocalFolderRenameAndDeletePreserveSubscriptionAndAccountIsolation
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValuesForKeysWithDictionary:@{@"uuid":@"local", @"kind":@"local"}];
    NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [other setValuesForKeysWithDictionary:@{@"uuid":@"other", @"kind":@"feedbin"}];
    NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [folder setValuesForKeysWithDictionary:@{@"uuid":@"stable-folder-id", @"title":@"Old", @"account":account}];
    NSManagedObject *duplicate = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [duplicate setValuesForKeysWithDictionary:@{@"uuid":@"another-folder", @"title":@"Taken", @"account":account}];
    NSManagedObject *otherFolder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [otherFolder setValuesForKeysWithDictionary:@{@"uuid":@"foreign-folder", @"title":@"Other", @"account":other}];
    NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [feed setValue:account forKey:@"account"];
    [feed setValue:[NSSet setWithObject:folder] forKey:@"hub"];
    NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [article setValuesForKeysWithDictionary:@{@"uuid":@"article-preserved", @"feed":feed, @"liked":@YES, @"readlater":@YES}];
    XCTAssertTrue([context save:&error]);
    NSManagedObjectID *folderID = folder.objectID;
    XCTAssertFalse([RRAccountStore changeLocalFolderID:folderID accountID:@"other" title:@"Wrong" remove:NO inContext:context error:&error]);
    XCTAssertEqualObjects([folder valueForKey:@"title"], @"Old");
    error = nil;
    XCTAssertFalse([RRAccountStore changeLocalFolderID:folderID accountID:@"local" title:@"taken" remove:NO inContext:context error:&error]);
    XCTAssertEqualObjects([folder valueForKey:@"title"], @"Old");
    error = nil;
    XCTAssertTrue([RRAccountStore changeLocalFolderID:folderID accountID:@"local" title:@"Renamed" remove:NO inContext:context error:&error]);
    XCTAssertNil(error);
    XCTAssertEqualObjects([folder valueForKey:@"uuid"], @"stable-folder-id");
    XCTAssertEqualObjects([folder valueForKey:@"title"], @"Renamed");
    XCTAssertTrue([[feed valueForKey:@"hub"] containsObject:folder]);
    error = nil;
    XCTAssertTrue([RRAccountStore changeLocalFolderID:folderID accountID:@"local" title:nil remove:YES inContext:context error:&error]);
    XCTAssertNil(error);
    [context reset];
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    NSFetchRequest *folders = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:folders error:&error], 2);
    NSManagedObject *savedFeed = [[context executeFetchRequest:feeds error:&error] firstObject];
    NSManagedObject *savedArticle = [[context executeFetchRequest:articles error:&error] firstObject];
    XCTAssertEqual([[savedFeed valueForKey:@"hub"] count], 0);
    XCTAssertEqualObjects([savedArticle valueForKey:@"feed"], savedFeed);
    XCTAssertTrue([[savedArticle valueForKey:@"liked"] boolValue]);
    XCTAssertTrue([[savedArticle valueForKey:@"readlater"] boolValue]);
}

- (void)testFreshRSSEmptyFoldersFromTagListPreserveAccountsAndSyncCursor
{
    NSError *error = nil;
    NSArray *names = [RRFreshRSSService folderNamesFromTagList:@{ @"tags": @[
        @{ @"id": @"user/-/state/com.google/read" },
        @{ @"id": @"user/-/label/Empty", @"type": @"folder" },
        @{ @"id": @"user/-/label/UnrelatedEntryTag", @"type": @"tag" },
        @{ @"id": @"user/-/label/Another", @"type": @"folder" }
    ] } error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(names, (@[ @"Empty", @"Another" ]));
    NSDictionary *duplicateTagResponse = @{ @"tags": @[
        @{ @"id": @"user/-/label/Duplicate", @"type": @"folder" },
        @{ @"id": @"user/-/label/Duplicate", @"type": @"folder" }
    ] };
    NSArray *duplicateNames = [RRFreshRSSService folderNamesFromTagList:duplicateTagResponse error:&error];
    XCTAssertNil(duplicateNames);
    XCTAssertNotNil(error);
    error = nil;
    NSDictionary *invalidTagResponse = @{ @"tags": @[
        @{ @"id": @"invalid-folder", @"type": @"folder" }
    ] };
    NSArray *invalidNames = [RRFreshRSSService folderNamesFromTagList:invalidTagResponse error:&error];
    XCTAssertNil(invalidNames);
    XCTAssertNotNil(error);
    error = nil;

    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *fresh = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [fresh setValuesForKeysWithDictionary:@{ @"uuid": @"fresh-empty", @"kind": @"freshrss" }];
    NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [other setValuesForKeysWithDictionary:@{ @"uuid": @"other", @"kind": @"local" }];
    NSManagedObject *otherHub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [otherHub setValuesForKeysWithDictionary:@{ @"account": other, @"uuid": @"other-folder", @"title": @"Private" }];
    XCTAssertTrue([context save:&error]);

    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:1234567890];
    error = [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"fresh-empty" finalCursor:cursor inContext:context pruneMissing:YES remoteFolderNames:names];
    XCTAssertNil(error);
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
    request.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", @"fresh-empty"];
    NSArray *hubs = [context executeFetchRequest:request error:&error];
    XCTAssertEqual(hubs.count, 2);
    XCTAssertEqual([[hubs valueForKeyPath:@"@distinctUnionOfObjects.title"] count], 2);
    for (NSManagedObject *hub in hubs) XCTAssertEqual([[hub valueForKey:@"infos"] count], 0);
    NSSet *originalObjectIDs = [NSSet setWithArray:[hubs valueForKey:@"objectID"]];
    XCTAssertEqualObjects([fresh valueForKey:@"lastSyncAt"], cursor);

    // Repeating a complete sync must preserve stable Core Data identities.
    error = [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"fresh-empty" finalCursor:cursor inContext:context pruneMissing:YES remoteFolderNames:names];
    XCTAssertNil(error);
    NSArray *repeated = [context executeFetchRequest:request error:&error];
    XCTAssertEqual(repeated.count, 2);
    XCTAssertEqualObjects([NSSet setWithArray:[repeated valueForKey:@"objectID"]], originalObjectIDs);

    // Remote category removal may remove the empty folder, but never another account.
    error = [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"fresh-empty" finalCursor:cursor inContext:context pruneMissing:YES remoteFolderNames:@[ @"Another" ]];
    XCTAssertNil(error);
    XCTAssertEqual([context countForFetchRequest:request error:&error], 1);
    request.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", @"other"];
    XCTAssertEqual([context countForFetchRequest:request error:&error], 1);
}

- (void)testFreshRSSEmptyFolderSaveFailureDoesNotAdvanceCursor
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    RRFailingSaveContext *context = [[RRFailingSaveContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValuesForKeysWithDictionary:@{ @"uuid": @"fresh-save-fail", @"kind": @"freshrss" }];
    XCTAssertTrue([context save:&error]);
    context.failNextSave = YES;
    error = [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"fresh-save-fail" finalCursor:NSDate.date inContext:context pruneMissing:YES remoteFolderNames:@[ @"Empty" ]];
    XCTAssertNotNil(error);
    [context reset];
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", @"fresh-save-fail"];
    NSManagedObject *reloaded = [[context executeFetchRequest:request error:nil] firstObject];
    XCTAssertNil([reloaded valueForKey:@"lastSyncAt"]);
    request = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
    request.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", @"fresh-save-fail"];
    XCTAssertEqual([context countForFetchRequest:request error:nil], 0);
}

- (void)testAccountPullRefreshReplacesTheNativeControl
{
    UITableView *table = [UITableView new];
    table.refreshControl = [UIRefreshControl new];
    RRAccountPullRefresh *refresh = [[RRAccountPullRefresh alloc] initWithScrollView:table refresh:^{}];
    XCTAssertNil(table.refreshControl);
    XCTAssertTrue(table.alwaysBounceVertical);
    XCTAssertFalse(refresh.indicator.isAnimating);
    XCTAssertEqualWithAccuracy(refresh.indicator.transform.a, 0.65, 0.001);
    XCTAssertEqualWithAccuracy(refresh.indicator.transform.d, 0.65, 0.001);
    table.contentInset = UIEdgeInsetsMake(20, 0, 0, 0);
    table.contentOffset = CGPointMake(0, -20);
    UIEdgeInsets insets = table.contentInset;
    CGPoint offset = table.contentOffset;
    [refresh setRefreshing:YES];
    XCTAssertTrue(refresh.indicator.isAnimating);
    XCTAssertNil(table.refreshControl);
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(table.contentInset, insets));
    XCTAssertTrue(CGPointEqualToPoint(table.contentOffset, offset));
    [refresh setRefreshing:NO];
    XCTAssertFalse(refresh.indicator.isAnimating);
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(table.contentInset, insets));
    XCTAssertTrue(CGPointEqualToPoint(table.contentOffset, offset));
}

- (void)testAccountPagesJoinTheSameInFlightRefresh
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    NSError *failure = [NSError errorWithDomain:@"TestRefresh" code:1 userInfo:nil];
    XCTestExpectation *bothPages = [self expectationWithDescription:@"Both pages receive the result"];
    bothPages.expectedFulfillmentCount = 2;
    XCTestExpectation *otherAccount = [self expectationWithDescription:@"Other account refreshes separately"];
    XCTAssertFalse([loader isRefreshingAnyAccount]);
    void (^pageCompletion)(NSError *) = ^(NSError *error) {
        XCTAssertEqualObjects(error, failure);
        XCTAssertFalse([loader isRefreshingAccountID:@"same"]);
        XCTAssertTrue([loader isRefreshingAnyAccount]);
        [bothPages fulfill];
    };
    [loader refreshAccountID:@"same" completion:pageCompletion];
    [loader refreshAccountID:@"same" resultCompletion:^(NSNumber *savedArticles, NSError *error) {
        XCTAssertEqualObjects(savedArticles, @3);
        pageCompletion(error);
    }];
    [loader refreshAccountID:@"other" completion:^(NSError *error) {
        XCTAssertNil(error);
        XCTAssertFalse([loader isRefreshingAnyAccount]);
        [otherAccount fulfill];
    }];
    XCTAssertEqualObjects(loader.startedAccounts, (@[@"same", @"other"]));
    XCTAssertTrue([loader isRefreshingAnyAccount]);
    loader.pendingRequests[@"same"](failure);
    loader.pendingRequests[@"other"](nil);
    [loader.pendingRequests removeAllObjects];
    [self waitForExpectationsWithTimeout:2 handler:nil];

    [loader refreshAccountID:@"same" completion:^(NSError *error) {}];
    XCTAssertEqualObjects(loader.startedAccounts, (@[@"same", @"other", @"same"]));
    loader.pendingRequests[@"same"](nil);
    [loader.pendingRequests removeAllObjects];
}

- (void)testPW109FreshRSSReadControlNeverCancelsWritePhase
{
    RRReadSessionDouble *writing = [RRReadSessionDouble new];
    RRFreshRSSPullControl *beforeRead = [RRFreshRSSPullControl new];
    [beforeRead cancel];
    XCTAssertFalse([beforeRead beginReadingSession:(NSURLSession *)writing]);
    [beforeRead finishSession:(NSURLSession *)writing];
    XCTAssertEqual(writing.cancellations, 0u);
    XCTAssertEqual(writing.finishes, 1u);

    RRReadSessionDouble *reading = [RRReadSessionDouble new];
    RRFreshRSSPullControl *active = [RRFreshRSSPullControl new];
    XCTAssertTrue([active beginReadingSession:(NSURLSession *)reading]);
    [active cancel]; [active cancel];
    [active finishSession:(NSURLSession *)reading];
    XCTAssertEqual(reading.cancellations, 1u);
    XCTAssertEqual(reading.finishes, 0u);
}

- (void)testPW109BackgroundExpiryDoesNotCancelSharedForegroundAndRetriesNewConsumer
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    XCTestExpectation *shared = [self expectationWithDescription:@"shared background and foreground complete"];
    shared.expectedFulfillmentCount = 2;
    [loader refreshAccountID:@"shared" backgroundOwner:@"owner1" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertNil(error); [shared fulfill];
    }];
    [loader refreshAccountID:@"shared" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertNil(error); XCTAssertEqualObjects(articles, @3); [shared fulfill];
    }];
    [loader cancelBackgroundRefreshesForOwner:@"owner1"];
    XCTAssertFalse(loader.capturedControls[@"shared"].cancelled);
    XCTAssertEqualObjects(loader.startedAccounts, (@[@"shared"]));
    loader.pendingRequests[@"shared"](nil);
    [loader.pendingRequests removeObjectForKey:@"shared"];
    [self waitForExpectationsWithTimeout:2 handler:nil];

    XCTestExpectation *cancelled = [self expectationWithDescription:@"expired exclusive background result"];
    XCTestExpectation *retried = [self expectationWithDescription:@"new foreground gets a separate refresh"];
    [loader refreshAccountID:@"exclusive" backgroundOwner:@"owner2" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertEqual(error.code, NSURLErrorCancelled); [cancelled fulfill];
    }];
    [loader cancelBackgroundRefreshesForOwner:@"owner2"];
    XCTAssertTrue(loader.capturedControls[@"exclusive"].cancelled);
    [loader refreshAccountID:@"exclusive" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertNil(error); XCTAssertEqualObjects(articles, @3); [retried fulfill];
    }];
    XCTAssertEqualObjects(loader.startedAccounts, (@[@"shared", @"exclusive"]));
    loader.pendingRequests[@"exclusive"]([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
    [loader.pendingRequests removeObjectForKey:@"exclusive"];
    dispatch_async(dispatch_get_main_queue(), ^{
        XCTAssertEqualObjects(loader.startedAccounts, (@[@"shared", @"exclusive", @"exclusive"]));
        void (^finish)(NSError *) = loader.pendingRequests[@"exclusive"];
        XCTAssertNotNil(finish);
        if (finish) finish(nil);
        [loader.pendingRequests removeObjectForKey:@"exclusive"];
    });
    [self waitForExpectationsWithTimeout:2 handler:nil];
}

- (void)testPW109ExpiredForegroundIsNotReusedByBackground
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    XCTestExpectation *old = [self expectationWithDescription:@"old foreground drains"];
    XCTestExpectation *fresh = [self expectationWithDescription:@"new background runs"];
    [loader refreshAccountID:@"stale" resultCompletion:^(NSNumber *articles, NSError *error) { [old fulfill]; }];
    XCTAssertTrue([loader hasActiveForegroundRefreshes]);
    [loader markForegroundRefreshesExpired];
    [loader refreshAccountID:@"stale" backgroundOwner:@"new-owner" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertNil(error); XCTAssertEqualObjects(articles, @3); [fresh fulfill];
    }];
    XCTAssertEqual(loader.startedAccounts.count, 1u);
    XCTAssertTrue(loader.capturedControls[@"stale"].cancelled);
    void (^late)(NSError *) = loader.pendingRequests[@"stale"];
    late([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
    dispatch_async(dispatch_get_main_queue(), ^{
        XCTAssertEqual(loader.startedAccounts.count, 2u);
        XCTAssertFalse([loader hasActiveForegroundRefreshes]);
        late(nil); // Duplicate completion must not clear the new generation.
        dispatch_async(dispatch_get_main_queue(), ^{
            XCTAssertTrue([loader isRefreshingAccountID:@"stale"]);
            loader.pendingRequests[@"stale"](nil);
        });
    });
    [self waitForExpectationsWithTimeout:3 handler:nil];
}

- (void)testPW109ExpiredDeferredOwnerDoesNotStartLater
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    XCTestExpectation *old = [self expectationWithDescription:@"old drained"];
    XCTestExpectation *expired = [self expectationWithDescription:@"deferred owner cancelled"];
    [loader refreshAccountID:@"stale" resultCompletion:^(NSNumber *articles, NSError *error) { [old fulfill]; }];
    [loader markForegroundRefreshesExpired];
    [loader refreshAccountID:@"stale" backgroundOwner:@"expired-owner" resultCompletion:^(NSNumber *articles, NSError *error) {
        XCTAssertEqual(error.code, NSURLErrorCancelled); [expired fulfill];
    }];
    [loader cancelBackgroundRefreshesForOwner:@"expired-owner"];
    loader.pendingRequests[@"stale"](nil);
    [self waitForExpectationsWithTimeout:3 handler:nil];
    XCTAssertEqual(loader.startedAccounts.count, 1u);
}

- (void)testOPMLRefreshRunsAfterAnInFlightLocalRefresh
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    __block BOOL changedSubscriptions = NO;
    XCTestExpectation *imported = [self expectationWithDescription:@"Imported feeds receive their own refresh"];
    [loader refreshAccountID:@"local" completion:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            XCTAssertTrue(changedSubscriptions);
            XCTAssertEqualObjects(loader.startedAccounts, (@[@"local", @"local"]));
            void (^finishImportRefresh)(NSError *) = loader.pendingRequests[@"local"];
            [loader.pendingRequests removeAllObjects];
            if (finishImportRefresh) finishImportRefresh(nil);
        });
    }];
    [loader refreshLocalAccountAfterImport:^(NSError *error) {
        XCTAssertNil(error);
        [imported fulfill];
    }];
    [loader performAfterLocalRefresh:^{
        XCTAssertEqualObjects(loader.startedAccounts, (@[@"local"]));
        changedSubscriptions = YES;
    }];
    XCTAssertFalse(changedSubscriptions);
    XCTAssertEqualObjects(loader.startedAccounts, (@[@"local"]));
    void (^finishFirstRefresh)(NSError *) = loader.pendingRequests[@"local"];
    [loader.pendingRequests removeAllObjects];
    finishFirstRefresh(nil);
    [self waitForExpectationsWithTimeout:2 handler:nil];
}

- (void)testReaderBundleContainsEnglishAndSimplifiedChinese
{
    NSDictionary<NSString *, NSArray<NSString *> *> *expected = @{
        @"en": @[@"Settings", @"Show Article Thumbnails"],
        @"zh-Hans": @[@"设置", @"显示文章缩略图"],
    };
    NSBundle *app = NSBundle.mainBundle;
    XCTAssertEqualObjects(app.developmentLocalization, @"en");
    for (NSString *language in expected) {
        NSString *path = [app pathForResource:language ofType:@"lproj"];
        XCTAssertNotNil(path);
        if (!path) continue;
        NSBundle *resources = [NSBundle bundleWithPath:path];
        XCTAssertEqualObjects([resources localizedStringForKey:@"reader.settings" value:nil table:nil], expected[language][0]);
        XCTAssertEqualObjects([resources localizedStringForKey:@"reader.list.show-thumbnails" value:nil table:nil], expected[language][1]);
        XCTAssertNotEqualObjects([resources localizedStringForKey:@"NSCameraUsageDescription" value:nil table:@"InfoPlist"], @"NSCameraUsageDescription");
    }
}

- (void)testArticleFallsBackToSummaryAndRejectsUnavailableOriginalLinks
{
    RRFeedArticleModel *article = [RRFeedArticleModel new];
    article.content = @"<p>&nbsp;<br></p>";
    article.summary = @"<p>摘要</p>";
    BOOL usesSummary = NO;
    XCTAssertEqualObjects([article readableHTMLUsingSummary:&usesSummary], article.summary);
    XCTAssertTrue(usesSummary);

    article.content = @"<img src='https://example.com/illustration.png' alt=''>";
    XCTAssertEqualObjects([article readableHTMLUsingSummary:&usesSummary], article.content);
    XCTAssertFalse(usesSummary);

    article.content = @"<!-- 空 -->";
    article.summary = @"<p> </p>";
    XCTAssertNil([article readableHTMLUsingSummary:&usesSummary]);
    XCTAssertFalse(usesSummary);
    XCTAssertNil([RRFeedArticleModel webURLForLink:nil]);
    XCTAssertNil([RRFeedArticleModel webURLForLink:@"https:///missing-host"]);
    XCTAssertNil([RRFeedArticleModel webURLForLink:@"file:///example.html"]);
    XCTAssertEqualObjects([RRFeedArticleModel webURLForLink:@" //example.com/article "].absoluteString, @"https://example.com/article");
}

- (RRFreshRSSService *)freshRSSServiceWithHandler:(void (^)(NSURLProtocol *))handler
{
    RRFreshRSSRequestHandler = [handler copy];
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.protocolClasses = @[RRFreshRSSTestProtocol.class];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    RRFreshRSSService *service = [RRFreshRSSService new];
    [service setBaseURL:[NSURL URLWithString:@"https://example.com/api/greader.php"]];
    [service setSession:session];
    [self addTeardownBlock:^{
        [session invalidateAndCancel];
        RRFreshRSSRequestHandler = nil;
    }];
    return service;
}

- (void)testFreshRSSSubscriptionListAndEditUseDifferentResponseFormats
{
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        BOOL editing = [request.request.URL.path hasSuffix:@"/subscription/edit"];
        XCTAssertEqualObjects(request.request.HTTPMethod, editing ? @"POST" : @"GET");
        [RRFreshRSSTestProtocol respondTo:request body:editing ? @"OK" : @"{\"subscriptions\":[]}"];
    }];
    XCTestExpectation *edited = [self expectationWithDescription:@"Plain-text subscription edit"];
    [service requestPath:@"reader/api/0/subscription/edit" form:@{@"ac": @"edit", @"s": @"feed/52"} completion:^(id body, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqualObjects(body, @"OK");
        [edited fulfill];
    }];
    XCTestExpectation *listed = [self expectationWithDescription:@"JSON subscription list"];
    [service requestPath:@"reader/api/0/subscription/list?output=json" form:nil completion:^(id body, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqualObjects(body, (@{@"subscriptions": @[]}));
        [listed fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
}

- (void)testLocalOPMLImportSavesFoldersAndDeduplicatesWithoutNetwork
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *remote = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [remote setValuesForKeysWithDictionary:@{@"uuid": @"remote", @"kind": @"feedbin"}];
    NSManagedObject *remoteFeed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [remoteFeed setValuesForKeysWithDictionary:@{@"account": remote, @"url": [NSURL URLWithString:@"https://example.com/feed"]}];

    OPMLOutline *feed = [OPMLOutline new];
    feed.title = @"Offline source";
    feed.xmlUrl = @"https://example.com/feed";
    OPMLOutline *duplicate = [OPMLOutline new];
    duplicate.xmlUrl = @"https://EXAMPLE.COM/feed#alternate";
    OPMLOutline *invalid = [OPMLOutline new];
    invalid.xmlUrl = @"ftp://example.com/feed";
    OPMLOutline *subfolder = [OPMLOutline new];
    subfolder.text = @"News";
    subfolder.subOutlines = @[feed, invalid];
    OPMLOutline *folder = [OPMLOutline new];
    folder.text = @"Tech";
    folder.subOutlines = @[duplicate, subfolder];
    NSError *error = nil;
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[folder] inContext:context error:&error]);
    XCTAssertNil(error);
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[folder] inContext:context error:&error]);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1);
    XCTAssertEqualObjects([[local valueForKey:@"hubs"] valueForKey:@"title"], ([NSSet setWithArray:@[@"Tech", @"Tech / News"]]));
    NSManagedObject *localFeed = [[local valueForKey:@"feeds"] anyObject];
    XCTAssertEqual([[localFeed valueForKey:@"hub"] count], 2);
    XCTAssertEqual([[remote valueForKey:@"feeds"] count], 1);
    XCTAssertEqual([[remoteFeed valueForKey:@"hub"] count], 0);

    NSURL *fileURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pageswell-round-trip.opml"]];
    OPMLDocument *exported = [[OPMLDocument alloc] initWithFileURL:fileURL];
    exported.outlines = [OPMLDocument outlinesForFeeds:@[localFeed] folders:[[local valueForKey:@"hubs"] allObjects]];
    NSData *contents = [exported contentsForType:@"public.xml" error:&error];
    XCTAssertNotNil(contents);
    OPMLDocument *loaded = [[OPMLDocument alloc] initWithFileURL:fileURL];
    XCTAssertTrue([loaded loadFromContents:contents ofType:@"public.xml" error:&error]);
    XCTAssertEqual(loaded.outlines.count, 2);
    for (OPMLOutline *group in loaded.outlines) {
        XCTAssertEqual(group.subOutlines.count, 1);
        XCTAssertEqualObjects(group.subOutlines.firstObject.xmlUrl, @"https://example.com/feed");
    }
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:loaded.outlines inContext:context error:&error]);
    XCTAssertEqual([[localFeed valueForKey:@"hub"] count], 2);

    XCTAssertFalse([RRAccountStore importLocalOPMLOutlines:@[invalid] inContext:context error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1);
}

- (void)testLocalOPMLEmptyFoldersRoundTripAndAccountIsolation
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *remote = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [remote setValuesForKeysWithDictionary:@{@"uuid": @"remote", @"kind": @"feedbin"}];
    NSManagedObject *remoteHub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [remoteHub setValuesForKeysWithDictionary:@{@"account": remote, @"title": @"Empty"}];
    XCTAssertTrue([context save:&error]);

    OPMLOutline *empty = [OPMLOutline new];
    empty.title = @"Empty";
    OPMLOutline *nestedEmpty = [OPMLOutline new];
    nestedEmpty.text = @"Nested";
    OPMLOutline *parent = [OPMLOutline new];
    parent.text = @"Parent";
    parent.subOutlines = @[nestedEmpty];
    OPMLOutline *feed = [OPMLOutline new];
    feed.title = @"Actual RSS";
    feed.xmlUrl = @"https://example.com/rss";
    NSArray<OPMLOutline *> *initialOutlines = @[empty, parent, feed];
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:initialOutlines inContext:context error:&error]);
    XCTAssertNil(error);
    NSSet *expected = [NSSet setWithArray:@[@"Empty", @"Parent", @"Parent / Nested"]];
    XCTAssertEqualObjects([[local valueForKey:@"hubs"] valueForKey:@"title"], expected);
    XCTAssertEqual([[remote valueForKey:@"hubs"] count], 1u);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1u);
    NSManagedObject *preservedEmpty = [[local valueForKey:@"hubs"] filteredSetUsingPredicate:[NSPredicate predicateWithFormat:@"title == %@", @"Empty"]].anyObject;
    NSString *stableID = [preservedEmpty valueForKey:@"uuid"];
    XCTAssertNotNil(stableID);

    NSMutableArray<OPMLOutline *> *outlines = [OPMLDocument outlinesForFeeds:[[local valueForKey:@"feeds"] allObjects]
                                                                       folders:[[local valueForKey:@"hubs"] allObjects]];
    OPMLDocument *exported = [[OPMLDocument alloc] initWithFileURL:[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pw-opml-empty-fixture.opml"]]];
    exported.outlines = outlines;
    NSData *contents = [exported contentsForType:@"public.xml" error:&error];
    XCTAssertNotNil(contents);
    OPMLDocument *loaded = [[OPMLDocument alloc] initWithFileURL:exported.fileURL];
    XCTAssertTrue([loaded loadFromContents:contents ofType:@"public.xml" error:&error]);
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:loaded.outlines inContext:context error:&error]);
    XCTAssertEqualObjects([[local valueForKey:@"hubs"] valueForKey:@"title"], expected);
    XCTAssertEqualObjects([preservedEmpty valueForKey:@"uuid"], stableID);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[remote valueForKey:@"hubs"] count], 1u);

    // A file containing only folders must also be accepted, without inventing subscriptions.
    OPMLOutline *onlyFolder = [OPMLOutline new];
    onlyFolder.text = @"Empty only";
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[onlyFolder] inContext:context error:&error]);
    XCTAssertTrue([[[local valueForKey:@"hubs"] valueForKey:@"title"] containsObject:@"Empty only"]);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1u);
}

- (void)testRemovingAccountsKeepsUnrelatedDataAndTheLocalSeed
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSDictionary *kinds = @{@"local": @"local", @"remove": @"freshrss", @"keep": @"feedbin"};
    for (NSString *accountID in kinds) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid": accountID, @"kind": kinds[accountID]}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:account forKey:@"account"];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"feed": feed, @"liked": @YES}];
        NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
        [folder setValue:account forKey:@"account"];
        if ([accountID isEqualToString:@"local"]) continue;
        NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        [action setValue:accountID forKey:@"accountID"];
    }
    XCTAssertTrue([context save:nil]);
    NSError *error = nil;
    XCTAssertNil([RRAccountStore deleteOnlineAccountWithID:@"local" inContext:context error:&error]);
    XCTAssertNotNil(error);
    error = nil;
    XCTAssertEqualObjects([RRAccountStore deleteOnlineAccountWithID:@"remove" inContext:context error:&error], @"freshrss");
    XCTAssertNil(error);
    NSDictionary *scopes = @{@"ReaderAccount": @"uuid", @"EntityFeedInfo": @"account.uuid",
                             @"EntityFeedArticle": @"feed.account.uuid", @"EntityHub": @"account.uuid",
                             @"ReaderPendingAction": @"accountID"};
    for (NSString *entity in scopes) {
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
        request.predicate = [NSPredicate predicateWithFormat:@"%K == %@", scopes[entity], @"remove"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 0);
        request.predicate = nil;
        XCTAssertEqual([context countForFetchRequest:request error:nil], [entity isEqual:@"ReaderPendingAction"] ? 1 : 2);
    }
    NSFetchRequest *localFeeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    localFeeds.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", @"local"];
    NSManagedObject *existingFeed = [[context executeFetchRequest:localFeeds error:&error] firstObject];
    NSManagedObject *extraFeed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [extraFeed setValue:[existingFeed valueForKey:@"account"] forKey:@"account"];
    NSManagedObject *extraArticle = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [extraArticle setValue:extraFeed forKey:@"feed"];
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRAccountStore deleteLocalFeedID:extraFeed.objectID inContext:context error:&error]);
    XCTAssertNil(error);
    XCTAssertEqualObjects([context executeFetchRequest:localFeeds error:&error], @[existingFeed]);
    NSFetchRequest *orphanedArticles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    orphanedArticles.predicate = [NSPredicate predicateWithFormat:@"feed == nil"];
    XCTAssertEqual([context countForFetchRequest:orphanedArticles error:&error], 0);
    XCTAssertEqualObjects([RRAccountStore deleteAccountDataWithID:@"local" kinds:@[@"local"] inContext:context error:&error], @"local");
    XCTAssertNil(error);
    for (NSString *entity in scopes) {
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
        request.predicate = [NSPredicate predicateWithFormat:@"%K == %@", scopes[entity], @"local"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], [entity isEqualToString:@"ReaderAccount"] ? 1 : 0);
        request.predicate = [NSPredicate predicateWithFormat:@"%K == %@", scopes[entity], @"keep"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 1);
    }
}

- (void)testListThumbnailChoosesAUsableImageFromTheFeed
{
    NSString *content = @"<img width='1' src='https://example.com/pixel.png'>"
        "<IMG alt='5 > 3' src='data:image/gif;base64,R0lGODlh' data-src='../cover.jpg?one=1&amp;two=2'>";
    NSURL *image = [RRFeedArticleModel thumbnailURLForContent:content summary:nil enclosures:nil
                                                 articleLink:@"https://example.com/news/story/"];
    XCTAssertEqualObjects(image.absoluteString, @"https://example.com/news/cover.jpg?one=1&two=2");

    image = [RRFeedArticleModel thumbnailURLForContent:@"<img src='file:///tmp/picture.png'>"
                                             summary:@"<img src=//example.com/summary.png>" enclosures:nil articleLink:nil];
    XCTAssertEqualObjects(image.absoluteString, @"https://example.com/summary.png");

    NSArray *enclosures = @[@{@"type": @"audio/mpeg", @"url": @"https://example.com/audio.mp3"},
                            @{@"type": @"image/jpeg", @"url": @"/enclosure.jpg"}];
    image = [RRFeedArticleModel thumbnailURLForContent:@"<p>Only text</p>" summary:nil enclosures:enclosures
                                         articleLink:@"https://example.com/news"];
    XCTAssertEqualObjects(image.absoluteString, @"https://example.com/enclosure.jpg");
    XCTAssertNil([RRFeedArticleModel thumbnailURLForContent:@"<p>Only text</p>" summary:nil enclosures:nil articleLink:nil]);
}

- (RRFeedArticleModel *)rr_thumbnailArticleWithURL:(NSURL *)url
{
    RRFeedArticleModel *article = [RRFeedArticleModel new];
    article.content = url ? [NSString stringWithFormat:@"<img src='%@'>", url.absoluteString] : @"<p>Only text</p>";
    return article;
}

- (NSURL *)rr_uniqueThumbnailURL
{
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.png", NSUUID.UUID.UUIDString]];
}

- (UIImage *)rr_thumbnailTestImage
{
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(16, 16)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextSetFillColorWithColor(context.CGContext, UIColor.blueColor.CGColor);
        CGContextFillRect(context.CGContext, CGRectMake(0, 0, 16, 16));
    }];
}

- (RRThumbnailCellDouble *)rr_thumbnailCellFixture
{
    RRThumbnailCellDouble *cell = [[RRThumbnailCellDouble alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"thumbnail-test"];
    UIImageView *thumbnail = [UIImageView new];
    thumbnail.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *title = [UILabel new];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *summary = [UILabel new];
    summary.translatesAutoresizingMaskIntoConstraints = NO;
    for (UIView *view in @[thumbnail, title, summary]) [cell.contentView addSubview:view];
    NSLayoutConstraint *titleTrailing = [title.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-4];
    NSLayoutConstraint *summaryTrailing = [summary.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-4];
    [NSLayoutConstraint activateConstraints:@[titleTrailing, summaryTrailing]];
    [cell setValue:thumbnail forKey:@"articleThumbnail"];
    [cell setValue:titleTrailing forKey:@"thumbnailTitleTrailing"];
    [cell setValue:summaryTrailing forKey:@"thumbnailSummaryTrailing"];
    [cell setValue:[thumbnail.bottomAnchor constraintLessThanOrEqualToAnchor:cell.contentView.bottomAnchor constant:-10] forKey:@"thumbnailFitsRow"];
    return cell;
}

- (void)testThumbnailStableLateImageAndRepeatedBinding
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:RRReaderShowsArticleThumbnailsKey];
    [defaults setBool:YES forKey:RRReaderShowsArticleThumbnailsKey];
    @try {
        RRThumbnailCellDouble *cell = [self rr_thumbnailCellFixture];
        NSURL *url = [self rr_uniqueThumbnailURL];
        RRFeedArticleModel *article = [self rr_thumbnailArticleWithURL:url];
        [cell updateThumbnailForArticle:article];
        UIImageView *view = [cell valueForKey:@"articleThumbnail"];
        NSLayoutConstraint *title = [cell valueForKey:@"thumbnailTitleTrailing"];
        NSLayoutConstraint *summary = [cell valueForKey:@"thumbnailSummaryTrailing"];
        NSLayoutConstraint *bottom = [cell valueForKey:@"thumbnailFitsRow"];
        XCTAssertFalse(view.hidden);
        XCTAssertEqual(title.constant, -70);
        XCTAssertEqual(summary.constant, -70);
        XCTAssertTrue(bottom.active);
        XCTAssertEqual(cell.requests, 1u);
        [cell updateThumbnailForArticle:article];
        XCTAssertEqual(cell.requests, 1u);
        UIImage *image = [self rr_thumbnailTestImage];
        [cell finishArticleThumbnailForURL:url generation:cell.requestedGeneration image:image error:nil];
        XCTAssertEqual(view.image, image);
        XCTAssertEqual(title.constant, -70);
        XCTAssertEqual(summary.constant, -70);
        XCTAssertTrue(bottom.active);
        [cell updateThumbnailForArticle:article];
        XCTAssertEqual(view.image, image);
        XCTAssertEqual(cell.requests, 1u);
        [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:nil]];
        XCTAssertTrue(view.hidden);
        XCTAssertNil(view.image);
        XCTAssertEqual(title.constant, -4);
        XCTAssertEqual(summary.constant, -4);
        XCTAssertFalse(bottom.active);
    } @finally {
        if (previous) [defaults setObject:previous forKey:RRReaderShowsArticleThumbnailsKey];
        else [defaults removeObjectForKey:RRReaderShowsArticleThumbnailsKey];
    }
}

- (void)testThumbnailStableFailureReuseAndStaleCompletion
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:RRReaderShowsArticleThumbnailsKey];
    [defaults setBool:YES forKey:RRReaderShowsArticleThumbnailsKey];
    @try {
        RRThumbnailCellDouble *cell = [self rr_thumbnailCellFixture];
        NSURL *url = [self rr_uniqueThumbnailURL];
        RRFeedArticleModel *article = [self rr_thumbnailArticleWithURL:url];
        [cell updateThumbnailForArticle:article];
        NSUInteger oldGeneration = cell.requestedGeneration;
        UIImageView *view = [cell valueForKey:@"articleThumbnail"];
        NSLayoutConstraint *title = [cell valueForKey:@"thumbnailTitleTrailing"];
        NSError *decode = [NSError errorWithDomain:SDWebImageErrorDomain code:0 userInfo:nil];
        [cell finishArticleThumbnailForURL:url generation:oldGeneration image:nil error:decode];
        XCTAssertTrue([RRFeedArticleCell thumbnailUnavailableForURL:url]);
        XCTAssertFalse(view.hidden);
        XCTAssertEqual(title.constant, -70);
        [cell updateThumbnailForArticle:article];
        XCTAssertEqual(title.constant, -70);
        [cell prepareForReuse];
        [cell updateThumbnailForArticle:article];
        XCTAssertTrue(view.hidden);
        XCTAssertEqual(title.constant, -4);
        XCTAssertEqual(cell.requests, 1u);
        [cell finishArticleThumbnailForURL:url generation:oldGeneration image:[self rr_thumbnailTestImage] error:nil];
        XCTAssertNil(view.image);
        XCTAssertTrue([RRFeedArticleCell thumbnailUnavailableForURL:url]);
        NSURL *next = [self rr_uniqueThumbnailURL];
        [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:next]];
        NSUInteger secondGeneration = cell.requestedGeneration;
        [cell prepareForReuse];
        [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:next]];
        [cell finishArticleThumbnailForURL:next generation:secondGeneration image:[self rr_thumbnailTestImage] error:nil];
        XCTAssertNil(view.image);
        NSError *timeout = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
        [cell finishArticleThumbnailForURL:next generation:cell.requestedGeneration image:nil error:timeout];
        XCTAssertFalse([RRFeedArticleCell thumbnailUnavailableForURL:next]);
        XCTAssertEqual(title.constant, -70);
        [cell prepareForReuse];
        [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:next]];
        XCTAssertEqual(cell.requests, 4u);
        XCTAssertFalse(view.hidden);
    } @finally {
        if (previous) [defaults setObject:previous forKey:RRReaderShowsArticleThumbnailsKey];
        else [defaults removeObjectForKey:RRReaderShowsArticleThumbnailsKey];
    }
}

- (void)testThumbnailStableMemoryHitInBothListNibs
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:RRReaderShowsArticleThumbnailsKey];
    [defaults setBool:YES forKey:RRReaderShowsArticleThumbnailsKey];
    NSURL *url = [self rr_uniqueThumbnailURL];
    UIImage *image = [self rr_thumbnailTestImage];
    SDWebImageManager *manager = SDWebImageManager.sharedManager;
    NSString *key = [manager cacheKeyForURL:url];
    [manager.imageCache storeImage:image forKey:key toDisk:NO completion:nil];
    @try {
        for (NSString *nib in @[@"RRFeedArticleCell2", @"RRFeedArticleCell3"]) {
            RRFeedArticleCell *cell = [[NSBundle.mainBundle loadNibNamed:nib owner:nil options:nil] firstObject];
            XCTAssertTrue([cell isKindOfClass:RRFeedArticleCell.class]);
            [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:url]];
            UIImageView *view = [cell valueForKey:@"articleThumbnail"];
            NSLayoutConstraint *title = [cell valueForKey:@"thumbnailTitleTrailing"];
            XCTAssertFalse(view.hidden);
            XCTAssertEqual(view.image, image);
            XCTAssertEqual(title.constant, -70);
            [cell updateThumbnailForArticle:[self rr_thumbnailArticleWithURL:nil]];
            XCTAssertTrue(view.hidden);
            XCTAssertEqual(title.constant, -4);
        }
    } @finally {
        [manager.imageCache removeImageForKey:key fromDisk:NO withCompletion:nil];
        if (previous) [defaults setObject:previous forKey:RRReaderShowsArticleThumbnailsKey];
        else [defaults removeObjectForKey:RRReaderShowsArticleThumbnailsKey];
    }
}

- (void)testThumbnailStableMetadataTracksArticleEditsAndPreference
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:RRReaderShowsArticleThumbnailsKey];
    [defaults setBool:YES forKey:RRReaderShowsArticleThumbnailsKey];
    @try {
        NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
        NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
        NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
        XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
        NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
        context.persistentStoreCoordinator = coordinator;
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValue:@"<p>No image</p>" forKey:@"content"];
        XCTAssertNil([RRFeedArticleCell thumbnailURLForArticle:article]);
        NSURL *url = [self rr_uniqueThumbnailURL];
        [article setValue:[NSString stringWithFormat:@"<img src='%@'>", url.absoluteString] forKey:@"content"];
        XCTAssertEqualObjects([RRFeedArticleCell thumbnailURLForArticle:article], url);
        XCTAssertEqualObjects([RRFeedArticleCell thumbnailURLForArticle:article], url);
        [defaults setBool:NO forKey:RRReaderShowsArticleThumbnailsKey];
        XCTAssertNil([RRFeedArticleCell thumbnailURLForArticle:article]);
        [defaults setBool:YES forKey:RRReaderShowsArticleThumbnailsKey];
        XCTAssertEqualObjects([RRFeedArticleCell thumbnailURLForArticle:article], url);
        [article setValue:@"<p>No image</p>" forKey:@"content"];
        XCTAssertNil([RRFeedArticleCell thumbnailURLForArticle:article]);
    } @finally {
        if (previous) [defaults setObject:previous forKey:RRReaderShowsArticleThumbnailsKey];
        else [defaults removeObjectForKey:RRReaderShowsArticleThumbnailsKey];
    }
}

- (void)testThumbnailStablePrefetchBoundAndCancellation
{
    RRThumbnailOutputDouble *output = [RRThumbnailOutputDouble new];
    XCTAssertEqual(output.tableview.prefetchDataSource, output);
    NSURL *url = [self rr_uniqueThumbnailURL];
    NSIndexPath *first = [NSIndexPath indexPathForRow:0 inSection:0];
    [output prefetchThumbnailURL:url atIndexPath:first];
    [output prefetchThumbnailURL:url atIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
    XCTAssertEqual(output.requests.count, 1u);
    for (NSInteger row = 2; row < 10; row++) {
        [output prefetchThumbnailURL:[self rr_uniqueThumbnailURL] atIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    }
    XCTAssertEqual(output.requests.count, 4u);
    RRThumbnailOperationDouble *old = output.requests.firstObject;
    [(id<UITableViewDataSourcePrefetching>)output tableView:output.tableview cancelPrefetchingForRowsAtIndexPaths:@[first]];
    XCTAssertTrue(old.cancelled);
    [output prefetchThumbnailURL:url atIndexPath:first];
    XCTAssertEqual(output.requests.count, 5u);
    old.completion(nil, nil, [NSError errorWithDomain:SDWebImageErrorDomain code:0 userInfo:nil], SDImageCacheTypeNone, YES, url);
    XCTAssertFalse([RRFeedArticleCell thumbnailUnavailableForURL:url]);
    XCTAssertEqual([[output valueForKey:@"thumbnailPrefetches"] count], 4u);
    RRThumbnailOperationDouble *new = output.requests.lastObject;
    new.completion([self rr_thumbnailTestImage], nil, nil, SDImageCacheTypeNone, YES, url);
    XCTAssertEqual([[output valueForKey:@"thumbnailPrefetches"] count], 3u);
    [output cancelThumbnailPrefetches];
    XCTAssertEqual([[output valueForKey:@"thumbnailPrefetches"] count], 0u);
    for (NSUInteger i = 1; i < 4; i++) XCTAssertTrue(output.requests[i].cancelled);
}

- (void)testFreshRSSRetriesOfflineActionAndKeepsNewerChangeDuringWrite
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
    [action setValuesForKeysWithDictionary:@{@"uuid": @"action", @"accountID": @"fresh-test", @"articleRemoteID": @"1", @"kind": @"liked", @"desiredValue": @YES, @"createdAt": NSDate.date}];
    XCTAssertTrue([context save:nil]);
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    __block NSUInteger attempts = 0;
    __block NSUInteger tokens = 0;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        if ([request.request.URL.path hasSuffix:@"/token"]) {
            tokens++;
            [RRFreshRSSTestProtocol respondTo:request body:@"test-token"];
            return;
        }
        XCTAssertTrue([request.request.URL.path hasSuffix:@"/edit-tag"]);
        XCTAssertEqualObjects(request.request.HTTPMethod, @"POST");
        attempts++;
        if (attempts == 1) {
            [request.client URLProtocol:request didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
            return;
        }
        [context performBlockAndWait:^{
            XCTAssertEqual([context countForFetchRequest:actions error:nil], 1);
            XCTAssertEqualObjects([action valueForKey:@"desiredValue"], attempts == 2 ? @YES : @NO);
            if (attempts == 2) {
                [action setValue:@NO forKey:@"desiredValue"];
                XCTAssertTrue([context save:nil]);
            }
        }];
        [RRFreshRSSTestProtocol respondTo:request body:@"OK"];
    }];
    XCTestExpectation *offline = [self expectationWithDescription:@"Keep pending action when offline"];
    [RRFreshRSSService flushPendingForAccountID:@"fresh-test" service:service inContext:context completion:^(NSError *error) {
        XCTAssertEqual(error.code, NSURLErrorNotConnectedToInternet);
        [offline fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 1);
    XCTestExpectation *retried = [self expectationWithDescription:@"Apply newer change after retry"];
    [RRFreshRSSService flushPendingForAccountID:@"fresh-test" service:service inContext:context completion:^(NSError *error) {
        XCTAssertNil(error);
        [retried fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual(attempts, 3);
    XCTAssertEqual(tokens, 2);
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 0);
}

- (void)testFreshRSSRetriesOneInterruptedRead
{
    __block NSUInteger attempts = 0;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        attempts++;
        if (attempts == 1) {
            [request.client URLProtocol:request didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
        } else {
            [RRFreshRSSTestProtocol respondTo:request body:@"{\"subscriptions\":[]}"];
        }
    }];
    XCTestExpectation *retried = [self expectationWithDescription:@"Recover an interrupted read"];
    [service requestPath:@"reader/api/0/subscription/list?output=json" form:nil completion:^(id response, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqualObjects(response, (@{@"subscriptions": @[]}));
        [retried fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual(attempts, 2);
}

- (void)testFreshRSSBatchesQueuedChangesAndRetainsUnacknowledgedBatch
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    for (NSUInteger index = 1; index <= 103; index++) {
        NSString *identifier = [@(index) stringValue];
        NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        [action setValuesForKeysWithDictionary:@{@"uuid": identifier, @"accountID": @"batch-test", @"articleRemoteID": identifier,
            @"kind": @"readed", @"desiredValue": @YES, @"createdAt": [NSDate dateWithTimeIntervalSince1970:index]}];
    }
    XCTAssertTrue([context save:nil]);
    __block NSUInteger tokens = 0;
    __block NSUInteger batches = 0;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        if ([request.request.URL.path hasSuffix:@"/token"]) {
            tokens++;
            [RRFreshRSSTestProtocol respondTo:request body:@"batch-token"];
            return;
        }
        XCTAssertTrue([request.request.URL.path hasSuffix:@"/edit-tag"]);
        batches++;
        XCTAssertEqualObjects(request.request.HTTPMethod, @"POST");
        NSData *data = request.request.HTTPBody;
        if (!data && request.request.HTTPBodyStream) {
            NSInputStream *stream = request.request.HTTPBodyStream;
            NSMutableData *body = [NSMutableData data];
            [stream open];
            uint8_t buffer[1024];
            NSInteger count;
            while ((count = [stream read:buffer maxLength:sizeof(buffer)]) > 0) [body appendBytes:buffer length:count];
            [stream close];
            data = body;
        }
        NSString *body = [[NSString alloc] initWithData:data ?: NSData.data encoding:NSUTF8StringEncoding];
        NSArray<NSString *> *fields = [body componentsSeparatedByString:@"&"];
        NSArray *ids = [fields filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH %@", @"i="]];
        XCTAssertEqual(ids.count, batches == 1 ? 100 : 3);
        XCTAssertEqual([NSSet setWithArray:ids].count, ids.count);
        XCTAssertTrue([fields containsObject:@"T=batch-token"]);
        if (batches == 1) [RRFreshRSSTestProtocol respondTo:request body:@"OK"];
        else [request.client URLProtocol:request didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
    }];
    XCTestExpectation *finished = [self expectationWithDescription:@"Preserve only the unacknowledged batch"];
    [RRFreshRSSService flushPendingForAccountID:@"batch-test" service:service inContext:context completion:^(NSError *error) {
        XCTAssertEqual(error.code, NSURLErrorNetworkConnectionLost);
        [finished fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual(tokens, 1);
    XCTAssertEqual(batches, 2);
    NSFetchRequest *pending = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    XCTAssertEqual([context countForFetchRequest:pending error:nil], 3);
}

- (void)testAccountArticleFiltersStayWithinTheSelectedAccount
{
    NSDictionary *selected = @{@"feed": @{@"account": @{@"uuid": @"selected"}}, @"readed": @NO, @"liked": @YES, @"readlater": @YES};
    NSDictionary *other = @{@"feed": @{@"account": @{@"uuid": @"other"}}, @"readed": @NO, @"liked": @YES, @"readlater": @YES};
    NSDictionary *read = @{@"feed": @{@"account": @{@"uuid": @"selected"}}, @"readed": @YES, @"liked": @NO, @"readlater": @NO};
    RRReadStyle *style = [[RRReadStyle alloc] init];
    style.accountID = @"selected";
    XCTAssertTrue([[style predicate] evaluateWithObject:selected]);
    XCTAssertTrue([[style predicate] evaluateWithObject:read]);
    XCTAssertFalse([[style predicate] evaluateWithObject:other]);
    style.onlyUnread = YES;
    XCTAssertTrue([[style predicate] evaluateWithObject:selected]);
    XCTAssertFalse([[style predicate] evaluateWithObject:read]);
    style.onlyUnread = NO;
    style.liked = YES;
    XCTAssertTrue([[style predicate] evaluateWithObject:selected]);
    XCTAssertFalse([[style predicate] evaluateWithObject:read]);
    XCTAssertFalse([[style predicate] evaluateWithObject:other]);
    style.liked = NO;
    style.readlater = YES;
    XCTAssertTrue([[style predicate] evaluateWithObject:selected]);
    XCTAssertFalse([[style predicate] evaluateWithObject:read]);
    XCTAssertFalse([[style predicate] evaluateWithObject:other]);
}

- (void)testAccountArticleSearchCombinesLiteralTermsWithTheActiveFilter
{
    NSDictionary *accountFeed = @{@"account": @{@"uuid": @"selected"}};
    NSDictionary *otherFeed = @{@"account": @{@"uuid": @"other"}};
    NSDictionary *match = @{@"feed": accountFeed, @"liked": @YES, @"title": @"Café", @"summary": @"A user's note"};
    NSDictionary *unstarred = @{@"feed": accountFeed, @"liked": @NO, @"title": @"Café", @"summary": @"A user's note"};
    NSDictionary *otherAccount = @{@"feed": otherFeed, @"liked": @YES, @"title": @"Café", @"summary": @"A user's note"};
    RRReadStyle *style = [RRReadStyle new];
    style.accountID = @"selected";
    style.liked = YES;
    style.articleSearchQuery = @"cafe  user's";

    NSPredicate *search = [style predicate];
    XCTAssertTrue([search evaluateWithObject:match]);
    XCTAssertFalse([search evaluateWithObject:unstarred]);
    XCTAssertFalse([search evaluateWithObject:otherAccount]);
    style.articleSearchQuery = @"cafe missing";
    XCTAssertFalse([[style predicate] evaluateWithObject:match]);
}

- (void)testArticleSearchEmptyStateDoesNotCreateARefreshButton
{
    RRListEmpty *empty = [RRListEmpty new];
    UIScrollView *scrollView = [UIScrollView new];
    empty.searching = YES;
    XCTAssertNil([empty buttonTitleForEmptyDataSet:scrollView forState:UIControlStateNormal]);
    empty.searching = NO;
    XCTAssertGreaterThan([empty buttonTitleForEmptyDataSet:scrollView forState:UIControlStateNormal].length, 0);
}

- (void)testFreshRSSImportAndQueuedState
{
    XCTAssertNil([RRFreshRSSService validatedURL:@"http://example.com/api/greader.php"]);
    XCTAssertEqualObjects([RRFreshRSSService validatedURL:@"https://example.com/api/greader.php"].absoluteString, @"https://example.com/api/greader.php");
    XCTAssertNil([RRFreshRSSService validatedURL:@"https://example.com/greader.php"]);
    XCTAssertNil([RRFreshRSSService validatedURL:@"https://example.com/api/greader.php?output=json"]);
    XCTAssertNotNil([RRFreshRSSService validatedURL:@"https://example.com/freshrss/api/greader.php"]);

    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValue:@"fresh-test" forKey:@"uuid"];
    [account setValue:@"freshrss" forKey:@"kind"];
    NSArray *subs = @[@{@"id": @"feed/52", @"url": @"https://example.com/rss", @"title": @"测试源", @"categories": @[@{@"id": @"user/-/label/Tech", @"label": @"技术"}]}];
    NSArray *items = @[@{@"id": @"tag:google.com,2005:reader/item/0000000000000001", @"origin": @{@"streamId": @"feed/52"}, @"title": @"测试文章", @"published": @1794996000, @"categories": @[@"user/-/state/com.google/starred"], @"summary": @{@"content": @"内容"}}];
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:1794996000];
    for (NSUInteger pass = 0; pass < 2; pass++) {
        NSDictionary *metrics = nil;
        error = [RRFreshRSSService importSubscriptions:subs items:items accountID:@"fresh-test" finalCursor:pass == 0 ? nil : cursor inContext:context pruneMissing:YES remoteFolderNames:nil metrics:&metrics];
        XCTAssertNil(error);
        XCTAssertEqualObjects(metrics[@"saved_articles"], pass == 0 ? @1 : @0);
        XCTAssertEqualObjects(metrics[@"existing_articles"], pass == 0 ? @0 : @1);
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], pass == 0 ? nil : cursor);
    }
    NSDictionary *badMetrics = nil;
    NSArray *unknown = @[
        @{@"id": @"would-insert", @"origin": @{@"streamId": @"feed/52"}, @"categories": @[]},
        @{@"id": @"unknown", @"origin": @{@"streamId": @"feed/999"}, @"categories": @[]}
    ];
    error = [RRFreshRSSService importSubscriptions:nil items:unknown accountID:@"fresh-test" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context pruneMissing:NO remoteFolderNames:nil metrics:&badMetrics];
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(badMetrics[@"inserted_articles"], @1);
    XCTAssertEqualObjects(badMetrics[@"saved_articles"], @0);
    XCTAssertEqualObjects(badMetrics[@"skipped_articles"], @1);
    XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    NSFetchRequest *hubs = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:hubs error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1);
    NSManagedObject *feed = [[context executeFetchRequest:feeds error:&error] firstObject];
    XCTAssertEqualObjects([[feed valueForKey:@"hub"] anyObject] ? [[[feed valueForKey:@"hub"] anyObject] valueForKey:@"title"] : nil, @"技术");
    NSManagedObject *article = [[context executeFetchRequest:articles error:&error] firstObject];
    XCTAssertNil([article valueForKey:@"content"]);
    XCTAssertEqualObjects([article valueForKey:@"summary"], @"内容");
    XCTAssertFalse([[article valueForKey:@"readed"] boolValue]);
    XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);
    [article setValue:@YES forKey:@"readed"];
    [RRPendingActionStore captureChangesForArticle:article];
    XCTAssertTrue([context save:&error]);
    [article setValue:@"已缓存正文" forKey:@"content"];
    XCTAssertTrue([context save:&error]);
    items = @[@{@"id": @"tag:google.com,2005:reader/item/0000000000000001", @"origin": @{@"streamId": @"feed/52"}, @"categories": @[], @"summary": @{@"content": @"更新摘要"}}];
    error = [RRFreshRSSService importSubscriptions:nil items:items accountID:@"fresh-test" finalCursor:cursor inContext:context];
    XCTAssertNil(error);
    XCTAssertTrue([[article valueForKey:@"readed"] boolValue]);
    XCTAssertFalse([[article valueForKey:@"liked"] boolValue]);
    XCTAssertEqualObjects([article valueForKey:@"content"], @"已缓存正文");
    XCTAssertEqualObjects([article valueForKey:@"summary"], @"更新摘要");
    RRFeedArticleModel *readerArticle = [RRFeedArticleModel readerModelFromArticle:article];
    XCTAssertEqualObjects(readerArticle.uuid, [article valueForKey:@"uuid"]);
    XCTAssertEqualObjects([readerArticle readableHTMLUsingSummary:nil], @"已缓存正文");
    XCTAssertEqual([RRFeedArticleModel readerModelFromArticle:readerArticle], readerArticle);
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 1);
    // Remote change to an old article must not overwrite a queued local read.
    error = [RRFreshRSSService applyReadIDs:[NSSet set] unreadIDs:[NSSet setWithObject:@"1"] starredIDs:[NSSet setWithObject:@"1"] accountID:@"fresh-test" inContext:context];
    XCTAssertNil(error);
    XCTAssertTrue([[article valueForKey:@"readed"] boolValue]);
    XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);
    error = [RRFreshRSSService applyReadIDs:[NSSet setWithObject:@"1"] unreadIDs:[NSSet set] starredIDs:[NSSet set] accountID:@"fresh-test" inContext:context];
    XCTAssertNil(error);
    XCTAssertFalse([[article valueForKey:@"liked"] boolValue]);
    // A malformed snapshot must not delete the cached feed or advance the cursor.
    error = [RRFreshRSSService importSubscriptions:@[@{}] items:@[] accountID:@"fresh-test" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
    XCTAssertNotNil(error);
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1);
    XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValue:@"local" forKey:@"uuid"];
    [local setValue:@"local" forKey:@"kind"];
    NSManagedObject *localFeed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [localFeed setValue:local forKey:@"account"];
    [localFeed setValue:[NSURL URLWithString:@"https://example.com/rss"] forKey:@"url"];
    NSManagedObject *saved = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [saved setValue:feed forKey:@"feed"];
    [saved setValue:@"saved" forKey:@"remoteID"];
    [saved setValue:@YES forKey:@"readlater"];
    XCTAssertTrue([context save:&error]);
    error = [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"fresh-test" finalCursor:cursor inContext:context];
    XCTAssertNil(error);
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1);
    XCTAssertNil([saved valueForKey:@"feed"]);
    XCTAssertTrue([[saved valueForKey:@"readlater"] boolValue]);
    XCTAssertEqualObjects([saved valueForKey:@"retainedAccountID"], @"fresh-test");
    // A missing feed is not a remote ACK; keep the previously queued read mutation.
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:hubs error:&error], 0);
}

- (void)testImportIsIdempotentAndPreservesPendingLocalChanges
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    XCTAssertNotNil(modelURL);
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    XCTAssertNil(error);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;

    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValue:@"feedbin-test" forKey:@"uuid"];
    [account setValue:@"feedbin" forKey:@"kind"];
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValue:@"local" forKey:@"uuid"];
    [local setValue:@"local" forKey:@"kind"];
    NSManagedObject *localFeed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [localFeed setValue:local forKey:@"account"];
    [localFeed setValue:[NSURL URLWithString:@"https://example.com/rss"] forKey:@"url"];
    XCTAssertTrue([context save:&error]);

    NSArray *subscriptions = @[@{@"feed_id": @47, @"feed_url": @"https://example.com/rss", @"title": @"远端源", @"rr_tags": @[@"技术"]}];
    NSArray *entries = @[@{@"id": @2077, @"feed_id": @47, @"title": @"远端文章", @"url": @"https://example.com/1", @"created_at": @"2026-11-18T10:00:00.123456Z"}];
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:1794996000];
    for (NSUInteger pass = 0; pass < 2; pass++) {
        error = [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet setWithObject:@2077] starred:[NSSet setWithObject:@2077] accountID:@"feedbin-test" finalCursor:pass == 0 ? nil : cursor inContext:context];
        XCTAssertNil(error);
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], pass == 0 ? nil : cursor);
    }
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    NSFetchRequest *hubs = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 2);
    XCTAssertEqual([context countForFetchRequest:hubs error:&error], 1);
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1);
    feeds.predicate = [NSPredicate predicateWithFormat:@"url == %@ AND (account.kind == %@ OR account == nil)", [NSURL URLWithString:@"https://example.com/rss"], @"local"];
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1);
    feeds.predicate = nil;
    NSManagedObject *article = [[context executeFetchRequest:articles error:&error] firstObject];
    XCTAssertEqualObjects([article valueForKeyPath:@"feed.account.uuid"], @"feedbin-test");
    XCTAssertFalse([[article valueForKey:@"readed"] boolValue]);
    XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);

    [article setValue:@YES forKey:@"readed"];
    [RRPendingActionStore captureChangesForArticle:article];
    [article setValue:@NO forKey:@"liked"];
    [RRPendingActionStore captureChangesForArticle:article];
    XCTAssertTrue([context save:&error]);
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 2);

    error = [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet setWithObject:@2077] starred:[NSSet setWithObject:@2077] accountID:@"feedbin-test" finalCursor:cursor inContext:context];
    XCTAssertNil(error);
    XCTAssertTrue([[article valueForKey:@"readed"] boolValue]);
    XCTAssertFalse([[article valueForKey:@"liked"] boolValue]);
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 2);

    [article setValue:@NO forKey:@"readed"];
    [RRPendingActionStore captureChangesForArticle:article];
    XCTAssertTrue([context save:&error]);
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 2);
    NSManagedObject *readAction = [[[context executeFetchRequest:actions error:&error] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %@", @"readed"]] firstObject];
    XCTAssertFalse([[readAction valueForKey:@"desiredValue"] boolValue]);

    NSManagedObject *otherAccount = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [otherAccount setValue:@"feedbin-other" forKey:@"uuid"];
    [otherAccount setValue:@"feedbin" forKey:@"kind"];
    XCTAssertTrue([context save:&error]);
    error = [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet setWithObject:@2077] starred:[NSSet setWithObject:@2077] accountID:@"feedbin-other" finalCursor:cursor inContext:context];
    XCTAssertNil(error);
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 3);
    XCTAssertEqual([context countForFetchRequest:hubs error:&error], 2);
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 2);
    XCTAssertEqual([context countForFetchRequest:actions error:&error], 2);
    error = [RRFeedbinService importSubscriptions:@[@{}] entries:@[] unread:[NSSet set] starred:[NSSet set] accountID:@"feedbin-test" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 3);
    error = [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet set] starred:[NSSet set] accountID:@"local" finalCursor:cursor inContext:context];
    XCTAssertNotNil(error);
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 3);
    NSArray *untagged = @[@{@"feed_id": @47, @"feed_url": @"https://example.com/rss", @"title": @"远端源", @"rr_tags": @[]}];
    error = [RRFeedbinService importSubscriptions:untagged entries:@[] unread:[NSSet set] starred:[NSSet set] accountID:@"feedbin-test" finalCursor:cursor inContext:context];
    XCTAssertNil(error);
    XCTAssertEqual([context countForFetchRequest:hubs error:&error], 1);
    NSManagedObject *remainingHub = [[context executeFetchRequest:hubs error:&error] firstObject];
    XCTAssertEqualObjects([remainingHub valueForKeyPath:@"account.uuid"], @"feedbin-other");
}

- (void)testSuccessfulSyncTimeDoesNotReplaceArticleCursor
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSString *accountID = NSUUID.UUID.UUIDString;
    NSString *key = [@"RRSuccessfulSync." stringByAppendingString:accountID];
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:1000];
    XCTAssertNil([RRAccountStore lastSyncDateForAccountID:accountID]);
    [RRAccountStore recordSuccessfulSyncForAccountID:accountID inContext:context];
    XCTAssertNil([RRAccountStore lastSyncDateForAccountID:accountID]);
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValue:accountID forKey:@"uuid"];
    [account setValue:@"feedbin" forKey:@"kind"];
    [account setValue:cursor forKey:@"lastSyncAt"];
    XCTAssertTrue([context save:&error]);
    NSDate *before = NSDate.date;
    [RRAccountStore recordSuccessfulSyncForAccountID:accountID inContext:context];
    NSDate *completed = [RRAccountStore lastSyncDateForAccountID:accountID];
    XCTAssertNotNil(completed);
    XCTAssertTrue([completed compare:before] != NSOrderedAscending);
    XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    [context deleteObject:account];
    XCTAssertTrue([context save:&error]);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    [RRAccountStore recordSuccessfulSyncForAccountID:accountID inContext:context];
    XCTAssertNil([RRAccountStore lastSyncDateForAccountID:accountID]);
}

- (void)testOfflineArticleChangesSurviveStoreReopen
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]);
    NSURL *url = [directory URLByAppendingPathComponent:@"offline.sqlite"];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store); if(!store) return;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    for (NSString *accountID in @[@"remote", @"other"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID,@"kind":@"freshrss"}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:account forKey:@"account"];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":accountID,@"remoteID":@"123",@"feed":feed,@"readed":@NO,@"liked":@NO}];
    }
    XCTAssertTrue([context save:&error]);
    NSDictionary *offlineValues = @{@"readed":@YES,@"liked":@YES};
    XCTAssertTrue([RRPendingActionStore applyLocalValues:offlineValues toArticleUUID:@"remote" inContext:context error:&error]);
    XCTAssertTrue([RRPendingActionStore applyLocalValues:@{@"readed":@NO} toArticleUUID:@"remote" inContext:context error:&error]);
    [context reset];
    XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
    coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store); if(!store) return;
    context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    NSArray *actions = [context executeFetchRequest:request error:&error];
    XCTAssertEqual(actions.count,2u);
    for(NSManagedObject *action in actions) {
        XCTAssertEqualObjects([action valueForKey:@"accountID"],@"remote");
        XCTAssertEqualObjects([action valueForKey:@"desiredValue"],@([[action valueForKey:@"kind"] isEqual:@"liked"]));
    }
    request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    for(NSManagedObject *article in [context executeFetchRequest:request error:&error]) {
        XCTAssertFalse([[article valueForKey:@"readed"] boolValue]);
        XCTAssertEqual([[article valueForKey:@"liked"] boolValue],[[article valueForKey:@"uuid"] isEqual:@"remote"]);
    }
    [context reset]; XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:directory error:&error]);
}

- (void)testSubscriptionMetadataEditPreservesArticlesAndAccountIsolation
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:1794996000];
    NSMutableDictionary *feeds = [NSMutableDictionary dictionary], *articles = [NSMutableDictionary dictionary], *accounts = [NSMutableDictionary dictionary];
    for (NSString *accountID in @[@"edit-target", @"other-account"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID,@"kind":@"freshrss",@"lastSyncAt":cursor}];
        accounts[accountID] = account;
        NSManagedObject *hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
        [hub setValuesForKeysWithDictionary:@{@"uuid":[@"old-" stringByAppendingString:accountID],@"title":@"Old",@"account":account}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid":accountID,@"remoteID":@"feed/52",@"title":@"Original",@"account":account,@"hub":[NSSet setWithObject:hub]}];
        feeds[accountID] = feed;
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":accountID,@"remoteID":@"123",@"feed":feed,@"readed":@NO,@"liked":@YES,@"content":@"Body"}];
        articles[accountID] = article;
    }
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRPendingActionStore applyLocalValues:@{@"readed":@YES} toArticleUUID:@"edit-target" inContext:context error:&error]);
    NSFetchRequest *pending = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    NSUInteger pendingCount = [context countForFetchRequest:pending error:&error];
    XCTAssertEqual(pendingCount, 1u);
    XCTAssertTrue([RRAccountStore applyRemoteFeedID:@"feed/52" accountID:@"edit-target" kind:@"freshrss" title:nil folders:@{@"freshrss:edit-target:user/-/label/New":@"New"} inContext:context error:&error]);
    XCTAssertNil(error);
    NSManagedObject *target = feeds[@"edit-target"], *other = feeds[@"other-account"];
    XCTAssertEqualObjects([target valueForKey:@"title"], @"Original");
    XCTAssertEqualObjects([[[target valueForKey:@"hub"] anyObject] valueForKey:@"title"], @"New");
    XCTAssertEqualObjects([[[other valueForKey:@"hub"] anyObject] valueForKey:@"title"], @"Old");
    XCTAssertTrue([RRAccountStore applyRemoteFeedID:@"feed/52" accountID:@"edit-target" kind:@"freshrss" title:@"Renamed" folders:nil inContext:context error:&error]);
    XCTAssertEqualObjects([target valueForKey:@"title"], @"Renamed");
    XCTAssertEqualObjects([[[target valueForKey:@"hub"] anyObject] valueForKey:@"title"], @"New");
    XCTAssertFalse([RRAccountStore applyRemoteFeedID:@"feed/52" accountID:@"edit-target" kind:@"feedbin" title:@"Wrong" folders:@{} inContext:context error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([target valueForKey:@"title"], @"Renamed");
    error = nil;
    XCTAssertTrue([RRAccountStore applyRemoteFeedID:@"feed/52" accountID:@"edit-target" kind:@"freshrss" title:nil folders:@{} inContext:context error:&error]);
    XCTAssertEqual([[target valueForKey:@"hub"] count], 0u);
    XCTAssertEqual([[other valueForKey:@"hub"] count], 1u);
    for (NSString *accountID in accounts) {
        XCTAssertEqualObjects([accounts[accountID] valueForKey:@"lastSyncAt"], cursor);
        XCTAssertEqualObjects([articles[accountID] valueForKey:@"content"], @"Body");
        XCTAssertTrue([[articles[accountID] valueForKey:@"liked"] boolValue]);
    }
    XCTAssertTrue([[articles[@"edit-target"] valueForKey:@"readed"] boolValue]);
    XCTAssertFalse([[articles[@"other-account"] valueForKey:@"readed"] boolValue]);
    XCTAssertEqual([context countForFetchRequest:pending error:&error], pendingCount);
    XCTAssertEqual([context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"] error:&error], 2u);
    XCTAssertNil(error);
}

- (RRFailingSaveContext *)transactionTestContext
{
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    RRFailingSaveContext *context = [[RRFailingSaveContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    return context;
}

- (void)testBulkReadTransactionRollsBackOnSaveFailureAndStaysInAccount
{
    RRFailingSaveContext *context = [self transactionTestContext];
    for (NSString *accountID in @[@"selected", @"other"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":@"freshrss"}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:account forKey:@"account"];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":accountID, @"remoteID":@"1", @"readed":@NO, @"feed":feed}];
    }
    XCTAssertTrue([context save:nil]);
    NSPredicate *scope = [NSPredicate predicateWithFormat:@"feed.account.uuid == %@", @"selected"];
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    NSFetchRequest *read = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    read.predicate = [NSPredicate predicateWithFormat:@"readed == YES"];
    NSUInteger count = 99;
    NSError *error = nil;
    context.failNextSave = YES;
    XCTAssertFalse([RRPendingActionStore markArticlesReadMatchingPredicate:scope inContext:context count:&count error:&error]);
    XCTAssertEqualObjects(error.domain, @"PageswellInjectedSaveFailure");
    XCTAssertEqual(count, 0u);
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 0u);
    XCTAssertEqual([context countForFetchRequest:read error:nil], 0u);
    XCTAssertFalse(context.hasChanges);
    XCTAssertTrue([RRPendingActionStore markArticlesReadMatchingPredicate:scope inContext:context count:&count error:&error]);
    XCTAssertEqual(count, 1u);
    XCTAssertEqual([context countForFetchRequest:read error:nil], 1u);
    NSArray *queued = [context executeFetchRequest:actions error:nil];
    XCTAssertEqual(queued.count, 1u);
    XCTAssertEqualObjects([queued.firstObject valueForKey:@"accountID"], @"selected");
}

- (void)testFreshRSSAcknowledgementSaveFailureKeepsDurableAction
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
    [action setValuesForKeysWithDictionary:@{@"uuid":@"action", @"accountID":@"test", @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
    XCTAssertTrue([context save:nil]);
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        if ([request.request.URL.path hasSuffix:@"/token"]) { [RRFreshRSSTestProtocol respondTo:request body:@"test-token"]; return; }
        [context performBlockAndWait:^{ context.failNextSave = YES; }];
        [RRFreshRSSTestProtocol respondTo:request body:@"OK"];
    }];
    XCTestExpectation *finished = [self expectationWithDescription:@"acknowledgement rollback"];
    [RRFreshRSSService flushPendingForAccountID:@"test" service:service inContext:context completion:^(NSError *error) {
        XCTAssertEqualObjects(error.domain, @"PageswellInjectedSaveFailure");
        [finished fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertFalse(context.hasChanges);
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    XCTAssertEqual([context countForFetchRequest:request error:nil], 1u);
}

- (void)testRemoteImportSaveFailureDoesNotAdvanceCursorOrChangeFeed
{
    for (NSString *kind in @[@"freshrss", @"feedbin"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:100];
        [account setValuesForKeysWithDictionary:@{@"uuid":@"test", @"kind":kind, @"lastSyncAt":cursor}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"account":account, @"remoteID": [kind isEqualToString:@"freshrss"] ? @"feed/1" : @"1", @"title":@"before", @"url":[NSURL URLWithString:@"https://example.com/feed"]}];
        XCTAssertTrue([context save:nil]);
        context.failNextSave = YES;
        NSError *error = nil;
        if ([kind isEqualToString:@"freshrss"]) {
            error = [RRFreshRSSService importSubscriptions:@[@{@"id":@"feed/1", @"url":@"https://example.com/feed", @"title":@"after", @"categories":@[]}] items:@[] accountID:@"test" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
        } else {
            error = [RRFeedbinService importSubscriptions:@[@{@"feed_id":@1, @"feed_url":@"https://example.com/feed", @"title":@"after"}] entries:@[] unread:[NSSet set] starred:[NSSet set] accountID:@"test" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
        }
        XCTAssertEqualObjects(error.domain, @"PageswellInjectedSaveFailure");
        XCTAssertFalse(context.hasChanges);
        XCTAssertEqualObjects([feed valueForKey:@"title"], @"before");
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    }
}

- (void)testOPMLFileRoundTripAndRejectsMalformedInputWithoutAccumulatingRows
{
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"opml"]]];
    OPMLDocument *document = [[OPMLDocument alloc] initWithFileURL:file];
    [document addOutlineWithText:@"A & B" title:@"A & B" type:@"rss" xmlUrl:@"https://example.com/rss?a=1&b=2" htmlUrl:@"https://example.com"];
    NSError *error = nil;
    NSData *data = [document contentsForType:@"public.xml" error:&error];
    XCTAssertTrue([data writeToURL:file options:NSDataWritingAtomic error:&error]);
    NSData *loaded = [NSData dataWithContentsOfURL:file options:0 error:&error];
    OPMLDocument *parsed = [[OPMLDocument alloc] initWithFileURL:file];
    for (NSUInteger pass = 0; pass < 2; pass++) {
        XCTAssertTrue([parsed loadFromContents:loaded ofType:@"public.xml" error:&error]);
        XCTAssertEqual(parsed.outlines.count, 1u);
        XCTAssertEqualObjects(parsed.outlines.firstObject.title, @"A & B");
        XCTAssertEqualObjects(parsed.outlines.firstObject.xmlUrl, @"https://example.com/rss?a=1&b=2");
    }
    for (NSString *xml in @[@"<opml><body>", @"<rss><body/></rss>", @"<opml><head/></opml>"]) {
        error = nil;
        XCTAssertFalse([parsed loadFromContents:[xml dataUsingEncoding:NSUTF8StringEncoding] ofType:@"public.xml" error:&error]);
        XCTAssertNotNil(error);
        XCTAssertEqual(parsed.outlines.count, 1u);
    }
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:file error:&error]);
}

- (void)testOPMLIgnoresNonSubscriptionOutlinesAndKeepsValidFolders
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSError *error = nil;
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValuesForKeysWithDictionary:@{@"uuid":@"opml-target", @"kind":@"local"}];
    NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [other setValuesForKeysWithDictionary:@{@"uuid":@"opml-other", @"kind":@"local"}];
    XCTAssertTrue([context save:&error]);
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"opml"]]];
    OPMLDocument *document = [[OPMLDocument alloc] initWithFileURL:file];
    NSString *invalid = @"<outline text='Missing URL' type='rss'/><outline text='Empty URL' xmlUrl=''/><outline text='Bookmark' type='link' xmlUrl='https://fixture.invalid/link'/><outline text='Include' type='include' url='https://fixture.invalid/other.opml'><outline text='Hidden' xmlUrl='https://fixture.invalid/hidden'/></outline><outline text='Malformed feed' xmlUrl='ftp://fixture.invalid/no'><outline text='Hidden folder'><outline xmlUrl='https://fixture.invalid/hidden2'/></outline></outline>";
    NSString *xml = [NSString stringWithFormat:@"<opml><body>%@</body></opml>", invalid];
    XCTAssertTrue([document loadFromContents:[xml dataUsingEncoding:NSUTF8StringEncoding] ofType:@"public.xml" error:&error]);
    XCTAssertFalse([RRAccountStore importLocalOPMLOutlines:document.outlines accountID:@"opml-target" inContext:context error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse(context.hasChanges);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 0u);
    XCTAssertEqual([[local valueForKey:@"hubs"] count], 0u);
    error = nil;
    xml = [NSString stringWithFormat:@"<opml><body>%@<outline text='Empty folder'/><outline text='Group' type='folder'><outline text='Nested' type='category'><outline text='Valid' type='rss' xmlUrl='https://fixture.invalid/rss'/></outline></outline><outline text='Duplicate' xmlUrl='https://FIXTURE.invalid/rss#x'/></body></opml>", invalid];
    XCTAssertTrue([document loadFromContents:[xml dataUsingEncoding:NSUTF8StringEncoding] ofType:@"public.xml" error:&error]);
    for (NSUInteger pass = 0; pass < 2; pass++) {
        XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:document.outlines accountID:@"opml-target" inContext:context error:&error]);
        XCTAssertNil(error);
        XCTAssertEqual([[local valueForKey:@"feeds"] count], 1u);
        XCTAssertEqualObjects([[local valueForKey:@"hubs"] valueForKey:@"title"], ([NSSet setWithArray:@[@"Empty folder", @"Group", @"Group / Nested"]]));
    }
    NSManagedObject *feed = [[local valueForKey:@"feeds"] anyObject];
    XCTAssertEqualObjects([[feed valueForKey:@"url"] absoluteString], @"https://fixture.invalid/rss");
    XCTAssertEqualObjects([[feed valueForKey:@"hub"] valueForKey:@"title"], [NSSet setWithObject:@"Group / Nested"]);
    XCTAssertEqual([[other valueForKey:@"feeds"] count], 0u);
    XCTAssertEqual([[other valueForKey:@"hubs"] count], 0u);
}

- (void)testOPMLImportSaveFailureRollsBackAndRejectsUnavailableTarget
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSError *error = nil;
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValuesForKeysWithDictionary:@{@"uuid":@"opml-target", @"kind":@"local"}];
    NSManagedObject *remote = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [remote setValuesForKeysWithDictionary:@{@"uuid":@"opml-remote", @"kind":@"feedbin"}];
    NSManagedObject *existing = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [existing setValuesForKeysWithDictionary:@{@"account":local, @"uuid":@"opml-existing", @"url":[NSURL URLWithString:@"https://fixture.invalid/rss"], @"title":@"Existing"}];
    NSManagedObject *unrelated = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [unrelated setValuesForKeysWithDictionary:@{@"account":remote, @"uuid":@"opml-unrelated", @"url":[NSURL URLWithString:@"https://fixture.invalid/rss"], @"title":@"Remote"}];
    XCTAssertTrue([context save:&error]);
    OPMLOutline *folder = [OPMLOutline new]; folder.text = @"Imported folder";
    OPMLOutline *oldFeed = [OPMLOutline new]; oldFeed.xmlUrl = @"https://fixture.invalid/rss"; oldFeed.title = @"Do not rename";
    OPMLOutline *newFeed = [OPMLOutline new]; newFeed.xmlUrl = @"https://fixture.invalid/new";
    folder.subOutlines = @[oldFeed, newFeed];
    for (NSString *target in @[@"missing", @"opml-remote"]) {
        error = nil;
        XCTAssertFalse([RRAccountStore importLocalOPMLOutlines:@[folder] accountID:target inContext:context error:&error]);
        XCTAssertNotNil(error);
        XCTAssertFalse(context.hasChanges);
    }
    context.failNextSave = YES;
    error = nil;
    XCTAssertFalse([RRAccountStore importLocalOPMLOutlines:@[folder] accountID:@"opml-target" inContext:context error:&error]);
    XCTAssertEqualObjects(error.domain, @"PageswellInjectedSaveFailure");
    XCTAssertFalse(context.hasChanges);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[local valueForKey:@"hubs"] count], 0u);
    XCTAssertEqual([[existing valueForKey:@"hub"] count], 0u);
    XCTAssertEqualObjects([existing valueForKey:@"title"], @"Existing");
    XCTAssertEqual([[remote valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[unrelated valueForKey:@"hub"] count], 0u);
    error = nil;
    XCTAssertTrue([RRAccountStore importLocalOPMLOutlines:@[folder] accountID:@"opml-target" inContext:context error:&error]);
    XCTAssertNil(error);
    XCTAssertEqual([[local valueForKey:@"feeds"] count], 2u);
    XCTAssertEqual([[local valueForKey:@"hubs"] count], 1u);
    XCTAssertEqualObjects([existing valueForKey:@"title"], @"Existing");
    XCTAssertEqual([[existing valueForKey:@"hub"] count], 1u);
    XCTAssertEqual([[remote valueForKey:@"feeds"] count], 1u);
    XCTAssertEqual([[unrelated valueForKey:@"hub"] count], 0u);
    XCTAssertEqualObjects([unrelated valueForKey:@"title"], @"Remote");
}

- (void)testLegacySearchTreatsQuotesAndWildcardsAsLiteralTerms
{
    RRReadStyle *style = [RRReadStyle new];
    style.keyword = @"user's *";
    NSDictionary *matchingArticle = @{@"title":@"User's * note", @"summary":@"", @"content":@""};
    NSDictionary *nonmatchingArticle = @{@"title":@"User's note", @"summary":@"", @"content":@""};
    NSDictionary *plainArticle = @{@"title":@"A", @"summary":@"", @"content":@""};
    XCTAssertTrue([[style predicate] evaluateWithObject:matchingArticle]);
    XCTAssertFalse([[style predicate] evaluateWithObject:nonmatchingArticle]);
    style.keyword = @"  , ";
    XCTAssertFalse([[style predicate] evaluateWithObject:plainArticle]);
}

- (void)testFreshRSSHTTPFailuresAndTimeoutRetainQueuedAction
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
    [action setValuesForKeysWithDictionary:@{@"uuid":@"action", @"accountID":@"fault-test", @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
    XCTAssertTrue([context save:nil]);
    __block NSInteger currentStatus = 0;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        if ([request.request.URL.path hasSuffix:@"/token"]) { [RRFreshRSSTestProtocol respondTo:request body:@"test-token"]; return; }
        if (currentStatus == NSURLErrorTimedOut) {
            [request.client URLProtocol:request didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:currentStatus userInfo:nil]];
            return;
        }
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:request.request.URL statusCode:currentStatus HTTPVersion:@"HTTP/1.1" headerFields:nil];
        [request.client URLProtocol:request didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [request.client URLProtocol:request didLoadData:[@"{}" dataUsingEncoding:NSUTF8StringEncoding]];
        [request.client URLProtocolDidFinishLoading:request];
    }];
    for (NSNumber *status in @[@401, @403, @429, @503, @(NSURLErrorTimedOut)]) {
        currentStatus = status.integerValue;
        XCTestExpectation *finished = [self expectationWithDescription:status.stringValue];
        [RRFreshRSSService flushPendingForAccountID:@"fault-test" service:service inContext:context completion:^(NSError *error) {
            XCTAssertEqual(error.code, status.integerValue);
            [finished fulfill];
        }];
        [self waitForExpectationsWithTimeout:5 handler:nil];
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 1u);
        XCTAssertFalse(context.hasChanges);
    }
}

- (void)testPaginationGuardRejectsCyclesAndInvalidTokens
{
    NSMutableSet *seen = [NSMutableSet set];
    XCTAssertTrue(RRSyncAdmitPageKey(seen, @"100"));
    XCTAssertTrue(RRSyncAdmitPageKey(seen, @"200"));
    XCTAssertFalse(RRSyncAdmitPageKey(seen, @"100"));
    XCTAssertFalse(RRSyncAdmitPageKey(seen, @""));
    XCTAssertEqual(seen.count, 2u);
    XCTAssertTrue(RRFreshRSSValidContinuation(@"000123"));
    for (id bad in @[@"", @"1&c=2", @"１２", @"-1", @1, NSNull.null]) {
        XCTAssertFalse(RRFreshRSSValidContinuation(bad));
    }
    NSMutableSet *urls = [NSMutableSet set];
    XCTAssertTrue(RRSyncAdmitPageKey(urls, @"https://api.feedbin.com/v2/entries.json?page=1"));
    XCTAssertTrue(RRSyncAdmitPageKey(urls, @"https://api.feedbin.com/v2/entries.json?page=2"));
    XCTAssertFalse(RRSyncAdmitPageKey(urls, @"https://api.feedbin.com/v2/entries.json?page=1"));
}

- (void)testInterruptedPaginationPreservesExistingFeedsAndCursor
{
    for (NSString *kind in @[@"freshrss", @"feedbin"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid": @"interrupted", @"kind": kind, @"lastSyncAt": cursor}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid": @"old-feed", @"remoteID": @"1", @"account": account}];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid": @"old-article", @"feed": feed, @"liked": @YES, @"content": @"old body"}];
        XCTAssertTrue([context save:nil]);
        BOOL fresh = [kind isEqualToString:@"freshrss"];
        NSError *failure = fresh ? [RRFreshRSSService importSubscriptions:@[] items:@[] accountID:@"interrupted" finalCursor:nil inContext:context pruneMissing:NO] : [RRFeedbinService importSubscriptions:@[] entries:@[] unread:[NSSet set] starred:[NSSet set] accountID:@"interrupted" finalCursor:nil inContext:context pruneMissing:NO];
        XCTAssertNil(failure);
        XCTAssertFalse(feed.isDeleted);
        XCTAssertEqualObjects([article valueForKey:@"feed"], feed);
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
        // An invalid next page must not turn a partial snapshot into a complete one.
        NSArray *invalid = @[@{}];
        failure = fresh ? [RRFreshRSSService importSubscriptions:invalid items:@[] accountID:@"interrupted" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context pruneMissing:YES] : [RRFeedbinService importSubscriptions:invalid entries:@[] unread:[NSSet set] starred:[NSSet set] accountID:@"interrupted" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context pruneMissing:YES];
        XCTAssertNotNil(failure);
        XCTAssertFalse(feed.isDeleted);
        XCTAssertEqualObjects([article valueForKey:@"content"], @"old body");
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
    }
}

- (void)testFeedbinMalformedEntryPagePreservesSnapshotAndCursor
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
    NSArray *subscriptions = @[@{@"feed_id":@1, @"feed_url":@"https://example.com/rss", @"title":@"before"}];
    NSDictionary *existing = @{@"id":@1, @"feed_id":@1, @"created_at":@"2026-11-22T00:00:00Z", @"content":@"old body"};
    NSDictionary *valid = @{@"id":@2, @"feed_id":@1, @"created_at":@"2026-11-22T00:01:00Z"};
    for (NSString *accountID in @[@"fault-target", @"fault-other"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":@"feedbin"}];
        XCTAssertTrue([context save:nil]);
        XCTAssertNil([RRFeedbinService importSubscriptions:subscriptions entries:@[existing] unread:[NSSet setWithObject:@1] starred:[NSSet setWithObject:@1] accountID:accountID finalCursor:cursor inContext:context]);
    }
    NSArray *changed = @[@{@"feed_id":@1, @"feed_url":@"https://example.com/rss", @"title":@"after"}];
    NSMutableArray *invalid = [NSMutableArray arrayWithObjects:NSNull.null, @{}, nil];
    for (NSString *key in @[@"id", @"feed_id"]) {
        for (id badID in @[@0, @(-1), @1.5, @YES, @"1", NSNull.null]) {
            NSMutableDictionary *row = valid.mutableCopy;
            row[key] = badID;
            [invalid addObject:row];
        }
    }
    NSMutableDictionary *badDate = valid.mutableCopy;
    badDate[@"created_at"] = @"invalid-date";
    [invalid addObject:badDate];
    for (id bad in invalid) {
        NSError *error = [RRFeedbinService importSubscriptions:changed entries:@[valid, bad] unread:[NSSet set] starred:[NSSet set] accountID:@"fault-target" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
        XCTAssertEqualObjects(error.domain, @"RRFeedbinService");
        XCTAssertEqual(error.code, 5);
        XCTAssertFalse(context.hasChanges);
        for (NSString *accountID in @[@"fault-target", @"fault-other"]) {
            NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
            request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", accountID];
            NSManagedObject *account = [[context executeFetchRequest:request error:nil] firstObject];
            XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
            request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
            request.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
            NSArray *feeds = [context executeFetchRequest:request error:nil];
            XCTAssertEqual(feeds.count, 1u);
            XCTAssertEqualObjects([feeds.firstObject valueForKey:@"title"], @"before");
            request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
            request.predicate = [NSPredicate predicateWithFormat:@"feed.account == %@", account];
            NSArray *articles = [context executeFetchRequest:request error:nil];
            XCTAssertEqual(articles.count, 1u);
            XCTAssertEqualObjects([articles.firstObject valueForKey:@"content"], @"old body");
            XCTAssertTrue([[articles.firstObject valueForKey:@"liked"] boolValue]);
            XCTAssertFalse([[articles.firstObject valueForKey:@"readed"] boolValue]);
        }
    }
    // A valid retry must still work; failure must not poison the next page.
    XCTAssertNil([RRFeedbinService importSubscriptions:changed entries:@[valid] unread:[NSSet setWithObject:@1] starred:[NSSet setWithObject:@1] accountID:@"fault-target" finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context]);
    XCTAssertEqual([context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"] error:nil], 3u);
}

- (void)testFreshRSSMalformedSecondStatePageRejectsPartialSnapshot
{
    __block NSUInteger calls = 0;
    __block NSString *secondPage = nil;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        calls++;
        [RRFreshRSSTestProtocol respondTo:request body:calls == 1 ? @"{\"itemRefs\":[{\"id\":\"1\"}],\"continuation\":\"11\"}" : secondPage];
    }];
    for (NSString *body in @[@"{\"itemRefs\":[", @"{\"itemRefs\":{}}", @"{\"itemRefs\":[{\"id\":\"invalid\"}]}", @"{\"itemRefs\":[],\"continuation\":false}"]) {
        calls = 0;
        secondPage = body;
        XCTestExpectation *finished = [self expectationWithDescription:@"Malformed second page returns no state snapshot"];
        [RRFreshRSSService fetchStateIDs:@"starred" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *ids, NSError *error) {
            XCTAssertNil(ids);
            XCTAssertNotNil(error);
            [finished fulfill];
        }];
        [self waitForExpectationsWithTimeout:5 handler:nil];
        XCTAssertEqual(calls, 2u);
    }
    calls = 0;
    secondPage = @"{\"itemRefs\":[{\"id\":\"2\"}]}";
    XCTestExpectation *retry = [self expectationWithDescription:@"Complete retry returns both pages"];
    [RRFreshRSSService fetchStateIDs:@"starred" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *ids, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqualObjects(ids, ([NSSet setWithArray:@[@"1", @"2"]]));
        [retry fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual(calls, 2u);
}

- (void)testDeletedRemoteAccountRejectsLatePageAfterReadd
{
    for (NSString *kind in @[@"freshrss", @"feedbin"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSString *deletedID = NSUUID.UUID.UUIDString;
        NSString *replacementID = NSUUID.UUID.UUIDString;
        NSString *otherID = NSUUID.UUID.UUIDString;
        NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
        BOOL fresh = [kind isEqualToString:@"freshrss"];
        NSArray *subscriptions = fresh ? @[@{@"id":@"feed/1", @"url":@"https://example.com/rss"}] : @[@{@"feed_id":@1, @"feed_url":@"https://example.com/rss"}];
        NSArray *entries = fresh ? @[@{@"id":@"tag:google.com,2005:reader/item/0000000000000001", @"origin":@{@"streamId":@"feed/1"}, @"categories":@[], @"content":@{@"content":@"old body"}}] : @[@{@"id":@1, @"feed_id":@1, @"created_at":@"2026-11-22T00:00:00Z", @"content":@"old body"}];
        for (NSString *accountID in @[deletedID, otherID]) {
            NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":kind}];
            XCTAssertTrue([context save:nil]);
            NSError *error = fresh ? [RRFreshRSSService importSubscriptions:subscriptions items:entries accountID:accountID finalCursor:cursor inContext:context] : [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet setWithObject:@1] starred:[NSSet setWithObject:@1] accountID:accountID finalCursor:cursor inContext:context];
            XCTAssertNil(error);
        }
        NSError *error = nil;
        XCTAssertEqualObjects([RRAccountStore deleteAccountDataWithID:deletedID kinds:@[kind] inContext:context error:&error], kind);
        XCTAssertNil(error);
        NSManagedObject *replacement = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [replacement setValuesForKeysWithDictionary:@{@"uuid":replacementID, @"kind":kind}];
        XCTAssertTrue([context save:nil]);
        error = fresh ? [RRFreshRSSService importSubscriptions:subscriptions items:entries accountID:deletedID finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context] : [RRFeedbinService importSubscriptions:subscriptions entries:entries unread:[NSSet set] starred:[NSSet set] accountID:deletedID finalCursor:[cursor dateByAddingTimeInterval:60] inContext:context];
        XCTAssertNotNil(error);
        if (fresh) XCTAssertNotNil([RRFreshRSSService applyReadIDs:[NSSet setWithObject:@"1"] unreadIDs:[NSSet set] starredIDs:[NSSet set] accountID:deletedID inContext:context]);
        XCTAssertFalse(context.hasChanges);
        XCTAssertNil([replacement valueForKey:@"lastSyncAt"]);
        XCTAssertEqual([[replacement valueForKey:@"feeds"] count], 0u);
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", deletedID];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 0u);
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", otherID];
        NSManagedObject *other = [[context executeFetchRequest:request error:nil] firstObject];
        XCTAssertEqualObjects([other valueForKey:@"lastSyncAt"], cursor);
        NSArray *articles = [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"] error:nil];
        XCTAssertEqual(articles.count, 1u);
        XCTAssertEqualObjects([articles.firstObject valueForKeyPath:@"feed.account.uuid"], otherID);
        XCTAssertEqualObjects([articles.firstObject valueForKey:@"content"], @"old body");
    }
}

- (RRFeedbinService *)feedbinServiceWithHandler:(void (^)(NSURLProtocol *))handler
{
    RRFeedbinRequestHandler = [handler copy];
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.protocolClasses = @[RRFeedbinQueueTestProtocol.class];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    RRFeedbinService *service = [[RRFeedbinService alloc] initWithEmail:@"fixture@example.invalid" password:@"synthetic-test-only"];
    // Release the original delegate session before replacing it with the isolated transport.
    NSURLSession *original = [service valueForKey:@"session"];
    [original invalidateAndCancel];
    [service setSession:session];
    [self addTeardownBlock:^{ [session invalidateAndCancel]; RRFeedbinRequestHandler = nil; }];
    return service;
}

- (void)respondToFeedbinRequest:(NSURLProtocol *)request status:(NSInteger)status body:(NSString *)body
{
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:request.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [request.client URLProtocol:request didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [request.client URLProtocol:request didLoadData:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [request.client URLProtocolDidFinishLoading:request];
}

- (void)testFeedbinOfflineQueueReopensAndRecoversFromAuthenticationFailure
{
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"]];
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil]);
    [self addTeardownBlock:^{ [NSFileManager.defaultManager removeItemAtURL:directory error:nil]; }];
    NSURL *url = [directory URLByAppendingPathComponent:@"feedbin.sqlite"];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:nil];
    XCTAssertNotNil(store); if (!store) return;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
    for (NSString *accountID in @[@"target", @"other"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":@"feedbin", @"lastSyncAt":cursor}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:account forKey:@"account"];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":accountID, @"remoteID":@"1", @"feed":feed, @"readed":@NO, @"liked":@NO, @"content":@"cached"}];
    }
    XCTAssertTrue([context save:nil]);
    XCTAssertTrue(([RRPendingActionStore applyLocalValues:@{@"readed":@YES, @"liked":@YES} toArticleUUID:@"target" inContext:context error:nil]));
    XCTAssertTrue([RRPendingActionStore applyLocalValues:@{@"liked":@YES} toArticleUUID:@"other" inContext:context error:nil]);
    [context reset]; XCTAssertTrue([coordinator removePersistentStore:store error:nil]);
    coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:nil];
    XCTAssertNotNil(store); if (!store) return;
    context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    actions.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", @"target"];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 2u);
    RRFeedbinService *service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) {
        [request.client URLProtocol:request didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
    }];
    XCTestExpectation *offline = [self expectationWithDescription:@"offline keeps queue"];
    [RRFeedbinService flushPendingForAccountID:@"target" service:service inContext:context completion:^(NSError *error) {
        XCTAssertEqual(error.code, NSURLErrorNotConnectedToInternet); [offline fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 2u);
    // The next session models rejected credentials, not a real sign-in.
    service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) {
        [self respondToFeedbinRequest:request status:401 body:@"{}"];
    }];
    XCTestExpectation *rejected = [self expectationWithDescription:@"401 keeps queue"];
    [RRFeedbinService flushPendingForAccountID:@"target" service:service inContext:context completion:^(NSError *error) {
        XCTAssertEqualObjects(error.domain, @"RRFeedbinService"); XCTAssertEqual(error.code, 401); [rejected fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 2u);
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    articles.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", @"target"];
    NSManagedObject *article = [[context executeFetchRequest:articles error:nil] firstObject];
    XCTAssertEqualObjects([article valueForKey:@"content"], @"cached");
    XCTAssertEqualObjects([article valueForKey:@"readed"], @YES);
    XCTAssertEqualObjects([article valueForKey:@"liked"], @YES);
    XCTAssertEqualObjects([article valueForKeyPath:@"feed.account.lastSyncAt"], cursor);
    NSManagedObjectContext *reopened = context;
    __block NSUInteger writes = 0;
    __block BOOL reversed = NO;
    __block NSString *firstPath = nil;
    __block NSMutableSet *paths = [NSMutableSet set];
    service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) {
        NSString *path = request.request.URL.path;
        XCTAssertEqualObjects(request.request.HTTPMethod, @"POST");
        writes++;
        [paths addObject:path];
        if (writes == 1) {
            firstPath = path;
            NSString *kind = [path containsString:@"unread_entries"] ? @"readed" : @"liked";
            [reopened performBlockAndWait:^{
                reversed = [RRPendingActionStore applyLocalValues:@{kind:@NO} toArticleUUID:@"target" inContext:reopened error:nil];
            }];
        }
        [self respondToFeedbinRequest:request status:200 body:@"[1]"];
    }];
    XCTestExpectation *recovered = [self expectationWithDescription:@"recovered writes include newer edit"];
    [RRFeedbinService flushPendingForAccountID:@"target" service:service inContext:context completion:^(NSError *error) {
        XCTAssertNil(error); [recovered fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertTrue(reversed); XCTAssertEqual(writes, 3u);
    XCTAssertTrue([paths containsObject:@"/v2/unread_entries/delete.json"]);
    XCTAssertTrue([paths containsObject:@"/v2/starred_entries.json"]);
    BOOL firstWasRead = [firstPath containsString:@"unread_entries"];
    XCTAssertTrue([paths containsObject:firstWasRead ? @"/v2/unread_entries.json" : @"/v2/starred_entries/delete.json"]);
    XCTAssertEqualObjects([article valueForKey:@"readed"], @(!firstWasRead));
    XCTAssertEqualObjects([article valueForKey:@"liked"], @(firstWasRead));
    XCTAssertEqualObjects([article valueForKeyPath:@"feed.account.lastSyncAt"], cursor);
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 0u);
    actions.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", @"other"];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 1u);
    [context reset]; XCTAssertTrue([coordinator removePersistentStore:store error:nil]);
}

- (void)testFeedbinMalformedAcknowledgementsAndSaveFailureRetainQueue
{
    RRFailingSaveContext *context = [self transactionTestContext];
    for (NSNumber *identifier in @[@1, @2]) {
        NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        [action setValuesForKeysWithDictionary:@{@"uuid":identifier.stringValue, @"accountID":@"ack-test", @"articleRemoteID":identifier.stringValue, @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
    }
    XCTAssertTrue([context save:nil]);
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    for (NSString *body in @[@"[true,2]", @"[1,2.5]", @"[1,\"2\"]", @"[1,null]", @"[1,0]", @"[1,-2]"]) {
        RRFeedbinService *service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) { [self respondToFeedbinRequest:request status:200 body:body]; }];
        XCTestExpectation *finished = [self expectationWithDescription:@"reject malformed acknowledgement"];
        [RRFeedbinService flushPendingForAccountID:@"ack-test" service:service inContext:context completion:^(NSError *error) { XCTAssertEqualObjects(error.domain, @"RRFeedbinService"); XCTAssertEqual(error.code, 9); [finished fulfill]; }];
        [self waitForExpectationsWithTimeout:5 handler:nil];
        XCTAssertEqual([context countForFetchRequest:actions error:nil], 2u);
        XCTAssertFalse(context.hasChanges);
    }
    RRFeedbinService *service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) { [self respondToFeedbinRequest:request status:200 body:@"[1,2]"]; }];
    context.failNextSave = YES;
    XCTestExpectation *failed = [self expectationWithDescription:@"acknowledgement transaction failure"];
    [RRFeedbinService flushPendingForAccountID:@"ack-test" service:service inContext:context completion:^(NSError *error) { XCTAssertEqualObjects(error.domain, @"PageswellInjectedSaveFailure"); [failed fulfill]; }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 2u);
    XCTAssertFalse(context.hasChanges);
    service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) { [self respondToFeedbinRequest:request status:200 body:@"[1]"]; }];
    XCTestExpectation *partial = [self expectationWithDescription:@"partial valid acknowledgement"];
    [RRFeedbinService flushPendingForAccountID:@"ack-test" service:service inContext:context completion:^(NSError *error) { XCTAssertEqual(error.code, 10); [partial fulfill]; }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    NSArray *remaining = [context executeFetchRequest:actions error:nil];
    XCTAssertEqual(remaining.count, 1u);
    XCTAssertEqualObjects([remaining.firstObject valueForKey:@"articleRemoteID"], @"2");
    service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) { [self respondToFeedbinRequest:request status:200 body:@"[2]"]; }];
    XCTestExpectation *retry = [self expectationWithDescription:@"retry only remaining action"];
    [RRFeedbinService flushPendingForAccountID:@"ack-test" service:service inContext:context completion:^(NSError *error) { XCTAssertNil(error); [retry fulfill]; }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual([context countForFetchRequest:actions error:nil], 0u);
}

- (void)testRemoteWriteAcknowledgementAfterAccountDeletionKeepsReplacementQueue
{
    for (NSString *kind in @[@"feedbin", @"freshrss"]) {
        BOOL fresh = [kind isEqualToString:@"freshrss"];
        RRFailingSaveContext *context = [self transactionTestContext];
        NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        for (NSString *accountID in @[@"old", @"other"]) {
            NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":kind}];
            NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
            [action setValuesForKeysWithDictionary:@{@"uuid":accountID, @"accountID":accountID, @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
        }
        XCTAssertTrue([context save:nil]);
        __block NSUInteger writes = 0;
        void (^deleteDuringWrite)(void) = ^{
            writes++;
            [context performBlockAndWait:^{
                XCTAssertEqualObjects([RRAccountStore deleteAccountDataWithID:@"old" kinds:@[kind] inContext:context error:nil], kind);
                NSManagedObject *replacement = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
                [replacement setValuesForKeysWithDictionary:@{@"uuid":@"replacement", @"kind":kind}];
                NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
                [action setValuesForKeysWithDictionary:@{@"uuid":@"replacement", @"accountID":@"replacement", @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@NO, @"createdAt":NSDate.date}];
                XCTAssertTrue([context save:nil]);
            }];
        };
        XCTestExpectation *done = [self expectationWithDescription:kind];
        void (^completion)(NSError *) = ^(NSError *error) { XCTAssertNil(error); [done fulfill]; };
        if (fresh) {
            RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
                if ([request.request.URL.path hasSuffix:@"/token"]) { [RRFreshRSSTestProtocol respondTo:request body:@"test-token"]; return; }
                XCTAssertTrue([request.request.URL.path hasSuffix:@"/edit-tag"]);
                deleteDuringWrite(); [RRFreshRSSTestProtocol respondTo:request body:@"OK"];
            }];
            [RRFreshRSSService flushPendingForAccountID:@"old" service:service inContext:context completion:completion];
        } else {
            RRFeedbinService *service = [self feedbinServiceWithHandler:^(NSURLProtocol *request) { deleteDuringWrite(); [self respondToFeedbinRequest:request status:200 body:@"[1]"]; }];
            [RRFeedbinService flushPendingForAccountID:@"old" service:service inContext:context completion:completion];
        }
        [self waitForExpectationsWithTimeout:5 handler:nil];
        XCTAssertEqual(writes, 1u);
        NSArray *remaining = [context executeFetchRequest:actions error:nil];
        XCTAssertEqual(remaining.count, 2u);
        for (NSManagedObject *action in remaining) {
            NSString *accountID = [action valueForKey:@"accountID"];
            XCTAssertTrue(([@[@"other", @"replacement"] containsObject:accountID]));
            XCTAssertEqualObjects([action valueForKey:@"desiredValue"], @([accountID isEqualToString:@"other"]));
        }
        XCTAssertFalse(context.hasChanges);
    }
}

- (void)testRemoteCredentialCreationSaveFailureCompensatesAndRetries
{
    for (NSString *kind in @[@"feedbin", @"freshrss"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSString *suite = [@"PageswellCredentialTest." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        NSMutableDictionary *credentials = [NSMutableDictionary dictionary];
        __block NSString *attemptedID = nil;
        __block BOOL allowRemoval = NO;
        BOOL (^store)(NSString *) = ^BOOL(NSString *identifier) { attemptedID = identifier; credentials[identifier] = @"synthetic"; return YES; };
        BOOL (^remove)(NSString *) = ^BOOL(NSString *identifier) { if (!allowRemoval) return NO; [credentials removeObjectForKey:identifier]; return YES; };
        NSError *error = nil;
        context.failNextSave = YES;
        NSString *identifier = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:@"https://example.invalid/" expectedAccountID:nil inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertNil(identifier);
        XCTAssertNotNil(error);
        XCTAssertNotNil(attemptedID);
        if (!attemptedID) { [defaults removePersistentDomainForName:suite]; continue; }
        XCTAssertFalse(context.hasChanges);
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 0u);
        XCTAssertEqualObjects([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"][attemptedID], kind);
        XCTAssertEqual(credentials.count, 1u);
        // Reopen defaults to exercise persisted cleanup intent; retry must retain failures.
        defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [RRAccountStore retryRemoteCredentialCleanupInContext:context defaults:defaults removeCredential:^BOOL(NSString *service, NSString *uuid) { XCTAssertEqualObjects(service, kind); return remove(uuid); }];
        XCTAssertEqual(credentials.count, 1u);
        allowRemoval = YES;
        [RRAccountStore retryRemoteCredentialCleanupInContext:context defaults:defaults removeCredential:^BOOL(NSString *service, NSString *uuid) { return remove(uuid); }];
        XCTAssertEqual(credentials.count, 0u);
        XCTAssertNil([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"]);
        context.failNextSave = YES;
        error = nil;
        identifier = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:@"https://example.invalid/" expectedAccountID:nil inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertNil(identifier);
        XCTAssertNotNil(error);
        XCTAssertEqual(credentials.count, 0u);
        XCTAssertFalse(context.hasChanges);
        XCTAssertNil([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"]);
        [defaults removePersistentDomainForName:suite];
    }
}

- (void)testRemoteReauthenticationKeepsAccountDataAndRejectsStaleIdentity
{
    for (NSString *kind in @[@"feedbin", @"freshrss"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSString *suite = [@"PageswellCredentialTest." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        NSString *base = @"https://example.invalid/";
        NSMutableDictionary *credentials = [NSMutableDictionary dictionary];
        __block NSUInteger writes = 0;
        BOOL (^store)(NSString *) = ^BOOL(NSString *uuid) { writes++; credentials[uuid] = @(writes); return YES; };
        BOOL (^remove)(NSString *) = ^BOOL(NSString *uuid) { [credentials removeObjectForKey:uuid]; return YES; };
        NSError *error = nil;
        NSString *uuid = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:base expectedAccountID:nil inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertNotNil(uuid);
        XCTAssertNil(error);
        if (!uuid) { [defaults removePersistentDomainForName:suite]; continue; }
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        NSManagedObject *account = [[context executeFetchRequest:request error:nil] firstObject];
        NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
        [account setValue:cursor forKey:@"lastSyncAt"];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:account forKey:@"account"];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValue:feed forKey:@"feed"];
        [article setValue:@"kept body" forKey:@"content"];
        NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        [action setValuesForKeysWithDictionary:@{@"uuid":NSUUID.UUID.UUIDString, @"accountID":uuid, @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES}];
        XCTAssertTrue([context save:nil]);
        NSString *snapshot = [RRAccountStore remoteAccountIDForKind:kind name:@"test" baseURL:base inContext:context error:&error];
        XCTAssertEqualObjects(snapshot, uuid);
        XCTAssertNil(error);
        NSString *same = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:base expectedAccountID:snapshot inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertEqualObjects(same, uuid);
        XCTAssertNil(error);
        XCTAssertEqualObjects([account valueForKey:@"lastSyncAt"], cursor);
        XCTAssertEqualObjects([article valueForKey:@"content"], @"kept body");
        XCTAssertEqualObjects([action valueForKey:@"accountID"], uuid);
        XCTAssertEqualObjects(credentials[uuid], @2);
        XCTAssertEqual([context countForFetchRequest:request error:nil], 1u);
        XCTAssertEqualObjects([RRAccountStore deleteOnlineAccountAndCredentialWithID:uuid inContext:context defaults:defaults removeCredential:^BOOL(NSString *service, NSString *identifier) { return remove(identifier); } error:&error], kind);
        XCTAssertNil(error);
        NSString *replacement = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:base expectedAccountID:nil inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertNotNil(replacement);
        XCTAssertNotEqualObjects(replacement, uuid);
        XCTAssertNil(error);
        if (!replacement) { [defaults removePersistentDomainForName:suite]; continue; }
        NSString *stale = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:base expectedAccountID:snapshot inContext:context defaults:defaults storeCredential:store removeCredential:remove error:&error];
        XCTAssertNil(stale);
        XCTAssertNotNil(error);
        XCTAssertEqual(writes, 3u);
        XCTAssertNil(credentials[uuid]);
        XCTAssertEqualObjects(credentials[replacement], @3);
        [defaults removePersistentDomainForName:suite];
    }
}

- (void)testRemoteCredentialDeletionFailureRetainsLiveAccountAndRetriesOrphan
{
    for (NSString *kind in @[@"feedbin", @"freshrss"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSString *suite = [@"PageswellCredentialTest." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        NSMutableDictionary *credentials = [NSMutableDictionary dictionary];
        BOOL (^store)(NSString *) = ^BOOL(NSString *uuid) { credentials[uuid] = @"synthetic"; return YES; };
        NSError *error = nil;
        NSString *uuid = [RRAccountStore commitRemoteAccountKind:kind name:@"test" baseURL:@"https://example.invalid/" expectedAccountID:nil inContext:context defaults:defaults storeCredential:store removeCredential:^BOOL(NSString *identifier) { [credentials removeObjectForKey:identifier]; return YES; } error:&error];
        XCTAssertNotNil(uuid);
        if (!uuid) { [defaults removePersistentDomainForName:suite]; continue; }
        __block NSUInteger removals = 0;
        BOOL (^failRemove)(NSString *, NSString *) = ^BOOL(NSString *service, NSString *identifier) { removals++; return NO; };
        context.failNextSave = YES;
        NSString *removed = [RRAccountStore deleteOnlineAccountAndCredentialWithID:uuid inContext:context defaults:defaults removeCredential:failRemove error:&error];
        XCTAssertNil(removed);
        XCTAssertNotNil(error);
        XCTAssertEqual(removals, 0u);
        XCTAssertEqual(credentials.count, 1u);
        XCTAssertNil([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"]);
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        XCTAssertEqual([context countForFetchRequest:request error:nil], 1u);
        // Simulate cleanup intent interrupted before the database deletion committed.
        [defaults setObject:@{uuid:kind} forKey:@"RRRemoteCredentialCleanup"];
        [RRAccountStore retryRemoteCredentialCleanupInContext:context defaults:defaults removeCredential:failRemove];
        XCTAssertEqual(removals, 0u);
        XCTAssertNil([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"]);
        error = nil;
        removed = [RRAccountStore deleteOnlineAccountAndCredentialWithID:uuid inContext:context defaults:defaults removeCredential:failRemove error:&error];
        XCTAssertEqualObjects(removed, kind);
        XCTAssertEqual(error.code, 5);
        XCTAssertEqual(removals, 1u);
        XCTAssertEqual([context countForFetchRequest:request error:nil], 0u);
        XCTAssertEqualObjects([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"][uuid], kind);
        [RRAccountStore retryRemoteCredentialCleanupInContext:context defaults:defaults removeCredential:^BOOL(NSString *service, NSString *identifier) { XCTAssertEqualObjects(service, kind); [credentials removeObjectForKey:identifier]; return YES; }];
        XCTAssertEqual(credentials.count, 0u);
        XCTAssertNil([defaults dictionaryForKey:@"RRRemoteCredentialCleanup"]);
        [defaults removePersistentDomainForName:suite];
    }
}

- (void)testRemoteSyntheticKeychainCreateUpdateDelete
{
#if TARGET_OS_SIMULATOR
    XCTAssertEqualObjects(NSBundle.mainBundle.bundleIdentifier, @"org.pageswell.unitaudit.rework-reader");
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.unitaudit.rework-reader"]) return;
    XCTAssertFalse(RRPW109AuditEnabled());
    if (RRPW109AuditEnabled()) return;
    NSString *uuid = NSUUID.UUID.UUIDString;
    @try {
        XCTAssertTrue([RRFeedbinService storePassword:@"synthetic-first" forID:uuid]);
        XCTAssertTrue([RRFreshRSSService storeAuth:@"synthetic-other" accountID:uuid]);
        XCTAssertEqualObjects([RRFeedbinService passwordForID:uuid], @"synthetic-first");
        XCTAssertEqualObjects([RRFreshRSSService authForAccountID:uuid], @"synthetic-other");
        XCTAssertTrue([RRFeedbinService storePassword:@"synthetic-updated" forID:uuid]);
        XCTAssertEqualObjects([RRFeedbinService passwordForID:uuid], @"synthetic-updated");
        XCTAssertEqualObjects([RRFreshRSSService authForAccountID:uuid], @"synthetic-other");
        XCTAssertTrue([RRFeedbinService removeStoredCredentialsForAccountID:uuid]);
        XCTAssertNil([RRFeedbinService passwordForID:uuid]);
        XCTAssertEqualObjects([RRFreshRSSService authForAccountID:uuid], @"synthetic-other");
        XCTAssertTrue([RRFreshRSSService removeStoredCredentialsForAccountID:uuid]);
        XCTAssertNil([RRFreshRSSService authForAccountID:uuid]);
    } @finally {
        XCTAssertTrue([RRFeedbinService removeStoredCredentialsForAccountID:uuid]);
        XCTAssertTrue([RRFreshRSSService removeStoredCredentialsForAccountID:uuid]);
    }
#else
    XCTFail(@"Synthetic Keychain test requires the isolated iOS simulator host");
#endif
}

- (void)testFreshRSSWriteAuthenticationFailureThenRecoveredSession
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
    [action setValuesForKeysWithDictionary:@{@"uuid":@"action", @"accountID":@"auth-recovery", @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
    XCTAssertTrue([context save:nil]);
    NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    for (NSNumber *status in @[@401, @200]) {
        RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
            if ([request.request.URL.path hasSuffix:@"/token"]) {
                [self respondToFeedbinRequest:request status:status.integerValue body:status.integerValue == 200 ? @"new-test-token" : @"denied"];
            } else {
                XCTAssertEqual(status.integerValue, 200);
                XCTAssertTrue([request.request.URL.path hasSuffix:@"/edit-tag"]);
                [RRFreshRSSTestProtocol respondTo:request body:@"OK"];
            }
        }];
        XCTestExpectation *finished = [self expectationWithDescription:status.stringValue];
        [RRFreshRSSService flushPendingForAccountID:@"auth-recovery" service:service inContext:context completion:^(NSError *error) {
            if (status.integerValue == 401) XCTAssertEqual(error.code, 401); else XCTAssertNil(error);
            [finished fulfill];
        }];
        [self waitForExpectationsWithTimeout:5 handler:nil];
        XCTAssertEqual([context countForFetchRequest:actions error:nil], status.integerValue == 401 ? 1u : 0u);
    }
}

- (void)testBackgroundRefreshTTLPolicy
{
    NSDate *now = [NSDate dateWithTimeIntervalSince1970:10000];
    NSDate *recent = [now dateByAddingTimeInterval:-59];
    NSDate *expired = [now dateByAddingTimeInterval:-60];
    XCTAssertFalse(RRBackgroundFeedIsDue(NO, NO, nil, nil, now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, NO, recent, @"1", now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, YES, nil, @"1", now));
    XCTAssertFalse(RRBackgroundFeedIsDue(YES, YES, recent, @"1", now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, YES, expired, @"1", now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, YES, recent, @"invalid", now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, YES, recent, @"0", now));
    XCTAssertTrue(RRBackgroundFeedIsDue(YES, YES, [now dateByAddingTimeInterval:60], @"1", now));
}

- (void)testPendingArticleWritebackDoesNotPullArticlesAndQueuesManualRefresh
{
    NSError *fixtureError = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
    for (Class service in @[RRFreshRSSWritebackTestService.class, RRFeedbinWritebackTestService.class]) {
        RRCapturedArticlePullModes = [NSMutableArray array];
        RRCapturedRemoteCompletions = [NSMutableArray array];
        NSString *accountID = NSUUID.UUID.UUIDString;
        [service sendPendingActionsForAccountID:accountID completion:^(NSError *error) { XCTAssertNil(error); }];
        XCTAssertEqualObjects(RRCapturedArticlePullModes, (@[@NO]));
        RRCapturedRemoteCompletions[0](nil);
        XCTAssertEqualObjects(RRCapturedArticlePullModes, (@[@NO]));

        [service sendPendingActionsForAccountID:accountID completion:^(NSError *error) { XCTAssertNil(error); }];
        __block BOOL refreshed = NO;
        [service syncAccountID:accountID completion:^(NSError *error) {
            XCTAssertEqualObjects(error, fixtureError);
            refreshed = YES;
        }];
        XCTAssertEqualObjects(RRCapturedArticlePullModes, (@[@NO, @NO]));
        RRCapturedRemoteCompletions[1](nil);
        XCTAssertEqualObjects(RRCapturedArticlePullModes, (@[@NO, @NO, @YES]));
        RRCapturedRemoteCompletions[2](fixtureError);
        XCTAssertTrue(refreshed);
    }
    RRCapturedArticlePullModes = nil;
    RRCapturedRemoteCompletions = nil;
}

- (void)testAccountSyncMenuForEveryProvider
{
    for (NSString *kind in @[@"local", @"freshrss", @"feedbin"]) {
        NSString *accountID = NSUUID.UUID.UUIDString;
        NSString *key = [@"RRAccountSyncPolicy." stringByAppendingString:accountID];
        @try {
            RRAccountConfigurationViewController *controller = [[RRAccountConfigurationViewController alloc] initWithAccount:@{@"id":accountID,@"kind":kind,@"name":@"Fixture",@"baseURL":@""}];
            [controller loadViewIfNeeded];
            XCTAssertEqual([controller tableView:controller.tableView numberOfRowsInSection:1], 3);
            NSIndexPath *path = [NSIndexPath indexPathForRow:0 inSection:1];
            for (NSNumber *mode in @[@(RRAccountSyncPolicyBackground), @(RRAccountSyncPolicyOnStart), @(RRAccountSyncPolicyManual)]) {
                [RRAccountStore setSyncPolicy:mode.integerValue forAccountID:accountID];
                UITableViewCell *cell = [controller tableView:controller.tableView cellForRowAtIndexPath:path];
                UIButton *button = (UIButton *)cell.accessoryView;
                XCTAssertTrue([button isKindOfClass:UIButton.class]);
                XCTAssertEqualObjects(button.accessibilityIdentifier, @"pageswell.account.syncPolicy");
                XCTAssertTrue(button.showsMenuAsPrimaryAction);
                NSArray<UIAction *> *actions = (NSArray<UIAction *> *)button.menu.children;
                XCTAssertEqual(actions.count, 3u);
                NSArray *expected = @[@(RRAccountSyncPolicyBackground), @(RRAccountSyncPolicyManual), @(RRAccountSyncPolicyOnStart)];
                for (NSUInteger i = 0; i < actions.count; i++) {
                    XCTAssertEqual(actions[i].state, [expected[i] isEqual:mode] ? UIMenuElementStateOn : UIMenuElementStateOff);
                    if ([expected[i] isEqual:mode]) XCTAssertEqualObjects(button.accessibilityValue, actions[i].title);
                }
            }
        } @finally {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        }
    }
}

- (void)testAppearanceSwitchMappingAndCountIsolation
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *keys = @[@"RRReaderCustomUISize", @"RRReaderHideStarredCount", @"RRReaderHideUnreadCount", @"RRReaderHideAllCount", @"RRReaderHidesFeedIcons", @"kHideArticleDetial", RRReaderShowsArticleThumbnailsKey, @"RRReaderKeepsReadContrast"];
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    for (NSString *key in keys) saved[key] = [defaults objectForKey:key] ?: NSNull.null;
    @try {
        for (NSString *key in keys) {
            XCTAssertTrue(RRReaderIsAppearanceSwitch(key));
            [defaults setBool:NO forKey:key];
            XCTAssertEqual(RRReaderAppearanceSwitchEnabled(key), ![key isEqualToString:RRReaderShowsArticleThumbnailsKey]);
            [defaults setBool:YES forKey:key];
            XCTAssertEqual(RRReaderAppearanceSwitchEnabled(key), [key isEqualToString:RRReaderShowsArticleThumbnailsKey]);
            [defaults setBool:NO forKey:key];
        }
        XCTAssertFalse(RRReaderIsAppearanceSwitch(@"kEnterUnread"));
        [defaults setBool:YES forKey:@"RRReaderHideUnreadCount"];
        XCTAssertFalse(RRReaderShowsFilterCount(RRArticleFilterUnread));
        XCTAssertTrue(RRReaderShowsFilterCount(RRArticleFilterStarred));
        XCTAssertTrue(RRReaderShowsFilterCount(RRArticleFilterAll));
        XCTAssertTrue(RRReaderShowsFilterCount(RRArticleFilterNone));
        [defaults setBool:YES forKey:@"RRReaderHideStarredCount"];
        XCTAssertFalse(RRReaderShowsFilterCount(RRArticleFilterStarred));
        [defaults setBool:YES forKey:@"RRReaderHideAllCount"];
        XCTAssertFalse(RRReaderShowsFilterCount(RRArticleFilterAll));
    } @finally {
        for (NSString *key in keys) { if (saved[key] == NSNull.null) [defaults removeObjectForKey:key]; else [defaults setObject:saved[key] forKey:key]; }
    }
}

- (void)testAppearanceUIFontStyleAndRelativeSize
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *keys = @[@"RRReaderCustomUISize", @"RRReaderUIFont", @"RRReaderUISize", @"RRReaderUIScalePercent"];
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    for (NSString *key in keys) saved[key] = [defaults objectForKey:key] ?: NSNull.null;
    @try {
        [defaults setBool:YES forKey:@"RRReaderCustomUISize"];
        [defaults setObject:@"reader.appearance.font.system" forKey:@"RRReaderUIFont"];
        [defaults removeObjectForKey:@"RRReaderUIScalePercent"];
        [defaults setObject:@"reader.appearance.size.small" forKey:@"RRReaderUISize"];
        XCTAssertEqual(RRReaderUIScalePercent(defaults), 90);
        UIFont *small = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        [defaults setObject:@"reader.appearance.size.standard" forKey:@"RRReaderUISize"];
        UIFont *standard = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        [defaults setObject:@"reader.appearance.size.large" forKey:@"RRReaderUISize"];
        UIFont *large = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        XCTAssertLessThan(small.pointSize, standard.pointSize);
        XCTAssertGreaterThan(large.pointSize, standard.pointSize);
        XCTAssertEqual(RRReaderUIScalePercent(defaults), 115);
        [defaults setInteger:107 forKey:@"RRReaderUIScalePercent"];
        XCTAssertEqual(RRReaderUIScalePercent(defaults), 107);
        XCTAssertEqualWithAccuracy(RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular).pointSize / standard.pointSize, 1.07, 0.01);
        [defaults setInteger:999 forKey:@"RRReaderUIScalePercent"];
        XCTAssertEqual(RRReaderUIScalePercent(defaults), 115);
        [defaults removeObjectForKey:@"RRReaderUIScalePercent"];
        [defaults setObject:@"reader.appearance.font.serif" forKey:@"RRReaderUIFont"];
        UIFont *serif = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        XCTAssertNotNil(serif);
        [defaults setObject:@"reader.appearance.font.rounded" forKey:@"RRReaderUIFont"];
        XCTAssertNotNil(RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular));
        [defaults setBool:NO forKey:@"RRReaderCustomUISize"];
        [defaults setObject:@"reader.appearance.font.system" forKey:@"RRReaderUIFont"];
        UIFont *system = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        [defaults setObject:@"reader.appearance.size.small" forKey:@"RRReaderUISize"];
        XCTAssertEqualWithAccuracy(RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular).pointSize, system.pointSize, 0.01);
    } @finally {
        for (NSString *key in keys) { if (saved[key] == NSNull.null) [defaults removeObjectForKey:key]; else [defaults setObject:saved[key] forKey:key]; }
    }
}

- (void)testReaderSliderQuantizationAndAccessibility
{
    __block float lastLive = 0, lastCommit = 0;
    __block NSUInteger commits = 0;
    UISlider *slider = RRReaderMakeSlider(@"Size", 14, 32, 18, 1, @"%.0f", ^(float value) {
        lastLive = value;
    }, ^(float value) {
        lastCommit = value;
        commits++;
    });
    XCTAssertEqualWithAccuracy(slider.value, 18, 0.001);
    XCTAssertEqualObjects(slider.accessibilityValue, @"18");
    slider.value = 21.4;
    [slider sendActionsForControlEvents:UIControlEventValueChanged];
    XCTAssertEqualWithAccuracy(slider.value, 21, 0.001);
    XCTAssertEqualWithAccuracy(lastLive, 21, 0.001);
    XCTAssertEqualWithAccuracy(lastCommit, 21, 0.001);
    XCTAssertEqual(commits, 1u);
    [slider sendActionsForControlEvents:UIControlEventTouchUpInside];
    XCTAssertEqual(commits, 1u);
    [slider accessibilityIncrement];
    XCTAssertEqualWithAccuracy(slider.value, 22, 0.001);
    XCTAssertEqual(commits, 2u);
    [slider accessibilityDecrement];
    XCTAssertEqualWithAccuracy(slider.value, 21, 0.001);
    XCTAssertEqual(commits, 3u);
    UISlider *spacing = RRReaderMakeSlider(@"Spacing", 1, 3, 1.8, 0.1, @"%.1f", ^(float value) {}, ^(float value) {});
    spacing.value = 2.24;
    [spacing sendActionsForControlEvents:UIControlEventValueChanged];
    XCTAssertEqualWithAccuracy(spacing.value, 2.2, 0.001);
    XCTAssertEqualObjects(spacing.accessibilityValue, @"2.2");
}

- (void)testReadingFontCompatibilityAndUIIsolation
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *keys = @[@"kWebFont", @"RRReaderUIFont", @"RRReaderUIScalePercent", @"mainFont"];
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    for (NSString *key in keys) saved[key] = [defaults objectForKey:key] ?: NSNull.null;
    @try {
        NSArray *modern = @[@"-apple-system", @"sans-serif", @"serif", @"kaiti"];
        XCTAssertEqualObjects([RRWebStyleModel fontIdentifiers], modern);
        for (NSString *legacy in @[@"PingFangSC-Light", @"PingFangSC-Regular", @"PingFangSC-Medium"]) {
            [defaults setObject:legacy forKey:@"kWebFont"];
            XCTAssertEqualObjects([RRWebStyleModel currentStyle].font, @"sans-serif");
            XCTAssertEqualObjects([defaults stringForKey:@"kWebFont"], @"sans-serif");
            XCTAssertEqualObjects([RRWebStyleModel fontIdentifiers], modern);
        }
        [defaults setObject:@"SourceHanSerifCN" forKey:@"kWebFont"];
        [defaults setObject:@"reader.appearance.font.rounded" forKey:@"RRReaderUIFont"];
        [defaults setInteger:111 forKey:@"RRReaderUIScalePercent"];
        XCTAssertEqualObjects([RRWebStyleModel currentStyle].font, @"serif");
        XCTAssertEqualObjects([defaults stringForKey:@"kWebFont"], @"serif");
        XCTAssertEqualObjects([RRWebStyleModel CSSFontFamilyForIdentifier:@"serif"], @"'Songti SC',Georgia,serif");
        XCTAssertEqualObjects([RRWebStyleModel CSSFontFamilyForIdentifier:@"kaiti"], @"'Kaiti SC','STKaiti',Georgia,serif");
        XCTAssertEqualObjects([RRWebStyleModel CSSFontFamilyForIdentifier:@"sans-serif"], @"'PingFang SC',-apple-system,sans-serif");
        XCTAssertEqualObjects([RRWebStyleModel CSSFontFamilyForIdentifier:@"-apple-system"], @"-apple-system,sans-serif");
        XCTAssertEqualObjects([RRWebStyleModel CSSFontFamilyForIdentifier:@"\";unexpected"], @"-apple-system,sans-serif");
        [defaults setObject:@"-apple-system" forKey:@"kWebFont"];
        XCTAssertEqualObjects([RRWebStyleModel currentStyle].font, @"-apple-system");
        XCTAssertEqualObjects([defaults stringForKey:@"RRReaderUIFont"], @"reader.appearance.font.rounded");
        XCTAssertEqual(RRReaderUIScalePercent(defaults), 111);
        [defaults setObject:@"SourceHanSerifCN-Light" forKey:@"mainFont"];
        [RRWebStyleModel setupDefalut];
        XCTAssertNil([defaults objectForKey:@"mainFont"]);
        XCTAssertEqualObjects([defaults stringForKey:@"RRReaderUIFont"], @"reader.appearance.font.rounded");
        [defaults removeObjectForKey:@"RRReaderUIFont"];
        [defaults setObject:@"SourceHanSerifCN-Light" forKey:@"mainFont"];
        [RRWebStyleModel setupDefalut];
        XCTAssertNil([defaults objectForKey:@"mainFont"]);
        XCTAssertEqualObjects([defaults stringForKey:@"RRReaderUIFont"], @"reader.appearance.font.serif");
    } @finally {
        for (NSString *key in keys) { if (saved[key] == NSNull.null) [defaults removeObjectForKey:key]; else [defaults setObject:saved[key] forKey:key]; }
    }
}

- (void)testReadingBehaviorNewAccountPolicyPreservesLegacyAndExplicitChoices
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *legacy = NSUUID.UUID.UUIDString;
    NSString *newAccount = NSUUID.UUID.UUIDString;
    NSString *explicitAccount = NSUUID.UUID.UUIDString;
    NSArray *ids = @[legacy, newAccount, explicitAccount];
    @try {
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:legacy], RRAccountSyncPolicyBackground);
        [RRAccountStore initializeSyncPolicyForNewAccountID:newAccount];
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:newAccount], RRAccountSyncPolicyOnStart);
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyManual forAccountID:explicitAccount];
        [RRAccountStore initializeSyncPolicyForNewAccountID:explicitAccount];
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:explicitAccount], RRAccountSyncPolicyManual);
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyBackground forAccountID:newAccount];
        [RRAccountStore initializeSyncPolicyForNewAccountID:newAccount];
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:newAccount], RRAccountSyncPolicyBackground);
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:legacy], RRAccountSyncPolicyBackground);
    } @finally {
        for (NSString *identifier in ids) [defaults removeObjectForKey:[@"RRAccountSyncPolicy." stringByAppendingString:identifier]];
    }
}

- (void)testReadingBehaviorPartialSuccessOutcome
{
    XCTAssertFalse(RRReadingBehaviorBackgroundFailed(0, 0));
    XCTAssertFalse(RRReadingBehaviorBackgroundFailed(2, 0));
    XCTAssertFalse(RRReadingBehaviorBackgroundFailed(1, 1));
    XCTAssertTrue(RRReadingBehaviorBackgroundFailed(0, 2));
}

- (void)testReadingBehaviorUnreadScopeIncludesAllLiveAccountsOnly
{
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:nil]);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    for (NSString *kind in @[@"local", @"freshrss", @"feedbin"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid": kind, @"kind": kind}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"account": account}];
        for (NSNumber *read in @[@NO, @YES]) {
            NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
            [article setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"feed": feed, @"readed": read}];
        }
    }
    NSManagedObject *detached = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [detached setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"retainedAccountID": @"local", @"liked": @YES, @"readed": @NO}];
    NSError *error = nil;
    XCTAssertTrue([context save:&error]);
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    request.predicate = RRReadingBehaviorUnreadPredicate();
    XCTAssertEqual([context countForFetchRequest:request error:&error], 3u);
    RRReadStyle *style = [RRReadStyle new];
    style.allAccountsUnread = YES;
    style.onlyUnread = YES;
    request.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:request error:&error], 3u);
    XCTAssertTrue(style.usesUnifiedArticleList);
    RRFeedInfoListOtherModel *list = GetRRFeedInfoListOtherModel(@"Unread", @"", @"", @"startup-unread");
    list.readStyle = style;
    RRListInputer *input = [RRListInputer new];
    input.model = list;
    XCTAssertTrue([RRListInputer groupsArticlesByDayForModel:list]);
    XCTAssertEqual(input.fetchLimitCount, 20u);
    input.currentPage = 2;
    XCTAssertEqual(input.fetchLimitCount, 40u);
    NSArray *unread = [context executeFetchRequest:request error:&error];
    for (NSManagedObject *article in unread) {
        [article setValue:[article valueForKeyPath:@"feed.account.uuid"] forKey:@"title"];
        [article setValue:@YES forKey:@"liked"];
    }
    XCTAssertTrue([context save:&error]);
    style.onlyUnread = NO;
    request.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:request error:&error], 6u);
    style.liked = YES;
    request.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:request error:&error], 3u);
    style.articleSearchQuery = @"freshrss";
    request.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:request error:&error], 1u);
    style.liked = NO;
    style.onlyUnread = YES;
    request.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:request error:&error], 1u);
    style.articleSearchQuery = nil;
    request.predicate = style.predicate;
    for (NSManagedObject *article in [context executeFetchRequest:request error:&error]) [article setValue:@YES forKey:@"readed"];
    XCTAssertTrue([context save:&error]);
    XCTAssertEqual([context countForFetchRequest:request error:&error], 0u);
    XCTAssertNil(error);
}

- (void)testCrossAccountScrollReadHonorsOwningAccount
{
    NSString *enabled = NSUUID.UUID.UUIDString;
    NSString *disabled = NSUUID.UUID.UUIDString;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    @try {
        [RRAccountStore setMarksReadOnScroll:YES forAccountID:enabled];
        [RRAccountStore setMarksReadOnScroll:NO forAccountID:disabled];
        NSDictionary *pending = @{@"one":enabled, @"two":disabled};
        NSPredicate *scope = [RRListTableOutput crossAccountScrollReadPredicateForArticleAccounts:pending];
        XCTAssertNotNil(scope);
        NSDictionary *first = @{@"uuid":@"one", @"feed":@{@"account":@{@"uuid":enabled}}};
        NSDictionary *second = @{@"uuid":@"two", @"feed":@{@"account":@{@"uuid":disabled}}};
        NSDictionary *moved = @{@"uuid":@"one", @"feed":@{@"account":@{@"uuid":disabled}}};
        XCTAssertTrue([scope evaluateWithObject:first]);
        XCTAssertFalse([scope evaluateWithObject:second]);
        XCTAssertFalse([scope evaluateWithObject:moved]);
        [RRAccountStore setMarksReadOnScroll:NO forAccountID:enabled];
        XCTAssertNil([RRListTableOutput crossAccountScrollReadPredicateForArticleAccounts:pending]);
    } @finally {
        for (NSString *accountID in @[enabled, disabled]) [defaults removeObjectForKey:[@"RRMarkReadOnScroll." stringByAppendingString:accountID]];
    }
}

- (void)testAccountSyncPolicyDefaultAndIsolation
{
    NSString *local = NSUUID.UUID.UUIDString;
    NSString *remote = NSUUID.UUID.UUIDString;
    NSString *localKey = [@"RRAccountSyncPolicy." stringByAppendingString:local];
    NSString *remoteKey = [@"RRAccountSyncPolicy." stringByAppendingString:remote];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    @try {
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:local], RRAccountSyncPolicyBackground);
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:remote], RRAccountSyncPolicyBackground);
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyOnStart forAccountID:local];
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyManual forAccountID:remote];
        XCTAssertEqual([defaults integerForKey:localKey], RRAccountSyncPolicyOnStart);
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:remote], RRAccountSyncPolicyManual);
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyBackground forAccountID:local];
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:local], RRAccountSyncPolicyBackground);
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:remote], RRAccountSyncPolicyManual);
        [defaults setObject:@99 forKey:localKey];
        XCTAssertEqual([RRAccountStore syncPolicyForAccountID:local], RRAccountSyncPolicyManual);
    } @finally {
        [defaults removeObjectForKey:localKey];
        [defaults removeObjectForKey:remoteKey];
    }
}

- (void)testAccountSyncPolicyFiltersAllAccountKinds
{
    NSString *local = NSUUID.UUID.UUIDString, *fresh = NSUUID.UUID.UUIDString, *feedbin = NSUUID.UUID.UUIDString;
    NSArray *accounts = @[@{@"id":local,@"kind":@"local"}, @{@"id":fresh,@"kind":@"freshrss"}, @{@"id":feedbin,@"kind":@"feedbin"}];
    @try {
        XCTAssertEqualObjects([RRAccountStore automaticRefreshAccountsFromAccounts:accounts background:YES], accounts);
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyManual forAccountID:local];
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyOnStart forAccountID:fresh];
        XCTAssertEqualObjects([RRAccountStore automaticRefreshAccountsFromAccounts:accounts background:YES], (@[accounts[2]]));
        XCTAssertEqualObjects([RRAccountStore automaticRefreshAccountsFromAccounts:accounts background:NO], (@[accounts[1], accounts[2]]));
        [RRAccountStore setSyncPolicy:RRAccountSyncPolicyManual forAccountID:feedbin];
        XCTAssertEqual([RRAccountStore automaticRefreshAccountsFromAccounts:accounts background:YES].count, 0u);
        XCTAssertEqualObjects([RRAccountStore automaticRefreshAccountsFromAccounts:accounts background:NO], (@[accounts[1]]));
    } @finally {
        for (NSString *accountID in @[local, fresh, feedbin]) [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"RRAccountSyncPolicy." stringByAppendingString:accountID]];
    }
}

- (void)testBackgroundRefreshPreservesPendingAndLimitsSubmissionRate
{
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 0, 1000, NO, YES));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(YES, 0, 1000, NO, YES));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(NO, 1000, 1000, NO, YES));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(NO, 1000, 1899, NO, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 1900, NO, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 999, NO, YES));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(YES, 1000, 2000, YES, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 1000, YES, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 1029, YES, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 1030, YES, YES));
    XCTAssertTrue(RRBackgroundSubmissionAllowed(NO, 1000, 1001, YES, NO));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(NO, 1000, 1001, NO, NO));
    XCTAssertFalse(RRBackgroundSubmissionAllowed(YES, 1000, 1001, YES, NO));
}

- (void)testPW109FreshRSSServerWatermarkAndOverlap
{
    NSDate *server = RRFreshRSSServerWatermark(@1795508242);
    XCTAssertEqualWithAccuracy(server.timeIntervalSince1970, 1795508242, 0.001);
    XCTAssertEqualObjects(server, RRFreshRSSServerWatermark(@"1795508242"));
    XCTAssertNil(RRFreshRSSServerWatermark(nil));
    XCTAssertNil(RRFreshRSSServerWatermark(@"1795508242x"));
    XCTAssertNil(RRFreshRSSServerWatermark(@1795508242000LL));
    XCTAssertEqual(RRFreshRSSOverlapStart(server), 1795504642LL);
}

- (void)testUnsubscribeRetainsSavedArticlesInOriginalAccountOnly
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [feed setValuesForKeysWithDictionary:@{@"uuid": @"local-feed", @"account": account, @"title": @"Original source"}];
    for (NSNumber *flag in @[@0, @1, @2]) {
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid": flag.stringValue, @"feed": feed, @"liked": @(flag.integerValue == 1), @"readlater": @(flag.integerValue == 2), @"content": @"saved body"}];
    }
    XCTAssertTrue([context save:nil]);
    NSManagedObjectID *feedID = feed.objectID;
    NSError *error = nil;
    context.failNextSave = YES;
    XCTAssertFalse([RRAccountStore deleteLocalFeedID:feedID inContext:context error:&error]);
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    XCTAssertEqual([context countForFetchRequest:articles error:nil], 3u);
    error = nil;
    XCTAssertTrue([RRAccountStore deleteLocalFeedID:feedID inContext:context error:&error]);
    XCTAssertNil(error);
    NSArray *retained = [context executeFetchRequest:articles error:&error];
    XCTAssertEqual(retained.count, 2u);
    for (NSManagedObject *article in retained) {
        XCTAssertNil([article valueForKey:@"feed"]);
        XCTAssertEqualObjects([article valueForKey:@"retainedAccountID"], @"local");
        XCTAssertEqualObjects([article valueForKey:@"retainedFeedTitle"], @"Original source");
        XCTAssertEqualObjects([article valueForKey:@"content"], @"saved body");
    }
    RRReadStyle *style = [RRReadStyle new]; style.accountID = @"local";
    articles.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 0u);
    style.liked = YES; articles.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1u);
    style.liked = NO; style.readlater = YES; articles.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1u);
    style.accountID = @"different-account"; articles.predicate = style.predicate;
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 0u);
    XCTAssertEqualObjects([RRAccountStore deleteAccountDataWithID:@"local" kinds:@[@"local"] inContext:context error:&error], @"local");
    articles.predicate = nil;
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 0u);
    XCTAssertNil(error);
}

- (void)testRemoteRetainedArticleReattachesWithoutDuplication
{
    for (NSString *kind in @[@"freshrss", @"feedbin"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid": @"remote", @"kind": kind}];
        NSManagedObject *saved = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        BOOL fresh = [kind isEqualToString:@"freshrss"];
        NSString *remoteID = fresh ? @"tag:google.com,2005:reader/item/0000000000000001" : @"1";
        [saved setValuesForKeysWithDictionary:@{@"uuid": @"original", @"remoteID": remoteID, @"retainedAccountID": @"remote", @"retainedFeedTitle": @"Old", @"readlater": @YES, @"content": @"body"}];
        NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [other setValuesForKeysWithDictionary:@{@"uuid": @"other", @"remoteID": remoteID, @"retainedAccountID": @"other-account", @"liked": @YES}];
        XCTAssertTrue([context save:nil]);
        NSError *error = nil;
        if (fresh) {
            NSArray *subs = @[@{@"id": @"feed/1", @"url": @"https://example.com/feed", @"title": @"New"}];
            NSArray *items = @[@{@"id": remoteID, @"origin": @{@"streamId": @"feed/1"}, @"categories": @[]}];
            error = [RRFreshRSSService importSubscriptions:subs items:items accountID:@"remote" finalCursor:NSDate.date inContext:context];
        } else {
            NSArray *subs = @[@{@"feed_id": @1, @"feed_url": @"https://example.com/feed", @"title": @"New"}];
            NSArray *items = @[@{@"id": @1, @"feed_id": @1, @"created_at": @"2026-11-22T00:00:00.000Z"}];
            error = [RRFeedbinService importSubscriptions:subs entries:items unread:[NSSet set] starred:[NSSet set] accountID:@"remote" finalCursor:NSDate.date inContext:context];
        }
        XCTAssertNil(error);
        XCTAssertEqualObjects([saved valueForKey:@"uuid"], @"original");
        XCTAssertEqualObjects([saved valueForKeyPath:@"feed.account.uuid"], @"remote");
        XCTAssertNil([saved valueForKey:@"retainedAccountID"]);
        XCTAssertTrue([[saved valueForKey:@"readlater"] boolValue]);
        XCTAssertEqualObjects([saved valueForKey:@"content"], @"body");
        XCTAssertEqualObjects([other valueForKey:@"retainedAccountID"], @"other-account");
        NSFetchRequest *all = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        XCTAssertEqual([context countForFetchRequest:all error:&error], 2u);
    }
}

- (void)testModel6To7MigrationPreservesExistingStore
{
    NSURL *momd = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *old = [[NSManagedObjectModel alloc] initWithContentsOfURL:[momd URLByAppendingPathComponent:@"Model 6.mom"]];
    NSManagedObjectModel *current = [[NSManagedObjectModel alloc] initWithContentsOfURL:momd];
    XCTAssertNotNil(old);
    XCTAssertNotNil(current.entitiesByName[@"EntityFeedArticle"].attributesByName[@"retainedAccountID"]);
    if (!old || !current) return;
    NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]);
    NSURL *url = [directory URLByAppendingPathComponent:@"migration.sqlite"];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:old];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store);
    if (!store) { [NSFileManager.defaultManager removeItemAtURL:directory error:nil]; return; }
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    NSDate *cursor = [NSDate dateWithTimeIntervalSince1970:10000];
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValuesForKeysWithDictionary:@{@"uuid": @"migration-account", @"kind": @"freshrss", @"lastSyncAt": cursor}];
    NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [feed setValuesForKeysWithDictionary:@{@"uuid": @"migration-feed", @"account": account}];
    NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [article setValuesForKeysWithDictionary:@{@"uuid": @"migration-article", @"feed": feed, @"liked": @YES, @"readlater": @YES, @"content": @"preserve"}];
    NSManagedObject *action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
    [action setValuesForKeysWithDictionary:@{@"uuid": @"migration-action", @"accountID": @"migration-account", @"kind": @"liked", @"articleRemoteID": @"1", @"desiredValue": @YES}];
    XCTAssertTrue([context save:&error]);
    [context reset];
    XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
    coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:current];
    NSDictionary *options = @{NSMigratePersistentStoresAutomaticallyOption: @YES, NSInferMappingModelAutomaticallyOption: @YES};
    store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:options error:&error];
    XCTAssertNotNil(store);
    if (!store) { [NSFileManager.defaultManager removeItemAtURL:directory error:nil]; return; }
    context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
    article = [[context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"] error:&error] firstObject];
    XCTAssertEqualObjects([article valueForKey:@"uuid"], @"migration-article");
    XCTAssertEqualObjects([article valueForKey:@"content"], @"preserve");
    XCTAssertEqualObjects([article valueForKeyPath:@"feed.account.uuid"], @"migration-account");
    XCTAssertEqualObjects([article valueForKeyPath:@"feed.account.lastSyncAt"], cursor);
    XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);
    XCTAssertTrue([[article valueForKey:@"readlater"] boolValue]);
    XCTAssertNil([article valueForKey:@"retainedAccountID"]);
    XCTAssertEqual([context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"] error:&error], 1u);
    XCTAssertNil(error);
    [context reset];
    XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:directory error:&error]);
}

- (void)testFreshRSSStatePaginationCycleFailsWithoutReturningPartialState
{
    __block NSUInteger calls = 0;
    RRFreshRSSService *service = [self freshRSSServiceWithHandler:^(NSURLProtocol *request) {
        calls++;
        NSString *token = calls == 1 ? @"11" : (calls == 2 ? @"22" : @"11");
        NSString *body = [NSString stringWithFormat:@"{\"itemRefs\":[{\"id\":\"1\"}],\"continuation\":\"%@\"}", token];
        [RRFreshRSSTestProtocol respondTo:request body:body];
    }];
    XCTestExpectation *finished = [self expectationWithDescription:@"cycle rejected"];
    [RRFreshRSSService fetchStateIDs:@"starred" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *ids, NSError *error) {
        XCTAssertNil(ids);
        XCTAssertNotNil(error);
        [finished fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
    XCTAssertEqual(calls, 3u);
}

- (void)testLocalSubscriptionFolderAndRetainedArticleSQLiteRoundTrip
{
    NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]);
    NSURL *url = [directory URLByAppendingPathComponent:@"local.sqlite"];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store); if (!store) return;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
    NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [local setValuesForKeysWithDictionary:@{@"uuid": @"local", @"kind": @"local"}];
    NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [other setValuesForKeysWithDictionary:@{@"uuid": @"other", @"kind": @"freshrss"}];
    MWFeedInfo *info = [MWFeedInfo new]; info.url = [NSURL URLWithString:@"https://example.com/a.xml"]; info.title = @"Local source";
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:@"Actual folder" inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:@"Actual folder" inContext:context error:&error]);
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    feeds.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", @"local"];
    XCTAssertEqual([context countForFetchRequest:feeds error:&error], 1u);
    NSManagedObject *feed = [[context executeFetchRequest:feeds error:&error] firstObject];
    XCTAssertEqual([[feed valueForKey:@"hub"] count], 1u);
    NSString *articleUUID = NSUUID.UUID.UUIDString;
    NSString *link = @"https://example.com/article";
    NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [article setValuesForKeysWithDictionary:@{@"uuid":articleUUID, @"feed":feed, @"liked":@YES, @"readlater":@YES, @"identifier":@"id-1", @"link":link, @"content":@"preserve", @"readed":@YES}];
    NSManagedObject *foreign = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
    [foreign setValuesForKeysWithDictionary:@{@"uuid":NSUUID.UUID.UUIDString, @"retainedAccountID":@"other", @"liked":@YES, @"link":link, @"identifier":@"id-1"}];
    XCTAssertTrue([context save:&error]);
    XCTAssertTrue([RRAccountStore deleteLocalFeedID:feed.objectID inContext:context error:&error]);
    [context reset]; XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
    coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store); if (!store) return;
    context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
    NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    RRReadStyle *style = [RRReadStyle new]; style.accountID = @"local"; style.liked = YES;
    articles.predicate = [style predicateWithAccountFeedIDs:@[]];
    NSArray *saved = [context executeFetchRequest:articles error:&error];
    XCTAssertEqual(saved.count, 1u); XCTAssertEqualObjects([saved.firstObject valueForKey:@"uuid"], articleUUID);
    style.liked = NO; style.readlater = YES; articles.predicate = [style predicateWithAccountFeedIDs:@[]];
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1u);
    MWFeedInfo *wrong = [MWFeedInfo new]; wrong.url = [NSURL URLWithString:@"https://example.com/wrong.xml"]; wrong.title = info.title;
    XCTAssertTrue([RRAccountStore storeLocalSubscription:wrong folder:nil inContext:context error:&error]);
    feed = [[context executeFetchRequest:feeds error:&error] firstObject];
    XCTAssertNil([RRAccountStore reattachLocalArticleWithIdentifier:@"id-1" link:link toFeed:feed inContext:context error:&error]);
    XCTAssertTrue([RRAccountStore storeLocalSubscription:info folder:@"Actual folder" inContext:context error:&error]);
    feeds.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@ AND url == %@", @"local", info.url];
    feed = [[context executeFetchRequest:feeds error:&error] firstObject];
    XCTAssertNotNil(feed);
    article = [RRAccountStore reattachLocalArticleWithIdentifier:@"id-1" link:link toFeed:feed inContext:context error:&error];
    XCTAssertEqualObjects([article valueForKey:@"uuid"], articleUUID);
    XCTAssertTrue([[article valueForKey:@"readed"] boolValue]); XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);
    XCTAssertTrue([context save:&error]);
    articles.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", articleUUID]; XCTAssertEqual([context countForFetchRequest:articles error:&error], 1u);
    style.readlater = NO; style.liked = YES; articles.predicate = [style predicateWithAccountFeedIDs:@[feed.objectID]];
    XCTAssertEqual([context countForFetchRequest:articles error:&error], 1u);
    XCTAssertNil(error);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"RRRetainedLocalSource." stringByAppendingString:articleUUID]];
    [context reset]; [coordinator removePersistentStore:store error:nil]; [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
}

- (void)testLargeSQLiteSearchUsesScopedObjectIDsAndBoundedPage
{
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"]];
    NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error = nil; XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]);
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:[directory URLByAppendingPathComponent:@"search.sqlite"] options:nil error:&error];
    XCTAssertNotNil(store); if (!store) return;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
    __block NSError *failure = nil;
    NSString *body = [@"正文内容 " stringByPaddingToLength:2048 withString:@"测试文章 abc " startingAtIndex:0];
    [context performBlockAndWait:^{
        for (NSString *accountID in @[@"target", @"foreign"]) {
            NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context]; [account setValue:accountID forKey:@"uuid"];
            NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context]; [feed setValue:account forKey:@"account"]; [feed setValue:accountID forKey:@"uuid"];
            NSUInteger n = [accountID isEqual:@"target"] ? 10000 : 10;
            for (NSUInteger i = 0; i < n; i++) {
                NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
                [article setValuesForKeysWithDictionary:@{@"uuid":NSUUID.UUID.UUIDString, @"feed":feed, @"title":i % 2 == 0 ? @"中文123" : @"其他", @"content":body, @"date":[NSDate dateWithTimeIntervalSince1970:i], @"readed":@(i % 4 == 0)}];
            }
        }
        XCTAssertTrue([context save:&failure]); [context reset];
    }];
    RRReadStyle *style = [RRReadStyle new]; style.accountID = @"target"; style.articleSearchQuery = @"中文123";
    NSPredicate *predicate = style.predicate; NSArray *sort = @[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]];
    XCTestExpectation *done = [self expectationWithDescription:@"private context search"];
    [context performBlock:^{
        XCTAssertFalse(NSThread.isMainThread);
        NSUInteger total = 0, unread = 0; NSError *queryError = nil;
        NSArray *ids = [RRListInputer backgroundSearchIDsInContext:context predicate:predicate sort:sort limit:20 total:&total unread:&unread error:&queryError];
        XCTAssertNil(queryError); XCTAssertEqual(total, 5000u); XCTAssertEqual(unread, 2500u); XCTAssertEqual(ids.count, 20u);
        for (NSManagedObjectID *oid in ids) XCTAssertEqualObjects([[context objectWithID:oid] valueForKeyPath:@"feed.account.uuid"], @"target");
        [context reset]; [done fulfill];
    }];
    [self waitForExpectationsWithTimeout:60 handler:nil];
    [coordinator removePersistentStore:store error:nil]; [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
}

- (void)testSharedRefreshStateAndCoalescing
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    NSString *accountID = NSUUID.UUID.UUIDString;
    __block NSUInteger changes = 0;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:RRAccountRefreshStateDidChange object:nil queue:nil usingBlock:^(NSNotification *note) { if ([note.object isEqual:accountID]) changes++; }];
    XCTestExpectation *done = [self expectationWithDescription:@"shared completion"];
    [loader refreshAccountID:accountID completion:^(NSError *failure){ XCTAssertFalse([loader isRefreshingAccountID:accountID]); [done fulfill]; }];
    XCTestExpectation *joined = [self expectationWithDescription:@"joined completion"];
    [loader refreshAccountID:accountID completion:^(NSError *failure) { XCTAssertEqual(failure.code, 1); [joined fulfill]; }];
    XCTAssertTrue([loader isRefreshingAccountID:accountID]);
    XCTAssertEqual(loader.startedAccounts.count, 1u);
    loader.pendingRequests[accountID]([NSError errorWithDomain:@"Test" code:1 userInfo:nil]); [loader.pendingRequests removeAllObjects];
    [self waitForExpectationsWithTimeout:2 handler:nil];
    XCTAssertEqual(changes, 2u);
    XCTAssertFalse([loader isRefreshingAccountID:accountID]);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
}


// P0: a failed account removal must not discard pending writes or other accounts.
- (void)testDeletingRemoteAccountSaveFailureRetainsOtherAccount
{
    RRFailingSaveContext *context = [self transactionTestContext];
    for (NSString *accountID in @[@"remove-me", @"keep-me"]) {
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":@"feedbin"}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid":[accountID stringByAppendingString:@"-feed"], @"account":account}];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":[accountID stringByAppendingString:@"-article"], @"feed":feed, @"readlater":@YES, @"liked":@YES}];
        NSManagedObject *pending = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        [pending setValuesForKeysWithDictionary:@{@"uuid":[accountID stringByAppendingString:@"-pending"], @"accountID":accountID, @"articleRemoteID":@"1", @"kind":@"liked", @"desiredValue":@YES, @"createdAt":NSDate.date}];
        NSManagedObject *retained = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [retained setValuesForKeysWithDictionary:@{@"uuid":[accountID stringByAppendingString:@"-retained"], @"retainedAccountID":accountID, @"readlater":@YES}];
    }
    NSError *error = nil;
    XCTAssertTrue([context save:&error]);
    context.failNextSave = YES;
    XCTAssertNil([RRAccountStore deleteAccountDataWithID:@"remove-me" kinds:@[@"feedbin"] inContext:context error:&error]);
    XCTAssertNotNil(error);
    for (NSString *accountID in @[@"remove-me", @"keep-me"]) {
        NSFetchRequest *accounts = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        accounts.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", accountID];
        XCTAssertEqual([context countForFetchRequest:accounts error:nil], 1u);
        NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        actions.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        XCTAssertEqual([context countForFetchRequest:actions error:nil], 1u);
        NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        articles.predicate = [NSPredicate predicateWithFormat:@"feed.account.uuid == %@ OR (feed == nil AND retainedAccountID == %@)", accountID, accountID];
        XCTAssertEqual([context countForFetchRequest:articles error:nil], 2u);
    }
    error = nil;
    XCTAssertEqualObjects([RRAccountStore deleteAccountDataWithID:@"remove-me" kinds:@[@"feedbin"] inContext:context error:&error], @"feedbin");
    XCTAssertNil(error);
    for (NSString *accountID in @[@"remove-me", @"keep-me"]) {
        NSUInteger expected = [accountID isEqualToString:@"keep-me"] ? 1u : 0u;
        NSFetchRequest *accounts = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        accounts.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", accountID];
        XCTAssertEqual([context countForFetchRequest:accounts error:nil], expected);
        NSFetchRequest *actions = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        actions.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        XCTAssertEqual([context countForFetchRequest:actions error:nil], expected);
        NSFetchRequest *articles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        articles.predicate = [NSPredicate predicateWithFormat:@"feed.account.uuid == %@ OR (feed == nil AND retainedAccountID == %@)", accountID, accountID];
        XCTAssertEqual([context countForFetchRequest:articles error:nil], expected * 2u);
    }
}

// P0: a failed folder rename keeps the stable folder ID and feed membership.
- (void)testLocalFolderRenameSaveFailureKeepsMembership
{
    RRFailingSaveContext *context = [self transactionTestContext];
    NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
    [account setValuesForKeysWithDictionary:@{@"uuid":@"local", @"kind":@"local"}];
    NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
    [folder setValuesForKeysWithDictionary:@{@"uuid":@"stable-id", @"title":@"Original", @"account":account}];
    NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
    [feed setValuesForKeysWithDictionary:@{@"uuid":@"feed-id", @"account":account, @"hub":[NSSet setWithObject:folder]}];
    NSError *error = nil;
    XCTAssertTrue([context save:&error]);
    NSManagedObjectID *folderID = folder.objectID;
    context.failNextSave = YES;
    XCTAssertFalse([RRAccountStore changeLocalFolderID:folderID accountID:@"local" title:@"Changed" remove:NO inContext:context error:&error]);
    XCTAssertNotNil(error);
    error = nil;
    folder = [context existingObjectWithID:folderID error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects([folder valueForKey:@"title"], @"Original");
    XCTAssertEqualObjects([folder valueForKey:@"uuid"], @"stable-id");
    XCTAssertEqual([[folder valueForKey:@"infos"] count], 1u);
    error = nil;
    XCTAssertTrue([RRAccountStore changeLocalFolderID:folderID accountID:@"local" title:@"Changed" remove:NO inContext:context error:&error]);
    XCTAssertNil(error);
    XCTAssertEqualObjects([folder valueForKey:@"title"], @"Changed");
    XCTAssertEqualObjects([folder valueForKey:@"uuid"], @"stable-id");
    XCTAssertEqual([[folder valueForKey:@"infos"] count], 1u);
}

// P1: HTML image rewriting is lazy, keeps 1px pixels untouched, and does not predownload.
- (void)testOnDemandArticleImageHTMLRewrite
{
    NSURL *base = [NSURL URLWithString:@"https://example.com/posts/entry"];
    NSString *html = @"<p><img src=\"../img/photo.jpg\" srcset=\"large.jpg 2x\" alt=\"photo\"><img width=\"1\" src=\"https://example.com/pixel.gif\"><img src=\"data:image/png;base64,Zm9v\"><picture><source srcset=\"mobile.jpg\"><img data-src=\"https://example.com/lazy.png\" src=\"fallback.png\"></picture></p>";
    NSString *rewritten = RRReaderCachedImageHTML(html, base);
    XCTAssertTrue([rewritten containsString:@"src=\"innerhttps://example.com/img/photo.jpg\""]);
    XCTAssertTrue([rewritten containsString:@"alt=\"photo\""]);
    XCTAssertTrue([rewritten containsString:@"src=\"https://example.com/pixel.gif\""]);
    XCTAssertTrue([rewritten containsString:@"src=\"data:image/png;base64,Zm9v\""]);
    XCTAssertTrue([rewritten containsString:@"src=\"innerhttps://example.com/lazy.png\""]);
    XCTAssertFalse([rewritten containsString:@"srcset="]);
    XCTAssertFalse([rewritten containsString:@"<source"]);
}


- (void)testAccountRefreshCanStartAgainImmediatelyAfterCompletion
{
    RRAccountRefreshTestLoader *loader = [RRAccountRefreshTestLoader new];
    NSString *accountID = NSUUID.UUID.UUIDString;
    XCTestExpectation *done = [self expectationWithDescription:@"both refreshes complete"];
    [loader refreshAccountID:accountID completion:^(NSError *error) {
        XCTAssertNil(error);
        [loader refreshAccountID:accountID completion:^(NSError *retryError) {
            XCTAssertNil(retryError);
            [done fulfill];
        }];
        XCTAssertTrue([loader isRefreshingAccountID:accountID]);
        XCTAssertEqualObjects(loader.startedAccounts, (@[accountID, accountID]));
        loader.pendingRequests[accountID](nil);
    }];
    loader.pendingRequests[accountID](nil);
    [self waitForExpectationsWithTimeout:2 handler:nil];
}

// D03: fallback classification must ignore markup that cannot display article content.
- (void)testReaderNonRenderedHTMLFallsBackWithoutDroppingVisibleMedia
{
    RRFeedArticleModel *article = [RRFeedArticleModel new];
    article.summary = @"<p>Available summary</p>";
    NSArray *empty = @[@"<!-- <img src='hidden.png'> -->", @"<STYLE>.example { color:red }</STYLE>", @"<SCRIPT>var image = '<img src=hidden>'; </SCRIPT>", @"<p>\u200B\uFEFF&nbsp;</p>"];
    for (NSString *content in empty) {
        article.content = content;
        BOOL usedSummary = NO;
        XCTAssertEqualObjects([article readableHTMLUsingSummary:&usedSummary], article.summary);
        XCTAssertTrue(usedSummary);
    }
    article.content = @"<style>p { color:red }</style><p>Visible body</p>";
    BOOL usedSummary = YES;
    XCTAssertEqualObjects([article readableHTMLUsingSummary:&usedSummary], article.content);
    XCTAssertFalse(usedSummary);
    article.content = @"<!-- comment --><img src='https://fixture.invalid/visible.png'>";
    XCTAssertEqualObjects([article readableHTMLUsingSummary:&usedSummary], article.content);
    XCTAssertFalse(usedSummary);
    article.content = @"<style>p { color:red }</style>";
    article.summary = @"<!-- hidden -->";
    XCTAssertNil([article readableHTMLUsingSummary:&usedSummary]);
    XCTAssertFalse(usedSummary);
}

// D04: a read-later-only article remains accessible in its original account after unsubscribe and store reopen.
- (void)testReadLaterOnlyRetainedArticleReopensAndCancelsWithoutCrossAccountWrite
{
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"]];
    NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]);
    NSURL *url = [directory URLByAppendingPathComponent:@"later.sqlite"];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
    XCTAssertNotNil(store); if (!store) return;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
    NSString *uuid = NSUUID.UUID.UUIDString;
    NSString *otherUUID = NSUUID.UUID.UUIDString;
    @try {
        NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [local setValuesForKeysWithDictionary:@{@"uuid":@"local", @"kind":@"local"}];
        NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [other setValuesForKeysWithDictionary:@{@"uuid":@"other", @"kind":@"feedbin"}];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid":NSUUID.UUID.UUIDString, @"account":local, @"title":@"Source", @"url":[NSURL URLWithString:@"https://fixture.invalid/rss"]}];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":uuid, @"feed":feed, @"liked":@NO, @"readlater":@NO, @"content":@"Saved body", @"link":@"https://fixture.invalid/article"}];
        NSManagedObject *foreign = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [foreign setValuesForKeysWithDictionary:@{@"uuid":otherUUID, @"retainedAccountID":@"other", @"liked":@NO, @"readlater":@YES, @"link":@"https://fixture.invalid/article"}];
        XCTAssertTrue([context save:&error]);
        NSDate *savedAt = [NSDate dateWithTimeIntervalSince1970:1000];
        NSDictionary *saveLater = @{@"readlater":@YES, @"readlatertime":savedAt};
        XCTAssertTrue([RRPendingActionStore applyLocalValues:saveLater toArticleUUID:uuid inContext:context error:&error]);
        XCTAssertTrue([RRAccountStore deleteLocalFeedID:feed.objectID inContext:context error:&error]);
        [context reset];
        XCTAssertTrue([coordinator removePersistentStore:store error:&error]);
        store = nil;
        coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
        store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:nil error:&error];
        XCTAssertNotNil(store); if (!store) return;
        context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType]; context.persistentStoreCoordinator = coordinator;
        RRReadStyle *style = [RRReadStyle new]; style.accountID = @"local"; style.readlater = YES;
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = [style predicateWithAccountFeedIDs:@[]];
        NSArray *saved = [context executeFetchRequest:request error:&error];
        XCTAssertEqual(saved.count, 1u);
        article = saved.firstObject;
        XCTAssertEqualObjects([article valueForKey:@"uuid"], uuid);
        XCTAssertEqualObjects([article valueForKey:@"content"], @"Saved body");
        XCTAssertEqualObjects([article valueForKey:@"readlatertime"], savedAt);
        XCTAssertFalse([[article valueForKey:@"liked"] boolValue]);
        NSDictionary *cancelLater = @{@"readlater":@NO, @"readlatertime":NSNull.null};
        XCTAssertTrue([RRPendingActionStore applyLocalValues:cancelLater toArticleUUID:uuid inContext:context error:&error]);
        XCTAssertEqual([context countForFetchRequest:request error:&error], 0u);
        style.accountID = @"other"; request.predicate = [style predicateWithAccountFeedIDs:@[]];
        saved = [context executeFetchRequest:request error:&error];
        XCTAssertEqual(saved.count, 1u);
        XCTAssertEqualObjects([saved.firstObject valueForKey:@"uuid"], otherUUID);
        NSFetchRequest *pending = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        XCTAssertEqual([context countForFetchRequest:pending error:&error], 0u);
        XCTAssertNil(error);
    } @finally {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"RRRetainedLocalSource." stringByAppendingString:uuid]];
        [context reset]; if (store) [coordinator removePersistentStore:store error:nil];
        [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
    }
}

// Detached remote copies are local-only until a matching subscription reattaches them.
- (void)testDetachedRemoteReadLaterAndStateEditsDoNotEnqueueWriteback
{
    for (NSString *kind in @[@"feedbin", @"freshrss"]) {
        RRFailingSaveContext *context = [self transactionTestContext];
        NSString *accountID = NSUUID.UUID.UUIDString;
        NSString *uuid = NSUUID.UUID.UUIDString;
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValuesForKeysWithDictionary:@{@"uuid":accountID, @"kind":kind}];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"uuid":uuid, @"remoteID":@"123", @"retainedAccountID":accountID, @"readlater":@YES, @"liked":@NO, @"readed":@NO}];
        XCTAssertTrue([context save:nil]);
        NSDictionary *values = @{@"readlater":@NO, @"readlatertime":NSNull.null, @"readed":@YES, @"liked":@YES};
        NSError *error = nil;
        XCTAssertTrue([RRPendingActionStore applyLocalValues:values toArticleUUID:uuid inContext:context error:&error]);
        XCTAssertNil(error);
        XCTAssertFalse([[article valueForKey:@"readlater"] boolValue]);
        XCTAssertTrue([[article valueForKey:@"readed"] boolValue]);
        XCTAssertTrue([[article valueForKey:@"liked"] boolValue]);
        XCTAssertEqualObjects([article valueForKey:@"retainedAccountID"], accountID);
        NSFetchRequest *pending = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        XCTAssertEqual([context countForFetchRequest:pending error:&error], 0u);
        XCTAssertNil(error);
    }
}

// D206: exercise the actual WKURLSchemeHandler callback boundary, not only a direct cache lookup.
- (void)testReaderSchemeServesDiskImageAndSuppressesCancelledCallbacks
{
    NSURL *URL = [NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/image-%@.png", NSUUID.UUID.UUIDString]];
    NSString *key = URL.absoluteString;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(2, 2), YES, 1);
    [UIColor.systemBlueColor setFill]; UIRectFill(CGRectMake(0, 0, 2, 2));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    NSData *png = UIImagePNGRepresentation(image);
    XCTAssertGreaterThan(png.length, (NSUInteger)0); if (!png.length) return;
    SDImageCache *cache = [[SDImageCache alloc] initWithNamespace:@"pageswell-article-images-v1"];
    cache.config.shouldCacheImagesInMemory = NO;
    XCTestExpectation *stored = [self expectationWithDescription:@"disk fixture stored"];
    [cache storeImage:image imageData:png forKey:key toDisk:YES completion:^{ [stored fulfill]; }];
    [self waitForExpectationsWithTimeout:10 handler:nil];
    @try {
        [cache clearMemory];
        XCTAssertTrue([cache diskImageDataExistsWithKey:key]);
        RRWebHandler *handler = [RRWebHandler new];
        WKWebView *webView = [[WKWebView alloc] initWithFrame:CGRectZero];
        NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:[@"inner" stringByAppendingString:key]]];
        RRReaderSchemeTaskDouble *task = [RRReaderSchemeTaskDouble new]; task.request = request;
        XCTestExpectation *finished = [self expectationWithDescription:@"cached image scheme response"];
        __weak RRReaderSchemeTaskDouble *weakTask = task;
        task.callback = ^{ if (weakTask.terminalCount == 1) [finished fulfill]; };
        [handler webView:webView startURLSchemeTask:task];
        [self waitForExpectationsWithTimeout:10 handler:nil];
        task.callback = nil;
        XCTAssertNil(task.failure); XCTAssertEqual(task.terminalCount, 1u);
        XCTAssertEqualObjects(task.response.MIMEType, @"image/png");
        XCTAssertNotNil([UIImage imageWithData:task.bytes]);
        RRReaderSchemeTaskDouble *cancelled = [RRReaderSchemeTaskDouble new]; cancelled.request = request;
        XCTestExpectation *late = [self expectationWithDescription:@"no callbacks after stop"];
        late.inverted = YES; cancelled.callback = ^{ [late fulfill]; };
        [handler webView:webView startURLSchemeTask:cancelled];
        [handler webView:webView stopURLSchemeTask:cancelled];
        [self waitForExpectationsWithTimeout:0.5 handler:nil];
        cancelled.callback = nil;
        XCTAssertNil(cancelled.response); XCTAssertEqual(cancelled.terminalCount, 0u);
    } @finally {
        XCTestExpectation *removed = [self expectationWithDescription:@"remove disk fixture"];
        [cache removeImageForKey:key fromDisk:YES withCompletion:^{ [removed fulfill]; }];
        [self waitForExpectationsWithTimeout:10 handler:nil];
    }
}

// PW-206: a viewed image already stored on disk must remain available after
// memory eviction. This is not a substitute for an actual airplane-mode reboot.
- (void)testViewedArticleImageDiskCacheSurvivesMemoryEviction
{
    NSURL *URL = [NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/image-%@.png", NSUUID.UUID.UUIDString]];
    NSString *key = URL.absoluteString;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(2, 2), YES, 1);
    [UIColor.systemBlueColor setFill];
    UIRectFill(CGRectMake(0, 0, 2, 2));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    XCTAssertNotNil(image);
    NSData *PNG = UIImagePNGRepresentation(image);
    XCTAssertGreaterThan(PNG.length, (NSUInteger)0);
    SDImageCache *cache = [[SDImageCache alloc] initWithNamespace:@"pageswell-article-images-v1"];
    cache.config.shouldCacheImagesInMemory = NO;
    XCTestExpectation *stored = [self expectationWithDescription:@"image persisted on disk"];
    [cache storeImage:image imageData:PNG forKey:key toDisk:YES completion:^{ [stored fulfill]; }];
    [self waitForExpectationsWithTimeout:10 handler:nil];
    XCTAssertTrue([cache diskImageDataExistsWithKey:key]);
    [cache clearMemory];
    UIImage *restored = RRReaderCachedImageForURL(URL);
    XCTAssertNotNil(restored, @"An already cached image should load from disk with no network");
    XCTestExpectation *removed = [self expectationWithDescription:@"remove test cache entry"];
    [cache removeImageForKey:key fromDisk:YES withCompletion:^{ [removed fulfill]; }];
    [self waitForExpectationsWithTimeout:10 handler:nil];
}

#if PW_INTERNAL_DIAGNOSTICS
// Internal-only journal can be exported without account identifiers or private text.
- (void)testInternalDiagnosticsExportIsStructuredAndRedacted
{
    PWDiagnosticsRecord(@"test", @"export_smoke", @{
        @"items": @2,
        @"unsafe_payload": (NSNumber *)(id)@"DO_NOT_EXPORT_PRIVATE_TEXT_7241"
    });
    NSError *error = nil;
    NSURL *url = PWDiagnosticsPrepareExport(&error);
    XCTAssertNil(error);
    XCTAssertNotNil(url);
    NSData *data = [NSData dataWithContentsOfURL:url];
    XCTAssertNotNil(data);
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(json[@"schema"], @1);
    NSArray *events = json[@"events"];
    NSPredicate *match = [NSPredicate predicateWithFormat:@"module == %@ AND event == %@", @"test", @"export_smoke"];
    NSArray *found = [events filteredArrayUsingPredicate:match];
    XCTAssertGreaterThan(found.count, 0u);
    XCTAssertEqualObjects([found.lastObject valueForKeyPath:@"metrics.items"], @2);
    XCTAssertNil([found.lastObject valueForKeyPath:@"metrics.unsafe_payload"]);
    XCTAssertFalse([[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] containsString:@"DO_NOT_EXPORT_PRIVATE_TEXT_7241"]);
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
}
#endif

@end


#if DEBUG && TARGET_OS_SIMULATOR
// Only the OS task and submission boundary are doubles. The account refresh,
// parser, network client (URLProtocol fixture), and persistence are real.
@interface RRPW109InjectedTask : RRBackgroundTaskDouble
@property (nonatomic, copy) void (^onCompleted)(BOOL);
@end
@implementation RRPW109InjectedTask
- (void)setTaskCompletedWithSuccess:(BOOL)success
{
    [super setTaskCompletedWithSuccess:success];
    if (self.onCompleted) self.onCompleted(success);
}
@end

@interface RRPW109InjectedDelegate : AppDelegate
@property (nonatomic, strong) NSDate *virtualNow;
@property (nonatomic, strong) BGAppRefreshTaskRequest *pendingRequest;
@property (nonatomic) NSUInteger submissions;
- (void)pwScheduleBackgroundRefresh;
@end
@implementation RRPW109InjectedDelegate
- (void)pwScheduleBackgroundRefresh
{
    NSAssert(RRPW109InjectedAuditEnabled(), @"Isolated injected identity required");
    if (self.pendingRequest) return;
    NSString *identifier = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".refresh"];
    self.pendingRequest = RRBackgroundMakeRefreshRequest(identifier, self.virtualNow);
    self.submissions++;
}
@end

@interface RRPW109InjectedIntegrationTests : XCTestCase
@end
@implementation RRPW109InjectedIntegrationTests
- (void)runInterval:(NSUInteger)interval rounds:(NSUInteger)rounds
{
    self.continueAfterFailure = NO;
    XCTSkipUnless(RRPW109InjectedAuditEnabled(), @"Requires isolated injected audit host");
    XCTAssertTrue(NSThread.isMainThread);
    XCTAssertNotNil(RRPW109AuditDirectory());
    XCTAssertEqual(UIApplication.sharedApplication.backgroundRefreshStatus, UIBackgroundRefreshStatusAvailable);
    [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"%lu", (unsigned long)interval] forKey:@"PW109AuditInterval"];
    NSError *error = nil;
    NSURL *manifestURL = [RRPW109AuditRoot() URLByAppendingPathComponent:@"current.json"];
    NSData *manifestData = [NSData dataWithContentsOfURL:manifestURL];
    XCTAssertNotNil(manifestData);
    NSMutableDictionary *manifest = [NSJSONSerialization JSONObjectWithData:manifestData options:NSJSONReadingMutableContainers error:&error];
    XCTAssertTrue([manifest isKindOfClass:NSMutableDictionary.class]);
    manifest[@"interval"] = @(interval);
    manifest[@"mode"] = @"injected";
    NSData *updatedManifest = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:&error];
    XCTAssertNotNil(updatedManifest);
    XCTAssertTrue([updatedManifest writeToURL:manifestURL options:NSDataWritingAtomic error:&error]);
    XCTAssertNil(error);
    NSArray *accounts = [RRAccountStore automaticRefreshAccountsInBackground:YES error:&error];
    XCTAssertNil(error);
    XCTAssertEqual(accounts.count, 3u);
    RRFeedLoader *loader = RRFeedLoader.sharedLoader;
    for (NSDictionary *account in accounts) XCTAssertFalse([loader isRefreshingAccountID:account[@"id"]]);
    RRPW109InjectedDelegate *delegate = [RRPW109InjectedDelegate new];
    delegate.virtualNow = NSDate.date;
    [delegate pwScheduleBackgroundRefresh];
    XCTAssertEqual(delegate.submissions, 1u);
    NSMutableArray *published = [NSMutableArray array];
    NSURL *phaseURL = [RRPW109AuditDirectory() URLByAppendingPathComponent:@"phase.json"];
    NSData *initial = [NSData dataWithContentsOfURL:phaseURL];
    XCTAssertEqualObjects([NSJSONSerialization JSONObjectWithData:initial options:0 error:nil], @[]);
    for (NSUInteger phase = 1; phase <= rounds; phase++) {
        NSDate *due = delegate.pendingRequest.earliestBeginDate;
        XCTAssertNotNil(due);
        XCTAssertEqualWithAccuracy([due timeIntervalSinceDate:delegate.virtualNow], (double)interval, 0.001);
        delegate.virtualNow = [delegate.virtualNow dateByAddingTimeInterval:interval - 1];
        XCTAssertEqual([delegate.virtualNow compare:due], NSOrderedAscending);
        XCTAssertEqual(delegate.submissions, phase);
        // Wait just across an actual timestamp boundary, not the virtual interval,
        // so incremental provider cursors do not see equal publication timestamps.
        XCTestExpectation *tick = [self expectationWithDescription:@"Fixture timestamp boundary"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [tick fulfill]; });
        [self waitForExpectationsWithTimeout:5 handler:nil];
        [published addObject:@(NSDate.date.timeIntervalSince1970)];
        NSData *data = [NSJSONSerialization dataWithJSONObject:published options:0 error:&error];
        XCTAssertNotNil(data);
        XCTAssertTrue([data writeToURL:phaseURL options:NSDataWritingAtomic error:&error]);
        XCTAssertNil(error);
        delegate.virtualNow = [delegate.virtualNow dateByAddingTimeInterval:1];
        XCTAssertEqualObjects(delegate.virtualNow, due);
        delegate.pendingRequest = nil;
        RRPW109InjectedTask *task = [RRPW109InjectedTask new];
        task.results = [NSMutableArray array];
        XCTestExpectation *done = [self expectationWithDescription:@"Real account pipeline completes injected task"];
        task.onCompleted = ^(BOOL success) { XCTAssertTrue(success); [done fulfill]; };
        [delegate pwHandleBackgroundRefresh:(id)task];
        [self waitForExpectationsWithTimeout:60 handler:nil];
        task.onCompleted = nil;
        XCTAssertEqualObjects(task.results, (@[@YES]));
        XCTAssertNil(delegate.pwBackgroundRefreshOwner);
        XCTAssertNil(task.expirationHandler);
        XCTAssertEqual(delegate.submissions, phase + 1);
        XCTAssertEqualWithAccuracy([delegate.pendingRequest.earliestBeginDate timeIntervalSinceDate:delegate.virtualNow], (double)interval, 0.001);
        for (NSDictionary *account in accounts) XCTAssertFalse([loader isRefreshingAccountID:account[@"id"]]);
    }
}
- (void)test120SecondInjectedWake { [self runInterval:120 rounds:1]; }
- (void)test300SecondInjectedWake { [self runInterval:300 rounds:2]; }
@end
#endif
