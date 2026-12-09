#import <Foundation/Foundation.h>
@class NSManagedObject;
@class NSManagedObjectID;
@class NSManagedObjectContext;
@class MWFeedInfo;

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const RRAccountsDidChangeNotification;
extern NSNotificationName const RRAccountSyncPolicyDidChangeNotification;

typedef NS_ENUM(NSInteger, RRAccountSyncPolicy) {
    RRAccountSyncPolicyBackground = 0,
    RRAccountSyncPolicyOnStart = 1,
    RRAccountSyncPolicyManual = 2,
};

static inline BOOL RRAccountSyncPolicyAllowsAutomaticRefresh(RRAccountSyncPolicy policy, BOOL background)
{
    return policy == RRAccountSyncPolicyBackground || (!background && policy == RRAccountSyncPolicyOnStart);
}

@interface RRAccountStore : NSObject

/// Called after MagicalRecord has opened the persistent store. Safe to call again.
+ (BOOL)ensureLocalAccount:(NSError * _Nullable * _Nullable)error;
// During an armed restore, only normalize Core Data; do not touch defaults or Keychain.
+ (BOOL)ensureLocalAccount:(NSError * _Nullable * _Nullable)error reconcileExternalState:(BOOL)reconcileExternalState;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)accounts:(NSError * _Nullable * _Nullable)error;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)visibleAccounts:(NSError * _Nullable * _Nullable)error;
+ (NSString *)localAccountID;
/// The seed account keeps its original `local` ID; additional Local accounts use independent IDs.
+ (nullable NSString *)createAdditionalLocalAccount:(NSError * _Nullable * _Nullable)error;
+ (BOOL)isLocalAccountID:(NSString *)accountID;
+ (nullable NSDate *)lastLocalRefreshDateForAccountID:(NSString *)accountID;
+ (void)recordLocalRefreshForAccountID:(NSString *)accountID;
+ (void)importLocalOPMLAtURL:(NSURL *)URL accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)subscribeLocalFeed:(MWFeedInfo *)info folder:(nullable NSString *)folder accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)subscribeLocalFeed:(MWFeedInfo *)info folder:(nullable NSString *)folder completion:(void (^)(NSError * _Nullable error))completion;
+ (nullable NSManagedObject *)reattachLocalArticleWithIdentifier:(nullable NSString *)identifier link:(nullable NSString *)link toFeed:(NSManagedObject *)feed inContext:(NSManagedObjectContext *)context error:(NSError * _Nullable * _Nullable)error;
+ (void)unsubscribeLocalFeedID:(NSManagedObjectID *)feedID completion:(void (^)(NSError * _Nullable error))completion;
+ (BOOL)activateLocalAccount:(NSError * _Nullable * _Nullable)error;
+ (void)importLocalOPMLAtURL:(NSURL *)URL completion:(void (^)(NSError * _Nullable error))completion;
+ (void)removeAccountWithID:(NSString *)accountID
                completion:(void (^)(BOOL removed, NSError * _Nullable error))completion;
// Remote connection identity snapshot and credential commit. Callers must check the snapshot error before starting authentication.
+ (nullable NSString *)remoteAccountIDForKind:(NSString *)kind name:(NSString *)name baseURL:(NSString *)baseURL inContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (nullable NSString *)commitRemoteAccountKind:(NSString *)kind name:(NSString *)name baseURL:(NSString *)baseURL expectedAccountID:(nullable NSString *)expectedAccountID inContext:(NSManagedObjectContext *)context defaults:(NSUserDefaults *)defaults storeCredential:(BOOL (^)(NSString *accountID))storeCredential removeCredential:(BOOL (^)(NSString *accountID))removeCredential error:(NSError **)error;
// Wall-clock completion time, independent of the persisted article cursor.
+ (nullable NSDate *)lastSyncDateForAccountID:(NSString *)accountID;
+ (BOOL)hasImportedDataForAccountID:(NSString *)accountID;
+ (void)recordSuccessfulSyncForAccountID:(NSString *)accountID;
+ (NSString *)titleForAccount:(NSDictionary<NSString *, NSString *> *)account;
+ (void)setTitle:(NSString *)title forAccountID:(NSString *)accountID;
+ (void)initializeSyncPolicyForNewAccountID:(NSString *)accountID;
+ (RRAccountSyncPolicy)syncPolicyForAccountID:(NSString *)accountID;
+ (void)setSyncPolicy:(RRAccountSyncPolicy)policy forAccountID:(NSString *)accountID;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)automaticRefreshAccountsFromAccounts:(NSArray<NSDictionary<NSString *, NSString *> *> *)accounts background:(BOOL)background;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)automaticRefreshAccountsInBackground:(BOOL)background error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)marksReadOnScrollForAccountID:(nullable NSString *)accountID;
+ (void)setMarksReadOnScroll:(BOOL)enabled forAccountID:(nullable NSString *)accountID;
+ (void)assignLocalAccountIfNeeded:(NSManagedObject *)object;
+ (BOOL)editLocalFeedID:(NSManagedObjectID *)feedID title:(NSString *)title folders:(NSSet<NSString *> *)names error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)renameLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID title:(NSString *)title error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)deleteLocalFolderID:(NSManagedObjectID *)folderID accountID:(NSString *)accountID error:(NSError * _Nullable * _Nullable)error;
// Apply only confirmed remote metadata, leaving articles, cursor and other accounts unchanged.
+ (BOOL)applyRemoteFeedID:(NSString *)feedID accountID:(NSString *)accountID kind:(NSString *)kind title:(nullable NSString *)title folders:(nullable NSDictionary<NSString *, NSString *> *)folders error:(NSError * _Nullable * _Nullable)error;
+ (nullable NSString *)addLocalFeedID:(NSManagedObjectID *)feedID toFolderNamed:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)removeLocalFeedID:(NSManagedObjectID *)feedID fromFolderID:(NSManagedObjectID *)folderID error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)removeMissingFeedsForAccount:(NSManagedObject *)account keptRemoteIDs:(NSSet<NSString *> *)remoteIDs error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
