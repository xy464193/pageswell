//
//  AppDelegate.m
//  rework-reader
//
//  Created by 张超 on 2019/1/15.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "AppDelegate.h"
#import "AppDelegate+Ext.h"

#import "RRAccountsViewController.h"
#import "RRReaderPresentation.h"
@import ReactiveObjC;
@import ui_base;
@import oc_string;
@import BackgroundTasks;
#import "UIViewController+PresentAndPush.h"
#import "RRFeedInfoListOtherModel.h"
#import "../Functions/CoreData/RRAccountStore.h"
#import "../Functions/CoreData/RRNumericState.h"
#import "../Functions/CoreData/RRPersistentStore.h"
#import "../Functions/Custom/RRInternalDiagnostics.h"
#import "../Functions/Custom/RRReadingBehavior.h"
#import "../Functions/Function/RRBackgroundRefreshPolicy.h"
#if !TARGET_OS_MACCATALYST
#import "../Functions/Function/RRBackgroundSubmission.h"
#if PW_INTERNAL_DIAGNOSTICS
#import "../Functions/Function/RRBackgroundAdmissionMatrix.h"
#endif
#endif
#import "../Functions/Function/RRFeedLoader.h"
#import "../Functions/Custom/RRPW109SimulatorAudit.h"
#include <math.h>

// Capture the same compile-time gate as RRPersistentStore before importing other modules.
#if DEBUG && TARGET_OS_SIMULATOR
#define PW_APPDELEGATE_UI_FIXTURE_ENABLED 1
#else
#define PW_APPDELEGATE_UI_FIXTURE_ENABLED 0
#endif


@interface AppDelegate () <SDWebImageManagerDelegate,UISplitViewControllerDelegate>
{
//    CDEPersistentStoreEnsemble *ensemble;
//    CDEICloudFileSystem *cloudFileSystem;
}
@property (nonatomic, strong) id caller;
@property (nonatomic, copy, readwrite, nullable) NSString *storageStartupMessage;
#if PW_INTERNAL_DIAGNOSTICS && !TARGET_OS_MACCATALYST
@property (nonatomic, strong) PW109AdmissionMatrix *pw109Matrix;
#endif
@property (nonatomic, assign) BOOL pwBackgroundRefreshRunning;
@property (nonatomic, assign) BOOL pwBackgroundRefreshScheduling;
@property (nonatomic, assign) BOOL pwBackgroundRefreshRegistered;
@property (nonatomic, assign) BOOL pwBackgroundRefreshWakeNeedsSchedule;
@property (nonatomic, assign) BOOL pwBackgroundRefreshPolicyNeedsRecheck;
@property (nonatomic, assign) NSUInteger pwBackgroundRefreshSubmissionSequence;
@property (nonatomic) BOOL didStartForegroundRefresh;
@property (nonatomic) BOOL pwPreparedForBackground;
@property (nonatomic) UIBackgroundTaskIdentifier pwForegroundProtectionTask;
@property (nonatomic, copy) NSString *pwForegroundProtectionOwner;
@property (nonatomic) BOOL pwBadgeUpdateQueued;
@property (nonatomic) BOOL pwBadgeUpdateInFlight;
@property (nonatomic) BOOL pwBadgeUpdateNeedsRecheck;
@property (nonatomic, strong) NSNumber *pwLastAppliedBadgeCount;
- (void)pwUpdateUnreadBadge;
- (void)pwReadingBehaviorChanged:(NSNotification *)notification;
- (void)pwEndForegroundProtectionForOwner:(NSString *)owner expired:(BOOL)expired;
- (void)pwRefreshStateChanged:(NSNotification *)notification;
#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
- (void)pwSeedNaturalAuditAccounts;
#endif
- (void)pwRegisterBackgroundRefresh;
- (void)pwScheduleBackgroundRefresh;
- (void)pwAccountRefreshPolicyDidChange:(NSNotification *)notification;
- (void)pwHandleBackgroundRefresh:(BGAppRefreshTask *)task API_AVAILABLE(ios(13.0));
@end

#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
#import "../Functions/Custom/RRPW109SimulatorAudit.inc"
#endif

@implementation AppDelegate

#pragma mark - UISceneSession lifecycle


- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options  API_AVAILABLE(ios(13.0)){
    // Called when a new scene session is being created.
    // Use this method to select a configuration to create the new scene with.
    if (@available(iOS 13.0, *)) {
        return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
    } else {
        // Fallback on earlier versions
    }
    return nil;
}


- (void)application:(UIApplication *)application didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions  API_AVAILABLE(ios(13.0)){
    // Called when the user discards a scene session.
    // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
    // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self name:@"RRCasNeedReload" object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:RRAccountSyncPolicyDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:RRAccountsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:RRAccountRefreshStateDidChange object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:RRReadingBehaviorNotificationPreferenceChanged object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSManagedObjectContextDidSaveNotification object:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self name:UIApplicationBackgroundRefreshStatusDidChangeNotification object:nil];
}

#pragma mark - lifecircle
- (BOOL)isBackgroundMode {
    return [UIApplication sharedApplication].applicationState == UIApplicationStateBackground;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.uiaudit.rework-reader"] || RRReaderUITestRequested()) {
        NSLog(@"PageswellUITestFixture START requested=%d active=%d", RRReaderUITestRequested(), RRReaderUITestMode());
    }
    if (RRReaderUITestRequested() && !RRReaderUITestMode()) {
        @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:@"UI fixture requires isolated test bundle" userInfo:nil];
    }
#endif
    NSError *numericError = nil;
    if (![RRNumericState prepareSharedStateForLaunchWithError:&numericError]) {
        self.storageStartupMessage = NSLocalizedString(@"reader.numeric-storage-startup-blocked",nil);
    }
    self.pwForegroundProtectionTask = UIBackgroundTaskInvalid;
    BOOL newAuditRun = RRPW109AuditPrepareRun();
    [self pwRegisterBackgroundRefresh];
    if (self.storageStartupMessage) return YES;
