#import "RRAccountStore.h"
#import "../Feed/RRFeedbinService.h"
#import "../Feed/RRFreshRSSService.h"
#import "../Function/RRFeedLoader.h"
#import "../Document/OPMLDocument.h"
#import "MWFeedInfo.h"
#import <CommonCrypto/CommonDigest.h>
#include <stdint.h>
@import CoreData;
@import MagicalRecord;

static NSString *const RRLocalAccountID = @"local";
static NSString *const RRLocalAccountEnabledKey = @"RRLocalAccountEnabled";
static NSString *const RRRetainedLocalSourcePrefix = @"RRRetainedLocalSource.";
static NSString *const RRSuccessfulSyncPrefix = @"RRSuccessfulSync.";
NSNotificationName const RRAccountsDidChangeNotification = @"RRAccountsDidChange";
NSNotificationName const RRAccountSyncPolicyDidChangeNotification = @"RRAccountSyncPolicyDidChange";
static NSString *const RRAccountSyncPolicyPrefix = @"RRAccountSyncPolicy.";
static NSString *const RRRemoteCredentialCleanupKey = @"RRRemoteCredentialCleanup";

static NSString *RRRetainedSourceFingerprint(NSURL *source)
{
    NSData *data = [source.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length || data.length > UINT32_MAX) return nil;
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
    NSMutableString *digest = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [digest appendFormat:@"%02x", (unsigned int)bytes[i]];
    return digest;
}

@interface RRAccountStore ()
+ (void)retryRemoteCredentialCleanupInContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults removeCredential:(BOOL (^)(NSString *, NSString *))removeCredential;
+ (BOOL)removeRemoteCredentialForKind:(NSString *)kind accountID:(NSString *)accountID;
+ (NSError *)remoteAccountUnavailableError;
@end

@implementation RRAccountStore

+ (NSString *)localAccountID
{
    return RRLocalAccountID;
}

+ (NSString *)createAdditionalLocalAccount:(NSError **)error
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)];
        return nil;
    }
    __block NSError *failure = nil;
    __block NSString *identifier = nil;
    [context performBlockAndWait:^{
        // No migration: keep the original `local` row and all its relationships unchanged.
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"kind == %@", @"local"];
        NSArray *existing = [context executeFetchRequest:request error:&failure];
        if (!existing) return;
        NSMutableSet<NSString *> *usedNames = [NSMutableSet set];
        for (NSManagedObject *item in existing) {
            NSString *name = [item valueForKey:@"displayName"];
            if (name.length) [usedNames addObject:name];
        }
        NSString *base = NSLocalizedString(@"reader.local-subscriptions", nil);
        NSUInteger number = 2;
        NSString *name = nil;
        do {
            name = [NSString stringWithFormat:@"%@ %lu", base, (unsigned long)number++];
        } while ([usedNames containsObject:name]);
        NSString *candidate = [@"local." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
        [account setValue:candidate forKey:@"uuid"];
        [account setValue:@"local" forKey:@"kind"];
        [account setValue:[NSDate date] forKey:@"createdAt"];
        [account setValue:name forKey:@"displayName"];
        if ([context save:&failure]) identifier = candidate;
        else [context rollback];
    }];
    if (error) *error = failure;
    if (identifier) {
        [self initializeSyncPolicyForNewAccountID:identifier];
        [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
    }
    return identifier;
}

+ (BOOL)isLocalAccountID:(NSString *)accountID
{
    if (!accountID.length) return NO;
    for (NSDictionary *account in [self accounts:nil]) {
        if ([account[@"id"] isEqualToString:accountID]) return [account[@"kind"] isEqualToString:@"local"];
    }
    return NO;
}

+ (NSString *)localRefreshKeyForAccountID:(NSString *)accountID
{
    if ([accountID isEqualToString:RRLocalAccountID]) return RRLocalLastRefreshKey;
    return [RRLocalLastRefreshKey stringByAppendingFormat:@".%@", accountID ?: @""];
}

+ (NSDate *)lastLocalRefreshDateForAccountID:(NSString *)accountID
{
    id value = [NSUserDefaults.standardUserDefaults objectForKey:[self localRefreshKeyForAccountID:accountID]];
    return [value isKindOfClass:NSDate.class] ? value : nil;
}

+ (void)recordLocalRefreshForAccountID:(NSString *)accountID
{
    if (accountID.length) [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:[self localRefreshKeyForAccountID:accountID]];
}

+ (BOOL)activateLocalAccount:(NSError **)error
{
    if (![self ensureLocalAccount:error]) return NO;
    if (![[[self visibleAccounts:nil] valueForKey:@"id"] containsObject:RRLocalAccountID]) {
        [self initializeSyncPolicyForNewAccountID:RRLocalAccountID];
    }
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:RRLocalAccountEnabledKey];
    [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
    return YES;
}

+ (void)importLocalOPMLAtURL:(NSURL *)URL completion:(void (^)(NSError *))completion
{
    [self importLocalOPMLAtURL:URL accountID:RRLocalAccountID completion:completion];
}

+ (void)importLocalOPMLAtURL:(NSURL *)URL accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        completion([self localFolderError:NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)]);
        return;
    }
    BOOL scoped = [URL startAccessingSecurityScopedResource];
    OPMLDocument *document = [[OPMLDocument alloc] initWithFileURL:URL];
    [document openWithCompletionHandler:^(BOOL opened) {
        if (!opened) {
            if (scoped) [URL stopAccessingSecurityScopedResource];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion([self localFolderError:NSLocalizedString(@"reader.couldnt-open-opml", nil)]);
            });
            return;
        }
        NSArray<OPMLOutline *> *outlines = document.outlines.copy;
        [document closeWithCompletionHandler:^(BOOL closed) {
            if (scoped) [URL stopAccessingSecurityScopedResource];
        }];
        [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{
            __block NSError *error = nil;
            __block BOOL imported = NO;
            [context performBlockAndWait:^{
                imported = [self importLocalOPMLOutlines:outlines accountID:accountID inContext:context error:&error];
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (imported) {
                    if ([accountID isEqualToString:RRLocalAccountID]) [NSUserDefaults.standardUserDefaults setBool:YES forKey:RRLocalAccountEnabledKey];
                    [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
                    [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
                }
                completion(error);
            });
        }];
    }];
}

+ (NSURL *)localSubscriptionURL:(NSString *)address
{
    NSString *trimmed = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return nil;
    NSURLComponents *URL = [NSURLComponents componentsWithString:trimmed];
    NSString *scheme = URL.scheme.lowercaseString;
    if (!URL.host.length || URL.user || URL.password ||
        !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) return nil;
    URL.scheme = scheme;
    URL.host = URL.host.lowercaseString;
    URL.fragment = nil;
    if (!URL.path.length) URL.path = @"/";
    return URL.URL;
}

