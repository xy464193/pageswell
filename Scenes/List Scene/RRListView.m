//
//  RRListView.m
//  rework-reader
//
//  Created by 张超 on 2019/2/21.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRFeedLoader.h"
#import "RRListView.h"
#import "RRListPresenter.h"
#import "RRListInputer.h"
#import "EntityFeedArticle+CoreDataClass.h"
#import "../../Functions/Custom/RRReaderPresentation.h"
#import "RRListTableOutput.h"
#import "../../Cells/RRFeedArticleCell.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../Account Scene/RRAccountPullRefresh.h"
#import "../Web Scene/RRWebView.h"
#import "../../Functions/Feed/RRFreshRSSService.h"
#import "RRFeedInfoListModel.h"
#import "RRFeedInfoListOtherModel.h"
#import "RRListEmpty.h"
@import ui_base;
@import ReactiveObjC;
#import "RRTableOutput.h"
@import DZNEmptyDataSet;
#import "RRProvideDataProtocol.h"
#import "MVPView+iOS13.h"
#import "targetconditionals.h"
#import "UIKeyCommand+iOS13.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/CoreData/RRPersistentStore.h"
#import "../../Functions/Custom/RRInternalDiagnostics.h"
@import CoreData;

@interface MVPCoredataInput (RRListScrollAnchors)
- (NSFetchedResultsController *)fetch;
@end

#if DEBUG && TARGET_OS_SIMULATOR
@interface RRListPresenter (RRRefreshLayoutFixture)
- (void)reloadAccountArticleScopeAtPage:(NSUInteger)page;
@end
#endif

#if !TARGET_OS_MACCATALYST
@interface RRListView () <UIViewControllerPreviewingDelegate, UIGestureRecognizerDelegate, UISearchBarDelegate>
#else
@interface RRListView () <UIGestureRecognizerDelegate, UISearchBarDelegate>
#endif
{
}
@property (nonatomic, assign) BOOL showToolBar;
@property (nonatomic, strong) UIBarButtonItem *articleMenuItem;
@property (nonatomic, assign) BOOL allowsBulkRead;
@property (nonatomic, assign) BOOL paginatesAccountArticles;
@property (nonatomic, assign) BOOL accountArticleToolbar;
@property (nonatomic, assign) BOOL allAccountsArticles;
@property (nonatomic, assign) BOOL showsAccountBulkRead;
@property (nonatomic, assign) BOOL groupsArticleDates;
@property (nonatomic, strong) RRAccountPullRefresh *accountRefresh;
@property (nonatomic, copy) NSString *readerAccountID;
@property (nonatomic, assign) RRArticleFilter accountArticleFilter;
@property (nonatomic, copy) NSString *accountArticleScopeTitle;
@property (nonatomic, strong) UILabel *accountArticleTitle;
@property (nonatomic, strong) UILabel *accountArticleCount;
@property (nonatomic, strong) UILabel *compactArticleTitle;
@property (nonatomic, strong) UILabel *compactArticleCount;
@property (nonatomic, strong) UIStackView *compactArticleSummary;
@property (nonatomic, strong) UILabel *accountRefreshStatus;
@property (nonatomic, strong) UISearchBar *accountSearchBar;
@property (nonatomic, strong) UIView *accountSearchEmptyView;
@property (nonatomic, copy) NSString *appliedAccountQuery;
@property (nonatomic, assign) BOOL accountSearchReloadPending;
@property (nonatomic, assign) CGFloat offsetBeforeSearch;
@property (nonatomic, assign) NSUInteger pageBeforeSearch;
@property (nonatomic, strong) NSNumber *pendingAccountOffset;
// Retain several visible article IDs, so removing one favorite cannot jump to row zero.
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *articleScrollAnchors;
@property (nonatomic, strong) NSNumber *articleScrollFallback;
@property (nonatomic, assign) BOOL articleScrollRestorePending;
@property (nonatomic, assign) BOOL articleScrollAnchorAtTop;
@property (nonatomic, assign) NSUInteger articleScrollRestoreGeneration;
@property (nonatomic, assign) BOOL articleScrollLastRestoreSettled;
@property (nonatomic, assign) BOOL initialArticleTopPending;
#if DEBUG && TARGET_OS_SIMULATOR
@property (nonatomic, assign) NSUInteger refreshLayoutFixtureRound;
@property (nonatomic, assign) BOOL refreshLayoutFixtureRunning;
@property (nonatomic, assign) BOOL refreshLayoutFixtureWentBackground;
#endif
@property (nonatomic, assign) BOOL articleListIsVisible;
@property (nonatomic, strong) UIToolbarAppearance *previousToolbarAppearance;
@property (nonatomic, strong) UIToolbarAppearance *previousToolbarScrollAppearance;
@property (nonatomic) BOOL isFeedArticleScope;
@property (nonatomic, strong) UIBarButtonItem *readerBackItem;
@property (nonatomic, strong) UIPanGestureRecognizer *readerBackGesture;
- (BOOL)articleTableIsAtTop;
- (void)setArticleTableToTop;
- (void)pinInitialArticleTop;
- (void)layoutUnifiedArticleTable;
- (void)recordArticleLayout:(NSString *)event;
- (BOOL)applyArticleScrollPositionBeforeAppearance:(BOOL)beforeAppearance;
- (void)settleArticleScrollGeneration:(NSUInteger)generation pass:(NSUInteger)pass stablePasses:(NSUInteger)stablePasses;
#if DEBUG && TARGET_OS_SIMULATOR
- (BOOL)usesRefreshLayoutFixture;
- (void)runRefreshLayoutFixture;
- (void)finishRefreshLayoutFixtureRound:(NSUInteger)round atTop:(BOOL)atTop validDuring:(BOOL)validDuring attempts:(NSUInteger)attempts;
#endif
@end

@implementation RRListView

- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwAppearancePreferencesChanged:) name:RRReaderAppearanceDidChangeName() object:nil];
    self.view.backgroundColor = RRReaderCanvasColor();
    UINavigationBarAppearance *navigationAppearance = [UINavigationBarAppearance new];
    [navigationAppearance configureWithOpaqueBackground];
    navigationAppearance.backgroundColor = RRReaderCanvasColor();
    navigationAppearance.shadowColor = UIColor.clearColor;
    self.navigationItem.standardAppearance = navigationAppearance;
    self.navigationItem.scrollEdgeAppearance = navigationAppearance;
    // Do any additional setup after loading the view.
     self.restorationIdentifier = @"RRListRestoreView";
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    id m = model.userInfo[@"model"];
    if (!m) {
        return;
    }
    if ([m isKindOfClass:[RRFeedInfoListModel class]]) {
        RRFeedInfoListModel *mm = m;
        self.readerAccountID = [mm.feed valueForKeyPath:@"account.uuid"] ?: [mm.thehub valueForKeyPath:@"account.uuid"];
        
        self.allowsBulkRead = YES;
        
//        UIBarButtonItem* item = [self mvp_buttonItemWithSystem:UIBarButtonSystemItemTrash actionName:@"deleteIt:" title:@"删除"];
//        self.navigationItem.rightBarButtonItems = @[item];
        
//        MVPTableViewOutput* o = self.outputer;
        [self.outputer setRegistBlock:^(id output) {
            [output mvp_bindTableRefreshActionName:@"refreshData:"];
        }];
//        [o mvp_bindTableRefreshActionName:@"refreshData:"];
        self.showToolBar = YES;
    }
    else if([m isKindOfClass:[RRFeedInfoListOtherModel class]])
    {
        RRFeedInfoListOtherModel* mm = m;
        BOOL unifiedList = mm.readStyle.usesUnifiedArticleList;
        self.allAccountsArticles = mm.readStyle.allAccountsUnread;
        self.readerAccountID = mm.readStyle.accountID;
        self.paginatesAccountArticles = unifiedList && mm.readStyle.countlimit == 0;
        self.accountArticleToolbar = unifiedList;
        if (unifiedList) self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
        self.initialArticleTopPending = unifiedList;
        self.groupsArticleDates = [RRListInputer groupsArticlesByDayForModel:mm];
        self.accountArticleScopeTitle = mm.title;
        self.isFeedArticleScope = mm.readStyle.feed != nil;
        if (mm.readStyle.onlyReaded || mm.readStyle.readlater) self.accountArticleFilter = RRArticleFilterNone;
        else if (mm.readStyle.liked) self.accountArticleFilter = RRArticleFilterStarred;
        else if (mm.readStyle.onlyUnread) self.accountArticleFilter = RRArticleFilterUnread;
        else self.accountArticleFilter = RRArticleFilterAll;
//        //NSLog(@"%@",mm.key);
        self.allowsBulkRead = mm.readStyle.onlyUnread || [mm.key isEqualToString:@"account-all"];
        if (mm.canRefresh && !unifiedList) {
//            MVPTableViewOutput* o = self.outputer;
            [self.outputer setRegistBlock:^(id output) {
                [output mvp_bindTableRefreshActionName:@"refreshData:"];
            }];
//            [o mvp_bindTableRefreshActionName:@"refreshData:"];
        }
        self.showToolBar = self.accountArticleToolbar;
        
        
        if ([mm.key isEqualToString:@"search"]) {
            //搜索模式下增加右上角的功能按钮
            [self configSearch];
        }
    }
    

}

- (void)configSearch
{
    UIBarButtonItem* item = [self mvp_buttonItemWithActionName:@"forSearch:" title:NSLocalizedString(@"reader.shortcuts", nil)];
    self.navigationItem.rightBarButtonItems = @[item];
}