#if PW_APPDELEGATE_UI_FIXTURE_ENABLED && !TARGET_OS_MACCATALYST
    if (newAuditRun && !RRPW109InjectedAuditEnabled()) {
        [BGTaskScheduler.sharedScheduler cancelTaskRequestWithIdentifier:[NSString stringWithFormat:@"%@.refresh", NSBundle.mainBundle.bundleIdentifier]];
        for (NSString *key in @[@"RRBackgroundRefreshLastAttemptV2", @"RRBackgroundRefreshLastAcceptedV2", @"RRBackgroundRefreshLastProcessV2"]) {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        }
    }
#else
    (void)newAuditRun;
#endif
    [self loadParts];
    if (self.storageStartupMessage) return YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwReadingBehaviorChanged:) name:RRReadingBehaviorNotificationPreferenceChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwReadingBehaviorChanged:) name:NSManagedObjectContextDidSaveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwReadingBehaviorChanged:) name:RRAccountsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwRefreshStateChanged:) name:RRAccountRefreshStateDidChange object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwAccountRefreshPolicyDidChange:) name:RRAccountSyncPolicyDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwAccountRefreshPolicyDidChange:) name:RRAccountsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwAccountRefreshPolicyDidChange:) name:UIApplicationBackgroundRefreshStatusDidChangeNotification object:nil];
    PWDiagnosticsRecord(@"app", @"launch", @{});
    return YES;
}

- (void)loadParts {

        // Resolve storage before any other component can start business work.
        [self loadCoreData];
        if (self.storageStartupMessage) return;
        [self preload];
        [self loadFonts];
 
    if (@available(iOS 13.0, *)) {
             
           } else {
        self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
               
       // 加载Classy样式
       [self loadCas];
               
    }
    

        // 加载额外的样式
        [self loadExtra];
        
        // 加载路由
        [self loadRouter];
        
        // 加载VC
//
        if (@available(iOS 13.0, *)) {
          
        } else {
            // Fallback on earlier versions
            [self loadPage];
        }
        
        // BackgroundTasks registration is performed during didFinishLaunching.
        // Do not call deprecated setMinimumBackgroundFetchInterval: here.

        ////NSLog(@"%@",launchOptions);
        
      
}

- (void)pwReadingBehaviorChanged:(NSNotification *)notification
{
    if ([notification.name isEqualToString:NSManagedObjectContextDidSaveNotification] &&
        notification.object != [NSManagedObjectContext MR_rootSavingContext]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([notification.name isEqualToString:RRReadingBehaviorNotificationPreferenceChanged]) self.pwLastAppliedBadgeCount = nil;
        else if (![self kBackgroundFetchNotiBadge]) return;
        if (self.pwBadgeUpdateQueued) return;
        self.pwBadgeUpdateQueued = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pwBadgeUpdateQueued = NO;
            [self pwUpdateUnreadBadge];
        });
    });
}

- (void)pwUpdateUnreadBadge
{
    if (self.pwBadgeUpdateInFlight) {
        self.pwBadgeUpdateNeedsRecheck = YES;
        return;
    }
    BOOL enabled = [self kBackgroundFetchNotiBadge];
    if (!enabled && UIApplication.sharedApplication.applicationIconBadgeNumber == 0) return;
    NSUInteger count = enabled ? RRReadingBehaviorUnreadCount() : 0;
    if (count == NSNotFound || (enabled && [self.pwLastAppliedBadgeCount isEqual:@(count)])) return;
    self.pwBadgeUpdateInFlight = YES;
    [UNUserNotificationCenter.currentNotificationCenter setBadgeCount:(NSInteger)count withCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pwBadgeUpdateInFlight = NO;
            self.pwLastAppliedBadgeCount = error ? nil : @(count);
            if (error) PWDiagnosticsRecord(@"notification", @"badge_failed", @{@"error_code": @(error.code)});
            else PWDiagnosticsRecord(@"notification", @"badge_applied", @{@"unread": @(count)});
            if (self.pwBadgeUpdateNeedsRecheck) {
                self.pwBadgeUpdateNeedsRecheck = NO;
                [self pwUpdateUnreadBadge];
            }
        });
    }];
}

- (void)notiArticle:(NSUInteger)count
{
    if (!count || ![self kBackgroundFetchNoti] || UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = NSLocalizedString(@"reader.behavior.new-articles-title", nil);
    content.body = [NSString localizedStringWithFormat:NSLocalizedString(@"reader.behavior.new-articles-body", nil), (unsigned long)count];
    content.userInfo = @{@"action": @"noti"};
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:^(NSError *error) {
        PWDiagnosticsRecord(@"notification", error ? @"request_failed" : @"request_accepted", @{@"new_articles": @(count), @"error_code": @(error.code)});
    }];
}

#if !TARGET_OS_MACCATALYST
static NSString * const RRBackgroundLastAttemptKey = @"RRBackgroundRefreshLastAttemptV2";
static NSString * const RRBackgroundLastAcceptedKey = @"RRBackgroundRefreshLastAcceptedV2";
static NSString * const RRBackgroundLastProcessKey = @"RRBackgroundRefreshLastProcessV2";

static BGTaskRequest *RRPendingRefreshRequest(NSArray<BGTaskRequest *> *requests, NSString *identifier)
{
    for (BGTaskRequest *request in requests) {
        if ([request.identifier isEqualToString:identifier]) return request;
    }
    return nil;
}

