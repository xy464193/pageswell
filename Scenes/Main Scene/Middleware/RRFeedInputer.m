
//
//  RRFeedInputer.m
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRFeedInputer.h"
#import "RPDataManager.h"
#import "RRCoreDataModel.h"
#import "RRFeedInfoListModel.h"
#import "RRFeedInfoListOtherModel.h"
@import oc_string;

@implementation RRFeedInputer

- (NSString *)mvp_identifierForModel:(id<MVPModelProtocol>)model
{
//    //NSLog(@"%@",model);
    RRFeedInfoListModel* m = (RRFeedInfoListModel*)model;
    if (m.thehub) {
        return @"styleCell";
    }
    return @"feedCell";
}

- (void)mvp_moveModelFromIndexPath:(NSIndexPath *)path1 toPath:(NSIndexPath *)path2
{
    if (path1.section == path2.section) {
        [super mvp_moveModelFromIndexPath:path1 toPath:path2];
        [self recordSort];
    }
}

- (void)recordSort
{
    NSArray<RRFeedInfoListModel*>* all = [self allModels];
    
    [all enumerateObjectsUsingBlock:^(RRFeedInfoListModel*  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        NSString *kind = [(obj.feed ?: obj.thehub) valueForKeyPath:@"account.kind"];
        if (!kind.length || [kind isEqualToString:@"local"]) obj.sort = @(idx);
    }];
    
    NSArray* allFeeds =
    all.filter(^BOOL(RRFeedInfoListModel*  _Nonnull x) {
        NSString *kind = [x.feed valueForKeyPath:@"account.kind"];
        return x.feed != nil && (!kind.length || [kind isEqualToString:@"local"]);
    });
    
    NSArray* allHubs =
    all.filter(^BOOL(RRFeedInfoListModel*  _Nonnull x) {
        NSString *kind = [x.thehub valueForKeyPath:@"account.kind"];
        return x.thehub != nil && (!kind.length || [kind isEqualToString:@"local"]);
    });
    
    [[RPDataManager sharedManager] udpateDatas:@"EntityFeedInfo" models:allFeeds queryKey:@"uuid" saveKeys:@[@"sort"] modify:nil finish:nil];
    
    [[RPDataManager sharedManager] udpateDatas:@"EntityHub" models:allHubs queryKey:@"uuid" saveKeys:@[@"sort"] modify:nil finish:nil];
}


@end