- (void)motionBegan:(UIEventSubtype)motion withEvent:(UIEvent *)event
{
    if (motion == UIEventSubtypeMotionShake) {
        [[self presenter] mvp_runAction:@"maskAllReaded2"];
        NSUserDefaults * ud = [NSUserDefaults standardUserDefaults];
//        BOOL tipOfShake = [ud boolForKey:@"kTipOfShake"];
        [ud setBool:YES forKey:@"kTipOfShake"];
        [ud synchronize];
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self updateReaderBackItem];
    UIToolbar *toolbar = self.navigationController.toolbar;
    self.previousToolbarAppearance = toolbar.standardAppearance;
    self.previousToolbarScrollAppearance = toolbar.scrollEdgeAppearance;
    UIToolbarAppearance *toolbarAppearance = [UIToolbarAppearance new];
    [toolbarAppearance configureWithOpaqueBackground];
    toolbarAppearance.backgroundColor = RRReaderCanvasColor();
    toolbarAppearance.shadowColor = UIColor.clearColor;
    toolbar.standardAppearance = toolbarAppearance;
    toolbar.scrollEdgeAppearance = toolbarAppearance;
    if (!self.articleMenuItem) self.articleMenuItem = RRReaderPlainBarItem(@"ellipsis", NSLocalizedString(@"reader.article-list-options", nil), self, @selector(openListOptions));
    NSArray *items = self.navigationItem.rightBarButtonItems ?: @[];
    if (!self.accountSearchBar && ![items containsObject:self.articleMenuItem]) {
        self.navigationItem.rightBarButtonItems = [items arrayByAddingObject:self.articleMenuItem];
    }
    if ([self.presenter respondsToSelector:@selector(viewWillAppear:)]) {
        [(id)self.presenter viewWillAppear:animated];
    }
    [[self navigationController] setToolbarHidden:!self.showToolBar animated:animated];
    if (self.articleScrollRestorePending) [self applyArticleScrollPositionBeforeAppearance:YES];
//    [self.outputer reloadData];
//    //NSLog(@"%s",__func__);
}

- (void)updateReaderBackItem
{
    UINavigationController *navigation = self.navigationController;
    BOOL needsBackItem = navigation.viewControllers.count > 1 &&
        navigation.topViewController == self &&
        (self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassCompact || self.accountArticleToolbar);
    if (!needsBackItem) {
        self.readerBackGesture.enabled = NO;
        if (self.readerBackItem && self.navigationItem.leftBarButtonItem == self.readerBackItem) {
            self.navigationItem.leftBarButtonItem = nil;
        }
        return;
    }
    if (self.navigationItem.leftBarButtonItem && self.navigationItem.leftBarButtonItem != self.readerBackItem) return;
    if (!self.readerBackItem) {
        self.readerBackItem = RRReaderPlainBarItem(@"chevron.backward", NSLocalizedString(@"reader.back", nil), self, @selector(returnToPreviousScreen));
    }
    self.navigationItem.leftBarButtonItem = self.readerBackItem;
    if (!self.readerBackGesture) {
        self.readerBackGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleReaderBackGesture:)];
        self.readerBackGesture.delegate = self;
        self.readerBackGesture.maximumNumberOfTouches = 1;
        [self.view addGestureRecognizer:self.readerBackGesture];
        MVPTableViewOutput *output = (id)self.outputer;
        [output.tableview.panGestureRecognizer requireGestureRecognizerToFail:self.readerBackGesture];
    }
    self.readerBackGesture.enabled = YES;
}

- (void)returnToPreviousScreen
{
    if (self.navigationController.topViewController == self) {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (CGFloat)readerBackDirection
{
    return self.view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? -1 : 1;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer
{
    if (recognizer != self.readerBackGesture) return YES;
    if (self.presentedViewController || self.navigationController.transitionCoordinator) return NO;
    UIPanGestureRecognizer *gesture = self.readerBackGesture;
    CGPoint translation = [gesture translationInView:self.view];
    CGPoint velocity = [gesture velocityInView:self.view];
    CGFloat startX = [gesture locationInView:self.view].x - translation.x;
    CGFloat direction = [self readerBackDirection];
    CGFloat distanceFromEdge = direction < 0 ? CGRectGetWidth(self.view.bounds) - startX : startX;
    return distanceFromEdge <= 24 && velocity.x * direction > fabs(velocity.y);
}

- (void)handleReaderBackGesture:(UIPanGestureRecognizer *)gesture
{
    if (gesture.state != UIGestureRecognizerStateEnded || self.presentedViewController) return;
    CGFloat distance = [gesture translationInView:self.view].x * [self readerBackDirection];
    if (distance >= 60) [self returnToPreviousScreen];
}


- (void)pwAppearancePreferencesChanged:(NSNotification *)notification
{
    [self mvp_reloadData];
}

- (void)openListOptions
{
    RRReaderOptionsSheet *sheet = [[RRReaderOptionsSheet alloc] initWithTitle:NSLocalizedString(@"reader.list-appearance", nil)];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    __weak typeof(self) weakSelf = self;
    [sheet addToggle:NSLocalizedString(@"reader.show-feed-icons", nil) enabled:RRReaderShowsFeedIcons() changed:^(BOOL enabled) {
        [defaults setBool:!enabled forKey:@"RRReaderHidesFeedIcons"];
        [NSNotificationCenter.defaultCenter postNotificationName:RRReaderAppearanceDidChangeName() object:nil];
    }];
    [sheet addToggle:NSLocalizedString(@"reader.list.show-summaries", nil) enabled:![defaults boolForKey:@"kHideArticleDetial"] changed:^(BOOL enabled) {
        [defaults setBool:!enabled forKey:@"kHideArticleDetial"];
        [NSNotificationCenter.defaultCenter postNotificationName:RRReaderAppearanceDidChangeName() object:nil];
    }];
    [sheet addToggle:NSLocalizedString(@"reader.list.show-thumbnails", nil) enabled:[defaults boolForKey:RRReaderShowsArticleThumbnailsKey] changed:^(BOOL enabled) {
        [defaults setBool:enabled forKey:RRReaderShowsArticleThumbnailsKey];
        [NSNotificationCenter.defaultCenter postNotificationName:RRReaderAppearanceDidChangeName() object:nil];
    }];
    [sheet addToggle:NSLocalizedString(@"reader.dim-read-articles", nil) enabled:RRReaderDimsReadArticles() changed:^(BOOL enabled) {
        [defaults setBool:!enabled forKey:@"RRReaderKeepsReadContrast"];
        [NSNotificationCenter.defaultCenter postNotificationName:RRReaderAppearanceDidChangeName() object:nil];
    }];
    if (!self.allAccountsArticles && (!self.accountArticleToolbar || self.accountArticleFilter != RRArticleFilterNone)) {
        [sheet addToggle:NSLocalizedString(@"reader.mark-as-read-while-scrolling", nil) enabled:[RRAccountStore marksReadOnScrollForAccountID:self.readerAccountID] changed:^(BOOL enabled) {
            [RRAccountStore setMarksReadOnScroll:enabled forAccountID:weakSelf.readerAccountID];
        }];
    }
    if (self.allowsBulkRead && !self.accountArticleToolbar) {
        [sheet addAction:NSLocalizedString(@"reader.mark-this-list-as-read", nil) handler:^{
            [weakSelf.presenter mvp_runAction:@"maskAllReaded2"];
        }];
    }
    [sheet showFrom:self];
}

- (void)viewWillDisappear:(BOOL)animated
{
    // The reader may remove the selected item from a filtered list while it is on top.
    // Save a stable article anchor before the navigation transition, not only a raw offset.
    if (!self.articleScrollRestorePending && !self.isMovingFromParentViewController && !self.isBeingDismissed) {
        [self rememberArticleScrollPosition];
    }
    self.articleListIsVisible = NO;
    [super viewWillDisappear:animated];
    self.navigationController.toolbar.standardAppearance = self.previousToolbarAppearance;
    self.navigationController.toolbar.scrollEdgeAppearance = self.previousToolbarScrollAppearance;
//    //NSLog(@"%s",__func__);
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    self.articleListIsVisible = YES;
    if ([self.presenter respondsToSelector:@selector(viewDidAppear:)]) {
        [(id)self.presenter viewDidAppear:animated];
    }
    [self updateAccountArticleHeader];
    if (self.initialArticleTopPending) {
        [self layoutUnifiedArticleTable];
        [self pinInitialArticleTop];
        [self rememberArticleScrollPosition];
        self.initialArticleTopPending = NO;
        [self recordArticleLayout:@"initial"];
    }
    if (self.accountArticleToolbar) [RRWebView prepareArticleRenderer];
    if (self.accountRefresh) [self updateSharedRefreshIndicator];
    [self restoreArticleScrollPosition];
#if DEBUG && TARGET_OS_SIMULATOR
    if ([self usesRefreshLayoutFixture] && self.refreshLayoutFixtureRound == 0) {
        [self runRefreshLayoutFixture];
    }
#endif
//    //NSLog(@"%s",__func__);
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        double heigt = self.navigationController.navigationBar.frame.size.height + [self statusframe].size.height;
        [[self presenter] mvp_runAction:@"setInitailOffset:" value:@(-heigt)];
    });
}

- (RRListPresenter *)listPresenter
{
    return (RRListPresenter *)self.presenter;
}

- (UITableView *)articleTable
{
    return [(MVPTableViewOutput *)self.outputer tableview];
}

- (void)makeAccountArticleHeader
{
    if (self.accountArticleTitle) return;
    __weak typeof(self) weakSelf = self;
    self.accountRefresh = [[RRAccountPullRefresh alloc] initWithScrollView:self.articleTable refresh:^{
#if DEBUG && TARGET_OS_SIMULATOR
        if ([weakSelf usesRefreshLayoutFixture]) { [weakSelf runRefreshLayoutFixture]; return; }
#endif
        [weakSelf.presenter mvp_runAction:@"refreshData:" value:nil];
    }];
    self.accountRefresh.indicator.accessibilityIdentifier = @"reader-list-refresh-indicator";
    [self.articleTable.panGestureRecognizer addTarget:self action:@selector(cancelArticleRestoreForPan:)];
#if DEBUG && TARGET_OS_SIMULATOR
    if ([self usesRefreshLayoutFixture]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshLayoutFixtureSceneActive:) name:UISceneDidActivateNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshLayoutFixtureSceneBackground:) name:UISceneDidEnterBackgroundNotification object:nil];
    }
