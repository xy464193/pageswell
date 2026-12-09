//
//  RRReadStyle.m
//  rework-reader
//
//  Created by 张超 on 2019/2/22.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRReadStyle.h"
#import "../../Functions/Custom/RRReadingBehavior.h"
@import DateTools;
@import oc_string;
@implementation RRReadStyle

- (void)setFeed:(EntityFeedInfo *)feed
{
    _feed = feed;
    if (feed.useachieve) {
        self.onlyUnread = YES;
    }
}

- (void)setFeeds:(NSSet<EntityFeedInfo *> *)feeds
{
    _feeds = feeds;
    __block BOOL useAchieve = YES;
    [feeds enumerateObjectsUsingBlock:^(EntityFeedInfo * _Nonnull obj, BOOL * _Nonnull stop) {
        useAchieve = useAchieve && obj.useachieve;
    }];
    if (useAchieve) {
        self.onlyUnread = YES;
    }
}

- (instancetype)initWithEntity:(EntityFeedStyle*)style;
{
    self = [super init];
    if (self) {
        self.title = style.title;
        self.feeds = style.feeds;
        self.daylimit = style.dayLimit;
        self.onlyUnread = style.unread;
        self.liked = style.liked;
        self.countlimit = style.countLimit;
        self.keyword = style.keyword;
    }
    return self;
}

- (NSArray<NSSortDescriptor*>*)sort
{
    NSSortDescriptor* d1 = [[NSSortDescriptor alloc] initWithKey:@"date" ascending:NO];
    NSSortDescriptor* d2 = [[NSSortDescriptor alloc] initWithKey:@"updateTime" ascending:NO];
    NSSortDescriptor* d3 = [[NSSortDescriptor alloc] initWithKey:@"likedTime" ascending:NO];
    NSSortDescriptor* d4 = [[NSSortDescriptor alloc] initWithKey:@"lastread" ascending:NO];
    NSSortDescriptor* d5 = [[NSSortDescriptor alloc] initWithKey:@"sort" ascending:NO];
    NSSortDescriptor* d6 = [[NSSortDescriptor alloc] initWithKey:@"readlatertime" ascending:NO];
    
    if (self.feed) {
        return @[d5,d1,d2];
    }
    else {
        if (self.onlyReaded) {
            return @[d4];
        }
        if (self.liked) {
            return @[d3];
        }
        if (self.readlater) {
            return @[d6];
        }
    }
    return @[d1,d5];
}


- (BOOL)usesUnifiedArticleList
{
    return self.allAccountsUnread || self.accountID.length > 0;
}

- (NSPredicate *)predicate
{
    return [self predicateWithAccountFeedIDs:nil];
}