// A declared feed URL (even empty) or a typed non-folder is not a category.
// Do not descend into link/include or malformed feed nodes as if they were groups.
+ (BOOL)isLocalOPMLFolderOutline:(OPMLOutline *)outline
{
    NSString *type = [outline.type stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    return outline.xmlUrl == nil && (!type.length || [type isEqualToString:@"folder"] || [type isEqualToString:@"category"]);
}

+ (void)collectLocalOPMLFeeds:(NSArray<OPMLOutline *> *)outlines folder:(NSString *)folder into:(NSMutableArray<NSDictionary *> *)feeds
{
    for (OPMLOutline *outline in outlines) {
        NSString *title = [(outline.title.length ? outline.title : outline.text) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *type = [outline.type stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        if ([type isEqualToString:@"link"] || [type isEqualToString:@"include"]) continue;
        NSURL *url = [self localSubscriptionURL:outline.xmlUrl];
        if (url) {
            NSURL *website = [self localSubscriptionURL:outline.htmlUrl];
            [feeds addObject:@{@"url": url, @"title": title.length ? title : url.host,
                               @"site": website.absoluteString ?: @"", @"folder": folder}];
        }
        if ([self isLocalOPMLFolderOutline:outline] && outline.subOutlines.count) {
            NSString *path = folder;
            if (title.length) path = folder.length ? [folder stringByAppendingFormat:@" / %@", title] : title;
            [self collectLocalOPMLFeeds:outline.subOutlines folder:path into:feeds];
        }
    }
}

+ (void)collectLocalOPMLFolders:(NSArray<OPMLOutline *> *)outlines
                          parent:(NSString *)parent
                            into:(NSMutableOrderedSet<NSString *> *)folderNames
{
    for (OPMLOutline *outline in outlines) {
        if (![self isLocalOPMLFolderOutline:outline]) continue;
        NSString *name = [(outline.title.length ? outline.title : outline.text) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *path = parent;
        if (name.length) {
            path = parent.length ? [parent stringByAppendingFormat:@" / %@", name] : name;
            [folderNames addObject:path];
        }
        if (outline.subOutlines.count) [self collectLocalOPMLFolders:outline.subOutlines parent:path into:folderNames];
    }
}

+ (BOOL)importLocalOPMLOutlines:(NSArray<OPMLOutline *> *)outlines inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    return [self importLocalOPMLOutlines:outlines accountID:RRLocalAccountID inContext:context error:error];
}

+ (BOOL)importLocalOPMLOutlines:(NSArray<OPMLOutline *> *)outlines accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSMutableOrderedSet<NSString *> *folderNames = [NSMutableOrderedSet orderedSet];
    [self collectLocalOPMLFeeds:outlines folder:@"" into:entries];
    [self collectLocalOPMLFolders:outlines parent:@"" into:folderNames];
    if (!entries.count && !folderNames.count) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.opml-has-no-subscriptions", nil)];
        return NO;
    }
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"local"];
    request.fetchLimit = 1;
    NSArray *accounts = [context executeFetchRequest:request error:error];
    if (!accounts) return NO;
    NSManagedObject *account = accounts.firstObject;
    if (!account) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.account-unavailable", nil)];
        return NO;
    }

    NSMutableDictionary<NSURL *, NSManagedObject *> *feeds = [NSMutableDictionary dictionary];
    NSInteger feedSort = 0;
    for (NSManagedObject *feed in [account valueForKey:@"feeds"]) {
        NSURL *url = [self localSubscriptionURL:[[feed valueForKey:@"url"] absoluteString]];
        if (url) feeds[url] = feed;
        feedSort = MAX(feedSort, [[feed valueForKey:@"sort"] integerValue] + 1);
    }
    NSMutableDictionary<NSString *, NSManagedObject *> *folders = [NSMutableDictionary dictionary];
    NSInteger folderSort = 0;
    for (NSManagedObject *folder in [account valueForKey:@"hubs"]) {
        NSString *name = [folder valueForKey:@"title"];
        if (name.length) folders[name] = folder;
        folderSort = MAX(folderSort, [[folder valueForKey:@"sort"] integerValue] + 1);
    }
    if (context.hasChanges && ![context save:error]) return NO;
    // Create folders before feeds so an exported empty folder survives import.
    for (NSString *name in folderNames) {
        if (folders[name]) continue;
        NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
        [folder setValuesForKeysWithDictionary:@{@"account": account, @"title": name, @"uuid": NSUUID.UUID.UUIDString, @"sort": @(folderSort++)}];
        folders[name] = folder;
    }
    for (NSDictionary *entry in entries) {
        NSURL *url = entry[@"url"];
        NSManagedObject *feed = feeds[url];
        if (!feed) {
            feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
            [feed setValuesForKeysWithDictionary:@{@"account": account, @"url": url, @"title": entry[@"title"], @"link": entry[@"site"],
                                                   @"sort": @(feedSort++), @"uuid": NSUUID.UUID.UUIDString,
                                                   @"uniqueIdentifier": NSProcessInfo.processInfo.globallyUniqueString}];
            feeds[url] = feed;
        }
        NSString *name = entry[@"folder"];
        if (!name.length) continue;
        NSManagedObject *folder = folders[name];
        if (!folder) {
            folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
            [folder setValuesForKeysWithDictionary:@{@"account": account, @"title": name, @"uuid": NSUUID.UUID.UUIDString, @"sort": @(folderSort++)}];
            folders[name] = folder;
        }
        [[folder mutableSetValueForKey:@"infos"] addObject:feed];
    }
    if ([context save:error]) return YES;
    [context rollback];
    return NO;
}

+ (NSString *)titleForAccount:(NSDictionary<NSString *,NSString *> *)account
{
    NSString *custom = [NSUserDefaults.standardUserDefaults stringForKey:[@"RRAccountTitle." stringByAppendingString:account[@"id"] ?: @""]];
    if (custom.length) return custom;
    NSString *kind = account[@"kind"];
    if ([kind isEqualToString:@"local"]) {
        if (![account[@"id"] isEqualToString:RRLocalAccountID] && [account[@"name"] length]) return account[@"name"];
        return NSLocalizedString(@"reader.local-subscriptions", nil);
    }
    return [kind isEqualToString:@"freshrss"] ? @"FreshRSS" : @"Feedbin";
}

+ (void)setTitle:(NSString *)title forAccountID:(NSString *)accountID
{
    if (!accountID.length) return;
    NSString *key = [@"RRAccountTitle." stringByAppendingString:accountID];
    if (title.length) [NSUserDefaults.standardUserDefaults setObject:title forKey:key];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
}

