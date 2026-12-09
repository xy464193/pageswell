//
//  RRAddFeedView.h
//  rework-reader
//
//  Created by 张超 on 2019/2/15.
//  Copyright © 2019 orzer. All rights reserved.
//

@import mvc_base;

NS_ASSUME_NONNULL_BEGIN

@interface RRAddFeedView : MVPView
@property (nonatomic, copy, nullable) dispatch_block_t localOPMLImported;
@property (nonatomic, copy, nullable) NSString *localAccountID;
@property (nonatomic, copy, nullable) void (^subscribeRemotely)(NSString *address, void (^completion)(NSError * _Nullable error));
@property (nonatomic, copy, nullable) dispatch_block_t remoteSubscriptionAdded;

@end

NS_ASSUME_NONNULL_END
