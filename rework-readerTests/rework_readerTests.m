//
//  rework_readerTests.m
//  rework-readerTests
//
//  Created by 张超 on 2019/1/15.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <XCTest/XCTest.h>
#include <math.h>
#import "RRWebView.h"
#import "RPDataManager.h"
#import "RRCoreDataModel.h"
#import "RRFeedArticleModel.h"
#import "RRFeedManager.h"

@import MagicalRecord;

@interface rework_readerTests : XCTestCase

@end

@implementation rework_readerTests

- (void)setUp {
    // Put setup code here. This method is called before the invocation of each test method in the class.
}

- (void)tearDown {
    // Put teardown code here. This method is called after the invocation of each test method in the class.
}

- (void)testExample {
    // This is an example of a functional test case.
    // Use XCTAssert and related functions to verify your tests produce the correct results.
    [RRFeedManager removeAllHUBs];
    RRFeedHub* hub = [RRFeedManager hubWithName:@"IT"];
    
    hub.save(^(BOOL s) {
        //NSLog(@"save 1 %@",@(s));
    });
    NSUInteger c = [RRFeedManager allHubs].count;
    NSAssert(c == 1, @"一个");
    NSAssert([hub.name isEqualToString:@"IT"], @"名字");
    
    RRFeedHub* hub2 = [RRFeedManager hubWithName:@"体育"];
    hub2
    .named(@"Sport")
    .icond(@"123")
    .save(^(BOOL s) {
        //NSLog(@"save 2 %@",@(s));
    });
    
    EntityFeedInfo* i1 = [EntityFeedInfo MR_findFirst];
    hub2.insertFeed(i1);
    
    NSAssert(hub2.feeds.count == 1, @"数量");
    
    NSArray* all = [EntityFeedInfo MR_findAll];
    
    hub2.insertFeeds(all).save(^(BOOL s) {
         //NSLog(@"save 3 %@",@(s));
    });
    
    //NSLog(@"all %@",@(hub2.feeds.count));
    
    //NSLog(@"%@",hub2.name);
    //NSLog(@"%@",hub2.icon);
}

- (void)atestPerformanceExample {
    // This is an example of a performance test case.
    RRWebView* v = [[RRWebView alloc] initWithUserInfo:@{}];
    NSArray* a = [[RPDataManager sharedManager] getAll:@"EntityFeedArticle" predicate:nil key:nil value:nil sort:@"sort" asc:YES];
    
    
    MWFeedInfo* info = [[MWFeedInfo alloc] init];
    info.title = @"";

    [self measureBlock:^{
        [a enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            RRFeedArticleModel* m = [[RRFeedArticleModel alloc] initWithEntity:obj];
            [v loadData:m feed:info];
        }];
    }];
}

@end

#import "../Functions/Custom/RRDataBackuper.h"

// No entitlement or real iCloud access is required by these fixture tests.
@interface RRNoCloudBackuper : RRDataBackuper
@property (nonatomic) NSUInteger cloudLookups;
@end
@implementation RRNoCloudBackuper
- (NSURL *)iCloudURL { self.cloudLookups++; return nil; }
@end

@interface RRDatabaseSnapshotTests : XCTestCase
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSManagedObjectModel *model;
@property (nonatomic, strong) NSPersistentStoreCoordinator *coordinator;
@property (nonatomic, strong) NSPersistentStore *store;
@property (nonatomic, strong) NSManagedObjectContext *context;
@end

@implementation RRDatabaseSnapshotTests

- (void)setUp
{
    [super setUp];
    self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[@"PWSnapshotTest-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:NO attributes:nil error:&error]);
    XCTAssertNil(error);
    NSAttributeDescription *value = [NSAttributeDescription new];
    value.name = @"value";
    value.attributeType = NSStringAttributeType;
    value.optional = NO;
    NSEntityDescription *entity = [NSEntityDescription new];
    entity.name = @"SnapshotFixture";
    entity.managedObjectClassName = @"NSManagedObject";
    entity.properties = @[value];
    self.model = [NSManagedObjectModel new];
    self.model.entities = @[entity];
    self.coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:self.model];
    self.store = [self.coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil
        URL:[self.directory URLByAppendingPathComponent:@"Source.sqlite"]
        options:@{NSSQLitePragmasOption: @{ @"journal_mode": @"WAL" }} error:&error];
    XCTAssertNotNil(self.store);
    XCTAssertNil(error);
    self.context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    self.context.persistentStoreCoordinator = self.coordinator;
}

- (void)tearDown
{
    [self.context performBlockAndWait:^{ [self.context reset]; }];
    if (self.store) [self.coordinator removePersistentStore:self.store error:nil];
    self.context = nil;
    self.store = nil;
    self.coordinator = nil;
    if (self.directory) [NSFileManager.defaultManager removeItemAtURL:self.directory error:nil];
    self.directory = nil;
    [super tearDown];
}

- (void)insertValue:(NSString *)value
{
    [self.context performBlockAndWait:^{
        NSManagedObject *object = [NSEntityDescription insertNewObjectForEntityForName:@"SnapshotFixture" inManagedObjectContext:self.context];
        [object setValue:value forKey:@"value"];
        NSError *error = nil;
        XCTAssertTrue([self.context save:&error]);
        XCTAssertNil(error);
    }];
}

- (NSURL *)emptySnapshotURL
{
    NSURL *directory = [self.directory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error]);
    XCTAssertNil(error);
    return [directory URLByAppendingPathComponent:@"Snapshot.sqlite"];
}

- (NSArray *)valuesInSnapshot:(NSURL *)url
{
    NSError *error = nil;
    NSPersistentStoreCoordinator *reader = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:self.model];
    NSPersistentStore *store = [reader addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url
        options:@{NSReadOnlyPersistentStoreOption: @YES} error:&error];
    XCTAssertNotNil(store);
    XCTAssertNil(error);
    if (!store) return nil;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = reader;
    __block NSArray *values = nil;
    [context performBlockAndWait:^{
        NSError *fetchError = nil;
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"SnapshotFixture"];
        request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"value" ascending:YES]];
        NSArray *objects = [context executeFetchRequest:request error:&fetchError];
        XCTAssertNil(fetchError);
        values = [objects valueForKey:@"value"];
        [context reset];
    }];
    XCTAssertTrue([reader removePersistentStore:store error:&error]);
    XCTAssertNil(error);
    return values;
}

- (void)testCommittedWALSnapshotPreservesLiveStore
{
    [self insertValue:@"first"];
    [self insertValue:@"second"];
    NSURL *source = self.store.URL;
    NSString *walPath = [source.path stringByAppendingString:@"-wal"];
    XCTAssertGreaterThan([NSFileManager.defaultManager attributesOfItemAtPath:walPath error:nil].fileSize, 0ULL);
    NSURL *snapshot = [self emptySnapshotURL];
    NSError *error = nil;
    XCTAssertTrue([RRDataBackuper createDatabaseSnapshotOfStore:self.store atURL:snapshot error:&error], @"%@", error);
    XCTAssertNil(error);
    XCTAssertEqualObjects(self.store.URL, source);
    XCTAssertEqualObjects(self.coordinator.persistentStores, (@[self.store]));
    XCTAssertEqualObjects([NSFileManager.defaultManager contentsOfDirectoryAtPath:snapshot.URLByDeletingLastPathComponent.path error:nil], (@[snapshot.lastPathComponent]));
    [self insertValue:@"third"];
    NSURL *portable = [self emptySnapshotURL];
    error = nil;
    XCTAssertTrue([NSFileManager.defaultManager copyItemAtURL:snapshot toURL:portable error:&error], @"%@", error);
    XCTAssertNil(error);
    XCTAssertEqualObjects([self valuesInSnapshot:portable], (@[@"first", @"second"]));
    [self.context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"SnapshotFixture"];
        XCTAssertEqual([self.context countForFetchRequest:request error:nil], (NSUInteger)3);
    }];
}

