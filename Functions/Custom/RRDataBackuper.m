//
//  RRDataBackuper.m
//  rework-reader
//
//  Created by 张超 on 2019/3/21.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRDataBackuper.h"
#import "../CoreData/RRPersistentStore.h"
@import MagicalRecord;
@import SQLite3;
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <errno.h>
#import <stdio.h>

static NSString *const RRSnapshotPrefix = @"PageswellSnapshot-v1-";

static BOOL RRSnapshotFail(NSError **error, NSInteger code, NSString *description)
{
    if (error && !*error) {
        *error = [NSError errorWithDomain:@"Pageswell.DatabaseSnapshot" code:code
                                userInfo:@{NSLocalizedDescriptionKey: description}];
    }
    return NO;
}

static BOOL RRIsSnapshotName(NSString *name)
{
    if (![name hasPrefix:RRSnapshotPrefix] || ![name.pathExtension isEqualToString:@"sqlite"]) return NO;
    NSString *identifier = [name.stringByDeletingPathExtension substringFromIndex:RRSnapshotPrefix.length];
    return [[NSUUID alloc] initWithUUIDString:identifier] != nil;
}

static BOOL RRIsLegacyStoreName(NSString *name)
{
    return [@[@"Model", @"Model-wal", @"Model-shm", @"Model.sqlite", @"Model.sqlite-wal", @"Model.sqlite-shm"] containsObject:name];
}

static dispatch_queue_t RRBackupQueue(void)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("Pageswell.DatabaseSnapshot", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

// Operate on an isolated Core Data copy or a closed live store at cold startup.
// SQLite reads any committed WAL frames and writes a new independent database.
static BOOL RRSQLiteSingleFileCopy(NSURL *source, NSURL *destination, NSError **error)
{
    sqlite3 *input = NULL, *output = NULL;
    sqlite3_stmt *statement = NULL;
    int rc = sqlite3_open_v2(source.fileSystemRepresentation, &input, SQLITE_OPEN_READONLY, NULL);
    if (rc == SQLITE_OK) rc = sqlite3_open_v2(destination.fileSystemRepresentation, &output,
                                             SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL);
    if (rc == SQLITE_OK) {
        sqlite3_backup *backup = sqlite3_backup_init(output, "main", input, "main");
        if (!backup) {
            rc = sqlite3_errcode(output);
        } else {
            int step = sqlite3_backup_step(backup, -1);
            int finish = sqlite3_backup_finish(backup);
            rc = step == SQLITE_DONE ? finish : step;
        }
    }
    if (rc == SQLITE_OK) {
        // Inspect the actual returned mode, not merely the success of the PRAGMA.
        rc = sqlite3_prepare_v2(output, "PRAGMA journal_mode=DELETE", -1, &statement, NULL);
        if (rc == SQLITE_OK) {
            int step = sqlite3_step(statement);
            const unsigned char *mode = step == SQLITE_ROW ? sqlite3_column_text(statement, 0) : NULL;
            rc = mode && sqlite3_stricmp((const char *)mode, "delete") == 0 ? SQLITE_OK : SQLITE_ERROR;
        }
        int finalize = sqlite3_finalize(statement);
        statement = NULL;
        if (rc == SQLITE_OK) rc = finalize;
    }
    if (rc == SQLITE_OK) {
        rc = sqlite3_prepare_v2(output, "PRAGMA integrity_check", -1, &statement, NULL);
        if (rc == SQLITE_OK) {
            int step = sqlite3_step(statement);
            const unsigned char *result = step == SQLITE_ROW ? sqlite3_column_text(statement, 0) : NULL;
            rc = result && sqlite3_stricmp((const char *)result, "ok") == 0 &&
                sqlite3_step(statement) == SQLITE_DONE ? SQLITE_OK : SQLITE_CORRUPT;
        }
        int finalize = sqlite3_finalize(statement);
        if (rc == SQLITE_OK) rc = finalize;
    }
    int outputClose = output ? sqlite3_close(output) : SQLITE_OK;
    int inputClose = input ? sqlite3_close(input) : SQLITE_OK;
    if (rc != SQLITE_OK || outputClose != SQLITE_OK || inputClose != SQLITE_OK) {
        return RRSnapshotFail(error, 9, @"The isolated SQLite copy could not be finalized and verified.");
    }
    return YES;
}

// Read and verify only the private staging copy. Never open the live store here.
static BOOL RRValidateRestoreSQLite(NSURL *url, NSError **error)
{
    sqlite3 *db = NULL;
    sqlite3_stmt *statement = NULL;
    int rc = sqlite3_open_v2(url.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL);
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db, "PRAGMA journal_mode", -1, &statement, NULL);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(statement);
        const unsigned char *mode = step == SQLITE_ROW ? sqlite3_column_text(statement, 0) : NULL;
        rc = mode && sqlite3_stricmp((const char *)mode, "delete") == 0 ? SQLITE_OK : SQLITE_ERROR;
    }
    if (statement) sqlite3_finalize(statement);
    statement = NULL;
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db, "PRAGMA integrity_check", -1, &statement, NULL);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(statement);
        const unsigned char *result = step == SQLITE_ROW ? sqlite3_column_text(statement, 0) : NULL;
        rc = result && sqlite3_stricmp((const char *)result, "ok") == 0 && sqlite3_step(statement) == SQLITE_DONE ? SQLITE_OK : SQLITE_CORRUPT;
    }
    if (statement) sqlite3_finalize(statement);
    int closeResult = db ? sqlite3_close(db) : SQLITE_OK;
    if (rc != SQLITE_OK || closeResult != SQLITE_OK) return RRSnapshotFail(error, 20, @"The restore candidate is not a valid standalone SQLite database.");
    return YES;
}

