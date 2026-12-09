//
//  RRFeedLoader.m
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRFeedLoader.h"
#import <UIKit/UIKit.h>
//@import Fork_MWFeedParser;

#import "MVPViewLoadProtocol.h"
#import "RRGetWebIconOperation.h"
@import mvc_base;
@import oc_string;
#import "RRFeedInfoListModel.h"
@import DateTools;
#import "RRFeedArticleModel.h"
#import "RPDataManager.h"
#import "RRFeedAction.h"
@import KissXML;
@import RegexKitLite;
#import "RRCoreDataModel.h"
#import "../CoreData/RRAccountStore.h"
#import "../Custom/RRInternalDiagnostics.h"
#import "../Feed/RRFeedbinService.h"
#import "../Feed/RRFreshRSSService.h"
#import "RRBackgroundRefreshPolicy.h"

NSString *const RRLocalLastRefreshKey = @"RRLocalLastRefreshAt";
NSString *const RRAccountRefreshStateDidChange = @"RRAccountRefreshStateDidChange";
typedef void (^RRAccountRefreshCompletion)(NSError * _Nullable error);
typedef void (^RRAccountRefreshResultCompletion)(NSNumber * _Nullable savedArticles, NSError * _Nullable error);

static void RRRecordAccountRefresh(NSString *kind, NSDate *startedAt, NSError *error)
{
    PWDiagnosticsRecord(@"account_refresh", kind, @{
        @"failed": @(error != nil),
        @"error_code": @(error.code),
        @"network_error": @([error.domain isEqualToString:NSURLErrorDomain]),
        @"elapsed_ms": @((NSInteger)(-[startedAt timeIntervalSinceNow] * 1000))
    });
}

@interface RRFeedLoader ()
@property (nonatomic, strong) NSOperationQueue* highQuene;
@property (nonatomic, strong) NSOperationQueue* quene;
@property (nonatomic, strong) NSOperationQueue* netQuene;
@property (nonatomic, assign) BOOL isFeeding;
@property (nonatomic, weak) FMFeedParserOperation* currentOperation;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<RRAccountRefreshResultCompletion> *> *accountRefreshCompletions;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *backgroundRefreshOwners;
@property (nonatomic, strong) NSMutableDictionary<NSString *, RRFreshRSSPullControl *> *backgroundPullControls;
@property (nonatomic, strong) NSMutableSet<NSString *> *cancelledBackgroundAccounts;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *deferredRefreshes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *foregroundRefreshStarts;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *accountRefreshStarts;
@property (nonatomic, strong) NSMutableSet<NSString *> *expiredForegroundRefreshes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<RRAccountRefreshCompletion> *> *localImportRefreshCompletions;
@property (nonatomic, strong) NSMutableArray<dispatch_block_t> *localSubscriptionChanges;
@property (nonatomic, strong) NSMutableArray<dispatch_block_t> *queuedLocalAccountRefreshes;
@property (nonatomic, strong) NSMutableSet<NSString *> *queuedBackgroundLocalAccounts;
@end

@implementation RRFeedLoader

- (void)setQualityLevel:(NSQualityOfService)service
{
    [self.quene setQualityOfService:service];
    [self.netQuene setQualityOfService:service];
}

+ (instancetype)sharedLoader
{
    static RRFeedLoader* _shared_loader_g = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _shared_loader_g = [[RRFeedLoader alloc] init];
//        _shared_loader_g.useMainQuene = NO;
        [_shared_loader_g setQualityLevel:NSQualityOfServiceDefault];
    });
    return _shared_loader_g;
}

- (NSOperationQueue *)quene
{
    if (!_quene) {
        _quene = [[NSOperationQueue alloc] init];
        [_quene setMaxConcurrentOperationCount:50];
    }
    return _quene;
}

- (NSOperationQueue *)netQuene
{
    if (!_netQuene) {
        _netQuene = [[NSOperationQueue alloc] init];
        _netQuene.qualityOfService = NSQualityOfServiceDefault;
        [_netQuene setMaxConcurrentOperationCount:50];
    }
    return _netQuene;
}