- (void)testRejectsExistingSnapshotWithoutOverwriting
{
    [self insertValue:@"source"];
    NSURL *snapshot = [self emptySnapshotURL];
    NSData *sentinel = [@"existing backup" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([sentinel writeToURL:snapshot atomically:YES]);
    NSError *error = nil;
    XCTAssertFalse([RRDataBackuper createDatabaseSnapshotOfStore:self.store atURL:snapshot error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:snapshot], sentinel);
    XCTAssertEqualObjects(self.coordinator.persistentStores, (@[self.store]));
}

- (void)testRejectsLiveDestinationAndNonSQLiteStore
{
    [self insertValue:@"live"];
    NSError *error = nil;
    XCTAssertFalse([RRDataBackuper createDatabaseSnapshotOfStore:self.store atURL:self.store.URL error:&error]);
    XCTAssertNotNil(error);
    NSPersistentStoreCoordinator *other = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:self.model];
    error = nil;
    NSPersistentStore *memory = [other addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error];
    XCTAssertNotNil(memory);
    XCTAssertNil(error);
    NSURL *snapshot = [self emptySnapshotURL];
    XCTAssertFalse([RRDataBackuper createDatabaseSnapshotOfStore:memory atURL:snapshot error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:snapshot.path]);
    XCTAssertEqualObjects(self.coordinator.persistentStores, (@[self.store]));
}

- (void)testRestoreFailsClosedWithoutCloudAccess
{
    RRNoCloudBackuper *backuper = [RRNoCloudBackuper new];
    XCTestExpectation *done = [self expectationWithDescription:@"Unavailable cloud restore fails"];
    __block NSUInteger callbacks = 0;
    [backuper recoverFromiCloud:^(BOOL success) { XCTAssertFalse(success); XCTAssertTrue(NSThread.isMainThread); callbacks++; [done fulfill]; }];
    [self waitForExpectations:@[done] timeout:5];
    XCTAssertEqual(callbacks, (NSUInteger)1);
    XCTAssertEqual(backuper.cloudLookups, (NSUInteger)1);
    XCTAssertEqualObjects(self.coordinator.persistentStores, (@[self.store]));
}

- (void)testUnavailableCloudCompletesBackupFailureOnce
{
    RRNoCloudBackuper *backuper = [RRNoCloudBackuper new];
    XCTestExpectation *done = [self expectationWithDescription:@"Unavailable cloud fails without upload"];
    __block NSUInteger callbacks = 0;
    [backuper backupToiCloud:^(BOOL success) {
        XCTAssertFalse(success);
        XCTAssertTrue(NSThread.isMainThread);
        callbacks++;
        [done fulfill];
    }];
    [self waitForExpectationsWithTimeout:10 handler:nil];
    XCTAssertEqual(callbacks, (NSUInteger)1);
    XCTAssertEqual(backuper.cloudLookups, (NSUInteger)1);
}

@end

// Fixture-only cloud adapter. It records requests without touching iCloud.
@interface RRFixtureCloudBackuper : RRDataBackuper
@property (nonatomic, strong) NSURL *fixtureCloud;
@property (nonatomic, strong) NSMutableArray<NSURL *> *requestedURLs;
@end
@implementation RRFixtureCloudBackuper
- (NSURL *)iCloudURL { return self.fixtureCloud; }
- (BOOL)requestSnapshotDownloadAtURL:(NSURL *)url
{
    [self.requestedURLs addObject:url];
    return YES;
}
@end

@interface RRRestorePreflightTests : XCTestCase
@property (nonatomic, strong) NSURL *root;
@property (nonatomic, strong) NSURL *staging;
@property (nonatomic, strong) NSManagedObjectModel *model;
@end

@implementation RRRestorePreflightTests

- (void)setUp
{
    [super setUp];
    self.root = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    self.staging = [self.root URLByAppendingPathComponent:@"Staging" isDirectory:YES];
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:self.staging withIntermediateDirectories:YES attributes:nil error:nil]);
    // A tiny synthetic account-aware model, independent of the app's actual store.
    NSAttributeDescription *uuid = [NSAttributeDescription new]; uuid.name = @"uuid"; uuid.attributeType = NSStringAttributeType;
    NSAttributeDescription *kind = [NSAttributeDescription new]; kind.name = @"kind"; kind.attributeType = NSStringAttributeType;
    NSEntityDescription *account = [NSEntityDescription new]; account.name = @"ReaderAccount"; account.managedObjectClassName = @"NSManagedObject"; account.properties = @[uuid,kind];
    NSEntityDescription *pending = [NSEntityDescription new]; pending.name = @"ReaderPendingAction"; pending.managedObjectClassName = @"NSManagedObject";
    NSAttributeDescription *operation = [NSAttributeDescription new]; operation.name = @"operation"; operation.attributeType = NSStringAttributeType; operation.optional = YES;
    pending.properties = @[operation];
    self.model = [NSManagedObjectModel new]; self.model.entities = @[account,pending];
}

- (void)tearDown
{
    if (self.root) [NSFileManager.defaultManager removeItemAtURL:self.root error:nil];
    [super tearDown];
}

- (NSURL *)fixtureWithAccounts:(NSArray<NSArray<NSString *> *> *)accounts pending:(BOOL)pending
{
    NSURL *url = [self.root URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"sqlite"]];
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:self.model];
    NSError *error = nil;
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:@{NSSQLitePragmasOption:@{@"journal_mode":@"DELETE"}} error:&error];
    XCTAssertNotNil(store, @"%@", error);
    if (!store) return nil;
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    [context performBlockAndWait:^{
        for (NSArray *pair in accounts) {
            NSManagedObject *account = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderAccount" inManagedObjectContext:context];
            [account setValue:pair[0] forKey:@"uuid"]; [account setValue:pair[1] forKey:@"kind"];
        }
        if (pending) [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
        NSError *saveError = nil;
        XCTAssertTrue([context save:&saveError], @"%@", saveError);
        [context reset];
    }];
    XCTAssertTrue([coordinator removePersistentStore:store error:&error], @"%@", error);
    return url;
}

- (void)testLocalCandidateIsPersistedWithoutChangingSource
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSData *before = [NSData dataWithContentsOfURL:source];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSDictionary *record = [NSDictionary dictionaryWithContentsOfURL:[candidate URLByAppendingPathComponent:@"Inspection.plist"]];
    XCTAssertEqualObjects(record[@"state"], @"validated-not-applied");
    XCTAssertEqualObjects(record[@"remoteAccountCount"], @0);
    XCTAssertEqualObjects(record[@"pendingActionCount"], @0);
    XCTAssertEqualObjects(record[@"requiresAccountReconciliation"], @NO);
    XCTAssertEqual([record[@"sha256"] length], (NSUInteger)64);
    XCTAssertEqualObjects(before, [NSData dataWithContentsOfURL:source]);
    XCTAssertTrue([NSFileManager.defaultManager fileExistsAtPath:[candidate URLByAppendingPathComponent:@"Snapshot.sqlite"].path]);
    XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.staging.path error:nil].count, (NSUInteger)1);
}