static NSString *RRRestoreDigest(NSURL *url, NSError **error)
{
    NSInputStream *stream = [NSInputStream inputStreamWithURL:url];
    if (!stream) { RRSnapshotFail(error, 28, @"The staged database cannot be hashed."); return nil; }
    [stream open];
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    uint8_t buffer[65536];
    NSInteger count;
    while ((count = [stream read:buffer maxLength:sizeof(buffer)]) > 0) CC_SHA256_Update(&context, buffer, (CC_LONG)count);
    NSError *failure = stream.streamError;
    [stream close];
    if (count < 0 || failure) {
        if (error) *error = failure;
        RRSnapshotFail(error, 28, @"The staged database cannot be hashed.");
        return nil;
    }
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(bytes, &context);
    NSMutableString *digest = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [digest appendFormat:@"%02x", (unsigned int)bytes[i]];
    return digest;
}

static NSDictionary *RRInspectRestoreModel(NSURL *url, NSManagedObjectModel *model, NSError **error)
{
    NSEntityDescription *accountEntity = model.entitiesByName[@"ReaderAccount"];
    NSEntityDescription *pendingEntity = model.entitiesByName[@"ReaderPendingAction"];
    if (!accountEntity || accountEntity.isAbstract || !pendingEntity || pendingEntity.isAbstract ||
        !accountEntity.attributesByName[@"uuid"] || !accountEntity.attributesByName[@"kind"]) {
        RRSnapshotFail(error, 21, @"The current account-aware data model is required.");
        return nil;
    }
    NSDictionary *options = @{NSReadOnlyPersistentStoreOption: @YES,
                              NSMigratePersistentStoresAutomaticallyOption: @NO,
                              NSInferMappingModelAutomaticallyOption: @NO,
                              NSSQLitePragmasOption: @{@"journal_mode": @"DELETE"}};
    NSDictionary *metadata = [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:url options:options error:error];
    if (!metadata || ![model isConfiguration:nil compatibleWithStoreMetadata:metadata]) {
        RRSnapshotFail(error, 22, @"The backup does not match the current database model.");
        return nil;
    }
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:options error:error];
    if (!store) return nil;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    __block NSDictionary *result = nil;
    __block NSError *failure = nil;
    [context performBlockAndWait:^{
        NSMutableDictionary *counts = [NSMutableDictionary dictionary];
        for (NSEntityDescription *entity in model.entities) {
            if (entity.isAbstract) continue;
            NSUInteger count = [context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:entity.name] error:&failure];
            if (count == NSNotFound) { [context reset]; return; }
            counts[entity.name] = @(count);
        }
        NSArray *accounts = [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"ReaderAccount"] error:&failure];
        if (accounts) {
            NSMutableSet *identifiers = [NSMutableSet set];
            NSUInteger remoteCount = 0;
            BOOL valid = YES;
            for (NSManagedObject *account in accounts) {
                NSString *identifier = [account valueForKey:@"uuid"];
                NSString *kind = [account valueForKey:@"kind"];
                if (![identifier isKindOfClass:NSString.class] || !identifier.length || [identifiers containsObject:identifier] ||
                    ![@[@"local", @"freshrss", @"feedbin"] containsObject:kind ?: @""]) { valid = NO; break; }
                [identifiers addObject:identifier];
                if (![kind isEqualToString:@"local"]) remoteCount++;
            }
            if (valid) result = @{@"entityCounts": counts, @"remoteAccountCount": @(remoteCount),
                                  @"pendingActionCount": counts[@"ReaderPendingAction"],
                                  @"requiresAccountReconciliation": @(remoteCount != 0 || [counts[@"ReaderPendingAction"] unsignedIntegerValue] != 0),
                                  @"hasDefaultLocalAccount": @([identifiers containsObject:@"local"])};
            else RRSnapshotFail(&failure, 23, @"The backup contains invalid or duplicate account identities.");
        }
        [context reset];
    }];
    NSError *closeError = nil;
    BOOL closed = [coordinator removePersistentStore:store error:&closeError];
    if (!result || !closed) {
        if (error) *error = failure ?: closeError;
        RRSnapshotFail(error, 24, @"The backup could not be inspected or closed.");
        return nil;
    }
    return result;
}

