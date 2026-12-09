#import <Foundation/Foundation.h>
@class NSManagedObject, NSManagedObjectContext;

NS_ASSUME_NONNULL_BEGIN
@interface RRPendingActionStore : NSObject
/// Call in the same managed-object context before saving a local article edit.
+ (void)captureChangesForArticle:(NSManagedObject *)article;
+ (BOOL)markArticlesReadMatchingPredicate:(NSPredicate *)predicate inContext:(NSManagedObjectContext *)context count:(NSUInteger *)count error:(NSError **)error;
+ (BOOL)applyLocalValues:(NSDictionary *)values toArticleUUID:(NSString *)uuid inContext:(NSManagedObjectContext *)context error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