- (void)testRemoteAndPendingCandidateRequiresReconciliation
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"],@[@"synthetic-remote",@"feedbin"]] pending:YES];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSDictionary *record = [NSDictionary dictionaryWithContentsOfURL:[candidate URLByAppendingPathComponent:@"Inspection.plist"]];
    XCTAssertEqualObjects(record[@"remoteAccountCount"], @1);
    XCTAssertEqualObjects(record[@"pendingActionCount"], @1);
    XCTAssertEqualObjects(record[@"requiresAccountReconciliation"], @YES);
    XCTAssertEqualObjects(record[@"state"], @"validated-not-applied");
}

- (void)testDuplicateIdentityRejectedWithoutPublishedCandidate
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"],@[@"local",@"feedbin"]] pending:NO];
    NSError *error = nil;
    XCTAssertNil([RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.staging.path error:nil].count, (NSUInteger)0);
}

- (void)testCorruptAndIncompatibleDatabaseRejected
{
    NSURL *bad = [self.root URLByAppendingPathComponent:@"Corrupt.sqlite"];
    XCTAssertTrue([[NSData dataWithBytes:"not sqlite" length:10] writeToURL:bad atomically:YES]);
    NSError *error = nil;
    XCTAssertNil([RRDataBackuper stageRestoreCandidateAtURL:bad model:self.model directory:self.staging error:&error]);
    XCTAssertNotNil(error);
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSManagedObjectModel *wrong = [self.model copy];
    NSEntityDescription *account = wrong.entitiesByName[@"ReaderAccount"];
    NSAttributeDescription *extra = [NSAttributeDescription new];
    extra.name = @"incompatibleField"; extra.attributeType = NSStringAttributeType; extra.optional = YES;
    account.properties = [account.properties arrayByAddingObject:extra];
    error = nil;
    XCTAssertNil([RRDataBackuper stageRestoreCandidateAtURL:source model:wrong directory:self.staging error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.staging.path error:nil].count, (NSUInteger)0);
}

- (void)testCompanionFileRejectedAndPreserved
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSURL *sidecar = [NSURL fileURLWithPath:[source.path stringByAppendingString:@"-wal"]];
    NSData *sentinel = [@"do not delete" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([sentinel writeToURL:sidecar atomically:YES]);
    NSError *error = nil;
    XCTAssertNil([RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:sidecar], sentinel);
    XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.staging.path error:nil].count, (NSUInteger)0);
}

- (void)testRevalidateLocalCandidatePreservesSourceAndRecord
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSData *before = [NSData dataWithContentsOfURL:source];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSURL *recordURL = [candidate URLByAppendingPathComponent:@"Inspection.plist"];
    NSData *recordBefore = [NSData dataWithContentsOfURL:recordURL];
    NSDictionary *record = [RRDataBackuper revalidateRestoreCandidateAtURL:candidate model:self.model error:&error];
    XCTAssertNotNil(record, @"%@", error);
    XCTAssertNil(error);
    XCTAssertEqualObjects(record[@"state"], @"validated-not-applied");
    XCTAssertEqualObjects(record[@"requiresAccountReconciliation"], @NO);
    XCTAssertEqualObjects(before, [NSData dataWithContentsOfURL:source]);
    XCTAssertEqualObjects(recordBefore, [NSData dataWithContentsOfURL:recordURL]);
}

- (void)testRevalidateRejectsChangedDatabase
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSURL *database = [candidate URLByAppendingPathComponent:@"Snapshot.sqlite"];
    NSMutableData *changed = [[NSData dataWithContentsOfURL:database] mutableCopy];
    [changed appendData:[@"changed" dataUsingEncoding:NSUTF8StringEncoding]];
    XCTAssertTrue([changed writeToURL:database atomically:YES]);
    XCTAssertNil([RRDataBackuper revalidateRestoreCandidateAtURL:candidate model:self.model error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(changed, [NSData dataWithContentsOfURL:database]);
}

- (void)testRevalidateRejectsForgedReconciliationFlags
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"],@[@"remote",@"feedbin"]] pending:YES];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSURL *recordURL = [candidate URLByAppendingPathComponent:@"Inspection.plist"];
    NSMutableDictionary *record = [[NSDictionary dictionaryWithContentsOfURL:recordURL] mutableCopy];
    XCTAssertEqualObjects(record[@"requiresAccountReconciliation"], @YES);
    record[@"requiresAccountReconciliation"] = @NO;
    record[@"remoteAccountCount"] = @0;
    record[@"pendingActionCount"] = @0;
    XCTAssertTrue([record writeToURL:recordURL atomically:YES]);
    XCTAssertNil([RRDataBackuper revalidateRestoreCandidateAtURL:candidate model:self.model error:&error]);
    XCTAssertNotNil(error);
}

- (void)testRevalidateRejectsUnexpectedCompanionFile
{
    NSURL *source = [self fixtureWithAccounts:@[@[@"local",@"local"]] pending:NO];
    NSError *error = nil;
    NSURL *candidate = [RRDataBackuper stageRestoreCandidateAtURL:source model:self.model directory:self.staging error:&error];
    XCTAssertNotNil(candidate, @"%@", error);
    if (!candidate) return;
    NSURL *companion = [candidate URLByAppendingPathComponent:@"Snapshot.sqlite-wal"];
    NSData *sentinel = [@"preserve" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([sentinel writeToURL:companion atomically:YES]);
    XCTAssertNil([RRDataBackuper revalidateRestoreCandidateAtURL:candidate model:self.model error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(sentinel, [NSData dataWithContentsOfURL:companion]);
}

- (void)testExplicitDownloadRequestsNewestSnapshotOnly
{
    RRFixtureCloudBackuper *backuper = [RRFixtureCloudBackuper new];
    backuper.fixtureCloud = self.root;
    backuper.requestedURLs = [NSMutableArray array];
    NSURL *older = [self.root URLByAppendingPathComponent:[NSString stringWithFormat:@"PageswellSnapshot-v1-%@.sqlite", NSUUID.UUID.UUIDString]];
    NSURL *newer = [self.root URLByAppendingPathComponent:[NSString stringWithFormat:@"PageswellSnapshot-v1-%@.sqlite", NSUUID.UUID.UUIDString]];
    NSURL *legacy = [self.root URLByAppendingPathComponent:@"Model"];
    NSData *fixture = [@"fixture" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSURL *url in @[older,newer,legacy]) XCTAssertTrue([fixture writeToURL:url atomically:YES]);
    XCTAssertTrue([NSFileManager.defaultManager setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:100]} ofItemAtPath:older.path error:nil]);
    XCTAssertTrue([NSFileManager.defaultManager setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:200]} ofItemAtPath:newer.path error:nil]);
    __block NSUInteger callbacks = 0;
    [backuper downloadFromiCloud:^(BOOL result) { XCTAssertTrue(result); callbacks++; }];
    XCTAssertEqual(callbacks, (NSUInteger)1);
    XCTAssertEqualObjects(backuper.requestedURLs, (@[newer]));
    [backuper.requestedURLs removeAllObjects];
    XCTAssertTrue([backuper ensureFileDownloaded]);
    XCTAssertEqualObjects(backuper.requestedURLs, (@[legacy]));
}

