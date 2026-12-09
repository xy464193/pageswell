// PW-109 diagnostic-only matrix. Include implementation in exactly one .m per target.
#import <UIKit/UIKit.h>
#import "RRBackgroundSubmission.h"

typedef void (^PW109Record)(NSString *event, NSDictionary<NSString *, NSNumber *> *metrics);
typedef void (^PW109Done)(NSString *summary);

@interface PW109AdmissionMatrix : NSObject
@property (nonatomic, copy) PW109Record record;
@property (nonatomic, copy) PW109Done done;
@property (nonatomic, strong) NSMutableArray<NSString *> *rows;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *registrations;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL blocked;
@property (nonatomic, assign) NSUInteger run;
@property (nonatomic, assign) NSUInteger step;
@property (nonatomic, assign) NSUInteger skipped;
@property (nonatomic, assign) NSUInteger token;
- (instancetype)initWithRecord:(PW109Record)record;
- (void)registerTasks;
- (void)start:(PW109Done)done;
- (void)next;
- (void)observe:(NSArray<BGTaskRequest *> *)pending identifier:(NSString *)identifier
         result:(NSMutableDictionary *)result error:(NSError *)error submitted:(BOOL)submitted token:(NSUInteger)token;
@end

static inline NSString *PW109Identifier(NSString *suffix) {
    return [NSString stringWithFormat:@"%@.%@", NSBundle.mainBundle.bundleIdentifier, suffix];
}

static inline BOOL PW109MatrixConfigured(void) {
    NSArray *modes = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIBackgroundModes"];
    NSArray *ids = [NSBundle.mainBundle objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"];
    return [modes isKindOfClass:NSArray.class] && [ids isKindOfClass:NSArray.class] &&
        [modes containsObject:@"fetch"] && [modes containsObject:@"processing"] &&
        [ids containsObject:PW109Identifier(@"refresh")] &&
        [ids containsObject:PW109Identifier(@"pw109.processing")] &&
        [ids containsObject:PW109Identifier(@"pw109.refresh")] &&
        ![ids containsObject:PW109Identifier(@"pw109.undeclared")];
}

@implementation PW109AdmissionMatrix
- (instancetype)initWithRecord:(PW109Record)record {
    if ((self = [super init])) {
        self.record = record;
        self.registrations = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)registerTasks {
    NSArray *suffixes = @[@"refresh", @"pw109.processing", @"pw109.refresh"];
    for (NSUInteger i = 0; i < suffixes.count; i++) {
        NSString *identifier = PW109Identifier(suffixes[i]);
        PW109Record record = self.record;
        BOOL ok = [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:identifier
            usingQueue:dispatch_get_main_queue() launchHandler:^(__kindof BGTask *task) {
                record(@"probe_woken", @{@"identifier_slot": @(i + 1), @"app_state": @(UIApplication.sharedApplication.applicationState)});
                [task setTaskCompletedWithSuccess:YES]; // No business work, no rescheduling in this isolated experiment.
            }];
        self.registrations[identifier] = @(ok);
        self.record(@"probe_register", @{@"identifier_slot": @(i + 1), @"registered": @(ok),
            @"identifier_fingerprint": RRBackgroundDiagnosticFingerprint(identifier)});
    }
}

- (void)finish:(BOOL)complete reason:(NSString *)reason {
    self.busy = NO;
    self.token++;
    self.record(@"probe_end", @{@"run": @(self.run), @"completed": @(complete), @"cases_completed": @(self.rows.count - self.skipped), @"cases_skipped": @(self.skipped)});
    PW109Done done = self.done;
    self.done = nil;
    if (done) done([NSString stringWithFormat:@"%@\n%@", [self.rows componentsJoinedByString:@"\n"], reason]);
}

- (void)start:(PW109Done)done {
    if (self.busy || self.blocked) { done(@"测试正在执行或上轮超时；请结束后重新打开 App。"); return; }
    if (!PW109MatrixConfigured()) { done(@"测试配置不完整，未提交任何任务。"); return; }
    self.busy = YES;
    self.done = done;
    self.rows = [NSMutableArray array];
    self.run++;
    self.step = 0;
    self.skipped = 0;
    self.record(@"probe_begin", @{@"run": @(self.run), @"fetch": @1, @"processing": @1,
        @"process_id": @(NSProcessInfo.processInfo.processIdentifier),
        @"refresh_status": @(UIApplication.sharedApplication.backgroundRefreshStatus),
        @"low_power": @(NSProcessInfo.processInfo.lowPowerModeEnabled)});
    [self next];
}

- (void)next {
    if (self.step == 6) { [self finish:YES reason:@"矩阵完成；成功回调+匹配队列才是准入证据。请导出结果。"]; return; }
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self finish:NO reason:@"App 已离开前台，测试中止。"]; return;
    }
    NSUInteger index = self.step;
    NSUInteger token = ++self.token;
    NSArray *suffixes = @[@"refresh", @"refresh", @"pw109.processing", @"pw109.processing", @"pw109.undeclared", @"pw109.refresh"];
    NSString *identifier = PW109Identifier(suffixes[index]);
    BOOL processing = index == 2 || index == 3;
    NSInteger seconds = index == 1 || index == 3 ? 900 : 0;
    BOOL declared = index != 4;
    BOOL registered = [self.registrations[identifier] boolValue];
    NSMutableDictionary *base = [@{@"run": @(self.run), @"test_id": @(index + 1),
        @"processing": @(processing), @"earliest_seconds": @(seconds), @"declared": @(declared),
        @"registered": @(registered), @"identifier_fingerprint": RRBackgroundDiagnosticFingerprint(identifier),
        @"process_id": @(NSProcessInfo.processInfo.processIdentifier)} mutableCopy];
    if (declared && !registered) {
        self.record(@"probe_registration_blocked", base);
        [self.rows addObject:[NSString stringWithFormat:@"T%lu SKIPPED: registration failed", (unsigned long)(index + 1)]];
        self.skipped++;
        self.step++;
        [self next];
        return;
    }
    // A deadline covers query, submit, delayed observation, and cancellation. Never advance on timeout.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self.busy || self.token != token) return;
        self.blocked = YES;
        self.record(@"probe_timeout", base);
        [self finish:NO reason:@"系统回调超时；不继续提交，请重新打开 App 后检查残留任务。"];
    });
    BGTaskScheduler *scheduler = BGTaskScheduler.sharedScheduler;
    [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *before) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.busy || self.token != token) return;
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
                [self finish:NO reason:@"App 已离开前台，未提交。"]; return;
            }
            // Do not replace/cancel any pre-existing request, including the production refresh ID.
            if (before.count != 0) {
                NSMutableDictionary *m = [base mutableCopy];
                [m addEntriesFromDictionary:RRBackgroundPendingMetrics(before, identifier)];
                self.record(@"probe_preexisting", m);
                [self finish:NO reason:@"检测到既有待执行任务，停止以避免覆盖；请导出诊断。"]; return;
            }
            BGTaskRequest *request;
            if (processing) {
                BGProcessingTaskRequest *p = [[BGProcessingTaskRequest alloc] initWithIdentifier:identifier];
                p.requiresNetworkConnectivity = NO;
                p.requiresExternalPower = NO;
                request = p;
            } else request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:identifier];
            if (seconds) request.earliestBeginDate = [NSDate.date dateByAddingTimeInterval:seconds];
            BOOL modern = NO;
            if (@available(iOS 27.0, *)) modern = YES;
            id<RRBackgroundSubmitting> submitter = (id<RRBackgroundSubmitting>)scheduler;
            RRBackgroundSubmissionAPI api = RRBackgroundSubmissionAPIForScheduler(submitter, modern);
            base[@"api"] = @(api);
            base[@"app_state"] = @(UIApplication.sharedApplication.applicationState);
            base[@"refresh_status"] = @(UIApplication.sharedApplication.backgroundRefreshStatus);
            self.record(@"probe_submit", base);
            NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
            dispatch_block_t submit = ^{ RRBackgroundSubmitRequest(submitter, request, api, ^(BOOL submitted, NSError *error, RRBackgroundSubmissionAPI used) {
                NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - began;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!self.busy || self.token != token) return;
                    NSMutableDictionary *result = [base mutableCopy];
                    [result addEntriesFromDictionary:RRBackgroundErrorMetrics(error)];
                    result[@"api"] = @(used);
                    result[@"submitted"] = @(submitted);
                    result[@"elapsed_ms"] = @((NSInteger)(elapsed * 1000));
                    result[@"error_domain_fingerprint"] = RRBackgroundDiagnosticFingerprint(error.domain);
                    self.record(@"probe_callback", result);
                    [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *immediate) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (!self.busy || self.token != token) return;
                            NSMutableDictionary *m = [result mutableCopy];
                            [m addEntriesFromDictionary:RRBackgroundPendingMetrics(immediate, identifier)];
                            self.record(@"probe_pending_immediate", m);
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                                if (!self.busy || self.token != token) return;
                                [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *pending) {
                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        if (!self.busy || self.token != token) return;
                                        [self observe:pending identifier:identifier result:result error:error submitted:submitted token:token];
                                    });
                                }];
                            });
                        });
                    }];
                });
            }); };
            if (api == RRBackgroundSubmissionAPILegacy) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), submit);
            else submit();
        });
    }];
}

