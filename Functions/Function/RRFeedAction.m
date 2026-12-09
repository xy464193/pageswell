//
//  RRFeedAction.m
//  rework-reader
//
//  Created by 张超 on 2019/2/25.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRReaderPresentation.h"
#import "RRFeedAction.h"
#import "../CoreData/RRNumericState.h"
@import SQLite3;
#import "../CoreData/RRNumericStateSQL.h"
#import "../CoreData/RRNumericAuthoritySQL.h"
#import "../CoreData/RRLegacyNumericImport.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <errno.h>
#import "../Custom/RRInternalDiagnostics.h"

#import "../CoreData/RRPendingActionStore.h"
#import "../CoreData/RRAccountStore.h"
#import "../Custom/RPDataNotificationCenter.h"
#import "RRCoreDataModel.h"
#import "RPDataManager.h"
#import "RRFeedArticleModel.h"
@import oc_base;
@import ui_base;
@import oc_string;
@import SDWebImage;
@import RegexKitLite;
//@import Fork_MWFeedParser;
#import "MWFeedInfo.h"
#import "MWFeedItem.h"
@import MagicalRecord;
@import WebKit;
#import "EntityFeedArticle+CoreDataProperties.h"

// Kept in this existing compilation unit to avoid editing the user's signing project.
// The authority stores typed numeric values under hashed keys, not feed URLs.
static NSString *RRNumericDigest(NSString *key)
{
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || data.length > UINT32_MAX) return nil;
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
    NSMutableString *digest = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(bytes); i++) [digest appendFormat:@"%02x", (unsigned int)bytes[i]];
    return digest;
}

static int RRLegacyCollect(void *context,const uint8_t *key,size_t keyLength,const uint8_t *value,size_t valueLength)
{
    NSMutableDictionary *records = (__bridge NSMutableDictionary *)context;
    if (memchr(key, 0, keyLength)) return 0;
    NSString *name = [[NSString alloc] initWithBytes:key length:keyLength encoding:NSUTF8StringEncoding];
    if (!name.length) return 0;
    if (valueLength) records[name] = [NSData dataWithBytes:value length:valueLength];
    else [records removeObjectForKey:name];
    return 1;
}

static NSURL *RRLegacyImportFailure(NSError **error, NSInteger code)
{
    if (error) *error = [NSError errorWithDomain:@"Pageswell.LegacyNumericImport" code:code userInfo:nil];
    return nil;
}

@interface RRNumericState ()
@property (nonatomic, strong, nullable) RRNumericAuthority *authority;
@property (nonatomic, strong, nullable) NSError *startupError;
@property (nonatomic, readwrite) BOOL authoritySelected;
@property (nonatomic, strong, nullable) NSError *sortReconciliationError;
@property (nonatomic, readwrite) BOOL sortReconciliationCompleted;
@end