#endif
    self.navigationItem.titleView = self.accountRefresh.indicator;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sharedAccountRefreshChanged:) name:RRAccountRefreshStateDidChange object:nil];
    if (self.groupsArticleDates) {
        self.compactArticleTitle = [UILabel new];
        self.compactArticleTitle.accessibilityIdentifier = @"reader-list-compact-title";
        self.compactArticleTitle.font = RRReaderFont(UIFontTextStyleSubheadline, 15, UIFontWeightSemibold);
        self.compactArticleTitle.textColor = RRReaderTextColor();
        self.compactArticleTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
        self.compactArticleCount = [UILabel new];
        self.compactArticleCount.font = RRReaderFont(UIFontTextStyleCaption2, 11, UIFontWeightRegular);
        self.compactArticleCount.textColor = RRReaderMutedColor();
        self.compactArticleSummary = [[UIStackView alloc] initWithArrangedSubviews:@[self.compactArticleTitle, self.compactArticleCount]];
        self.compactArticleSummary.axis = UILayoutConstraintAxisVertical;
        self.compactArticleSummary.alignment = UIStackViewAlignmentCenter;
        RRListTableOutput *output = (RRListTableOutput *)self.outputer;
        output.articleSectionsWillChange = ^{
            [weakSelf preserveScrollForArticleMutation];
        };
        output.articleSectionsChanged = ^{
            [weakSelf updateAccountArticleHeader];
            [weakSelf updateAccountSearchPresentation];
            [weakSelf finishPreservingScrollForArticleMutation];
        };
    }
    self.articleTable.accessibilityIdentifier = @"reader-account-article-table";
    self.accountArticleTitle = [UILabel new];
    self.accountArticleTitle.accessibilityIdentifier = @"reader-list-expanded-title";
    self.accountArticleTitle.font = RRReaderFont(UIFontTextStyleTitle2, 23, UIFontWeightSemibold);
    self.accountArticleTitle.textColor = RRReaderTextColor();
    self.accountArticleTitle.adjustsFontForContentSizeCategory = YES;
    self.accountArticleTitle.numberOfLines = 0;
    self.accountArticleTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.accountArticleTitle.accessibilityCustomActions = @[[self.accountRefresh accessibilityAction]];
    self.accountArticleCount = [UILabel new];
    self.accountArticleCount.accessibilityIdentifier = @"reader-list-displayed-count";
    self.accountArticleCount.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium);
    self.accountArticleCount.textColor = RRReaderMutedColor();
    self.accountArticleCount.adjustsFontForContentSizeCategory = YES;
    self.accountArticleCount.numberOfLines = 0;

    self.accountRefreshStatus = [UILabel new];
    self.accountRefreshStatus.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium);
    self.accountRefreshStatus.textColor = RRReaderMutedColor();
    self.accountRefreshStatus.adjustsFontForContentSizeCategory = YES;
    self.accountRefreshStatus.numberOfLines = 0;
    self.accountRefreshStatus.hidden = YES;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[self.accountArticleTitle, self.accountArticleCount, self.accountRefreshStatus]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 3;
    header.layoutMarginsRelativeArrangement = YES;
    header.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(12, 24, 14, 24);
    self.articleTable.tableHeaderView = header;
    [self updateAccountArticleHeader];
#if DEBUG && TARGET_OS_SIMULATOR
    // Cold-entry fixture starts the indicator before the first viewport layout;
    // the actual asynchronous insert is scheduled at viewDidAppear.
    if ([self usesRefreshLayoutFixture] && self.allAccountsArticles) [self setAccountRefreshing:YES];
#endif
}

- (void)sharedAccountRefreshChanged:(NSNotification *)note
{
    if (!self.allAccountsArticles && ![note.object isEqual:self.readerAccountID]) return;
    [self updateSharedRefreshIndicator];
}

- (void)updateSharedRefreshIndicator
{
#if DEBUG && TARGET_OS_SIMULATOR
    if ([self usesRefreshLayoutFixture] && (self.refreshLayoutFixtureRound == 0 || self.refreshLayoutFixtureRunning)) return;
#endif
    RRFeedLoader *loader = RRFeedLoader.sharedLoader;
    BOOL refreshing = self.allAccountsArticles ? [loader isRefreshingAnyAccount] : [loader isRefreshingAccountID:self.readerAccountID];
    [self setAccountRefreshing:refreshing];
}

- (void)setAccountRefreshing:(BOOL)refreshing
{
    BOOL changed = self.accountRefresh.indicator.isAnimating != refreshing;
    [self.accountRefresh setRefreshing:refreshing];
    [self updateCompactArticleSummary];
    if (changed) [self recordArticleLayout:refreshing ? @"refresh_start" : @"refresh_end"];
}

- (void)showAccountRefreshError:(NSError *)error
{
    NSString *message = nil;
    if ([error.domain isEqualToString:RRFreshRSSServiceErrorDomain] && error.code == RRFreshRSSSyncPendingChanges) {
        message = error.localizedDescription;
    } else if (error) {
        message = [NSString stringWithFormat:NSLocalizedString(@"reader.sync-failed", nil), error.localizedDescription];
    }
    self.accountRefreshStatus.text = message;
    self.accountRefreshStatus.hidden = !message.length;
    [self sizeAccountArticleHeader];
    if (!message.length || !self.view.window) return;
    if (!self.accountRefreshStatus) RRReaderShowFeedback(self, message);
    else UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
}

// The unified list owns its viewport. Combining an automatically inset table
// with a manually sized safe-area frame makes the initial navigation layout
// dependent on when the scene and toolbar finish installing their safe areas.
- (void)layoutUnifiedArticleTable
{
    if (!self.accountArticleToolbar) return;
    UITableView *table = self.articleTable;
    if (!table.superview) return;
    CGRect safe = [self.view convertRect:self.view.safeAreaLayoutGuide.layoutFrame toView:table.superview];
    if (CGRectGetHeight(safe) <= 0) return;
    BOOL atTop = [self articleTableIsAtTop];
    BOOL interacting = table.isTracking || table.isDragging || table.isDecelerating;
    CGRect frame = safe;
    BOOL geometryChanged = table.contentInsetAdjustmentBehavior != UIScrollViewContentInsetAdjustmentNever ||
        !UIEdgeInsetsEqualToEdgeInsets(table.contentInset, UIEdgeInsetsZero) || !CGRectEqualToRect(table.frame, frame);
    if (geometryChanged) {
        table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        table.contentInset = UIEdgeInsetsZero;
        table.frame = frame;
        if (atTop && !interacting) [self setArticleTableToTop];
    }
    if (self.accountSearchEmptyView.superview) {
        self.accountSearchEmptyView.frame = [table.superview convertRect:table.frame toView:self.accountSearchEmptyView.superview];
    }
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self layoutUnifiedArticleTable];
    [self sizeAccountArticleHeader];
    [self pinInitialArticleTop];
    [self updateCompactArticleSummary];
}

- (BOOL)articleTableIsAtTop
{
    UITableView *table = self.articleTable;
    return table && table.contentOffset.y + table.adjustedContentInset.top <= 1.0;
}

- (void)setArticleTableToTop
{
    UITableView *table = self.articleTable;
    CGFloat top = -table.adjustedContentInset.top;
    if (fabs(table.contentOffset.y - top) > 0.5) {
        [table setContentOffset:CGPointMake(table.contentOffset.x, top) animated:NO];
    }
}

- (void)pinInitialArticleTop
{
    if (!self.initialArticleTopPending) return;
    UITableView *table = self.articleTable;
    if (table.isTracking || table.isDragging || table.isDecelerating) return;
    [self setArticleTableToTop];
}

- (void)recordArticleLayout:(NSString *)event
{
    if (!self.accountArticleToolbar || !PWDiagnosticsEnabled()) return;
    UITableView *table = self.articleTable;
    if (!table.superview) return;
    CGRect safe = [self.view convertRect:self.view.safeAreaLayoutGuide.layoutFrame toView:table.superview];
    PWDiagnosticsRecord(@"article_layout", event, @{
        @"aggregate": @(self.allAccountsArticles), @"offset": @(table.contentOffset.y),
        @"inset": @(table.contentInset.top), @"adjusted_inset": @(table.adjustedContentInset.top),
        @"frame_top": @(CGRectGetMinY(table.frame)), @"safe_top": @(CGRectGetMinY(safe)),
        @"header_height": @(CGRectGetHeight(table.tableHeaderView.frame)),
        @"compact": @(self.navigationItem.titleView == self.compactArticleSummary),
        @"refreshing": @(self.accountRefresh.indicator.isAnimating)
    });
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection
{
    [super traitCollectionDidChange:previousTraitCollection];
    if (!self.accountArticleTitle ||
        [self.traitCollection.preferredContentSizeCategory isEqual:previousTraitCollection.preferredContentSizeCategory]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.articleTable.tableHeaderView setNeedsLayout];
        [self sizeAccountArticleHeader];
        [self updateCompactArticleSummary];
    });
}

