//
//  RRListTableOutput.m
//  rework-reader
//
//  Created by 张超 on 2019/4/25.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRListTableOutput.h"
#import "RRListInputer.h"
#import "../../Cells/RRFeedArticleCell.h"
#import "EntityFeedArticle+CoreDataClass.h"
#import "../../Functions/Function/RRFeedAction.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Custom/RRReaderTheme.h"
@import SDWebImage;

@interface MVPTableViewOutput (RRListSwipeConfiguration)
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface RRListThumbnailPrefetch : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) id<SDWebImageOperation> operation;
@end

@implementation RRListThumbnailPrefetch
@end

@interface RRListTableOutput () <UITableViewDelegate, UITableViewDataSourcePrefetching>
@property (nonatomic, strong) NSMutableSet<NSString *> *pendingReadIDs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *pendingReadAccounts;
@property (nonatomic, assign) CGFloat lastScrollOffset;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, RRListThumbnailPrefetch *> *thumbnailPrefetches;
@property (nonatomic) NSUInteger thumbnailUpdateDepth;
@end

static UIFont *RRArticleDayHeaderFont(void)
{
    return RRReaderFont(UIFontTextStyleCaption1, 13, UIFontWeightSemibold);
}

@implementation RRListTableOutput

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UISwipeActionsConfiguration *actions = [super tableView:tableView trailingSwipeActionsConfigurationForRowAtIndexPath:indexPath];
    actions.performsFirstActionWithFullSwipe = NO;
    return actions;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        self.thumbnailPrefetches = [NSMutableDictionary dictionary];
        self.tableview.prefetchDataSource = self;
        self.tableview.rowHeight = UITableViewAutomaticDimension;
        self.tableview.estimatedRowHeight = 84;
        self.tableview.estimatedSectionHeaderHeight = 0;
        self.tableview.estimatedSectionFooterHeight = 0;
    }
    return self;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    RRListInputer *input = (RRListInputer *)self.inputer;
    if (!input.groupsArticlesByDay || ![input numberOfRowsInSection:section]) return nil;
    EntityFeedArticle *article = (id)[input mvp_modelAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
    NSDate *date = article.date;
    NSCalendar *calendar = NSCalendar.autoupdatingCurrentCalendar;
    NSString *title;
    if (!date) title = NSLocalizedString(@"reader.list.undated", nil);
    else if ([calendar isDateInToday:date]) title = NSLocalizedString(@"reader.list.today", nil);
    else if ([calendar isDateInYesterday:date]) title = NSLocalizedString(@"reader.list.yesterday", nil);
    else title = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];

    UIView *header = [UIView new];
    header.backgroundColor = RRReaderCanvasColor();
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = RRArticleDayHeaderFont();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = RRReaderMutedColor();
    label.text = [title uppercaseStringWithLocale:NSLocale.currentLocale];
    label.accessibilityTraits |= UIAccessibilityTraitHeader;
    label.accessibilityIdentifier = @"reader-list-day-header";
    [header addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:24],
        [label.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-24],
        [label.topAnchor constraintEqualToAnchor:header.topAnchor constant:7],
        [label.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-7]
    ]];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section
{
    return [(RRListInputer *)self.inputer groupsArticlesByDay] ? ceil(RRArticleDayHeaderFont().lineHeight) + 14 : CGFLOAT_MIN;
}

// A retired article must not remain available to accessibility clients while
// UIKit retains its view for reuse. Restore the subtree when it displays again.
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if ([cell isKindOfClass:RRFeedArticleCell.class]) cell.accessibilityElementsHidden = NO;
}

- (void)tableView:(UITableView *)tableView didEndDisplayingCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if ([cell isKindOfClass:RRFeedArticleCell.class]) cell.accessibilityElementsHidden = YES;
}

// Prefetch operations are speculative cache warming only. They never own a
// visible cell, mutate a model, reload a row, or retain a managed object.
static const NSUInteger RRThumbnailPrefetchLimit = 4;

- (id<SDWebImageOperation>)startThumbnailPrefetchForURL:(NSURL *)url completion:(SDInternalCompletionBlock)completion
{
    return [SDWebImageManager.sharedManager loadImageWithURL:url
        options:SDWebImageScaleDownLargeImages | SDWebImageRetryFailed | SDWebImageLowPriority
        progress:nil completed:completion];
}

