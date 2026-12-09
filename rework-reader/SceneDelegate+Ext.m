//
//  SceneDelegate+Ext.m
//  rework-reader
//
//  Created by 张超 on 2020/3/19.
//  Copyright © 2020 orzer. All rights reserved.
//

#import "SceneDelegate+Ext.h"
#import "../Functions/Custom/RRReadingBehavior.h"
#import "RRReadStyle.h"
#import "ClassyKitLoader.h"
#import "RRExtraViewController.h"
@import mvc_base;
@import ui_base;
@import MagicalRecord;
#import "RRFeedAction.h"
#import "RPDataManager.h"
@import oc_string;
#import "RRFeedInfoListModel.h"
#import "RRFeedLoader.h"
@import DateTools;
@import UserNotifications;
#import "RRFeedInfoListOtherModel.h"
@import SDWebImage;
@import SVProgressHUD;
#import "RRWebStyleModel.h"
#import "RRImageRender.h"
#import "RRReadMode.h"
#import "RRSplitViewController.h"
#import "AppleAPIHelper.h"
#import "RRDataBackuper.h"
#import "../Scenes/Account Scene/RRAccountsViewController.h"
#import "../Scenes/Account Scene/RRAddAccountViewController.h"
#if DEBUG
#import "RRFeedArticleModel.h"
#endif

@implementation SceneDelegate (Ext)

- (void)loadPage
{
    RRAccountsViewController *vc = [[RRAccountsViewController alloc] init];
    RRExtraViewController* nv = [[RRExtraViewController alloc] initWithRootViewController:vc];
    nv.handleTrait = NO;

#if DEBUG
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--preview-add-account"] && ![UIDevice currentDevice].iPad()) {
        [nv pushViewController:[[RRAddAccountViewController alloc] init] animated:NO];
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--preview-freshrss-login"] && ![UIDevice currentDevice].iPad()) {
        [nv pushViewController:[[RRAccountLoginViewController alloc] initWithProvider:@"freshrss"] animated:NO];
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--preview-feedbin-login"] && ![UIDevice currentDevice].iPad()) {
        [nv pushViewController:[[RRAccountLoginViewController alloc] initWithProvider:@"feedbin"] animated:NO];
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--preview-account-detail"] && ![UIDevice currentDevice].iPad()) {
        UIViewController *account = [RRAccountsViewController previewFirstAccount];
        if (account) [nv pushViewController:account animated:NO];
    }
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    BOOL previewSummary = [arguments containsObject:@"--preview-reader-summary"];
    BOOL previewEmpty = [arguments containsObject:@"--preview-reader-empty"];
    if (([arguments containsObject:@"--preview-reader-article"] || previewSummary || previewEmpty) && ![UIDevice currentDevice].iPad()) {
        RRFeedArticleModel *article = [[RRFeedArticleModel alloc] init];
        article.uuid = @"debug-reader-preview";
        article.title = NSLocalizedString(@"reader.a-quieter-space-for-the-articles-you-save", nil);
        article.link = @"https://example.com/reader-preview";
        article.date = [NSDate date];
        article.lastread = [NSDate date];
        article.readed = YES;
        article.content = NSLocalizedString(@"reader.preview.article-html", nil);
        if (previewSummary) {
            article.uuid = @"debug-reader-summary";
            article.title = NSLocalizedString(@"reader.sample-article-with-a-summary", nil);
            article.link = @"http://127.0.0.1:49287/article.html";
            article.content = @"<p>&nbsp;<br></p>";
            article.summary = NSLocalizedString(@"reader.preview.summary-html", nil);
        } else if (previewEmpty) {
            article.uuid = @"debug-reader-empty";
            article.title = NSLocalizedString(@"reader.sample-article-without-content", nil);
            article.link = @"https:///unavailable";
            article.content = @"<p><br></p>";
        }
        MWFeedInfo *feed = [[MWFeedInfo alloc] init];
        feed.title = NSLocalizedString(@"reader.reader-sample-feed", nil);
        UIViewController *reader = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"model": article, @"feed": feed}];
        if (reader) [nv pushViewController:reader animated:NO];
    }
#endif
    
    if([UIDevice currentDevice].iPad())
    {
        RRSplitViewController* split = [[RRSplitViewController alloc] init];
        split.viewControllers = @[nv, [RRSplitViewController readerPlaceholder]];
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
}


- (void)pwOpenStartupUnreadIfNeeded:(BOOL)allowAutomatic
{
    // Once per process, not every scene activation or restoration.
    static BOOL evaluated = NO;
    if (evaluated) return;
    evaluated = YES;
    if (!allowAutomatic || ![NSUserDefaults.standardUserDefaults boolForKey:@"kEnterUnread"]) return;
    NSUInteger unread = RRReadingBehaviorUnreadCount();
    if (!unread || unread == NSNotFound) return;
    UIViewController *root = self.window.rootViewController;
    UINavigationController *navigation = [root isKindOfClass:UISplitViewController.class] ? (id)((UISplitViewController *)root).viewControllers.firstObject : (id)root;
    if (![navigation isKindOfClass:UINavigationController.class] || navigation.viewControllers.count != 1) return;
    RRFeedInfoListOtherModel *model = GetRRFeedInfoListOtherModel(NSLocalizedString(@"reader.unread-articles", nil), @"", @"", @"startup-unread");
    RRReadStyle *style = [RRReadStyle new];
    style.title = model.title;
    style.onlyUnread = YES;
    style.allAccountsUnread = YES;
    model.readStyle = style;
    model.canRefresh = YES;
    model.canEdit = NO;
    UIViewController *list = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model": model}];
    if (list) [navigation pushViewController:list animated:NO];
}

- (UIViewController *)splitViewController:(UISplitViewController *)splitViewController separateSecondaryViewControllerFromPrimaryViewController:(UIViewController *)primaryViewController
{
//    UIViewController* v = [[UIViewController alloc] init];
//    [[v view] setBackgroundColor:[UIColor grayColor]];
//    return v;
//
    if ([primaryViewController isKindOfClass:[RRExtraViewController class]]) {
        RRExtraViewController* r = (RRExtraViewController*)primaryViewController;
        id vc = [r topViewController];
        while ([vc isKindOfClass:[UINavigationController class]]) {
//            r = vc;
            vc = [vc topViewController];
        }
        if ([vc isKindOfClass:NSClassFromString(@"RRWebView")]) {
            id pop = [r popViewControllerAnimated:NO];
            if ([pop isKindOfClass:[UINavigationController class]]) {
                return pop;
            }
            id v = [self initialVCWith:pop];
            return v;
        }
        else if([vc isKindOfClass:NSClassFromString(@"SFSafariViewController")])
        {
            return vc;
        }
    }
    return [RRSplitViewController readerPlaceholder];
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



- (id)initialVCWith:(id)vc
{
    RRExtraViewController* nv2 = [[RRExtraViewController alloc] initWithRootViewController:vc];
    nv2.handleTrait = YES;
    return nv2;
}



@end
