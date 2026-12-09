#import "RRFreshRSSService.h"
#import "../Custom/RRPW109SimulatorAudit.h"
#import "RRSyncPageGuard.h"
#import "../Custom/RRInternalDiagnostics.h"
#import "../CoreData/RRAccountStore.h"
@import CoreData;
@import MagicalRecord;
@import Security;

static NSString *const RRFreshRSSKeychainService = @"com.xyhux.pageswell.freshrss";
NSString *const RRFreshRSSServiceErrorDomain = @"RRFreshRSSService";
static NSUInteger const RRFreshRSSWriteBatchSize = 100;
static NSMutableSet<NSString *> *RRFreshRSSSyncingAccounts;
typedef void (^RRFreshRSSPullCompletion)(NSUInteger, NSError * _Nullable);
static NSMutableDictionary<NSString *, NSMutableArray<RRFreshRSSPullCompletion> *> *RRFreshRSSPendingWrites;
static NSMutableDictionary<NSString *, RRFreshRSSPullControl *> *RRFreshRSSDeferredControls;

// R10 experiment: avoid registering unchanged persisted values as updates.
static void RRFreshRSSSetIfChanged(NSManagedObject *object, NSString *key, id value)
{
    id current = [object valueForKey:key];
    if (object.isInserted || !(current == value || [current isEqual:value])) {
        [object setValue:value forKey:key];
    }
}

static NSError *RRFreshRSSCancelledError(void)
{
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
}

@interface RRFreshRSSPullControl ()
@property (nonatomic) BOOL cancelled;
@property (nonatomic, strong) NSURLSession *readingSession;
- (BOOL)beginReadingSession:(NSURLSession *)session;
- (void)finishSession:(NSURLSession *)session;
@end

@implementation RRFreshRSSPullControl
- (BOOL)beginReadingSession:(NSURLSession *)session
{
    @synchronized(self) {
        if (self.cancelled) return NO;
        self.readingSession = session;
        return YES;
    }
}
- (void)cancel
{
    @synchronized(self) {
        if (self.cancelled) return;
        self.cancelled = YES;
        BOOL reading = self.readingSession != nil;
        [self.readingSession invalidateAndCancel];
        PWDiagnosticsRecord(@"freshrss_pull", @"cancel_requested", @{ @"reading_session": @(reading) });
    }
}
- (void)finishSession:(NSURLSession *)session
{
    @synchronized(self) {
        BOOL invalidated = self.cancelled && self.readingSession == session;
        self.readingSession = nil;
        if (!invalidated) [session finishTasksAndInvalidate];
    }
}
@end

@interface RRFreshRSSService () <NSURLSessionTaskDelegate>
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames;
@property (nonatomic, strong) NSURL *baseURL;
@property (nonatomic, copy) NSString *auth;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic) NSUInteger savedArticleCount;
@property (nonatomic) NSUInteger remoteArticleCount;
@property (nonatomic) NSUInteger existingArticleCount;
@property (nonatomic) NSUInteger reattachedArticleCount;
@property (nonatomic) NSUInteger skippedArticleCount;
@property (nonatomic) NSUInteger pullPageCount;
@property (nonatomic) NSUInteger pullSequence;
@property (nonatomic, strong) RRFreshRSSPullControl *pullControl;
+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames metrics:(NSDictionary<NSString *, NSNumber *> **)metrics;
@end

@implementation RRFreshRSSService