+ (void)initializeSyncPolicyForNewAccountID:(NSString *)accountID
{
    if (!accountID.length) return;
    NSString *key = [RRAccountSyncPolicyPrefix stringByAppendingString:accountID];
    if (![NSUserDefaults.standardUserDefaults objectForKey:key]) {
        [self setSyncPolicy:RRAccountSyncPolicyOnStart forAccountID:accountID];
    }
}

+ (RRAccountSyncPolicy)syncPolicyForAccountID:(NSString *)accountID
{
    if (!accountID.length) return RRAccountSyncPolicyManual;
    id value = [NSUserDefaults.standardUserDefaults objectForKey:[RRAccountSyncPolicyPrefix stringByAppendingString:accountID]];
    if (!value) return RRAccountSyncPolicyBackground;
    if (![value isKindOfClass:NSNumber.class]) return RRAccountSyncPolicyManual;
    if ([value isEqual:@(RRAccountSyncPolicyBackground)]) return RRAccountSyncPolicyBackground;
    if ([value isEqual:@(RRAccountSyncPolicyOnStart)]) return RRAccountSyncPolicyOnStart;
    return RRAccountSyncPolicyManual;
}

+ (void)setSyncPolicy:(RRAccountSyncPolicy)policy forAccountID:(NSString *)accountID
{
    if (!accountID.length || (policy != RRAccountSyncPolicyBackground && policy != RRAccountSyncPolicyOnStart && policy != RRAccountSyncPolicyManual)) return;
    if ([self syncPolicyForAccountID:accountID] == policy) return;
    [NSUserDefaults.standardUserDefaults setInteger:policy forKey:[RRAccountSyncPolicyPrefix stringByAppendingString:accountID]];
    [NSNotificationCenter.defaultCenter postNotificationName:RRAccountSyncPolicyDidChangeNotification object:nil];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)automaticRefreshAccountsFromAccounts:(NSArray<NSDictionary<NSString *, NSString *> *> *)accounts background:(BOOL)background
{
    NSMutableArray *eligible = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *account in accounts) {
        NSString *kind = account[@"kind"];
        NSString *accountID = account[@"id"];
        if (!accountID.length || ![@[@"local", @"freshrss", @"feedbin"] containsObject:kind ?: @""]) continue;
        if (RRAccountSyncPolicyAllowsAutomaticRefresh([self syncPolicyForAccountID:accountID], background)) [eligible addObject:account];
    }
    return eligible.copy;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)automaticRefreshAccountsInBackground:(BOOL)background error:(NSError **)error
{
    if (![NSManagedObjectContext MR_rootSavingContext]) {
        if (error) *error = [NSError errorWithDomain:@"RRAccountStore" code:4 userInfo:nil];
        return @[];
    }
    NSError *failure = nil;
    NSArray *accounts = [self visibleAccounts:&failure];
    if (error) *error = failure;
    return failure ? @[] : [self automaticRefreshAccountsFromAccounts:accounts background:background];
}

+ (BOOL)marksReadOnScrollForAccountID:(NSString *)accountID
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSNumber *preference = accountID.length ? [defaults objectForKey:[@"RRMarkReadOnScroll." stringByAppendingString:accountID]] : nil;
    return preference ? preference.boolValue : [defaults boolForKey:@"RRMarkReadOnScroll"];
}

+ (void)setMarksReadOnScroll:(BOOL)enabled forAccountID:(NSString *)accountID
{
    NSString *key = accountID.length ? [@"RRMarkReadOnScroll." stringByAppendingString:accountID] : @"RRMarkReadOnScroll";
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:key];
}

+ (BOOL)ensureLocalAccount:(NSError **)error
{
    return [self ensureLocalAccount:error reconcileExternalState:YES];
}

+ (BOOL)ensureLocalAccount:(NSError **)error reconcileExternalState:(BOOL)reconcileExternalState
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        if (error) *error = [NSError errorWithDomain:@"RRAccountStore" code:1 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)}];
        return NO;
    }
    __block NSError *resultError = nil;
    __block BOOL hasLocalSubscriptions = NO;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", RRLocalAccountID];
        request.fetchLimit = 1;
        NSManagedObject *local = [[context executeFetchRequest:request error:&resultError] firstObject];
        if (resultError) return;
        if (!local) {
            local = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            [local setValue:RRLocalAccountID forKey:@"uuid"];
            [local setValue:@"local" forKey:@"kind"];
            [local setValue:@"本地" forKey:@"displayName"];
            [local setValue:[NSDate date] forKey:@"createdAt"];
        }
        for (NSString *entity in @[@"EntityFeedInfo", @"EntityHub"]) {
            NSFetchRequest *orphans = [NSFetchRequest fetchRequestWithEntityName:entity];
            orphans.predicate = [NSPredicate predicateWithFormat:@"account == nil"];
            NSArray *objects = [context executeFetchRequest:orphans error:&resultError];
            if (resultError) return;
            for (NSManagedObject *object in objects) {
                [object setValue:local forKey:@"account"];
            }
        }
        hasLocalSubscriptions = [[local valueForKey:@"feeds"] count] || [[local valueForKey:@"hubs"] count];
        if (context.hasChanges) [context save:&resultError];
        if (!resultError && reconcileExternalState) [self retryRemoteCredentialCleanupInContext:context defaults:NSUserDefaults.standardUserDefaults removeCredential:^BOOL(NSString *kind, NSString *accountID) {
            return [self removeRemoteCredentialForKind:kind accountID:accountID];
        }];
    }];
    if (!resultError && hasLocalSubscriptions && reconcileExternalState) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:RRLocalAccountEnabledKey];
    }
    if (error) *error = resultError;
    return resultError == nil;
}

+ (NSArray<NSDictionary<NSString *,NSString *> *> *)accounts:(NSError **)error
{
    return [self accountsIncludingUnusedLocal:YES error:error];
}

+ (NSArray<NSDictionary<NSString *,NSString *> *> *)visibleAccounts:(NSError **)error
{
    BOOL enabled = [NSUserDefaults.standardUserDefaults boolForKey:RRLocalAccountEnabledKey];
    return [self accountsIncludingUnusedLocal:enabled error:error];
}