// lstat distinguishes absence from inaccessible paths and rejects symlinks.
// Only private app sandbox directories are supported; no shared writers.
static int RRNumericPathKind(NSURL *url, struct stat *out)
{
    if (!url.isFileURL || !url.fileSystemRepresentation) return -1;
    struct stat st;
    if (lstat(url.fileSystemRepresentation, &st) != 0) return errno == ENOENT ? 0 : -1;
    if (out) *out = st;
    return S_ISDIR(st.st_mode) ? 2 : S_ISREG(st.st_mode) ? 1 : -1;
}
static NSString * const RRNumericSelectionDirectory = @"PageswellNumericAuthority-v1";
static NSString * const RRNumericSelectionPreference = @"PageswellNumericAuthoritySelectedV1";
static NSError *RRNumericStartupError(NSInteger code)
{
    return [NSError errorWithDomain:@"Pageswell.NumericStartup" code:code userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.numeric-storage-unavailable",nil)}];
}
static BOOL RRNumericStartupFail(NSError **error, NSInteger code)
{
    if (error) *error = RRNumericStartupError(code);
    return NO;
}
static NSURL *RRNumericSupport(void)
{
    return [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].lastObject;
}
@implementation RRNumericState
+ (void)prepareSharedStateForLaunch
{
    (void)[self sharedState];
}
+ (BOOL)prepareSharedStateForLaunchWithError:(NSError **)error
{
    RRNumericState *state = [self sharedState];
    if (error) *error = state.startupError;
    return state.authority != nil;
}
+ (instancetype)sharedState
{
    static RRNumericState *state;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *support = RRNumericSupport();
        NSError *error = nil;
        NSURL *active = [support URLByAppendingPathComponent:RRNumericSelectionDirectory isDirectory:YES];
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
        // Production has one authority. Never open the legacy SDK to recover old files.
        if ([NSUserDefaults.standardUserDefaults boolForKey:RRNumericSelectionPreference] && RRNumericPathKind(active,NULL) != 2) {
            error = RRNumericStartupError(10);
        } else {
            state = [self openOrMigrateAuthorityUnderSupport:support legacyDirectory:[documents URLByAppendingPathComponent:@"mmkv" isDirectory:YES] error:&error];
        }
        if (state) [NSUserDefaults.standardUserDefaults setBool:YES forKey:RRNumericSelectionPreference];
        else {
            state = [self new];
            state.authoritySelected = YES;
            state.startupError = error ?: RRNumericStartupError(11);
        }
        PWDiagnosticsRecord(@"numeric_state",state.authority ? @"authority_opened" : @"authority_blocked",@{@"error_code":@(error.code)});
    });
    return state;
}
+ (instancetype)openOrMigrateAuthorityUnderSupport:(NSURL *)support legacyDirectory:(NSURL *)legacyDirectory error:(NSError **)error
{
    if (error) *error = nil;
    if (!support.isFileURL || !legacyDirectory.isFileURL) { RRNumericStartupFail(error,1); return nil; }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *active = [support URLByAppendingPathComponent:RRNumericSelectionDirectory isDirectory:YES];
    NSURL *live = [active URLByAppendingPathComponent:@"Numeric.sqlite"];
    int activeKind = RRNumericPathKind(active,NULL);
    if (activeKind == 0) {
        int supportKind = RRNumericPathKind(support,NULL);
        if ((supportKind == 0 && ![fm createDirectoryAtURL:support withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication} error:error]) || RRNumericPathKind(support,NULL) != 2) { RRNumericStartupFail(error,2); return nil; }
        int legacyKind = RRNumericPathKind(legacyDirectory,NULL);
        if (legacyKind != 0 && legacyKind != 2) { RRNumericStartupFail(error,3); return nil; }
        if (legacyKind == 2) {
            NSArray *names = [fm contentsOfDirectoryAtPath:legacyDirectory.path error:error];
            NSSet *supported = [NSSet setWithArray:@[@"mmkv.default", @"mmkv.default.crc"]];
            if (!names || ![[NSSet setWithArray:names] isSubsetOfSet:supported]) { RRNumericStartupFail(error,16); return nil; }
        }
        NSURL *source = [legacyDirectory URLByAppendingPathComponent:@"mmkv.default"];
        NSURL *meta = [legacyDirectory URLByAppendingPathComponent:@"mmkv.default.crc"];
        struct stat dataStat, metaStat;
        int sourceKind = RRNumericPathKind(source,&dataStat), metaKind = RRNumericPathKind(meta,&metaStat);
        NSData *data = nil, *metadata = nil;
        if (sourceKind == 0 && metaKind == 0) {
            // No default-store history. Named stores are not part of this migration.
            uint8_t blank[4] = {0}, header[28] = {0}; header[4]=1;
            data = [NSData dataWithBytes:blank length:sizeof(blank)];
            metadata = [NSData dataWithBytes:header length:sizeof(header)];
        } else if (sourceKind == 1 && metaKind == 1 && dataStat.st_size >= 4 && dataStat.st_size <= RRLegacyMaxBytes && metaStat.st_size >= 28 && metaStat.st_size <= RRLegacyMaxBytes) {
            data = [NSData dataWithContentsOfURL:source options:0 error:error];
            metadata = [NSData dataWithContentsOfURL:meta options:0 error:error];
            if (data.length != (NSUInteger)dataStat.st_size || metadata.length != (NSUInteger)metaStat.st_size) { RRNumericStartupFail(error,4); return nil; }
            // An SDK-created but never written default store can have version 0.
            // Accept only the all-zero logical header, without modifying source bytes.
            uint8_t zero[28] = {0};
            if (RRLegacyLE32(data.bytes)==0 && memcmp(metadata.bytes,zero,sizeof(zero))==0) {
                NSMutableData *normalized = [metadata mutableCopy];
                ((uint8_t *)normalized.mutableBytes)[4]=1; metadata=normalized;
            }
        } else { RRNumericStartupFail(error,5); return nil; }
        // App-owned default store is unencrypted by the audited legacy call chain.
        // This must execute before any SDK open or numeric business access.
        NSURL *candidate = [self importUnencryptedLegacyData:data metadata:metadata intoNewCandidateUnder:support error:error];
        if (!candidate) return nil;
        NSURL *stage = candidate.URLByDeletingLastPathComponent;
        BOOL activated = NO;
        NSError *activationError = nil;
        @autoreleasepool {
            RRNumericAuthority *prepared = [RRNumericAuthority activateImportedCandidateAtURL:candidate error:&activationError];
            activated = prepared != nil;
        }
        if (!activated) { if (error) *error = activationError; [fm removeItemAtURL:stage error:nil]; return nil; }
        // Same-volume publication: a crash before rename leaves the old source intact;
        // after rename the fixed selection directory is the only authority.
        if (RRNumericPathKind(active,NULL)!=0 || ![fm moveItemAtURL:stage toURL:active error:error]) {
            [fm removeItemAtURL:stage error:nil]; RRNumericStartupFail(error,6); return nil;
        }
    } else if (activeKind != 2) { RRNumericStartupFail(error,7); return nil; }
    RRNumericAuthority *authority = [RRNumericAuthority openAtURL:live error:error];
    if (!authority) return nil;
    RRNumericState *state = [self new];
    state.authoritySelected = YES;
    state.authority = authority;
    return state;
}
// Input bytes are supplied by the caller from a stopped/isolated source. Never open
// the legacy files through the SDK (its CRC recovery can mutate the original).
+ (NSURL *)importUnencryptedLegacyData:(NSData *)data metadata:(NSData *)metadata
                 intoNewCandidateUnder:(NSURL *)parent error:(NSError **)error
{
    if (error) *error = nil;
    if (!parent.isFileURL || data.length > RRLegacyMaxBytes || metadata.length > RRLegacyMaxBytes) return RRLegacyImportFailure(error, 1);
    NSMutableDictionary<NSString *, NSData *> *records = [NSMutableDictionary dictionary];
    NSData *input = [data copy], *crc = [metadata copy];
    if (!RRLegacyRead(input.bytes,input.length,crc.bytes,crc.length,RRLegacyCollect,(__bridge void *)records)) return RRLegacyImportFailure(error, 2);
    // Validate only final live values: overwritten entries and tombstones are historical.
    NSMutableDictionary<NSString *, NSNumber *> *values = [NSMutableDictionary dictionary];
    for (NSString *key in records) {
        NSData *raw = records[key];
        int kind = RRNumericKind(key.UTF8String);
        int64_t integer = 0; double real = 0;
        if (kind == RRNumericInteger && RRLegacyInteger(raw.bytes,raw.length,&integer)) values[key] = @(integer);
        else if (kind == RRNumericFloat && RRLegacyFloat(raw.bytes,raw.length,&real)) values[key] = @(real);
        else return RRLegacyImportFailure(error, 3);
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *directory = [parent URLByAppendingPathComponent:[@"NumericImport-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSDictionary *protection = @{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication};
    // Parent must already exist; never replace a live store or another candidate.
    if ([fm fileExistsAtPath:directory.path] || ![fm createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:protection error:nil]) return RRLegacyImportFailure(error, 4);
    NSURL *url = [directory URLByAppendingPathComponent:@"Numeric.sqlite"];
    sqlite3 *db = NULL;
    int rc = [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil] ? sqlite3_open_v2(url.fileSystemRepresentation,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL) : SQLITE_CANTOPEN;
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL;",NULL,NULL,NULL);
    if (rc == SQLITE_OK) rc = RRNumericSchema(db);
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL);
    for (NSString *key in values) {
        if (rc != SQLITE_OK) break;
        int kind = RRNumericKind(key.UTF8String);
        NSString *digest = RRNumericDigest(key);
        NSNumber *value = values[key];
        rc = digest ? RRNumericPut(db,digest.UTF8String,kind,kind == RRNumericInteger ? value.longLongValue : 0,kind == RRNumericFloat ? value.doubleValue : 0) : SQLITE_MISUSE;
        int64_t integer = 0; double real = 0;
        if (rc == SQLITE_OK) rc = RRNumericGet(db,digest.UTF8String,kind,&integer,&real);
        if (rc == SQLITE_OK && (kind == RRNumericInteger ? integer != value.longLongValue : real != value.doubleValue)) rc = SQLITE_MISMATCH;
    }
    if (rc == SQLITE_OK) {
        sqlite3_stmt *count = NULL;
        rc = sqlite3_prepare_v2(db,"SELECT count(*) FROM numeric_state_v1",-1,&count,NULL);
        if (rc == SQLITE_OK && (sqlite3_step(count) != SQLITE_ROW || sqlite3_column_int64(count,0) != (int64_t)values.count)) rc = SQLITE_MISMATCH;
        int end = sqlite3_finalize(count);
        if (rc == SQLITE_OK) rc = end;
    }
    if (rc == SQLITE_OK) rc = RRNumericAuthoritySeal(db,(int64_t)values.count);
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"COMMIT",NULL,NULL,NULL);
    if (rc == SQLITE_OK) {
        sqlite3_stmt *check = NULL;
        rc = sqlite3_prepare_v2(db,"PRAGMA integrity_check",-1,&check,NULL);
        if (rc == SQLITE_OK) {
            int step = sqlite3_step(check);
            const unsigned char *result = step == SQLITE_ROW ? sqlite3_column_text(check,0) : NULL;
            if (!result || strcmp((const char *)result,"ok") || sqlite3_step(check) != SQLITE_DONE) rc = SQLITE_CORRUPT;
        }
        int end = sqlite3_finalize(check);
        if (rc == SQLITE_OK) rc = end;
    }
    if (db && rc != SQLITE_OK) sqlite3_exec(db,"ROLLBACK",NULL,NULL,NULL);
    if (db) { int end = sqlite3_close(db); if (rc == SQLITE_OK) rc = end; }
    NSArray *files = [fm contentsOfDirectoryAtPath:directory.path error:nil];
    if (rc != SQLITE_OK || ![files isEqualToArray:@[@"Numeric.sqlite"]] || ![fm setAttributes:protection ofItemAtPath:url.path error:nil]) {
        [fm removeItemAtURL:directory error:nil];
        return RRLegacyImportFailure(error, 5);
    }
    return url;
}

- (BOOL)readValueForKey:(NSString *)key value:(NSNumber **)value error:(NSError **)error
{
    if (!value) return RRNumericStartupFail(error,12);
    *value = nil;
    if (!self.authority) { if (error) *error = self.startupError ?: RRNumericStartupError(11); return NO; }
    return [self.authority readValueForKey:key value:value error:error];
}
+ (void)reconcileSelectedSortCountersInContext:(NSManagedObjectContext *)context
{
    NSError *error = nil;
    BOOL ok = [[self sharedState] reconcileSortCountersInContext:context error:&error];
    PWDiagnosticsRecord(@"numeric_state",ok ? @"sort_reconciled" : @"sort_reconciliation_blocked",@{@"error_code":@(error.code)});
}
- (BOOL)reconcileSortCountersInContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    // Do not hold the numeric-state monitor while entering the Core Data queue.
    // This is a startup barrier, not a live reconciliation of concurrent writers.
    @synchronized(self) { self.sortReconciliationCompleted = NO; self.sortReconciliationError = RRNumericStartupError(15); }
    NSArray<NSString *> *names = @[@"EntityFeedArticle", @"EntityFeedInfo", @"EntityFeedStyle", @"EntityHub"];
    NSMutableDictionary<NSString *, NSNumber *> *floors = [NSMutableDictionary dictionary];
    __block NSError *failure = nil;
    if (!context) failure = RRNumericStartupError(15);
    [context performBlockAndWait:^{
        NSPersistentStoreCoordinator *coordinator = context.persistentStoreCoordinator;
        if (!coordinator.persistentStores.count) { failure = RRNumericStartupError(15); return; }
        for (NSString *name in names) {
            NSEntityDescription *entity = coordinator.managedObjectModel.entitiesByName[name];
            if (entity.attributesByName[@"sort"].attributeType != NSInteger32AttributeType) { failure = RRNumericStartupError(15); return; }
            NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:name];
            request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"sort" ascending:NO]];
            request.fetchLimit = 1;
            request.includesPendingChanges = YES;
            NSArray *rows = [context executeFetchRequest:request error:&failure];
            if (!rows) { if (!failure) failure = RRNumericStartupError(15); return; }
            NSNumber *maximum = [rows.firstObject valueForKey:@"sort"];
            int64_t floor = maximum ? MAX(INT64_C(0), maximum.longLongValue + 1) : 0;
            floors[[@"IDX_" stringByAppendingString:name.uppercaseString]] = @(floor);
        }
    }];
    @synchronized(self) {
        if (!failure && (!self.authoritySelected || !self.authority || floors.count != names.count)) failure = self.startupError ?: RRNumericStartupError(15);
        // Every committed change is monotonic. A partial failure blocks allocations;
        // retrying at next startup cannot lower an already raised counter.
        if (!failure) for (NSString *key in floors) {
            NSNumber *prior = nil;
            if (![self.authority readValueForKey:key value:&prior error:&failure]) { if (!failure) failure = RRNumericStartupError(15); break; }
            if (prior.longLongValue < 0) { failure = RRNumericStartupError(15); break; }
            if (floors[key].longLongValue > prior.longLongValue && ![self.authority writeInteger:floors[key].longLongValue forKey:key error:&failure]) { if (!failure) failure = RRNumericStartupError(15); break; }
        }
        self.sortReconciliationError = failure;
        self.sortReconciliationCompleted = failure == nil;
        if (error) *error = failure;
        return failure == nil;
    }
}
- (BOOL)reserveSortForKey:(NSString *)key value:(int32_t *)value error:(NSError **)error
{
    @synchronized(self) {
        if (!self.authoritySelected || !value || ![key hasPrefix:@"IDX_"]) return RRNumericStartupFail(error,13);
        if (self.sortReconciliationError) { if (error) *error = self.sortReconciliationError; return NO; }
        NSNumber *previous = nil;
        if (![self readValueForKey:key value:&previous error:error]) return NO;
        int64_t next = previous.longLongValue;
        if (next < 0 || next > INT32_MAX) return RRNumericStartupFail(error,14);
        if (![self.authority writeInteger:next+1 forKey:key error:error]) return NO;
        *value = (int32_t)next;
        return YES;
    }
}
- (NSInteger)integerForKey:(NSString *)key
{
    NSNumber *value = nil; NSError *error = nil;
    if (![self readValueForKey:key value:&value error:&error]) PWDiagnosticsRecord(@"numeric_state",@"read_failed",@{@"error_code":@(error.code)});
    return value.integerValue;
}
- (double)floatForKey:(NSString *)key
{
    NSNumber *value = nil; NSError *error = nil;
    if (![self readValueForKey:key value:&value error:&error]) PWDiagnosticsRecord(@"numeric_state",@"read_failed",@{@"error_code":@(error.code)});
    return value.doubleValue;
}
- (BOOL)writeInteger:(int64_t)value forKey:(NSString *)key error:(NSError **)error
{
    @synchronized(self) {
        if (!self.authority) { if (error) *error = self.startupError ?: RRNumericStartupError(11); return NO; }
        return [self.authority writeInteger:value forKey:key error:error];
    }
}
- (BOOL)writeFloat:(double)value forKey:(NSString *)key error:(NSError **)error
{
    @synchronized(self) {
        if (!self.authority) { if (error) *error = self.startupError ?: RRNumericStartupError(11); return NO; }
        return [self.authority writeFloat:value forKey:key error:error];
    }
}
- (void)setInteger:(NSInteger)value forKey:(NSString *)key
{
    NSError *error = nil;
    if (![self writeInteger:value forKey:key error:&error]) PWDiagnosticsRecord(@"numeric_state",@"write_failed",@{@"error_code":@(error.code)});
}
- (void)setFloat:(double)value forKey:(NSString *)key
{
    NSError *error = nil;
    if (![self writeFloat:value forKey:key error:&error]) PWDiagnosticsRecord(@"numeric_state",@"write_failed",@{@"error_code":@(error.code)});
}
@end