- (void)pwRecordPendingRefresh:(NSString *)identifier event:(NSString *)event
                       sequence:(NSUInteger)sequence delayMilliseconds:(NSInteger)delay
{
    if (RRReaderUITestMode() || !self.pwBackgroundRefreshRegistered) return;
    if (!PWDiagnosticsEnabled() && !([event isEqualToString:@"pending_after_submit"] && delay == 0)) return;
    NSDate *requestedAt = NSDate.date;
    BOOL foregroundCheck = [event isEqualToString:@"pending_on_foreground"];
    dispatch_block_t query = ^{
        NSInteger actualDelay = (NSInteger)(-[requestedAt timeIntervalSinceNow] * 1000);
        NSUInteger observedSequence = self.pwBackgroundRefreshSubmissionSequence;
        [BGTaskScheduler.sharedScheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *requests) {
            BGTaskRequest *pending = RRPendingRefreshRequest(requests, identifier);
            NSMutableDictionary *metrics = [RRBackgroundPendingMetrics(requests, identifier) mutableCopy];
            [metrics addEntriesFromDictionary:@{
                @"earliest_seconds": @((NSInteger)ceil(MAX(0, pending.earliestBeginDate.timeIntervalSinceNow))),
                @"submission_seq": @(sequence), @"observed_seq": @(observedSequence),
                @"delay_ms": @(delay), @"actual_delay_ms": @(actualDelay), @"foreground_check": @(foregroundCheck),
                @"process_id": @(NSProcessInfo.processInfo.processIdentifier)
            }];
            PWDiagnosticsRecord(@"background", event, metrics);
            if (!PWDiagnosticsEnabled()) {
                NSLog(@"Pageswell BG pending sequence=%lu matched=%@ total=%@", (unsigned long)sequence, metrics[@"pending_matched"], metrics[@"pending_total"]);
                return;
            }
            NSArray *allowed = [NSBundle.mainBundle objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"];
            if (![allowed isKindOfClass:NSArray.class]) allowed = @[];
            NSUInteger index = 0;
            for (BGTaskRequest *request in requests) {
                NSUInteger declaredIndex = [allowed indexOfObject:request.identifier ?: @""];
                PWDiagnosticsRecord(@"background", @"pending_identifier", @{
                    @"submission_seq": @(sequence), @"observed_seq": @(observedSequence), @"delay_ms": @(delay),
                    @"actual_delay_ms": @(actualDelay), @"foreground_check": @(foregroundCheck),
                    @"process_id": @(NSProcessInfo.processInfo.processIdentifier), @"item_index": @(index++),
                    @"matches_expected": @([request.identifier isEqualToString:identifier]),
                    @"declared_index": @(declaredIndex == NSNotFound ? -1 : (NSInteger)declaredIndex),
                    @"identifier_fingerprint": RRBackgroundDiagnosticFingerprint(request.identifier),
                    @"is_refresh": @([request isKindOfClass:BGAppRefreshTaskRequest.class])
                });
            }
        }];
    };
    if (delay == 0) query();
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_MSEC), dispatch_get_main_queue(), query);
}

- (NSString *)pwBackgroundRefreshIdentifier
{
    return [NSString stringWithFormat:@"%@.refresh", NSBundle.mainBundle.bundleIdentifier];
}

- (void)pwRegisterBackgroundRefresh
{
    if (RRReaderUITestMode() || RRPW109InjectedAuditEnabled()) return;
#if PW_INTERNAL_DIAGNOSTICS
    if (PW109MatrixConfigured()) {
        self.pw109Matrix = [[PW109AdmissionMatrix alloc] initWithRecord:^(NSString *event, NSDictionary *metrics) {
            PWDiagnosticsRecord(@"pw109_matrix", event, metrics);
        }];
        [self.pw109Matrix registerTasks];
        return; // Diagnostic IPA only: no production scheduler or RSS work in probes.
    }
#endif
    if (@available(iOS 13.0, *)) {
        NSString *identifier = [self pwBackgroundRefreshIdentifier];
        BOOL registered = [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:identifier usingQueue:dispatch_get_main_queue() launchHandler:^(__kindof BGTask *task) {
            if (self.storageStartupMessage) { [task setTaskCompletedWithSuccess:NO]; return; }
            [self pwHandleBackgroundRefresh:(BGAppRefreshTask *)task];
        }];
        self.pwBackgroundRefreshRegistered = registered;
        PWDiagnosticsRecord(@"background", registered ? @"register_ok" : @"register_failed", @{
            @"process_id": @(NSProcessInfo.processInfo.processIdentifier)
        });
    }
}

#if PW_INTERNAL_DIAGNOSTICS
- (BOOL)pw109MatrixAvailable { return self.pw109Matrix != nil; }
- (void)pw109RunMatrix:(void (^)(NSString *))completion {
    if (self.pw109Matrix) [self.pw109Matrix start:completion];
    else completion(@"专项构建未启用。");
}
#endif

// Called only on the main queue. A deliberate cancellation must not throttle a later re-enable.
- (void)pwCancelBackgroundRefreshForPolicy
{
    [BGTaskScheduler.sharedScheduler cancelTaskRequestWithIdentifier:[self pwBackgroundRefreshIdentifier]];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:RRBackgroundLastAcceptedKey]) {
        [defaults removeObjectForKey:RRBackgroundLastAttemptKey];
        [defaults removeObjectForKey:RRBackgroundLastAcceptedKey];
        [defaults removeObjectForKey:RRBackgroundLastProcessKey];
    }
    PWDiagnosticsRecord(@"background", @"schedule_cancelled_by_policy", @{});
}

- (BOOL)pwBackgroundRefreshPolicyAllowsScheduling
{
    if (UIApplication.sharedApplication.backgroundRefreshStatus != UIBackgroundRefreshStatusAvailable) {
        PWDiagnosticsRecord(@"background", @"schedule_disabled", @{@"refresh_status": @(UIApplication.sharedApplication.backgroundRefreshStatus)});
        [self pwCancelBackgroundRefreshForPolicy];
        return NO;
    }
    NSError *error = nil;
    NSArray *eligible = [RRAccountStore automaticRefreshAccountsInBackground:YES error:&error];
    if (error) {
        // An unavailable database is not evidence that all accounts opted out.
        PWDiagnosticsRecord(@"background", @"schedule_account_list_failed", @{@"error_code": @(error.code)});
        return NO;
    }
    PWDiagnosticsRecord(@"background", @"schedule_eligible_accounts", @{@"accounts": @(eligible.count)});
    if (!eligible.count) [self pwCancelBackgroundRefreshForPolicy];
    return eligible.count != 0;
}

- (void)pwAccountRefreshPolicyDidChange:(NSNotification *)notification
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pwAccountRefreshPolicyDidChange:notification]; });
        return;
    }
    if (RRReaderUITestMode() || !self.pwBackgroundRefreshRegistered) return;
    if (self.pwBackgroundRefreshScheduling) {
        self.pwBackgroundRefreshPolicyNeedsRecheck = YES;
        return;
    }
    if (![self pwBackgroundRefreshPolicyAllowsScheduling]) return;
    // Keep the established submission boundary: enabling while active is scheduled
    // when the last foreground scene exits; disabling cancels immediately.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) [self pwScheduleBackgroundRefresh];
}

