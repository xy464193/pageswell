//
//  RRListPresenter.m
//  rework-reader
//
//  Created by 张超 on 2019/2/21.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "../../Functions/Custom/RRReaderPresentation.h"
#import "RRListPresenter.h"
#import "RRFeedInfoListModel.h"
#import "RRFeedInfoListOtherModel.h"
#import "RPDataManager.h"
@import ui_base;
#import "RRCoreDataModel.h"
#import "RRFeedArticleCell.h"
#import "RRFeedArticleModel.h"
#import "RRFeedInfoInputer.h"
#import "RRProvideDataProtocol.h"
#import "RRListInputer.h"
#import "RRFeedLoader.h"
#import "RRFeedAction.h"
#import "../../Functions/CoreData/RRAccountStore.h"
@import SafariServices;
@import oc_string;
@import DateTools;
#import "RRListView.h"
#import "RRSafariViewController.h"
@import MagicalRecord;
#import "RRExtraViewController.h"
@import ReactiveObjC;
#import "UIViewController+PresentAndPush.h"
#import "RRFeedManager.h"

static NSString * const kShortcutItemsKey = @"kShortcutItemsKey";

typedef struct  {
    NSUInteger page1;
    NSUInteger page2;
    NSUInteger page3;
    NSUInteger page4;
} PageState;

typedef struct  {
    BOOL page1;
    BOOL page2;
    BOOL page3;
    BOOL page4;
} LoadState;

@interface RRListPresenter ()
{
    
}

@property (nonatomic, strong) NSString* title;
@property (nonatomic, strong) NSString* modelTitle;
@property (nonatomic, strong) NSNumber* segmentOrigin;

@property (nonatomic, strong) RRFeedInfoListModel* infoModel;
@property (nonatomic, strong) RRFeedInfoListOtherModel* styleModel;

@property (nonatomic, strong) RRFeedInfoInputer* inputer;
@property (nonatomic, strong) RRListInputer* inputerCoreData;

@property (nonatomic, strong) NSMutableArray* hashTable;
@property (nonatomic, assign) NSUInteger currentIdx;
@property (nonatomic, assign) BOOL refreshing;

@property (nonatomic, assign) BOOL isTrait;
@property (nonatomic, assign) BOOL loadedAll;
@property (atomic) NSUInteger searchGeneration;
@property (nonatomic) BOOL searchPending;
@property (nonatomic, strong) NSManagedObjectContext *searchContext;

@property (nonatomic, assign) double t1OffesetY;
@property (nonatomic, assign) double t2OffesetY;
@property (nonatomic, assign) double t3OffesetY;
@property (nonatomic, assign) double t4OffesetY;

@property (nonatomic, assign) PageState pageState;
@property (nonatomic, assign) LoadState loadState;


@end

@implementation RRListPresenter

- (void)setInitailOffset:(NSNumber*)y
{
    self.t1OffesetY = self.t2OffesetY = self.t3OffesetY = self.t4OffesetY = [y doubleValue];
}

- (NSNumber*)currentOffset
{
    switch (self.currentIdx) {
        case 0:
        {
            return @(self.t1OffesetY);
            break;
        }
        case 1:
        {
            return @(self.t2OffesetY);
            break;
        }
        case 2:
        {
            return @(self.t3OffesetY);
            break;
        }
        case 3:
        {
            return @(self.t4OffesetY);
            break;
        }
        default:
            break;
    }
    return @(self.t1OffesetY);
}

- (void)newOffset:(NSNumber*)offsetY
{
    switch (self.currentIdx) {
        case 0:
        {
            self.t1OffesetY = [offsetY doubleValue];
            break;
        }
        case 1:
        {
            self.t2OffesetY = [offsetY doubleValue];
            break;
        }
        case 2:
        {
            self.t3OffesetY = [offsetY doubleValue];
            break;
        }
        case 4:
        {
           self.t4OffesetY = [offsetY doubleValue];
           break;
        }
        default:
            break;
    }
}

- (void)trait
{
    self.isTrait = YES;
}

- (void)notTrait
{
    self.isTrait = NO;
}

- (NSMutableArray *)hashTable
{
    if (!_hashTable) {
        _hashTable = [[NSMutableArray alloc] init];
    }
    return _hashTable;
}


//- (void)viewDidDisappear:(BOOL)animated
//{
//    [self reloadHashData];
//}

- (void)viewDidAppear:(BOOL)animated
{
    [self reloadHashData];
}

- (void)reloadHashData
{
    [self.hashTable removeAllObjects];
    [self.hashTable addObjectsFromArray:self.inputerCoreData.allModels];
}


- (void)reloadHashDataWithouClean
{
    NSSet *knownArticles = [NSSet setWithArray:self.hashTable];
    for (id article in self.inputerCoreData.allModels) {
        if (![knownArticles containsObject:article]) [self.hashTable addObject:article];
    }
}

- (void)updateHashData
{
    // BUGFIXED
    NSArray* a = self.inputerCoreData.allModels;
    a = a.reverse.filter(^BOOL(id  _Nonnull x) {
        return [self.hashTable indexOfObject:x] == NSNotFound;
    });
    [a enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [self.hashTable insertObject:obj atIndex:0];
    }];
    
//    [self.hashTable removeAllObjects];
//    [self.hashTable addObjectsFromArray:self.inputerCoreData.allModels];
}

- (RRFeedInfoInputer *)inputer
{
    if (!_inputer) {
        _inputer = [[RRFeedInfoInputer alloc] init];
    }
    return _inputer;
}

- (RRListInputer *)inputerCoreData
{
    if (!_inputerCoreData) {
        _inputerCoreData = [[RRListInputer alloc] init];

    }
    return _inputerCoreData;
}

- (id)mvp_inputerWithOutput:(id<MVPOutputProtocol>)output
{
    return self.inputerCoreData;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    self.refreshing = NO;
    PageState state = {1,1,1,1};
    self.pageState = state;
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateHashData) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountSearchDataChanged:) name:@"RRMainListNeedUpdate" object:nil];
    
    id m = model.userInfo[@"model"];
    if (!m) {
        return;
    }
    if ([m isKindOfClass:[RRFeedInfoListModel class]]) {
        RRFeedInfoListModel* mm = m;
        self.modelTitle = self.title = mm.title;
        self.infoModel = mm;
    
        if (mm.thehub) {
//            mm.thehub.slider = 3;
            self.inputerCoreData.hub = mm.thehub;
            [self.inputerCoreData predicate];
            [self changeTypeByType:mm.thehub.slider];
            self.segmentOrigin = @(mm.thehub.slider);
        } else if (mm.feed) {
//            mm.feed.slider = 3;
            self.inputerCoreData.feed = mm.feed;
            [self.inputerCoreData predicate];
            [self changeTypeByType:mm.feed.slider];
            self.segmentOrigin = @(mm.feed.slider);
        }
    }
    else if([m isKindOfClass:[RRFeedInfoListOtherModel class]])
    {
        RRFeedInfoListOtherModel* mm = m;
        self.modelTitle = self.title = mm.title;
        self.styleModel = mm;
        self.inputerCoreData.model = mm;
        
    }
}