static BOOL RRNumericAuthorityResult(int rc, NSError **error)
{
    if (error) *error = rc == SQLITE_OK ? nil : [NSError errorWithDomain:@"Pageswell.NumericAuthority" code:rc userInfo:nil];
    return rc == SQLITE_OK;
}

@interface RRNumericAuthority ()
@property (nonatomic, assign) sqlite3 *database;
- (instancetype)initWithDatabase:(sqlite3 *)database;
@end

@implementation RRNumericAuthority
- (instancetype)initWithDatabase:(sqlite3 *)database
{
    self = [super init];
    if (self) _database = database;
    return self;
}
- (void)dealloc { if (_database) sqlite3_close(_database); }
+ (instancetype)openURL:(NSURL *)url activate:(BOOL)activate error:(NSError **)error
{
    NSNumber *regular = nil, *symlink = nil;
    if (!url.isFileURL || ![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] || !regular.boolValue ||
        ![url getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:nil] || symlink.boolValue) {
        RRNumericAuthorityResult(SQLITE_CANTOPEN,error); return nil;
    }
    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(url.fileSystemRepresentation,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_FULLMUTEX,NULL);
    if (rc == SQLITE_OK && sqlite3_db_readonly(db,"main") != 0) rc = SQLITE_READONLY;
    if (rc == SQLITE_OK) rc = sqlite3_busy_timeout(db,250);
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"PRAGMA synchronous=FULL",NULL,NULL,NULL);
    // The candidate was excluded as rebuildable data. An authority must not
    // inherit that exclusion. Callers must provide a dedicated local directory.
    if (rc == SQLITE_OK && activate) rc = RRNumericAuthorityCheck(db,1);
    if (rc == SQLITE_OK && activate && ![url.URLByDeletingLastPathComponent setResourceValue:@NO forKey:NSURLIsExcludedFromBackupKey error:nil]) rc = SQLITE_IOERR;
    if (rc == SQLITE_OK) rc = activate ? RRNumericAuthorityActivate(db) : RRNumericAuthorityCheck(db,2);
    if (!RRNumericAuthorityResult(rc,error)) { if (db) sqlite3_close(db); return nil; }
    return [[self alloc] initWithDatabase:db];
}
+ (instancetype)activateImportedCandidateAtURL:(NSURL *)url error:(NSError **)error { return [self openURL:url activate:YES error:error]; }
+ (instancetype)openAtURL:(NSURL *)url error:(NSError **)error { return [self openURL:url activate:NO error:error]; }
- (BOOL)readValueForKey:(NSString *)key value:(NSNumber **)value error:(NSError **)error
{
    @synchronized(self) {
        if (!value) return RRNumericAuthorityResult(SQLITE_MISUSE,error);
        *value = nil;
        int kind = RRNumericKind(key.UTF8String);
        NSString *digest = RRNumericDigest(key);
        if (!kind || !digest) return RRNumericAuthorityResult(SQLITE_MISUSE,error);
        int64_t integer = 0; double real = 0;
        int rc = RRNumericGet(self.database,digest.UTF8String,kind,&integer,&real);
        if (rc == SQLITE_NOTFOUND) return RRNumericAuthorityResult(SQLITE_OK,error);
        if (rc != SQLITE_OK) return RRNumericAuthorityResult(rc,error);
        *value = kind == RRNumericInteger ? @(integer) : @(real);
        return RRNumericAuthorityResult(SQLITE_OK,error);
    }
}
- (BOOL)writeInteger:(int64_t)value forKey:(NSString *)key error:(NSError **)error
{
    @synchronized(self) {
        NSString *digest = RRNumericDigest(key);
        if (!digest || RRNumericKind(key.UTF8String)!=RRNumericInteger) return RRNumericAuthorityResult(SQLITE_MISUSE,error);
        return RRNumericAuthorityResult(RRNumericPut(self.database,digest.UTF8String,RRNumericInteger,value,0),error);
    }
}
- (BOOL)writeFloat:(double)value forKey:(NSString *)key error:(NSError **)error
{
    @synchronized(self) {
        NSString *digest = RRNumericDigest(key);
        if (!digest || RRNumericKind(key.UTF8String)!=RRNumericFloat) return RRNumericAuthorityResult(SQLITE_MISUSE,error);
        return RRNumericAuthorityResult(RRNumericPut(self.database,digest.UTF8String,RRNumericFloat,0,(float)value),error);
    }
}
@end

