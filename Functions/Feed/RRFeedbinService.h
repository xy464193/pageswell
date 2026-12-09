#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface RRFeedbinService : NSObject

/// Verifies credentials before saving them. The password is stored only in Keychain.
+ (void)connectEmail:(NSString *)email password:(NSString *)password completion:(void (^)(NSString * _Nullable accountID, NSError * _Nullable error))completion;
+ (BOOL)removeStoredCredentialsForAccountID:(NSString *)accountID;
+ (void)syncAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)sendPendingActionsForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)subscribeURL:(NSString *)feedURL accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)unsubscribeFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)renameFolder:(NSString *)oldName to:(NSString *)newName accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)deleteFolder:(NSString *)name accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)renameFeedID:(NSString *)feedID title:(NSString *)title accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable))completion;
+ (void)addFolder:(NSString *)name toFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
+ (void)removeFolder:(NSString *)name fromFeedID:(NSString *)feedID accountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