+ (NSArray<NSDictionary<NSString *,NSString *> *> *)accountsIncludingUnusedLocal:(BOOL)includeLocal error:(NSError **)error
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) return @[];
    __block NSArray *result = @[];
    __block NSError *resultError = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES]];
        NSArray<NSManagedObject *> *objects = [context executeFetchRequest:request error:&resultError];
        if (resultError) return;
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:objects.count];
        for (NSManagedObject *object in objects) {
            BOOL isLocal = [[object valueForKey:@"uuid"] isEqualToString:RRLocalAccountID];
            if (isLocal && !includeLocal && ![[object valueForKey:@"feeds"] count] && ![[object valueForKey:@"hubs"] count]) continue;
            [items addObject:@{@"id": [object valueForKey:@"uuid"] ?: @"",
                               @"kind": [object valueForKey:@"kind"] ?: @"",
                               @"name": [object valueForKey:@"displayName"] ?: @"",
                               @"baseURL": [object valueForKey:@"baseURL"] ?: @""}];
        }
        result = items.copy;
    }];
    if (error) *error = resultError;
    return result;
}

// All cleanup records contain only a local UUID and service kind, never credentials.
+ (void)setCredentialCleanupForAccountID:(NSString *)accountID kind:(NSString *)kind defaults:(NSUserDefaults *)defaults
{
    NSMutableDictionary *pending = [[defaults dictionaryForKey:RRRemoteCredentialCleanupKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (kind) pending[accountID] = kind;
    else [pending removeObjectForKey:accountID];
    if (pending.count) [defaults setObject:pending forKey:RRRemoteCredentialCleanupKey];
    else [defaults removeObjectForKey:RRRemoteCredentialCleanupKey];
}

+ (BOOL)removeRemoteCredentialForKind:(NSString *)kind accountID:(NSString *)accountID
{
    if ([kind isEqualToString:@"freshrss"]) return [RRFreshRSSService removeStoredCredentialsForAccountID:accountID];
    if ([kind isEqualToString:@"feedbin"]) return [RRFeedbinService removeStoredCredentialsForAccountID:accountID];
    return NO;
}

// Run on the same context queue as account creation/deletion. Never delete credentials for a live account.
+ (void)retryRemoteCredentialCleanupInContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults removeCredential:(BOOL (^)(NSString *, NSString *))removeCredential
{
    NSDictionary *pending = [defaults dictionaryForKey:RRRemoteCredentialCleanupKey];
    for (NSString *accountID in pending) {
        NSString *kind = pending[accountID];
        if (![accountID isKindOfClass:NSString.class] || !accountID.length ||
            !([kind isEqual:@"feedbin"] || [kind isEqual:@"freshrss"])) continue;
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", accountID];
        NSError *error = nil;
        NSUInteger count = [context countForFetchRequest:request error:&error];
        if (error || count == NSNotFound) continue;
        if (count > 0 || removeCredential(kind, accountID)) {
            [self setCredentialCleanupForAccountID:accountID kind:nil defaults:defaults];
        }
    }
}

+ (NSManagedObject *)remoteAccountForKind:(NSString *)kind name:(NSString *)name baseURL:(NSString *)baseURL inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [kind isEqualToString:@"feedbin"] ? [NSPredicate predicateWithFormat:@"kind == %@ AND displayName == %@", kind, name] :
        [NSPredicate predicateWithFormat:@"kind == %@ AND displayName == %@ AND baseURL == %@", kind, name, baseURL];
    request.fetchLimit = 2;
    NSArray *accounts = [context executeFetchRequest:request error:error];
    if (accounts.count > 1 || (accounts.count == 1 && ![[accounts.firstObject valueForKey:@"uuid"] length])) {
        if (error) *error = [self remoteAccountUnavailableError];
        return nil;
    }
    return accounts.firstObject;
}

+ (NSError *)remoteAccountUnavailableError
{
    return [NSError errorWithDomain:@"RRAccountStore" code:3 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.account-unavailable", nil)}];
}

+ (NSString *)remoteAccountIDForKind:(NSString *)kind name:(NSString *)name baseURL:(NSString *)baseURL inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    __block NSError *failure = nil;
    __block NSString *identifier = nil;
    [context performBlockAndWait:^{
        identifier = [[self remoteAccountForKind:kind name:name baseURL:baseURL inContext:context error:&failure] valueForKey:@"uuid"];
    }];
    if (error) *error = failure;
    return identifier;
}

+ (NSString *)commitRemoteAccountKind:(NSString *)kind name:(NSString *)name baseURL:(NSString *)baseURL expectedAccountID:(NSString *)expectedAccountID inContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults storeCredential:(BOOL (^)(NSString *))storeCredential removeCredential:(BOOL (^)(NSString *))removeCredential error:(NSError **)error
{
    __block NSError *failure = nil;
    __block NSString *identifier = nil;
    [context performBlockAndWait:^{
        NSManagedObject *account = [self remoteAccountForKind:kind name:name baseURL:baseURL inContext:context error:&failure];
        if (failure) return;
        NSString *currentID = [account valueForKey:@"uuid"];
        if (currentID != expectedAccountID && ![currentID isEqualToString:expectedAccountID]) {
            failure = [self remoteAccountUnavailableError];
            return;
        }
        // Do not roll back unrelated pre-existing edits when a new account save fails.
        if (context.hasChanges && ![context save:&failure]) return;
        NSString *candidate = currentID ?: NSUUID.UUID.UUIDString;
        if (!account) [self setCredentialCleanupForAccountID:candidate kind:kind defaults:defaults];
        if (!storeCredential(candidate)) {
            failure = [NSError errorWithDomain:@"RRAccountStore" code:6 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString([kind isEqualToString:@"feedbin"] ? @"reader.couldnt-save-the-password-to-keychain" : @"reader.couldnt-save-the-sign-in-token-to-keychain", nil)}];
            if (!account && removeCredential(candidate)) [self setCredentialCleanupForAccountID:candidate kind:nil defaults:defaults];
            return;
        }
        if (!account) {
            account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            [account setValuesForKeysWithDictionary:@{@"uuid":candidate, @"kind":kind, @"displayName":name, @"baseURL":baseURL, @"createdAt":NSDate.date}];
            if (![context save:&failure]) {
                [context rollback];
                if (removeCredential(candidate)) [self setCredentialCleanupForAccountID:candidate kind:nil defaults:defaults];
                return;
            }
        }
        [self setCredentialCleanupForAccountID:candidate kind:nil defaults:defaults];
        identifier = candidate;
    }];
    if (error) *error = failure;
    return identifier;
}

+ (NSString *)deleteOnlineAccountWithID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    return [self deleteAccountDataWithID:accountID kinds:@[@"freshrss", @"feedbin"] inContext:context error:error];
}

