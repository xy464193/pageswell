//
//  RRListInputer.m
//  rework-reader
//
//  Created by 张超 on 2019/2/22.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRListInputer.h"
#import "RRCoreDataModel.h"
#import "EntityFeedArticle+CoreDataClass.h"
#import "EntityFeedArticle+Ext.h"
@import MagicalRecord;

@import DateTools;

@interface MVPCoredataInput (RRListFetchedSections)
- (NSFetchedResultsController *)fetch;
@end

@implementation RRListInputer

- (instancetype)init
{
    self = [super init];
    if (self) {
        self.pageCount = 20;
        self.currentPage = 1;
    }
    return self;
}

- (Class)mvp_modelClass
{
    return NSClassFromString(@"EntityFeedArticle");
}

- (NSArray<NSSortDescriptor *> *)sortDescriptors
{
    if (self.groupsArticlesByDay) {
        return @[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO],
                 [NSSortDescriptor sortDescriptorWithKey:@"sort" ascending:NO],
                 [NSSortDescriptor sortDescriptorWithKey:@"uuid" ascending:YES]];
    }
    if (self.model.readStyle) {
        return [self.model.readStyle sort];
    }
    
    NSSortDescriptor* d1 = [[NSSortDescriptor alloc] initWithKey:@"date" ascending:NO];
    NSSortDescriptor* d0 = [[NSSortDescriptor alloc] initWithKey:@"sort" ascending:YES];
//    NSSortDescriptor* d2 = [[NSSortDescriptor alloc] initWithKey:@"updateTime" ascending:NO];
    return @[d1,d0];
}

+ (BOOL)groupsArticlesByDayForModel:(RRFeedInfoListOtherModel *)model
{
    return model.readStyle.usesUnifiedArticleList;
}

- (BOOL)groupsArticlesByDay
{
    return [RRListInputer groupsArticlesByDayForModel:self.model];
}

- (NSString *)sectionKeyPath
{
    return self.groupsArticlesByDay ? NSStringFromSelector(@selector(rrPublicationDay)) : [super sectionKeyPath];
}

- (NSUInteger)numberOfRowsInSection:(NSUInteger)section
{
    if (!self.groupsArticlesByDay) return [super numberOfRowsInSection:section];
    NSArray<id<NSFetchedResultsSectionInfo>> *sections = self.fetch.sections;
    return section < sections.count ? sections[section].numberOfObjects : 0;
}

- (NSPredicate *)predicate
{
    if (self.searchResultIDs) return self.searchResultIDs.count ? [NSPredicate predicateWithFormat:@"SELF IN %@", self.searchResultIDs] : [NSPredicate predicateWithValue:NO];
    return [self scopePredicate];
}

- (NSPredicate *)accountPredicateForStyle:(RRReadStyle *)style
{
    if (!style.accountID.length || !(style.liked || style.readlater) || style.feed || style.feeds.count) return style.predicate;
    NSFetchRequest *feeds = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
    feeds.predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", style.accountID];
    feeds.resultType = NSManagedObjectIDResultType;
    NSManagedObjectContext *context = [NSManagedObjectContext MR_defaultContext];
    __block NSArray *ids = nil;
    [context performBlockAndWait:^{ ids = [context executeFetchRequest:feeds error:nil]; }];
    return [style predicateWithAccountFeedIDs:ids];
}

- (NSPredicate *)scopePredicate
{
    if (self.style) {
        return [self accountPredicateForStyle:self.style];
    }
    if (self.model) {
        if (self.feed) self.model.readStyle.feed = self.feed;
        self.style = self.model.readStyle;
        return [self accountPredicateForStyle:self.model.readStyle];
    }
    else if(self.feed){
        RRReadStyle* s = [[RRReadStyle alloc] init];
        s.feed = self.feed;
        self.style = s;
        self.style.onlyReaded = NO;
        self.style.onlyUnread = YES;
        self.style.liked = NO;
       
        return [s predicate];
    }
    else if(self.hub)
    {
        RRReadStyle* s = [[RRReadStyle alloc] init];
        self.style = s;
         self.style.onlyReaded = NO;
         self.style.onlyUnread = YES;
         self.style.liked = NO;
        EntityHub* hub = self.hub;
        s.feeds = hub.infos;
        return [s predicate];
    }
    return nil;
}

+ (NSArray<NSManagedObjectID *> *)backgroundSearchIDsInContext:(NSManagedObjectContext *)context predicate:(NSPredicate *)predicate sort:(NSArray<NSSortDescriptor *> *)sort limit:(NSUInteger)limit total:(NSUInteger *)total unread:(NSUInteger *)unread error:(NSError **)error
{
    // Caller owns the context queue. Only IDs and scalar counts leave this queue.
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
    NSError *failure = nil;
    request.predicate = predicate;
    NSUInteger count = [context countForFetchRequest:request error:&failure];
    NSUInteger unreadCount = 0;
    if (!failure) {
        request.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[predicate, [NSPredicate predicateWithFormat:@"readed == NO"]]];
        unreadCount = [context countForFetchRequest:request error:&failure];
    }
    request.predicate = predicate;
    request.sortDescriptors = sort;
    request.fetchLimit = limit;
    request.resultType = NSManagedObjectIDResultType;
    NSArray *ids = failure ? nil : [context executeFetchRequest:request error:&failure];
    if (error) *error = failure;
    if (total) *total = count;
    if (unread) *unread = unreadCount;
    return ids;
}

- (NSUInteger)countAll
{
    if (self.searchResultIDs) return self.searchResultCount;
    return [EntityFeedArticle MR_countOfEntitiesWithPredicate:[self scopePredicate]];
}

- (NSUInteger)fetchLimitCount
{
    RRReadStyle *style = self.model.readStyle;
    if (self.model && (!style.usesUnifiedArticleList || style.countlimit > 0)) {
        return style.countlimit;
    }
    return self.currentPage * self.pageCount;
}

- (NSString *)mvp_identifierForModel:(id<MVPModelProtocol>)model
{
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"kHideArticleDetial"]) return @"articleCell2";
    EntityFeedArticle* a = (id)model;
    NSString* s = [a showContent];
    if(s.length == 0) {
        return @"articleCell2";
    }
    return @"articleCell";
}
 
@end