- (void)forSearch:(id)sender
{
    __weak typeof(self) weakself = self;
    UIAlertController* a = UI_ActionSheet()
    .titled(NSLocalizedString(@"reader.shortcuts", nil))
    .recommend(NSLocalizedString(@"reader.copy-url-scheme", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
//        //NSLog(@"%@",self.styleModel.readStyle.keyword);
        NSString* scheme = [NSString stringWithFormat:@"readerprime://search?keyword=%@",weakself.styleModel.readStyle.keyword._urlEncodeString];
        [[UIPasteboard generalPasteboard] setString:scheme];
        RRReaderShowFeedback((UIViewController *)weakself.view, NSLocalizedString(@"reader.copied-to-clipboard", nil));
    });
    if (![UIDevice currentDevice].iPad()) {
        a.action(NSLocalizedString(@"reader.add-to-quick-actions", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            NSString* scheme = [NSString stringWithFormat:@"readerprime://search?keyword=%@",weakself.styleModel.readStyle.keyword._urlEncodeString];
            [self insertShortcutItems:scheme name:weakself.styleModel.readStyle.keyword];
        })
        .action(NSLocalizedString(@"reader.reset-quick-actions", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            [self resetShortcutItems];
        });
    }
    a.cancel(NSLocalizedString(@"reader.cancel", nil), nil);
    
    if ([UIDevice currentDevice].iPad()) {
        [[self view] showAsProver:a view:[(UIViewController*)[self view] view] item:sender arrow:UIPopoverArrowDirectionDown];
    }
    else {
        a.show((id)self.view);
    }
}

- (void)insertShortcutItems:(NSString*)scheme name:(NSString*)keyword
{
    NSUserDefaults * ud = [NSUserDefaults standardUserDefaults];
    NSArray* allShort = [ud arrayForKey:kShortcutItemsKey];
    if (!allShort) {
        allShort = @[];
    }
    NSMutableArray* shorts = [allShort mutableCopy];
    __block BOOL has = false;
    [shorts enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if ([obj[@"keyword"] isEqualToString:keyword]) {
            has = YES;
            *stop = YES;
        }
    }];
    
    if (has) {
        RRReaderShowFeedback((UIViewController *)self.view, [NSString stringWithFormat:NSLocalizedString(@"reader.is-already-in-your-search-shortcuts", nil),keyword]);
        return;
    }
    [shorts addObject:@{
                        @"scheme":scheme,
                        @"keyword":keyword
                        }];
    [ud setObject:shorts forKey:kShortcutItemsKey];
    [ud synchronize];
    RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.added", nil));
    [self reloadShortcutItems];
}

- (void)resetShortcutItems
{
    NSUserDefaults * ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:@[] forKey:kShortcutItemsKey];
    [ud synchronize];
    [self reloadShortcutItems];
    RRReaderShowFeedback((UIViewController *)[self view], NSLocalizedString(@"reader.reset-complete", nil));
}

- (void)reloadShortcutItems
{
    [UIApplication sharedApplication].shortcutItems = [self generateShortCutForAppIcon];
}

- (NSArray*)generateShortCutForAppIcon
{
    NSUserDefaults * ud = [NSUserDefaults standardUserDefaults];
    NSArray* allShort = [ud arrayForKey:kShortcutItemsKey];
    if (!allShort) {
        allShort = @[];
    }
//    return allShort.ma;
    return allShort.map(^id _Nonnull(NSDictionary*  _Nonnull x) {
        return [[UIApplicationShortcutItem alloc] initWithType:@"search" localizedTitle:[NSString stringWithFormat:NSLocalizedString(@"reader.search-for", nil),x[@"keyword"]] localizedSubtitle:nil icon:[UIApplicationShortcutIcon iconWithTemplateImageName:@"search"] userInfo:x];
    });
}

- (void)removeIt:(id)sender
{
    __weak typeof(self) weakSelf = self;
    [self configFeeds:sender selected:^(EntityFeedInfo * en) {
        [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
            EntityHub* hub = [weakSelf.infoModel.thehub MR_inContext:localContext];
            EntityFeedInfo* target = [en MR_inContext:localContext];
            [hub removeInfosObject:target];
        } completion:^(BOOL contextDidSave, NSError * _Nullable error) {
            if (contextDidSave) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderShowFeedback((UIViewController *)[weakSelf view], NSLocalizedString(@"reader.removed", nil));
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                     [(id)weakSelf.view mvp_popViewController:nil];
                });
            }
        }];
    }];
}

- (void)deleteIt:(id)sender
{
    if (self.infoModel.thehub) {
        [self deleteHub:sender];
        return;
    }
    
    __weak typeof(self) weakSelf = self;
    [RRFeedAction delFeed:self.infoModel.feed view:(id)self.view item:sender arrow:UIPopoverArrowDirectionDown finish:^{
        [(id)weakSelf.view mvp_popViewController:nil];
    }];
}

- (void)deleteHub:(id)sender
{
    RRFeedInfoListModel* m = self.infoModel;
    
    __weak typeof(self) weakSelf = self;
    UI_Alert()
    .titled([NSString stringWithFormat:NSLocalizedString(@"reader.remove-the-category", nil),m.thehub.title])
    .recommend(NSLocalizedString(@"reader.delete", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [RRFeedManager removeHUB:m.thehub complete:^(BOOL s) {
            if (s) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.done", nil));
//                    [weakSelf loadData];
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                    [(id)weakSelf.view mvp_popViewController:nil];
                });
            }
            else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
                });
            }
        }];
    }).cancel(NSLocalizedString(@"reader.cancel", nil), nil)
    .show((id)self.view);
}

- (void)deleteIt2:(id)sender
{
    NSSet* s = [self.infoModel.feed.articles filteredSetUsingPredicate:[NSPredicate predicateWithFormat:@"liked = YES OR readlater = YES"]];
    NSString* m = [NSString stringWithFormat:NSLocalizedString(@"reader.total-articles", nil),self.infoModel.feed.articles.count];
    if (s.count > 0) {
        m = [NSString stringWithFormat:NSLocalizedString(@"reader.total-articles-starred-articles-to-keep", nil),self.infoModel.feed.articles.count,s.count];
    }
    
    UI_ActionSheet()
    .titled([NSString stringWithFormat:NSLocalizedString(@"reader.delete-2", nil),self.infoModel.feed.title])
    .descripted(m)
    .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
        
    })
    .recommend(NSLocalizedString(@"reader.delete", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [self delFeedInfo:self.infoModel.feed];
    })
    .show((id)self.view);
}