- (void)prefetchThumbnailURL:(NSURL *)url atIndexPath:(NSIndexPath *)path
{
    if (!url || self.thumbnailPrefetches.count >= RRThumbnailPrefetchLimit || self.thumbnailPrefetches[path]) return;
    for (RRListThumbnailPrefetch *existing in self.thumbnailPrefetches.allValues) {
        if ([existing.url isEqual:url]) return;
    }
    SDWebImageManager *manager = SDWebImageManager.sharedManager;
    if ([manager.imageCache imageFromMemoryCacheForKey:[manager cacheKeyForURL:url]] ||
        [RRFeedArticleCell thumbnailUnavailableForURL:url]) return;
    RRListThumbnailPrefetch *request = [RRListThumbnailPrefetch new];
    request.url = url;
    self.thumbnailPrefetches[path] = request;
    __weak typeof(self) weakSelf = self;
    __weak RRListThumbnailPrefetch *weakRequest = request;
    request.operation = [self startThumbnailPrefetchForURL:url completion:^(UIImage *image, NSData *data, NSError *error, SDImageCacheType cacheType, BOOL finished, NSURL *loadedURL) {
        RRListTableOutput *owner = weakSelf;
        RRListThumbnailPrefetch *current = weakRequest;
        if (!finished || !current || owner.thumbnailPrefetches[path] != current) return;
        [RRFeedArticleCell recordThumbnailResultForURL:url image:image error:error];
        [owner.thumbnailPrefetches removeObjectForKey:path];
    }];
}

- (void)tableView:(UITableView *)tableView prefetchRowsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths
{
    if (tableView != self.tableview || self.thumbnailUpdateDepth ||
        ![NSUserDefaults.standardUserDefaults boolForKey:RRReaderShowsArticleThumbnailsKey]) return;
    RRListInputer *input = (RRListInputer *)self.inputer;
    if (![input isKindOfClass:RRListInputer.class]) return;
    for (NSIndexPath *path in indexPaths) {
        if (self.thumbnailPrefetches.count >= RRThumbnailPrefetchLimit) break;
        if (path.section >= tableView.numberOfSections || path.section >= [input numberOfSections] ||
            path.row >= [tableView numberOfRowsInSection:path.section] ||
            path.row >= [input numberOfRowsInSection:path.section]) continue;
        id model = [input mvp_modelAtIndexPath:path];
        [self prefetchThumbnailURL:[RRFeedArticleCell thumbnailURLForArticle:model] atIndexPath:path];
    }
}

- (void)tableView:(UITableView *)tableView cancelPrefetchingForRowsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths
{
    if (tableView != self.tableview) return;
    for (NSIndexPath *path in indexPaths) {
        RRListThumbnailPrefetch *request = self.thumbnailPrefetches[path];
        [self.thumbnailPrefetches removeObjectForKey:path];
        [request.operation cancel];
    }
}

- (void)cancelThumbnailPrefetches
{
    NSArray<RRListThumbnailPrefetch *> *requests = self.thumbnailPrefetches.allValues;
    [self.thumbnailPrefetches removeAllObjects];
    for (RRListThumbnailPrefetch *request in requests) [request.operation cancel];
}

- (void)dealloc
{
    [self cancelThumbnailPrefetches];
}

- (void)reloadData
{
    [self cancelThumbnailPrefetches];
    [super reloadData];
}

- (void)deleteAll
{
    [self cancelThumbnailPrefetches];
    [super deleteAll];
}

- (void)beginUpdates
{
    self.thumbnailUpdateDepth++;
    [self cancelThumbnailPrefetches];
    if (self.articleSectionsWillChange) self.articleSectionsWillChange();
    [super beginUpdates];
}

- (void)endUpdates
{
    [super endUpdates];
    if (self.thumbnailUpdateDepth) self.thumbnailUpdateDepth--;
    if (self.articleSectionsChanged) self.articleSectionsChanged();
}