- (void)testExplicitDownloadFallsBackToLegacyOnly
{
    RRFixtureCloudBackuper *backuper = [RRFixtureCloudBackuper new];
    backuper.fixtureCloud = self.root;
    backuper.requestedURLs = [NSMutableArray array];
    NSURL *legacy = [self.root URLByAppendingPathComponent:@"Model"];
    NSURL *invalid = [self.root URLByAppendingPathComponent:@"PageswellSnapshot-v1-not-a-uuid.sqlite"];
    NSData *fixture = [@"fixture" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSURL *url in @[legacy,invalid]) XCTAssertTrue([fixture writeToURL:url atomically:YES]);
    __block NSUInteger callbacks = 0;
    [backuper downloadFromiCloud:^(BOOL result) { XCTAssertTrue(result); callbacks++; }];
    XCTAssertEqual(callbacks, (NSUInteger)1);
    XCTAssertEqualObjects(backuper.requestedURLs, (@[legacy]));
}

- (NSDictionary *)coldRecord {
    return [NSDictionary dictionaryWithContentsOfURL:[self.staging URLByAppendingPathComponent:@"Request.plist"]];
}
- (void)testColdRestoreCommitPreservesOriginal {
    NSArray *oldAccounts = @[@[@"local",@"local"],@[@"old-local",@"local"]];
    NSArray *newAccounts = @[@[@"local",@"local"]];
    NSURL *live = [self fixtureWithAccounts:oldAccounts pending:NO];
    NSURL *source = [self fixtureWithAccounts:newAccounts pending:NO];
    NSData *sourceBytes = [NSData dataWithContentsOfURL:source];
    NSError *error = nil; BOOL commit = NO;
    XCTAssertTrue([RRDataBackuper queueColdRestoreFromURL:source storeURL:live model:self.model directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertTrue(commit); XCTAssertEqualObjects([self coldRecord][@"state"],@"armed");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:live],sourceBytes);
    NSURL *original = [[self.staging URLByAppendingPathComponent:[self coldRecord][@"originalDirectory"]] URLByAppendingPathComponent:@"Original.sqlite"];
    XCTAssertNotNil([NSData dataWithContentsOfURL:original]);
    XCTAssertTrue([RRDataBackuper commitColdRestoreAtStoreURL:live directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit); XCTAssertEqualObjects([self coldRecord][@"state"],@"committed");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:source],sourceBytes);
}
- (void)testColdRestoreInterruptionRollsBack {
    NSArray *oldAccounts = @[@[@"local",@"local"],@[@"old-local",@"local"]];
    NSArray *newAccounts = @[@[@"local",@"local"]];
    NSURL *live = [self fixtureWithAccounts:oldAccounts pending:NO];
    NSURL *source = [self fixtureWithAccounts:newAccounts pending:NO];
    NSError *error = nil; BOOL commit = NO;
    XCTAssertTrue([RRDataBackuper queueColdRestoreFromURL:source storeURL:live model:self.model directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertTrue(commit);
    NSURL *original = [[self.staging URLByAppendingPathComponent:[self coldRecord][@"originalDirectory"]] URLByAppendingPathComponent:@"Original.sqlite"];
    NSData *oldBytes = [NSData dataWithContentsOfURL:original];
    XCTAssertNotNil(oldBytes);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit); XCTAssertEqualObjects([self coldRecord][@"state"],@"rolled-back");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:live],oldBytes);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit);
}
- (void)testColdRestoreTamperingRejectsBeforeReplacement {
    NSArray *accounts = @[@[@"local",@"local"]];
    NSURL *live = [self fixtureWithAccounts:accounts pending:NO];
    NSURL *source = [self fixtureWithAccounts:accounts pending:NO];
    NSData *old = [NSData dataWithContentsOfURL:live];
    NSError *error = nil; BOOL commit = YES;
    XCTAssertTrue([RRDataBackuper queueColdRestoreFromURL:source storeURL:live model:self.model directory:self.staging error:&error]);
    NSURL *snapshot = [[self.staging URLByAppendingPathComponent:[self coldRecord][@"candidate"]] URLByAppendingPathComponent:@"Snapshot.sqlite"];
    XCTAssertTrue([[NSData data] writeToURL:snapshot atomically:YES]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit); XCTAssertEqualObjects([self coldRecord][@"state"],@"rejected");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:live],old);
}
- (void)testColdRestoreRejectsRemoteAndPending {
    NSArray *local = @[@[@"local",@"local"]];
    NSArray *remote = @[@[@"local",@"local"],@[@"remote",@"feedbin"]];
    NSURL *live = [self fixtureWithAccounts:remote pending:YES];
    NSURL *source = [self fixtureWithAccounts:local pending:NO];
    NSData *old = [NSData dataWithContentsOfURL:live];
    NSError *error = nil; BOOL commit = YES;
    XCTAssertFalse([RRDataBackuper queueColdRestoreFromURL:live storeURL:source model:self.model directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper queueColdRestoreFromURL:source storeURL:live model:self.model directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit); XCTAssertEqualObjects([self coldRecord][@"state"],@"rejected");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:live],old);
}
- (void)testColdRestoreMissingOriginalBlocksStartup {
    NSArray *accounts = @[@[@"local",@"local"]];
    NSURL *live = [self fixtureWithAccounts:accounts pending:NO];
    NSURL *source = [self fixtureWithAccounts:accounts pending:NO];
    NSError *error = nil; BOOL commit = NO;
    XCTAssertTrue([RRDataBackuper queueColdRestoreFromURL:source storeURL:live model:self.model directory:self.staging error:&error]);
    XCTAssertTrue([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertTrue(commit);
    NSURL *original = [[self.staging URLByAppendingPathComponent:[self coldRecord][@"originalDirectory"]] URLByAppendingPathComponent:@"Original.sqlite"];
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:original error:&error]);
    NSData *prior = [NSData dataWithContentsOfURL:live];
    XCTAssertFalse([RRDataBackuper prepareColdRestoreAtStoreURL:live model:self.model directory:self.staging needsCommit:&commit error:&error]);
    XCTAssertFalse(commit); XCTAssertNotNil(error);
    XCTAssertEqualObjects([self coldRecord][@"state"],@"armed");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:live],prior);
}

@end

#import "../Functions/CoreData/RRNumericState.h"
#import "../Functions/CoreData/RRNumericStateSQL.h"
#import "RRTestLegacyFixture.inc"

