//
//  AppDelegate+Ext.m
//  rework-reader
//
//  Created by 张超 on 2019/3/30.
//  Copyright © 2019 orzer. All rights reserved.
//


#import "../Functions/Custom/RRReaderTheme.h"
#import "AppDelegate+Ext.h"
#import "../Functions/Custom/RRInternalDiagnostics.h"
#import "RRDataBackuper.h"
#import "../Functions/CoreData/RRAccountStore.h"
#import "../Functions/Custom/RRReadingBehavior.h"
#import "../Functions/CoreData/RRPersistentStore.h"
@import ui_base;
@implementation AppDelegate (Ext)

- (void)loadCas
{
    [ClassyKitLoader cleanStyleFiles]; // 删除本地cas文件
    [ClassyKitLoader copyStyleFile]; // 拷贝cas文件
    BOOL autoCheck = [[NSUserDefaults standardUserDefaults] boolForKey:@"kAutoTheme"];
    BOOL userSystemDarkMode = [[NSUserDefaults standardUserDefaults] boolForKey:@"kAutoThemeDarkMode"];
    if(@available(iOS 13.0, *)) {
        
    } else {
        userSystemDarkMode = false;
    }
    if (!autoCheck) {
        if(userSystemDarkMode) {
            [self iOS13SystemDark];
        }
        [self notiReloadCas:UIApplication.sharedApplication.windows];
    } else if(userSystemDarkMode) {
        [self iOS13SystemDark];
        [self notiReloadCas:UIApplication.sharedApplication.windows];
    } else {
        [self checkThemeWithScreenLight];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateStyle) name:@"RRCasNeedReload" object:nil];
}

- (void)checkThemeWithScreenLight
{
    CGFloat value = [UIScreen mainScreen].brightness;
    if (value < 0.3) {
        [self switchTheme:RRReadModeDark];
    }
    else {
        [self switchTheme:RRReadModeLight];
    }
}

- (void)switchTheme:(RRReadMode)mode
{
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:@"kRRReadMode"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self notiReloadCas:UIApplication.sharedApplication.windows];
    [self notiReloadCas:UIApplication.sharedApplication.windows];
    [self.window.rootViewController setNeedsStatusBarAppearanceUpdate];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"RRWebNeedReload" object:nil];
    
}

- (BOOL)iOS13SystemDark
{
    RRReadMode mode = [[NSUserDefaults standardUserDefaults] integerForKey:@"kRRReadMode"];
    BOOL same = YES;
     
     if (@available(iOS 12.0, *)) {
         if (self.window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
             same = mode == RRReadModeDark;
             mode = RRReadModeDark;
             [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:@"kRRReadMode"];
             [[NSUserDefaults standardUserDefaults] synchronize];
         } else if(self.window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight) {
             same = mode == RRReadModeLight;
             mode = RRReadModeLight;
             [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:@"kRRReadMode"];
             [[NSUserDefaults standardUserDefaults] synchronize];
         }
     } else {
         // Fallback on earlier versions
     }
    return same;
}

- (void)notiReloadCas:(id)windows
{
    RRReadMode mode = [[NSUserDefaults standardUserDefaults] integerForKey:@"kRRReadMode"];

    RRReadLightSubMode subMode = [[NSUserDefaults standardUserDefaults] integerForKey:@"kRRReadModeLight"];
    RRReadDarkSubMode darkMode = [[NSUserDefaults standardUserDefaults] integerForKey:@"kRRReadModeDark"];
    
    switch (mode) {
        case RRReadModeDark:
        {
            switch (darkMode) {
                case RRReadDarkSubModeDefalut:
                {
                    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:@"style_dark" windows:windows];
                    break;
                }
                case RRReadDarkSubModeGray:
                {
                    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:@"style_dark_1" windows:windows];
                    break;
                }
                default:
                    break;
            }
            
            break;
        }
        case RRReadModeLight:
        {
            switch (subMode) {
                case RRReadLightSubModeDefalut:
                {
                    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:@"style" windows:windows];
                    break;
                }
                case RRReadLightSubModeMice:
                {
                    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:@"style_1" windows:windows];
                    break;
                }
                case RRReadLightSubModeSafariMice:
                {
                    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:@"style_2" windows:windows];
                    break;
                }
                default:
                    break;
            }
            break;
        }
        default:
            break;
    }
    
    NSDictionary* style = [[NSUserDefaults standardUserDefaults] valueForKey:@"style"];
    
    NSDictionary* d = @{
                        NSFontAttributeName:RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular),
                        NSForegroundColorAttributeName:UIColor.hex(style[@"$main-text-color"])
                        };
    
    NSAttributedString *attributedString = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"reader.search", nil) attributes:d];
    [[UITextField appearanceWhenContainedInInstancesOfClasses:@[[UISearchBar class]]] setAttributedPlaceholder:attributedString];
    UITextField* t = [UITextField appearanceWhenContainedInInstancesOfClasses:@[[UISearchBar class]]];
    [t setDefaultTextAttributes:d];
}