- (NSOperationQueue *)highQuene
{
    if (!_highQuene) {
        _highQuene = [[NSOperationQueue alloc] init];
        [_highQuene setQualityOfService:NSQualityOfServiceDefault];
        [_netQuene setMaxConcurrentOperationCount:50];
    }
    return _highQuene;
}

- (FMFeedParserOperation*)loadFeed:(NSString *)url infoBlock:(void (^)(MWFeedInfo * _Nonnull))infoblock itemBlock:(void (^)(MWFeedItem * _Nonnull))itemblock errorBlock:(void (^)(NSError * _Nonnull))errblock finishBlock:(void (^)(void))finishblock needUpdateIcon:(BOOL)need
{
    FMFeedParserOperation* (^feed)(NSString*,NSString*,NSOperationQueue*) = ^(NSString* name,NSString* url,NSOperationQueue* quene) {
        FMFeedParserOperation* o = [[FMFeedParserOperation alloc] init];
        o.feedURL = [NSURL URLWithString:url];
        o.title = name;
        o.netWorkQuene = quene;
        o.timeout = 4;
        return o;
    };
    
    FMFeedParserOperation* o = feed(@"1",url,self.netQuene);
    [o setParseInfoBlock:^(MWFeedInfo * _Nonnull info) {
        if (need) {
            RRGetWebIconOperation* o = [[RRGetWebIconOperation alloc] init];
            [o setHost:[NSURL URLWithString:info.link]];
            [o setGetIconBlock:^(NSString * _Nonnull icon) {
                info.icon = icon;
            }];
            [o start];
        }
        if (infoblock) {
            infoblock(info);
        }
    }];
    
    [o setParseItemBlock:^(MWFeedItem * _Nonnull item) {
        if (itemblock) {
            itemblock(item);
        }
    }];
    
    [o setParseErrorBlock:^(NSError * _Nonnull error) {
        if (errblock) {
            errblock(error);
        }
    }];
    
    [o setCompletionBlock:^{
        if (finishblock) {
            finishblock();
        }
    }];
    
    //NSLog(@"Add Operation %@",url);
    [self.highQuene addOperation:o];
    return o;
}

- (NSArray*)reloadAll:(NSArray<NSString *> *)feedURIs infoBlock:(void (^)(MWFeedInfo * _Nonnull))infoblock itemBlock:(void (^)(MWFeedInfo * _Nonnull, MWFeedItem * _Nonnull))itemblock errorBlock:(void (^)(NSString * _Nonnull, NSError * _Nonnull))errblock finishBlock:(void (^)(void))finishblock
{
    __block NSMutableArray* operations = [[NSMutableArray alloc] init];
    [feedURIs enumerateObjectsUsingBlock:^(NSString*  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        __block MWFeedInfo *feedInfo = nil;
        id o = [self loadFeed:obj infoBlock:^(MWFeedInfo * _Nonnull info) {
            feedInfo = info;
            if (infoblock) {
                infoblock(info);
            }
        } itemBlock:^(MWFeedItem * _Nonnull item) {
            if (itemblock && feedInfo) itemblock(feedInfo, item);
        } errorBlock:^(NSError * _Nonnull error) {
            if (errblock) {
                errblock(obj,error);
            }
        } finishBlock:^{
            if (finishblock) {
                finishblock();
            }
        } needUpdateIcon:NO];
        [operations addObject:o];
    }];
    return operations;
}

- (void)cancel:(FMFeedParserOperation *)operation
{
    [operation cancel];
}

- (NSDateFormatter *)shortDateFormatter
{
    if (!_shortDateFormatter) {
        _shortDateFormatter = [[NSDateFormatter alloc] init];
        [_shortDateFormatter setDateStyle:NSDateFormatterShortStyle];
        [_shortDateFormatter setTimeStyle:NSDateFormatterNoStyle];
    }
    return _shortDateFormatter;
}

- (NSDateFormatter *)shortDateAndTimeFormatter
{
    if (!_shortDateAndTimeFormatter) {
        _shortDateAndTimeFormatter = [[NSDateFormatter alloc] init];
        [_shortDateAndTimeFormatter setDateStyle:NSDateFormatterShortStyle];
        [_shortDateAndTimeFormatter setTimeStyle:NSDateFormatterShortStyle];
    }
    return _shortDateAndTimeFormatter;
}


