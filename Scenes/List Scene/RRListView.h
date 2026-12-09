//
//  RRListView.h
//  rework-reader
//
//  Created by 张超 on 2019/2/21.
//  Copyright © 2019 orzer. All rights reserved.
//

@import mvc_base;

NS_ASSUME_NONNULL_BEGIN

@interface RRListView : MVPListView
- (void)showAccountRefreshError:(nullable NSError *)error;
- (void)setAccountRefreshing:(BOOL)refreshing;
- (void)presentAccountBulkReadConfirmationForCount:(NSUInteger)count confirm:(dispatch_block_t)confirm;
- (void)presentAccountBulkReadFailure;
- (void)preserveScrollForArticleMutation;
- (void)finishPreservingScrollForArticleMutation;
@end

NS_ASSUME_NONNULL_END
