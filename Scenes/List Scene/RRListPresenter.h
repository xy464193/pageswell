//
//  RRListPresenter.h
//  rework-reader
//
//  Created by 张超 on 2019/2/21.
//  Copyright © 2019 orzer. All rights reserved.
//

@import mvc_base;

NS_ASSUME_NONNULL_BEGIN

@interface RRListPresenter : MVPPresenter

- (void)filterAccountArticlesWithStarred:(BOOL)starred unread:(BOOL)unread;
- (void)invalidatePendingAccountSearch;
- (void)searchAccountArticles:(nullable NSString *)query restoringPage:(NSUInteger)page;
- (NSUInteger)accountArticlePage;
- (NSUInteger)accountUnreadArticleCount;
- (NSString *)accountArticleCountText;

@end

NS_ASSUME_NONNULL_END
