#import "RRFeedbinService.h"
#import "../Custom/RRInternalDiagnostics.h"
#import "../Custom/RRPW109SimulatorAudit.h"
#import "RRSyncPageGuard.h"
#import "../CoreData/RRAccountStore.h"
@import CoreData;
@import MagicalRecord;
@import Security;

static NSString *const RRFeedbinHost = @"api.feedbin.com";
static NSString *const RRFeedbinKeychainService = @"com.xyhux.pageswell.feedbin";
static NSMutableSet<NSString *> *RRFeedbinSyncingAccounts;
static NSMutableDictionary<NSString *, NSMutableArray<void (^)(NSError *)> *> *RRFeedbinPendingWrites;

@interface RRFeedbinService () <NSURLSessionTaskDelegate>
+ (BOOL)validEntryID:(id)value;
+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFeedbinService *)service inContext:(NSManagedObjectContext *)context completion:(void (^)(NSError * _Nullable))completion;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing;
@property (nonatomic, copy) NSString *email;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation RRFeedbinService

- (instancetype)initWithEmail:(NSString *)email password:(NSString *)password
{
    self = [super init];
    if (self) {
        _email = email.copy;
        _password = password.copy;
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.timeoutIntervalForRequest = 20;
        configuration.HTTPShouldSetCookies = NO;
        RRPW109AuditConfigureSession(configuration);
        _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:nil];
    }
    return self;
}

