#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
@import BackgroundTasks;

// Typed declaration of Apple's public iOS 27 selector for builds using SDK 26.
// A protocol also allows testing the exact dispatch path without the OS scheduler.
// No conformance check or runtime mutation is required; the selector is guarded.
@protocol RRBackgroundSubmitting <NSObject>
- (BOOL)submitTaskRequest:(BGTaskRequest *)request error:(NSError * _Nullable * _Nullable)error;
@optional
- (void)submitTaskRequest:(BGTaskRequest *)request completionHandler:(void (^)(NSError * _Nullable error))completionHandler;
@end

typedef NS_ENUM(NSInteger, RRBackgroundSubmissionAPI) {
    RRBackgroundSubmissionAPILegacy = 1,
    RRBackgroundSubmissionAPIAsync = 2,
    RRBackgroundSubmissionAPIUnavailable = 3,
};

// Short intervals are permitted only in the isolated Debug simulator app.
// A requested lower bound is not an iOS wake guarantee.
static inline NSTimeInterval RRBackgroundRefreshInterval(NSString *bundleID, NSString *testInterval)
{
#if DEBUG && TARGET_OS_SIMULATOR
    if ([bundleID isEqualToString:@"org.pageswell.uiaudit.rework-reader"] ||
        [bundleID isEqualToString:@"org.pageswell.pw109audit.rework-reader"] ||
        [bundleID isEqualToString:@"org.pageswell.pw109injected.rework-reader"]) {
        if ([testInterval isEqualToString:@"120"]) return 120;
        if ([testInterval isEqualToString:@"300"]) return 300;
    }
#endif
    return 900;
}

static inline BGAppRefreshTaskRequest *RRBackgroundMakeRefreshRequest(NSString *identifier, NSDate *now)
{
    BGAppRefreshTaskRequest *request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:identifier];
    NSTimeInterval interval = 900;
#if DEBUG && TARGET_OS_SIMULATOR
    NSString *value = NSProcessInfo.processInfo.environment[@"PAGESWELL_PW109_TEST_INTERVAL"];
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.pw109injected.rework-reader"]) {
        value = [NSUserDefaults.standardUserDefaults stringForKey:@"PW109AuditInterval"];
    } else if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.pw109audit.rework-reader"] && !value.length) {
        value = [NSUserDefaults.standardUserDefaults stringForKey:@"PW109AuditInterval"];
    }
    interval = RRBackgroundRefreshInterval(NSBundle.mainBundle.bundleIdentifier, value);
#endif
    request.earliestBeginDate = [now dateByAddingTimeInterval:interval];
    return request;
}

typedef void (^RRBackgroundSubmissionCompletion)(BOOL submitted, NSError * _Nullable error, RRBackgroundSubmissionAPI api);

static inline RRBackgroundSubmissionAPI RRBackgroundSubmissionAPIForScheduler(id<RRBackgroundSubmitting> scheduler, BOOL modernOS)
{
    if (!modernOS) return RRBackgroundSubmissionAPILegacy;
    return [scheduler respondsToSelector:@selector(submitTaskRequest:completionHandler:)]
        ? RRBackgroundSubmissionAPIAsync : RRBackgroundSubmissionAPIUnavailable;
}

static inline void RRBackgroundSubmitRequest(id<RRBackgroundSubmitting> scheduler, BGTaskRequest *request,
                                             RRBackgroundSubmissionAPI api, RRBackgroundSubmissionCompletion completion)
{
    switch (api) {
        case RRBackgroundSubmissionAPIAsync:
            if ([scheduler respondsToSelector:@selector(submitTaskRequest:completionHandler:)]) {
                [scheduler submitTaskRequest:request completionHandler:^(NSError *error) {
                    completion(error == nil, error, RRBackgroundSubmissionAPIAsync);
                }];
                return; // Never retry via the legacy API after an async error.
            }
            completion(NO, nil, RRBackgroundSubmissionAPIUnavailable);
            return;
        case RRBackgroundSubmissionAPILegacy: {
            NSError *error = nil;
            BOOL submitted = [scheduler submitTaskRequest:request error:&error];
            completion(submitted, error, api);
            return;
        }
        default:
            completion(NO, nil, RRBackgroundSubmissionAPIUnavailable);
            return;
    }
}

// Preserve the Internal journal's numeric-only privacy contract. Known system
// error domains are represented by stable enums, not free-form userInfo.
static inline NSInteger RRBackgroundErrorDomainCode(NSError *error)
{
    if (!error) return 0;
    if ([error.domain isEqualToString:BGTaskSchedulerErrorDomain]) return 1;
    if ([error.domain isEqualToString:@"_DASActivitySchedulerErrorDomain"]) return 2;
    if ([error.domain isEqualToString:NSCocoaErrorDomain]) return 3;
    if ([error.domain isEqualToString:NSPOSIXErrorDomain]) return 4;
    if ([error.domain isEqualToString:NSOSStatusErrorDomain]) return 5;
    if ([error.domain isEqualToString:NSURLErrorDomain]) return 6;
    return 99;
}

static inline NSDictionary<NSString *, NSNumber *> *RRBackgroundErrorMetrics(NSError * _Nullable error)
{
    id underlying = error.userInfo[NSUnderlyingErrorKey];
    NSError *cause = [underlying isKindOfClass:NSError.class] ? underlying : nil;
    return @{@"error_present": @(error != nil), @"error_code": @(error.code),
             @"error_domain": @(RRBackgroundErrorDomainCode(error)),
             @"underlying_present": @(cause != nil), @"underlying_code": @(cause.code),
             @"underlying_domain": @(RRBackgroundErrorDomainCode(cause))};
}

// Summarize the full scheduler snapshot separately from the expected match.
static inline NSDictionary<NSString *, NSNumber *> *RRBackgroundPendingMetrics(NSArray<BGTaskRequest *> *requests,
                                                                               NSString *identifier)
{
    NSUInteger matched = 0, refresh = 0;
    for (BGTaskRequest *request in requests) {
        if ([request.identifier isEqualToString:identifier]) matched++;
        if ([request isKindOfClass:BGAppRefreshTaskRequest.class]) refresh++;
    }
    return @{@"pending": @(matched != 0), @"pending_total": @(requests.count),
             @"pending_matched": @(matched), @"pending_refresh_count": @(refresh)};
}

// Stable diagnostic correlation for unexpected identifiers
// and unknown error domains; never export the original strings.
static inline NSNumber *RRBackgroundDiagnosticFingerprint(NSString *value)
{
    if (!value.length) return @0;
    const unsigned char *bytes = (const unsigned char *)value.UTF8String;
    if (!bytes) return @0;
    uint32_t hash = 2166136261u;
    for (; *bytes; bytes++) hash = (hash ^ *bytes) * 16777619u;
    return @(hash);
}