- (void)pwFinishBackgroundRefreshScheduling
{
    self.pwBackgroundRefreshScheduling = NO;
    BOOL recheck = self.pwBackgroundRefreshPolicyNeedsRecheck;
    self.pwBackgroundRefreshPolicyNeedsRecheck = NO;
    if (self.pwBackgroundRefreshWakeNeedsSchedule) {
        self.pwBackgroundRefreshWakeNeedsSchedule = NO;
        [self pwScheduleBackgroundRefresh];
    } else if (recheck) {
        [self pwAccountRefreshPolicyDidChange:nil];
    }
}

- (void)pwScheduleBackgroundRefresh
{
    // All scheduling state is owned by the main queue, including async completion.
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pwScheduleBackgroundRefresh]; });
        return;
    }
    if (RRReaderUITestMode() || self.pwBackgroundRefreshScheduling || !self.pwBackgroundRefreshRegistered) return;
    if (@available(iOS 13.0, *)) {
        if (![self pwBackgroundRefreshPolicyAllowsScheduling]) return;
        self.pwBackgroundRefreshScheduling = YES;
        NSString *identifier = [self pwBackgroundRefreshIdentifier];
        [BGTaskScheduler.sharedScheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray<BGTaskRequest *> *requests) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIApplication *application = UIApplication.sharedApplication;
                NSNumber *status = @(application.backgroundRefreshStatus);
                NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
                BGTaskRequest *pending = RRPendingRefreshRequest(requests, identifier);
                NSTimeInterval pendingDelay = pending.earliestBeginDate.timeIntervalSinceNow;
                NSTimeInterval now = NSDate.date.timeIntervalSince1970;
                NSTimeInterval last = [defaults doubleForKey:RRBackgroundLastAttemptKey];
                BOOL lastAccepted = [defaults boolForKey:RRBackgroundLastAcceptedKey];
                NSInteger lastProcess = [defaults integerForKey:RRBackgroundLastProcessKey];
                NSInteger currentProcess = NSProcessInfo.processInfo.processIdentifier;
                BOOL submit = RRBackgroundSubmissionAllowed(pending != nil, last, now, lastAccepted, lastProcess == currentProcess);
                NSMutableDictionary *metrics = [RRBackgroundPendingMetrics(requests, identifier) mutableCopy];
                [metrics addEntriesFromDictionary:@{
                    @"replace_pending": @NO,
                    @"pending_earliest_seconds": @((NSInteger)ceil(MAX(0, pendingDelay))),
                    @"refresh_status": status, @"app_state": @(application.applicationState),
                    @"low_power": @(NSProcessInfo.processInfo.lowPowerModeEnabled),
                    @"process_id": @(NSProcessInfo.processInfo.processIdentifier),
                    @"submission_seq": @(self.pwBackgroundRefreshSubmissionSequence)
                }];
                PWDiagnosticsRecord(@"background", @"schedule_check", metrics);
                if (![self pwBackgroundRefreshPolicyAllowsScheduling]) {
                    [self pwFinishBackgroundRefreshScheduling];
                    return;
                }
                if (!submit) {
                    PWDiagnosticsRecord(@"background", pending ? @"schedule_pending_retained" : @"schedule_rate_limited", @{
                        @"last_accepted": @(lastAccepted), @"same_process": @(lastProcess == currentProcess),
                        @"cooldown_seconds": @(lastAccepted ? 0 : 900),
                        @"since_attempt_seconds": @((NSInteger)MAX(0, now - last))
                    });
                    [self pwFinishBackgroundRefreshScheduling];
                    return;
                }
                NSDate *started = NSDate.date;
                [defaults setBool:NO forKey:RRBackgroundLastAcceptedKey];
                [defaults setInteger:currentProcess forKey:RRBackgroundLastProcessKey];
                [defaults setDouble:started.timeIntervalSince1970 forKey:RRBackgroundLastAttemptKey];
                BGAppRefreshTaskRequest *request = RRBackgroundMakeRefreshRequest(identifier, started);
                NSNumber *earliestSeconds = @((NSInteger)[request.earliestBeginDate timeIntervalSinceDate:started]);
                id<RRBackgroundSubmitting> scheduler = (id<RRBackgroundSubmitting>)BGTaskScheduler.sharedScheduler;
                BOOL modernOS = NO;
                if (@available(iOS 27.0, *)) modernOS = YES;
                RRBackgroundSubmissionAPI api = RRBackgroundSubmissionAPIForScheduler(scheduler, modernOS);
                NSUInteger sequence = ++self.pwBackgroundRefreshSubmissionSequence;
                NSNumber *process = @(NSProcessInfo.processInfo.processIdentifier);
                PWDiagnosticsRecord(@"background", @"submit_started", @{
                    @"api": @(api), @"submission_seq": @(sequence), @"process_id": process,
                    @"refresh_status": status, @"earliest_seconds": earliestSeconds
                });
                RRBackgroundSubmitRequest(scheduler, request, api, ^(BOOL submitted, NSError *error, RRBackgroundSubmissionAPI usedAPI) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        NSMutableDictionary *result = [RRBackgroundErrorMetrics(error) mutableCopy];
                        [result addEntriesFromDictionary:@{
                            @"refresh_status": status, @"earliest_seconds": earliestSeconds,
                            @"api": @(usedAPI), @"submission_seq": @(sequence), @"process_id": process,
                            @"elapsed_ms": @((NSInteger)(-[started timeIntervalSinceNow] * 1000))
                        }];
                        if ([result[@"error_domain"] integerValue] == 99)
                            result[@"error_domain_fingerprint"] = RRBackgroundDiagnosticFingerprint(error.domain);
                        if ([result[@"underlying_domain"] integerValue] == 99) {
                            NSError *cause = error.userInfo[NSUnderlyingErrorKey];
                            result[@"underlying_domain_fingerprint"] = RRBackgroundDiagnosticFingerprint(cause.domain);
                        }
                        PWDiagnosticsRecord(@"background", usedAPI == RRBackgroundSubmissionAPIUnavailable ? @"async_api_missing" : (submitted ? @"schedule_ok" : @"schedule_failed"), result);
                        [defaults setBool:submitted forKey:RRBackgroundLastAcceptedKey];
                        // A policy change can race the asynchronous submit callback.
                        [self pwBackgroundRefreshPolicyAllowsScheduling];
                        NSLog(@"Pageswell BG submit api=%ld success=%d domain=%@ code=%@ sequence=%lu", (long)usedAPI, submitted, result[@"error_domain"], result[@"error_code"], (unsigned long)sequence);
                        // Observe the actual queue even on failure, without another submission.
                        for (NSNumber *delay in @[@0, @1000, @5000]) {
                            [self pwRecordPendingRefresh:identifier event:@"pending_after_submit" sequence:sequence delayMilliseconds:delay.integerValue];
                        }
                        [self pwFinishBackgroundRefreshScheduling];
                    });
                });
            });
        }];
    }
}