+ (NSError *)error:(NSString *)message code:(NSInteger)code
{
    return [NSError errorWithDomain:RRFreshRSSServiceErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

+ (NSURL *)validatedURL:(NSString *)value
{
    NSURLComponents *components = [NSURLComponents componentsWithString:[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (![components.scheme.lowercaseString isEqualToString:@"https"] || !components.host.length || components.user || components.password || components.fragment || components.query || (components.port && (components.port.integerValue < 1 || components.port.integerValue > 65535))) return nil;
    NSString *path = components.path ?: @"";
    if ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    if (![path hasSuffix:@"/api/greader.php"] || [path containsString:@"/../"] || [path containsString:@"/./"]) return nil;
    components.path = path;
    return components.URL;
}

- (instancetype)initWithURL:(NSURL *)url auth:(NSString *)auth
{
    self = [super init];
    if (self) {
        _baseURL = url;
        _auth = auth.copy;
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.timeoutIntervalForRequest = 12;
        configuration.timeoutIntervalForResource = 20;
        configuration.HTTPShouldSetCookies = NO;
        RRPW109AuditConfigureSession(configuration);
        _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:nil];
    }
    return self;
}

- (BOOL)allowedURL:(NSURL *)url
{
    return [url.scheme.lowercaseString isEqualToString:@"https"] &&
        [url.host.lowercaseString isEqualToString:self.baseURL.host.lowercaseString] &&
        ((!url.port && !self.baseURL.port) || [url.port isEqual:self.baseURL.port]) &&
        !url.user && !url.password &&
        ([url.path isEqualToString:self.baseURL.path] || [url.path hasPrefix:[self.baseURL.path stringByAppendingString:@"/"]]);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler
{
    if (![self allowedURL:request.URL]) { completionHandler(nil); return; }
    NSMutableURLRequest *redirect = request.mutableCopy;
    if (self.auth.length) [redirect setValue:[@"GoogleLogin auth=" stringByAppendingString:self.auth] forHTTPHeaderField:@"Authorization"];
    completionHandler(redirect);
}

- (void)requestPath:(NSString *)path form:(NSDictionary<NSString *, id> *)form completion:(void (^)(id _Nullable body, NSError * _Nullable error))completion
{
    [self requestPath:path form:form retryConnectionLoss:!form completion:completion];
}

- (void)requestPath:(NSString *)path form:(NSDictionary<NSString *, id> *)form retryConnectionLoss:(BOOL)retry completion:(void (^)(id body, NSError *error))completion
{
    NSURL *url = [NSURL URLWithString:[self.baseURL.absoluteString stringByAppendingFormat:@"/%@", path]];
    if (![self allowedURL:url]) { completion(nil, [RRFreshRSSService error:NSLocalizedString(@"reader.unsafe-freshrss-address", nil) code:1]); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (self.auth.length) [request setValue:[@"GoogleLogin auth=" stringByAppendingString:self.auth] forHTTPHeaderField:@"Authorization"];
    if (form) {
        request.HTTPMethod = @"POST";
        NSMutableArray *parts = [NSMutableArray array];
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
        for (NSString *key in form) {
            NSString *encodedKey = [key stringByAddingPercentEncodingWithAllowedCharacters:allowed];
            id value = form[key];
            NSArray<NSString *> *values = [value isKindOfClass:NSArray.class] ? value : @[value];
            for (NSString *entry in values) {
                NSString *encodedValue = [entry stringByAddingPercentEncodingWithAllowedCharacters:allowed];
                [parts addObject:[NSString stringWithFormat:@"%@=%@", encodedKey, encodedValue]];
            }
        }
        request.HTTPBody = [[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
        [request setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    }
    // This control is attached only after pending writes have finished. Creation and
    // invalidation share the same lock, so a cancelled session cannot spawn another read.
    @synchronized(self.pullControl ?: self) {
        if (self.pullControl.cancelled) { completion(nil, RRFreshRSSCancelledError()); return; }
        NSTimeInterval requestStarted = NSProcessInfo.processInfo.systemUptime;
        [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        PWDiagnosticsRecord(@"freshrss_http", @"request_end", @{
            @"stage": @(RRPW109FreshStage(path)), @"elapsed_ms": @((NSInteger)((NSProcessInfo.processInfo.systemUptime-requestStarted)*1000)),
            @"http": @([response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0), @"bytes": @(data.length), @"error_code": @(error.code)
        });
        BOOL cancelled = NO;
        @synchronized(self.pullControl ?: self) { cancelled = self.pullControl.cancelled; }
        if (cancelled) { completion(nil, RRFreshRSSCancelledError()); return; }
        if (retry && [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorNetworkConnectionLost) {
            [self requestPath:path form:form retryConnectionLoss:NO completion:completion];
            return;
        }
        if (error) { completion(nil, error); return; }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode != 200) {
            completion(nil, [RRFreshRSSService error:http.statusCode == 401 || http.statusCode == 403 ? NSLocalizedString(@"reader.freshrss-credentials-are-invalid-reconnect-the-account", nil) : [NSString stringWithFormat:NSLocalizedString(@"reader.freshrss-returned-http", nil), (long)http.statusCode] code:http.statusCode]);
            return;
        }
        if ([path hasPrefix:@"reader/api/0/stream/"] || [path hasPrefix:@"reader/api/0/subscription/list?"] || [path hasPrefix:@"reader/api/0/tag/list?"]) {
            id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
            completion(object, error);
        } else {
            completion([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], nil);
        }
    }] resume];
    }
}

+ (NSDictionary *)keychainQuery:(NSString *)accountID
{
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: RRFreshRSSKeychainService,
             (__bridge id)kSecAttrAccount: accountID};
}

+ (BOOL)removeStoredCredentialsForAccountID:(NSString *)accountID
{
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)[self keychainQuery:accountID]);
    return status == errSecSuccess || status == errSecItemNotFound;
}

+ (BOOL)storeAuth:(NSString *)auth accountID:(NSString *)accountID
{
    NSMutableDictionary *query = [[self keychainQuery:accountID] mutableCopy];
    NSData *data = [auth dataUsingEncoding:NSUTF8StringEncoding];
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)@{(__bridge id)kSecValueData: data});
    if (status == errSecItemNotFound) {
        query[(__bridge id)kSecValueData] = data;
        query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    return status == errSecSuccess;
}

+ (NSString *)authForAccountID:(NSString *)accountID
{
    if (RRPW109AuditEnabled()) return [accountID isEqualToString:@"pw109-freshrss"] ? @"synthetic-audit-only" : nil;
    NSMutableDictionary *query = [[self keychainQuery:accountID] mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(result) encoding:NSUTF8StringEncoding];
}

+ (void)connectURL:(NSString *)url username:(NSString *)username password:(NSString *)password completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion
{
    NSURL *baseURL = [self validatedURL:url];
    NSString *name = [username stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!baseURL || !name.length || !password.length) { completion(nil, [self error:NSLocalizedString(@"reader.enter-your-https-freshrss-api-address-username-and-api-password", nil) code:2]); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion(nil, [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    NSError *snapshotError = nil;
    NSString *expectedAccountID = [RRAccountStore remoteAccountIDForKind:@"freshrss" name:name baseURL:baseURL.absoluteString inContext:context error:&snapshotError];
    if (snapshotError) { completion(nil, snapshotError); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:@""];
    [service requestPath:@"accounts/ClientLogin" form:@{@"Email": name, @"Passwd": password} completion:^(id body, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSString *auth = nil;
        for (NSString *line in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if ([line hasPrefix:@"Auth="]) { auth = [line substringFromIndex:5]; break; }
        }
        if (!auth.length || [auth containsString:@"\n"] || [auth containsString:@"\r"]) { completion(nil, [self error:NSLocalizedString(@"reader.unexpected-freshrss-sign-in-response", nil) code:3]); return; }
        if ([NSManagedObjectContext MR_rootSavingContext] != context) { completion(nil, [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:7]); return; }
        NSError *storeError = nil;
        NSString *accountID = [RRAccountStore commitRemoteAccountKind:@"freshrss" name:name baseURL:baseURL.absoluteString expectedAccountID:expectedAccountID inContext:context defaults:NSUserDefaults.standardUserDefaults storeCredential:^BOOL(NSString *identifier) {
            return [self storeAuth:auth accountID:identifier];
        } removeCredential:^BOOL(NSString *identifier) {
            return [self removeStoredCredentialsForAccountID:identifier];
        } error:&storeError];
        if (accountID && !expectedAccountID) [RRAccountStore initializeSyncPolicyForNewAccountID:accountID];
        completion(accountID, storeError);
    }];
}

+ (void)syncAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    [self syncAccountID:accountID resultCompletion:^(NSUInteger savedArticles, NSError *error) { completion(error); }];
}

+ (void)syncAccountID:(NSString *)accountID resultCompletion:(RRFreshRSSPullCompletion)completion
{
    [self syncAccountID:accountID control:nil resultCompletion:completion];
}

+ (void)syncAccountID:(NSString *)accountID control:(RRFreshRSSPullControl *)control resultCompletion:(RRFreshRSSPullCompletion)completion
{
    @synchronized(self) {
        NSMutableArray *deferredRefreshes = RRFreshRSSPendingWrites[accountID];
        if (deferredRefreshes) {
            // Only a single exclusive deferred consumer may cancel the eventual read.
            if (!deferredRefreshes.count && control) RRFreshRSSDeferredControls[accountID] = control;
            else [RRFreshRSSDeferredControls removeObjectForKey:accountID];
            [deferredRefreshes addObject:[completion copy]];
            return;
        }
        if (!RRFreshRSSSyncingAccounts) RRFreshRSSSyncingAccounts = [NSMutableSet set];
        if ([RRFreshRSSSyncingAccounts containsObject:accountID]) { completion(0, [self error:NSLocalizedString(@"reader.this-freshrss-account-is-already-syncing", nil) code:6]); return; }
        [RRFreshRSSSyncingAccounts addObject:accountID];
    }
    [self pullArticlesForAccountID:accountID control:control resultCompletion:completion];
}

+ (void)pullArticlesForAccountID:(NSString *)accountID control:(RRFreshRSSPullControl *)control resultCompletion:(RRFreshRSSPullCompletion)completion
{
    [self performSyncAccountID:accountID pullArticles:YES control:control resultCompletion:^(NSUInteger savedArticles, NSError *error) {
        if (!error) [RRAccountStore recordSuccessfulSyncForAccountID:accountID];
        @synchronized(self) { [RRFreshRSSSyncingAccounts removeObject:accountID]; }
        completion(savedArticles, error);
    }];
}

+ (void)sendPendingActionsForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    @synchronized(self) {
        if ([RRFreshRSSSyncingAccounts containsObject:accountID]) { completion(nil); return; }
        if (!RRFreshRSSSyncingAccounts) RRFreshRSSSyncingAccounts = [NSMutableSet set];
        if (!RRFreshRSSPendingWrites) RRFreshRSSPendingWrites = [NSMutableDictionary dictionary];
        if (!RRFreshRSSDeferredControls) RRFreshRSSDeferredControls = [NSMutableDictionary dictionary];
        [RRFreshRSSSyncingAccounts addObject:accountID];
        RRFreshRSSPendingWrites[accountID] = [NSMutableArray array];
    }
    [self performSyncAccountID:accountID pullArticles:NO completion:^(NSError *error) {
        NSArray<RRFreshRSSPullCompletion> *deferredRefreshes;
        RRFreshRSSPullControl *deferredControl;
        @synchronized(self) {
            deferredRefreshes = [RRFreshRSSPendingWrites[accountID] copy];
            deferredControl = RRFreshRSSDeferredControls[accountID];
            [RRFreshRSSDeferredControls removeObjectForKey:accountID];
            [RRFreshRSSPendingWrites removeObjectForKey:accountID];
            if (!deferredRefreshes.count) [RRFreshRSSSyncingAccounts removeObject:accountID];
        }
        completion(error);
        if (deferredRefreshes.count) {
            [self pullArticlesForAccountID:accountID control:deferredControl resultCompletion:^(NSUInteger savedArticles, NSError *refreshError) {
                for (RRFreshRSSPullCompletion callback in deferredRefreshes) callback(savedArticles, refreshError);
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
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    [service requestPath:@"reader/api/0/subscription/edit" form:@{@"ac": @"subscribe", @"s": [@"feed/" stringByAppendingString:url.absoluteString]} completion:^(id response, NSError *error) {
        if (error || ![response isEqual:@"OK"]) { completion(error ?: [self error:NSLocalizedString(@"reader.freshrss-didnt-accept-this-feed-address", nil) code:16]); return; }
        [self syncAccountID:accountID completion:completion];
    }];
}

+ (void)unsubscribeFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSString *numericPart = [feedID hasPrefix:@"feed/"] ? [feedID substringFromIndex:5] : @"";
    if (!numericPart.length || [numericPart rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
        completion([self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-id", nil) code:17]);
        return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    [service requestPath:@"reader/api/0/subscription/edit" form:@{@"ac": @"unsubscribe", @"s": feedID} completion:^(id response, NSError *error) {
        if (error || ![response isEqual:@"OK"]) { completion(error ?: [self error:NSLocalizedString(@"reader.freshrss-couldnt-unsubscribe", nil) code:18]); return; }
        [self syncAccountID:accountID completion:completion];
    }];
}


+ (void)changeFolder:(NSString *)oldName destination:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    NSString *old = [oldName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *new = [newName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!old.length || old.length > 100 || [old containsString:@"/"] ||
        (newName && (!new.length || new.length > 100 || [new containsString:@"/"])) || !accountID.length) {
        completion([self error:NSLocalizedString(@"reader.enter-a-folder-name", nil) code:19]); return;
    }
    if (newName && [old isEqualToString:new]) { completion(nil); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    @synchronized(self) {
        if (!RRFreshRSSSyncingAccounts) RRFreshRSSSyncingAccounts = [NSMutableSet set];
        if ([RRFreshRSSSyncingAccounts containsObject:accountID]) {
            completion([self error:NSLocalizedString(@"reader.this-freshrss-account-is-already-syncing", nil) code:6]); return;
        }
        [RRFreshRSSSyncingAccounts addObject:accountID];
    }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    void (^finish)(NSError *, BOOL) = ^(NSError *error, BOOL mutated) {
        [service.session finishTasksAndInvalidate];
        @synchronized(self) { [RRFreshRSSSyncingAccounts removeObject:accountID]; }
        if (error || !mutated) { completion(error); return; }
        // A failed read-back is a partial success, not a fake local rename.
        [self syncAccountID:accountID completion:completion];
    };
    [service requestPath:@"reader/api/0/token" form:nil completion:^(id token, NSError *tokenError) {
        NSString *T = [token isKindOfClass:NSString.class] ? [token stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
        if (tokenError || !T.length) { finish(tokenError ?: [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:20], NO); return; }
        NSString *tag = [@"user/-/label/" stringByAppendingString:old];
        NSString *path = newName ? @"reader/api/0/rename-tag" : @"reader/api/0/disable-tag";
        NSDictionary *form = newName ? @{ @"s":tag, @"dest":[@"user/-/label/" stringByAppendingString:new], @"T":T } : @{ @"a":@"disable-tags", @"s":tag, @"t":old, @"T":T };
        [service requestPath:path form:form completion:^(id response, NSError *editError) {
            BOOL accepted = !editError && [response isKindOfClass:NSString.class] && [[response stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:@"OK"];
            finish(accepted ? nil : (editError ?: [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:20]), accepted);
        }];
    }];
}

+ (void)renameFolder:(NSString *)oldName to:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    [self changeFolder:oldName destination:newName accountID:accountID completion:completion];
}

+ (void)deleteFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    [self changeFolder:name destination:nil accountID:accountID completion:completion];
}

+ (void)editFeedID:(NSString *)feedID title:(NSString *)title folder:(NSString *)folder removedFolder:(NSString *)removedFolder accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    NSString *numericPart = [feedID hasPrefix:@"feed/"] ? [feedID substringFromIndex:5] : @"";
    if ((title && !title.length) || !numericPart.length || [numericPart rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound || folder.length > 100 || [folder containsString:@"/"]) {
        completion([self error:NSLocalizedString(@"reader.enter-a-valid-folder-name-and-feed", nil) code:19]); return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    if (!title && !folder.length && !removedFolder.length) { completion(nil); return; }
    @synchronized(self) {
        if (!RRFreshRSSSyncingAccounts) RRFreshRSSSyncingAccounts = [NSMutableSet set];
        if ([RRFreshRSSSyncingAccounts containsObject:accountID]) { completion([self error:NSLocalizedString(@"reader.this-freshrss-account-is-already-syncing", nil) code:6]); return; }
        [RRFreshRSSSyncingAccounts addObject:accountID];
    }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    void (^finish)(NSError *) = ^(NSError *error) {
        [service.session finishTasksAndInvalidate];
        @synchronized(self) { [RRFreshRSSSyncingAccounts removeObject:accountID]; }
        completion(error);
    };
    NSMutableDictionary *form = [@{@"ac": @"edit", @"s": feedID} mutableCopy];
    if (title) form[@"t"] = title;
    if (folder.length) form[@"a"] = [@"user/-/label/" stringByAppendingString:folder];
    else if (removedFolder.length) form[@"r"] = [@"user/-/label/" stringByAppendingString:removedFolder];
    [service requestPath:@"reader/api/0/subscription/edit" form:form completion:^(id response, NSError *error) {
        if (error || ![response isEqual:@"OK"]) { finish(error ?: [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:20]); return; }
        // Confirm subscription metadata only. Never run article import/state reconciliation here.
        [service requestPath:@"reader/api/0/subscription/list?output=json" form:nil completion:^(id body, NSError *readError) {
            if (readError) { finish(readError); return; }
            id subscriptions = [body isKindOfClass:NSDictionary.class] ? body[@"subscriptions"] : nil;
            NSDictionary *matched = nil;
            if ([subscriptions isKindOfClass:NSArray.class]) {
                for (id entry in subscriptions) {
                    if ([entry isKindOfClass:NSDictionary.class] && [entry[@"id"] isEqual:feedID]) { matched = entry; break; }
                }
            }
            id remoteTitle = matched[@"title"], categories = matched[@"categories"];
            NSError *invalid = [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
            if (![remoteTitle isKindOfClass:NSString.class] || ![categories isKindOfClass:NSArray.class]) { finish(invalid); return; }
            NSMutableDictionary *folders = [NSMutableDictionary dictionary];
            for (id category in categories) {
                if (![category isKindOfClass:NSDictionary.class] || ![category[@"id"] isKindOfClass:NSString.class] || ![category[@"label"] isKindOfClass:NSString.class] || ![category[@"id"] length] || ![category[@"label"] length]) { finish(invalid); return; }
                folders[[NSString stringWithFormat:@"freshrss:%@:%@", accountID, category[@"id"]]] = category[@"label"];
            }
            NSError *storeError = nil;
            BOOL stored = [RRAccountStore applyRemoteFeedID:feedID accountID:accountID kind:@"freshrss" title:remoteTitle folders:folders error:&storeError];
            if (!stored) { finish(storeError ?: invalid); return; }
            BOOL matches = (!title || [remoteTitle isEqual:title]) && (!folder.length || [folders.allValues containsObject:folder]) && (!removedFolder.length || ![folders.allValues containsObject:removedFolder]);
            dispatch_async(dispatch_get_main_queue(), ^{
                finish(matches ? nil : [self error:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) code:20]);
            });
        }];
    }];
}

+ (void)moveFeedID:(NSString *)feedID toFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSString *folder = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *numericPart = [feedID hasPrefix:@"feed/"] ? [feedID substringFromIndex:5] : @"";
    if (!folder.length || folder.length > 100 || [folder containsString:@"/"] || !numericPart.length || [numericPart rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
        completion([self error:NSLocalizedString(@"reader.enter-a-valid-folder-name-and-feed", nil) code:19]); return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    NSString *label = [@"user/-/label/" stringByAppendingString:folder];
    [service requestPath:@"reader/api/0/subscription/edit" form:@{@"ac": @"edit", @"s": feedID, @"a": label} completion:^(id response, NSError *error) {
        if (error || ![response isEqual:@"OK"]) { completion(error ?: [self error:NSLocalizedString(@"reader.freshrss-couldnt-move-the-feed", nil) code:20]); return; }
        [self syncAccountID:accountID completion:completion];
    }];
}

+ (void)removeFeedID:(NSString *)feedID fromFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    NSString *numericPart = [feedID hasPrefix:@"feed/"] ? [feedID substringFromIndex:5] : @"";
    if (!name.length || !numericPart.length || [numericPart rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
        completion([self error:NSLocalizedString(@"reader.invalid-folder-or-feed", nil) code:21]); return;
    }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *baseString = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        baseString = [[[context executeFetchRequest:request error:nil] firstObject] valueForKey:@"baseURL"];
    }];
    NSURL *baseURL = [self validatedURL:baseString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!baseURL || !auth.length) { completion([self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:baseURL auth:auth];
    NSString *label = [@"user/-/label/" stringByAppendingString:name];
    [service requestPath:@"reader/api/0/subscription/edit" form:@{@"ac": @"edit", @"s": feedID, @"r": label} completion:^(id response, NSError *error) {
        if (error || ![response isEqual:@"OK"]) { completion(error ?: [self error:NSLocalizedString(@"reader.freshrss-couldnt-remove-the-feed-from-the-folder", nil) code:22]); return; }
        [self syncAccountID:accountID completion:completion];
    }];
}

// The subscription endpoint omits empty categories. tag/list includes them.
// Only entries explicitly marked as folders represent subscription categories;
// generic entry tags and Reader system states must not become folders.
+ (NSArray<NSString *> *)folderNamesFromTagList:(id)body error:(NSError **)error
{
    NSArray *tags = [body isKindOfClass:NSDictionary.class] ? body[@"tags"] : nil;
    if (![tags isKindOfClass:NSArray.class]) {
        if (error) *error = [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
        return nil;
    }
    static NSString *const prefix = @"user/-/label/";
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id raw in tags) {
        if (![raw isKindOfClass:NSDictionary.class]) {
            if (error) *error = [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
            return nil;
        }
        if (![raw[@"type"] isEqual:@"folder"]) continue;
        NSString *folderID = [raw[@"id"] isKindOfClass:NSString.class] ? raw[@"id"] : nil;
        if (![folderID hasPrefix:prefix] || folderID.length <= prefix.length || [seen containsObject:folderID]) {
            if (error) *error = [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
            return nil;
        }
        [seen addObject:folderID];
        [names addObject:[folderID substringFromIndex:prefix.length]];
    }
    return names.copy;
}

+ (void)performSyncAccountID:(NSString *)accountID pullArticles:(BOOL)pullArticles completion:(void (^)(NSError * _Nullable))completion
{
    [self performSyncAccountID:accountID pullArticles:pullArticles control:nil resultCompletion:^(NSUInteger savedArticles, NSError *error) { completion(error); }];
}

+ (void)performSyncAccountID:(NSString *)accountID pullArticles:(BOOL)pullArticles control:(RRFreshRSSPullControl *)control resultCompletion:(RRFreshRSSPullCompletion)completion
{
    BOOL cancelled = NO;
    @synchronized(control ?: self) { cancelled = control.cancelled; }
    if (pullArticles && cancelled) { completion(0, RRFreshRSSCancelledError()); return; }
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion(0, [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4]); return; }
    __block NSString *urlString = nil;
    __block NSDate *cursor = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        NSManagedObject *account = [[context executeFetchRequest:request error:nil] firstObject];
        urlString = [account valueForKey:@"baseURL"];
        cursor = [account valueForKey:@"lastSyncAt"];
    }];
    NSURL *url = [self validatedURL:urlString ?: @""];
    NSString *auth = [self authForAccountID:accountID];
    if (!url || !auth.length) { completion(0, [self error:NSLocalizedString(@"reader.freshrss-credentials-are-unavailable-reconnect-the-account", nil) code:7]); return; }
    RRFreshRSSService *service = [[self alloc] initWithURL:url auth:auth];
    static NSUInteger pullSequence = 0;
    if (pullArticles) {
        @synchronized(RRFreshRSSService.class) { service.pullSequence = ++pullSequence; }
        PWDiagnosticsRecord(@"freshrss_pull", @"begin", @{
            @"process_id": @(NSProcessInfo.processInfo.processIdentifier), @"pull_seq": @(service.pullSequence),
            @"cursor_before": @((long long)cursor.timeIntervalSince1970)
        });
    }
    void (^finished)(NSError *) = ^(NSError *error) {
        if (control) [control finishSession:service.session];
        else [service.session finishTasksAndInvalidate];
        if (pullArticles) PWDiagnosticsRecord(@"freshrss_pull", @"end", @{
            @"process_id": @(NSProcessInfo.processInfo.processIdentifier), @"pull_seq": @(service.pullSequence),
            @"pages": @(service.pullPageCount), @"remote_items": @(service.remoteArticleCount),
            @"saved_articles": @(service.savedArticleCount), @"existing_articles": @(service.existingArticleCount),
            @"reattached_articles": @(service.reattachedArticleCount), @"skipped_articles": @(service.skippedArticleCount),
            @"failed": @(error != nil), @"error_code": @(error.code)
        });
        completion(service.savedArticleCount, error);
    };
    if (!pullArticles) {
        [self flushPendingForAccountID:accountID service:service inContext:context completion:finished];
        return;
    }
    [self flushPendingForAccountID:accountID service:service inContext:context completion:^(NSError *flushError) {
        if (control && ![control beginReadingSession:service.session]) { finished(RRFreshRSSCancelledError()); return; }
        service.pullControl = control;
        [service requestPath:@"reader/api/0/subscription/list?output=json" form:nil completion:^(id body, NSError *error) {
            NSArray *subscriptions = [body isKindOfClass:NSDictionary.class] ? body[@"subscriptions"] : nil;
            if (error || ![subscriptions isKindOfClass:NSArray.class]) { finished(error ?: [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8]); return; }
            [service requestPath:@"reader/api/0/tag/list?output=json" form:nil completion:^(id tagBody, NSError *tagError) {
                NSError *parseError = nil;
                NSArray<NSString *> *folderNames = tagError ? nil : [self folderNamesFromTagList:tagBody error:&parseError];
                if (!folderNames) { finished(tagError ?: parseError); return; }
                [self fetchPage:0 continuation:nil seen:[NSMutableSet set] cursor:cursor newest:nil subscriptions:subscriptions remoteFolderNames:folderNames service:service accountID:accountID completion:^(NSError *fetchError) {
                    NSError *pending = flushError ? [self error:NSLocalizedString(@"reader.articles-updated-some-read-or-starred-changes-still-need-to-sync", nil) code:RRFreshRSSSyncPendingChanges] : nil;
                    if (fetchError) { finished(fetchError); return; }
                    [self reconcileRemoteStatesForAccountID:accountID service:service context:context completion:^(NSError *stateError) {
                        finished(stateError ?: pending);
                    }];
                }];
            }];
        }];
    }];
}

// FreshRSS returns decimal IDs in itemRefs and prefixed hexadecimal IDs in contents.
+ (NSString *)canonicalStateID:(id)value
{
    if ([value isKindOfClass:NSNumber.class]) value=[value stringValue];
    if (![value isKindOfClass:NSString.class] || !((NSString *)value).length) return nil;
    NSString *prefix = @"tag:google.com,2005:reader/item/";
    BOOL hex = [value hasPrefix:prefix];
    NSString *digits = hex ? [value substringFromIndex:prefix.length] : value;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:hex ? @"0123456789abcdefABCDEF" : @"0123456789"];
    if (!digits.length || [digits rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;
    NSScanner *scanner = [NSScanner scannerWithString:digits];
    unsigned long long number = 0;
    BOOL valid = hex ? [scanner scanHexLongLong:&number] : [scanner scanUnsignedLongLong:&number];
    return valid && scanner.isAtEnd && number > 0 ? [NSString stringWithFormat:@"%llu", number] : nil;
}

+ (void)fetchStateIDs:(NSString *)state service:(RRFreshRSSService *)service continuation:(NSString *)continuation seen:(NSMutableSet *)seen ids:(NSMutableSet *)ids completion:(void (^)(NSSet *, NSError *))completion
{
    if (seen.count >= 1000) { completion(nil, [self error:NSLocalizedString(@"reader.freshrss-returned-too-many-pages-try-again-later", nil) code:11]); return; }
    NSMutableString *path = [NSMutableString stringWithFormat:@"reader/api/0/stream/items/ids?output=json&n=1000&s=user/-/state/com.google/%@", state];
    if (continuation) [path appendFormat:@"&c=%@", continuation];
    [service requestPath:path form:nil completion:^(id body, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSError *invalid = [self error:NSLocalizedString(@"reader.invalid-freshrss-article-data", nil) code:12];
        NSArray *refs = [body isKindOfClass:NSDictionary.class] ? body[@"itemRefs"] : nil;
        if (![refs isKindOfClass:NSArray.class]) { completion(nil, invalid); return; }
        for (id ref in refs) {
            NSString *identifier = [ref isKindOfClass:NSDictionary.class] ? [self canonicalStateID:ref[@"id"]] : nil;
            if (!identifier) { completion(nil, invalid); return; }
            [ids addObject:identifier];
        }
        id next = body[@"continuation"];
        if (!next) { completion(ids.copy, nil); return; }
        if (!RRFreshRSSValidContinuation(next) || !RRSyncAdmitPageKey(seen, next)) { completion(nil, invalid); return; }
        [self fetchStateIDs:state service:service continuation:next seen:seen ids:ids completion:completion];
    }];
}

+ (NSError *)applyReadIDs:(NSSet *)read unreadIDs:(NSSet *)unread starredIDs:(NSSet *)starred accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context
{
    __block NSError *error = nil;
    [context performBlockAndWait:^{
        if (context.hasChanges && ![context save:&error]) return;
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        NSManagedObject *account = [[context executeFetchRequest:request error:&error] firstObject];
        if (error) return;
        if (!account) { error = [self error:NSLocalizedString(@"reader.freshrss-account-not-found", nil) code:14]; return; }
        request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        NSArray *actions = [context executeFetchRequest:request error:&error];
        if (error) return;
        NSMutableSet *pending = [NSMutableSet set];
        for (NSManagedObject *action in actions) {
            NSString *identifier = [self canonicalStateID:[action valueForKey:@"articleRemoteID"]];
            if (identifier) [pending addObject:[NSString stringWithFormat:@"%@:%@", identifier, [action valueForKey:@"kind"]]];
        }
        request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = [NSPredicate predicateWithFormat:@"feed.account == %@ AND remoteID != nil", account];
        NSArray *articles = [context executeFetchRequest:request error:&error];
        if (error) return;
        for (NSManagedObject *article in articles) {
            NSString *identifier = [self canonicalStateID:[article valueForKey:@"remoteID"]];
            if (!identifier) continue;
            BOOL isRead = [read containsObject:identifier], isUnread = [unread containsObject:identifier];
            BOOL isStarred = [starred containsObject:identifier];
            // Missing IDs can be hidden or expired. Conflicting snapshots can be concurrent edits.
            if (isRead != isUnread && ![pending containsObject:[identifier stringByAppendingString:@":readed"]]) RRFreshRSSSetIfChanged(article, @"readed", @(isRead));
            if ((isStarred || isRead || isUnread) && ![pending containsObject:[identifier stringByAppendingString:@":liked"]]) {
                if ([[article valueForKey:@"liked"] boolValue] != isStarred) {
                    [article setValue:@(isStarred) forKey:@"liked"];
                    [article setValue:isStarred?NSDate.date:nil forKey:@"likedTime"];
                }
            }
        }
        if (context.hasChanges && ![context save:&error]) [context rollback];
    }];
    return error;
}

+ (void)reconcileRemoteStatesForAccountID:(NSString *)accountID service:(RRFreshRSSService *)service context:(NSManagedObjectContext *)context completion:(void (^)(NSError *))completion
{
    [self fetchStateIDs:@"read" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *read, NSError *error) {
        if (error) { completion(error); return; }
        [self fetchStateIDs:@"unread" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *unread, NSError *error) {
            if (error) { completion(error); return; }
            [self fetchStateIDs:@"starred" service:service continuation:nil seen:[NSMutableSet set] ids:[NSMutableSet set] completion:^(NSSet *starred, NSError *error) {
                if (error) { completion(error); return; }
                NSError *saveError = [self applyReadIDs:read unreadIDs:unread starredIDs:starred accountID:accountID inContext:context];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!saveError) [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                    completion(saveError);
                });
            }];
        }];
    }];
}

+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFreshRSSService *)service inContext:(NSManagedObjectContext *)context completion:(void (^)(NSError * _Nullable))completion
{
    [self flushPendingForAccountID:accountID service:service inContext:context token:nil completion:completion];
}

+ (void)flushPendingForAccountID:(NSString *)accountID service:(RRFreshRSSService *)service inContext:(NSManagedObjectContext *)context token:(NSString *)token completion:(void (^)(NSError * _Nullable))completion
{
    __block NSError *error = nil;
    NSMutableDictionary<NSString *, NSString *> *remoteIDsByUUID = [NSMutableDictionary dictionary];
    __block NSString *kind = nil;
    __block NSNumber *desiredValue = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES]];
        request.fetchLimit = RRFreshRSSWriteBatchSize;
        NSArray<NSManagedObject *> *actions = [context executeFetchRequest:request error:&error];
        kind = [actions.firstObject valueForKey:@"kind"];
        desiredValue = [actions.firstObject valueForKey:@"desiredValue"];
        for (NSManagedObject *action in actions) {
            if (![kind isEqual:[action valueForKey:@"kind"]] || ![desiredValue isEqual:[action valueForKey:@"desiredValue"]]) continue;
            remoteIDsByUUID[[action valueForKey:@"uuid"]] = [action valueForKey:@"articleRemoteID"];
        }
    }];
    if (error || !remoteIDsByUUID.count) { completion(error); return; }
    if (!token.length) {
        [service requestPath:@"reader/api/0/token" form:nil completion:^(id body, NSError *tokenError) {
            NSString *actionToken = [body isKindOfClass:NSString.class] ? [body stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
            if (tokenError || !actionToken.length) { completion(tokenError ?: [self error:NSLocalizedString(@"reader.invalid-freshrss-write-token", nil) code:9]); return; }
            [self flushPendingForAccountID:accountID service:service inContext:context token:actionToken completion:completion];
        }];
        return;
    }

    NSString *tag = [kind isEqualToString:@"readed"] ? @"user/-/state/com.google/read" : @"user/-/state/com.google/starred";
    NSString *change = desiredValue.boolValue ? @"a" : @"r";
    [service requestPath:@"reader/api/0/edit-tag" form:@{@"i": remoteIDsByUUID.allValues, change: tag, @"T": token} completion:^(id response, NSError *writeError) {
        if (writeError || ![response isEqual:@"OK"]) { completion(writeError ?: [self error:NSLocalizedString(@"reader.freshrss-couldnt-save-article-changes", nil) code:10]); return; }
        __block NSError *saveError = nil;
        [context performBlockAndWait:^{
            // Establish a committed baseline before deleting acknowledged actions.
            if (context.hasChanges && ![context save:&saveError]) return;
            NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
            request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@ AND uuid IN %@", accountID, remoteIDsByUUID.allKeys];
            for (NSManagedObject *action in [context executeFetchRequest:request error:&saveError]) {
                if ([[action valueForKey:@"desiredValue"] isEqual:desiredValue]) [context deleteObject:action];
            }
            if (!saveError && context.hasChanges) [context save:&saveError];
            if (saveError) [context rollback];
        }];
        if (saveError) { completion(saveError); return; }
        [self flushPendingForAccountID:accountID service:service inContext:context token:token completion:completion];
    }];
}

+ (void)fetchPage:(NSUInteger)page continuation:(NSString *)continuation seen:(NSMutableSet<NSString *> *)seen cursor:(NSDate *)cursor newest:(NSDate *)newest subscriptions:(NSArray *)subscriptions remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames service:(RRFreshRSSService *)service accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion
{
    if (page >= 1000) { completion([self error:NSLocalizedString(@"reader.freshrss-returned-too-many-pages-try-again-later", nil) code:11]); return; }
    NSMutableString *path = [@"reader/api/0/stream/contents/reading-list?output=json&n=100" mutableCopy];
    long long queryOT = cursor ? RRFreshRSSOverlapStart(cursor) : 0;
    if (cursor) [path appendFormat:@"&ot=%lld", queryOT];
    if (continuation) [path appendFormat:@"&c=%@", continuation];
    [service requestPath:path form:nil completion:^(id body, NSError *error) {
        NSArray *items = [body isKindOfClass:NSDictionary.class] ? body[@"items"] : nil;
        NSString *next = [body isKindOfClass:NSDictionary.class] ? body[@"continuation"] : nil;
        if (error || ![items isKindOfClass:NSArray.class] || (next && ![next isKindOfClass:NSString.class])) { completion(error ?: [self error:NSLocalizedString(@"reader.invalid-freshrss-article-data", nil) code:12]); return; }
        if (next && (!RRFreshRSSValidContinuation(next) || !RRSyncAdmitPageKey(seen, next))) { completion([self error:NSLocalizedString(@"reader.invalid-freshrss-pagination-token", nil) code:13]); return; }
        // FreshRSS returns server-side `updated` for the stream. Pin the first page watermark;
        // overlapping subsequent reads recover late arrivals and the previous client-time cursor.
        NSDate *watermark = page == 0 ? RRFreshRSSServerWatermark(body[@"updated"]) : newest;
        NSDate *finalCursor = next ? nil : watermark;
        NSDictionary<NSString *, NSNumber *> *stats = nil;
        NSError *importError = [self importSubscriptions:(page == 0 || !next) ? subscriptions : nil items:items accountID:accountID finalCursor:finalCursor inContext:[NSManagedObjectContext MR_rootSavingContext] pruneMissing:!next remoteFolderNames:next ? nil : remoteFolderNames metrics:&stats];
        service.pullPageCount++;
        service.remoteArticleCount += items.count;
        service.skippedArticleCount += [stats[@"skipped_articles"] unsignedIntegerValue];
        service.savedArticleCount += [stats[@"saved_articles"] unsignedIntegerValue];
        service.existingArticleCount += [stats[@"existing_articles"] unsignedIntegerValue];
        service.reattachedArticleCount += [stats[@"reattached_articles"] unsignedIntegerValue];
        NSMutableDictionary *pageMetrics = [stats mutableCopy] ?: [NSMutableDictionary dictionary];
        [pageMetrics addEntriesFromDictionary:@{
            @"process_id": @(NSProcessInfo.processInfo.processIdentifier), @"pull_seq": @(service.pullSequence),
            @"page": @(page), @"remote_items": @(items.count), @"query_ot": @(queryOT),
            @"cursor_before": @((long long)cursor.timeIntervalSince1970),
            @"server_watermark": @((long long)watermark.timeIntervalSince1970),
            @"cursor_after": @((long long)((!importError && finalCursor) ? finalCursor : cursor).timeIntervalSince1970),
            @"cursor_committed": @(!importError && finalCursor != nil), @"has_next": @(next != nil),
            @"failed": @(importError != nil), @"error_code": @(importError.code)
        }];
        PWDiagnosticsRecord(@"freshrss_pull", @"page", pageMetrics);
        if (importError) { completion(importError); return; }
        if (next) {
            [self fetchPage:page + 1 continuation:next seen:seen cursor:cursor newest:watermark subscriptions:subscriptions remoteFolderNames:remoteFolderNames service:service accountID:accountID completion:completion];
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                completion(nil);
            });
        }
    }];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor
{
    return [self importSubscriptions:subscriptions items:items accountID:accountID finalCursor:cursor inContext:[NSManagedObjectContext MR_rootSavingContext]];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context
{
    return [self importSubscriptions:subscriptions items:items accountID:accountID finalCursor:cursor inContext:context pruneMissing:YES];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing
{
    return [self importSubscriptions:subscriptions items:items accountID:accountID finalCursor:cursor inContext:context pruneMissing:pruneMissing remoteFolderNames:nil];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames
{
    return [self importSubscriptions:subscriptions items:items accountID:accountID finalCursor:cursor inContext:context pruneMissing:pruneMissing remoteFolderNames:remoteFolderNames metrics:NULL];
}

+ (NSError *)importSubscriptions:(NSArray *)subscriptions items:(NSArray *)items accountID:(NSString *)accountID finalCursor:(NSDate *)cursor inContext:(NSManagedObjectContext *)context pruneMissing:(BOOL)pruneMissing remoteFolderNames:(NSArray<NSString *> *)remoteFolderNames metrics:(NSDictionary<NSString *, NSNumber *> **)metrics
{
    if (metrics) *metrics = nil;
    if (!context) return [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4];
    NSMutableSet *subscriptionIDs = [NSMutableSet set];
    for (id sub in subscriptions) {
        if (![sub isKindOfClass:NSDictionary.class] || ![sub[@"id"] isKindOfClass:NSString.class] || ![sub[@"id"] length] || ![sub[@"url"] isKindOfClass:NSString.class] || ![sub[@"url"] length]) return [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
        if (!RRSyncAdmitPageKey(subscriptionIDs, sub[@"id"])) return [self error:NSLocalizedString(@"reader.invalid-freshrss-subscription-data", nil) code:8];
    }
    for (id item in items) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"id"] isKindOfClass:NSString.class] || ![item[@"id"] length] || ![item[@"origin"] isKindOfClass:NSDictionary.class] || ![item[@"origin"][@"streamId"] isKindOfClass:NSString.class] || ![item[@"categories"] isKindOfClass:NSArray.class]) return [self error:NSLocalizedString(@"reader.invalid-freshrss-article-data", nil) code:12];
    }
    __block NSError *error = nil;
    __block NSUInteger inserted = 0, existing = 0, reattached = 0, skipped = 0;
    [context performBlockAndWait:^{
        if (context.hasChanges && ![context save:&error]) {
            if (!error) error = [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4];
            return;
        }
        @try {
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"freshrss"];
        NSManagedObject *account = [[context executeFetchRequest:request error:&error] firstObject];
        if (error) return;
        if (!account) { error = [self error:NSLocalizedString(@"reader.freshrss-account-not-found", nil) code:14]; return; }
        request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
        request.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
        NSArray *feeds = [context executeFetchRequest:request error:&error];
        if (error) return;
        NSMutableDictionary *feedsByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *feed in feeds) if ([feed valueForKey:@"remoteID"]) feedsByID[[feed valueForKey:@"remoteID"]] = feed;
        request = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
        request.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
        NSArray *hubs = [context executeFetchRequest:request error:&error];
        if (error) return;
        NSMutableDictionary *hubsByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *hub in hubs) if ([hub valueForKey:@"uuid"]) hubsByID[[hub valueForKey:@"uuid"]] = hub;
        for (id raw in subscriptions) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *sub = raw;
            NSString *remoteID = [sub[@"id"] isKindOfClass:NSString.class] ? sub[@"id"] : nil;
            NSString *feedURL = [sub[@"url"] isKindOfClass:NSString.class] ? sub[@"url"] : nil;
            if (!remoteID.length || !feedURL.length) continue;
            NSManagedObject *feed = feedsByID[remoteID];
            if (!feed) {
                feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
                [feed setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
                [feed setValue:remoteID forKey:@"remoteID"];
                [feed setValue:account forKey:@"account"];
                feedsByID[remoteID] = feed;
            }
            RRFreshRSSSetIfChanged(feed, @"url", [NSURL URLWithString:feedURL]);
            if ([sub[@"title"] isKindOfClass:NSString.class]) RRFreshRSSSetIfChanged(feed, @"title", sub[@"title"]);
            if ([sub[@"htmlUrl"] isKindOfClass:NSString.class]) RRFreshRSSSetIfChanged(feed, @"link", sub[@"htmlUrl"]);
            NSMutableSet *feedHubs = [NSMutableSet set];
            NSArray *categories = [sub[@"categories"] isKindOfClass:NSArray.class] ? sub[@"categories"] : @[];
            for (id rawCategory in categories) {
                if (![rawCategory isKindOfClass:NSDictionary.class]) continue;
                NSDictionary *category = rawCategory;
                NSString *categoryID = [category[@"id"] isKindOfClass:NSString.class] ? category[@"id"] : nil;
                NSString *label = [category[@"label"] isKindOfClass:NSString.class] ? category[@"label"] : nil;
                if (!categoryID.length || !label.length) continue;
                NSString *hubID = [NSString stringWithFormat:@"freshrss:%@:%@", accountID, categoryID];
                NSManagedObject *hub = hubsByID[hubID];
                if (!hub) {
                    hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
                    [hub setValue:hubID forKey:@"uuid"];
                    [hub setValue:account forKey:@"account"];
                    hubsByID[hubID] = hub;
                }
                RRFreshRSSSetIfChanged(hub, @"title", label);
                [feedHubs addObject:hub];
            }
            RRFreshRSSSetIfChanged(feed, @"hub", feedHubs);
        }
        if (subscriptions && pruneMissing) {
            NSMutableSet *remoteHubIDs = [NSMutableSet set];
            for (NSString *name in remoteFolderNames) {
                [remoteHubIDs addObject:[NSString stringWithFormat:@"freshrss:%@:user/-/label/%@", accountID, name]];
            }
            NSMutableSet *keptIDs = [NSMutableSet set];
            for (id raw in subscriptions) if ([raw isKindOfClass:NSDictionary.class] && [raw[@"id"] isKindOfClass:NSString.class]) [keptIDs addObject:raw[@"id"]];
            if (![RRAccountStore removeMissingFeedsForAccount:account keptRemoteIDs:keptIDs error:&error]) return;
            for (NSManagedObject *hub in hubsByID.allValues) {
                if (![[hub valueForKey:@"uuid"] hasPrefix:[NSString stringWithFormat:@"freshrss:%@:", accountID]]) continue;
                NSSet *activeFeeds = [[hub valueForKey:@"infos"] filteredSetUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSManagedObject *feed, NSDictionary *bindings) { return !feed.isDeleted; }]];
                if (activeFeeds.count == 0 && ![remoteHubIDs containsObject:[hub valueForKey:@"uuid"]]) [context deleteObject:hub];
            }
        }
        // Only a complete, validated sync may recreate remote empty categories.
        // The names are applied in the same Core Data transaction as the final
        // article page and sync cursor, so a failed save cannot advance either.
        if (pruneMissing && remoteFolderNames) {
            for (NSString *name in remoteFolderNames) {
                NSString *categoryID = [@"user/-/label/" stringByAppendingString:name];
                NSString *hubID = [NSString stringWithFormat:@"freshrss:%@:%@", accountID, categoryID];
                NSManagedObject *hub = hubsByID[hubID];
                if (!hub || hub.isDeleted) {
                    hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
                    [hub setValue:hubID forKey:@"uuid"];
                    [hub setValue:account forKey:@"account"];
                    hubsByID[hubID] = hub;
                }
                RRFreshRSSSetIfChanged(hub, @"title", name);
            }
        }
        NSMutableArray *ids = [NSMutableArray array];
        for (id raw in items) if ([raw isKindOfClass:NSDictionary.class] && [raw[@"id"] isKindOfClass:NSString.class]) [ids addObject:raw[@"id"]];
        request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = [NSPredicate predicateWithFormat:@"(feed.account == %@ OR (feed == nil AND retainedAccountID == %@)) AND remoteID IN %@", account, accountID, ids];
        NSArray *articles = ids.count ? [context executeFetchRequest:request error:&error] : @[];
        if (error) return;
        NSMutableDictionary *articlesByID = [NSMutableDictionary dictionary];
        for (NSManagedObject *article in articles) articlesByID[[article valueForKey:@"remoteID"]] = article;
        request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
        NSArray *actions = [context executeFetchRequest:request error:&error];
        if (error) return;
        NSMutableSet *pending = [NSMutableSet set];
        for (NSManagedObject *action in actions) [pending addObject:[NSString stringWithFormat:@"%@:%@", [action valueForKey:@"articleRemoteID"], [action valueForKey:@"kind"]]];
        for (id raw in items) {
            if (![raw isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *item = raw;
            NSString *remoteID = [item[@"id"] isKindOfClass:NSString.class] ? item[@"id"] : nil;
            NSString *feedID = [item[@"origin"] isKindOfClass:NSDictionary.class] ? item[@"origin"][@"streamId"] : nil;
            NSManagedObject *feed = feedsByID[feedID];
            if (!remoteID.length || !feed || feed.isDeleted) {
                skipped++;
                continue;
            }
            NSManagedObject *article = articlesByID[remoteID];
            if (!article) {
                inserted++;
                article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
                [article setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
                [article setValue:remoteID forKey:@"remoteID"];
                [article setValue:feed forKey:@"feed"];
                articlesByID[remoteID] = article;
            } else {
                existing++;
                if (![article valueForKey:@"feed"]) {
                    reattached++;
                    [article setValue:feed forKey:@"feed"];
                    [article setValue:nil forKey:@"retainedAccountID"];
                    [article setValue:nil forKey:@"retainedFeedTitle"];
                }
            }
            if ([item[@"title"] isKindOfClass:NSString.class]) RRFreshRSSSetIfChanged(article, @"title", item[@"title"]);
            if ([item[@"author"] isKindOfClass:NSString.class]) RRFreshRSSSetIfChanged(article, @"author", item[@"author"]);
            NSString *content = [item[@"content"] isKindOfClass:NSDictionary.class] ? item[@"content"][@"content"] : nil;
            NSString *summary = [item[@"summary"] isKindOfClass:NSDictionary.class] ? item[@"summary"][@"content"] : nil;
            if ([content isKindOfClass:NSString.class] && content.length) RRFreshRSSSetIfChanged(article, @"content", content);
            if ([summary isKindOfClass:NSString.class] && summary.length) RRFreshRSSSetIfChanged(article, @"summary", summary);
            NSArray *links = [item[@"canonical"] isKindOfClass:NSArray.class] ? item[@"canonical"] : item[@"alternate"];
            NSString *link = [links.firstObject isKindOfClass:NSDictionary.class] ? links.firstObject[@"href"] : nil;
            if ([link isKindOfClass:NSString.class]) RRFreshRSSSetIfChanged(article, @"link", link);
            RRFreshRSSSetIfChanged(article, @"identifier", remoteID);
            if ([item[@"published"] respondsToSelector:@selector(doubleValue)]) RRFreshRSSSetIfChanged(article, @"date", [NSDate dateWithTimeIntervalSince1970:[item[@"published"] doubleValue]]);
            if ([item[@"updated"] respondsToSelector:@selector(doubleValue)]) RRFreshRSSSetIfChanged(article, @"remoteUpdatedAt", [NSDate dateWithTimeIntervalSince1970:[item[@"updated"] doubleValue]]);
            NSArray *categories = [item[@"categories"] isKindOfClass:NSArray.class] ? item[@"categories"] : @[];
            if (![pending containsObject:[remoteID stringByAppendingString:@":readed"]]) RRFreshRSSSetIfChanged(article, @"readed", @([categories containsObject:@"user/-/state/com.google/read"]));
            if (![pending containsObject:[remoteID stringByAppendingString:@":liked"]]) RRFreshRSSSetIfChanged(article, @"liked", @([categories containsObject:@"user/-/state/com.google/starred"]));
        }
        if (skipped) {
            error = [self error:NSLocalizedString(@"reader.invalid-freshrss-article-data", nil) code:12];
            return;
        }
        if (cursor) [account setValue:cursor forKey:@"lastSyncAt"];
        if (context.hasChanges && ![context save:&error] && !error)
            error = [self error:NSLocalizedString(@"reader.local-database-unavailable", nil) code:4];
        } @finally {
            if (error) [context rollback];
        }
    }];
    if (metrics) *metrics = @{
        @"inserted_articles": @(inserted), @"saved_articles": @(error ? 0 : inserted),
        @"existing_articles": @(error ? 0 : existing), @"reattached_articles": @(error ? 0 : reattached),
        @"skipped_articles": @(skipped)
    };
    return error;
}

@end