#import "RRColdRestoreSQLite.h"
#import "RRColdRestore.inc"

@implementation RRDataBackuper

+ (NSURL *)stageRestoreCandidateAtURL:(NSURL *)source model:(NSManagedObjectModel *)model directory:(NSURL *)directory error:(NSError **)error
{
    if (error) *error = nil;
    NSFileManager *manager = NSFileManager.defaultManager;
    if (!source.isFileURL || !directory.isFileURL || !model ||
        ![[manager attributesOfItemAtPath:directory.path error:nil][NSFileType] isEqualToString:NSFileTypeDirectory]) {
        RRSnapshotFail(error, 25, @"A regular backup file and private staging directory are required.");
        return nil;
    }
    NSDictionary *attributes = [manager attributesOfItemAtPath:source.path error:error];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] || [attributes[NSFileSize] unsignedLongLongValue] == 0) {
        RRSnapshotFail(error, 25, @"The backup is missing or is not a regular file.");
        return nil;
    }
    for (NSString *suffix in @[@"-wal", @"-shm", @"-journal"]) {
        if ([manager fileExistsAtPath:[source.path stringByAppendingString:suffix]]) {
            RRSnapshotFail(error, 26, @"A standalone snapshot without companion files is required.");
            return nil;
        }
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSURL *temporary = [directory URLByAppendingPathComponent:[@"building-" stringByAppendingString:identifier] isDirectory:YES];
    NSURL *published = [directory URLByAppendingPathComponent:[@"candidate-" stringByAppendingString:identifier] isDirectory:YES];
    NSDictionary *protection = @{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication};
    if (![manager createDirectoryAtURL:temporary withIntermediateDirectories:NO attributes:protection error:error]) return nil;
    BOOL success = NO;
    @try {
        NSURL *copy = [temporary URLByAppendingPathComponent:@"Snapshot.sqlite"];
        if (![manager copyItemAtURL:source toURL:copy error:error] || ![manager setAttributes:protection ofItemAtPath:copy.path error:error] ||
            !RRValidateRestoreSQLite(copy, error)) return nil;
        NSDictionary *inspection = RRInspectRestoreModel(copy, model, error);
        if (!inspection) return nil;
        NSArray *files = [manager contentsOfDirectoryAtPath:temporary.path error:error];
        if (![files isEqualToArray:@[@"Snapshot.sqlite"]] || !RRValidateRestoreSQLite(copy, error)) {
            RRSnapshotFail(error, 27, @"The staged backup is not a standalone database.");
            return nil;
        }
        NSString *digest = RRRestoreDigest(copy, error);
        if (!digest) return nil;
        NSMutableDictionary *manifest = [inspection mutableCopy];
        manifest[@"sha256"] = digest;
        manifest[@"formatVersion"] = @1;
        manifest[@"state"] = @"validated-not-applied";
        manifest[@"snapshot"] = @"Snapshot.sqlite";
        manifest[@"createdAt"] = NSDate.date;
        // This record is deliberately NOT an activation instruction. No startup code consumes it.
        NSData *record = [NSPropertyListSerialization dataWithPropertyList:manifest format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
        NSURL *recordURL = [temporary URLByAppendingPathComponent:@"Inspection.plist"];
        if (!record || ![record writeToURL:recordURL options:NSDataWritingAtomic error:error] ||
            ![manager setAttributes:protection ofItemAtPath:recordURL.path error:error] ||
            ![manager moveItemAtURL:temporary toURL:published error:error]) return nil;
        success = YES;
        return published;
    } @finally {
        if (!success) [manager removeItemAtURL:temporary error:nil];
    }
}


+ (NSDictionary *)revalidateRestoreCandidateAtURL:(NSURL *)candidate model:(NSManagedObjectModel *)model error:(NSError **)error
{
    if (error) *error = nil;
    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *name = candidate.lastPathComponent;
    if (!candidate.isFileURL || !model || ![name hasPrefix:@"candidate-"] ||
        ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:@"candidate-".length]] ||
        ![[manager attributesOfItemAtPath:candidate.path error:error][NSFileType] isEqualToString:NSFileTypeDirectory]) {
        RRSnapshotFail(error, 29, @"A private staged restore candidate is required.");
        return nil;
    }
    NSSet *expected = [NSSet setWithArray:@[@"Snapshot.sqlite", @"Inspection.plist"]];
    NSArray *items = [manager contentsOfDirectoryAtPath:candidate.path error:error];
    if (!items || ![[NSSet setWithArray:items] isEqualToSet:expected]) {
        RRSnapshotFail(error, 29, @"The staged restore candidate has unexpected or missing files.");
        return nil;
    }
    NSURL *database = [candidate URLByAppendingPathComponent:@"Snapshot.sqlite"];
    NSURL *record = [candidate URLByAppendingPathComponent:@"Inspection.plist"];
    for (NSURL *file in @[database, record]) {
        if (![[manager attributesOfItemAtPath:file.path error:error][NSFileType] isEqualToString:NSFileTypeRegular]) {
            RRSnapshotFail(error, 29, @"Staged restore files must be regular files.");
            return nil;
        }
    }
    NSData *data = [NSData dataWithContentsOfURL:record options:0 error:error];
    id parsed = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:error] : nil;
    NSDictionary *manifest = [parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
    if (![manifest[@"formatVersion"] isEqual:@1] || ![manifest[@"state"] isEqual:@"validated-not-applied"] ||
        ![manifest[@"snapshot"] isEqual:@"Snapshot.sqlite"] || ![manifest[@"createdAt"] isKindOfClass:NSDate.class] ||
        ![manifest[@"sha256"] isKindOfClass:NSString.class]) {
        RRSnapshotFail(error, 30, @"The staged restore record is invalid or is not a non-activated candidate.");
        return nil;
    }
    NSString *digest = RRRestoreDigest(database, error);
    if (!digest || ![digest isEqualToString:manifest[@"sha256"]] || !RRValidateRestoreSQLite(database, error)) {
        RRSnapshotFail(error, 31, @"The staged restore database failed its integrity check.");
        return nil;
    }
    NSDictionary *inspection = RRInspectRestoreModel(database, model, error);
    if (!inspection) return nil;
    NSMutableDictionary *expectedRecord = [inspection mutableCopy];
    expectedRecord[@"formatVersion"] = @1;
    expectedRecord[@"state"] = @"validated-not-applied";
    expectedRecord[@"snapshot"] = @"Snapshot.sqlite";
    expectedRecord[@"createdAt"] = manifest[@"createdAt"];
    expectedRecord[@"sha256"] = digest;
    items = [manager contentsOfDirectoryAtPath:candidate.path error:error];
    if (![manifest isEqualToDictionary:expectedRecord] || !items ||
        ![[NSSet setWithArray:items] isEqualToSet:expected] ||
        ![RRRestoreDigest(database, error) isEqualToString:digest] ||
        ![[NSData dataWithContentsOfURL:record options:0 error:error] isEqualToData:data]) {
        RRSnapshotFail(error, 32, @"The staged restore record or database changed during validation.");
        return nil;
    }
    return [manifest copy];
}