- (void)updateCompactArticleSummary
{
    if (!self.compactArticleSummary || self.accountSearchBar) return;
    UITableView *table = self.articleTable;
    CGFloat top = table.contentOffset.y + table.adjustedContentInset.top;
    UILabel *threshold = self.accountArticleCount.hidden ? self.accountArticleTitle : self.accountArticleCount;
    BOOL compact = top >= CGRectGetMaxY(threshold.frame) && !self.accountRefresh.indicator.isAnimating;
    UIView *titleView = compact ? self.compactArticleSummary : self.accountRefresh.indicator;
    if (self.navigationItem.titleView != titleView) self.navigationItem.titleView = titleView;
}

- (void)sizeAccountArticleHeader
{
    if (!self.accountArticleTitle) return;
    UITableView *table = self.articleTable;
    UIView *header = table.tableHeaderView;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (!header || width <= 0) return;
    CGFloat height = ceil([header systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                               withHorizontalFittingPriority:UILayoutPriorityRequired
                                     verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
    if (CGRectGetWidth(header.frame) == width && CGRectGetHeight(header.frame) == height) return;
    BOOL keepTop = self.accountArticleToolbar && [self articleTableIsAtTop] &&
        !table.isTracking && !table.isDragging && !table.isDecelerating;
    header.frame = CGRectMake(0, 0, width, height);
    table.tableHeaderView = header;
    if (keepTop) [self setArticleTableToTop];
}

- (void)setArticleCountLabel:(UILabel *)label inStack:(UIStackView *)stack visible:(BOOL)visible
{
    if (!label || !stack) return;
    label.hidden = !visible;
    label.isAccessibilityElement = visible;
    label.accessibilityElementsHidden = !visible;
    if (visible) {
        if (![stack.arrangedSubviews containsObject:label]) {
            [stack insertArrangedSubview:label atIndex:MIN((NSUInteger)1, stack.arrangedSubviews.count)];
        }
    } else if (label.superview == stack) {
        // Removing the hidden row also removes it from the table-header accessibility hierarchy.
        [stack removeArrangedSubview:label];
        [label removeFromSuperview];
    }
}

- (void)updateAccountArticleHeader
{
    if (!self.accountArticleToolbar) return;
    NSArray<NSString *> *titles = @[NSLocalizedString(@"reader.starred-articles", nil), NSLocalizedString(@"reader.unread-articles", nil), NSLocalizedString(@"reader.all-articles", nil)];
    self.accountArticleTitle.text = self.isFeedArticleScope || self.accountArticleFilter == RRArticleFilterNone
        ? self.accountArticleScopeTitle : titles[self.accountArticleFilter];
    self.accountArticleTitle.font = RRReaderFont(UIFontTextStyleTitle2, 23, UIFontWeightSemibold);
    self.accountArticleCount.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium);
    self.compactArticleTitle.font = RRReaderFont(UIFontTextStyleSubheadline, 15, UIFontWeightSemibold);
    self.compactArticleCount.font = RRReaderFont(UIFontTextStyleCaption2, 11, UIFontWeightRegular);
    BOOL showsCount = RRReaderShowsFilterCount(self.accountArticleFilter);
    self.accountArticleCount.text = showsCount ? self.listPresenter.accountArticleCountText : @"";
    UIStackView *header = (UIStackView *)self.articleTable.tableHeaderView;
    [self setArticleCountLabel:self.accountArticleCount inStack:header visible:showsCount];
    [self setArticleCountLabel:self.compactArticleCount inStack:self.compactArticleSummary visible:showsCount];
    BOOL canMarkRead = self.accountArticleFilter == RRArticleFilterAll || self.accountArticleFilter == RRArticleFilterUnread;
    BOOL showsBulkRead = canMarkRead && self.listPresenter.accountUnreadArticleCount > 0;
    if (self.showsAccountBulkRead != showsBulkRead) {
        self.showsAccountBulkRead = showsBulkRead;
        [self makeAccountArticleToolbar];
    }
    self.compactArticleTitle.text = self.accountArticleTitle.text;
    self.compactArticleCount.text = self.accountArticleCount.text;
    if (self.compactArticleSummary) {
        CGSize size = [self.compactArticleSummary systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
        self.compactArticleSummary.bounds = (CGRect){CGPointZero, size};
    }
    [self sizeAccountArticleHeader];
    [self updateCompactArticleSummary];
}

- (void)makeAccountArticleToolbar
{
    UIBarButtonItem *leadingSpace = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil];
    leadingSpace.width = 44;
    UIBarButtonItem *bulkRead = self.showsAccountBulkRead
        ? RRReaderPlainBarItem(@"checkmark", NSLocalizedString(@"reader.mark-this-list-as-read", nil), self, @selector(markVisibleScopeAsRead))
        : leadingSpace;
    self.toolbarItems = @[
        bulkRead,
        [UIBarButtonItem flexibleSpaceItem],
        RRReaderArticleFilterItem(self.accountArticleFilter, self, @selector(filterAccountArticles:)),
        [UIBarButtonItem flexibleSpaceItem],
        RRReaderPlainBarItem(@"magnifyingglass", NSLocalizedString(@"reader.search-articles", nil), self, @selector(openAccountArticleSearch)),
    ];
}

- (void)markVisibleScopeAsRead
{
    if (!self.showsAccountBulkRead) return;
    [self.presenter mvp_runAction:@"maskAllReaded2"];
}

- (void)presentAccountBulkReadConfirmationForCount:(NSUInteger)count confirm:(dispatch_block_t)confirm
{
    NSString *message = count ? [NSString stringWithFormat:NSLocalizedString(@"reader.list.bulk-unread-total", nil), (unsigned long)count] : NSLocalizedString(@"reader.list.no-unread", nil);
    [self presentAccountBulkReadSheetWithMessage:message confirmation:count ? confirm : nil];
}

- (void)presentAccountBulkReadFailure
{
    [self presentAccountBulkReadSheetWithMessage:NSLocalizedString(@"reader.couldnt-mark-as-read-try-again", nil) confirmation:nil];
}

- (void)presentAccountBulkReadSheetWithMessage:(NSString *)message confirmation:(dispatch_block_t)confirmation
{
    if (self.presentedViewController || !self.view.window) return;
    [self.view endEditing:YES];
    UIViewController *sheet = [UIViewController new];
    sheet.modalPresentationStyle = UIModalPresentationPageSheet;
    sheet.view.backgroundColor = RRReaderCanvasColor();
    sheet.view.accessibilityViewIsModal = YES;

    UIImageView *icon = [[UIImageView alloc] initWithImage:RRReaderSymbol(@"checkmark.circle", 34)];
    icon.tintColor = RRReaderMutedColor();
    icon.contentMode = UIViewContentModeCenter;
    [icon.heightAnchor constraintEqualToConstant:48].active = YES;

    UILabel *summary = [UILabel new];
    summary.text = message;
    summary.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightSemibold);
    summary.adjustsFontForContentSizeCategory = YES;
    summary.textColor = RRReaderTextColor();
    summary.textAlignment = NSTextAlignmentCenter;
    summary.numberOfLines = 0;

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[icon, summary]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 10;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [content setCustomSpacing:18 afterView:summary];

    __weak UIViewController *weakSheet = sheet;
    if (confirmation) {
        UIButton *confirm = [self bulkReadSheetButton:NSLocalizedString(@"reader.mark-all-as-read", nil) primary:YES];
        [confirm addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            [weakSheet dismissViewControllerAnimated:YES completion:confirmation];
        }] forControlEvents:UIControlEventTouchUpInside];
        [content addArrangedSubview:confirm];
    }
    UIButton *dismiss = [self bulkReadSheetButton:confirmation ? NSLocalizedString(@"reader.cancel", nil) : NSLocalizedString(@"reader.close", nil) primary:NO];
    [dismiss addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [weakSheet dismissViewControllerAnimated:YES completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];
    [content addArrangedSubview:dismiss];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [sheet.view addSubview:scroll];
    [scroll addSubview:content];
    UILayoutGuide *safe = sheet.view.safeAreaLayoutGuide;
    UILayoutGuide *frame = scroll.frameLayoutGuide;
    UILayoutGuide *guide = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [content.topAnchor constraintEqualToAnchor:guide.topAnchor constant:22],
        [content.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-16],
        [content.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20],
        [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-40],
    ]];

    CGFloat width = MIN(CGRectGetWidth(self.view.window.bounds), 540) - 40;
    sheet.sheetPresentationController.detents = @[
        [UISheetPresentationControllerDetent customDetentWithIdentifier:@"bulk-read" resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
            CGFloat height = [content systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                                  withHorizontalFittingPriority:UILayoutPriorityRequired
                                        verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
            return MIN(ceil(height) + 38, context.maximumDetentValue);
        }]
    ];
    sheet.sheetPresentationController.prefersEdgeAttachedInCompactHeight = YES;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (UIButton *)bulkReadSheetButton:(NSString *)title primary:(BOOL)primary
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = UIButtonConfiguration.filledButtonConfiguration;
    configuration.title = title;
    configuration.baseBackgroundColor = primary ? RRReaderColor(181, 53, 50, 181, 53, 50) : RRReaderSurfaceColor();
    configuration.baseForegroundColor = primary ? UIColor.whiteColor : RRReaderTextColor();
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(12, 14, 12, 14);
    button.configuration = configuration;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
    return button;
}

- (void)filterAccountArticles:(UIButton *)button
{
    RRArticleFilter filter = (RRArticleFilter)button.tag;
    if (self.accountArticleFilter == filter) return;
    [(RRListTableOutput *)self.outputer resetScrollReadTracking];
    [self clearArticleScrollPosition];
    self.accountArticleFilter = filter;
    CGFloat top = -self.articleTable.adjustedContentInset.top;
    self.pendingAccountOffset = @(top);
    if (self.accountSearchBar) {
        self.pageBeforeSearch = 1;
        self.offsetBeforeSearch = top;
    }
    [self makeAccountArticleToolbar];
    [self.listPresenter filterAccountArticlesWithStarred:filter == RRArticleFilterStarred unread:filter == RRArticleFilterUnread];
}