+ (NSString *)deleteAccountDataWithID:(NSString *)accountID kinds:(NSArray<NSString *> *)kinds inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind IN %@", accountID, kinds];
    request.fetchLimit = 1;
    NSArray *accounts = [context executeFetchRequest:request error:error];
    if (!accounts) return nil;
    NSManagedObject *account = accounts.firstObject;
    if (!account) {
        if (error) *error = [NSError errorWithDomain:@"RRAccountStore" code:3 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.account-unavailable", nil)}];
        return nil;
    }
    NSString *kind = [account valueForKey:@"kind"];
    request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    request.predicate = [NSPredicate predicateWithFormat:@"feed.account == %@ OR (feed == nil AND retainedAccountID == %@)", account, accountID];
    NSArray *articles = [context executeFetchRequest:request error:error];
    if (!articles) return nil;
    request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
    request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@", accountID];
    NSArray *actions = [context executeFetchRequest:request error:error];
    if (!actions) return nil;
    if (context.hasChanges && ![context save:error]) return nil;

    for (NSManagedObject *article in articles) [context deleteObject:article];
    for (NSManagedObject *action in actions) [context deleteObject:action];
    for (NSManagedObject *feed in [[account valueForKey:@"feeds"] allObjects]) [context deleteObject:feed];
    for (NSManagedObject *hub in [[account valueForKey:@"hubs"] allObjects]) [context deleteObject:hub];
    // Keep the seed row for direct imports and upgrades from older versions.
    if (![accountID isEqualToString:RRLocalAccountID] || ![kind isEqualToString:@"local"]) [context deleteObject:account];
    if ([context save:error]) return kind;
    [context rollback];
    return nil;
}

+ (NSString *)deleteOnlineAccountAndCredentialWithID:(NSString *)accountID inContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults removeCredential:(BOOL (^)(NSString *, NSString *))removeCredential error:(NSError **)error
{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind IN %@", accountID, (@[@"feedbin", @"freshrss"])];
    NSArray *accounts = [context executeFetchRequest:request error:error];
    if (!accounts) return nil;
    if (accounts.count != 1) {
        if (error) *error = [self remoteAccountUnavailableError];
        return nil;
    }
    NSString *kind = [accounts.firstObject valueForKey:@"kind"];
    // Record intent before deleting the row; recovery always checks that no live UUID remains.
    [self setCredentialCleanupForAccountID:accountID kind:kind defaults:defaults];
    if (![self deleteOnlineAccountWithID:accountID inContext:context error:error]) {
        [self setCredentialCleanupForAccountID:accountID kind:nil defaults:defaults];
        return nil;
    }
    if (removeCredential(kind, accountID)) {
        [self setCredentialCleanupForAccountID:accountID kind:nil defaults:defaults];
    } else if (error) {
        *error = [NSError errorWithDomain:@"RRAccountStore" code:5 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.the-account-was-removed-from-reader-but-its-keychain-credentials", nil)}];
    }
    return kind;
}

+ (void)removeAccountWithID:(NSString *)accountID completion:(void (^)(BOOL, NSError *))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        completion(NO, [NSError errorWithDomain:@"RRAccountStore" code:4 userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"reader.couldnt-open-the-local-database-2", nil)}]);
        return;
    }
    BOOL local = [self isLocalAccountID:accountID];
    dispatch_block_t remove = ^{
        NSError *error = nil;
        NSString *kind = local ? [self deleteAccountDataWithID:accountID kinds:@[@"local"] inContext:context error:&error] :
            [self deleteOnlineAccountAndCredentialWithID:accountID inContext:context defaults:NSUserDefaults.standardUserDefaults removeCredential:^BOOL(NSString *serviceKind, NSString *identifier) {
                return [self removeRemoteCredentialForKind:serviceKind accountID:identifier];
            } error:&error];
        if (kind) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            if (local) {
                if ([accountID isEqualToString:RRLocalAccountID]) [defaults removeObjectForKey:RRLocalAccountEnabledKey];
                [defaults removeObjectForKey:[self localRefreshKeyForAccountID:accountID]];
            }
            [self setTitle:@"" forAccountID:accountID];
            [defaults removeObjectForKey:[@"RRMarkReadOnScroll." stringByAppendingString:accountID]];
            [defaults removeObjectForKey:[RRSuccessfulSyncPrefix stringByAppendingString:accountID]];
            [defaults removeObjectForKey:[RRAccountSyncPolicyPrefix stringByAppendingString:accountID]];
            if ([[defaults stringForKey:@"RRSelectedAccountID"] isEqualToString:accountID]) {
                [defaults removeObjectForKey:@"RRSelectedAccountID"];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (kind) [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
            completion(kind != nil, error);
        });
    };
    if (local) {
        [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{ [context performBlockAndWait:remove]; }];
    } else {
        [context performBlock:remove];
    }
}

+ (NSDate *)lastSyncDateForAccountID:(NSString *)accountID
{
    if (!accountID.length) return nil;
    id date = [NSUserDefaults.standardUserDefaults objectForKey:[RRSuccessfulSyncPrefix stringByAppendingString:accountID]];
    return [date isKindOfClass:NSDate.class] ? date : nil;
}

+ (BOOL)hasImportedDataForAccountID:(NSString *)accountID
{
    if (!accountID.length) return NO;
    if ([self lastSyncDateForAccountID:accountID]) return YES;
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    __block BOOL imported = NO;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", accountID];
        request.fetchLimit = 1;
        NSManagedObject *account = [[context executeFetchRequest:request error:nil] firstObject];
        imported = [account valueForKey:@"lastSyncAt"] != nil || [[account valueForKey:@"feeds"] count] > 0;
    }];
    return imported;
}

+ (void)recordSuccessfulSyncForAccountID:(NSString *)accountID
{
    [self recordSuccessfulSyncForAccountID:accountID inContext:[NSManagedObjectContext MR_rootSavingContext]];
}

+ (void)recordSuccessfulSyncForAccountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context
{
    if (!accountID.length || !context) return;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
        request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind IN %@", accountID, @[@"freshrss", @"feedbin"]];
        request.fetchLimit = 1;
        if ([[context executeFetchRequest:request error:nil] firstObject]) {
            [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:[RRSuccessfulSyncPrefix stringByAppendingString:accountID]];
        }
    }];
}

+ (void)assignLocalAccountIfNeeded:(NSManagedObject *)object
{
    if (![object.entity.relationshipsByName objectForKey:@"account"] || [object valueForKey:@"account"]) return;
    NSManagedObjectContext *context = object.managedObjectContext;
    if (!context) return;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", RRLocalAccountID];
    request.fetchLimit = 1;
    NSManagedObject *local = [[context executeFetchRequest:request error:nil] firstObject];
    if (local) [object setValue:local forKey:@"account"];
}