+ (NSError *)error:(NSString *)message code:(NSInteger)code
{
    return [NSError errorWithDomain:@"RRFeedbinService" code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (void)getURL:(NSURL *)url completion:(void (^)(id _Nullable body, NSURL * _Nullable nextURL, NSError * _Nullable error))completion
{
    if (![url.scheme isEqualToString:@"https"] || ![url.host isEqualToString:RRFeedbinHost] ||
        (url.port && url.port.integerValue != 443) || url.user || url.password ||
        ![url.path hasPrefix:@"/v2/"]) {
        completion(nil, nil, [RRFeedbinService error:NSLocalizedString(@"reader.unsafe-service-address", nil) code:1]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    NSString *basic = [[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    [request setValue:[@"Basic " stringByAppendingString:basic] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSTimeInterval requestStarted = NSProcessInfo.processInfo.systemUptime;
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        PWDiagnosticsRecord(@"feedbin_http", @"request_end", @{
            @"stage": @(RRPW109FeedbinStage(url.path)), @"elapsed_ms": @((NSInteger)((NSProcessInfo.processInfo.systemUptime-requestStarted)*1000)),
            @"http": @([response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0), @"bytes": @(data.length), @"error_code": @(error.code)
        });
        if (error) { completion(nil, nil, error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode == 401) { completion(nil, nil, [RRFeedbinService error:NSLocalizedString(@"reader.incorrect-feedbin-email-or-password", nil) code:401]); return; }
        if (http.statusCode == 429) { completion(nil, nil, [RRFeedbinService error:NSLocalizedString(@"reader.too-many-requests-to-feedbin-try-again-later", nil) code:429]); return; }
        if (http.statusCode != 200) { completion(nil, nil, [RRFeedbinService error:[NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-returned-http", nil), (long)http.statusCode] code:http.statusCode]); return; }
        id body = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : @{};
        if (error) { completion(nil, nil, error); return; }
        NSString *links = nil;
        for (NSString *key in http.allHeaderFields) {
            if ([key caseInsensitiveCompare:@"Link"] == NSOrderedSame || [key caseInsensitiveCompare:@"Links"] == NSOrderedSame) {
                links = http.allHeaderFields[key];
                break;
            }
        }
        NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:@"<([^>]+)>\\s*;\\s*rel\\s*=\\s*\"?next\"?\\b" options:NSRegularExpressionCaseInsensitive error:nil];
        NSTextCheckingResult *match = [pattern firstMatchInString:links ?: @"" options:0 range:NSMakeRange(0, links.length)];
        NSURL *nextURL = match ? [[NSURL URLWithString:[links substringWithRange:[match rangeAtIndex:1]] relativeToURL:url] absoluteURL] : nil;
        NSRegularExpression *nextRelation = [NSRegularExpression regularExpressionWithPattern:@"\\brel\\s*=\\s*\"?next\\b" options:NSRegularExpressionCaseInsensitive error:nil];
        BOOL advertisedNext = [nextRelation firstMatchInString:links ?: @"" options:0 range:NSMakeRange(0, links.length)] != nil;
        if ((advertisedNext || match) && (!nextURL || ![nextURL.scheme isEqualToString:@"https"] || ![nextURL.host isEqualToString:RRFeedbinHost] || (nextURL.port && nextURL.port.integerValue != 443) || nextURL.user || nextURL.password || nextURL.fragment || ![nextURL.path hasPrefix:@"/v2/"])) {
            completion(nil, nil, [RRFeedbinService error:NSLocalizedString(@"reader.unsafe-service-address", nil) code:1]);
            return;
        }
        completion(body, nextURL, nil);
    }] resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler
{
    NSURL *url = request.URL;
    BOOL sameService = [url.scheme isEqualToString:@"https"] && [url.host isEqualToString:RRFeedbinHost] &&
        (!url.port || url.port.integerValue == 443) && !url.user && !url.password && [url.path hasPrefix:@"/v2/"];
    if (!sameService) { completionHandler(nil); return; }
    NSMutableURLRequest *redirect = request.mutableCopy;
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [redirect setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    completionHandler(redirect);
}

- (void)getPath:(NSString *)path completion:(void (^)(id _Nullable, NSURL * _Nullable, NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:[@"https://api.feedbin.com/v2/" stringByAppendingString:path]];
    [self getURL:url completion:completion];
}

- (void)postPath:(NSString *)path object:(NSDictionary *)object completion:(void (^)(id _Nullable, NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:[@"https://api.feedbin.com/v2/" stringByAppendingString:path]];
    NSError *serializationError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:object options:0 error:&serializationError];
    if (serializationError) { completion(nil, serializationError); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode != 200) {
            completion(nil, [RRFeedbinService error:http.statusCode == 401 ? NSLocalizedString(@"reader.feedbin-credentials-have-expired", nil) : [NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-couldnt-save-changes-http", nil), (long)http.statusCode] code:http.statusCode]);
            return;
        }
        id result = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
        completion(result, error);
    }] resume];
}

- (void)createSubscriptionWithURL:(NSString *)feedURL completion:(void (^)(NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:@"https://api.feedbin.com/v2/subscriptions.json"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"feed_url": feedURL} options:0 error:nil];
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode == 300) {
            NSArray *choices = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSMutableArray *urls = [NSMutableArray array];
            if ([choices isKindOfClass:NSArray.class]) for (id choice in choices) if ([choice isKindOfClass:NSDictionary.class] && [choice[@"feed_url"] isKindOfClass:NSString.class]) [urls addObject:choice[@"feed_url"]];
            completion([RRFeedbinService error:urls.count ? [NSString stringWithFormat:NSLocalizedString(@"reader.several-rss-feeds-found-choose-an-address-and-try-again", nil), [urls componentsJoinedByString:NSLocalizedString(@"reader.feed-address-separator", nil)]] : NSLocalizedString(@"reader.several-rss-feeds-found-enter-a-specific-feed-address", nil) code:300]);
            return;
        }
        if (http.statusCode != 201 && http.statusCode != 200 && http.statusCode != 302) {
            completion([RRFeedbinService error:http.statusCode == 404 ? NSLocalizedString(@"reader.no-rss-feed-found-at-this-address", nil) : [NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-couldnt-add-the-feed-http", nil), (long)http.statusCode] code:http.statusCode]);
            return;
        }
        id subscription = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
        if (error || ![subscription isKindOfClass:NSDictionary.class] || !subscription[@"feed_id"]) { completion(error ?: [RRFeedbinService error:NSLocalizedString(@"reader.unexpected-feedbin-subscription-response", nil) code:14]); return; }
        completion(nil);
    }] resume];
}

- (void)deleteSubscriptionID:(NSNumber *)subscriptionID completion:(void (^)(NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.feedbin.com/v2/subscriptions/%@.json", subscriptionID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"DELETE";
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        completion(http.statusCode == 204 ? nil : [RRFeedbinService error:[NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-couldnt-unsubscribe-http", nil), (long)http.statusCode] code:http.statusCode]);
    }] resume];
}

- (void)createTaggingWithFeedID:(NSNumber *)feedID name:(NSString *)name completion:(void (^)(NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:@"https://api.feedbin.com/v2/taggings.json"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"feed_id": feedID, @"name": name} options:0 error:nil];
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode != 201 && http.statusCode != 200 && http.statusCode != 302) {
            completion([RRFeedbinService error:[NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-couldnt-add-the-category-http", nil), (long)http.statusCode] code:http.statusCode]);
            return;
        }
        id body = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
        completion(error ?: ([body isKindOfClass:NSDictionary.class] && body[@"id"] ? nil : [RRFeedbinService error:NSLocalizedString(@"reader.unexpected-feedbin-category-response", nil) code:18]));
    }] resume];
}

- (void)deleteTaggingID:(NSNumber *)taggingID completion:(void (^)(NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.feedbin.com/v2/taggings/%@.json", taggingID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"DELETE";
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        completion(http.statusCode == 204 ? nil : [RRFeedbinService error:[NSString stringWithFormat:NSLocalizedString(@"reader.feedbin-couldnt-remove-the-category-http", nil), (long)http.statusCode] code:http.statusCode]);
    }] resume];
}

+ (NSDictionary *)keychainQueryForID:(NSString *)accountID
{
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: RRFeedbinKeychainService,
             (__bridge id)kSecAttrAccount: accountID};
}

+ (BOOL)removeStoredCredentialsForAccountID:(NSString *)accountID
{
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)[self keychainQueryForID:accountID]);
    return status == errSecSuccess || status == errSecItemNotFound;
}

+ (BOOL)storePassword:(NSString *)password forID:(NSString *)accountID
{
    NSMutableDictionary *query = [[self keychainQueryForID:accountID] mutableCopy];
    NSData *data = [password dataUsingEncoding:NSUTF8StringEncoding];
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)@{(__bridge id)kSecValueData: data});
    if (status == errSecItemNotFound) {
        query[(__bridge id)kSecValueData] = data;
        query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    return status == errSecSuccess;
}

+ (NSString *)passwordForID:(NSString *)accountID
{
    if (RRPW109AuditEnabled()) return [accountID isEqualToString:@"pw109-feedbin"] ? @"synthetic-audit-only" : nil;
    NSMutableDictionary *query = [[self keychainQueryForID:accountID] mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(result) encoding:NSUTF8StringEncoding];
}

+ (void)connectEmail:(NSString *)email password:(NSString *)password completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion
{
    NSString *normalized = [email stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!normalized.length || !password.length) { completion(nil, [self error:NSLocalizedString(@"reader.enter-your-feedbin-email-and-password-2", nil) code:2]); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion(nil, [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    NSError *snapshotError = nil;
    NSString *expectedAccountID = [RRAccountStore remoteAccountIDForKind:@"feedbin" name:normalized baseURL:@"https://api.feedbin.com/v2/" inContext:context error:&snapshotError];
    if (snapshotError) { completion(nil, snapshotError); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:normalized password:password];
    [service getPath:@"authentication.json" completion:^(id body, NSURL *next, NSError *error) {
        if (error) { completion(nil, error); return; }
        if ([NSManagedObjectContext MR_rootSavingContext] != context) { completion(nil, [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
        NSError *storeError = nil;
        NSString *accountID = [RRAccountStore commitRemoteAccountKind:@"feedbin" name:normalized baseURL:@"https://api.feedbin.com/v2/" expectedAccountID:expectedAccountID inContext:context defaults:NSUserDefaults.standardUserDefaults storeCredential:^BOOL(NSString *identifier) {
            return [self storePassword:password forID:identifier];
        } removeCredential:^BOOL(NSString *identifier) {
            return [self removeStoredCredentialsForAccountID:identifier];
        } error:&storeError];
        if (accountID && !expectedAccountID) [RRAccountStore initializeSyncPolicyForNewAccountID:accountID];
        completion(accountID, storeError);
    }];
}

+ (void)syncAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    @synchronized(self) {
        NSMutableArray *deferredRefreshes = RRFeedbinPendingWrites[accountID];
        if (deferredRefreshes) {
            [deferredRefreshes addObject:[completion copy]];
            return;
        }
        if (!RRFeedbinSyncingAccounts) RRFeedbinSyncingAccounts = [NSMutableSet set];
        if ([RRFeedbinSyncingAccounts containsObject:accountID]) {
            completion([self error:NSLocalizedString(@"reader.this-feedbin-account-is-already-syncing", nil) code:12]);
            return;
        }
        [RRFeedbinSyncingAccounts addObject:accountID];
    }
    [self pullArticlesForAccountID:accountID completion:completion];
}

+ (void)pullArticlesForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    [self performSyncAccountID:accountID pullArticles:YES completion:^(NSError *error) {
        if (!error) [RRAccountStore recordSuccessfulSyncForAccountID:accountID];
        @synchronized(self) { [RRFeedbinSyncingAccounts removeObject:accountID]; }
        completion(error);
    }];
}

+ (void)sendPendingActionsForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    @synchronized(self) {
        if ([RRFeedbinSyncingAccounts containsObject:accountID]) { completion(nil); return; }
        if (!RRFeedbinSyncingAccounts) RRFeedbinSyncingAccounts = [NSMutableSet set];
        if (!RRFeedbinPendingWrites) RRFeedbinPendingWrites = [NSMutableDictionary dictionary];
        [RRFeedbinSyncingAccounts addObject:accountID];
        RRFeedbinPendingWrites[accountID] = [NSMutableArray array];
    }
    [self performSyncAccountID:accountID pullArticles:NO completion:^(NSError *error) {
        NSArray<void (^)(NSError *)> *deferredRefreshes;
        @synchronized(self) {
            deferredRefreshes = [RRFeedbinPendingWrites[accountID] copy];
            [RRFeedbinPendingWrites removeObjectForKey:accountID];
            if (!deferredRefreshes.count) [RRFeedbinSyncingAccounts removeObject:accountID];
        }
        completion(error);
        if (deferredRefreshes.count) {
            [self pullArticlesForAccountID:accountID completion:^(NSError *refreshError) {
                for (void (^callback)(NSError *) in deferredRefreshes) callback(refreshError);
            }];
        }
    }];
}

+ (void)subscribeURL:(NSString *)feedURL accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSURL *url = [NSURL URLWithString:[feedURL stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (![@[@"http", @"https"] containsObject:url.scheme.lowercaseString ?: @""] || !url.host.length || url.user || url.password || url.fragment) {
        completion([self error:NSLocalizedString(@"reader.enter-a-valid-http-or-https-feed-address", nil) code:15]);
        return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    [service createSubscriptionWithURL:url.absoluteString completion:^(NSError *error) {
        if (error) { completion(error); return; }
        [self syncAccountID:accountID completion:completion];
    }];
}

+ (void (^)(NSError *))beginFeedEditForAccountID:(NSString *)accountID service:(RRFeedbinService *)service completion:(void (^)(NSError *))completion
{
    @synchronized(self) {
        if (!RRFeedbinSyncingAccounts) RRFeedbinSyncingAccounts = [NSMutableSet set];
        if ([RRFeedbinSyncingAccounts containsObject:accountID]) {
            [service.session finishTasksAndInvalidate];
            completion([self error:NSLocalizedString(@"reader.this-feedbin-account-is-already-syncing", nil) code:12]);
            return nil;
        }
        [RRFeedbinSyncingAccounts addObject:accountID];
    }
    return [^(NSError *error) {
        [service.session finishTasksAndInvalidate];
        @synchronized(self) { [RRFeedbinSyncingAccounts removeObject:accountID]; }
        completion(error);
    } copy];
}

+ (void)refreshEditedFeedID:(NSString *)feedID accountID:(NSString *)accountID service:(RRFeedbinService *)service expectedTitle:(NSString *)title addedFolder:(NSString *)added removedFolder:(NSString *)removed completion:(void (^)(NSError *))completion
{
    // Read only the portion of metadata changed by this edit.
    NSString *path = title ? @"subscriptions.json" : @"taggings.json";
    [service getPath:path completion:^(id body, NSURL *next, NSError *error) {
        if (error || next || ![body isKindOfClass:NSArray.class]) {
            completion(error ?: [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:19]); return;
        }
        NSString *remoteTitle = nil;
        NSMutableDictionary *folders = title ? nil : [NSMutableDictionary dictionary];
        NSError *invalid = [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:19];
        for (id raw in body) {
            if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"feed_id"] isKindOfClass:NSNumber.class] || [raw[@"feed_id"] longLongValue] <= 0) { completion(invalid); return; }
            if (![[raw[@"feed_id"] stringValue] isEqualToString:feedID]) continue;
            if (title) {
                if (![raw[@"title"] isKindOfClass:NSString.class] || remoteTitle) { completion(invalid); return; }
                remoteTitle = raw[@"title"];
            } else {
                if (![raw[@"name"] isKindOfClass:NSString.class] || ![raw[@"name"] length]) { completion(invalid); return; }
                NSString *name = raw[@"name"];
                folders[[NSString stringWithFormat:@"feedbin:%@:%@", accountID, name]] = name;
            }
        }
        if (title && !remoteTitle) { completion(invalid); return; }
        NSError *storeError = nil;
        if (![RRAccountStore applyRemoteFeedID:feedID accountID:accountID kind:@"feedbin" title:remoteTitle folders:folders error:&storeError]) { completion(storeError ?: invalid); return; }
        BOOL matches = (!title || [remoteTitle isEqualToString:title]) && (!added || [folders.allValues containsObject:added]) && (!removed || ![folders.allValues containsObject:removed]);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(matches ? nil : invalid);
        });
    }];
}


- (void)mutateTagWithMethod:(NSString *)method object:(NSDictionary *)body completion:(void (^)(NSError *))completion
{
    NSError *serializeError = nil;
    NSData *payload = [NSJSONSerialization dataWithJSONObject:body options:0 error:&serializeError];
    if (!payload) { completion(serializeError); return; }
    NSURL *url = [NSURL URLWithString:@"https://api.feedbin.com/v2/tags.json"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    request.HTTPBody = payload;
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *credentials = [NSString stringWithFormat:@"%@:%@", self.email, self.password];
    [request setValue:[@"Basic " stringByAppendingString:[[credentials dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { completion(error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode != 200) {
            completion([RRFeedbinService error:http.statusCode == 401 ? NSLocalizedString(@"reader.feedbin-credentials-have-expired", nil) : NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:http.statusCode]); return;
        }
        id result = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
        if (error || ![result isKindOfClass:NSArray.class]) {
            completion(error ?: [RRFeedbinService error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:19]); return;
        }
        completion(nil);
    }] resume];
}

+ (void)changeFolder:(NSString *)oldName destination:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    NSString *old = [oldName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *new = [newName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!old.length || old.length > 100 || (newName && (!new.length || new.length > 100)) || !accountID.length) {
        completion([self error:NSLocalizedString(@"reader.enter-a-folder-name", nil) code:19]); return;
    }
    if (newName && [old isEqualToString:new]) { completion(nil); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    void (^finish)(NSError *) = [self beginFeedEditForAccountID:accountID service:service completion:^(NSError *error) {
        if (error) { completion(error); return; }
        // The authenticated write is complete. Read remote state before showing success.
        [self syncAccountID:accountID completion:completion];
    }];
    if (!finish) return;
    NSDictionary *body = newName ? @{ @"old_name":old, @"new_name":new } : @{ @"name":old };
    [service mutateTagWithMethod:newName ? @"POST" : @"DELETE" object:body completion:finish];
}

+ (void)renameFolder:(NSString *)oldName to:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    [self changeFolder:oldName destination:newName accountID:accountID completion:completion];
}

+ (void)deleteFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    [self changeFolder:name destination:nil accountID:accountID completion:completion];
}

+ (void)renameFeedID:(NSString *)feedID title:(NSString *)title accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    if (!title.length) { completion([self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:19]); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    void (^finish)(NSError *) = [self beginFeedEditForAccountID:accountID service:service completion:completion];
    if (!finish) return;
    [service getPath:@"subscriptions.json" completion:^(id body, NSURL *next, NSError *error) {
        if (error || next || ![body isKindOfClass:NSArray.class]) { finish(error ?: [self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5]); return; }
        NSNumber *subscriptionID = nil;
        for (id raw in body) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            id remoteFeedID = raw[@"feed_id"];
            if ([[remoteFeedID description] isEqualToString:feedID] && [raw[@"id"] respondsToSelector:@selector(longLongValue)]) {
                NSString *candidate = [raw[@"id"] description];
                NSScanner *scanner = [NSScanner scannerWithString:candidate];
                long long numericID = 0;
                if ([scanner scanLongLong:&numericID] && scanner.isAtEnd && numericID > 0) subscriptionID = @(numericID);
                break;
            }
        }
        if (!subscriptionID) { finish([self error:NSLocalizedString(@"reader.feedbin-couldnt-find-this-feed-sync-and-try-again", nil) code:16]); return; }
        NSString *path = [NSString stringWithFormat:@"subscriptions/%@/update.json", subscriptionID];
        [service postPath:path object:@{@"title":title} completion:^(id response, NSError *writeError) {
            if (writeError) { finish(writeError); return; }
            [self refreshEditedFeedID:feedID accountID:accountID service:service expectedTitle:title addedFolder:nil removedFolder:nil completion:finish];
        }];
    }];
}

+ (void)unsubscribeFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    [service getPath:@"subscriptions.json" completion:^(id body, NSURL *next, NSError *error) {
        if (error) { completion(error); return; }
        if (![body isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5]); return; }
        NSNumber *subscriptionID = nil;
        for (id raw in body) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            id remoteFeedID = raw[@"feed_id"];
            if ([[remoteFeedID description] isEqualToString:feedID] && [raw[@"id"] respondsToSelector:@selector(longLongValue)]) {
                NSString *candidate = [raw[@"id"] description];
                NSScanner *scanner = [NSScanner scannerWithString:candidate];
                long long numericID = 0;
                if ([scanner scanLongLong:&numericID] && scanner.isAtEnd && numericID > 0) subscriptionID = @(numericID);
                break;
            }
        }
        if (!subscriptionID) { completion([self error:NSLocalizedString(@"reader.feedbin-couldnt-find-this-feed-sync-and-try-again", nil) code:16]); return; }
        [service deleteSubscriptionID:subscriptionID completion:^(NSError *deleteError) {
            if (deleteError) { completion(deleteError); return; }
            [self syncAccountID:accountID completion:completion];
        }];
    }];
}