- (void)openAccountArticleSearch
{
    if (!self.accountSearchBar) {
        self.offsetBeforeSearch = self.articleTable.contentOffset.y;
        self.pageBeforeSearch = self.listPresenter.accountArticlePage;
        self.accountSearchBar = [UISearchBar new];
        self.accountSearchBar.searchBarStyle = UISearchBarStyleMinimal;
        self.accountSearchBar.placeholder = NSLocalizedString(@"reader.search-this-list", nil);
        self.accountSearchBar.searchTextField.accessibilityIdentifier = @"reader-list-search-field";
        self.accountSearchBar.searchTextField.accessibilityLabel = NSLocalizedString(@"reader.search-this-list", nil);
        self.accountSearchBar.delegate = self;
        self.navigationItem.rightBarButtonItems = @[
            RRReaderPlainBarItem(@"xmark", NSLocalizedString(@"reader.close-search", nil), self, @selector(closeAccountArticleSearch))
        ];
        self.navigationItem.titleView = self.accountSearchBar;
    }
    [self.accountSearchBar becomeFirstResponder];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyAccountArticleSearch) object:nil];
    [self.listPresenter invalidatePendingAccountSearch];
    if (searchBar.searchTextField.markedTextRange) return;
    [self performSelector:@selector(applyAccountArticleSearch) withObject:nil afterDelay:0.25];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyAccountArticleSearch) object:nil];
    [self applyAccountArticleSearch];
    [searchBar resignFirstResponder];
}

- (void)applyAccountArticleSearch
{
    if (!self.accountSearchBar || self.accountSearchBar.searchTextField.markedTextRange) return;
    NSString *query = [self.accountSearchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [(RRListTableOutput *)self.outputer resetScrollReadTracking];
    [self clearArticleScrollPosition];
    self.appliedAccountQuery = query;
    self.pendingAccountOffset = @(-self.articleTable.adjustedContentInset.top);
    ((RRListEmpty *)self.empty).searching = query.length > 0;
    self.accountSearchReloadPending = YES;
    [self.listPresenter searchAccountArticles:query restoringPage:0];
}

- (void)closeAccountArticleSearch
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyAccountArticleSearch) object:nil];
    [self.accountSearchBar resignFirstResponder];
    self.accountSearchBar = nil;
    [(RRListTableOutput *)self.outputer resetScrollReadTracking];
    [self clearArticleScrollPosition];
    self.appliedAccountQuery = nil;
    self.navigationItem.titleView = self.accountRefresh.indicator;
    [self updateCompactArticleSummary];
    self.navigationItem.rightBarButtonItems = @[self.articleMenuItem];
    ((RRListEmpty *)self.empty).searching = NO;
    self.pendingAccountOffset = @(self.offsetBeforeSearch);
    self.accountSearchReloadPending = YES;
    [self.listPresenter searchAccountArticles:nil restoringPage:self.pageBeforeSearch];
}

- (Class)mvp_presenterClass
{
    return NSClassFromString(@"RRListPresenter");
}

// The legacy empty-dataset hook queries the new fetch before UIKit reloads its
// existing rows. Log the two counts separately in the isolated UI fixture.
- (void)logAccountSearchTable:(UITableView *)table phase:(NSString *)phase
{
    if (!RRReaderUITestMode()) return;
    id<UITableViewDataSource> source = table.dataSource;
    NSInteger sourceSections = source ? ([source respondsToSelector:@selector(numberOfSectionsInTableView:)] ? [source numberOfSectionsInTableView:table] : 1) : 0;
    NSInteger sourceRows = 0;
    for (NSInteger section = 0; section < sourceSections; section++) {
        sourceRows += [source tableView:table numberOfRowsInSection:section];
    }
    NSInteger tableRows = 0;
    NSInteger tableSections = table.numberOfSections;
    for (NSInteger section = 0; section < tableSections; section++) {
        tableRows += [table numberOfRowsInSection:section];
    }
    NSLog(@"PageswellSearchScope %@ sourceSections=%ld sourceRows=%ld tableSections=%ld tableRows=%ld visibleCells=%lu emptyVisible=%d", phase, (long)sourceSections, (long)sourceRows, (long)tableSections, (long)tableRows, (unsigned long)table.visibleCells.count, [table isEmptyDataSetVisible]);
}

- (UIView *)makeAccountSearchEmptyView
{
    UIView *container = [UIView new];
    container.backgroundColor = RRReaderCanvasColor();
    container.accessibilityIdentifier = @"reader-account-search-empty";
    UIImageView *image = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"doc.text"]];
    image.tintColor = RRReaderMutedColor();
    image.contentMode = UIViewContentModeScaleAspectFit;
    image.isAccessibilityElement = NO;
    UILabel *title = [UILabel new];
    title.text = NSLocalizedString(@"reader.no-matching-articles", nil);
    title.font = RRReaderFont(UIFontTextStyleTitle2, 22, UIFontWeightSemibold);
    title.adjustsFontForContentSizeCategory = YES;
    title.textColor = RRReaderTextColor();
    title.textAlignment = NSTextAlignmentCenter;
    title.numberOfLines = 0;
    UILabel *detail = [UILabel new];
    detail.text = NSLocalizedString(@"reader.try-a-different-search-term-or-filter", nil);
    detail.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    detail.adjustsFontForContentSizeCategory = YES;
    detail.textColor = RRReaderMutedColor();
    detail.textAlignment = NSTextAlignmentCenter;
    detail.numberOfLines = 0;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[image, title, detail]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [image.heightAnchor constraintEqualToConstant:34],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-24],
        [stack.centerYAnchor constraintEqualToAnchor:container.centerYAnchor]
    ]];
    return container;
}

- (void)updateAccountSearchPresentation
{
    UITableView *table = self.articleTable;
    if (!table.superview) return;
    BOOL hasRows = NO;
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        if ([table numberOfRowsInSection:section] > 0) { hasRows = YES; break; }
    }
    BOOL empty = self.accountSearchBar && self.appliedAccountQuery.length && !hasRows;
    if (empty && !self.accountSearchEmptyView) {
        self.accountSearchEmptyView = [self makeAccountSearchEmptyView];
        self.accountSearchEmptyView.frame = table.frame;
        self.accountSearchEmptyView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [table.superview insertSubview:self.accountSearchEmptyView aboveSubview:table];
        // Do not expose the old table or its retained cells while the search is empty.
        table.accessibilityElementsHidden = YES;
        table.hidden = YES;
        table.userInteractionEnabled = NO;
    } else if (!empty && self.accountSearchEmptyView) {
        [self.accountSearchEmptyView removeFromSuperview];
        self.accountSearchEmptyView = nil;
        table.hidden = NO;
        table.userInteractionEnabled = YES;
        table.accessibilityElementsHidden = NO;
    }
}

- (void)clearArticleScrollPosition
{
    self.articleScrollAnchors = nil;
    self.articleScrollFallback = nil;
    self.articleScrollRestorePending = NO;
    self.articleScrollAnchorAtTop = NO;
    self.articleScrollRestoreGeneration++;
    self.articleScrollLastRestoreSettled = NO;
}

- (void)cancelArticleRestoreForPan:(UIPanGestureRecognizer *)gesture
{
    if (gesture.state == UIGestureRecognizerStateBegan && self.articleScrollRestorePending) {
        self.articleScrollLastRestoreSettled = NO;
        [self clearArticleScrollPosition];
    }
}

- (void)rememberArticleScrollPosition
{
    UITableView *table = self.articleTable;
    if (!table.window || self.articleScrollRestorePending) return;
    self.articleScrollLastRestoreSettled = NO;
    if (self.accountArticleToolbar && (self.initialArticleTopPending || [self articleTableIsAtTop])) {
        self.articleScrollAnchors = nil;
        self.articleScrollFallback = nil;
        self.articleScrollAnchorAtTop = YES;
        self.articleScrollRestorePending = YES;
        return;
    }
    if (!table.indexPathsForVisibleRows.count) return;
    self.articleScrollAnchorAtTop = NO;
    CGFloat offset = table.contentOffset.y;
    NSMutableArray<NSDictionary<NSString *, id> *> *anchors = [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *partial = [NSMutableArray array];
    NSArray<NSIndexPath *> *visible = [table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)];
    CGRect viewport = UIEdgeInsetsInsetRect(table.bounds, table.adjustedContentInset);
    for (NSIndexPath *path in visible) {
        if (path.section >= table.numberOfSections || path.row >= [table numberOfRowsInSection:path.section]) continue;
        UITableViewCell *cell = [table cellForRowAtIndexPath:path];
        id model = [cell isKindOfClass:RRFeedArticleCell.class] ? [cell valueForKey:@"model"] : nil;
        if (!model) {
            MVPTableViewOutput *output = (id)self.outputer;
            model = [output.inputer mvp_modelAtIndexPath:path];
        }
        if (![model isKindOfClass:EntityFeedArticle.class]) continue;
        NSManagedObjectID *objectID = [(EntityFeedArticle *)model objectID];
        if (!objectID || objectID.isTemporaryID) continue;
        CGRect row = cell ? [table convertRect:cell.bounds fromView:cell] : [table rectForRowAtIndexPath:path];
        CGFloat delta = CGRectGetMinY(row) - offset;
        NSDictionary *anchor = @{@"id":objectID, @"delta":@(delta)};
        // Prefer an actual unobscured row over a clipped row behind the pinned day header.
        CGRect unobscured = viewport;
        UIView *day = [table headerViewForSection:path.section];
        if (day && self.accountArticleToolbar) {
            CGRect dayRect = [table convertRect:day.bounds fromView:day];
            CGFloat top = MAX(CGRectGetMinY(viewport), CGRectGetMaxY(dayRect));
            unobscured = CGRectMake(CGRectGetMinX(viewport), top, CGRectGetWidth(viewport), MAX(0, CGRectGetMaxY(viewport) - top));
        }
        if (!self.accountArticleToolbar || (cell && CGRectContainsRect(CGRectInset(unobscured, -0.5, -0.5), row))) {
            [anchors addObject:anchor];
        } else {
            [partial addObject:anchor];
        }
        if (anchors.count >= 4) break;
    }
    for (NSDictionary *anchor in partial) {
        if (anchors.count >= 4) break;
        [anchors addObject:anchor];
    }
    if (!anchors.count) return;
    self.articleScrollAnchors = anchors.copy;
    self.articleScrollFallback = @(offset);
    self.articleScrollRestorePending = YES;
}