- (NSPredicate *)predicateWithAccountFeedIDs:(NSArray<NSManagedObjectID *> *)feedIDs
{
    NSPredicate *base = [self basePredicate];
    if (!self.usesUnifiedArticleList) return [NSCompoundPredicate andPredicateWithSubpredicates:@[base, [NSPredicate predicateWithFormat:@"retainedAccountID == nil"]]];
    NSPredicate *account = self.allAccountsUnread
        ? [NSPredicate predicateWithFormat:@"feed.account != nil AND retainedAccountID == nil"]
        : [NSPredicate predicateWithFormat:@"feed.account.uuid == %@", self.accountID];
    // Only account-wide saved collections include detached copies. Folder/feed scopes stay live-only.
    if (!self.allAccountsUnread && (self.liked || self.readlater) && !self.feed && !self.feeds.count) {
        NSPredicate *detached = [NSPredicate predicateWithFormat:@"feed == nil AND retainedAccountID == %@", self.accountID];
        NSPredicate *live = feedIDs ? (feedIDs.count ? [NSPredicate predicateWithFormat:@"feed IN %@", feedIDs] : [NSPredicate predicateWithValue:NO]) : account;
        account = [NSCompoundPredicate orPredicateWithSubpredicates:@[live, detached]];
    }
    NSMutableArray<NSPredicate *> *filters = [NSMutableArray arrayWithArray:@[base, account]];
    for (NSString *term in [self.articleSearchQuery componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (!term.length) continue;
        [filters addObject:[NSPredicate predicateWithFormat:@"title CONTAINS[cd] %@ OR summary CONTAINS[cd] %@ OR content CONTAINS[cd] %@", term, term, term]];
    }
    return [NSCompoundPredicate andPredicateWithSubpredicates:filters];
}

- (NSPredicate *)basePredicate
{
    if (self.keyword) {
        NSMutableArray<NSPredicate *> *terms = [NSMutableArray array];
        NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@" ,\t\r\n"];
        for (NSString *term in [self.keyword componentsSeparatedByCharactersInSet:separators]) {
            if (!term.length) continue;
            [terms addObject:[NSPredicate predicateWithFormat:@"title CONTAINS[c] %@ OR summary CONTAINS[c] %@ OR content CONTAINS[c] %@", term, term, term]];
        }
        return terms.count ? [NSCompoundPredicate andPredicateWithSubpredicates:terms] : [NSPredicate predicateWithValue:NO];
    }
    
    if (self.feed) {
        if (self.onlyUnread) {
            return [NSPredicate predicateWithFormat:@"feed.uuid = %@ and readed = false",self.feed.uuid];
        }
        else if(self.onlyReaded)
        {
            if (self.withOutNotReadlyRead) {
                return [NSPredicate predicateWithFormat:@"feed.uuid = %@ and readed = true and lastread != nil",self.feed.uuid];
            }
            else{
                return [NSPredicate predicateWithFormat:@"feed.uuid = %@ and readed = true",self.feed.uuid];
            }
            
        }
        else if(self.liked)
        {
            return [NSPredicate predicateWithFormat:@"feed.uuid = %@ and liked = true",self.feed.uuid];
        }
        return [NSPredicate predicateWithFormat:@"feed.uuid = %@",self.feed.uuid];
    }
    else {
        NSMutableString* m = [[NSMutableString alloc] init];
        if (self.feeds && self.feeds.count > 0) {
            [m appendString:@"("];
            [self.feeds enumerateObjectsUsingBlock:^(EntityFeedInfo*  _Nonnull obj, BOOL * _Nonnull stop) {
                if (m.length > 1) {
                    [m appendString:@" || "];
                }
                [m appendFormat:@"feed.uuid = '%@'",obj.uuid];
            }];
            [m appendString:@")"];
        }
        if (self.readlater) {
            return [NSPredicate predicateWithFormat:@"readlater = true"];
        }
        if (self.onlyUnread) {
            if (m.length != 0) {
                [m appendString:@" && "];
            }
            [m appendString:@"readed = false"];
           
        }
        if (self.onlyReaded) {
            if (m.length != 0) {
                [m appendString:@" && "];
            }
            [m appendString:@"readed = true"];
            if (self.withOutNotReadlyRead) {
                [m appendString:@"&& lastread != nil"];
            }
        }
        if (self.liked) {
            if (m.length != 0) {
                [m appendString:@" && "];
            }
            [m appendString:@"liked = true"];
        }
        if (self.daylimit > 0) {
            if (m.length != 0) {
                [m appendString:@" && "];
            }
            NSDate* d = [[NSDate date] dateBySubtractingDays:self.daylimit-1];
            [m appendFormat:@"date > %%@"];
            NSPredicate * pp = [NSPredicate predicateWithFormat:m,d];
            return pp;
        }
                //NSLog(@"%@",m);
        return m.length ? [NSPredicate predicateWithFormat:m] : [NSPredicate predicateWithValue:YES];
    }
    return [NSPredicate predicateWithFormat:@"feed.uuid = %@",self.feed.uuid];
}

@end