+ (NSError *)localFolderError:(NSString *)message
{
    return [NSError errorWithDomain:@"RRAccountStore" code:2 userInfo:@{NSLocalizedDescriptionKey: message}];
}

+ (NSManagedObject *)localFeedWithID:(NSManagedObjectID *)feedID context:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSManagedObject *feed = [context existingObjectWithID:feedID error:error];
    if (!feed) return nil;
    if (![feed.entity.name isEqualToString:@"EntityFeedInfo"] || ![[feed valueForKeyPath:@"account.kind"] isEqualToString:@"local"]) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.this-folder-can-only-be-managed-in-its-local-account", nil)];
        return nil;
    }
    return feed;
}

+ (BOOL)storeLocalSubscription:(MWFeedInfo *)info folder:(NSString *)name inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    return [self storeLocalSubscription:info folder:name accountID:RRLocalAccountID inContext:context error:error];
}

+ (BOOL)storeLocalSubscription:(MWFeedInfo *)info folder:(NSString *)name accountID:(NSString *)accountID inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSURL *url = [self localSubscriptionURL:info.url.absoluteString];
    if (!url) { if (error) *error = [self localFolderError:NSLocalizedString(@"reader.no-rss-feed-found", nil)]; return NO; }
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"];
    request.predicate = [NSPredicate predicateWithFormat:@"uuid == %@ AND kind == %@", accountID, @"local"];
    NSArray *accounts = [context executeFetchRequest:request error:error];
    NSManagedObject *account = accounts.firstObject;
    if (!account) { if (error && !*error) *error = [self localFolderError:NSLocalizedString(@"reader.account-unavailable", nil)]; return NO; }
    if (context.hasChanges && ![context save:error]) return NO;
    NSManagedObject *feed = nil;
    NSInteger nextSort = 0;
    for (NSManagedObject *candidate in [account valueForKey:@"feeds"]) {
        if ([[self localSubscriptionURL:[[candidate valueForKey:@"url"] absoluteString]] isEqual:url]) feed = candidate;
        nextSort = MAX(nextSort, [[candidate valueForKey:@"sort"] integerValue] + 1);
    }
    if (!feed) {
        feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"uniqueIdentifier": NSProcessInfo.processInfo.globallyUniqueString, @"account": account, @"url": url, @"title": info.title.length ? info.title : url.host, @"sort": @(nextSort)}];
        for (NSString *key in @[@"summary", @"link", @"language", @"managingEditor", @"ttl", @"copyright", @"generator", @"icon"]) {
            id value = [info valueForKey:key]; if (value) [feed setValue:value forKey:key];
        }
        NSDate *updated = info.lastBuildDate ?: info.pubDate;
        [feed setValue:updated forKey:@"updateDate"];
        [feed setValue:@(info.ttl.length > 0) forKey:@"usettl"];
        [feed setValue:@(updated && updated.timeIntervalSinceNow > -3 * 86400) forKey:@"useautoupdate"];
        [feed setValue:@NO forKey:@"usesafari"];
    }
    if (name.length) {
        NSManagedObject *folder = nil; NSInteger sort = 0;
        for (NSManagedObject *candidate in [account valueForKey:@"hubs"]) {
            if ([[candidate valueForKey:@"title"] isEqual:name]) folder = candidate;
            sort = MAX(sort, [[candidate valueForKey:@"sort"] integerValue] + 1);
        }
        if (!folder) {
            folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
            [folder setValuesForKeysWithDictionary:@{@"uuid": NSUUID.UUID.UUIDString, @"account": account, @"title": name, @"sort": @(sort)}];
        }
        [[folder mutableSetValueForKey:@"infos"] addObject:feed];
    }
    if ([context save:error]) return YES;
    [context rollback]; return NO;
}

+ (void)subscribeLocalFeed:(MWFeedInfo *)info folder:(NSString *)folder completion:(void (^)(NSError *))completion
{
    [self subscribeLocalFeed:info folder:folder accountID:RRLocalAccountID completion:completion];
}

+ (void)subscribeLocalFeed:(MWFeedInfo *)info folder:(NSString *)folder accountID:(NSString *)accountID completion:(void (^)(NSError *))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) { completion([self localFolderError:NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)]); return; }
    [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{
        [context performBlockAndWait:^{
            NSError *error = nil;
            BOOL saved = [self storeLocalSubscription:info folder:folder accountID:accountID inContext:context error:&error];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (saved) {
                    if ([accountID isEqualToString:RRLocalAccountID]) [NSUserDefaults.standardUserDefaults setBool:YES forKey:RRLocalAccountEnabledKey];
                    [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
                }
                completion(saved ? nil : (error ?: [self localFolderError:NSLocalizedString(@"reader.couldnt-add-the-subscription", nil)]));
            });
        }];
    }];
}

+ (NSManagedObject *)reattachLocalArticleWithIdentifier:(NSString *)identifier link:(NSString *)link toFeed:(NSManagedObject *)feed inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSString *accountID = [feed valueForKeyPath:@"account.uuid"];
    if (![[feed valueForKeyPath:@"account.kind"] isEqualToString:@"local"] || !accountID.length || !link.length) return nil;
    NSURL *source = [self localSubscriptionURL:[[feed valueForKey:@"url"] absoluteString]];
    NSString *fingerprint = RRRetainedSourceFingerprint(source);
    if (!fingerprint) return nil;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    request.predicate = [NSPredicate predicateWithFormat:@"feed == nil AND retainedAccountID == %@ AND link == %@ AND (liked == YES OR readlater == YES)", accountID, link];
    NSArray *matches = [context executeFetchRequest:request error:error];
    NSMutableArray *eligible = [NSMutableArray array];
    for (NSManagedObject *article in matches) {
        NSString *uuid = [article valueForKey:@"uuid"];
        if (!uuid.length) continue;
        NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:[RRRetainedLocalSourcePrefix stringByAppendingString:uuid]];
        if (![stored isEqual:fingerprint]) continue;
        NSString *oldIdentifier = [article valueForKey:@"identifier"];
        if ((oldIdentifier.length || identifier.length) && ![oldIdentifier isEqual:identifier]) continue;
        [eligible addObject:article];
    }
    if (eligible.count != 1) return nil;
    NSManagedObject *article = eligible.firstObject;
    [article setValue:feed forKey:@"feed"];
    [article setValue:nil forKey:@"retainedAccountID"];
    [article setValue:nil forKey:@"retainedFeedTitle"];
    return article;
}