- (void)pwHandleBackgroundRefresh:(BGAppRefreshTask *)task API_AVAILABLE(ios(13.0))
{
    NSTimeInterval remaining = UIApplication.sharedApplication.backgroundTimeRemaining;
    PWDiagnosticsRecord(@"background", RRPW109InjectedAuditEnabled() ? @"injected_wake" : @"woken", @{
        @"app_state": @(UIApplication.sharedApplication.applicationState),
        @"remaining_ms": @(isfinite(remaining) && remaining < 86400 ? (NSInteger)(remaining * 1000) : -1),
        @"process_id": @(NSProcessInfo.processInfo.processIdentifier)
    });
    if (self.pwBackgroundRefreshScheduling) self.pwBackgroundRefreshWakeNeedsSchedule = YES;
    else [self pwScheduleBackgroundRefresh];
    if (self.pwBackgroundRefreshRunning) {
        PWDiagnosticsRecord(@"background", @"busy", @{});
        [task setTaskCompletedWithSuccess:NO];
        return;
    }
    self.pwBackgroundRefreshRunning = YES;
    NSString *owner = NSUUID.UUID.UUIDString;
    self.pwBackgroundRefreshOwner = owner;
    __block BOOL taskFinished = NO;
    NSDate *startedAt = NSDate.date;
    task.expirationHandler = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (taskFinished) return;
            taskFinished = YES;
            PWDiagnosticsRecord(@"background", @"expired", @{ @"elapsed_ms": @((NSInteger)(-[startedAt timeIntervalSinceNow] * 1000)) });
            if ([self.pwBackgroundRefreshOwner isEqualToString:owner]) {
                self.pwBackgroundRefreshRunning = NO;
                self.pwBackgroundRefreshOwner = nil;
            }
            [RRFeedLoader.sharedLoader cancelBackgroundRefreshesForOwner:owner];
            [task setTaskCompletedWithSuccess:NO];
            task.expirationHandler = nil;
            // Shared refreshes and durable writes may finish later. Never complete the task twice.
        });
    };
    [self refreshAccountsInBackground:^(NSUInteger newArticles, BOOL failed) {
        if (taskFinished) {
            PWDiagnosticsRecord(@"background", @"late_result_ignored", @{});
            return;
        }
        taskFinished = YES;
        if ([self.pwBackgroundRefreshOwner isEqualToString:owner]) {
            self.pwBackgroundRefreshRunning = NO;
            self.pwBackgroundRefreshOwner = nil;
        }
        PWDiagnosticsRecord(@"background", failed ? @"sync_failed" : @"sync_complete", @{
            @"new_articles": @(newArticles),
            @"elapsed_ms": @((NSInteger)(-[startedAt timeIntervalSinceNow] * 1000))
        });
        if (newArticles) [self notiArticle:newArticles];
        [self pwUpdateUnreadBadge];
        [task setTaskCompletedWithSuccess:!failed];
        task.expirationHandler = nil;
    }];
}
#else
- (void)pwRegisterBackgroundRefresh {}
- (void)pwScheduleBackgroundRefresh {}
- (void)pwAccountRefreshPolicyDidChange:(NSNotification *)notification {}
#endif

- (void)applicationWillResignActive:(UIApplication *)application {
    // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
    // Use this method to pause ongoing tasks, disable timers, and invalidate graphics rendering callbacks. Games should use this method to pause the game.
    
    [[SDWebImageManager sharedManager].imageCache clearMemory];
}


- (void)pwEndForegroundProtectionForOwner:(NSString *)owner expired:(BOOL)expired
{
    if (!owner || ![self.pwForegroundProtectionOwner isEqualToString:owner]) return;
    UIBackgroundTaskIdentifier task = self.pwForegroundProtectionTask;
    self.pwForegroundProtectionOwner = nil;
    self.pwForegroundProtectionTask = UIBackgroundTaskInvalid;
    if (expired) [RRFeedLoader.sharedLoader markForegroundRefreshesExpired];
    PWDiagnosticsRecord(@"background", expired ? @"foreground_protection_expired" : @"foreground_protection_ended", @{});
    if (task != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:task];
}

- (void)pwRefreshStateChanged:(NSNotification *)notification
{
    if (self.pwForegroundProtectionOwner && ![RRFeedLoader.sharedLoader hasActiveForegroundRefreshes]) {
        [self pwEndForegroundProtectionForOwner:self.pwForegroundProtectionOwner expired:NO];
    }
}

- (void)pwProtectForegroundRefreshes
{
    if (self.pwForegroundProtectionOwner || ![RRFeedLoader.sharedLoader hasActiveForegroundRefreshes]) return;
    NSString *owner = NSUUID.UUID.UUIDString;
    self.pwForegroundProtectionOwner = owner;
    __weak typeof(self) weakSelf = self;
    self.pwForegroundProtectionTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Pageswell.finish-foreground-refresh" expirationHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf pwEndForegroundProtectionForOwner:owner expired:YES]; });
    }];
    if (self.pwForegroundProtectionTask == UIBackgroundTaskInvalid) {
        [self pwEndForegroundProtectionForOwner:owner expired:YES];
        return;
    }
    PWDiagnosticsRecord(@"background", @"foreground_protection_started", @{});
}

- (void)prepareForBackground
{
    if (self.storageStartupMessage) return;
    [self pwUpdateUnreadBadge];
    BOOL hasForegroundScene = NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive ||
            scene.activationState == UISceneActivationStateForegroundInactive) {
            hasForegroundScene = YES;
            break;
        }
    }
    if (hasForegroundScene || self.pwPreparedForBackground) return;
    self.pwPreparedForBackground = YES;
    self.didStartForegroundRefresh = NO;
    PWDiagnosticsRecord(@"app", @"enter_background", @{});
    [self pwProtectForegroundRefreshes];
    [self pwScheduleBackgroundRefresh];
}