- (void)observe:(NSArray<BGTaskRequest *> *)pending identifier:(NSString *)identifier
         result:(NSMutableDictionary *)result error:(NSError *)error submitted:(BOOL)submitted token:(NSUInteger)token {
    BGTaskScheduler *scheduler = BGTaskScheduler.sharedScheduler;
    [result addEntriesFromDictionary:RRBackgroundPendingMetrics(pending, identifier)];
    NSUInteger matched = [result[@"pending_matched"] unsignedIntegerValue];
    BOOL admitted = submitted && !error && matched == 1;
    result[@"admitted"] = @(admitted);
    self.record(@"probe_result", result);
    [self.rows addObject:[NSString stringWithFormat:@"T%@ %@ / %ldms / pending=%lu / %@",
        result[@"test_id"], error ? [NSString stringWithFormat:@"%@:%ld", error.domain, (long)error.code] : (submitted ? @"callback OK" : @"API unavailable/failure"),
        (long)[result[@"elapsed_ms"] integerValue], (unsigned long)matched, admitted ? @"ADMITTED" : @"NOT_ADMITTED"]];
    // Only remove a matching request created after the empty-queue preflight. Never cancelAll.
    if (matched) [scheduler cancelTaskRequestWithIdentifier:identifier];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self.busy || self.token != token) return;
        [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *after) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self.busy || self.token != token) return;
                NSMutableDictionary *m = [result mutableCopy];
                [m addEntriesFromDictionary:RRBackgroundPendingMetrics(after, identifier)];
                self.record(@"probe_cleanup", m);
                if (after.count != 0) { [self finish:NO reason:@"清理后队列非空；停止后续测试。"]; return; }
                self.step++;
                [self next];
            });
        }];
    });
}
@end