- (void)delFeedInfo:(EntityFeedInfo*)info
{
    __weak typeof(self) weakSelf = self;
    [RRAccountStore unsubscribeLocalFeedID:info.objectID completion:^(NSError *error) {
        UIViewController *view = (UIViewController *)weakSelf.view;
        RRReaderShowFeedback(view, error ? error.localizedDescription : NSLocalizedString(@"reader.deleted", nil));
        if (!error) [(id)view mvp_popViewController:nil];
    }];
}

- (void)refreshData:(UIRefreshControl*)sender
{
    if (self.refreshing) {
        return;
    }
    self.refreshing = YES;
    
    __weak typeof(self) weakSelf = self;
    NSString *accountID = self.styleModel.readStyle.accountID;
    if (self.styleModel.readStyle.allAccountsUnread) {
        [(RRListView *)self.view showAccountRefreshError:nil];
        [(RRListView *)self.view setAccountRefreshing:YES];
        NSError *listError = nil;
        NSArray *accounts = [RRAccountStore visibleAccounts:&listError];
        if (listError) {
            self.refreshing = NO;
            [sender endRefreshing];
            [(RRListView *)self.view setAccountRefreshing:NO];
            [(RRListView *)self.view showAccountRefreshError:listError];
            return;
        }
        dispatch_group_t group = dispatch_group_create();
        __block NSError *firstError = nil;
        for (NSDictionary *account in accounts) {
            dispatch_group_enter(group);
            [[RRFeedLoader sharedLoader] refreshAccountID:account[@"id"] completion:^(NSError *error) {
                if (error && !firstError) firstError = error;
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            [sender endRefreshing];
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.refreshing = NO;
            [(RRListView *)strongSelf.view setAccountRefreshing:[RRFeedLoader.sharedLoader isRefreshingAnyAccount]];
            [strongSelf reloadAccountArticleScopeAtPage:strongSelf.inputerCoreData.currentPage];
            [(RRListView *)strongSelf.view showAccountRefreshError:firstError];
        });
        return;
    }
    if (accountID.length) {
        [(RRListView *)self.view showAccountRefreshError:nil];
        [(RRListView *)self.view setAccountRefreshing:YES];
        [[RRFeedLoader sharedLoader] refreshAccountID:accountID completion:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) strongSelf = weakSelf;
                strongSelf.refreshing = NO;
                if (!strongSelf) return;
                [(RRListView *)strongSelf.view setAccountRefreshing:NO];
                strongSelf.loadedAll = NO;
                if (strongSelf.styleModel.readStyle.articleSearchQuery.length) [strongSelf reloadAccountArticleScopeAtPage:strongSelf.inputerCoreData.currentPage];
                else {
                    [(RRListView *)strongSelf.view preserveScrollForArticleMutation];
                    [strongSelf.inputerCoreData rebuildFetch];
                    [strongSelf reloadHashData];
                    [strongSelf.view mvp_reloadData];
                }
                [(RRListView *)strongSelf.view showAccountRefreshError:error];
            });
        }];
        return;
    }

    [self updateFeedData:^(NSInteger x) {
        weakSelf.refreshing = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *message = x == 0 ? NSLocalizedString(@"reader.no-new-articles", nil) : [NSString stringWithFormat:NSLocalizedString(@"reader.updated-articles", nil), (long)x];
            RRReaderShowFeedback((UIViewController *)weakSelf.view, message);
            [sender endRefreshing];
            [weakSelf updateHashData];
        });
    }];
   
}

- (void)filterAccountArticlesWithStarred:(BOOL)starred unread:(BOOL)unread
{
    RRReadStyle *style = self.styleModel.readStyle;
    style.liked = starred;
    style.onlyUnread = unread;
    style.onlyReaded = NO;
    style.readlater = NO;
    [self reloadAccountArticleScopeAtPage:1];
}

- (void)invalidatePendingAccountSearch
{
    self.searchGeneration++;
    self.searchPending = YES;
}

- (void)accountSearchDataChanged:(NSNotification *)note
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.searchPending || !self.styleModel.readStyle.articleSearchQuery.length || ![(UIViewController *)self.view viewIfLoaded].window) return;
        [self reloadAccountArticleScopeAtPage:self.inputerCoreData.currentPage];
    });
}

- (void)searchAccountArticles:(NSString *)query restoringPage:(NSUInteger)page
{
    RRReadStyle *style = self.styleModel.readStyle;
    style.articleSearchQuery = query;
    [self reloadAccountArticleScopeAtPage:MAX(page, 1)];
}

- (NSUInteger)accountArticlePage
{
    return self.inputerCoreData.currentPage;
}

- (void)reloadAccountArticleScopeAtPage:(NSUInteger)page
{
    self.pageState = (PageState){page, 1, 1, 1};
    self.loadState = (LoadState){0};
    self.loadedAll = NO;
    self.inputerCoreData.currentPage = page;
    [self invalidatePendingAccountSearch];
    if (!self.styleModel.readStyle.articleSearchQuery.length) {
        self.searchPending = NO;
        [(RRListView *)self.view preserveScrollForArticleMutation];
        self.inputerCoreData.searchResultIDs = nil;
        [self.inputerCoreData rebuildFetch];
        [self reloadHashData];
        [self.view mvp_reloadData];
        return;
    }
    // Build the predicate on the UI queue; it contains scalar values and permanent IDs only.
    NSPredicate *scope = self.inputerCoreData.scopePredicate;
    NSArray *sort = [self.inputerCoreData sortDescriptors];
    NSUInteger limit = [self.inputerCoreData fetchLimitCount];
    if (!self.searchContext) {
        NSPersistentStoreCoordinator *coordinator = [NSManagedObjectContext MR_rootSavingContext].persistentStoreCoordinator;
        if (!coordinator) { self.searchPending = NO; RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.couldnt-open-the-local-database", nil)); return; }
        self.searchContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
        self.searchContext.persistentStoreCoordinator = coordinator;
    }
    if (!self.inputerCoreData.searchResultIDs) self.inputerCoreData.searchResultIDs = @[];
    NSUInteger generation = self.searchGeneration;
    NSManagedObjectContext *context = self.searchContext;
    self.searchPending = YES;
    __weak typeof(self) weakSelf = self;
    [context performBlock:^{
        if (!weakSelf || weakSelf.searchGeneration != generation) return;
        [context reset];
        NSError *error = nil;
        NSUInteger total = 0, unread = 0;
        NSArray<NSManagedObjectID *> *ids = [RRListInputer backgroundSearchIDsInContext:context predicate:scope sort:sort limit:limit total:&total unread:&unread error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.searchGeneration != generation) return;
            strongSelf.searchPending = NO;
            if (error || !ids) { RRReaderShowFeedback((UIViewController *)strongSelf.view, error.localizedDescription ?: NSLocalizedString(@"reader.couldnt-complete-the-action", nil)); return; }
            strongSelf.inputerCoreData.searchResultIDs = ids;
            strongSelf.inputerCoreData.searchResultCount = total;
            strongSelf.inputerCoreData.searchUnreadCount = unread;
            strongSelf.loadedAll = ids.count >= total;
            [strongSelf.inputerCoreData rebuildFetch];
            [strongSelf reloadHashData];
            [strongSelf.view mvp_reloadData];
        });
    }];
}