- (void)refreshAccountsOnEnteringForeground
{
    if (self.storageStartupMessage) return;
    self.pwLastAppliedBadgeCount = nil;
    [self pwUpdateUnreadBadge];
    self.pwPreparedForBackground = NO;
    [self pwEndForegroundProtectionForOwner:self.pwForegroundProtectionOwner expired:NO];
#if !TARGET_OS_MACCATALYST
    [self pwRecordPendingRefresh:[self pwBackgroundRefreshIdentifier] event:@"pending_on_foreground"
                        sequence:self.pwBackgroundRefreshSubmissionSequence delayMilliseconds:0];
#endif
    if (RRReaderUITestMode() || RRPW109InjectedAuditEnabled() || self.didStartForegroundRefresh) return;
#if !TARGET_OS_MACCATALYST
    if (self.pwBackgroundRefreshRegistered) {
        if (self.pwBackgroundRefreshScheduling) self.pwBackgroundRefreshPolicyNeedsRecheck = YES;
        else [self pwBackgroundRefreshPolicyAllowsScheduling];
    }
#endif
    self.didStartForegroundRefresh = YES;
    NSError *error = nil;
    NSArray<NSDictionary<NSString *, NSString *> *> *accounts = [RRAccountStore automaticRefreshAccountsInBackground:NO error:&error];
    if (error) {
        PWDiagnosticsRecord(@"foreground_refresh", @"account_list_failed", @{@"error_code": @(error.code)});
        return;
    }
    PWDiagnosticsRecord(@"foreground_refresh", @"start", @{@"accounts": @(accounts.count)});
    RRFeedLoader *loader = RRFeedLoader.sharedLoader;
    for (NSDictionary<NSString *, NSString *> *account in accounts) {
        NSString *accountID = account[@"id"];
        if (accountID.length) {
            // Join a background refresh rather than leaving it exclusively owned during foreground use.
            [loader refreshAccountID:accountID completion:^(NSError *error) {}];
        }
    }
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [self prepareForBackground];
}


- (void)applicationWillEnterForeground:(UIApplication *)application {
    if (self.storageStartupMessage) return;
    // Called as part of the transition from the background to the active state; here you can undo many of the changes made on entering the background.
//    [self syncWithCompletion:NULL];
    BOOL autoCheck = [[NSUserDefaults standardUserDefaults] boolForKey:@"kAutoTheme"];
    if (autoCheck) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self checkThemeWithScreenLight];
        });
    }
    
    
}


- (void)applicationDidBecomeActive:(UIApplication *)application {
    if (self.storageStartupMessage) return;
    PWDiagnosticsRecord(@"app", @"become_active", @{});
    // Restart any tasks that were paused (or not yet started) while the application was inactive. If the application was previously in the background, optionally refresh the user interface.
    if (@available(iOS 13.0, *)) {
        BOOL userSystemDarkMode = [[NSUserDefaults standardUserDefaults] boolForKey:@"kAutoThemeDarkMode"];
           if(userSystemDarkMode) {
               BOOL same = [self iOS13SystemDark];
               dispatch_async(dispatch_get_main_queue(), ^{
                   if (!same) {
                       [self notiReloadCas:application.windows];
                       [[NSNotificationCenter defaultCenter] postNotificationName:@"RRWebNeedReload" object:nil];
                   }
               });
        }
    }
}


- (void)applicationWillTerminate:(UIApplication *)application {
    // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
//    self.caller = nil;
//    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"kBoot"];
//    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (BOOL)kBackgroundFetchNoti
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"kBackgroundFetchNoti"];
}

- (BOOL)kBackgroundFetchNotiBadge
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"kBackgroundFetchNotiBadge"];
}

- (void)loadCoreData
{
    [MagicalRecord setShouldDeleteStoreOnModelMismatch:NO];
    NSURL *storeURL = RRReaderPersistentStoreURL();
#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
    if (RRPW109AuditEnabled()) storeURL = [RRPW109AuditDirectory() URLByAppendingPathComponent:@"Model.sqlite"];
    if (RRReaderUITestMode()) {
        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
            URLByAppendingPathComponent:[@"PageswellUITest-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
        NSError *directoryError = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
            @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:directoryError.localizedDescription userInfo:nil];
        }
        storeURL = [directory URLByAppendingPathComponent:@"Model.sqlite"];
    }