@interface RRLegacyNumericImportTests : XCTestCase
@property (nonatomic, strong) NSURL *root;
@property (nonatomic, strong) NSURL *source;
@property (nonatomic, strong) RRTestLegacyFixture *fixture;
@property (nonatomic, strong) NSManagedObjectContext *sortContext;
@end
@implementation RRLegacyNumericImportTests
- (void)setUp
{
    [super setUp];
    self.root = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    self.source = [self.root URLByAppendingPathComponent:@"Source" isDirectory:YES];
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:self.source withIntermediateDirectories:YES attributes:nil error:nil]);
    self.fixture = [[RRTestLegacyFixture alloc] initWithDirectory:self.source];
    XCTAssertNotNil(self.fixture);
}
- (void)tearDown
{
    if (self.fixture) [self.fixture close];
    self.fixture = nil;
    // The fixture directory must outlive every Core Data SQLite connection.
    NSManagedObjectContext *context = self.sortContext;
    __block NSPersistentStoreCoordinator *coordinator = nil;
    [context performBlockAndWait:^{
        coordinator = context.persistentStoreCoordinator;
        [context reset];
        context.persistentStoreCoordinator = nil;
    }];
    __block NSError *closeError = nil;
    __block BOOL closed = YES;
    [coordinator performBlockAndWait:^{
        for (NSPersistentStore *store in coordinator.persistentStores.copy) {
            if (![coordinator removePersistentStore:store error:&closeError]) {
                closed = NO;
                break;
            }
        }
        closed = closed && coordinator.persistentStores.count == 0;
    }];
    self.sortContext = nil;
    context = nil;
    coordinator = nil;
    XCTAssertTrue(closed, @"Sort fixture store must close before cleanup: %@", closeError);
    if (closed && self.root) {
        NSError *cleanupError = nil;
        XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:self.root error:&cleanupError], @"Fixture cleanup failed: %@", cleanupError);
    }
    [super tearDown];
}
- (NSArray<NSData *> *)closedPair
{
    [self.fixture sync];
    [self.fixture close];
    self.fixture = nil;
    NSData *data = [NSData dataWithContentsOfURL:[self.source URLByAppendingPathComponent:@"mmkv.default"]];
    NSData *meta = [NSData dataWithContentsOfURL:[self.source URLByAppendingPathComponent:@"mmkv.default.crc"]];
    XCTAssertNotNil(data); XCTAssertNotNil(meta);
    return data && meta ? @[data,meta] : @[];
}
- (NSURL *)importPair:(NSArray<NSData *> *)pair error:(NSError **)error
{
    if (pair.count != 2) return nil;
    return [RRNumericState importUnencryptedLegacyData:pair[0] metadata:pair[1] intoNewCandidateUnder:self.root error:error];
}
- (void)assertSourceMatches:(NSArray<NSData *> *)pair
{
    if (pair.count != 2) return;
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:[self.source URLByAppendingPathComponent:@"mmkv.default"]],pair[0]);
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:[self.source URLByAppendingPathComponent:@"mmkv.default.crc"]],pair[1]);
}
- (void)testSyntheticFileReplayAndStandaloneCandidate
{
    int64_t large = INT64_C(9007199254740993);
    XCTAssertTrue([self.fixture setInt64:1 forKey:@"IDX_REAL"]);
    XCTAssertTrue([self.fixture setFloat:-2.5f forKey:@"POS_REAL"]);
    XCTAssertTrue([self.fixture setString:@"fixture-value" forKey:@"obsolete"]);
    [self.fixture trim];
    XCTAssertTrue([self.fixture setInt64:large forKey:@"IDX_REAL"]);
    XCTAssertTrue([self.fixture setInt64:0 forKey:@"UPDATE_fixture"]);
    [self.fixture removeValueForKey:@"obsolete"];
    XCTAssertTrue([self.fixture setFloat:12.25f forKey:@"kOffsetMainList"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    NSURL *candidate = [self importPair:pair error:&error];
    XCTAssertNotNil(candidate); XCTAssertNil(error);
    if (!candidate) return;
    RRNumericAuthority *authority = [RRNumericAuthority activateImportedCandidateAtURL:candidate error:&error];
    XCTAssertNotNil(authority);
    NSDictionary *expected = @{@"IDX_REAL":@(large), @"POS_REAL":@(-2.5), @"UPDATE_fixture":@0, @"kOffsetMainList":@12.25};
    for (NSString *key in expected) {
        NSNumber *value = nil;
        XCTAssertTrue([authority readValueForKey:key value:&value error:&error]);
        XCTAssertEqualObjects(value,expected[key]);
    }
    NSNumber *missing = @1;
    XCTAssertTrue([authority readValueForKey:@"IDX_MISSING" value:&missing error:&error]);
    XCTAssertNil(missing);
    authority = nil;
    [self assertSourceMatches:pair];
}
- (void)testUnknownLiveKeyRejectsEntireImport
{
    XCTAssertTrue([self.fixture setInt64:42 forKey:@"IDX_REAL"]);
    XCTAssertTrue([self.fixture setString:@"fixture-value" forKey:@"unknown"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    XCTAssertNil([self importPair:pair error:&error]);
    XCTAssertEqual(error.code,3);
    XCTAssertEqualObjects([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root.path error:nil],@[@"Source"]);
    [self assertSourceMatches:pair];
}
- (void)testCorruptCRCRejectsWithoutPublishing
{
    XCTAssertTrue([self.fixture setInt64:42 forKey:@"IDX_REAL"]);
    NSArray<NSData *> *pair = [self closedPair];
    if (pair.count != 2) return;
    NSMutableData *bad = [pair[1] mutableCopy];
    ((uint8_t *)bad.mutableBytes)[0] ^= 1;
    NSError *error = nil;
    NSArray<NSData *> *corruptPair = @[pair[0], bad];
    XCTAssertNil([self importPair:corruptPair error:&error]);
    XCTAssertEqual(error.code,2);
    XCTAssertEqualObjects([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root.path error:nil],@[@"Source"]);
    [self assertSourceMatches:pair];
}
- (void)testInvalidKnownValueRejectsEntireImport
{
    XCTAssertTrue([self.fixture setDouble:1.25 forKey:@"POS_REAL"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    XCTAssertNil([self importPair:pair error:&error]);
    XCTAssertEqual(error.code,3);
    XCTAssertEqualObjects([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.root.path error:nil],@[@"Source"]);
    [self assertSourceMatches:pair];
}
- (void)testAuthorityActivationPersistsWritesAndPreservesSource
{
    XCTAssertTrue([self.fixture setInt64:INT64_C(9007199254740993) forKey:@"IDX_REAL"]);
    XCTAssertTrue([self.fixture setFloat:-2.5f forKey:@"POS_REAL"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    NSURL *candidate = [self importPair:pair error:&error];
    XCTAssertNotNil(candidate);
    if (!candidate) return;
    RRNumericAuthority *authority = [RRNumericAuthority activateImportedCandidateAtURL:candidate error:&error];
    XCTAssertNotNil(authority); XCTAssertNil(error);
    NSNumber *value = nil;
    XCTAssertTrue([authority readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertEqual(value.longLongValue,INT64_C(9007199254740993));
    XCTAssertTrue([authority readValueForKey:@"POS_REAL" value:&value error:&error]);
    XCTAssertEqualObjects(value,@(-2.5));
    XCTAssertTrue([authority writeInteger:71 forKey:@"IDX_REAL" error:&error]);
    XCTAssertTrue([authority writeFloat:1.123456789 forKey:@"POS_REAL" error:&error]);
    authority = nil;
    authority = [RRNumericAuthority openAtURL:candidate error:&error];
    XCTAssertNotNil(authority); XCTAssertNil(error);
    XCTAssertTrue([authority readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertEqualObjects(value,@71);
    XCTAssertTrue([authority readValueForKey:@"POS_REAL" value:&value error:&error]);
    XCTAssertEqual(value.doubleValue,(double)(float)1.123456789);
    NSNumber *excluded = nil;
    XCTAssertTrue([candidate.URLByDeletingLastPathComponent getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:&error]);
    XCTAssertFalse(excluded.boolValue);
    [self assertSourceMatches:pair];
}
- (void)testAuthorityRequiresExplicitActivationAndRejectsRepeat
{
    XCTAssertTrue([self.fixture setInt64:8 forKey:@"IDX_REAL"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    NSURL *candidate = [self importPair:pair error:&error];
    XCTAssertNotNil(candidate);
    if (!candidate) return;
    XCTAssertNil([RRNumericAuthority openAtURL:candidate error:&error]);
    XCTAssertNotNil(error);
    RRNumericAuthority *authority = [RRNumericAuthority activateImportedCandidateAtURL:candidate error:&error];
    XCTAssertNotNil(authority); XCTAssertNil(error);
    XCTAssertTrue([authority writeInteger:9 forKey:@"IDX_REAL" error:&error]);
    XCTAssertNil([RRNumericAuthority activateImportedCandidateAtURL:candidate error:&error]);
    XCTAssertNotNil(error);
    authority = nil;
    authority = [RRNumericAuthority openAtURL:candidate error:&error];
    NSNumber *value = nil;
    XCTAssertTrue([authority readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertEqualObjects(value,@9);
}
- (void)testAuthorityRejectsMirrorMissingAndCorruptStore
{
    NSURL *missing = [self.root URLByAppendingPathComponent:@"missing.sqlite"];
    NSError *error = nil;
    XCTAssertNil([RRNumericAuthority openAtURL:missing error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:missing.path]);
    NSURL *mirrorFile = [self.root URLByAppendingPathComponent:@"Unsealed.sqlite"];
    sqlite3 *db = NULL;
    XCTAssertEqual(sqlite3_open(mirrorFile.fileSystemRepresentation,&db),SQLITE_OK);
    XCTAssertEqual(RRNumericSchema(db),SQLITE_OK);
    XCTAssertEqual(sqlite3_close(db),SQLITE_OK);
    XCTAssertNil([RRNumericAuthority activateImportedCandidateAtURL:mirrorFile error:&error]);
    XCTAssertNotNil(error);
    XCTAssertNil([RRNumericAuthority openAtURL:mirrorFile error:&error]);
    XCTAssertNotNil(error);
    NSURL *corrupt = [self.root URLByAppendingPathComponent:@"corrupt.sqlite"];
    NSData *bytes = [@"not a database" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([bytes writeToURL:corrupt atomically:YES]);
    XCTAssertNil([RRNumericAuthority openAtURL:corrupt error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:corrupt],bytes);
}
- (void)testAuthorityDistinguishesMissingZeroAndInvalidValues
{
    XCTAssertTrue([self.fixture setInt64:0 forKey:@"IDX_REAL"]);
    NSArray *pair = [self closedPair];
    NSError *error = nil;
    NSURL *candidate = [self importPair:pair error:&error];
    XCTAssertNotNil(candidate);
    if (!candidate) return;
    RRNumericAuthority *authority = [RRNumericAuthority activateImportedCandidateAtURL:candidate error:&error];
    XCTAssertNotNil(authority);
    NSNumber *value = @9;
    XCTAssertTrue([authority readValueForKey:@"IDX_MISSING" value:&value error:&error]);
    XCTAssertNil(value); XCTAssertNil(error);
    XCTAssertTrue([authority readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertEqualObjects(value,@0);
    XCTAssertFalse([authority writeFloat:3.0 forKey:@"IDX_REAL" error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse([authority writeInteger:3 forKey:@"unknown" error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse([authority writeFloat:INFINITY forKey:@"POS_REAL" error:&error]);
    XCTAssertNotNil(error);
    XCTAssertTrue([authority readValueForKey:@"POS_REAL" value:&value error:&error]);
    XCTAssertNil(value); XCTAssertNil(error);
    XCTAssertTrue([authority readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertEqualObjects(value,@0);
}
- (void)testStartupMigratesAndRoutesBusinessValuesWithoutLegacyFallback
{
    XCTAssertTrue([self.fixture setInt64:12 forKey:@"IDX_REAL"]);
    XCTAssertTrue([self.fixture setFloat:3.5f forKey:@"POS_REAL"]);
    NSArray *pair = [self closedPair];
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); XCTAssertNil(error); XCTAssertTrue(state.authoritySelected);
    if (!state) return;
    XCTAssertEqual([state integerForKey:@"IDX_REAL"],12);
    XCTAssertEqual([state floatForKey:@"POS_REAL"],3.5);
    int32_t sequence = -1;
    XCTAssertTrue([state reserveSortForKey:@"IDX_REAL" value:&sequence error:&error]);
    XCTAssertEqual(sequence,12);
    [state setFloat:7.25 forKey:@"POS_REAL"];
    [state setInteger:0 forKey:@"UPDATE_fixture"];
    state = nil;
    state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); XCTAssertNil(error);
    XCTAssertEqual([state integerForKey:@"IDX_REAL"],13);
    XCTAssertEqual([state floatForKey:@"POS_REAL"],7.25);
    NSNumber *value = nil;
    XCTAssertTrue([state readValueForKey:@"UPDATE_fixture" value:&value error:&error]);
    XCTAssertEqualObjects(value,@0);
    [self assertSourceMatches:pair];
}
- (void)testStartupRejectsUnknownNamedStoreWithoutPublishing
{
    NSArray *pair = [self closedPair];
    NSURL *extra = [self.source URLByAppendingPathComponent:@"unknown-named-store"];
    XCTAssertTrue([[NSData data] writeToURL:extra atomically:YES]);
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    XCTAssertNil([RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error]);
    XCTAssertEqual(error.code,16);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:[support URLByAppendingPathComponent:@"PageswellNumericAuthority-v1"].path]);
    [self assertSourceMatches:pair];
}
- (void)testStartupRejectsIncompleteLegacyPairWithoutPublishing
{
    XCTAssertTrue([self.fixture setInt64:9 forKey:@"IDX_REAL"]);
    NSArray *pair = [self closedPair];
    NSURL *meta = [self.source URLByAppendingPathComponent:@"mmkv.default.crc"];
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:meta error:nil]);
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    XCTAssertNil([RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects([NSFileManager.defaultManager contentsOfDirectoryAtPath:support.path error:nil],@[]);
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:[self.source URLByAppendingPathComponent:@"mmkv.default"]],pair.firstObject);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:meta.path]);
}
- (void)testStartupNeverReimportsWhenSelectedDatabaseIsMissing
{
    XCTAssertTrue([self.fixture setInt64:9 forKey:@"IDX_REAL"]);
    NSArray *pair = [self closedPair];
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    @autoreleasepool {
        RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
        XCTAssertNotNil(state); XCTAssertNil(error);
        if (!state) return;
        [state setInteger:88 forKey:@"IDX_REAL"];
    }
    NSURL *active = [support URLByAppendingPathComponent:@"PageswellNumericAuthority-v1" isDirectory:YES];
    NSURL *live = [active URLByAppendingPathComponent:@"Numeric.sqlite"];
    XCTAssertTrue([NSFileManager.defaultManager removeItemAtURL:live error:nil]);
    XCTAssertNil([RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error]);
    XCTAssertNotNil(error);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:live.path]);
    [self assertSourceMatches:pair];
}
- (void)testStartupFreshStoreAndSortOverflow
{
    (void)[self closedPair];
    NSURL *emptyLegacy = [self.root URLByAppendingPathComponent:@"NeverCreated" isDirectory:YES];
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:emptyLegacy error:&error];
    XCTAssertNotNil(state); XCTAssertNil(error);
    if (!state) return;
    NSNumber *value = @9;
    XCTAssertTrue([state readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertNil(value);
    [state setInteger:INT32_MAX forKey:@"IDX_REAL"];
    int32_t sequence = -1;
    XCTAssertTrue([state reserveSortForKey:@"IDX_REAL" value:&sequence error:&error]);
    XCTAssertEqual(sequence,INT32_MAX);
    XCTAssertFalse([state reserveSortForKey:@"IDX_REAL" value:&sequence error:&error]);
    XCTAssertNotNil(error);
    XCTAssertEqual([state integerForKey:@"IDX_REAL"],(NSInteger)INT32_MAX+1);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:emptyLegacy.path]);
}
- (void)testStartupAcceptsUnwrittenZeroHeaderWithoutChangingSource
{
    (void)[self closedPair];
    NSData *data = [NSMutableData dataWithLength:4096];
    NSData *meta = [NSMutableData dataWithLength:4096];
    XCTAssertTrue([data writeToURL:[self.source URLByAppendingPathComponent:@"mmkv.default"] atomically:YES]);
    XCTAssertTrue([meta writeToURL:[self.source URLByAppendingPathComponent:@"mmkv.default.crc"] atomically:YES]);
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    NSError *error = nil;
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); XCTAssertNil(error);
    NSNumber *value = @9;
    XCTAssertTrue([state readValueForKey:@"IDX_REAL" value:&value error:&error]);
    XCTAssertNil(value);
    NSArray *pair = @[data,meta];
    [self assertSourceMatches:pair];
}
- (NSManagedObjectContext *)sortFixtureContext
{
    NSManagedObjectModel *model = [NSManagedObjectModel new];
    NSMutableArray *entities = [NSMutableArray array];
    for (NSString *name in @[@"EntityFeedArticle", @"EntityFeedInfo", @"EntityFeedStyle", @"EntityHub"]) {
        NSEntityDescription *entity = [NSEntityDescription new];
        entity.name = name; entity.managedObjectClassName = @"NSManagedObject";
        NSAttributeDescription *sort = [NSAttributeDescription new];
        sort.name = @"sort"; sort.attributeType = NSInteger32AttributeType; sort.optional = YES;
        entity.properties = @[sort]; [entities addObject:entity];
    }
    model.entities = entities;
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    NSPersistentStore *store = [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:[self.root URLByAppendingPathComponent:@"SortFixture.sqlite"] options:nil error:&error];
    XCTAssertNotNil(store); XCTAssertNil(error);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = coordinator;
    self.sortContext = context;
    return context;
}
- (void)testSortReconciliationRaisesOnlyStaleCounters
{
    (void)[self closedPair];
    NSError *error = nil;
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); if (!state) return;
    [state setInteger:2 forKey:@"IDX_ENTITYFEEDARTICLE"];
    [state setInteger:100 forKey:@"IDX_ENTITYFEEDINFO"];
    NSManagedObjectContext *context = [self sortFixtureContext];
    [context performBlockAndWait:^{
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValue:@48 forKey:@"sort"];
        NSManagedObject *feed = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedInfo" inManagedObjectContext:context];
        [feed setValue:@12 forKey:@"sort"];
        NSError *saveError = nil; XCTAssertTrue([context save:&saveError]); XCTAssertNil(saveError);
    }];
    XCTAssertTrue([state reconcileSortCountersInContext:context error:&error]); XCTAssertNil(error);
    XCTAssertTrue([state reconcileSortCountersInContext:context error:&error]);
    int32_t sort = -1;
    XCTAssertTrue([state reserveSortForKey:@"IDX_ENTITYFEEDARTICLE" value:&sort error:&error]); XCTAssertEqual(sort,49);
    XCTAssertTrue([state reserveSortForKey:@"IDX_ENTITYFEEDINFO" value:&sort error:&error]); XCTAssertEqual(sort,100);
    XCTAssertTrue([state reserveSortForKey:@"IDX_ENTITYHUB" value:&sort error:&error]); XCTAssertEqual(sort,0);
}
- (void)testSortReconciliationFailureBlocksAllocationUntilRetry
{
    (void)[self closedPair];
    NSError *error = nil;
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); if (!state) return;
    [state setInteger:3 forKey:@"IDX_ENTITYFEEDARTICLE"];
    NSManagedObjectContext *unavailable = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    XCTAssertFalse([state reconcileSortCountersInContext:unavailable error:&error]); XCTAssertNotNil(error);
    int32_t sort = -1;
    XCTAssertFalse([state reserveSortForKey:@"IDX_ENTITYFEEDARTICLE" value:&sort error:&error]); XCTAssertEqual(sort,-1);
    XCTAssertEqual([state integerForKey:@"IDX_ENTITYFEEDARTICLE"],3);
    NSManagedObjectContext *context = [self sortFixtureContext];
    XCTAssertTrue([state reconcileSortCountersInContext:context error:&error]);
    XCTAssertTrue([state reserveSortForKey:@"IDX_ENTITYFEEDARTICLE" value:&sort error:&error]); XCTAssertEqual(sort,3);
}
- (void)testSortReconciliationRetainsExhaustedCounter
{
    (void)[self closedPair];
    NSError *error = nil;
    NSURL *support = [self.root URLByAppendingPathComponent:@"Support" isDirectory:YES];
    RRNumericState *state = [RRNumericState openOrMigrateAuthorityUnderSupport:support legacyDirectory:self.source error:&error];
    XCTAssertNotNil(state); if (!state) return;
    NSManagedObjectContext *context = [self sortFixtureContext];
    [context performBlockAndWait:^{
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValue:@(INT32_MAX) forKey:@"sort"];
        NSError *saveError = nil; XCTAssertTrue([context save:&saveError]); XCTAssertNil(saveError);
    }];
    XCTAssertTrue([state reconcileSortCountersInContext:context error:&error]);
    XCTAssertEqual([state integerForKey:@"IDX_ENTITYFEEDARTICLE"],(NSInteger)INT32_MAX+1);
    int32_t sort = -1;
    XCTAssertFalse([state reserveSortForKey:@"IDX_ENTITYFEEDARTICLE" value:&sort error:&error]); XCTAssertNotNil(error);
}
- (void)testIsolatedHostLaunchSelectsAuthorityAndReconcilesSort
{
    XCTAssertEqualObjects(NSBundle.mainBundle.bundleIdentifier,@"org.pageswell.numericaudit.rework-reader");
    RRNumericState *state = [RRNumericState sharedState];
    XCTAssertTrue(state.authoritySelected);
    XCTAssertTrue(state.sortReconciliationCompleted);
    NSError *error = nil;
    NSNumber *value = nil;
    XCTAssertTrue([state readValueForKey:@"IDX_ENTITYFEEDARTICLE" value:&value error:&error]); XCTAssertNil(error);
    // A real startup failure would block this reservation. Only the audit sandbox is written.
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.numericaudit.rework-reader"]) return;
    int32_t sort = -1;
    XCTAssertTrue([state reserveSortForKey:@"IDX_ENTITYFEEDARTICLE" value:&sort error:&error]); XCTAssertNil(error);
}
@end

// This test is run twice in different processes using the same isolated app data.
// It does not open the legacy SDK store or fabricate a migration in the test.
@interface RRNumericUpgradeLaunchTests : XCTestCase
@end
@implementation RRNumericUpgradeLaunchTests
- (void)testSeededUpgradeAcrossColdLaunches
{
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
#if DEBUG && TARGET_OS_SIMULATOR
    XCTSkipUnless([bundleID hasPrefix:@"org.pageswell.numericupgradeaudit.run"] && [bundleID hasSuffix:@".rework-reader"], @"Requires the seeded numeric upgrade audit identity");
#else
    XCTSkipUnless(NO, @"Requires a Debug simulator build");
    return;
#endif
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSURL *marker = [documents URLByAppendingPathComponent:@"PageswellNumericUpgradeAudit.json"];
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:marker options:0 error:&error];
    XCTAssertNotNil(data); XCTAssertNil(error); if (!data) return;
    NSDictionary *record = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    XCTAssertTrue([record isKindOfClass:NSDictionary.class]); XCTAssertNil(error);
    if (![record isKindOfClass:NSDictionary.class]) return;
    NSInteger phase = [record[@"phase"] integerValue];
    XCTAssertTrue(phase == 0 || phase == 1); if (phase != 0 && phase != 1) return;
    NSInteger pid = NSProcessInfo.processInfo.processIdentifier;
    RRNumericState *state = RRNumericState.sharedState;
    XCTAssertTrue(state.authoritySelected);
    XCTAssertTrue(state.sortReconciliationCompleted);
    if (!state.authoritySelected || !state.sortReconciliationCompleted) return;
    NSNumber *value = nil;
    XCTAssertTrue([state readValueForKey:@"POS_UPGRADE_AUDIT" value:&value error:&error]); XCTAssertNil(error);
    XCTAssertEqualObjects(value, phase == 0 ? @3.5 : @7.25);
    XCTAssertTrue([state readValueForKey:@"IDX_UPGRADE_AUDIT" value:&value error:&error]); XCTAssertNil(error);
    XCTAssertEqualObjects(value, @(INT64_C(9007199254740993)));
    XCTAssertTrue([state readValueForKey:@"UPDATE_upgrade-audit" value:&value error:&error]); XCTAssertNil(error);
    XCTAssertEqualObjects(value, phase == 0 ? @42 : @0);
    XCTAssertTrue([state readValueForKey:@"POS_REMOVED_AUDIT" value:&value error:&error]); XCTAssertNil(value); XCTAssertNil(error);
    // The historical list offset can legitimately be overwritten by the actual UI.
    // Check zero-value persistence on a separate synthetic UPDATE_ key instead.
    if (phase == 0) {
        [state setFloat:7.25 forKey:@"POS_UPGRADE_AUDIT"];
        [state setInteger:0 forKey:@"UPDATE_upgrade-audit"];
        XCTAssertTrue([state readValueForKey:@"POS_UPGRADE_AUDIT" value:&value error:&error]); XCTAssertEqualObjects(value,@7.25); XCTAssertNil(error);
        XCTAssertTrue([state readValueForKey:@"UPDATE_upgrade-audit" value:&value error:&error]); XCTAssertEqualObjects(value,@0); XCTAssertNil(error);
    } else {
        XCTAssertNotEqual(pid, [record[@"pid"] integerValue]);
    }
    NSDictionary *next = @{@"phase":@(phase+1), @"pid":@(pid)};
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:next options:0 error:&error];
    XCTAssertNotNil(encoded); XCTAssertNil(error);
    XCTAssertTrue([encoded writeToURL:marker options:NSDataWritingAtomic error:&error]); XCTAssertNil(error);
}
@end

@import WebKit;
@interface RRMathJaxOfflineTests : XCTestCase
@end
@implementation RRMathJaxOfflineTests
- (void)testLocalMathJaxRendersWithoutNetwork
{
    NSURL *script = [NSBundle.mainBundle URLForResource:@"MathJax" withExtension:@"js" subdirectory:@"MathJax"];
    XCTAssertNotNil(script); if (!script) return;
    XCTestExpectation *done = [self expectationWithDescription:@"Compact MathJax renders five formulas, uses WOFF fonts and rejects a stale renderer preference"];
    NSString *rule = @"[{\"trigger\":{\"url-filter\":\"^https?://\"},\"action\":{\"type\":\"block\"}}]";
    [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"PageswellMathJaxOffline" encodedContentRuleList:rule completionHandler:^(WKContentRuleList *list, NSError *error) {
        if (!list || error) { XCTFail(@"Network isolation failed: %@",error); [done fulfill]; return; }
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        [config.userContentController addContentRuleList:list];
        WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0,0,320,600) configuration:config];
        NSString *html = [NSString stringWithFormat:@"<!doctype html><meta charset=utf-8>"
                          @"<script type='text/x-mathjax-config'>var oldGet=MathJax.HTML.Cookie.Get;MathJax.HTML.Cookie.Get=function(n,o){var r=oldGet.call(this,n,o);if(n==='menu'){r.renderer='SVG';r.showRenderer=true;r.showFontMenu=true;window.pwOldRendererSeeded=true;}return r;};</script>"
                          @"<script src=\"%@?config=TeX-MML-AM_CHTML,Pageswell-CommonHTML\" async></script>"
                          @"<p>\\(x^2\\)</p><p>$$\\frac{1}{2}$$</p>"
                          @"<p>$$\\int_0^\\infty e^{-x^2}\\,dx+\\left[\\begin{matrix}1&2\\\\3&4\\end{matrix}\\right]+\\vec{x}+\\not=+\\mathbb{R}+\\mathfrak{g}$$</p>"
                          @"<math xmlns='http://www.w3.org/1998/Math/MathML'><msqrt><mn>2</mn></msqrt></math><p>`sqrt(x^2)`</p>",script.absoluteString];
        [web loadHTMLString:html baseURL:NSBundle.mainBundle.resourceURL];
        __block NSUInteger attempts = 0;
        __block void (^poll)(void) = nil;
        poll = ^{
            [web evaluateJavaScript:@"!!(window.pwOldRendererSeeded && window.MathJax && MathJax.Hub && MathJax.Hub.config.menuSettings.renderer==='CommonHTML' && MathJax.Menu && MathJax.Menu.menu && MathJax.Menu.menu.FindId('Settings','Renderer').hidden && MathJax.Menu.menu.FindId('Settings','FontPrefs').hidden && MathJax.Hub.getAllJax().length===5 && document.querySelectorAll('.mjx-chtml').length>=5 && !document.querySelector('.MathJax_Error,.mjx-merror') && document.fonts && document.fonts.status==='loaded' && Array.from(document.fonts).some(function(f){return f.status==='loaded' && /MJX|MathJax/i.test(f.family);}) && !Array.from(document.fonts).some(function(f){return f.status==='error' && /MJX|MathJax/i.test(f.family);}))" completionHandler:^(id value, NSError *jsError) {
                if ([value isKindOfClass:NSNumber.class] && [value boolValue]) { poll = nil; [done fulfill]; return; }
                if (++attempts >= 100) { XCTFail(@"MathJax local rendering/fonts did not complete: %@",jsError); poll = nil; [done fulfill]; return; }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),poll);
            }];
        };
        poll();
    }];
    [self waitForExpectationsWithTimeout:40 handler:nil];
}
@end

@interface RRRetiredDeveloperSurfaceTests : XCTestCase
@end
@implementation RRRetiredDeveloperSurfaceTests
- (void)testRetiredDeveloperSurfaceIsAbsent {
    NSArray<NSString *> *names = @[@"UUTest", @"UUTableViewController", @"RRTest", @"ActionTest", @"OttoFPSButton", @"PWToastView"];
    for (NSString *name in names) {
        XCTAssertNil(NSClassFromString(name), @"Retired class is linked: %@", name);
    }
    Class loader = NSClassFromString(@"RRFeedLoader");
    XCTAssertNotNil(loader);
    XCTAssertFalse([loader instancesRespondToSelector:NSSelectorFromString(@"loadOfficalWithInfoBlock:itemBlock:errorBlock:finishBlock:")]);
}
@end