- (void)restoreArticleScrollPosition
{
    if (!self.articleScrollRestorePending || !self.articleListIsVisible) return;
    NSUInteger generation = ++self.articleScrollRestoreGeneration;
    BOOL stable = [self applyArticleScrollPositionBeforeAppearance:NO];
    if (self.accountArticleToolbar && self.articleScrollRestorePending && generation == self.articleScrollRestoreGeneration) {
        [self settleArticleScrollGeneration:generation pass:0 stablePasses:stable ? 1 : 0];
    }
}

- (void)settleArticleScrollGeneration:(NSUInteger)generation pass:(NSUInteger)pass stablePasses:(NSUInteger)stablePasses
{
    // FRC updates, explicit reloadData, and self-sizing rows can settle on different
    // layout passes. Keep the original anchor across this burst; never recapture a
    // temporarily shifted position. A newer mutation or user gesture invalidates this work.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.articleScrollRestoreGeneration || !self.articleScrollRestorePending || !self.articleListIsVisible || !self.articleTable.window) return;
        BOOL stable = [self applyArticleScrollPositionBeforeAppearance:NO];
        if (generation != self.articleScrollRestoreGeneration || !self.articleScrollRestorePending) return;
        NSUInteger consecutive = stable ? stablePasses + 1 : 0;
        // After resume, UITableView can replace estimated heights above the viewport
        // more than a second after the visible anchor first aligns. Keep checking
        // mid-list anchors through that layout window. The resting top can settle sooner.
        BOOL atTop = self.articleScrollAnchorAtTop;
        BOOL settled = consecutive >= 4 && (atTop || pass >= 14);
        if (settled || pass >= (atTop ? 14 : 24)) {
            [self recordArticleLayout:settled ? @"restore_settled" : @"restore_unsettled"];
            [self clearArticleScrollPosition];
            self.articleScrollLastRestoreSettled = settled;
            return;
        }
        [self settleArticleScrollGeneration:generation pass:pass + 1 stablePasses:consecutive];
    });
}

- (CGFloat)articleScrollTargetForTable:(UITableView *)table materialized:(BOOL *)materialized
{
    CGFloat target = self.articleScrollFallback.doubleValue;
    *materialized = YES; // Raw offset fallback when no saved article survives.
    MVPTableViewOutput *output = (id)self.outputer;
    NSFetchedResultsController *fetch = [(id)output.inputer fetch];
    for (NSDictionary<NSString *, id> *anchor in self.articleScrollAnchors) {
        NSManagedObjectID *wanted = anchor[@"id"];
        NSManagedObject *article = nil;
        for (NSManagedObject *candidate in fetch.fetchedObjects) {
            if ([candidate.objectID isEqual:wanted]) { article = candidate; break; }
        }
        NSIndexPath *path = article ? [fetch indexPathForObject:article] : nil;
        if (path && path.section < table.numberOfSections && path.row < [table numberOfRowsInSection:path.section]) {
            UITableViewCell *cell = [table cellForRowAtIndexPath:path];
            id displayed = [cell isKindOfClass:RRFeedArticleCell.class] ? [cell valueForKey:@"model"] : nil;
            BOOL actual = [displayed isKindOfClass:NSManagedObject.class] && [[displayed objectID] isEqual:wanted];
            CGRect row = actual ? [table convertRect:cell.bounds fromView:cell] : [table rectForRowAtIndexPath:path];
            target = CGRectGetMinY(row) - [anchor[@"delta"] doubleValue];
            *materialized = actual || !self.accountArticleToolbar;
            break;
        }
    }
    CGFloat minimum = -table.adjustedContentInset.top;
    CGFloat maximum = MAX(minimum, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
    return MIN(MAX(target, minimum), maximum);
}

- (BOOL)applyArticleScrollPositionBeforeAppearance:(BOOL)beforeAppearance
{
    if (!self.articleScrollRestorePending || (!beforeAppearance && !self.articleListIsVisible)) return NO;
    UITableView *table = self.articleTable;
    if (!table.window && !beforeAppearance) return NO;
    if (table.isTracking || table.isDragging || table.isDecelerating) {
        self.articleScrollLastRestoreSettled = NO;
        [self clearArticleScrollPosition];
        return NO;
    }
    [table layoutIfNeeded];
    if (self.articleScrollAnchorAtTop || (self.accountArticleToolbar && table.numberOfSections == 0)) {
        CGFloat previous = table.contentOffset.y;
        [self setArticleTableToTop];
        [self updateCompactArticleSummary];
        [self recordArticleLayout:@"restore_top"];
        BOOL stable = fabs(previous + table.adjustedContentInset.top) <= 1 && [self articleTableIsAtTop];
        if (!beforeAppearance && !self.accountArticleToolbar) [self clearArticleScrollPosition];
        return stable;
    }
    if (table.numberOfSections == 0) return NO;
    BOOL materialized = NO;
    CGFloat target = [self articleScrollTargetForTable:table materialized:&materialized];
    BOOL alreadyAligned = fabs(table.contentOffset.y - target) <= 1;
    if (!alreadyAligned) [table setContentOffset:CGPointMake(table.contentOffset.x, target) animated:NO];
    [table layoutIfNeeded];
    [self updateCompactArticleSummary];
    [self recordArticleLayout:@"restore_article"];
    if (!self.accountArticleToolbar) {
        if (!beforeAppearance) [self clearArticleScrollPosition];
        return YES;
    }
    // Re-read the target after layout, when UIKit may have replaced estimated row heights.
    CGFloat actualTarget = [self articleScrollTargetForTable:table materialized:&materialized];
    return alreadyAligned && materialized && fabs(table.contentOffset.y - actualTarget) <= 1;
}

- (void)reloadAccountSearchTable
{
    UITableView *table = self.articleTable;
    [self logAccountSearchTable:table phase:@"before"];
    [UIView performWithoutAnimation:^{
        [table reloadData];
        [table layoutIfNeeded];
        [self updateAccountSearchPresentation];
    }];
    [self logAccountSearchTable:table phase:@"presented"];
}

- (void)preserveScrollForArticleMutation
{
    if (!self.articleListIsVisible || self.pendingAccountOffset) return;
    if (!self.articleScrollRestorePending) [self rememberArticleScrollPosition];
    // Pause any scheduled correction while a new FRC/rebuild mutation is starting.
    if (self.accountArticleToolbar && self.articleScrollRestorePending) self.articleScrollRestoreGeneration++;
}

- (void)finishPreservingScrollForArticleMutation
{
    if (!self.articleScrollRestorePending) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [self restoreArticleScrollPosition]; });
}

#if DEBUG && TARGET_OS_SIMULATOR
- (BOOL)usesRefreshLayoutFixture
{
    return self.accountArticleToolbar && RRReaderUITestMode() &&
        [NSProcessInfo.processInfo.arguments containsObject:@"--pageswell-ui-refresh-layout"];
}

- (void)refreshLayoutFixtureSceneBackground:(NSNotification *)note
{
    if (note.object == self.view.window.windowScene) self.refreshLayoutFixtureWentBackground = YES;
}

- (void)refreshLayoutFixtureSceneActive:(NSNotification *)note
{
    if (note.object != self.view.window.windowScene || !self.refreshLayoutFixtureWentBackground) return;
    self.refreshLayoutFixtureWentBackground = NO;
    if (self.articleListIsVisible && self.refreshLayoutFixtureRound) [self runRefreshLayoutFixture];
}