- (void)updateFeedData:(void (^)(NSInteger x))finished
{
    __weak typeof(self) ws = self;
    if (self.infoModel) {
        if (self.infoModel.feed) {
            //单订阅源更新
            __block NSMutableArray* temp = [[NSMutableArray alloc] init];
            [[RRFeedLoader sharedLoader] loadFeed:[self.infoModel.feed.url absoluteString] infoBlock:^(MWFeedInfo * _Nonnull info) {
            } itemBlock:^(MWFeedItem * _Nonnull item) {
                // AllReadyTODO:新增文章
                RRFeedArticleModel* m = [[RRFeedArticleModel alloc] initWithItem:item];
                [temp addObject:m];
            } errorBlock:^(NSError * _Nonnull error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderShowFeedback((UIViewController *)ws.view, [error localizedDescription]);
                });
            } finishBlock:^{
                [RRFeedAction insertArticle:temp withFeed:self.infoModel.feed finish:^(NSUInteger x) {
                    if (finished) {
                        finished(x);
                    }
                }];
            } needUpdateIcon:NO];
        }
        else if(self.infoModel.thehub){
            //订阅源集合更新
            __block NSInteger finishCount = 0;
            __block NSInteger allArticleCount = 0;
            __block NSInteger allCount = self.infoModel.thehub.infos.count;
            [self.infoModel.thehub.infos enumerateObjectsUsingBlock:^(EntityFeedInfo * _Nonnull obj, BOOL * _Nonnull stop) {
                __block NSMutableArray* temp = [[NSMutableArray alloc] init];
                [[RRFeedLoader sharedLoader] loadFeed:[obj.url absoluteString] infoBlock:^(MWFeedInfo * _Nonnull info) {
                } itemBlock:^(MWFeedItem * _Nonnull item) {
                    ////NSLog(@"%@",item.title);
                    // AllReadyTODO:新增文章
                    RRFeedArticleModel* m = [[RRFeedArticleModel alloc] initWithItem:item];
                    [temp addObject:m];
                } errorBlock:^(NSError * _Nonnull error) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                      RRReaderShowFeedback((UIViewController *)ws.view, [error localizedDescription]);
                   });
                } finishBlock:^{
                    [RRFeedAction insertArticle:temp withFeed:obj finish:^(NSUInteger x) {
                        finishCount ++;
                        allArticleCount += x;
                        if (finishCount == allCount) {
                            if (finished) {
                                finished(allArticleCount);
                            }
                        }
                    }];
                } needUpdateIcon:NO];
            }];
            
        }
       
    }
    else if(self.styleModel)
    {
        //RRALTODO: 为了适配更多更新方式，这里要优化
        [self updateFeedData2:finished];
    }
}


- (void)updateFeedData2:(void (^)(NSInteger x))finished
{
    NSArray* all = [self.styleModel.readStyle.feeds allObjects];
    if (!all) {
        all = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:nil key:nil value:nil sort:@"sort" asc:YES];
    }
    all =
    all.filter(^BOOL(RRFeedInfoListModel*  _Nonnull x) {
//        NSString* key = [NSString stringWithFormat:@"UPDATE_%@",x.url];
//        NSInteger lastU = [MVCKeyValue getIntforKey:key];
//        if (lastU != 0) {
//            NSDate* d = [NSDate dateWithTimeIntervalSince1970:lastU];
//            ////NSLog(@"last %@ %@",d,@([d timeIntervalSinceDate:[NSDate date]]));
//            if ([d timeIntervalSinceDate:[NSDate date]] > - 10) {
//                return NO;
//            }
//        }
        
        if (x.usettl) {
            NSUInteger ttl = [x.ttl integerValue];
            NSDate* d = [x.updateDate dateByAddingMinutes:ttl];
            if ([d timeIntervalSinceDate:[NSDate date]] > 0) {
                return NO;
            }
        }
        return YES;
    })
    .map(^id _Nonnull(RRFeedInfoListModel*  _Nonnull x) {
        return [x.url absoluteString];
    });
    
    [[RRFeedLoader sharedLoader] refresh:all endRefreshBlock:^{
//        [sender endRefreshing];
//        if (finished) {
//            finished(0);
//        }
    } finishBlock:^(NSUInteger all, NSUInteger error, NSUInteger article) {
        if (finished) {
            finished(article);
        }
    }];
}


- (UIViewController*)viewControllerAtIndexPath:(NSIndexPath*)path
{
    id model = [[self inputerCoreData] mvp_modelAtIndexPath:path];
    return [self loadArticle:model];
}

- (void)mvp_action_selectItemAtIndexPath:(NSIndexPath *)path
{
    UIViewController* c = (id)self.view;
    if (c.editing) {
        return;
    }
    
    id model = [[self inputerCoreData] mvp_modelAtIndexPath:path];
    id vc = nil;
    if ([model isKindOfClass:[RRFeedArticleModel class]]) {
        vc = [self loadArticle:model];
    }
    else if([model isKindOfClass:[EntityFeedArticle class]])
    {
//        RRFeedArticleModel* mm = [[RRFeedArticleModel alloc] initWithEntity:model];
//        mm.feedEntity = [(EntityFeedArticle*)model feed];
        vc = [self loadArticle:model];
    }
    if (!vc) return;
    if ([vc isKindOfClass:SFSafariViewController.class]) {
        [self.view mvp_presentViewController:vc animated:YES completion:nil];
        return;
    }
    UIViewController *view = (UIViewController *)self.view;
    UISplitViewController *split = view.splitViewController;
    if (split && !split.isCollapsed && view.navigationController) {
        RRExtraViewController *reader = [[RRExtraViewController alloc] initWithRootViewController:vc];
        reader.handleTrait = YES;
        split.viewControllers = @[view.navigationController, reader];
        return;
    }
    [self.view mvp_showViewController:vc];
}

