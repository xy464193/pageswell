#import "RRPendingActionStore.h"
@import CoreData;

@implementation RRPendingActionStore

+ (void)captureChangesForArticle:(NSManagedObject *)article
{
    [self captureChangesForArticle:article error:nil];
}

+ (BOOL)captureChangesForArticle:(NSManagedObject *)article error:(NSError **)error
{
    if (![article.entity.name isEqualToString:@"EntityFeedArticle"] || article.isInserted) return YES;
    NSManagedObject *account = [article valueForKeyPath:@"feed.account"];
    if (![@[@"feedbin", @"freshrss"] containsObject:[account valueForKey:@"kind"] ?: @""]) return YES;
    NSString *accountID = [account valueForKey:@"uuid"];
    NSString *remoteID = [article valueForKey:@"remoteID"];
    if (!accountID.length || !remoteID.length) {
        if(error) *error=[NSError errorWithDomain:@"RRPendingAction" code:1 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable",nil)}];
        return NO;
    }
    NSDictionary *changes = article.changedValues;
    NSManagedObjectContext *context = article.managedObjectContext;
    for (NSString *kind in @[@"readed", @"liked"]) {
        if (!changes[kind]) continue;
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.predicate = [NSPredicate predicateWithFormat:@"accountID == %@ AND articleRemoteID == %@ AND kind == %@", accountID, remoteID, kind];
        request.fetchLimit = 1;
        NSArray *matches = [context executeFetchRequest:request error:error];
        if (!matches) return NO;
        NSManagedObject *action = matches.firstObject;
        if (!action) {
            action = [NSEntityDescription insertNewObjectForEntityForName:@"ReaderPendingAction" inManagedObjectContext:context];
            [action setValue:NSUUID.UUID.UUIDString forKey:@"uuid"];
            [action setValue:accountID forKey:@"accountID"];
            [action setValue:remoteID forKey:@"articleRemoteID"];
            [action setValue:kind forKey:@"kind"];
        }
        [action setValue:[article valueForKey:kind] forKey:@"desiredValue"];
        [action setValue:NSDate.date forKey:@"createdAt"];
    }
    return YES;
}

+ (BOOL)applyLocalValues:(NSDictionary *)values toArticleUUID:(NSString *)uuid inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
    __block NSError *failure=nil; __block BOOL success=NO;
    if (!context || !uuid.length || !values.count || ![[NSSet setWithArray:values.allKeys] isSubsetOfSet:[NSSet setWithArray:@[@"readed",@"liked",@"likedTime",@"lastread",@"readlater",@"readlatertime"]]]) {
        if(error) *error=[NSError errorWithDomain:@"RRPendingAction" code:2 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action",nil)}]; return NO;
    }
    [context performBlockAndWait:^{
        NSFetchRequest *request=[NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate=[NSPredicate predicateWithFormat:@"uuid == %@",uuid]; request.fetchLimit=2;
        NSArray *matches=[context executeFetchRequest:request error:&failure];
        if(matches.count!=1){ if(!failure) failure=[NSError errorWithDomain:@"RRPendingAction" code:3 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action",nil)}]; return; }
        NSManagedObject *article=matches.firstObject;
        // Never roll back unrelated, pre-existing edits when this operation fails.
        if (context.hasChanges && ![context save:&failure]) return;
        [values enumerateKeysAndObjectsUsingBlock:^(NSString *key,id value,BOOL *stop){ [article setValue:value==NSNull.null?nil:value forKey:key]; }];
        if (![self captureChangesForArticle:article error:&failure] || ![context save:&failure]) { [context rollback]; return; }
        success=YES;
    }];
    if(!success && !failure) failure=[NSError errorWithDomain:@"RRPendingAction" code:4 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action",nil)}];
    if(error)*error=failure; return success;
}

+ (BOOL)markArticlesReadMatchingPredicate:(NSPredicate *)predicate inContext:(NSManagedObjectContext *)context count:(NSUInteger *)count error:(NSError **)error
{
    __block NSError *failure = nil;
    __block NSUInteger changed = 0;
    __block BOOL success = NO;
    if (count) *count = 0;
    if (!context || !predicate) {
        if (error) *error = [NSError errorWithDomain:@"RRPendingAction" code:2 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action", nil)}];
        return NO;
    }
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[predicate, [NSPredicate predicateWithFormat:@"readed == NO"]]];
        NSArray<NSManagedObject *> *articles = [context executeFetchRequest:request error:&failure];
        if (!articles) return;
        if (context.hasChanges && ![context save:&failure]) return;
        for (NSManagedObject *article in articles) {
            [article setValue:@YES forKey:@"readed"];
            if (![self captureChangesForArticle:article error:&failure]) { [context rollback]; return; }
        }
        if (context.hasChanges && ![context save:&failure]) { [context rollback]; return; }
        changed = articles.count;
        success = YES;
    }];
    if (!success && !failure) failure = [NSError errorWithDomain:@"RRPendingAction" code:4 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action", nil)}];
    if (count) *count = changed;
    if (error) *error = failure;
    return success;
}

@end