- (UIViewController *)feedItem:(NSString *)url errorBlock:(void (^)(NSError * _Nonnull))errblock cancelBlock:(void (^)(void))cancelBlock finishBlock:(void (^)(void))finishblock
{
    if (self.isFeeding) {
        return nil;
    }
    self.isFeeding = YES;
    
    id v = [MVPRouter viewForURL:@"rr://feed" withUserInfo:nil];
    id<MVPViewLoadProtocol> tv = nil;
    if ([v conformsToProtocol:@protocol(MVPViewLoadProtocol)]) {
        tv = v;
    }
    
    __weak typeof(self) weakself = self;
    FMFeedParserOperation* operation = [[RRFeedLoader sharedLoader] loadFeed:url infoBlock:^(MWFeedInfo * _Nonnull info) {
        if (tv) {
            [tv loadData:info];
        }
    } itemBlock:^(MWFeedItem * _Nonnull item) {
        if (tv) {
            [tv loadData:item];
        }
    } errorBlock:^(NSError * _Nonnull error) {
        if (errblock) {
            errblock(error);
        }
        if (tv) {
            [tv loadError:error];
        }
        weakself.isFeeding = NO;
    } finishBlock:^{
        if (tv) {
            [tv loadFinish];
        }
        if (finishblock) {
            finishblock();
        }
        weakself.isFeeding = NO;
    } needUpdateIcon:YES];
    
    if (tv) {
        [tv setCancelBlock:^{
            [weakself canncelCurrentFeed];
            if (cancelBlock) {
                cancelBlock();
            }
        }];
    }
    
    self.currentOperation = operation;
    return v;
}


- (__kindof UIViewController*)feedItem:(NSString*)url errorBlock:(nonnull void (^)(NSError * _Nonnull))errblock finishBlock:(nonnull void (^)(void))finishblock
{
    return [self feedItem:url errorBlock:errblock cancelBlock:^{
        
    } finishBlock:finishblock];
}

- (void)canncelCurrentFeed
{
    if (self.currentOperation) {
        [self.currentOperation cancel];
        self.isFeeding = NO;
    }
}

- (BOOL)isRefreshingAccountID:(NSString *)accountID
{
    return accountID.length && self.accountRefreshCompletions[accountID] != nil;
}

- (BOOL)isRefreshingAnyAccount
{
    NSAssert(NSThread.isMainThread, @"Account refresh ownership is main-queue confined");
    return self.accountRefreshCompletions.count > 0;
}

- (BOOL)hasActiveForegroundRefreshes
{
    NSAssert(NSThread.isMainThread, @"Account refresh ownership is main-queue confined");
    return self.foregroundRefreshStarts.count != 0;
}

- (void)markForegroundRefreshesExpired
{
    NSAssert(NSThread.isMainThread, @"Account refresh ownership is main-queue confined");
    if (!self.expiredForegroundRefreshes) self.expiredForegroundRefreshes = [NSMutableSet set];
    [self.expiredForegroundRefreshes addObjectsFromArray:self.foregroundRefreshStarts.allKeys ?: @[]];
    PWDiagnosticsRecord(@"account_refresh", @"foreground_budget_expired", @{ @"accounts": @(self.expiredForegroundRefreshes.count) });
}

- (void)refreshAccountID:(NSString *)accountID completion:(void (^)(NSError *error))completion
{
    [self refreshAccountID:accountID resultCompletion:^(NSNumber *savedArticles, NSError *error) { completion(error); }];
}

- (void)refreshAccountID:(NSString *)accountID resultCompletion:(RRAccountRefreshResultCompletion)completion
{
    [self refreshAccountID:accountID backgroundOwner:nil resultCompletion:completion];
}