- (UIViewController*)loadArticle:(id)model
{
    id feed = nil;
 
    if ([model isKindOfClass:[RRFeedArticleModel class]]) {
        feed = [model feedEntity];
//        RRFeedArticleModel* m = model;
    }
    else if([model isKindOfClass:[EntityFeedArticle class]])
    {
        feed = [model feed];
        EntityFeedInfo* i = feed;
        EntityFeedArticle* a = model;

        NSURL *url = i.usesafari ? [RRFeedArticleModel webURLForLink:a.link] : nil;
        if (url) {
            SFSafariViewControllerConfiguration* c = [[SFSafariViewControllerConfiguration alloc] init];
            c.entersReaderIfAvailable = i.usereadmode;
            RRSafariViewController* s = [[RRSafariViewController alloc] initWithURL:url configuration:c];
            [RRFeedAction readArticle:a.uuid];
//            [self.view mvp_presentViewController:s animated:YES completion:^{
//            }];
            return s;
        }
    }
    
    if (!feed) {
        feed = [NSNull null];
    }
    id web = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"model":model,@"feed":feed}];
    if([web conformsToProtocol:@protocol(RRProvideDataProtocol)])
    {
        id <RRProvideDataProtocol> webView = web;
        __weak typeof(self) weakSelf = self;
        [webView setLastArticle:^id _Nullable(id  _Nonnull current) {
            return [weakSelf last:current];
        }];
        [webView setLastFeed:^id _Nullable(id  _Nonnull current) {
            return [weakSelf lastFeed:current];
        }];
        [webView setNextFeed:^id _Nullable(id  _Nonnull current) {
            return [weakSelf nextFeed:current];
        }];
        [webView setNextArticle:^id _Nullable(id  _Nonnull current) {
            return [weakSelf next:current];
        }];
    }
//    [self.view mvp_pushViewController:web];
    return web;
}



- (id)lastFeed:(id)current
{
    id data = [self last:current];
    if ([data isKindOfClass:[RRFeedArticleModel class]]) {
        return [data feedEntity];
    }
    else if([data isKindOfClass:[EntityFeedArticle class]])
    {
        return [data feed];
    }
    return nil;
}

- (id)nextFeed:(id)current
{
    id data = [self next:current];
    if ([data isKindOfClass:[RRFeedArticleModel class]]) {
        return [data feedEntity];
    }
    else if([data isKindOfClass:[EntityFeedArticle class]])
    {
        return [data feed];
    }
    return nil;
}

- (NSUInteger)indexOfReaderArticle:(id)current inArticles:(NSArray *)articles
{
    NSUInteger index = [articles indexOfObject:current];
    if (index != NSNotFound || ![current isKindOfClass:RRFeedArticleModel.class]) return index;
    NSString *uuid = [(RRFeedArticleModel *)current uuid];
    if (!uuid.length) return NSNotFound;
    return [articles indexOfObjectPassingTest:^BOOL(id article, NSUInteger idx, BOOL *stop) {
        if (![article isKindOfClass:EntityFeedArticle.class] && ![article isKindOfClass:RRFeedArticleModel.class]) return NO;
        return [uuid isEqualToString:[article uuid]];
    }];
}

- (id)last:(id)current
{
//    NSArray* all = [self.inputerCoreData allModels];
//    NSArray* all = [self.hashTable allObjects];
    NSArray* all = self.hashTable;
    NSUInteger x = [self indexOfReaderArticle:current inArticles:all];
    //    ////NSLog(@"%@ %ld" ,current,x);
    if (x == 0 || x == NSNotFound) {
        return nil;
    }
    NSInteger lastidx = x-1;
    id last = [all objectAtIndex:lastidx];
    if ([last isKindOfClass:[RRFeedArticleModel class]] || [last isKindOfClass:[EntityFeedArticle class]]) {
        return last;
    }
    return nil;
}

- (id)next:(id)current
{
//    NSArray* all = [self.inputerCoreData allModels];
//    NSArray* all = [self.hashTable allObjects];
    NSArray* all = self.hashTable;
    NSUInteger x = [self indexOfReaderArticle:current inArticles:all];
    //    ////NSLog(@"%@ %ld" ,current,x);
    if (x == all.count - 1 || x == NSNotFound) {
        return nil;
    }
    NSInteger lastidx = x+1;
    if (lastidx > all.lenght -1) {
        return nil;
    }
    id last = [all objectAtIndex:lastidx];
    if ([last isKindOfClass:[RRFeedArticleModel class]] || [last isKindOfClass:[EntityFeedArticle class]]) {
        return last;
    }
    return nil;
}


- (void)changeFeedValue:(id)value forKey:(NSString*)key feed:(EntityFeedInfo*)feed void:(void (^)(NSError*e))finish
{
    __weak typeof(self) weakSelf = self;
    id target = nil;
    NSString* className = @"EntityFeedInfo";
    if (feed) {
        target = feed;
    }
    else if (self.infoModel.feed) {
        EntityFeedInfo* feed = self.infoModel.feed;
        target = feed;
    }
    else if(self.infoModel.thehub)
    {
        target = self.infoModel.thehub;
        className = @"EntityHub";
    }
    [[RPDataManager sharedManager] updateClass:className queryKey:@"uuid" queryValue:[target uuid] keysAndValues:@{key:value} modify:^id _Nonnull(id  _Nonnull key, id  _Nonnull value) {
        return value;
    } finish:^(__kindof NSManagedObject * _Nonnull obj, NSError * _Nonnull e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController* v = (id)weakSelf.view;
            if (e) {
                RRReaderShowFeedback((UIViewController *)v, NSLocalizedString(@"reader.couldnt-save-changes", nil));
            }
            else {
                RRReaderShowFeedback((UIViewController *)v, NSLocalizedString(@"reader.changes-saved", nil));
            }
            if (finish) {
                finish(e);
            }
        });
    }];
}