@implementation RRFeedAction

+ (void)markFeedAsEnable:(BOOL)enable feedUUID:(NSString *)uuid
{
    NSDictionary* kv = @{@"lastUpdateResult":@(enable)};
    [[RPDataManager sharedManager] updateClass:@"EntityFeedInfo" queryKey:@"uuid" queryValue:uuid keysAndValues:kv modify:^id _Nonnull(id  _Nonnull key, id  _Nonnull value) {
        return value;
    } finish:^(__kindof NSManagedObject * _Nonnull obj, NSError * _Nonnull e) {
    }];
}



+ (void)commitArticleValues:(NSDictionary *)values uuid:(NSString *)uuid completion:(void (^)(NSError *))completion
{
    NSError *error=nil;
    BOOL saved=[RRPendingActionStore applyLocalValues:values toArticleUUID:uuid inContext:[NSManagedObjectContext MR_rootSavingContext] error:&error];
    dispatch_async(dispatch_get_main_queue(), ^{
        if(saved) {
            [[RPDataNotificationCenter defaultCenter] notificateWithEntityClass:@"EntityFeedArticle"];
            [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
        }
        if(completion) completion(error);
    });
}
+ (void)likeArticle:(BOOL)like withUUID:(NSString *)uuid block:(void (^)(NSError *))finished
{
    [self commitArticleValues:@{@"liked":@(like),@"likedTime":like?NSDate.date:NSNull.null} uuid:uuid completion:finished];
}
+ (void)readLaterArticle:(BOOL)readerLater withUUID:(NSString *)uuid block:(void (^)(NSError *))finished
{
    [self commitArticleValues:@{@"readlater":@(readerLater),@"readlatertime":readerLater?NSDate.date:NSNull.null} uuid:uuid completion:finished];
}
+ (void)setRead:(BOOL)read withUUID:(NSString *)uuid recordVisit:(BOOL)visit completion:(void (^)(NSError *))completion
{
    NSMutableDictionary *values=[@{@"readed":@(read)} mutableCopy];
    if(visit)values[@"lastread"]=NSDate.date;
    [self commitArticleValues:values uuid:uuid completion:completion];
}

+ (id)valueForModify:(id)key value:(id)value obj:(id)obj feed:(id)info {
    if ([key isEqualToString:@"date"] || [key isEqualToString:@"updateTime"]) {
              return [obj valueForKey:key];
          }
          
          if ([key isEqualToString:@"enclosures"]) {
              if (value) {
                  NSData* d =  [NSJSONSerialization dataWithJSONObject:value options:kNilOptions error:nil];
                  return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
              }
              return nil;
          }
          else if([key isEqualToString:@"categories"])
          {
              if ([value isKindOfClass:[NSArray class]]) {
                  return [(NSArray*)value componentsJoinedByString:@","];
              }
              return nil;
          }
          else if([key isEqualToString:@"feed"])
          {
              return info;
          }
          return value;
}

+ (void)_insert:(id)obj keys:(NSArray*)k feed:(EntityFeedInfo*)info context:(NSManagedObjectContext*)c
{
    [[RPDataManager sharedManager] insertClass:@"EntityFeedArticle" model:obj keys:k context:c modify:^id _Nonnull(id  _Nonnull key, id  _Nonnull value) {
        return [RRFeedAction valueForModify:key value:value obj:obj feed:info];
    } finish:^(__kindof NSManagedObject * _Nonnull obj, NSError * _Nonnull e) {
        
    }];
}

/// 重写文章插入方法，提速
+ (void)_insert_faster:(id)obj keys:(NSArray*)k feed:(EntityFeedInfo*)info context:(NSManagedObjectContext*)c
{
    EntityFeedArticle* article = [EntityFeedArticle MR_createEntityInContext:c];
    [k enumerateObjectsUsingBlock:^(id  _Nonnull key, NSUInteger idx, BOOL * _Nonnull stop) {
      id value = [obj valueForKey:key];
      id ov = [RRFeedAction valueForModify:key value:value obj:obj feed:[info MR_inContext:c]];
      [article setValue:ov forKey:key];
    }];
    article.uuid = [NSUUID UUID].UUIDString;
}

+ (BOOL)insertLocalArticleIfNeeded:(RRFeedArticleModel *)model keys:(NSArray *)keys feed:(EntityFeedInfo *)info context:(NSManagedObjectContext *)context
{
    if (!info) return NO;
    EntityFeedInfo *feed = [info MR_inContext:context];
    if (!feed || feed.isDeleted || ![[feed valueForKeyPath:@"account.kind"] isEqualToString:@"local"]) return NO;
    NSMutableArray *identity = [NSMutableArray array];
    if (model.identifier.length) [identity addObject:[NSPredicate predicateWithFormat:@"identifier == %@", model.identifier]];
    if (model.link.length) [identity addObject:[NSPredicate predicateWithFormat:@"link == %@", model.link]];
    if (!identity.count && model.title.length) [identity addObject:[NSPredicate predicateWithFormat:@"title == %@", model.title]];
    if (!identity.count) return NO;
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    request.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[[NSPredicate predicateWithFormat:@"feed == %@", feed], [NSCompoundPredicate orPredicateWithSubpredicates:identity]]];
    request.fetchLimit = 1;
    NSError *error = nil;
    NSArray *found = [context executeFetchRequest:request error:&error];
    if (!found || found.count) return NO;
    if ([RRAccountStore reattachLocalArticleWithIdentifier:model.identifier link:model.link toFeed:feed inContext:context error:&error]) return NO;
    if (error) return NO;
    [self _insert_faster:model keys:keys feed:feed context:context];
    return YES;
}