- (void)resetScrollReadTracking
{
    self.pendingReadIDs = nil;
    self.pendingReadAccounts = nil;
    self.lastScrollOffset = self.tableview.contentOffset.y;
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView
{
    if (self.dragHideKeyboard) [scrollView endEditing:YES];
    self.pendingReadIDs = [NSMutableSet set];
    self.pendingReadAccounts = self.allAccountsArticles ? [NSMutableDictionary dictionary] : nil;
    self.lastScrollOffset = scrollView.contentOffset.y;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView
{
    if (!scrollView.isDragging && !scrollView.isDecelerating) return;
    if (!self.pendingReadIDs) return;
    if (!self.allAccountsArticles && ![RRAccountStore marksReadOnScrollForAccountID:self.readerAccountID]) {
        [self resetScrollReadTracking];
        return;
    }
    if (scrollView.contentOffset.y > self.lastScrollOffset) {
        CGFloat oldTop = MAX(0, self.lastScrollOffset + scrollView.adjustedContentInset.top);
        CGFloat top = MAX(0, scrollView.contentOffset.y + scrollView.adjustedContentInset.top);
        CGRect passedArea = CGRectMake(0, oldTop, self.tableview.bounds.size.width, top - oldTop + 1);
        for (NSIndexPath *path in [self.tableview indexPathsForRowsInRect:passedArea]) {
            if (path.section >= [self.tableview numberOfSections] || path.row >= [self.tableview numberOfRowsInSection:path.section]) continue;
            if (CGRectGetMaxY([self.tableview rectForRowAtIndexPath:path]) > top + 2) continue;
            id model = [self.inputer mvp_modelAtIndexPath:path];
            if ([model isKindOfClass:EntityFeedArticle.class]) {
                EntityFeedArticle *article = model;
                NSString *accountID = [article valueForKeyPath:@"feed.account.uuid"];
                if (!article.readed && article.uuid.length &&
                    (!self.readerAccountID.length || [accountID isEqualToString:self.readerAccountID])) {
                    if (self.allAccountsArticles) {
                        if (accountID.length && [RRAccountStore marksReadOnScrollForAccountID:accountID]) {
                            self.pendingReadAccounts[article.uuid] = accountID;
                            [self.pendingReadIDs addObject:article.uuid];
                        }
                    } else [self.pendingReadIDs addObject:article.uuid];
                }
            }
        }
    }
    self.lastScrollOffset = scrollView.contentOffset.y;
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (!decelerate) [self finishScrollRead];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    [self finishScrollRead];
}

+ (NSPredicate *)crossAccountScrollReadPredicateForArticleAccounts:(NSDictionary<NSString *, NSString *> *)accounts
{
    // Recheck the owning account's preference at commit, not a single aggregate setting.
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byAccount = [NSMutableDictionary dictionary];
    for (NSString *uuid in accounts) {
        NSString *accountID = accounts[uuid];
        if (!uuid.length || !accountID.length || ![RRAccountStore marksReadOnScrollForAccountID:accountID]) continue;
        if (!byAccount[accountID]) byAccount[accountID] = [NSMutableArray array];
        [byAccount[accountID] addObject:uuid];
    }
    NSMutableArray<NSPredicate *> *filters = [NSMutableArray array];
    for (NSString *accountID in byAccount) {
        [filters addObject:[NSPredicate predicateWithFormat:@"uuid IN %@ AND feed.account.uuid == %@ AND retainedAccountID == nil", byAccount[accountID], accountID]];
    }
    return filters.count ? [NSCompoundPredicate orPredicateWithSubpredicates:filters] : nil;
}

- (void)finishScrollRead
{
    NSArray<NSString *> *articleIDs = self.pendingReadIDs.allObjects;
    NSDictionary<NSString *, NSString *> *accounts = self.pendingReadAccounts.copy;
    self.pendingReadIDs = nil;
    self.pendingReadAccounts = nil;
    if (!articleIDs.count) return;
    NSPredicate *scope;
    if (self.allAccountsArticles) {
        scope = [RRListTableOutput crossAccountScrollReadPredicateForArticleAccounts:accounts];
        if (!scope) return;
    } else {
        if (![RRAccountStore marksReadOnScrollForAccountID:self.readerAccountID]) return;
        NSPredicate *ids = [NSPredicate predicateWithFormat:@"uuid IN %@", articleIDs];
        scope = self.readerAccountID.length ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ids, [NSPredicate predicateWithFormat:@"feed.account.uuid == %@", self.readerAccountID]]] : ids;
    }
    [RRFeedAction markArticlesReadMatchingPredicate:scope completion:^(NSUInteger count, NSError *error) {
        if (error) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, error.localizedDescription);
    }];
}

@end