+ (BOOL)createDatabaseSnapshotOfStore:(NSPersistentStore *)store atURL:(NSURL *)destination error:(NSError **)error
{
    if (error) *error = nil;
    NSPersistentStoreCoordinator *coordinator = store.persistentStoreCoordinator;
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *source = store.URL;
    if (!coordinator || ![store.type isEqualToString:NSSQLiteStoreType] || !source.isFileURL || !destination.isFileURL ||
        ![manager fileExistsAtPath:source.path] ||
        [source.URLByResolvingSymlinksInPath.path isEqualToString:destination.URLByResolvingSymlinksInPath.path]) {
        return RRSnapshotFail(error, 1, @"A live SQLite store and a separate snapshot URL are required.");
    }
    NSURL *directory = destination.URLByDeletingLastPathComponent;
    NSArray<NSURL *> *initialItems = [manager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:error];
    if (!initialItems || initialItems.count != 0 || [manager fileExistsAtPath:destination.path]) {
        return RRSnapshotFail(error, 2, @"The snapshot directory must be empty.");
    }
    NSManagedObjectModel *model = coordinator.managedObjectModel;
    for (NSEntityDescription *entity in model.entities) {
        for (NSAttributeDescription *attribute in entity.attributesByName.allValues) {
            // v1 is a single-file format. Do not omit external binary storage.
            if (attribute.allowsExternalBinaryDataStorage) {
                return RRSnapshotFail(error, 3, @"External binary storage is not supported by this snapshot format.");
            }
        }
    }
    NSDictionary *options = @{
        NSSQLitePragmasOption: @{ @"journal_mode": @"DELETE" },
        NSMigratePersistentStoresAutomaticallyOption: @NO,
        NSInferMappingModelAutomaticallyOption: @NO,
        NSPersistentStoreFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication
    };
    NSURL *staging = [directory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![manager createDirectoryAtURL:staging withIntermediateDirectories:NO
                           attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:error]) {
        return RRSnapshotFail(error, 4, @"The private snapshot directory could not be created.");
    }
    NSURL *intermediate = [staging URLByAppendingPathComponent:@"Intermediate.sqlite"];
    BOOL exported = NO;
    @try {
        @autoreleasepool {
            __block NSError *copyError = nil;
            __block BOOL copied = NO;
            // Serialize with this store's coordinator; do not migrate, remove, or close the live store.
            [coordinator performBlockAndWait:^{
                if (coordinator.persistentStores.count != 1 || ![coordinator.persistentStores containsObject:store] || ![store.URL isEqual:source]) return;
                NSPersistentStoreCoordinator *snapshotCoordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
                copied = [snapshotCoordinator replacePersistentStoreAtURL:intermediate destinationOptions:options
                                              withPersistentStoreFromURL:source sourceOptions:store.options
                                                               storeType:NSSQLiteStoreType error:&copyError];
            }];
            if (!copied) {
                if (error) *error = copyError;
                return RRSnapshotFail(error, 4, @"Core Data could not create a snapshot.");
            }
            if (![manager fileExistsAtPath:intermediate.path]) {
                return RRSnapshotFail(error, 5, @"The snapshot file is missing.");
            }

            // Reopen only the intermediate copy, with migration disabled.
            // Its WAL/SHM files stay with it until SQLite exports the final file.
            NSPersistentStoreCoordinator *verification = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
            NSPersistentStore *verifiedStore = [verification addPersistentStoreWithType:NSSQLiteStoreType
                                                                          configuration:nil URL:intermediate options:options error:error];
            if (!verifiedStore) return RRSnapshotFail(error, 6, @"The snapshot could not be opened.");
            NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
            context.persistentStoreCoordinator = verification;
            __block BOOL readable = YES;
            __block NSError *readError = nil;
            [context performBlockAndWait:^{
                for (NSEntityDescription *entity in model.entities) {
                    if (entity.isAbstract) continue;
                    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
                    if ([context countForFetchRequest:request error:&readError] == NSNotFound) {
                        readable = NO;
                        break;
                    }
                }
                [context reset];
            }];
            NSError *closeError = nil;
            BOOL closed = [verification removePersistentStore:verifiedStore error:&closeError];
            if (!readable || !closed) {
                if (error) *error = readError ?: closeError;
                return RRSnapshotFail(error, 7, @"The snapshot could not be verified or closed.");
            }
        }
        NSURL *exportDirectory = [staging URLByAppendingPathComponent:@"Export" isDirectory:YES];
        if (![manager createDirectoryAtURL:exportDirectory withIntermediateDirectories:NO
                               attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:error]) return NO;
        NSURL *finalCopy = [exportDirectory URLByAppendingPathComponent:@"Final.sqlite"];
        if (!RRSQLiteSingleFileCopy(intermediate, finalCopy, error)) return NO;
        NSArray<NSURL *> *exportItems = [manager contentsOfDirectoryAtURL:exportDirectory includingPropertiesForKeys:nil options:0 error:error];
        if (exportItems.count != 1 || ![exportItems.firstObject.lastPathComponent isEqualToString:finalCopy.lastPathComponent]) {
            return RRSnapshotFail(error, 8, @"The SQLite export has unexpected companion files.");
        }
        if (![manager setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
                        ofItemAtPath:finalCopy.path error:error]) return NO;
        // moveItemAtURL refuses an existing destination; no partial export is published.
        exported = [manager moveItemAtURL:finalCopy toURL:destination error:error];
        if (!exported) return NO;
    } @finally {
        // This directory was created exclusively for this attempt. Do not touch the live store.
        NSError *cleanupError = nil;
        if (![manager removeItemAtURL:staging error:&cleanupError] && exported) {
            exported = NO;
            if (error) *error = cleanupError;
        }
    }
    if (!exported) return RRSnapshotFail(error, 8, @"The temporary snapshot could not be cleaned up.");
    NSArray<NSURL *> *items = [manager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:error];
    NSDictionary *attributes = [manager attributesOfItemAtPath:destination.path error:error];
    if (items.count != 1 || ![items.firstObject.lastPathComponent isEqualToString:destination.lastPathComponent] ||
        ![attributes[NSFileType] isEqualToString:NSFileTypeRegular] || [attributes[NSFileSize] unsignedLongLongValue] == 0) {
        return RRSnapshotFail(error, 8, @"The snapshot is not a standalone database file.");
    }
    return YES;
}