- (void)runRefreshLayoutFixture
{
    if (![self usesRefreshLayoutFixture] || self.refreshLayoutFixtureRunning) return;
    self.refreshLayoutFixtureRunning = YES;
    NSUInteger round = ++self.refreshLayoutFixtureRound;
    BOOL atTop = [self articleTableIsAtTop];
    [self setAccountRefreshing:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        UITableView *table = strongSelf.articleTable;
        [strongSelf.view layoutIfNeeded];
        CGFloat gap = table.contentOffset.y + table.adjustedContentInset.top;
        CGRect safe = [strongSelf.view convertRect:strongSelf.view.safeAreaLayoutGuide.layoutFrame toView:table.superview];
        BOOL validDuring = strongSelf.accountRefresh.indicator.isAnimating &&
            fabs(CGRectGetMinY(table.frame) - CGRectGetMinY(safe)) <= 1.0 &&
            fabs(table.adjustedContentInset.top) <= 1.0 && (!atTop || fabs(gap) <= 1.0);
        if (atTop) {
            UINavigationBar *bar = strongSelf.navigationController.navigationBar;
            CGRect barFrame = [table.superview convertRect:bar.bounds fromView:bar];
            UILabel *title = strongSelf.accountArticleTitle;
            CGRect titleFrame = [table convertRect:title.bounds fromView:title];
            CGFloat titleGap = CGRectGetMinY(titleFrame) - CGRectGetMinY(table.bounds);
            validDuring = validDuring && CGRectGetHeight(barFrame) < 70.0 &&
                fabs(CGRectGetMinY(table.frame) - CGRectGetMaxY(barFrame)) <= 8.0 && fabs(titleGap - 12.0) <= 5.0;
        }
        MVPTableViewOutput *output = (id)strongSelf.outputer;
        NSFetchedResultsController *fetch = [(id)output.inputer fetch];
        NSManagedObjectContext *context = fetch.managedObjectContext;
        NSFetchRequest *feedRequest = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedInfo"];
        feedRequest.predicate = [NSPredicate predicateWithFormat:@"uuid == %@", @"ui-feed"];
        NSManagedObject *feed = [[context executeFetchRequest:feedRequest error:nil] firstObject];
        if (!context || !feed) @throw [NSException exceptionWithName:@"PageswellRefreshLayoutFixture" reason:@"Missing isolated fixture feed" userInfo:nil];
        [strongSelf preserveScrollForArticleMutation];
        NSString *identifier = [NSString stringWithFormat:@"ui-refresh-layout-%lu", (unsigned long)round];
        NSManagedObject *article = [NSEntityDescription insertNewObjectForEntityForName:@"EntityFeedArticle" inManagedObjectContext:context];
        [article setValuesForKeysWithDictionary:@{@"feed":feed, @"uuid":identifier, @"identifier":identifier, @"uniqueIdentifier":identifier,
            @"title":@"Fixture refreshed article", @"date":[NSDate dateWithTimeIntervalSinceNow:60.0 * round],
            @"readed":@NO, @"content":@"<p>Isolated refresh layout fixture.</p>"}];
        NSError *error = nil;
        if (![context obtainPermanentIDsForObjects:@[article] error:&error] || ![context save:&error]) {
            @throw [NSException exceptionWithName:@"PageswellRefreshLayoutFixture" reason:@"Isolated fixture save failed" userInfo:nil];
        }
        [context processPendingChanges];
        [strongSelf.listPresenter reloadAccountArticleScopeAtPage:strongSelf.listPresenter.accountArticlePage];
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf setAccountRefreshing:NO];
            [strongSelf restoreArticleScrollPosition];
            [strongSelf finishRefreshLayoutFixtureRound:round atTop:atTop validDuring:validDuring attempts:0];
        });
    });
}

- (void)finishRefreshLayoutFixtureRound:(NSUInteger)round atTop:(BOOL)atTop validDuring:(BOOL)validDuring attempts:(NSUInteger)attempts
{
    if (self.articleScrollRestorePending && attempts < 60) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf finishRefreshLayoutFixtureRound:round atTop:atTop validDuring:validDuring attempts:attempts + 1];
        });
        return;
    }
    UITableView *table = self.articleTable;
    BOOL topRestored = fabs(table.contentOffset.y + table.adjustedContentInset.top) <= 1.0 && !table.isTracking && !table.isDragging && !table.isDecelerating;
    BOOL stable = validDuring && !self.articleScrollRestorePending && (atTop ? topRestored : self.articleScrollLastRestoreSettled);
    self.refreshLayoutFixtureRunning = NO;
    self.accountArticleTitle.accessibilityValue = [NSString stringWithFormat:@"refresh-layout-%lu-%@", (unsigned long)round, stable ? @"stable" : @"shifted"];
    self.compactArticleTitle.accessibilityValue = self.accountArticleTitle.accessibilityValue;
}
#endif

- (void)mvp_reloadData
{
    if (self.accountArticleToolbar) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL searchReload = self.accountSearchReloadPending;
            self.accountSearchReloadPending = NO;
            if (!searchReload && !self.pendingAccountOffset && !self.articleScrollRestorePending) {
                [self rememberArticleScrollPosition];
            }
            if (searchReload) {
                [self reloadAccountSearchTable];
            } else {
                [super mvp_reloadData];
            }
            [self updateAccountArticleHeader];
            [self updateAccountSearchPresentation];
            if (self.pendingAccountOffset) {
                UITableView *table = self.articleTable;
                [table layoutIfNeeded];
                CGFloat minOffset = -table.adjustedContentInset.top;
                CGFloat maxOffset = MAX(minOffset, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
                CGFloat offset = MIN(MAX(self.pendingAccountOffset.doubleValue, minOffset), maxOffset);
                self.pendingAccountOffset = nil;
                [table setContentOffset:CGPointMake(0, offset) animated:NO];
                [self clearArticleScrollPosition];
                [self updateCompactArticleSummary];
            } else if (!searchReload) {
                [self restoreArticleScrollPosition];
            }
            if (searchReload) {
                [self.articleTable layoutIfNeeded];
                [self logAccountSearchTable:self.articleTable phase:@"final"];
                UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
            }
        });
        return;
    }

    MVPTableViewOutput* outputer = (id)self.outputer;
    if (!self.articleScrollRestorePending) [self rememberArticleScrollPosition];
    double heigt = self.navigationController.navigationBar.frame.size.height +  [self statusframe].size.height;
    double contentY = [[self.presenter mvp_valueWithSelectorName:@"currentOffset"] doubleValue];
    
    dispatch_async(dispatch_get_main_queue(), ^{
//        //NSLog(@"cc %@",@([[outputer inputer] mvp_count]));
        if ([[outputer inputer] mvp_count] == 0) {
            [[outputer tableview] setContentOffset:CGPointMake(0, contentY-heigt) animated:NO];
        }
        
        [super mvp_reloadData];
        [self restoreArticleScrollPosition];
    });
}

- (void)mvp_bindData
{
    if (self.accountArticleToolbar) {
        [self makeAccountArticleHeader];
        [self makeAccountArticleToolbar];
        return;
    }

    [self.presenter mvp_bindBlock:^(id view, id value) {
        [(id)view setTitle:value];
    } keypath:@"title"];
    
    
    
//    UIBarButtonItem* item = [self mvp_buttonItemWithActionName:@"showAchieve" title:@"显示归档文章"];
//    self.toolbarItems = @[item];
    
    UIBarButtonItem* t = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem* t2 = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UISegmentedControl* c = [[UISegmentedControl alloc] initWithItems:@[NSLocalizedString(@"reader.unread", nil),NSLocalizedString(@"reader.all", nil),NSLocalizedString(@"reader.read", nil),NSLocalizedString(@"reader.filter.starred", nil)]];
    c.apportionsSegmentWidthsByContent = YES;
    [c setTitleTextAttributes:@{NSFontAttributeName:RRReaderFont(UIFontTextStyleFootnote, 12, UIFontWeightMedium)} forState:UIControlStateNormal];
    UIBarButtonItem* i = [[UIBarButtonItem alloc] initWithCustomView:c];
    [c setSelectedSegmentIndex:3];
    [self mvp_bindAction:UIControlEventValueChanged target:c actionName:@"changeType:"];
    __weak typeof(c) wc = c;
    [self.presenter mvp_bindBlock:^(RRListView*  _Nonnull view, id  _Nonnull value) {
        if (value) {
            [wc setSelectedSegmentIndex:[value integerValue]];
            //NSLog(@"select %@",value);
        }
    } keypath:@"segmentOrigin"];
    
    UIBarButtonItem* item2 = [self mvp_buttonItemWithActionName:@"configit:" title:NSLocalizedString(@"reader.settings", nil)];
    item2.image = RRReaderSymbol(@"gearshape", 14);
    item2.accessibilityLabel = NSLocalizedString(@"reader.settings", nil);
    RRReaderHideSharedBarBackground(item2);
    RRReaderHideSharedBarBackground(i);
    self.toolbarItems = @[t2,i,t,item2];
}



- (void)mvp_configMiddleware
{
    [super mvp_configMiddleware];
    
//    //NSLog(@"----:::%f",[[UIApplication sharedApplication] delegate].window.safeAreaInsets.bottom);
    
    
    
//    [self mvp_bindSelector:@selector(viewDidDisappear:)];

    RRListEmpty* empty = [[RRListEmpty alloc] init];
    self.empty = empty;
    __weak typeof(self) weakSelf = self;
   
//    MVPTableViewOutput* o = self.outputer;
    [self.outputer setRegistBlock:^(RRListTableOutput *output) {
     
       
        output.canMove = NO;
        output.readerAccountID = weakSelf.readerAccountID;
        output.allAccountsArticles = weakSelf.allAccountsArticles;
        if (weakSelf.accountArticleToolbar) {
            output.tableview.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        }
        if (weakSelf.groupsArticleDates) {
            output.tableview.sectionHeaderTopPadding = CGFLOAT_MIN;
            output.tableview.estimatedSectionHeaderHeight = 30;
        }
        output.tableview.backgroundColor = RRReaderCanvasColor();
        if (@available(iOS 26.0, *)) {
            output.tableview.bottomEdgeEffect.hidden = weakSelf.accountArticleToolbar;
        }
        output.tableview.backgroundView = [UIView new];
        output.tableview.backgroundView.backgroundColor = RRReaderCanvasColor();
        
        [output registNibCell:@"RRFeedArticleCell2" withIdentifier:@"articleCell"];
        [output registNibCell:@"RRFeedArticleCell3" withIdentifier:@"articleCell2"];
#if !TARGET_OS_MACCATALYST
        [weakSelf registerForPreviewingWithDelegate:weakSelf sourceView:output.tableview];
#endif
        [empty setActionBlock:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                UIRefreshControl *refresh = output.tableview.refreshControl;
                if (refresh.isRefreshing) return;
                if (!weakSelf.accountArticleToolbar) {
                    refresh = output.refreshControl;
                    if (refresh.isRefreshing) return;
                    [refresh beginRefreshing];
                }
                [weakSelf.presenter mvp_runAction:@"refreshData:" value:refresh];
            });
        }];
        