- (void)configHub:(id)sender
{
    EntityHub* hub = self.infoModel.thehub;
    __weak typeof(self) weakSelf = self;
    UIAlertController* a = UI_ActionSheet()
    .titled(NSLocalizedString(@"reader.settings", nil))
    .recommend(NSLocalizedString(@"reader.feed-settings", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf configFeeds:sender selected:^(EntityFeedInfo * en) {
            [weakSelf configFeed:en sender:sender];
        }];
    })
    .action(NSLocalizedString(@"reader.edit-title", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        UI_Alert()
        .titled(NSLocalizedString(@"reader.edit-title", nil))
        .recommend(NSLocalizedString(@"reader.ok-2", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            UITextField* t = alert.textFields[0];
            [weakSelf changeFeedValue:t.text forKey:@"title" feed:nil void:^(NSError *e) {
                if (!e) {
                    weakSelf.title = t.text;
                }
            }];
        })
        .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
            
        })
        .input(NSLocalizedString(@"reader.title", nil), ^(UITextField * _Nonnull field) {
            field.text = hub.title;
        })
        .show((id)self.view);
    })
    .action(NSLocalizedString(@"reader.change-icon", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [self changeIcon:nil];
    })
    .action(NSLocalizedString(@"reader.delete-category", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf deleteIt:sender];
    })
    .action(NSLocalizedString(@"reader.remove-feed", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf removeIt:sender];
    })
    .action(NSLocalizedString(@"reader.archive-data", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf zipFeed:nil hub:hub sender:sender];
    })
    .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
    });
    
    if ([UIDevice currentDevice].iPad()) {
        [[self view] showAsProver:a view:[(UIViewController*)[self view] view] item:sender arrow:UIPopoverArrowDirectionDown];
    }
    else {
        a.show((id)self.view);
    }
}

- (void)configit2:(id)sender
{
    id view = [MVPRouter viewForURL:@"rr://tableauto" withUserInfo:@{}];
    [self.view mvp_pushViewController:view];
}


// 废弃
- (void)configit:(id)sender
{
    if (self.infoModel.thehub) {
        [self configHub:sender];
        return;
    }
 
    EntityFeedInfo* feed = self.infoModel.feed;
    [self configFeed:feed sender:sender];
}

- (void)configFeeds:(id)sender selected:(void (^)(EntityFeedInfo*))selected
{
    EntityHub* hub = self.infoModel.thehub;
    UIAlertController* a = UI_ActionSheet()
    .titled(NSLocalizedString(@"reader.select-feeds", nil));
//     __weak typeof(self) weakSelf = self;
    [hub.infos enumerateObjectsUsingBlock:^(EntityFeedInfo * _Nonnull obj, BOOL * _Nonnull stop) {
        a.action(obj.title, ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
//            [weakSelf configFeed:obj sender:sender];
            if(selected){
                selected(obj);
            }
        });
    }];
    
    a.cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
        
    });
    
    if ([UIDevice currentDevice].iPad()) {
        [[self view] showAsProver:a view:[(UIViewController*)[self view] view] item:sender arrow:UIPopoverArrowDirectionDown];
    }
    else {
        a.show((id)self.view);
    }
}

- (void)zipFeed:(EntityFeedInfo*)feed hub:(EntityHub*)hub sender:(id)sender {
    __weak typeof(self) weakSelf = self;
    UIAlertController* a = UI_ActionSheet();
    a
    .titled([NSString stringWithFormat:NSLocalizedString(@"reader.archive", nil),feed?feed.title:hub.title])
    .descripted(NSLocalizedString(@"reader.starred-articles-will-be-kept", nil))
    .recommend(NSLocalizedString(@"reader.archive-articles-older-than-one-month", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
    
        [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
            NSDate* d = [NSDate dateWithTimeIntervalSinceNow:-3600*24*30];
            NSPredicate* p = nil;
            if(feed) {
                p =  [NSPredicate predicateWithFormat:@"date != nil and date < %@ and liked = false and (readlater = false OR readlater = nil) and feed = %@",d,feed];
            }
            if (hub) {
                p = [NSPredicate predicateWithFormat:@"date != nil and date < %@ and liked = false and (readlater = false OR readlater = nil) and feed in %@",d,hub.infos];
            }
          
            NSInteger count = [EntityFeedArticle MR_countOfEntitiesWithPredicate:p inContext:localContext];
            UI_Alert().
            titled(NSLocalizedString(@"reader.confirm-deletion", nil))
            .descripted([NSString stringWithFormat:NSLocalizedString(@"reader.articles-to-delete-continue", nil),@(count)])
            .action(NSLocalizedString(@"reader.confirm", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
                [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
                    [EntityFeedArticle MR_deleteAllMatchingPredicate:p inContext:localContext];
                } completion:^(BOOL contextDidSave, NSError * _Nullable error) {
                    if (contextDidSave) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.done", nil));
                            [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                            [(id)weakSelf.view mvp_popViewController:nil];
                        });
                    } else {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
                        });
                    }
                }];
            })
            .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
                
            })
            .show((id)weakSelf.view);
        }];
    })
    .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
        
    });
    
    if ([UIDevice currentDevice].iPad()) {
        [[self view] showAsProver:a view:[(UIViewController*)[self view] view] item:sender arrow:UIPopoverArrowDirectionDown];
    }
    else {
        a.show((id)self.view);
    }
}

- (void)configFeed:(EntityFeedInfo*)feed sender:(id)sender {
    BOOL usetll = feed.usettl;
    BOOL usesafari = feed.usesafari;
    BOOL usereadmode = feed.usereadmode;
    
    __weak typeof(self) weakSelf = self;
    UIAlertController* a = UI_ActionSheet()
    .titled([NSString stringWithFormat:NSLocalizedString(@"reader.settings-for", nil),feed.title])
    .recommend(NSLocalizedString(@"reader.edit-title", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        UI_Alert()
        .titled(NSLocalizedString(@"reader.edit-title", nil))
        .recommend(NSLocalizedString(@"reader.ok-2", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            UITextField* t = alert.textFields[0];
            [weakSelf changeFeedValue:t.text forKey:@"title" feed:feed void:^(NSError *e) {
                if (!e) {
                    if (!weakSelf.infoModel.thehub) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            weakSelf.title = t.text;
                        });
                    }
                }
            }];
        })
        .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
            
        })
        .input(NSLocalizedString(@"reader.title", nil), ^(UITextField * _Nonnull field) {
            field.text = feed.title;
        })
        .show((id)self.view);
    })
    .action(NSLocalizedString(@"reader.change-icon", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [self changeIcon:feed];
    })
    .action(NSLocalizedString(@"reader.copy-feed-url", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [[UIPasteboard generalPasteboard] setURL:feed.url];
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.copied", nil));
    })
    .action(usetll?NSLocalizedString(@"reader.refresh-only-after-cache-expires", nil):NSLocalizedString(@"reader.allow-refresh-before-cache-expires", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf changeFeedValue:@(!usetll) forKey:@"usettl" feed:feed void:^(NSError *e) {
        }];
    })
    .action(usesafari?NSLocalizedString(@"reader.turn-off-direct-opening", nil):NSLocalizedString(@"reader.turn-on-direct-opening", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf changeFeedValue:@(!usesafari) forKey:@"usesafari" feed:feed void:^(NSError *e) {
        }];
    });
    if (usesafari) {
        a.action(usereadmode ? NSLocalizedString(@"reader.turn-off-automatic-reader", nil) : NSLocalizedString(@"reader.turn-on-automatic-reader", nil), ^(UIAlertAction *action, UIAlertController *alert) {
            [weakSelf changeFeedValue:@(!usereadmode) forKey:@"usereadmode" feed:feed void:nil];
        });
    }
    a.action(NSLocalizedString(@"reader.delete-feed", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf deleteIt:sender];
    })
    .action(NSLocalizedString(@"reader.archive-data", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf zipFeed:feed hub:nil sender:sender];
    })
    .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
    });
    
    if ([UIDevice currentDevice].iPad()) {
        //        [[self view] showAsProver:a view:[(UIViewController*)self.view view] rect:r arrow:UIPopoverArrowDirectionUp];
        [[self view] showAsProver:a view:[(UIViewController*)[self view] view] item:sender arrow:UIPopoverArrowDirectionDown];
    }
    else {
        a.show((id)self.view);
    }
}