+ (NSInteger)exist:(id)obj feed:(EntityFeedInfo*)info;
{
    RRFeedArticleModel* m = obj;
    // FIXED: 这里很奇怪，判断条件顺序变化，会导致结果变化
    // 修改Predicate，优化重复判断条件
//    NSPredicate * p = [NSPredicate predicateWithFormat:@"(title = %@ or link = %@) and feed.uuid = %@",m.title,m.link,info.uuid];
    NSPredicate* p1  =[NSPredicate predicateWithFormat:@"title = %@",m.title];
    NSPredicate* p2  =[NSPredicate predicateWithFormat:@"link = %@",m.link];
    NSPredicate* p3  =[NSPredicate predicateWithFormat:@"identifier = %@",m.identifier];
    
    NSCompoundPredicate* c1 = m.identifier? [NSCompoundPredicate orPredicateWithSubpredicates:@[p1,p2,p3]]: [NSCompoundPredicate orPredicateWithSubpredicates:@[p1,p2]];
    
    
    NSPredicate* p4 = [NSPredicate predicateWithFormat:@"feed.uuid = %@",info.uuid];
    
    NSCompoundPredicate* c2 = [NSCompoundPredicate andPredicateWithSubpredicates:@[c1,p4]];
//    //NSLog(@"%@",c2);
    
    NSNumber* c = [[RPDataManager sharedManager] getCount:@"EntityFeedArticle" predicate:c2 key:nil value:nil sort:nil asc:YES];
    return [c integerValue];
}