+ (void)unsubscribeLocalFeedID:(NSManagedObjectID *)feedID completion:(void (^)(NSError *))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        completion([self localFolderError:NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)]);
        return;
    }
    [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{
        __block NSError *error = nil;
        [context performBlockAndWait:^{
            [self deleteLocalFeedID:feedID inContext:context error:&error];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!error) [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
            completion(error);
        });
    }];
}

+ (void)retainSavedArticle:(NSManagedObject *)article fromFeed:(NSManagedObject *)feed
{
    [article setValue:[feed valueForKeyPath:@"account.uuid"] forKey:@"retainedAccountID"];
    [article setValue:[feed valueForKey:@"title"] forKey:@"retainedFeedTitle"];
    [article setValue:nil forKey:@"feed"];
}

+ (BOOL)deleteLocalFeedID:(NSManagedObjectID *)feedID inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    NSManagedObject *feed = [self localFeedWithID:feedID context:context error:error];
    if (!feed || (context.hasChanges && ![context save:error])) return NO;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    request.predicate = [NSPredicate predicateWithFormat:@"feed == %@", feed];
    NSArray<NSManagedObject *> *articles = [context executeFetchRequest:request error:error];
    if (!articles) return NO;
    NSURL *source = [self localSubscriptionURL:[[feed valueForKey:@"url"] absoluteString]];
    NSMutableArray<NSString *> *savedIDs = [NSMutableArray array];
    for (NSManagedObject *article in articles) {
        if ([[article valueForKey:@"liked"] boolValue] || [[article valueForKey:@"readlater"] boolValue]) {
            NSString *uuid = [article valueForKey:@"uuid"];
            if (uuid.length) [savedIDs addObject:uuid];
            [self retainSavedArticle:article fromFeed:feed];
        } else [context deleteObject:article];
    }
    [context deleteObject:feed];
    if ([context save:error]) {
        // Optional matching evidence, never a prerequisite for reading the preserved article.
        // If unavailable after a crash, do not guess the original source or merge records.
        NSString *fingerprint = RRRetainedSourceFingerprint(source);
        for (NSString *uuid in savedIDs) {
            NSString *key = [RRRetainedLocalSourcePrefix stringByAppendingString:uuid];
            if (fingerprint) [NSUserDefaults.standardUserDefaults setObject:fingerprint forKey:key];
            else [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        }
        return YES;
    }
    [context rollback];
    return NO;
}

+ (BOOL)editLocalFeedID:(NSManagedObjectID *)feedID title:(NSString *)title folders:(NSSet<NSString *> *)names error:(NSError **)error
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context || !title.length) { if (error) *error = [self localFolderError:NSLocalizedString(@"reader.couldnt-complete-the-action", nil)]; return NO; }
    __block NSError *failure = nil;
    [context performBlockAndWait:^{
        NSManagedObject *feed = [self localFeedWithID:feedID context:context error:&failure];
        if (!feed) return;
        NSManagedObject *account = [feed valueForKey:@"account"];
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
        request.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
        NSArray *hubs = [context executeFetchRequest:request error:&failure];
        if (!hubs) return;
        NSMutableSet *selected = [NSMutableSet set];
        for (NSString *name in names) {
            NSManagedObject *hub = nil;
            for (NSManagedObject *candidate in hubs) if ([[candidate valueForKey:@"title"] isEqualToString:name]) { hub = candidate; break; }
            if (!hub) {
                hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
                [hub setValue:account forKey:@"account"];
                [hub setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
                [hub setValue:name forKey:@"title"];
            }
            [selected addObject:hub];
        }
        [feed setValue:title forKey:@"title"];
        [feed setValue:selected forKey:@"hub"];
        if (![context save:&failure]) [context rollback];
    }];
    if (error) *error = failure;
    return !failure;
}


+ (BOOL)changeLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID title:(NSString *)title remove:(BOOL)remove inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    if (!folderID || !accountID.length || !context || (!remove && (!title.length || title.length > 100))) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.enter-a-folder-name", nil)];
        return NO;
    }
    __block NSError *failure = nil;
    [context performBlockAndWait:^{
        NSManagedObject *folder = [context existingObjectWithID:folderID error:&failure];
        if (!folder || failure) return;
        if (![folder.entity.name isEqualToString:@"EntityHub"] ||
            ![[folder valueForKeyPath:@"account.uuid"] isEqualToString:accountID] ||
            ![[folder valueForKeyPath:@"account.kind"] isEqualToString:@"local"]) {
            failure = [self localFolderError:NSLocalizedString(@"reader.this-folder-doesnt-belong-to-the-current-local-account", nil)];
            return;
        }
        if (!remove) {
            NSString *current = [folder valueForKey:@"title"];
            if ([current isEqualToString:title]) return;
            NSFetchRequest *duplicates = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
            duplicates.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@ AND title =[c] %@", accountID, title];
            NSArray *matches = [context executeFetchRequest:duplicates error:&failure];
            if (failure) return;
            for (NSManagedObject *candidate in matches) {
                if (candidate != folder) {
                    failure = [self localFolderError:NSLocalizedString(@"reader.folder.duplicate", nil)];
                    return;
                }
            }
            [folder setValue:title forKey:@"title"];
        } else {
            // Model 7's EntityHub.infos deletion rule is Nullify: never delete feeds/articles.
            [context deleteObject:folder];
        }
        if (context.hasChanges && ![context save:&failure]) [context rollback];
    }];
    if (error) *error = failure;
    return failure == nil;
}

+ (BOOL)renameLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID title:(NSString *)title error:(NSError **)error
{
    NSString *trimmed = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [self changeLocalFolderID:folderID accountID:accountID title:trimmed remove:NO inContext:[NSManagedObjectContext MR_rootSavingContext] error:error];
}

+ (BOOL)deleteLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID error:(NSError **)error
{
    return [self changeLocalFolderID:folderID accountID:accountID title:nil remove:YES inContext:[NSManagedObjectContext MR_rootSavingContext] error:error];
}

+ (BOOL)applyRemoteFeedID:(NSString *)feedID accountID:(NSString *)accountID kind:(NSString *)kind title:(NSString *)title folders:(NSDictionary<NSString *, NSString *> *)folders error:(NSError **)error
{
    return [self applyRemoteFeedID:feedID accountID:accountID kind:kind title:title folders:folders inContext:[NSManagedObjectContext MR_rootSavingContext] error:error];
}