- (void)changeTypeByType:(NSInteger)type {
     switch (type) {
            case 1: {
                self.inputerCoreData.style.onlyUnread = NO;
                self.inputerCoreData.style.onlyReaded = NO;
                self.inputerCoreData.style.liked = NO;
                self.inputerCoreData.currentPage = self.pageState.page2;
                self.loadedAll = self.loadState.page2;
                break;
            }
            case 0:
            {
                self.inputerCoreData.style.onlyUnread = YES;
                self.inputerCoreData.style.onlyReaded = NO;
                self.inputerCoreData.style.liked = NO;
                self.inputerCoreData.currentPage = self.pageState.page1;
                self.loadedAll = self.loadState.page1;
                break;
            }
            case 2:
            {
                self.inputerCoreData.style.onlyUnread = NO;
                self.inputerCoreData.style.onlyReaded = YES;
                self.inputerCoreData.style.liked = NO;
                self.inputerCoreData.currentPage = self.pageState.page3;
                self.loadedAll = self.loadState.page3;
                break;
            }
            case 3:
            {
                self.inputerCoreData.style.onlyUnread = NO;
                self.inputerCoreData.style.onlyReaded = NO;
                self.inputerCoreData.style.liked = YES;
                self.inputerCoreData.currentPage = self.pageState.page4;
                self.loadedAll = self.loadState.page4;
                break;
            }
            default:
                break;
        }
        [self.inputerCoreData rebuildFetch];
        [self reloadHashData];
        [self.view mvp_reloadData];
}

- (void)loadMore {
    if(self.loadedAll || self.searchPending) return;
    if (self.styleModel.readStyle.articleSearchQuery.length) {
        [self reloadAccountArticleScopeAtPage:self.inputerCoreData.currentPage + 1];
        return;
    }
    NSLog(@"load more");
    [self addPage];
    [self.inputerCoreData rebuildFetch];
    [self reloadHashDataWithouClean];
    [self.view mvp_reloadData];
    
    self.loadedAll = self.inputerCoreData.mvp_count == self.inputerCoreData.countAll;
    LoadState s = self.loadState;
    switch (self.currentIdx) {
            case 0: {
                s.page1 = self.loadedAll;
                break;
            }
            case 1: {
                s.page2 = self.loadedAll;
                break;
            }
            case 2: {
                s.page3 = self.loadedAll;
                break;
            }
            case 3: {
                s.page4 = self.loadedAll;
                break;
            }
    }
    self.loadState = s;
}

- (void)addPage {
    PageState p = self.pageState;
    switch (self.currentIdx) {
            case 0: {
                p.page1++;
                self.inputerCoreData.currentPage = p.page1;
                break;
            }
            case 1: {
                p.page2++;
                self.inputerCoreData.currentPage = p.page2;
                break;
            }
            case 2: {
                p.page3++;
                self.inputerCoreData.currentPage = p.page3;
                break;
            }
            case 3: {
                p.page4++;
                self.inputerCoreData.currentPage = p.page4;
                break;
            }
        default:
            break;
    }
    self.pageState = p;
}

- (void)changeType:(UISegmentedControl*)sender
{
//    //NSLog(@"%@",sender);
    NSInteger i = sender.selectedSegmentIndex;
    self.currentIdx = sender.selectedSegmentIndex;
    [self changeTypeByType:self.currentIdx];
    if(self.inputerCoreData.hub) {
        NSPredicate* p = [NSPredicate predicateWithFormat:@"uuid = %@",[self.inputerCoreData.hub valueForKey:@"uuid"]];
        [[RPDataManager sharedManager] updateDatas:@"EntityHub" predicate:p modify:^(EntityHub*  _Nonnull obj) {
            obj.slider = i;
        } finish:^(NSArray * _Nonnull results, NSError * _Nonnull e) {
//             //NSLog(@"-- %@",e);
        }];
    } else if(self.inputerCoreData.feed) {
        NSPredicate* p = [NSPredicate predicateWithFormat:@"uuid = %@",[self.inputerCoreData.feed valueForKey:@"uuid"]];
       [[RPDataManager sharedManager] updateDatas:@"EntityFeedInfo" predicate:p modify:^(EntityFeedInfo*  _Nonnull obj) {
           obj.slider = i;
       } finish:^(NSArray * _Nonnull results, NSError * _Nonnull e) {
//           //NSLog(@"-- %@",e);
       }];
    }
}

- (void)maskAllReaded:(id)sender
{
    
}

- (void)maskAllReaded2
{
    NSPredicate *unread = [self unreadArticlesInCurrentScope];
    if (!unread) return;
    NSUInteger count = [self countUnreadArticles:unread];
    __weak typeof(self) weakSelf = self;
    if (self.styleModel.readStyle.usesUnifiedArticleList) {
        [(RRListView *)self.view presentAccountBulkReadConfirmationForCount:count confirm:^{
            [weakSelf markArticlesAsRead:unread];
        }];
        return;
    }
    if (!count) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.list.no-unread", nil));
        return;
    }
    UI_Alert()
    .titled([NSString localizedStringWithFormat:NSLocalizedString(@"reader.list.confirm-mark-all-read", nil), (unsigned long)count])
    .recommend(NSLocalizedString(@"reader.mark-all-as-read", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
        [weakSelf markArticlesAsRead:unread];
    })
    .cancel(NSLocalizedString(@"reader.cancel", nil), nil)
    .show((id)self.view);
}