+ (NSInteger)existFeed:(MWFeedInfo*)info
{
    NSPredicate* p = [NSPredicate predicateWithFormat:@"url = %@ AND (account.kind = %@ OR account = nil)",info.url,@"local"];
    NSNumber* c = [[RPDataManager sharedManager] getCount:@"EntityFeedInfo" predicate:p key:nil value:nil sort:nil asc:YES];
    return [c integerValue];
}


+ (void)preloadImages:(NSString *)uuid
{
    
}

+ (void)preloadImages_back:(NSString *)uuid
{
    EntityFeedArticle* a = [[RPDataManager sharedManager] getFirst:@"EntityFeedArticle" predicate:nil key:@"uuid" value:uuid sort:nil asc:YES];
    [[self class] preloadEntityImages:a];
}


+ (void)showCookie
{
    WKWebsiteDataStore* store = [WKWebsiteDataStore defaultDataStore];
    [store.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *  _Nonnull a) {
        [a enumerateObjectsUsingBlock:^(NSHTTPCookie * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            //NSLog(@"%@",obj);
        }];
    }];
}

+ (void)pre
{
//    WKWebsiteDataStore* store = [WKWebsiteDataStore defaultDataStore];
}

+ (void)preloadEntityImages:(EntityFeedArticle *)article
{
    
}