#endif
    BOOL needsRestoreCommit = NO;
    NSError *restoreError = nil;
    NSURL *restoreDirectory = [RRDataBackuper coldRestoreDirectory];
    BOOL fixture = RRReaderUITestMode() || RRPW109AuditEnabled();
    NSString *priorRestoreState = fixture ? nil : [RRDataBackuper coldRestoreStatus];
    if (!fixture) {
        NSURL *modelURL = [NSBundle.mainBundle URLForResource:@"Model" withExtension:@"momd"];
        NSManagedObjectModel *model = modelURL ? [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL] : nil;
        if (![RRDataBackuper prepareColdRestoreAtStoreURL:storeURL model:model directory:restoreDirectory needsCommit:&needsRestoreCommit error:&restoreError]) {
            self.storageStartupMessage = NSLocalizedString(@"reader.icloud-restore-startup-blocked",nil);
            PWDiagnosticsRecord(@"cold_restore",@"startup_blocked",@{@"error_code":@(restoreError.code)});
            return;
        }
    }
    @try {
        [MagicalRecord setupCoreDataStackWithAutoMigratingSqliteStoreAtURL:storeURL];
    } @catch (NSException *exception) {
        self.storageStartupMessage = NSLocalizedString(@"reader.storage-startup-blocked",nil);
        return;
    }
    NSPersistentStore *opened = [NSPersistentStore MR_defaultPersistentStore];
    if (!opened || ![opened.URL.path.stringByStandardizingPath isEqual:storeURL.path.stringByStandardizingPath]) {
        self.storageStartupMessage = NSLocalizedString(@"reader.storage-startup-blocked",nil);
        return;
    }
    [RRNumericState reconcileSelectedSortCountersInContext:[NSManagedObjectContext MR_rootSavingContext]];
    if (![RRNumericState sharedState].sortReconciliationCompleted) {
        self.storageStartupMessage = NSLocalizedString(@"reader.numeric-storage-startup-blocked",nil);
        return;
    }
    NSError *accountError = nil;
    if (![RRAccountStore ensureLocalAccount:&accountError reconcileExternalState:!needsRestoreCommit]) {
        self.storageStartupMessage = NSLocalizedString(@"reader.storage-startup-blocked",nil);
        if (fixture) @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:accountError.localizedDescription userInfo:nil];
        return;
    }
    if (needsRestoreCommit) {
        if (![RRDataBackuper commitColdRestoreAtStoreURL:storeURL directory:restoreDirectory error:&restoreError]) {
            self.storageStartupMessage = NSLocalizedString(@"reader.icloud-restore-startup-blocked",nil);
            return;
        }
        // The database is now committed; external-state maintenance is no longer part of the rollback window.
        if (![RRAccountStore ensureLocalAccount:&accountError]) {
            self.storageStartupMessage = NSLocalizedString(@"reader.storage-startup-blocked",nil);
            return;
        }
        self.coldRestoreFeedback = NSLocalizedString(@"reader.icloud-restore-committed",nil);
    } else if ([priorRestoreState isEqual:@"armed"] && [[RRDataBackuper coldRestoreStatus] isEqual:@"rolled-back"]) {
        self.coldRestoreFeedback = NSLocalizedString(@"reader.icloud-restore-rolled-back",nil);
    } else if ([priorRestoreState isEqual:@"staged"] && [[RRDataBackuper coldRestoreStatus] isEqual:@"rejected"]) {
        self.coldRestoreFeedback = NSLocalizedString(@"reader.icloud-restore-rejected",nil);
    }
#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
    if (RRPW109AuditEnabled()) [self pwSeedNaturalAuditAccounts];
    if (RRReaderUITestMode()) {
        NSLog(@"PageswellUITestFixture STORE_READY");
        [self seedPageswellUITestFixture];
        NSError *verificationError = nil;
        NSArray *accounts = [RRAccountStore visibleAccounts:&verificationError];
        NSSet *identities = [NSSet setWithArray:[accounts valueForKey:@"id"] ?: @[]];
        if (verificationError || accounts.count != 2 ||
            ![identities containsObject:RRAccountStore.localAccountID] ||
            ![identities containsObject:@"ui-remote"]) {
            @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:verificationError.localizedDescription ?: @"Expected two visible synthetic accounts" userInfo:nil];
        }
        NSLog(@"PageswellUITestFixture READY accounts=%lu", (unsigned long)accounts.count);
    }
#endif
}

#if PW_APPDELEGATE_UI_FIXTURE_ENABLED
- (void)pwSeedNaturalAuditAccounts
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    NSAssert(context, @"Natural audit requires a persistent store");
    __block NSError *error = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", RRAccountStore.localAccountID];
        NSManagedObject *local = [[context executeFetchRequest:request error:&error] firstObject];
        if (!local || error) return;
        NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
        feeds.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", @"pw109-local-feed"];
        NSArray *existing = [context executeFetchRequest:feeds error:&error];
        if (error) return;
        if (!existing.count) {
            NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
            [feed setValuesForKeysWithDictionary:@{ @"account": local, @"uuid": @"pw109-local-feed", @"title": @"PW109 local", @"url": [NSURL URLWithString:@"https://pw109-local.invalid/rss"], @"useautoupdate": @YES, @"usettl": @NO }];
        }
        for (NSString *kind in @[@"freshrss", @"feedbin"]) {
            NSString *identifier = [@"pw109-" stringByAppendingString:kind];
            request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", identifier];
            NSArray *matches = [context executeFetchRequest:request error:&error];
            if (error) return;
            if (matches.count) continue;
            NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            NSString *url = [kind isEqualToString:@"freshrss"] ? @"https://pw109-fresh.invalid/api/greader.php" : @"https://api.feedbin.com/v2/";
            [account setValuesForKeysWithDictionary:@{ @"uuid": identifier, @"kind": kind, @"displayName": identifier, @"baseURL": url, @"createdAt": NSDate.date }];
        }
        if (context.hasChanges && ![context save:&error] && !error) error = [NSError errorWithDomain:@"PW109Audit" code:1 userInfo:nil];
    }];
    if (error) @throw [NSException exceptionWithName:@"PW109NaturalAudit" reason:@"Fixture store save failed" userInfo:nil];
    NSArray *accounts = [RRAccountStore visibleAccounts:&error];
    NSSet *expected = [NSSet setWithArray:@[RRAccountStore.localAccountID, @"pw109-freshrss", @"pw109-feedbin"]];
    if (error || accounts.count != 3 || ![[NSSet setWithArray:[accounts valueForKey:@"id"]] isEqualToSet:expected]) {
        @throw [NSException exceptionWithName:@"PW109NaturalAudit" reason:@"Fixture identity mismatch" userInfo:nil];
    }
    for (NSString *accountID in expected) [RRAccountStore setSyncPolicy:RRAccountSyncPolicyBackground forAccountID:accountID];
    PWDiagnosticsRecord(@"pw109_audit", @"ready", @{ @"accounts": @3 });
}