- (NSPredicate *)unreadArticlesInCurrentScope
{
    NSPredicate *scope = [self.inputerCoreData scopePredicate];
    if (!scope) return nil;
    return [NSCompoundPredicate andPredicateWithSubpredicates:@[
        scope, [NSPredicate predicateWithFormat:@"readed == NO"]
    ]];
}

- (NSUInteger)countUnreadArticles:(NSPredicate *)predicate
{
    return [[[RPDataManager sharedManager] getCount:@"EntityFeedArticle" predicate:predicate key:nil value:nil sort:nil asc:YES] unsignedIntegerValue];
}

- (NSUInteger)accountUnreadArticleCount
{
    if (self.inputerCoreData.searchResultIDs) return self.inputerCoreData.searchUnreadCount;
    return [self countUnreadArticles:[self unreadArticlesInCurrentScope]];
}

- (NSString *)accountArticleCountText
{
    RRReadStyle *style = self.styleModel.readStyle;
    if (!style.onlyReaded && !style.readlater && !style.liked) {
        return [NSString stringWithFormat:NSLocalizedString(@"reader.list.unread-total", nil), (unsigned long)self.accountUnreadArticleCount];
    }
    NSString *count = [NSNumberFormatter localizedStringFromNumber:@(self.inputerCoreData.countAll) numberStyle:NSNumberFormatterDecimalStyle];
    NSString *format = style.readlater ? NSLocalizedString(@"reader.list.saved-count", nil)
        : (style.liked ? NSLocalizedString(@"reader.list.starred-count", nil) : NSLocalizedString(@"reader.list.read-count", nil));
    return [NSString stringWithFormat:format, count];
}

- (void)markArticlesAsRead:(NSPredicate *)predicate
{
    __weak typeof(self) weakself = self;
    BOOL accountScoped = self.styleModel.readStyle.usesUnifiedArticleList;
    BOOL returnsToCategories = accountScoped && [self.styleModel.key isEqualToString:@"account-all"];
    [RRFeedAction markArticlesReadMatchingPredicate:predicate completion:^(NSUInteger count, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (accountScoped) {
                if (e) [(RRListView *)weakself.view presentAccountBulkReadFailure];
                else {
                    [weakself.view mvp_reloadData];
                    NSString *summary = count ? [NSString stringWithFormat:NSLocalizedString(@"reader.articles-marked-as-read", nil), (unsigned long)count] : NSLocalizedString(@"reader.list.no-unread", nil);
                    UIViewController *list = (UIViewController *)weakself.view;
                    UINavigationController *navigation = list.navigationController;
                    if (returnsToCategories && navigation.topViewController == list && navigation.viewControllers.count > 1) {
                        [navigation popViewControllerAnimated:YES];
                        UIViewController *categories = navigation.topViewController;
                        id<UIViewControllerTransitionCoordinator> transition = navigation.transitionCoordinator;
                        BOOL registered = [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                            if (!context.isCancelled) RRReaderShowFeedback(categories, summary);
                        }];
                        if (!registered) RRReaderShowFeedback(categories, summary);
                    } else {
                        RRReaderShowFeedback(list, summary);
                    }
                }
                return;
            }
            if (e) RRReaderShowFeedback((UIViewController *)weakself.view, NSLocalizedString(@"reader.couldnt-mark-as-read", nil));
            else if (count) {
                RRReaderShowFeedback((UIViewController *)weakself.view, [NSString stringWithFormat:NSLocalizedString(@"reader.articles-marked-as-read", nil), (unsigned long)count]);
                [weakself.view mvp_reloadData];
            }
            else RRReaderShowFeedback((UIViewController *)weakself.view, NSLocalizedString(@"reader.list.no-unread", nil));
        });
    }];
    

}

- (void)markAsReaded:(NSIndexPath*)path
{
    EntityFeedArticle* model = (id)[self.inputerCoreData mvp_modelAtIndexPath:path];
    [RRFeedAction readArticle:model.uuid onlyMark:YES];
//    [MagicalRecord saveWithBlock:^(NSManagedObjectContext * _Nonnull localContext) {
//        EntityFeedArticle* a = [model MR_inContext:localContext];
//        a.readed = YES;
//    } completion:^(BOOL contextDidSave, NSError * _Nullable error) {
////        //NSLog(@"save %@")
//    }];
}

- (void)markAsReadLater:(NSIndexPath*)path
{
    EntityFeedArticle* model = (id)[self.inputerCoreData mvp_modelAtIndexPath:path];
    NSString *uuid = model.uuid;
    if (!uuid.length) return;
    BOOL save = !model.readlater;
    [RRFeedAction readLaterArticle:save withUUID:uuid block:^(NSError *error) {
        if (!error) [RRFeedAction readArticle:uuid onlyMark:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *message = error ? NSLocalizedString(@"reader.couldnt-update-read-later", nil) : (save ? NSLocalizedString(@"reader.saved-to-read-later", nil) : NSLocalizedString(@"reader.removed-from-read-later", nil));
            RRReaderShowFeedback((UIViewController *)self.view, message);
        });
    }];
}

- (void)markAsFavourite:(NSIndexPath*)path
{
    EntityFeedArticle* model = (id)[self.inputerCoreData mvp_modelAtIndexPath:path];
    if (!model.uuid.length) return;
    BOOL save = !model.liked;
    [(RRListView *)self.view preserveScrollForArticleMutation];
    [RRFeedAction likeArticle:save withUUID:model.uuid block:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [(RRListView *)self.view finishPreservingScrollForArticleMutation];
            NSString *message = error ? NSLocalizedString(@"reader.couldnt-update-the-star", nil) : (save ? NSLocalizedString(@"reader.starred", nil) : NSLocalizedString(@"reader.unstarred", nil));
            RRReaderShowFeedback((UIViewController *)self.view, message);
        });
    }];
}

- (void)changeIcon:(EntityFeedInfo*)feed
{
    __weak typeof(self) weakself = self;
     UIViewController* v = (UIViewController* )self.view;
    id changeCallback = ^ (NSString* name ){
//        //NSLog(@"%@",name);
        [weakself changeFeedValue:name forKey:@"icon" feed:feed void:^(NSError *e) {
            if (!e) {
                [[weakself view] mvp_reloadData];
                [v dismissOrPopViewController];
            }
        }];
    };
    UIViewController* view = [MVPRouter viewForURL:@"rr://selecticon" withUserInfo:@{
        @"callback" : changeCallback
    }];
   
    [v presentOrPushViewController:view];
}

@end