+ (BOOL)queueColdRestoreFromURL:(NSURL *)source storeURL:(NSURL *)storeURL model:(NSManagedObjectModel *)model directory:(NSURL *)root error:(NSError **)error
{
    if (error) *error = nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!root.isFileURL || !RRRestoreRegularFile(storeURL) || !model ||
        ![fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication} error:error]) return NO;
    NSDictionary *previous = RRRestoreReadRecord(root,error);
    if (!previous || [@[@"staged",@"armed"] containsObject:previous[@"state"] ?: @""]) return RRSnapshotFail(error,44,@"A restore request is already pending or unreadable.");
    NSURL *candidate = [self stageRestoreCandidateAtURL:source model:model directory:root error:error];
    NSDictionary *inspection = candidate ? [self revalidateRestoreCandidateAtURL:candidate model:model error:error] : nil;
    if (!RRRestoreLocalOnly(inspection)) return RRSnapshotFail(error,45,@"Only Local accounts with no pending remote writes can be restored.");
    return RRRestoreWriteRecord(root,@{@"version":@1,@"state":@"staged",@"candidate":candidate.lastPathComponent,
        @"candidateSHA":inspection[@"sha256"],@"store":storeURL.lastPathComponent,@"parent":storeURL.URLByDeletingLastPathComponent.lastPathComponent},error);
}
+ (BOOL)prepareColdRestoreAtStoreURL:(NSURL *)live model:(NSManagedObjectModel *)model directory:(NSURL *)root needsCommit:(BOOL *)needsCommit error:(NSError **)error
{
    if (error) *error = nil;
    if (!needsCommit) return RRSnapshotFail(error,40,@"Restore result is required.");
    *needsCommit = NO;
    NSDictionary *record = RRRestoreReadRecord(root,error);
    if (!record) return NO;
    if (!record.count || [@[@"committed",@"rolled-back",@"rejected"] containsObject:record[@"state"]]) return YES;
    if (!model || !RRRestoreMatchesStore(record,live) || !RRRestoreRegularFile(live)) return RRSnapshotFail(error,46,@"Restore target is missing or changed.");
    NSURL *candidate = [root URLByAppendingPathComponent:record[@"candidate"] isDirectory:YES];
    NSURL *rollback = nil;
    NSURL *original = nil;
    if ([record[@"state"] isEqual:@"armed"]) {
        // Interruption, failed Core Data admission, or failed commit: always roll back.
        // No user/network work was admitted while the request was armed.
        NSString *name = record[@"originalDirectory"];
        if (![name isKindOfClass:NSString.class] || ![name hasPrefix:@"original-"] ||
            ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:@"original-".length]]) return RRSnapshotFail(error,47,@"Invalid rollback directory.");
        original = [[root URLByAppendingPathComponent:name isDirectory:YES] URLByAppendingPathComponent:@"Original.sqlite"];
        NSString *sha = record[@"originalSHA"];
        if (![sha isKindOfClass:NSString.class] || sha.length != 64 || !RRRestoreRegularFile(original) ||
            ![RRRestoreDigest(original,error) isEqualToString:sha] || !RRValidateRestoreSQLite(original,error) ||
            !RRRestoreLocalOnly(RRInspectRestoreModel(original,model,error)) ||
            !RRRestoreReplaceClosedStore(original,live,sha,error)) return RRSnapshotFail(error,47,@"Interrupted restore could not be rolled back. Original backup retained.");
        return RRRestoreSetState(root,record,@"rolled-back",error);
    }
    NSDictionary *inspection = [self revalidateRestoreCandidateAtURL:candidate model:model error:error];
    if (!RRRestoreLocalOnly(inspection) || ![inspection[@"sha256"] isEqual:record[@"candidateSHA"]]) {
        // No change to the live database; retain request and candidate for diagnosis.
        return RRRestoreSetState(root,record,@"rejected",error);
    }
    // Capture the current committed state at cold launch, not at the UI click.
    // No Core Data connections or refresh jobs may be open at this point.
    NSFileManager *fm = NSFileManager.defaultManager;
    // A crash before arming may leave an incomplete original. Do not reuse it.
    // Allocate a new unique directory, retaining prior attempts.
    rollback = [root URLByAppendingPathComponent:[@"original-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    original = [rollback URLByAppendingPathComponent:@"Original.sqlite"];
    if (![fm createDirectoryAtURL:rollback withIntermediateDirectories:NO attributes:@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication} error:error] ||
        !RRSQLiteSingleFileCopy(live,original,error) || !RRValidateRestoreSQLite(original,error) ||
        !RRRestoreLocalOnly(RRInspectRestoreModel(original,model,error))) return RRRestoreSetState(root,record,@"rejected",error);
    NSString *sha = RRRestoreDigest(original,error);
    if (!sha) return NO;
    NSMutableDictionary *armed = [record mutableCopy];
    armed[@"state"] = @"armed";
    armed[@"originalSHA"] = sha;
    armed[@"originalDirectory"] = rollback.lastPathComponent;
    // Persist rollback evidence BEFORE modifying the live database.
    if (!RRRestoreWriteRecord(root,armed,error)) return NO;
    NSURL *snapshot = [candidate URLByAppendingPathComponent:@"Snapshot.sqlite"];
    if (!RRRestoreReplaceClosedStore(snapshot,live,record[@"candidateSHA"],error)) return NO;
    *needsCommit = YES;
    return YES;
}
+ (BOOL)commitColdRestoreAtStoreURL:(NSURL *)live directory:(NSURL *)root error:(NSError **)error
{
    if (error) *error = nil;
    NSDictionary *record = RRRestoreReadRecord(root,error);
    if (!record || ![record[@"state"] isEqual:@"armed"] || !RRRestoreMatchesStore(record,live)) return RRSnapshotFail(error,48,@"Restore commit has no matching armed request.");
    return RRRestoreSetState(root,record,@"committed",error);
}
+ (NSURL *)coldRestoreDirectory { return RRRestoreRoot(); }
+ (NSString *)coldRestoreStatus
{
    return RRRestoreReadRecord(RRRestoreRoot(),nil)[@"state"];
}