- (void)refreshAccountID:(NSString *)accountID backgroundOwner:(NSString *)owner resultCompletion:(RRAccountRefreshResultCompletion)completion
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshAccountID:accountID backgroundOwner:owner resultCompletion:completion]; });
        return;
    }
    if (!accountID.length) {
        [self performAccountRefreshWithID:accountID resultCompletion:completion];
        return;
    }
    if (!self.accountRefreshCompletions) self.accountRefreshCompletions = [NSMutableDictionary dictionary];
    NSMutableArray<RRAccountRefreshResultCompletion> *waiting = self.accountRefreshCompletions[accountID];
    if (waiting) {
        NSNumber *operationStarted = self.accountRefreshStarts[accountID];
        BOOL staleForeground = [self.expiredForegroundRefreshes containsObject:accountID] ||
            (owner && operationStarted && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground &&
             NSProcessInfo.processInfo.systemUptime - operationStarted.doubleValue >= 25.0);
        if ([self.cancelledBackgroundAccounts containsObject:accountID] || staleForeground) {
            // Drain the old generation before a fresh consumer starts. Never overlap
            // a service write or a Local import. FreshRSS cancels only its read phase.
            if (!self.deferredRefreshes) self.deferredRefreshes = [NSMutableDictionary dictionary];
            NSMutableArray *next = self.deferredRefreshes[accountID];
            if (!next) self.deferredRefreshes[accountID] = next = [NSMutableArray array];
            [next addObject:@{ @"owner": owner ?: NSNull.null, @"completion": [completion copy] }];
            if (staleForeground) {
                if (!self.cancelledBackgroundAccounts) self.cancelledBackgroundAccounts = [NSMutableSet set];
                [self.cancelledBackgroundAccounts addObject:accountID];
                [self.backgroundPullControls[accountID] cancel];
            }
            PWDiagnosticsRecord(@"account_refresh", @"deferred_stale", @{ @"background": @(owner != nil), @"waiters": @(next.count) });
            return;
        }
        NSString *existingOwner = self.backgroundRefreshOwners[accountID];
        if (existingOwner && ![existingOwner isEqualToString:owner]) {
            // Foreground (or another background run) now shares this request; never cancel it on expiry.
            [self.backgroundRefreshOwners removeObjectForKey:accountID];
        }
        PWDiagnosticsRecord(@"account_refresh", @"joined_inflight", @{ @"waiters": @(waiting.count), @"background_exclusive": @(self.backgroundRefreshOwners[accountID] != nil) });
        [waiting addObject:[completion copy]];
        return;
    }
    if (owner) {
        if (!self.backgroundRefreshOwners) self.backgroundRefreshOwners = [NSMutableDictionary dictionary];
        self.backgroundRefreshOwners[accountID] = owner;
    }
    if (!self.accountRefreshStarts) self.accountRefreshStarts = [NSMutableDictionary dictionary];
    self.accountRefreshStarts[accountID] = @(NSProcessInfo.processInfo.systemUptime);
    if (!owner) {
        if (!self.foregroundRefreshStarts) self.foregroundRefreshStarts = [NSMutableDictionary dictionary];
        self.foregroundRefreshStarts[accountID] = @(NSProcessInfo.processInfo.systemUptime);
    }
    NSMutableArray *generation = [NSMutableArray arrayWithObject:[completion copy]];
    self.accountRefreshCompletions[accountID] = generation;
    [NSNotificationCenter.defaultCenter postNotificationName:RRAccountRefreshStateDidChange object:accountID];
    [self performAccountRefreshWithID:accountID resultCompletion:^(NSNumber *savedArticles, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.accountRefreshCompletions[accountID] != generation) {
                PWDiagnosticsRecord(@"account_refresh", @"stale_completion_ignored", @{});
                return;
            }
            NSArray<RRAccountRefreshResultCompletion> *callbacks = generation.copy;
            NSArray<NSDictionary *> *retry = [self.deferredRefreshes[accountID] copy];
            [self.deferredRefreshes removeObjectForKey:accountID];
            [self.foregroundRefreshStarts removeObjectForKey:accountID];
            [self.accountRefreshStarts removeObjectForKey:accountID];
            [self.expiredForegroundRefreshes removeObject:accountID];
            [self.cancelledBackgroundAccounts removeObject:accountID];
            [self.backgroundRefreshOwners removeObjectForKey:accountID];
            [self.backgroundPullControls removeObjectForKey:accountID];
            [self.accountRefreshCompletions removeObjectForKey:accountID];
            [NSNotificationCenter.defaultCenter postNotificationName:RRAccountRefreshStateDidChange object:accountID];
            for (RRAccountRefreshResultCompletion callback in callbacks) callback(savedArticles, error);
            for (NSDictionary *request in retry) {
                NSString *retryOwner = request[@"owner"] == NSNull.null ? nil : request[@"owner"];
                RRAccountRefreshResultCompletion callback = request[@"completion"];
                [self refreshAccountID:accountID backgroundOwner:retryOwner resultCompletion:callback];
            }
            [self runQueuedLocalWork];
        });
    }];
}