+ (void)addFolder:(NSString *)name toFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSString *folder = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner *scanner = [NSScanner scannerWithString:feedID ?: @""];
    long long numericFeedID = 0;
    if (!folder.length || folder.length > 100 || ![scanner scanLongLong:&numericFeedID] || !scanner.isAtEnd || numericFeedID <= 0) {
        completion([self error:NSLocalizedString(@"reader.enter-a-valid-category-name-and-feed", nil) code:19]); return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    void (^finish)(NSError *) = [self beginFeedEditForAccountID:accountID service:service completion:completion];
    if (!finish) return;
    [service createTaggingWithFeedID:@(numericFeedID) name:folder completion:^(NSError *error) {
        if (error) { finish(error); return; }
        [self refreshEditedFeedID:feedID accountID:accountID service:service expectedTitle:nil addedFolder:folder removedFolder:nil completion:finish];
    }];
}

+ (void)removeFolder:(NSString *)name fromFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    if (!name.length || !feedID.length) { completion([self error:NSLocalizedString(@"reader.invalid-category-or-feed", nil) code:21]); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        email = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"displayName"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    void (^finish)(NSError *) = [self beginFeedEditForAccountID:accountID service:service completion:completion];
    if (!finish) return;
    [service getPath:@"taggings.json" completion:^(id body, NSURL *next, NSError *error) {
        if (error) { finish(error); return; }
        if (next || ![body isKindOfClass:NSArray.class]) { finish([self error:NSLocalizedString(@"reader.invalid-feedbin-category-data", nil) code:17]); return; }
        NSNumber *taggingID = nil;
        for (id raw in body) {
            if (![raw isKindOfClass:NSDictionary.class] || ![[raw[@"feed_id"] description] isEqualToString:feedID] || ![raw[@"name"] isKindOfClass:NSString.class] || ![raw[@"name"] isEqualToString:name]) continue;
            NSString *candidate = [raw[@"id"] description];
            NSScanner *scanner = [NSScanner scannerWithString:candidate ?: @""];
            long long numericID = 0;
            if ([scanner scanLongLong:&numericID] && scanner.isAtEnd && numericID > 0) taggingID = @(numericID);
            break;
        }
        if (!taggingID) { finish([self error:NSLocalizedString(@"reader.feedbin-couldnt-find-this-category-sync-and-try-again", nil) code:22]); return; }
        [service deleteTaggingID:taggingID completion:^(NSError *deleteError) {
            if (deleteError) { finish(deleteError); return; }
            [self refreshEditedFeedID:feedID accountID:accountID service:service expectedTitle:nil addedFolder:nil removedFolder:name completion:finish];
        }];
    }];
}