- (NSURL *)iCloudURL
{
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    if (identifier.length == 0) return nil;
    NSString *container = [@"iCloud." stringByAppendingString:identifier];
    return [[NSFileManager.defaultManager URLForUbiquityContainerIdentifier:container] URLByAppendingPathComponent:@"Documents" isDirectory:YES];
}

- (NSArray<NSString *> *)showiCloudFiles
{
    NSURL *cloud = [self iCloudURL];
    if (!cloud) return @[];
    return [NSFileManager.defaultManager contentsOfDirectoryAtPath:cloud.path error:nil] ?: @[];
}

- (BOOL)requestSnapshotDownloadAtURL:(NSURL *)url
{
    return [NSFileManager.defaultManager startDownloadingUbiquitousItemAtURL:url error:nil];
}

- (NSURL *)latestSnapshotURLInDirectory:(NSURL *)cloud
{
    if (!cloud) return nil;
    NSURL *latest = nil;
    NSDate *latestDate = nil;
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:cloud.path error:nil];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
        if (!RRIsSnapshotName(name)) continue;
        NSURL *file = [cloud URLByAppendingPathComponent:name];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil];
        NSDate *date = attributes[NSFileModificationDate];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] || !date) continue;
        if (!latestDate || [date compare:latestDate] == NSOrderedDescending) {
            latest = file;
            latestDate = date;
        }
    }
    return latest;
}