- (RRFreshRSSPullControl *)backgroundPullControlForAccountID:(NSString *)accountID
{
    if (!self.accountRefreshCompletions[accountID]) return nil;
    if (!self.backgroundPullControls) self.backgroundPullControls = [NSMutableDictionary dictionary];
    RRFreshRSSPullControl *control = [RRFreshRSSPullControl new];
    self.backgroundPullControls[accountID] = control;
    return control;
}

- (void)cancelBackgroundRefreshesForOwner:(NSString *)owner
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self cancelBackgroundRefreshesForOwner:owner]; });
        return;
    }
    if (!owner.length) return;
    NSMutableArray *expired = [NSMutableArray array];
    for (NSString *accountID in self.deferredRefreshes.allKeys) {
        NSMutableArray *requests = self.deferredRefreshes[accountID];
        for (NSDictionary *request in requests.copy) {
            if ([request[@"owner"] isEqual:owner]) {
                [expired addObject:request];
                [requests removeObjectIdenticalTo:request];
            }
        }
        if (!requests.count) [self.deferredRefreshes removeObjectForKey:accountID];
    }
    for (NSDictionary *request in expired) {
        RRAccountRefreshResultCompletion callback = request[@"completion"];
        callback(nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
    }
    for (NSString *accountID in self.backgroundRefreshOwners.allKeys) {
        if (![self.backgroundRefreshOwners[accountID] isEqualToString:owner]) continue;
        RRFreshRSSPullControl *control = self.backgroundPullControls[accountID];
        // Mark even non-cancellable Local/Feedbin work stale. Its transport drains
        // without interruption; subsequent consumers must start a new generation.
        if (!self.cancelledBackgroundAccounts) self.cancelledBackgroundAccounts = [NSMutableSet set];
        [self.cancelledBackgroundAccounts addObject:accountID];
        [self.backgroundRefreshOwners removeObjectForKey:accountID];
        [control cancel];
    }
}

- (void)refreshLocalAccountAfterImport:(RRAccountRefreshCompletion)completion
{
    [self refreshLocalAccountAfterImportForAccountID:RRAccountStore.localAccountID completion:completion];
}

- (void)refreshLocalAccountAfterImportForAccountID:(NSString *)accountID completion:(RRAccountRefreshCompletion)completion
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshLocalAccountAfterImportForAccountID:accountID completion:completion]; });
        return;
    }
    if (![RRAccountStore isLocalAccountID:accountID]) {
        completion([NSError errorWithDomain:@"RRAccountRefresh" code:2 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable", nil)}]);
        return;
    }
    if (!self.localImportRefreshCompletions) self.localImportRefreshCompletions = [NSMutableDictionary dictionary];
    NSMutableArray *callbacks = self.localImportRefreshCompletions[accountID];
    if (!callbacks) self.localImportRefreshCompletions[accountID] = callbacks = [NSMutableArray array];
    [callbacks addObject:[completion copy]];
    [self runQueuedLocalWork];
}

- (void)performAfterLocalRefresh:(dispatch_block_t)change
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self performAfterLocalRefresh:change]; });
        return;
    }
    if (!self.localSubscriptionChanges) self.localSubscriptionChanges = [NSMutableArray array];
    [self.localSubscriptionChanges addObject:[change copy]];
    [self runQueuedLocalWork];
}