+ (void)performSyncAccountID:(NSString *)accountID pullArticles:(BOOL)pullArticles completion:(void (^)(NSError * _Nullable))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    __block NSString *email = nil;
    __block NSDate *cursor = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        NSManagedObject *account = [[context executeFetchRequest:request error:nil] firstObject];
        email = [account valueForKey:@"displayName"];
        cursor = [account valueForKey:@"lastSyncAt"];
    }];
    NSString *password = [self passwordForID:accountID];
    if (!email.length || !password.length) { completion([self error:NSLocalizedString(@"reader.feedbin-credentials-are-unavailable-sign-in-again", nil) code:4]); return; }
    RRFeedbinService *service = [[self alloc] initWithEmail:email password:password];
    if (!pullArticles) {
        [self flushPendingForAccountID:accountID service:service completion:^(NSError *error) {
            [service.session finishTasksAndInvalidate];
            completion(error);
        }];
        return;
    }
    [self flushPendingForAccountID:accountID service:service completion:^(NSError *flushError) {
        if (flushError) { completion(flushError); return; }
        [service getPath:@"subscriptions.json" completion:^(id subscriptions, NSURL *next, NSError *error) {
            if (error) { completion(error); return; }
            if (next || ![subscriptions isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5]); return; }
            [service getPath:@"taggings.json" completion:^(id taggings, NSURL *nextTag, NSError *tagError) {
                if (tagError) { completion(tagError); return; }
                if (nextTag || ![taggings isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-category-data", nil) code:17]); return; }
                NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *tagsByFeed = [NSMutableDictionary dictionary];
                for (id raw in taggings) {
                    if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"feed_id"] isKindOfClass:NSNumber.class] || [raw[@"feed_id"] longLongValue] <= 0) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-category-data", nil) code:17]); return; }
                    NSString *feedID = [raw[@"feed_id"] respondsToSelector:@selector(stringValue)] ? [raw[@"feed_id"] stringValue] : nil;
                    NSString *name = [raw[@"name"] isKindOfClass:NSString.class] ? raw[@"name"] : nil;
                    if (!feedID.length || !name.length) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-category-data", nil) code:17]); return; }
                    if (!tagsByFeed[feedID]) tagsByFeed[feedID] = [NSMutableArray array];
                    [tagsByFeed[feedID] addObject:name];
                }
                NSMutableArray *taggedSubscriptions = [NSMutableArray arrayWithCapacity:[subscriptions count]];
                for (id raw in subscriptions) {
                    if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"feed_id"] isKindOfClass:NSNumber.class] || [raw[@"feed_id"] longLongValue] <= 0 || ![raw[@"feed_url"] isKindOfClass:NSString.class] || ![raw[@"feed_url"] length]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5]); return; }
                    NSMutableDictionary *subscription = [raw mutableCopy];
                    NSString *feedID = [subscription[@"feed_id"] respondsToSelector:@selector(stringValue)] ? [subscription[@"feed_id"] stringValue] : nil;
                    subscription[@"rr_tags"] = tagsByFeed[feedID] ?: @[];
                    [taggedSubscriptions addObject:subscription];
                }
            [service getPath:@"unread_entries.json" completion:^(id unread, NSURL *next2, NSError *error2) {
                if (error2) { completion(error2); return; }
                if (next2 || ![unread isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-unread-data", nil) code:5]); return; }
                for (id identifier in unread) if (![identifier isKindOfClass:NSNumber.class] || [identifier longLongValue] <= 0) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-unread-data", nil) code:5]); return; }
                [service getPath:@"starred_entries.json" completion:^(id starred, NSURL *next3, NSError *error3) {
                    if (error3) { completion(error3); return; }
                    if (next3 || ![starred isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-starred-data", nil) code:5]); return; }
                    for (id identifier in starred) if (![identifier isKindOfClass:NSNumber.class] || [identifier longLongValue] <= 0) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-starred-data", nil) code:5]); return; }
                    [self fetchEntriesWithService:service accountID:accountID subscriptions:taggedSubscriptions unread:[NSSet setWithArray:unread] starred:[NSSet setWithArray:starred] cursor:cursor nextURL:nil newest:nil page:0 seen:[NSMutableSet set] completion:completion];
                }];
            }];
            }];
        }];
    }];
}