- (void)seedPageswellUITestFixture
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:@"Missing root context" userInfo:nil];
    __block NSError *error = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", RRAccountStore.localAccountID];
        NSManagedObject *local = [[context executeFetchRequest:request error:&error] firstObject];
        if (error) return;
        if (!local) {
            error = [NSError errorWithDomain:@"PageswellUITestFixture" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Missing Local seed"}];
            return;
        }
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"account":local, @"uuid":@"ui-feed", @"title":@"Pageswell Fixture Feed", @"url":[NSURL URLWithString:@"https://fixture.invalid/rss"], @"useautoupdate":@NO, @"usereadmode":@YES, @"usesafari":@NO, @"updateDate":NSDate.date}];
        NSArray *titles = @[@"Fixture Alpha", @"Fixture Bravo", @"Fixture Charlie"];
        NSMutableString *longContent = [@"<p>Pageswell fixture body.</p><p>Local deterministic reader content.</p>" mutableCopy];
        for (NSUInteger paragraph = 1; paragraph <= 30; paragraph++) {
            [longContent appendFormat:@"<p>Reading position marker %lu. This paragraph makes the article long enough to exercise saving and restoring an actual reading position.</p>", (unsigned long)paragraph];
        }
        NSUInteger articleCount = [NSProcessInfo.processInfo.arguments containsObject:@"--pageswell-ui-long-list"] ? 19 : titles.count;
        for (NSUInteger i = 0; i < articleCount; i++) {
            NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
            NSString *identifier = [NSString stringWithFormat:@"ui-article-%lu", (unsigned long)i];
            NSString *title = i < titles.count ? titles[i] : [NSString stringWithFormat:@"Fixture Article %lu", (unsigned long)i];
            [article setValuesForKeysWithDictionary:@{@"feed":feed, @"uuid":identifier, @"identifier":identifier, @"uniqueIdentifier":identifier, @"title":title, @"date":[NSDate dateWithTimeIntervalSinceNow:-60.0 * i], @"readed":@(i == 1), @"liked":@(i == 1), @"readlater":@(i == 2), @"content":i == 0 ? longContent : @"<p>Pageswell fixture body.</p><p>Local deterministic reader content.</p>", @"summary":@"Pageswell fixture summary."}];
        }
        // A second synthetic account shares the feed URL but never a credential.
        NSManagedObject *remote = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [remote setValuesForKeysWithDictionary:@{@"uuid":@"ui-remote", @"kind":@"feedbin", @"displayName":@"Fixture remote", @"createdAt":[NSDate dateWithTimeIntervalSinceNow:1]}];
        NSManagedObject *remoteFeed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [remoteFeed setValuesForKeysWithDictionary:@{@"account":remote, @"uuid":@"ui-remote-feed", @"remoteID":@"9001", @"title":@"Fixture Remote Feed", @"url":[NSURL URLWithString:@"https://fixture.invalid/rss"], @"useautoupdate":@NO}];
        NSManagedObject *remoteArticle = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [remoteArticle setValuesForKeysWithDictionary:@{@"feed":remoteFeed, @"uuid":@"ui-remote-article", @"remoteID":@"9002", @"identifier":@"ui-remote-article", @"uniqueIdentifier":@"ui-remote-article", @"title":@"Fixture Remote Article", @"date":NSDate.date, @"readed":@NO, @"content":@"<p>Synthetic remote fixture.</p>"}];
        if (![context save:&error] && !error) {
            error = [NSError errorWithDomain:@"PageswellUITestFixture" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Fixture save returned NO"}];
        }
    }];
    if (error || ![RRAccountStore activateLocalAccount:&error]) {
        @throw [NSException exceptionWithName:@"PageswellUITestFixture" reason:error.localizedDescription ?: @"Seed activation failed" userInfo:nil];
    }
}
#endif

- (BOOL)application:(UIApplication *)application shouldRestoreApplicationState:(NSCoder *)coder
{
    return !self.storageStartupMessage && !RRReaderUITestMode();
}

//- (BOOL)application:(UIApplication *)application shouldSaveApplicationState:(NSCoder *)coder
//{
//    return YES;
//}

- (BOOL)application:(UIApplication *)application shouldSaveSecureApplicationState:(NSCoder *)coder
{
    return !self.storageStartupMessage && !RRReaderUITestMode();
}

- (void)application:(UIApplication *)application performActionForShortcutItem:(UIApplicationShortcutItem *)shortcutItem completionHandler:(void (^)(BOOL))completionHandler
{
    if (self.storageStartupMessage) { if (completionHandler) completionHandler(NO); return; }
    if([shortcutItem.type isEqualToString:@"search"])
    {
        NSString* urlStr = (NSString*)shortcutItem.userInfo[@"scheme"];
        if (urlStr) {
            [self handleScheme:[NSURL URLWithString:urlStr]];
        }
    }
}

- (void)handleScheme:(NSURL*)url
{
 
    __block NSString* keyword = nil;
    if ([[url host] isEqualToString:@"search"]) {
        NSURLComponents *components = [[NSURLComponents alloc] initWithString:url.absoluteString];
        [components.queryItems enumerateObjectsUsingBlock:^(NSURLQueryItem * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {

            if ([obj.name isEqualToString:@"keyword"]) {
                keyword = obj.value;
            }
        }];
    }
    if (!keyword) {
        RRReaderShowGlobalFeedback(NSLocalizedString(@"reader.the-keyword-parameter-is-missing", nil));
        return;
    }
    
    NSString* searchText = keyword;
    RRFeedInfoListOtherModel* mSearch = [RRFeedInfoListOtherModel searchModel:searchText];
    UIViewController* view = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model":mSearch}];
    if (view) {
        [[self topVC] pushViewController:view animated:YES];
    }
    else {
        RRReaderShowGlobalFeedback([NSString stringWithFormat:NSLocalizedString(@"reader.unsupported-url-scheme", nil),[url absoluteString]._urlDecodeString]);
    }
    
}

- (UINavigationController*)topVC
{
    UINavigationController* n = nil;
    if ([self.window.rootViewController isKindOfClass:[UISplitViewController class]]) {
        UISplitViewController* split = (UISplitViewController*)self.window.rootViewController;
        UIViewController* v = [split.viewControllers firstObject];
        //        //NSLog(@"%@",v);
        if ([v isKindOfClass:[UINavigationController class]]) {
            n = (UINavigationController*)v;
        }
    }
    else {
        if ([self.window.rootViewController isKindOfClass:[UINavigationController class]]) {
            n = (UINavigationController*)self.window.rootViewController;
        }
    }
    return n;
}

- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options
{
    if (self.storageStartupMessage) return NO;
    if ([url.scheme.lowercaseString isEqualToString:@"readerprime"]) {
        [self handleScheme:url];
        return YES;
    }
    UIViewController *controller = self.window.rootViewController;
    if (![RRAccountsViewController isOPMLFileURL:url]) {
        RRReaderShowFeedback(controller, NSLocalizedString(@"reader.only-opml-files-are-supported", nil));
        return NO;
    }
    [RRAccountsViewController importOPMLAtURL:url fromController:controller];
    return YES;
}

@end