//        [[output tableview] indicatorStyle]
        
        [[output actionsArrays] addObject:MVPCellActionModel.m(^(__kindof MVPCellActionModel * _Nonnull m) {
            m.title = NSLocalizedString(@"reader.star", nil);
            m.color = RRReaderAccentColor();
            m.action = @"markAsFavourite:";
        })];

        [[output actionsArrays] addObject:MVPCellActionModel.m(^(__kindof MVPCellActionModel * _Nonnull m) {
            m.title = NSLocalizedString(@"reader.mark-as-read", nil);
            m.action = @"markAsReaded:";
        })];
        
           NSDictionary* style = [[NSUserDefaults standardUserDefaults] valueForKey:@"style"];
        
        [[output leadActionsArrays] addObject:MVPCellActionModel.m(^(__kindof MVPCellActionModel * _Nonnull m) {
            m.title = NSLocalizedString(@"reader.read-later", nil);
            m.color = UIColor.hex(style[@"$main-tint-color"]);
            m.action = @"markAsReadLater:";
        })];
        
        [output setActionArraysBeforeUseBlock:^NSMutableArray * _Nonnull(NSMutableArray * _Nonnull actionsArrays, EntityFeedArticle*  _Nonnull model) {
            MVPCellActionModel *favorite = actionsArrays.firstObject;
            favorite.title = model.liked ? NSLocalizedString(@"reader.unstar", nil) : NSLocalizedString(@"reader.star", nil);
            if (model.readed) return [NSMutableArray arrayWithObject:favorite];
            return actionsArrays;
        }];
        
        [output setLeadActionsArraysBeforeUseBlock:^NSMutableArray * _Nonnull(NSMutableArray * _Nonnull actionsArrays, EntityFeedArticle*  _Nonnull model) {
            if (model.readlater) {
                MVPCellActionModel* m1 = actionsArrays.firstObject;
                m1.title = NSLocalizedString(@"reader.remove-from-read-later", nil);
            }
            else {
                MVPCellActionModel* m1 = actionsArrays.firstObject;
                m1.title = NSLocalizedString(@"reader.read-later", nil);
            }
            return actionsArrays;
        }];
        
        __weak UITableView* t = output.tableview;
        [[output.tableview rac_signalForSelector:@selector(accessibilityScroll:)] subscribeNext:^(RACTuple * _Nullable x) {
            if ([x[0] integerValue] == UIAccessibilityScrollDirectionUp) {
                if ([t contentOffset].y <= 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [weakSelf.presenter mvp_runAction:@"refreshData:" value:t.refreshControl];
                    });
                }
            }
        }];
        
        __block BOOL loadMore = false;
        void (^checkLoadMoreBlock)(CGPoint) = ^(CGPoint x) {
           if (weakSelf.paginatesAccountArticles && x.y <= -t.adjustedContentInset.top) return;
           CGFloat y1 = x.y + t.frame.size.height;
           CGFloat y2 = t.contentSize.height;
//           NSLog(@"-- %@ %@",@(y1),@(y2));/
           if(fabs(y1 - y2)< t.frame.size.height) {
               if(!loadMore) {
                   loadMore = true;
                   [weakSelf.presenter mvp_runAction:@"loadMore"];
               }
           } else {
               loadMore = false;
           }
        };
        
        [[t rac_valuesForKeyPath:@keypath(t, contentOffset) observer:weakSelf] subscribeNext:^(id  _Nullable x) {
            [weakSelf updateCompactArticleSummary];
            checkLoadMoreBlock([x CGPointValue]);
        }];
        
        [[t rac_valuesForKeyPath:@keypath(t, contentSize) observer:weakSelf] subscribeNext:^(id  _Nullable x) {
            //NSLog(@"%@",x);
            checkLoadMoreBlock([t contentOffset]);
        }];
        
        
        RRTableOutput* o = (id)output;
        o.canMutiSelect = YES;
//        [o setNewOffsetBlock:^(CGFloat offsetY) {
//            double heigt = weakSelf.navigationController.navigationBar.frame.size.height + [UIApplication sharedApplication].statusBarFrame.size.height;
//            //NSLog(@"-- @(%@)",@(offsetY+heigt));
//
//            [[weakSelf presenter] mvp_runAction:@"newOffset:" value:@(offsetY+heigt)];
//        }];
    }];
//    [o mvp_registerNib:[UINib nibWithNibName:@"RRFeedArticleCell2" bundle:[NSBundle mainBundle]] forCellReuseIdentifier:@"articleCell"];
   
}

- (Class)mvp_outputerClass
{
    return NSClassFromString(@"RRListTableOutput");
}



//- (void)reloadData
//{
//    [(id)self.outputer reloadData];
//}

/*
#pragma mark - Navigation

// In a storyboard-based application, you will often want to do a little preparation before navigation
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    // Get the new view controller using [segue destinationViewController].
    // Pass the selected object to the new view controller.
}
*/
#if !TARGET_OS_MACCATALYST
- (void)previewingContext:(id<UIViewControllerPreviewing>)previewingContext commitViewController:(UIViewController *)viewControllerToCommit
{
    if ([viewControllerToCommit isKindOfClass:NSClassFromString(@"SFSafariViewController")]) {
        [self mvp_presentViewController:viewControllerToCommit animated:YES completion:^{
            
        }];
    }
    else {
        [self mvp_pushViewController:viewControllerToCommit];
    }
}

- (UIViewController *)previewingContext:(id<UIViewControllerPreviewing>)previewingContext viewControllerForLocation:(CGPoint)location
{
    MVPTableViewOutput* outPut = (id)self.outputer;
    NSIndexPath* path = [outPut.tableview indexPathForRowAtPoint:location];
    if (!path) {
        return nil;
    }
    //    id vc = [self.presenter mvp_runAction:@"viewControllerAtIndexPath" value:path];
    id vc = [self.presenter mvp_valueWithSelectorName:@"viewControllerAtIndexPath:" sender:path];
    return vc;
}
#endif
- (void)back:(id)sender
{
    [self mvp_popViewController:nil];
}


- (BOOL)canBecomeFirstResponder
{
    return YES;
}

- (NSArray<UIKeyCommand *> *)keyCommands
{
    return @[
              [UIKeyCommand keyCommandWithInput_IOS13:@"s" modifierFlags:UIKeyModifierCommand action:@selector(switchFavorite) discoverabilityTitle:NSLocalizedString(@"reader.star-or-unstar", nil)],
                       [UIKeyCommand keyCommandWithInput_IOS13:@"r" modifierFlags:UIKeyModifierCommand action:@selector(switchReadLater) discoverabilityTitle:NSLocalizedString(@"reader.toggle-read-later", nil)],
             [UIKeyCommand keyCommandWithInput_IOS13:UIKeyInputLeftArrow modifierFlags:UIKeyModifierCommand action:@selector(allScreen:) discoverabilityTitle:NSLocalizedString(@"reader.full-screen", nil)],
             [UIKeyCommand keyCommandWithInput_IOS13:UIKeyInputRightArrow modifierFlags:UIKeyModifierCommand action:@selector(speScreen:) discoverabilityTitle:NSLocalizedString(@"reader.split-view", nil)],
                  [UIKeyCommand keyCommandWithInput_IOS13:UIKeyInputUpArrow modifierFlags:UIKeyModifierCommand action:@selector(lastArticle:) discoverabilityTitle:NSLocalizedString(@"reader.previous-article", nil)],
                  [UIKeyCommand keyCommandWithInput_IOS13:UIKeyInputDownArrow modifierFlags:UIKeyModifierCommand action:@selector(nextArticle:) discoverabilityTitle:NSLocalizedString(@"reader.next-article", nil)],
             [UIKeyCommand keyCommandWithInput:UIKeyInputUpArrow modifierFlags:0 action:@selector(pageUp)],
             [UIKeyCommand keyCommandWithInput:UIKeyInputDownArrow modifierFlags:0 action:@selector(pageDown)],
             
             [UIKeyCommand keyCommandWithInput_IOS13:UIKeyInputEscape modifierFlags:0 action:@selector(back:) discoverabilityTitle:NSLocalizedString(@"reader.go-back", nil)]
             ];
}

- (void)allScreen:(id)sender
{
 
    if (self.splitViewController.displayMode == 2) {
        UIBarButtonItem* item = self.splitViewController.displayModeButtonItem;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [[item target] performSelector:item.action];
#pragma clang diagnostic pop
    }

}
- (void)speScreen:(id)sender
{
//    [self.splitViewController setPreferredDisplayMode:UISplitViewControllerDisplayModeAutomatic];
    if (self.splitViewController.displayMode == 1) {
        UIBarButtonItem* item = self.splitViewController.displayModeButtonItem;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [[item target] performSelector:item.action];
#pragma clang diagnostic pop
    }
}

- (id<RRProvideDataProtocol>)speView
{
    id vc = [[self.splitViewController viewControllers] lastObject];
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = [vc topViewController];
    }
    if ([vc conformsToProtocol:@protocol(RRProvideDataProtocol)]) {
        return vc;
    }
    return nil;
}

- (void)lastArticle:(id)sender
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(loadLast)]) {
        [vc loadLast];
    }
}

- (void)nextArticle:(id)sender
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(loadNext)]) {
        [vc loadNext];
    }
}

- (void)pageUp
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(pageUp)]) {
        [vc pageUp];
    }
}
- (void)pageDown
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(pageDown)]) {
        [vc pageDown];
    }
}

- (void)switchFavorite
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(switchFavorite)]) {
        [vc switchFavorite];
    }
}
- (void)switchReadLater
{
    id<RRProvideDataProtocol> vc = [self speView];
    if (vc && [vc respondsToSelector:@selector(switchReadlater)]) {
        [vc switchReadlater];
    }
}

//- (BOOL)canResignFirstResponder
//{
//    return NO;
//}
@end