+ (BOOL)applyRemoteFeedID:(NSString *)feedID accountID:(NSString *)accountID kind:(NSString *)kind title:(NSString *)title folders:(NSDictionary<NSString *, NSString *> *)folders inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    if (!context || !feedID.length || !accountID.length || !kind.length) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.local-database-unavailable", nil)];
        return NO;
    }
    __block NSError *failure = nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
        request.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@ AND account.kind == %@ AND remoteID == %@", accountID, kind, feedID];
        request.fetchLimit = 2;
        NSArray *feeds = [context executeFetchRequest:request error:&failure];
        if (failure) return;
        if (feeds.count != 1) { failure = [self localFolderError:NSLocalizedString(@"reader.account-unavailable", nil)]; return; }
        NSManagedObject *feed = feeds.firstObject;
        NSManagedObject *account = [feed valueForKey:@"account"];
        if (folders) {
            NSFetchRequest *hubsRequest = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
            hubsRequest.predicate = [NSPredicate predicateWithFormat:@"account == %@", account];
            NSArray *hubs = [context executeFetchRequest:hubsRequest error:&failure];
            if (failure) return;
            NSMutableDictionary *byID = [NSMutableDictionary dictionary];
            for (NSManagedObject *hub in hubs) if ([hub valueForKey:@"uuid"]) byID[[hub valueForKey:@"uuid"]] = hub;
            NSMutableSet *selected = [NSMutableSet set];
            for (NSString *hubID in folders) {
                NSManagedObject *hub = byID[hubID];
                if (!hub) {
                    hub = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
                    [hub setValue:account forKey:@"account"];
                    [hub setValue:hubID forKey:@"uuid"];
                }
                [hub setValue:folders[hubID] forKey:@"title"];
                [selected addObject:hub];
            }
            [feed setValue:selected forKey:@"hub"];
        }
        if (title) [feed setValue:title forKey:@"title"];
        if (context.hasChanges && ![context save:&failure]) [context rollback];
    }];
    if (error) *error = failure;
    return failure == nil;
}

+ (NSString *)addLocalFeedID:(NSManagedObjectID *)feedID toFolderNamed:(NSString *)name error:(NSError **)error
{
    NSString *title = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context || !title.length) {
        if (error) *error = [self localFolderError:context ? NSLocalizedString(@"reader.enter-a-folder-name", nil) : NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)];
        return nil;
    }
    __block NSError *resultError = nil;
    __block NSString *folderUUID = nil;
    [context performBlockAndWait:^{
        NSManagedObject *feed = [self localFeedWithID:feedID context:context error:&resultError];
        if (!feed) return;
        NSManagedObject *account = [feed valueForKey:@"account"];
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityHub"];
        request.predicate = [NSPredicate predicateWithFormat:@"account == %@ AND title == %@", account, title];
        request.fetchLimit = 1;
        NSManagedObject *folder = [[context executeFetchRequest:request error:&resultError] firstObject];
        if (resultError) return;
        BOOL created = !folder;
        if (created) {
            folder = [NSEntityDescription insertNewObjectForEntityForName:@"EntityHub" inManagedObjectContext:context];
            [folder setValue:account forKey:@"account"];
            [folder setValue:title forKey:@"title"];
        }
        NSString *previousUUID = [folder valueForKey:@"uuid"];
        NSString *uuid = previousUUID.length ? previousUUID : NSUUID.UUID.UUIDString;
        if (!previousUUID.length) [folder setValue:uuid forKey:@"uuid"];
        NSMutableSet *members = [folder mutableSetValueForKey:@"infos"];
        BOOL alreadyIncluded = [members containsObject:feed];
        if (!alreadyIncluded) [members addObject:feed];
        if ((created || !alreadyIncluded || !previousUUID.length) && ![context save:&resultError]) {
            if (created) [context deleteObject:folder];
            else {
                if (!alreadyIncluded) [members removeObject:feed];
                if (!previousUUID.length) [folder setValue:previousUUID forKey:@"uuid"];
            }
            return;
        }
        folderUUID = uuid;
    }];
    if (error) *error = resultError;
    return folderUUID;
}

+ (BOOL)removeLocalFeedID:(NSManagedObjectID *)feedID fromFolderID:(NSManagedObjectID *)folderID error:(NSError **)error
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        if (error) *error = [self localFolderError:NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)];
        return NO;
    }
    __block NSError *resultError = nil;
    [context performBlockAndWait:^{
        NSManagedObject *feed = [self localFeedWithID:feedID context:context error:&resultError];
        if (!feed) return;
        NSManagedObject *folder = [context existingObjectWithID:folderID error:&resultError];
        if (!folder) return;
        if (![folder.entity.name isEqualToString:@"EntityHub"] ||
            ![[folder valueForKey:@"account"] isEqual:[feed valueForKey:@"account"]]) {
            resultError = [self localFolderError:NSLocalizedString(@"reader.this-folder-doesnt-belong-to-the-current-local-account", nil)];
            return;
        }
        NSMutableSet *members = [folder mutableSetValueForKey:@"infos"];
        if (![members containsObject:feed]) return;
        [members removeObject:feed];
        if (![context save:&resultError]) [members addObject:feed];
    }];
    if (error) *error = resultError;
    return !resultError;
}

+ (BOOL)removeMissingFeedsForAccount:(NSManagedObject *)account keptRemoteIDs:(NSSet<NSString *> *)remoteIDs error:(NSError **)error
{
    NSManagedObjectContext *context = account.managedObjectContext;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    request.predicate = [NSPredicate predicateWithFormat:@"account == %@ AND remoteID != nil", account];
    NSArray<NSManagedObject *> *feeds = [context executeFetchRequest:request error:error];
    if (!feeds) return NO;
    NSMutableArray<NSManagedObject *> *feedsToDelete = [NSMutableArray array];
    NSMutableArray<NSManagedObject *> *articlesToDelete = [NSMutableArray array];
    NSMutableArray<NSManagedObject *> *articlesToRetain = [NSMutableArray array];
    for (NSManagedObject *feed in feeds) {
        if ([remoteIDs containsObject:[feed valueForKey:@"remoteID"]]) continue;
        request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = [NSPredicate predicateWithFormat:@"feed == %@", feed];
        NSArray<NSManagedObject *> *articles = [context executeFetchRequest:request error:error];
        if (!articles) return NO;
        for (NSManagedObject *article in articles) {
            if ([[article valueForKey:@"liked"] boolValue] || [[article valueForKey:@"readlater"] boolValue]) {
                [articlesToRetain addObject:article];
            } else {
                [articlesToDelete addObject:article];
            }
        }
        [feedsToDelete addObject:feed];
    }
    // A missing subscription is not an acknowledgement of any queued article mutation.
    for (NSManagedObject *article in articlesToRetain) [self retainSavedArticle:article fromFeed:[article valueForKey:@"feed"]];
    for (NSManagedObject *article in articlesToDelete) [context deleteObject:article];
    for (NSManagedObject *feed in feedsToDelete) [context deleteObject:feed];
    return YES;
}

@end