- (void)updateStyle
{
    [ClassyKitLoader needReload];
    [self notiReloadCas:UIApplication.sharedApplication.windows];
}



- (void)preload
{
//    [DDLog addLogger:[DDTTYLogger sharedInstance]]; // TTY = Xcode 控制台
    //    [DDLog addLogger:[DDOSLogger sharedInstance] withLevel:DDLogLevelWarning]; // ASL = Apple System Logs 苹果系统日志
    //    DDFileLogger *fileLogger = [[DDFileLogger alloc] init]; // 本地文件日志
    //    fileLogger.rollingFrequency = 60 * 60 * 24; // 每24小时创建一个新文件
    //    fileLogger.logFileManager.maximumNumberOfLogFiles = 7; // 最多允许创建7个文件
    //    [DDLog addLogger:fileLogger];
    
    [[RRImageRender sharedRender] preloadFilters];
    
    [SDWebImageDownloader sharedDownloader].maxConcurrentDownloads = 50;
    [SDWebImageDownloader sharedDownloader].downloadTimeout = 5;
    
    if (!RRReaderUITestMode()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[[RRDataBackuper alloc] init] ensureFileDownloaded];
        });
    }
//    //NSLog(@"%@",@(x));
}

- (void)loadFonts
{
    [RRWebStyleModel setupDefalut];
}

- (void)loadExtra
{
    self.window.backgroundColor = [UIColor whiteColor];
    [[UIApplication sharedApplication] setHUDStyle];
    [SVProgressHUD setHapticsEnabled:YES];
    //    ////NSLog(@"%@",[UIApplication sharedApplication].bundleID());
    
    
//    [[[SDWebImageManager sharedManager] imageCache] setMaxMemoryCountLimit:50];
//    [[[SDWebImageManager sharedManager] imageCache] setMaxMemoryCost:1024*1024*30];
    
//    [[SDWebImageManager sharedManager] imageDownloader];
}

- (void)loadRouter
{
    [MVPRouter registView:NSClassFromString(@"RRFeedListView") forURL:@"rr://feedlist"];
    [MVPRouter registView:NSClassFromString(@"RRSettingView") forURL:@"rr://setting"];
    [MVPRouter registView:NSClassFromString(@"RRWebView") forURL:@"rr://web"];
    [MVPRouter registView:NSClassFromString(@"RRFeedConfigView") forURL:@"rr://feed"];
    [MVPRouter registView:NSClassFromString(@"RRAddFeedView") forURL:@"rr://addfeed"];
    [MVPRouter registView:NSClassFromString(@"RRListView") forURL:@"rr://list"];
    [MVPRouter registView:NSClassFromString(@"RRPopoverSettingView") forURL:@"rr://websetting"];
    [MVPRouter registView:NSClassFromString(@"IconSelectView") forURL:@"rr://selecticon"];
    [MVPRouter registView:NSClassFromString(@"TableAutoView") forURL:@"rr://tableauto"];
}


