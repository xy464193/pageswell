//
//  RRListInputer.h
//  rework-reader
//
//  Created by 张超 on 2019/2/22.
//  Copyright © 2019 orzer. All rights reserved.
//

@import mvc_base;
@import CoreData;
#import "RRFeedInfoListOtherModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface RRListInputer : MVPCoredataInput

@property (nonatomic, strong, nullable) id feed;
@property (nonatomic, strong, nullable) id hub;

@property (nonatomic, assign) NSUInteger currentPage;
@property (nonatomic, assign) NSUInteger pageCount;

@property (nonatomic, copy, nullable) NSArray<NSManagedObjectID *> *searchResultIDs;
@property (nonatomic) NSUInteger searchResultCount;
@property (nonatomic) NSUInteger searchUnreadCount;
- (NSPredicate *)scopePredicate;
- (NSArray<NSSortDescriptor *> *)sortDescriptors;
- (NSUInteger)fetchLimitCount;
+ (nullable NSArray<NSManagedObjectID *> *)backgroundSearchIDsInContext:(NSManagedObjectContext *)context predicate:(NSPredicate *)predicate sort:(NSArray<NSSortDescriptor *> *)sort limit:(NSUInteger)limit total:(NSUInteger *)total unread:(NSUInteger *)unread error:(NSError **)error;
- (NSUInteger)countAll;
+ (BOOL)groupsArticlesByDayForModel:(nullable RRFeedInfoListOtherModel *)model;
- (BOOL)groupsArticlesByDay;

@property (nonatomic, strong, nullable) RRFeedInfoListOtherModel* model;

@property (nonatomic, strong) RRReadStyle* style;

@end

NS_ASSUME_NONNULL_END
