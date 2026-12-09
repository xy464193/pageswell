#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const RRFreshRSSServiceErrorDomain;
enum { RRFreshRSSSyncPendingChanges = 23 };

// One pull only. Cancellation never interrupts durable pending-action writes.
@interface RRFreshRSSPullControl : NSObject
- (void)cancel;
@end

@interface RRFreshRSSService : NSObject

+ (void)connectURL:(NSString *)url username:(NSString *)username password:(NSString *)password completion:(void (^)(NSString * _Nullable accountID, NSError * _Nullable error))completion;
+ (BOOL)removeStoredCredentialsForAccountID:(NSString *)accountID;
+ (void)syncAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)syncAccountID:(NSString *)accountID resultCompletion:(void (^)(NSUInteger savedArticles, NSError * _Nullable error))completion;
+ (void)syncAccountID:(NSString *)accountID control:(nullable RRFreshRSSPullControl *)control resultCompletion:(void (^)(NSUInteger savedArticles, NSError * _Nullable error))completion;
+ (void)sendPendingActionsForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)subscribeURL:(NSString *)feedURL accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)unsubscribeFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)renameFolder:(NSString *)oldName to:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)deleteFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)editFeedID:(NSString *)feedID title:(nullable NSString *)title folder:(nullable NSString *)folder removedFolder:(nullable NSString *)removedFolder accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion;
+ (void)moveFeedID:(NSString *)feedID toFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)removeFeedID:(NSString *)feedID fromFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
