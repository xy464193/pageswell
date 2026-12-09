//
//  RRReadStyle.h
//  rework-reader
//
//  Created by 张超 on 2019/2/22.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "RRCoreDataModel.h"
NS_ASSUME_NONNULL_BEGIN

@interface RRReadStyle : NSObject
{
    
}
- (instancetype)initWithEntity:(EntityFeedStyle*)style;

@property (nonatomic, strong) NSString* title;
@property (nonatomic, strong, nullable) EntityFeedInfo* feed;
@property (nonatomic, strong, nullable) NSSet<EntityFeedInfo*>* feeds;
@property (nonatomic, copy, nullable) NSString *accountID;
@property (nonatomic, assign) BOOL onlyUnread;
// Cross-account live subscription scope, independent of the selected article filter.
@property (nonatomic, assign) BOOL allAccountsUnread;
- (BOOL)usesUnifiedArticleList;
@property (nonatomic, assign) BOOL onlyReaded;
@property (nonatomic, assign) BOOL withOutNotReadlyRead;
@property (nonatomic, assign) NSInteger daylimit;
@property (nonatomic, assign) BOOL liked;
@property (nonatomic, assign) BOOL canEdit;
@property (nonatomic, assign) BOOL readlater;
@property (nonatomic, assign) NSInteger countlimit;
@property (nonatomic, strong) NSString* keyword;
@property (nonatomic, copy, nullable) NSString *articleSearchQuery;

- (NSPredicate*)predicate;
- (NSPredicate*)predicateWithAccountFeedIDs:(nullable NSArray<NSManagedObjectID *> *)feedIDs;
- (NSArray<NSSortDescriptor*>*)sort;

@end

NS_ASSUME_NONNULL_END