+ (void)preloadEntityImages_back:(EntityFeedArticle *)article
{
    NSString* temp = article.content.length>30?article.content:article.summary;
    NSArray* imgs = [temp componentsMatchedByRegex:@"(?<=<img).*?(?=\\>)"];
    [imgs enumerateObjectsUsingBlock:^(NSString*  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        NSString* url = [obj componentsMatchedByRegex:@"(?<=src=\").*?(?=\")"].firstObject;
        if (!url) {
            url = [obj componentsMatchedByRegex:@"(?<=data-original=\").*?(?=\")"].firstObject;
        }
//        ////NSLog(@"11 %@",url);
        if ([url hasPrefix:@"//"]) {
            url = [@"http:" stringByAppendingString:url];
        }
        [[SDWebImageManager sharedManager] loadImageWithURL:[NSURL URLWithString:url] options:SDWebImageLowPriority progress:^(NSInteger receivedSize, NSInteger expectedSize, NSURL * _Nullable targetURL) {
            
        } completed:^(UIImage * _Nullable image, NSData * _Nullable data, NSError * _Nullable error, SDImageCacheType cacheType, BOOL finished, NSURL * _Nullable imageURL) {
            
        }];
    }];
}

+ (void)insertArticle:(NSArray*)article withFeed:(EntityFeedInfo*)info finish:(void (^)(NSUInteger))finish
{
    NSArray* copy = [article copy];
    @try {
        article = [[self class] removeSame:article];
    } @catch (NSException *exception) {
        article = copy;
    } @finally {
        
    }
     __block NSUInteger c = 0;
    [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
       [article enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
           NSMutableArray* ps = [[obj ob_propertys] mutableCopy];
           [ps removeObject:@"feedEntity"];
           [ps removeObject:@"retainedFeedTitle"];
           if ([RRFeedAction insertLocalArticleIfNeeded:obj keys:ps feed:info context:localContext]) c++;
       }];
    } completion:^(BOOL contextDidSave, NSError * _Nullable error) {
        if (finish) {
            finish(c);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
        });
    }];
    ////NSLog(@"一共增加%ld篇文章",c);
}

+ (void)insertFeedInfo:(MWFeedInfo*)info finish:(void (^)(void))finish
{
    NSInteger count = [[self class] existFeed:info];
    if(count > 0)
    {
        if (finish) {
            finish();
        }
    }
    else {
        NSMutableDictionary* d = [NSMutableDictionary dictionary];
        [[info ob_propertys] enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            id value = [info valueForKey:obj];
            if (value) {
                [d setObject:value forKey:obj];
            }
        }];
        if ([d valueForKey:@"ttl"]) {
            [d setValue:@(YES) forKey:@"usettl"];
        }
        else
        {
            [d setValue:@(NO) forKey:@"usettl"];
        }
        NSDate* ddate = [d valueForKey:@"lastBuildDate"];
        if (ddate) {
//            //NSLog(@"%@",@([ddate timeIntervalSinceNow]));
            if ([ddate timeIntervalSinceNow] > -3600*24*3) {
                [d setObject:@(YES) forKey:@"useautoupdate"];
            }
            else {
                [d setObject:@(NO) forKey:@"useautoupdate"];
            }
        }
        else {
            [d setObject:@(NO) forKey:@"useautoupdate"];
        }
        [d setObject:@(NO) forKey:@"usesafari"];
        NSDate* ddd = [d valueForKey:@"lastBuildDate"]?[d valueForKey:@"lastBuildDate"]:[d valueForKey:@"pubDate"];
        if (ddd) {
            [d setObject:ddd forKey:@"updateDate"];
        }
        [d removeObjectForKey:@"lastBuildDate"];
        [d removeObjectForKey:@"pubDate"];
        [[RPDataManager sharedManager] insertClass:@"EntityFeedInfo" keysAndValues:d modify:^id _Nonnull(id  _Nonnull key, id  _Nonnull value) {
            return value;
        } finish:^(__kindof NSManagedObject * _Nonnull obj, NSError * _Nonnull e) {
            if (finish) {
                finish();
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                 [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
             });
        }];
    }
}

+ (void)insertArticle:(NSArray*)article finish:(void (^)(NSUInteger))finish
{
//    //NSLog(@"Before %@",@(article.count));
    NSArray* copy = [article copy];
    @try {
        article = [[self class] removeSame:article];
    } @catch (NSException *exception) {
        article = copy;
    } @finally {
        
    }
    __block NSUInteger c = 0;
//    //NSLog(@"After %@",@(article.count));
    [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
        
        [article enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
          NSMutableArray* ps = [[obj ob_propertys] mutableCopy];
          id info = [obj valueForKey:@"feedEntity"];
          [ps removeObject:@"feedEntity"];
          [ps removeObject:@"retainedFeedTitle"];
          if ([RRFeedAction insertLocalArticleIfNeeded:obj keys:ps feed:info context:localContext]) c++;
        }];
             
    } completion:^(BOOL contextDidSave, NSError * _Nullable error) {
        if (finish) {
             finish(c);
         }
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
        });
    }];
    ////NSLog(@"一共增加%ld篇文章",c);
}