- (void)loadPage
{
    id vc = [MVPRouter viewForURL:@"rr://feedlist" withUserInfo:nil];
    RRExtraViewController* nv = [[RRExtraViewController alloc] initWithRootViewController:vc];
    nv.handleTrait = NO;
    
    BOOL openUnreadAlways = [[NSUserDefaults standardUserDefaults] boolForKey:@"kEnterUnread"];
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"openUnread"] || openUnreadAlways) {
        
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"openUnread"];
        [[NSUserDefaults standardUserDefaults] synchronize];
    
        //        id v2 = []
        
        RRFeedInfoListOtherModel* mUnread = GetRRFeedInfoListOtherModel(NSLocalizedString(@"reader.unread-feeds", nil),@"favicon",NSLocalizedString(@"reader.unread-articles-from-the-last-three-days", nil),@"unread");
        mUnread.canRefresh = YES;
        mUnread.canEdit = NO;
        mUnread.readStyle = ({
            RRReadStyle* s = [[RRReadStyle alloc] init];
            s.onlyUnread = YES;
            s.daylimit = 3;
            s.liked = NO;
            s;
        });
        
        id v2 = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model":mUnread}];
        [nv pushViewController:v2 animated:NO];
    }

    if([UIDevice currentDevice].iPad())
    {
        RRFeedInfoListOtherModel* mUnread = GetRRFeedInfoListOtherModel(NSLocalizedString(@"reader.unread-feeds", nil),@"favicon",NSLocalizedString(@"reader.unread-articles-from-the-last-three-days", nil),@"unread");
        mUnread.canRefresh = YES;
        mUnread.canEdit = NO;
        mUnread.readStyle = ({
            RRReadStyle* s = [[RRReadStyle alloc] init];
            s.onlyUnread = YES;
            s.daylimit = 3;
            s.liked = NO;
            s;
        });
        
        id nv2 = [self initialVC];
        RRSplitViewController* split = [[RRSplitViewController alloc] init];
        [split setViewControllers:@[nv,nv2]];
        split.delegate = self;
        split.preferredDisplayMode = UISplitViewControllerDisplayModeAllVisible;
        split.presentsWithGesture = YES;
        //设置左侧主视图Master Controller的显示模式，现在是一直显示。如果设置为横屏显示竖屏不显示，还可以再设置一下相关的手势属性，如presentsWithGesture
        //        split.maximumPrimaryColumnWidth = 128.0f;
        //调整左侧主视图Master Controller的最大显示宽度
        self.window.rootViewController = split;
    }
    else {
        self.window.rootViewController = nv;
    }
    
    [self.window makeKeyAndVisible];
}


- (id)initialVC
{
    NSInteger homepagetype = [[NSUserDefaults standardUserDefaults] integerForKey:@"kDefaultHomePage"];
    id v2 = nil;
    if (homepagetype == 2) {
        NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"kDefaultHomePagePath"];
        NSURL *url = [NSURL URLWithString:path ?: @""];
        if (url.host.length && [@[@"http", @"https"] containsObject:url.scheme.lowercaseString ?: @""]) {
            v2 = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":path,@"isSub":@(NO)}];
        }
    }
    if (!v2) {
        // Default and legacy default modes use the existing local placeholder.
        v2 = [[UIViewController alloc] initWithNibName:@"PlaceholderViewController" bundle:NSBundle.mainBundle];
    }
    RRExtraViewController* nv2 = [[RRExtraViewController alloc] initWithRootViewController:v2];
    nv2.handleTrait = YES;
    return nv2;
}

- (id)initialVCWith:(id)vc
{
    RRExtraViewController* nv2 = [[RRExtraViewController alloc] initWithRootViewController:vc];
    nv2.handleTrait = YES;
    return nv2;
}