+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFeedbinService *)service completion:(void (^)(NSError * _Nullable))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
    [self flushPendingForAccountID:accountID service:service inContext:context completion:completion];
}

+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFeedbinService *)service inContext:(NSManagedObjectContext *)context completion:(void (^)(NSError * _Nullable))completion
{
    __block NSArray<NSDictionary *> *batch = nil;
    __block NSError *fetchError = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES]];
        request.fetchLimit = 500;
        NSArray<NSManagedObject *> *objects = [context executeFetchRequest:request error:&fetchError];
        if (fetchError || !objects.count) return;
        NSString *kind = [objects.firstObject valueForKey:@"kind"];
        BOOL desired = [[objects.firstObject valueForKey:@"desiredValue"] boolValue];
        NSMutableArray *items = [NSMutableArray array];
        for (NSManagedObject *object in objects) {
            if (![[object valueForKey:@"kind"] isEqualToString:kind] || [[object valueForKey:@"desiredValue"] boolValue] != desired) continue;
            NSString *remoteID = [object valueForKey:@"articleRemoteID"];
            NSScanner *scanner = [NSScanner scannerWithString:remoteID ?: @""];
            long long numericID = 0;
            if (![scanner scanLongLong:&numericID] || !scanner.isAtEnd || numericID <= 0) continue;
            [items addObject:@{@"uuid": [object valueForKey:@"uuid"], @"remoteID": remoteID, @"numericID": @(numericID), @"kind": kind, @"desired": @(desired)}];
        }
        batch = items.copy;
    }];
    if (fetchError) { completion(fetchError); return; }
    if (!batch) { completion(nil); return; }
    if (!batch.count) { completion([self error:NSLocalizedString(@"reader.invalid-id-for-an-article-waiting-to-sync", nil) code:11]); return; }
    NSString *kind = batch.firstObject[@"kind"];
    BOOL desired = [batch.firstObject[@"desired"] boolValue];
    BOOL isRead = [kind isEqualToString:@"readed"];
    NSString *path = isRead ? (desired ? @"unread_entries/delete.json" : @"unread_entries.json") : (desired ? @"starred_entries.json" : @"starred_entries/delete.json");
    NSString *bodyKey = isRead ? @"unread_entries" : @"starred_entries";
    NSArray *ids = [batch valueForKey:@"numericID"];
    [service postPath:path object:@{bodyKey: ids} completion:^(id response, NSError *error) {
        if (error) { completion(error); return; }
        if (![response isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.unexpected-feedbin-response-when-saving-changes", nil) code:9]); return; }
        // Validate the entire acknowledgement before removing any durable action.
        // NSNumber booleans compare equal to numeric IDs (e.g. true == 1).
        for (id identifier in response) {
            if (![self validEntryID:identifier]) { completion([self error:NSLocalizedString(@"reader.unexpected-feedbin-response-when-saving-changes", nil) code:9]); return; }
        }
        NSSet *accepted = [NSSet setWithArray:response];
        __block NSError *saveError = nil;
        [context performBlockAndWait:^{
            if (context.hasChanges && ![context save:&saveError]) return;
            for (NSDictionary *item in batch) {
                if (![accepted containsObject:item[@"numericID"]]) continue;
                NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
                request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@ AND uuid == %@", accountID, item[@"uuid"]];
                NSManagedObject *action = [[context executeFetchRequest:request error:&saveError] firstObject];
                if (saveError) { [context rollback]; return; }
                if (action && [[action valueForKey:@"desiredValue"] boolValue] == [item[@"desired"] boolValue]) [context deleteObject:action];
            }
            if (context.hasChanges && ![context save:&saveError]) [context rollback];
        }];
        if (saveError) { completion(saveError); return; }
        if (![[NSSet setWithArray:ids] isSubsetOfSet:accepted]) { completion([self error:NSLocalizedString(@"reader.feedbin-didnt-accept-some-article-changes-try-again", nil) code:10]); return; }
        [self flushPendingForAccountID:accountID service:service inContext:context completion:completion];
    }];
}

+ (NSDate *)dateFromString:(NSString *)string
{
    if (![string isKindOfClass:NSString.class]) return nil;
    NSISO8601DateFormatter *formatter = [[NSISO8601DateFormatter alloc] init];
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *date = [formatter dateFromString:string];
    if (!date) {
        formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime;
        date = [formatter dateFromString:string];
    }
    return date;
}

// JSON booleans and fractional numbers must not be accepted as remote IDs.
+ (BOOL)validEntryID:(id)value
{
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return NO;
    long long integer = [value longLongValue];
    return integer > 0 && [value isEqualToNumber:@(integer)];
}

// Validate the whole page before any subscription, article or cursor mutation.
+ (NSDate *)validatedEntryDate:(id)entry
{
    if (![entry isKindOfClass:NSDictionary.class] || ![self validEntryID:entry[@"id"]] || ![self validEntryID:entry[@"feed_id"]]) return nil;
    return [self dateFromString:entry[@"created_at"]];
}

+ (void)fetchEntriesWithService:(RRFeedbinService *)service accountID:(NSString *)accountID subscriptions:(NSArray *)subscriptions unread:(NSSet *)unread starred:(NSSet *)starred cursor:(NSDate *)cursor nextURL:(NSURL *)nextURL newest:(NSDate *)newest page:(NSUInteger)page seen:(NSMutableSet<NSString *> *)seen completion:(void (^)(NSError * _Nullable))completion
{
    if (page >= 1000) { completion([self error:NSLocalizedString(@"reader.feedbin-returned-too-many-pages-try-again-later", nil) code:13]); return; }
    NSURL *url = nextURL;
    if (!url) {
        NSString *path = @"entries.json?per_page=100";
        if (cursor) {
            NSISO8601DateFormatter *formatter = [[NSISO8601DateFormatter alloc] init];
            formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
            NSString *since = [formatter stringFromDate:[cursor dateByAddingTimeInterval:-1]];
            path = [path stringByAppendingFormat:@"&since=%@", [since stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
        }
        url = [NSURL URLWithString:[@"https://api.feedbin.com/v2/" stringByAppendingString:path]];
    }
    if (!RRSyncAdmitPageKey(seen, url.absoluteString)) { completion([self error:NSLocalizedString(@"reader.feedbin-returned-a-duplicate-page-url", nil) code:6]); return; }
    [service getURL:url completion:^(id entries, NSURL *following, NSError *error) {
        if (error) { completion(error); return; }
        if (following && [seen containsObject:following.absoluteString]) { completion([self error:NSLocalizedString(@"reader.feedbin-returned-a-duplicate-page-url", nil) code:6]); return; }
        if (![entries isKindOfClass:NSArray.class]) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-article-data", nil) code:5]); return; }
        NSDate *latest = newest ?: cursor;
        for (id entry in entries) {
            NSDate *created = [self validatedEntryDate:entry];
            if (!created) { completion([self error:NSLocalizedString(@"reader.invalid-feedbin-article-data", nil) code:5]); return; }
            if (created && (!latest || [created compare:latest] == NSOrderedDescending)) latest = created;
        }
        NSError *saveError = [self importSubscriptions:(page == 0 || !following) ? subscriptions : nil entries:entries unread:unread starred:starred accountID:accountID finalCursor:following ? nil : latest inContext:[NSManagedObjectContext MR_rootSavingContext] pruneMissing:!following];
        if (saveError) { completion(saveError); return; }
        if (following) {
            [self fetchEntriesWithService:service accountID:accountID subscriptions:subscriptions unread:unread starred:starred cursor:cursor nextURL:following newest:latest page:page + 1 seen:seen completion:completion];
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                completion(nil);
            });
        }
    }];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor
{
    return [self importSubscriptions:subscriptions entries:entries unread:unread starred:starred accountID:accountID finalCursor:cursor inContext:[NSManagedObjectContext MR_rootSavingContext]];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context
{
    return [self importSubscriptions:subscriptions entries:entries unread:unread starred:starred accountID:accountID finalCursor:cursor inContext:context pruneMissing:YES];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions entries:(NSArray *)entries unread:(NSSet *)unread starred:(NSSet *)starred accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing
{
    if (!context) return [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7];
    NSMutableSet *subscriptionIDs = [NSMutableSet set];
    for (id sub in subscriptions) {
        if (![sub isKindOfClass:NSDictionary.class] || ![sub[@"feed_id"] isKindOfClass:NSNumber.class] || [sub[@"feed_id"] longLongValue] <= 0 || ![sub[@"feed_url"] isKindOfClass:NSString.class] || ![sub[@"feed_url"] length]) return [self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5];
        if (!RRSyncAdmitPageKey(subscriptionIDs, [sub[@"feed_id"] stringValue])) return [self error:NSLocalizedString(@"reader.invalid-feedbin-subscription-data", nil) code:5];
    }
    for (id entry in entries) {
        if (![self validatedEntryDate:entry]) return [self error:NSLocalizedString(@"reader.invalid-feedbin-article-data", nil) code:5];
    }
    __block NSError *error = nil;
    [context performBlockAndWait:^{
        if (context.hasChanges && ![context save:&error]) return;
        @try {
        NSFetchRequest *accountRequest = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        accountRequest.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"feedbin"];
        NSManagedObject *account = [[context executeFetchRequest:accountRequest error:&error] firstObject];
        if (error) return;
        if (!account) { error = [self error:NSLocalizedString(@"reader.feedbin-account-not-found", nil) code:8]; return; }
        NSFetchRequest *feedRequest = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
        feedRequest.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
        NSArray *existingFeeds = [context executeFetchRequest:feedRequest error:&error];
        if (error) return;
        NSMutableDictionary *feedsByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *feed in existingFeeds) {
            NSString *remoteID = [feed valueForKey:@"remoteID"];
            if (remoteID) feedsByID[remoteID] = feed;
        }
        NSFetchRequest *hubRequest = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
        hubRequest.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
        NSArray *existingHubs = [context executeFetchRequest:hubRequest error:&error];
        if (error) return;
        NSMutableDictionary *hubsByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *hub in existingHubs) if ([hub valueForKey:@"uuid"]) hubsByID[[hub valueForKey:@"uuid"]] = hub;
        for (id raw in subscriptions) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *subscription = raw;
            id identifier = subscription[@"feed_id"];
            NSString *remoteID = [identifier respondsToSelector:@selector(stringValue)] ? [identifier stringValue] : nil;
            NSString *feedURL = [subscription[@"feed_url"] isKindOfClass:NSString.class] ? subscription[@"feed_url"] : nil;
            if (!remoteID.length || !feedURL.length) continue;
            NSManagedObject *feed = feedsByID[remoteID];
            if (!feed) {
                feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
                [feed setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
                [feed setValue:remoteID forKey:@"remoteID"];
                [feed setValue:account forKey:@"account"];
                feedsByID[remoteID] = feed;
            }
            [feed setValue:[NSURL URLWithString:feedURL] forKey:@"url"];
            if ([subscription[@"title"] isKindOfClass:NSString.class]) [feed setValue:subscription[@"title"] forKey:@"title"];
            if ([subscription[@"site_url"] isKindOfClass:NSString.class]) [feed setValue:subscription[@"site_url"] forKey:@"link"];
            NSMutableSet *feedHubs = [NSMutableSet set];
            NSArray *tags = [subscription[@"rr_tags"] isKindOfClass:NSArray.class] ? subscription[@"rr_tags"] : @[];
            for (id rawTag in tags) {
                if (![rawTag isKindOfClass:NSString.class] || ![rawTag length]) continue;
                NSString *hubID = [NSString stringWithFormat:@"feedbin:%@:%@", accountID, rawTag];
                NSManagedObject *hub = hubsByID[hubID];
                if (!hub) {
                    hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
                    [hub setValue:hubID forKey:@"uuid"];
                    [hub setValue:account forKey:@"account"];
                    hubsByID[hubID] = hub;
                }
                [hub setValue:rawTag forKey:@"title"];
                [feedHubs addObject:hub];
            }
            [feed setValue:feedHubs forKey:@"hub"];
        }
        if (subscriptions && pruneMissing) {
            NSMutableSet *keptIDs = [NSMutableSet set];
            for (id raw in subscriptions) if ([raw isKindOfClass:NSDictionary.class] && [raw[@"feed_id"] respondsToSelector:@selector(stringValue)]) [keptIDs addObject:[raw[@"feed_id"] stringValue]];
            if (![RRAccountStore removeMissingFeedsForAccount:account keptRemoteIDs:keptIDs error:&error]) return;
            for (NSManagedObject *hub in hubsByID.allValues) {
                if (![[hub valueForKey:@"uuid"] hasPrefix:[NSString stringWithFormat:@"feedbin:%@:", accountID]]) continue;
                NSSet *activeFeeds = [[hub valueForKey:@"infos"] filteredSetUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSManagedObject *feed, NSDictionary *bindings) { return !feed.isDeleted; }]];
                if (activeFeeds.count == 0) [context deleteObject:hub];
            }
        }
        NSMutableArray *ids = [NSMutableArray array];
        for (id raw in entries) if ([raw isKindOfClass:NSDictionary.class] && [raw[@"id"] respondsToSelector:@selector(stringValue)]) [ids addObject:[raw[@"id"] stringValue]];
        NSFetchRequest *articleRequest = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        articleRequest.predicate = [NSPredicate predicateWithFormat:@"(feed.account == %@ OR (feed == nil AND retainedAccountID == %@)) AND remoteID IN %@", account, accountID, ids];
        NSArray *existingArticles = ids.count ? [context executeFetchRequest:articleRequest error:&error] : @[];
        if (error) return;
        NSFetchRequest *pendingRequest = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        pendingRequest.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        NSArray *pendingActions = [context executeFetchRequest:pendingRequest error:&error];
        if (error) return;
        NSMutableSet *pendingKeys = [NSMutableSet set];
        for (NSManagedObject *action in pendingActions) {
            [pendingKeys addObject:[NSString stringWithFormat:@"%@:%@", [action valueForKey:@"articleRemoteID"], [action valueForKey:@"kind"]]];
        }
        NSMutableDictionary *articlesByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *article in existingArticles) articlesByID[[article valueForKey:@"remoteID"]] = article;
        for (id raw in entries) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *entry = raw;
            NSString *remoteID = [entry[@"id"] respondsToSelector:@selector(stringValue)] ? [entry[@"id"] stringValue] : nil;
            NSString *feedID = [entry[@"feed_id"] respondsToSelector:@selector(stringValue)] ? [entry[@"feed_id"] stringValue] : nil;
            NSManagedObject *feed = feedsByID[feedID];
            if (!remoteID.length || !feed || feed.isDeleted) continue;
            NSManagedObject *article = articlesByID[remoteID];
            if (!article) {
                article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
                [article setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
                [article setValue:remoteID forKey:@"remoteID"];
                [article setValue:feed forKey:@"feed"];
                articlesByID[remoteID] = article;
            } else if (![article valueForKey:@"feed"]) {
                [article setValue:feed forKey:@"feed"];
                [article setValue:nil forKey:@"retainedAccountID"];
                [article setValue:nil forKey:@"retainedFeedTitle"];
            }
            for (NSString *key in @[@"title", @"author", @"summary", @"content"]) {
                if ([entry[key] isKindOfClass:NSString.class]) [article setValue:entry[key] forKey:key];
            }
            if ([entry[@"url"] isKindOfClass:NSString.class]) [article setValue:entry[@"url"] forKey:@"link"];
            [article setValue:remoteID forKey:@"identifier"];
            [article setValue:[self dateFromString:entry[@"published"]] forKey:@"date"];
            [article setValue:[self dateFromString:entry[@"created_at"]] forKey:@"remoteUpdatedAt"];
            if (![pendingKeys containsObject:[remoteID stringByAppendingString:@":readed"]]) {
                [article setValue:@(![unread containsObject:entry[@"id"]]) forKey:@"readed"];
            }
            if (![pendingKeys containsObject:[remoteID stringByAppendingString:@":liked"]]) {
                [article setValue:@([starred containsObject:entry[@"id"]]) forKey:@"liked"];
            }
        }
        if (cursor) {
            NSFetchRequest *allArticles = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
            allArticles.predicate = [NSPredicate predicateWithFormat:@"feed.account == %@ AND remoteID != nil", account];
            for (NSManagedObject *article in [context executeFetchRequest:allArticles error:&error]) {
                if (error) return;
                NSString *remoteID = [article valueForKey:@"remoteID"];
                NSNumber *numericID = @([remoteID longLongValue]);
                if (![pendingKeys containsObject:[remoteID stringByAppendingString:@":readed"]]) [article setValue:@(![unread containsObject:numericID]) forKey:@"readed"];
                if (![pendingKeys containsObject:[remoteID stringByAppendingString:@":liked"]]) [article setValue:@([starred containsObject:numericID]) forKey:@"liked"];
            }
            if (error) return;
            [account setValue:cursor forKey:@"lastSyncAt"];
        }
        if (context.hasChanges) [context save:&error];
        } @finally {
            if (error) [context rollback];
        }
    }];
    return error;
}

@end
