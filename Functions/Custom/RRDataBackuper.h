//
//  RRDataBackuper.h
//  rework-reader
//
//  Created by 张超 on 2019/3/21.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface RRDataBackuper : NSObject

// Snapshot destination must be a new file in a caller-owned empty directory.
// Only committed Core Data data is included; this is not a complete account backup.
+ (BOOL)createDatabaseSnapshotOfStore:(NSPersistentStore *)store
                               atURL:(NSURL *)destination
                               error:(NSError * _Nullable * _Nullable)error;

// Inspect and persist an independent candidate in a caller-owned existing directory.
// The returned directory is never activated; no live database or credentials are changed.
+ (nullable NSURL *)stageRestoreCandidateAtURL:(NSURL *)source
                                        model:(NSManagedObjectModel *)model
                                    directory:(NSURL *)directory
                                        error:(NSError * _Nullable * _Nullable)error;

// Re-read a private staged candidate before any future activation decision.
// A matching digest is an integrity check, not authentication or permission to restore.
+ (nullable NSDictionary *)revalidateRestoreCandidateAtURL:(NSURL *)candidate
                                                     model:(NSManagedObjectModel *)model
                                                     error:(NSError * _Nullable * _Nullable)error;

// Explicitly queue a private candidate. Only Local accounts/no pending remote writes.
+ (BOOL)queueColdRestoreFromURL:(NSURL *)source storeURL:(NSURL *)storeURL model:(NSManagedObjectModel *)model directory:(NSURL *)root error:(NSError **)error;
// Before any Core Data open. Commit only after Core Data and numeric reconciliation succeed.
+ (BOOL)prepareColdRestoreAtStoreURL:(NSURL *)live model:(nullable NSManagedObjectModel *)model directory:(NSURL *)root needsCommit:(BOOL *)needsCommit error:(NSError **)error;
+ (BOOL)commitColdRestoreAtStoreURL:(NSURL *)live directory:(NSURL *)root error:(NSError **)error;
+ (NSURL *)coldRestoreDirectory;
+ (nullable NSString *)coldRestoreStatus;

- (nullable NSURL *)iCloudURL;
- (NSArray<NSString *> *)showiCloudFiles;
// YES means queued for a future cold launch, not restored.
- (void)recoverFromiCloud:(void (^ _Nullable)(BOOL))finish;
- (void)backupToiCloud:(void (^ _Nullable)(BOOL))finish;
- (void)downloadFromiCloud:(void (^ _Nullable)(BOOL))finish;

- (nullable NSURL *)localURL;
- (BOOL)ensureFileDownloaded;
- (BOOL)checkFileExistFromiCloud;
- (nullable NSDate *)latestSnapshotDate;

@end

NS_ASSUME_NONNULL_END