- (BOOL)ensureFileDownloaded
{
    NSURL *cloud = [self iCloudURL];
    if (!cloud) return NO;
    // Preserve the legacy download request without evicting or modifying any backup.
    BOOL found = NO;
    BOOL success = YES;
    for (NSString *name in [self showiCloudFiles]) {
        if (!RRIsLegacyStoreName(name)) continue;
        found = YES;
        BOOL requested = [self requestSnapshotDownloadAtURL:[cloud URLByAppendingPathComponent:name]];
        success = success && requested;
    }
    return found && success;
}

- (void)recoverFromiCloud:(void (^)(BOOL))finish
{
    NSPersistentStore *live = [NSPersistentStore MR_defaultPersistentStore];
    dispatch_async(RRBackupQueue(), ^{
        BOOL queued = NO;
        NSURL *cloud = [self iCloudURL];
        NSURL *source = [self latestSnapshotURLInDirectory:cloud];
        if (live && source) {
            id status = nil;
            NSError *error = nil;
            if (![source getResourceValue:&status forKey:NSURLUbiquitousItemDownloadingStatusKey error:&error] ||
                ![status isEqualToString:NSURLUbiquitousItemDownloadingStatusCurrent]) {
                [self requestSnapshotDownloadAtURL:source];
            } else {
                // Coordinate the read of a downloaded snapshot. Never alter cloud files.
                NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                __block BOOL staged = NO;
                [coordinator coordinateReadingItemAtURL:source options:0 error:&error byAccessor:^(NSURL *url) {
                    NSError *stageError = nil;
                    staged = [RRDataBackuper queueColdRestoreFromURL:url storeURL:live.URL
                        model:live.persistentStoreCoordinator.managedObjectModel directory:RRRestoreRoot() error:&stageError];
                }];
                queued = staged;
            }
        }
        if (finish) dispatch_async(dispatch_get_main_queue(), ^{ finish(queued); });
    });
}