- (void)refreshAccountsInBackground:(void (^)(NSUInteger newArticles, BOOL failed))completion
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshAccountsInBackground:completion]; });
        return;
    }
    PWDiagnosticsRecord(@"sync", @"start", @{});
    if (UIApplication.sharedApplication.backgroundRefreshStatus != UIBackgroundRefreshStatusAvailable) {
        PWDiagnosticsRecord(@"sync", @"skipped_system_disabled", @{});
        completion(0, NO);
        return;
    }
    NSError *accountError = nil;
    NSArray<NSDictionary<NSString *, NSString *> *> *accounts = [RRAccountStore automaticRefreshAccountsInBackground:YES error:&accountError];
    if (accountError) {
        PWDiagnosticsRecord(@"sync", @"account_list_failed", @{ @"error_code": @(accountError.code) });
        completion(0, YES);
        return;
    }

    PWDiagnosticsRecord(@"sync", @"eligible_accounts", @{ @"accounts": @(accounts.count) });
    RRFeedLoader *loader = RRFeedLoader.sharedLoader;
    RPDataManager *data = RPDataManager.sharedManager;
    dispatch_group_t refreshes = dispatch_group_create();
    __block NSUInteger count = 0;
    __block NSUInteger failedAccounts = 0, succeededAccounts = 0;
    for (NSDictionary<NSString *, NSString *> *account in accounts) {
        NSString *accountID = account[@"id"];
        NSString *kind = account[@"kind"];
        BOOL local = [kind isEqualToString:@"local"];
        NSPredicate *scope = [NSPredicate predicateWithFormat:@"feed.account.uuid == %@", accountID];
        NSUInteger before = [kind isEqualToString:@"feedbin"] ? [[data getCount:@"EntityFeedArticle" predicate:scope key:nil value:nil sort:nil asc:YES] unsignedIntegerValue] : 0;
        dispatch_group_enter(refreshes);
        NSDate *started = NSDate.date;
        [loader refreshAccountID:accountID backgroundOwner:self.pwBackgroundRefreshOwner resultCompletion:^(NSNumber *savedArticles, NSError *error) {
            NSUInteger added = savedArticles.unsignedIntegerValue;
            if (!savedArticles && [kind isEqualToString:@"feedbin"]) {
                NSUInteger after = [[data getCount:@"EntityFeedArticle" predicate:scope key:nil value:nil sort:nil asc:YES] unsignedIntegerValue];
                if (after > before) added = after - before;
            }
            NSString *event = local ? @"local_complete" : ([kind isEqualToString:@"freshrss"] ? @"freshrss_complete" : @"feedbin_complete");
            PWDiagnosticsRecord(@"sync", event, @{
                @"failed": @(error != nil), @"error_code": @(error.code), @"elapsed_ms": @((NSInteger)(-[started timeIntervalSinceNow] * 1000)),
                @"new_articles": @(added), @"exact_count": @(savedArticles != nil)
            });
            count += added;
            if (error) failedAccounts++;
            else succeededAccounts++;
            dispatch_group_leave(refreshes);
        }];
    }
    dispatch_group_notify(refreshes, dispatch_get_main_queue(), ^{
        BOOL failed = RRReadingBehaviorBackgroundFailed(succeededAccounts, failedAccounts);
        NSString *event = failed ? @"end_failed" : (failedAccounts ? @"end_partial" : @"end_ok");
        PWDiagnosticsRecord(@"sync", event, @{ @"new_articles": @(count), @"failed_accounts": @(failedAccounts), @"succeeded_accounts": @(succeededAccounts) });
        completion(count, failed);
    });
}

//split


- (UIViewController *)splitViewController:(UISplitViewController *)splitViewController separateSecondaryViewControllerFromPrimaryViewController:(UIViewController *)primaryViewController
{
    if ([primaryViewController isKindOfClass:[RRExtraViewController class]]) {
        RRExtraViewController* r = (RRExtraViewController*)primaryViewController;
        id vc = [r topViewController];
        if ([vc isKindOfClass:NSClassFromString(@"RRWebView")]) {
            id pop = [r popViewControllerAnimated:NO];
            id v = [self initialVCWith:pop];
            return v;
        }
        else if([vc isKindOfClass:NSClassFromString(@"SFSafariViewController")])
        {
            return vc;
        }
    }
    id nv2 = [self initialVC];
    return nv2;
}

- (BOOL)splitViewController:(UISplitViewController *)splitViewController collapseSecondaryViewController:(UIViewController *)secondaryViewController ontoPrimaryViewController:(UIViewController *)primaryViewController NS_AVAILABLE_IOS(8_0);
{
    return NO;
}

- (nullable UIViewController *)primaryViewControllerForCollapsingSplitViewController:(UISplitViewController *)splitViewController NS_AVAILABLE_IOS(8_0);
{
    NSArray* vcs = [splitViewController viewControllers];
    if(vcs.count < 2)
    {
        return nil;
    }
    RRExtraViewController* ext1 = [vcs firstObject];
    id ext2 = [vcs lastObject];
    if([ext2 isKindOfClass:NSClassFromString(@"SFSafariViewController")])
    {
        [[ext1 navigationBar] setPrefersLargeTitles:NO];
        return nil;
    }
    return ext1;
}

- (NSURL *)applicationDocumentsDirectory {
    return [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                   inDomains:NSUserDomainMask] lastObject];
}


- (void)system {
    

}

@end