//插入数据库前先做一次排重
+ (NSArray*)removeSame:(NSArray*)article
{
    NSMutableDictionary* d = [NSMutableDictionary dictionaryWithCapacity:10];
    article = [article filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(EntityFeedArticle*  _Nullable evaluatedObject, NSDictionary<NSString *,id> * _Nullable bindings) {
//        //NSLog(@"%@",evaluatedObject);
//        //NSLog(@"%@",bindings);
        NSString* title = evaluatedObject.title?evaluatedObject.title:@"";
        if (!evaluatedObject.link) {
            //NSLog(@"No link %@ %@",evaluatedObject.title,evaluatedObject.feed);
        }
        NSString* key = [title stringByAppendingString:evaluatedObject.link?evaluatedObject.link:@""]._md5String;
        if (!key) {
            return NO;
        }
        if (d[key]) {
            return NO;
        }
        d[key] = @(1);
        return YES;
    }]];
    return article;
}

+ (void)markArticlesReadMatchingPredicate:(NSPredicate *)predicate completion:(void (^)(NSUInteger, NSError *))completion
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(0, [NSError errorWithDomain:@"RRPendingAction" code:2 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action", nil)}]); });
        return;
    }
    [context performBlock:^{
        NSUInteger count = 0;
        NSError *error = nil;
        BOOL saved = [RRPendingActionStore markArticlesReadMatchingPredicate:predicate inContext:context count:&count error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (saved && count) {
                [[RPDataNotificationCenter defaultCenter] notificateWithEntityClass:@"EntityFeedArticle"];
                [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil];
            }
            completion(count, error);
        });
    }];
}

+ (void)readArticle:(NSString *)articleUUID
{
    [[self class] readArticle:articleUUID onlyMark:NO];
}

+ (void)readArticle:(NSString *)articleUUID onlyMark:(BOOL)onlymark
{
    [self setRead:YES withUUID:articleUUID recordVisit:!onlymark completion:nil];
}

+ (BOOL)recordArticle:(NSString*)articleUUID position:(CGFloat)position
{
    if (!articleUUID.length) return NO;
    NSError *error = nil;
    BOOL ok = [[RRNumericState sharedState] writeFloat:position forKey:[@"POS_" stringByAppendingString:articleUUID] error:&error];
    if (!ok) PWDiagnosticsRecord(@"numeric_state",@"position_write_failed",@{@"error_code":@(error.code)});
    return ok;
}
+ (BOOL)loadPositionWithArticle:(NSString *)articleUUID value:(CGFloat *)value
{
    if (!value) return NO;
    *value = 0;
    if (!articleUUID.length) return YES;
    NSNumber *stored = nil; NSError *error = nil;
    BOOL ok = [[RRNumericState sharedState] readValueForKey:[@"POS_" stringByAppendingString:articleUUID] value:&stored error:&error];
    if (ok) *value = stored.doubleValue;
    else PWDiagnosticsRecord(@"numeric_state",@"position_read_failed",@{@"error_code":@(error.code)});
    return ok;
}
+ (CGFloat)loadPositionWithArticle:(NSString*)articleUUID
{
    CGFloat position = 0;
    [self loadPositionWithArticle:articleUUID value:&position];
    return position;
}

+ (void)delFeed:(EntityFeedInfo*)info view:(nonnull UIViewController *)view item:(id)sender arrow:(UIPopoverArrowDirection)arrow finish:(nonnull void (^)(void))finishBlock
{
    NSSet* s = [info.articles filteredSetUsingPredicate:[NSPredicate predicateWithFormat:@"liked = YES OR readlater = YES"]];
    NSString* m = [NSString stringWithFormat:NSLocalizedString(@"reader.total-articles", nil),info.articles.count];
    if (s.count > 0) {
        m = [NSString stringWithFormat:NSLocalizedString(@"reader.total-articles-starred-articles-to-keep", nil),info.articles.count,s.count];
    }
    
    UIAlertController* alert =
    UI_ActionSheet();
    if (!sender) {
        alert = UI_Alert();
    }
    alert
    .titled([NSString stringWithFormat:NSLocalizedString(@"reader.delete-2", nil),info.title])
    .descripted(m)
    .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
        
    })
    .recommend(NSLocalizedString(@"reader.delete", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [RRFeedAction delFeedInfo:info view:view finish:finishBlock];
    });
    
    if ([UIDevice currentDevice].iPad()) {
        if (sender) {
              [view showAsProver:alert view:[view view] item:sender arrow:arrow];
        }
        else {
            alert.show(view);
        }
    }
    else {
        alert.show(view);
    }
}



+ (void)delFeedInfo:(EntityFeedInfo*)info view:(UIViewController*)view finish:(void (^)(void))finishBlock
{
    [RRAccountStore unsubscribeLocalFeedID:info.objectID completion:^(NSError *error) {
        if (error) { RRReaderShowFeedback((UIViewController *)(view), error.localizedDescription); return; }
        RRReaderShowFeedback((UIViewController *)(view), NSLocalizedString(@"reader.deleted", nil));
        if (finishBlock) finishBlock();
    }];
}

@end