- (void)runQueuedLocalWork
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self runQueuedLocalWork]; });
        return;
    }
    if (self.loading) return;
    dispatch_block_t nextRefresh = self.queuedLocalAccountRefreshes.firstObject;
    if (nextRefresh) {
        [self.queuedLocalAccountRefreshes removeObjectAtIndex:0];
        nextRefresh();
        return;
    }
    if (self.accountRefreshCompletions.count) return;
    NSArray<dispatch_block_t> *changes = self.localSubscriptionChanges.copy;
    [self.localSubscriptionChanges removeAllObjects];
    for (dispatch_block_t change in changes) change();
    if (!self.localImportRefreshCompletions.count) return;
    NSString *accountID = self.localImportRefreshCompletions.allKeys.firstObject;
    NSArray<RRAccountRefreshCompletion> *callbacks = [self.localImportRefreshCompletions[accountID] copy];
    [self.localImportRefreshCompletions removeObjectForKey:accountID];
    [self refreshAccountID:accountID completion:^(NSError *error) {
        for (RRAccountRefreshCompletion callback in callbacks) callback(error);
    }];
}

- (void)performAccountRefreshWithID:(NSString *)accountID resultCompletion:(RRAccountRefreshResultCompletion)completion
{
    NSDate *startedAt = NSDate.date;
    NSError *accountError = nil;
    NSDictionary<NSString *, NSString *> *account = nil;
    for (NSDictionary<NSString *, NSString *> *candidate in [RRAccountStore accounts:&accountError]) {
        if ([candidate[@"id"] isEqualToString:accountID]) {
            account = candidate;
            break;
        }
    }
    NSString *kind = account[@"kind"];
    BOOL background = accountID.length && self.backgroundRefreshOwners[accountID] != nil;
    if ((accountID.length && [self.cancelledBackgroundAccounts containsObject:accountID]) ||
        (background && !RRAccountSyncPolicyAllowsAutomaticRefresh([RRAccountStore syncPolicyForAccountID:accountID], YES))) {
        completion(nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
        return;
    }
    if ([kind isEqualToString:@"feedbin"]) {
        [RRFeedbinService syncAccountID:accountID completion:^(NSError *error) {
            RRRecordAccountRefresh(@"feedbin", startedAt, error);
            completion(nil, error);
        }];
        return;
    }
    if ([kind isEqualToString:@"freshrss"]) {
        [RRFreshRSSService syncAccountID:accountID control:[self backgroundPullControlForAccountID:accountID] resultCompletion:^(NSUInteger savedArticles, NSError *error) {
            RRRecordAccountRefresh(@"freshrss", startedAt, error);
            completion(@(savedArticles), error);
        }];
        return;
    }
    if (![kind isEqualToString:@"local"]) {
        NSError *error = accountError ?: [NSError errorWithDomain:@"RRAccountRefresh" code:2 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.account-unavailable", nil)}];
        RRRecordAccountRefresh(@"account_unavailable", startedAt, error);
        completion(nil, error);
        return;
    }
    if (self.loading) {
        if (!self.queuedLocalAccountRefreshes) self.queuedLocalAccountRefreshes = [NSMutableArray array];
        if (background) {
            if (!self.queuedBackgroundLocalAccounts) self.queuedBackgroundLocalAccounts = [NSMutableSet set];
            [self.queuedBackgroundLocalAccounts addObject:accountID];
        }
        __weak typeof(self) weakSelf = self;
        [self.queuedLocalAccountRefreshes addObject:^{
            [weakSelf.queuedBackgroundLocalAccounts removeObject:accountID];
            [weakSelf performAccountRefreshWithID:accountID resultCompletion:completion];
        }];
        return;
    }

    NSPredicate *scope = [NSPredicate predicateWithFormat:@"account.uuid == %@", accountID];
    NSArray<EntityFeedInfo *> *feeds = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:nil asc:YES];
    NSMutableOrderedSet<NSString *> *URLs = [NSMutableOrderedSet orderedSet];
    NSDate *now = NSDate.date;
    NSUInteger due = 0;
    for (EntityFeedInfo *feed in feeds) {
        // The account policy is authoritative; legacy useautoupdate remains stored but is not a gate.
        if (background && !RRBackgroundFeedIsDue(YES, feed.usettl, feed.updateDate, feed.ttl, now)) continue;
        due++;
        if (feed.url.absoluteString.length) [URLs addObject:feed.url.absoluteString];
    }
    if (background) {
        PWDiagnosticsRecord(@"sync", @"local_eligibility", @{
            @"feeds": @(feeds.count), @"enabled": @(feeds.count), @"due": @(due),
            @"valid_urls": @(URLs.count), @"loader_busy": @NO
        });
    }
    [self refresh:URLs.array accountID:accountID endRefreshBlock:nil finishBlock:^(NSUInteger total, NSUInteger failed, NSUInteger articles) {
        PWDiagnosticsRecord(@"account_refresh", @"local", @{
            @"feeds": @(total), @"failed_feeds": @(failed), @"new_articles": @(articles),
            @"elapsed_ms": @((NSInteger)(-[startedAt timeIntervalSinceNow] * 1000))
        });
        if (failed) {
            NSString *message = [NSString stringWithFormat:NSLocalizedString(@"reader.feeds-that-couldnt-refresh", nil), (unsigned long)failed];
            completion(@(articles), [NSError errorWithDomain:@"RRAccountRefresh" code:1 userInfo:@{NSLocalizedDescriptionKey: message}]);
            return;
        }
        if (total) {
            [RRAccountStore recordLocalRefreshForAccountID:accountID];
            [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
        }
        completion(@(articles), nil);
    }];
}

- (void)refresh:(NSArray*)origin endRefreshBlock:(void (^)(void))endBlock finishBlock:(void (^)(NSUInteger all,NSUInteger error, NSUInteger article))finishBlock;
{
    [self refresh:origin endRefreshBlock:endBlock progress:nil finishBlock:finishBlock];
}

- (void)refresh:(NSArray*)origin endRefreshBlock:(void (^)(void))endBlock progress:(void(^ _Nullable )(NSUInteger current,NSUInteger all))progressblock finishBlock:(void (^)(NSUInteger all,NSUInteger error, NSUInteger article))finishBlock;
{
    [self refresh:origin accountID:nil endRefreshBlock:endBlock progress:progressblock finishBlock:finishBlock];
}

- (void)refresh:(NSArray *)origin accountID:(NSString *)accountID endRefreshBlock:(void (^)(void))endBlock finishBlock:(void (^)(NSUInteger, NSUInteger, NSUInteger))finishBlock
{
    [self refresh:origin accountID:accountID endRefreshBlock:endBlock progress:nil finishBlock:finishBlock];
}

- (void)refresh:(NSArray *)origin accountID:(NSString *)accountID endRefreshBlock:(void (^)(void))endBlock progress:(void (^)(NSUInteger, NSUInteger))progressblock finishBlock:(void (^)(NSUInteger, NSUInteger, NSUInteger))finishBlock
{
    if (self.loading) {
        //NSLog(@"End 1");
        if (endBlock) {
           endBlock();
        }
        if (finishBlock) {
            finishBlock(0,0,0);
        }
        return;
    }
    self.loading = true;
    NSArray* all = origin;
    if (all.count == 0) {
         //NSLog(@"End 2");
//        [sender endRefreshing];
        if (endBlock) {
            endBlock();
        }
        if (finishBlock) {
            finishBlock(0,0,0);
        }
        self.loading = false;
        [self runQueuedLocalWork];
        return;
    }
    
    NSUInteger feedCount = all.count;
    __block NSUInteger finishCount = 0;
    //    __block NSUInteger articleCount = 0;
    __block NSUInteger errorCount = 0;
    __weak typeof(self) ws = self;
    NSMapTable* dd = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory capacity:10];
    NSMutableArray* a = [[NSMutableArray alloc] init];
    
         //NSLog(@"Step 6");
    [[RRFeedLoader sharedLoader] reloadAll:all infoBlock:^(MWFeedInfo * _Nonnull info) {
                ////NSLog(@"更新%@",info.title);
         //NSLog(@"Info 1 %@",info.title);
//        dispatch_async(dispatch_get_main_queue(), ^{
//            NSString* key = [NSString stringWithFormat:@"UPDATE_%@",info.url];
//            NSString* failedKey = [NSString stringWithFormat:@"FAILED_%@",info.url];
//            [MVCKeyValue setInt:[[NSDate date] timeIntervalSince1970] forKey:key];
//            [MVCKeyValue setBool:NO forKey:failedKey];
//        });
        
    } itemBlock:^(MWFeedInfo * _Nonnull info, MWFeedItem * _Nonnull item) {
//        //NSLog(@"item 1");
        NSArray<EntityFeedInfo *> *matches;
        @synchronized (a) {
            matches = [dd objectForKey:info];
            if (!matches) {
                NSPredicate *scope = accountID.length ?
                    [NSPredicate predicateWithFormat:@"url == %@ AND account.uuid == %@ AND account.kind == %@", info.url, accountID, @"local"] :
                    [NSPredicate predicateWithFormat:@"url == %@ AND account.kind == %@", info.url, @"local"];
                matches = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:nil asc:YES] ?: @[];
                [dd setObject:matches forKey:info];
            }
            for (EntityFeedInfo *feed in matches) {
                RRFeedArticleModel *model = [[RRFeedArticleModel alloc] initWithItem:item];
                model.feedEntity = feed;
                [a addObject:model];
            }
        }
        for (EntityFeedInfo *feed in matches) {
            if (!feed.lastUpdateResult) {
                @try { [RRFeedAction markFeedAsEnable:YES feedUUID:[feed uuid]]; }
                @catch (NSException *exception) { /* A feed status failure must not change its account scope. */ }
            }
        }
        
        //        ////NSLog(@"- %@- %@",info.title, item.title);
    } errorBlock:^(NSString * _Nonnull infoURL, NSError * _Nonnull error) {
             //NSLog(@"Error 1");
        NSPredicate *scope = accountID.length ?
            [NSPredicate predicateWithFormat:@"url == %@ AND account.uuid == %@ AND account.kind == %@", [NSURL URLWithString:infoURL], accountID, @"local"] :
            [NSPredicate predicateWithFormat:@"url == %@ AND account.kind == %@", [NSURL URLWithString:infoURL], @"local"];
        NSArray<EntityFeedInfo *> *matches = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:nil asc:YES];
        for (EntityFeedInfo *feed in matches) {
            @try { [RRFeedAction markFeedAsEnable:NO feedUUID:[feed uuid]]; }
            @catch (NSException *exception) { /* Preserve other account states. */ }
        }
     
//        NSDictionary* d = @{}
        ////NSLog(@"err %@",error);
        @synchronized (a) {
            errorCount++;
            if (accountID.length && errorCount == 1) {
                PWDiagnosticsRecord(@"account_refresh", @"local_feed_error", @{
                    @"error_code": @(error.code)
                });
            }
        }
        
    } finishBlock:^{
        
        NSUInteger completed;
        NSUInteger failed;
        @synchronized (a) {
            completed = ++finishCount;
            failed = errorCount;
        }
        ////NSLog(@"finish %ld %ld",errorCount,finishCount);
        
        if (progressblock) {
            progressblock(completed, feedCount);
        }
        
        if (completed == feedCount) {
            //NSLog(@"end block --");
            dispatch_async(dispatch_get_main_queue(), ^{
//                [sender endRefreshing];
                if (endBlock) {
                    endBlock();
                }
            });
            
            [RRFeedAction insertArticle:a finish:^(NSUInteger x) {
                //NSLog(@"添加 %ld 篇文章",x);
                dispatch_async(dispatch_get_main_queue(), ^{
                    ws.loading = false;
                    if (finishBlock) {
                        finishBlock(completed, failed, x);
                    }
                    [ws runQueuedLocalWork];
                    if (x == 0) {
                       
                    }
                    else {
//                        [self loadData];
                        if (errorCount == 0) {
                        }
                        else {
                        }
                    }
                });
            }];
        }
    }];
}

@end