- (void)backupToiCloud:(void (^)(BOOL))finish
{
    NSPersistentStore *store = [NSPersistentStore MR_defaultPersistentStore];
    dispatch_async(RRBackupQueue(), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *temporary = nil;
        BOOL success = NO;
        @try {
            NSURL *cloud = [self iCloudURL];
            if (store && cloud) {
                NSString *identifier = NSUUID.UUID.UUIDString;
                NSURL *candidate = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                                     URLByAppendingPathComponent:[@"PageswellSnapshot-" stringByAppendingString:identifier] isDirectory:YES];
                NSError *error = nil;
                if (![manager fileExistsAtPath:candidate.path] &&
                    [manager createDirectoryAtURL:candidate withIntermediateDirectories:NO
                                      attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:&error]) {
                    temporary = candidate;
                    NSString *name = [NSString stringWithFormat:@"%@%@.sqlite", RRSnapshotPrefix, identifier];
                    NSURL *snapshot = [temporary URLByAppendingPathComponent:name];
                    if ([RRDataBackuper createDatabaseSnapshotOfStore:store atURL:snapshot error:&error]) {
                        NSURL *destination = [cloud URLByAppendingPathComponent:name];
                        BOOL directoryExists = [manager fileExistsAtPath:cloud.path] ||
                            [manager createDirectoryAtURL:cloud withIntermediateDirectories:YES attributes:nil error:&error];
                        if (directoryExists && ![manager fileExistsAtPath:destination.path]) {
                            // Unique destination. Never remove or overwrite an older cloud backup.
                            // Success means submission to iCloud, not confirmation of remote upload.
                            success = [manager setUbiquitous:YES itemAtURL:snapshot destinationURL:destination error:&error];
                        }
                    }
                }
            }
        } @catch (NSException *exception) {
            (void)exception;
            success = NO;
        }
        if (temporary) [manager removeItemAtURL:temporary error:nil];
        if (finish) dispatch_async(dispatch_get_main_queue(), ^{ finish(success); });
    });
}

- (BOOL)checkFileExistFromiCloud
{
    for (NSString *name in [self showiCloudFiles]) {
        if (RRIsSnapshotName(name) || [name isEqualToString:@"Model"] || [name isEqualToString:@"Model.sqlite"]) return YES;
    }
    return NO;
}

- (void)downloadFromiCloud:(void (^)(BOOL))finish
{
    // Only an explicit request may download a new-format snapshot. Do not
    // download every accumulated snapshot on each app launch. Legacy fallback
    // is retained; a successful request is not proof of completed download.
    NSURL *cloud = [self iCloudURL];
    NSURL *latest = [self latestSnapshotURLInDirectory:cloud];
    BOOL requested = latest ? [self requestSnapshotDownloadAtURL:latest] : (cloud && [self ensureFileDownloaded]);
    if (finish) finish(requested);
}

- (NSDate *)latestSnapshotDate
{
    NSURL *cloud = [self iCloudURL];
    if (!cloud) return nil;
    NSURL *latest = [self latestSnapshotURLInDirectory:cloud];
    return latest ? [NSFileManager.defaultManager attributesOfItemAtPath:latest.path error:nil][NSFileModificationDate] : nil;
}

- (NSURL *)localURL
{
    NSURL *store = [NSPersistentStore MR_defaultPersistentStore].URL ?: RRReaderPersistentStoreURL();
    return store.URLByDeletingLastPathComponent;
}

@end
