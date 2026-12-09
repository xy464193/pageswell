#import "../Functions/Custom/RRReaderTheme.h"
#import "SceneDelegate.h"
#import "SceneDelegate+Ext.h"
#import "AppDelegate.h"
#import "../Functions/Custom/RRInternalDiagnostics.h"
#import "ClassyKitLoader.h"
@import mvc_base;
@import ui_base;
@import MagicalRecord;
#import "RRFeedAction.h"
#import "RPDataManager.h"
@import oc_string;
#import "RRFeedInfoListModel.h"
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
#import "RRAccountsViewController.h"
#import "RRReaderPresentation.h"
#import "../Scenes/Web Scene/RRWebHandler.h"
@import ReactiveObjC;

@interface SceneDelegate ()

@end

@implementation SceneDelegate


- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions  API_AVAILABLE(ios(13.0)){
    // Use this method to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
    // If using a storyboard, the `window` property will automatically be initialized and attached to the scene.
    // This delegate does not imply the connecting scene or session are new (see `application:configurationForConnectingSceneSession` instead).
//    NSLog(@"%s",__func__);
    AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
    if (delegate.storageStartupMessage) {
        UIViewController *controller = [UIViewController new];
        controller.view.backgroundColor = UIColor.systemBackgroundColor;
        UILabel *message = [UILabel new];
        message.translatesAutoresizingMaskIntoConstraints = NO;
        message.numberOfLines = 0;
        message.textAlignment = NSTextAlignmentCenter;
        message.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        message.adjustsFontForContentSizeCategory = YES;
        message.textColor = UIColor.labelColor;
        message.text = delegate.storageStartupMessage;
        [controller.view addSubview:message];
        [NSLayoutConstraint activateConstraints:@[
            [message.leadingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.leadingAnchor constant:24],
            [message.trailingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.trailingAnchor constant:-24],
            [message.centerYAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.centerYAnchor]
        ]];
        self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
        self.window.rootViewController = controller;
        [self.window makeKeyAndVisible];
        return;
    }
    [self loadCas];
    
    [self loadPage];
    [self pwOpenStartupUnreadIfNeeded:connectionOptions.URLContexts.count == 0 && connectionOptions.userActivities.count == 0 && !connectionOptions.notificationResponse && !connectionOptions.shortcutItem];
    [self.window makeKeyAndVisible];
    [(UIWindowScene *)scene registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
                                         withTarget:self action:@selector(systemAppearanceChanged)];
    [self systemAppearanceChanged];
    for (UIOpenURLContext *context in connectionOptions.URLContexts) {
        if (context.URL.isFileURL) [self handleURL:context.URL];
    }
}


- (void)sceneDidDisconnect:(UIScene *)scene  API_AVAILABLE(ios(13.0)){
    if (((AppDelegate *)UIApplication.sharedApplication.delegate).storageStartupMessage) return;
    RRReaderOfflineDidResignActive(scene);
    // Called as the scene is being released by the system.
    // This occurs shortly after the scene enters the background, or when its session is discarded.
    // Release any resources associated with this scene that can be re-created the next time the scene connects.
    // The scene may re-connect later, as its session was not neccessarily discarded (see `application:didDiscardSceneSessions` instead).
}


- (void)sceneDidBecomeActive:(UIScene *)scene  API_AVAILABLE(ios(13.0)){
    AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
    if (delegate.storageStartupMessage) return;
    if (delegate.coldRestoreFeedback.length) {
        RRReaderShowGlobalFeedback(delegate.coldRestoreFeedback);
        delegate.coldRestoreFeedback = nil;
    }
    PWDiagnosticsRecord(@"app", @"scene_active", @{});
    [self systemAppearanceChanged];
    RRReaderOfflineDidBecomeActive(scene);
    [delegate refreshAccountsOnEnteringForeground];
}


- (void)sceneWillResignActive:(UIScene *)scene  API_AVAILABLE(ios(13.0)){
    if (((AppDelegate *)UIApplication.sharedApplication.delegate).storageStartupMessage) return;
    // Called when the scene will move from an active state to an inactive state.
    // This may occur due to temporary interruptions (ex. an incoming phone call).
    [[SDWebImageManager sharedManager].imageCache clearMemory];
    RRReaderOfflineDidResignActive(scene);
}


- (void)sceneDidEnterBackground:(UIScene *)scene  API_AVAILABLE(ios(13.0)){
    AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
    [delegate prepareForBackground];
}


- (BOOL)syncSystemAppearance
{
    UIUserInterfaceStyle appearance = self.window.windowScene.traitCollection.userInterfaceStyle;
    if (appearance == UIUserInterfaceStyleUnspecified) appearance = self.window.traitCollection.userInterfaceStyle;
    if (appearance == UIUserInterfaceStyleUnspecified) return NO;
    RRReadMode mode = appearance == UIUserInterfaceStyleDark ? RRReadModeDark : RRReadModeLight;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults integerForKey:@"kRRReadMode"] == mode) return NO;
    [defaults setInteger:mode forKey:@"kRRReadMode"];
    return YES;
}

- (void)systemAppearanceChanged
{
    if (![self syncSystemAppearance]) return;
    [self updateStyle];
    [self.window.rootViewController setNeedsStatusBarAppearanceUpdate];
    [NSNotificationCenter.defaultCenter postNotificationName:@"RRWebNeedReload" object:nil];
}

- (void)notiReloadCas:(id)windows
{
    RRReadMode mode = [NSUserDefaults.standardUserDefaults integerForKey:@"kRRReadMode"];
    NSString *variables = mode == RRReadModeDark ? @"style_dark" : @"style";
    [ClassyKitLoader loadWithStyle:@"rrstyle" variables:variables windows:windows];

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
    [self notiReloadCas:@[self.window]];
}


- (void)loadCas
{
    [ClassyKitLoader cleanStyleFiles]; // 删除本地cas文件
    [ClassyKitLoader copyStyleFile]; // 拷贝cas文件
    [self syncSystemAppearance];
    [self notiReloadCas:UIApplication.sharedApplication.windows];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateStyle) name:@"RRCasNeedReload" object:nil];
}

- (void)windowScene:(UIWindowScene *)windowScene performActionForShortcutItem:(UIApplicationShortcutItem *)shortcutItem completionHandler:(void (^)(BOOL))completionHandler
API_AVAILABLE(ios(13.0)){
    if (((AppDelegate *)UIApplication.sharedApplication.delegate).storageStartupMessage) { if (completionHandler) completionHandler(NO); return; }
    NSLog(@"__))))0000");
    if([shortcutItem.type isEqualToString:@"search"])
    {
        NSString* urlStr = (NSString*)shortcutItem.userInfo[@"scheme"];
        if (urlStr) {
            [self handleScheme:[NSURL URLWithString:urlStr]];
        }
    }
}


- (void)handleScheme:(NSURL*)url
{
    __block NSString* keyword = nil;
    if ([[url host] isEqualToString:@"search"]) {
        NSURLComponents *components = [[NSURLComponents alloc] initWithString:url.absoluteString];
        [components.queryItems enumerateObjectsUsingBlock:^(NSURLQueryItem * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {

            if ([obj.name isEqualToString:@"keyword"]) {
                keyword = obj.value;
            }
        }];
    }
    if (!keyword) {
        RRReaderShowGlobalFeedback(NSLocalizedString(@"reader.the-keyword-parameter-is-missing", nil));
        return;
    }
    
    NSString* searchText = keyword;
    RRFeedInfoListOtherModel* mSearch = [RRFeedInfoListOtherModel searchModel:searchText];
    UIViewController* view = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model":mSearch}];
    if (view) {
        [[self topVC] pushViewController:view animated:YES];
    }
    else {
        RRReaderShowGlobalFeedback([NSString stringWithFormat:NSLocalizedString(@"reader.unsupported-url-scheme", nil),[url absoluteString]._urlDecodeString]);
    }
}


- (UINavigationController*)topVC
{
    UINavigationController* n = nil;
    if ([self.window.rootViewController isKindOfClass:[UISplitViewController class]]) {
        UISplitViewController* split = (UISplitViewController*)self.window.rootViewController;
        UIViewController* v = [split.viewControllers firstObject];
        //        //NSLog(@"%@",v);
        if ([v isKindOfClass:[UINavigationController class]]) {
            n = (UINavigationController*)v;
        }
    }
    else {
        if ([self.window.rootViewController isKindOfClass:[UINavigationController class]]) {
            n = (UINavigationController*)self.window.rootViewController;
        }
    }
    return n;
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts
API_AVAILABLE(ios(13.0)){
    [URLContexts enumerateObjectsUsingBlock:^(UIOpenURLContext * _Nonnull obj, BOOL * _Nonnull stop) {
        [self handleURL:obj.URL];
    }];
}


- (void)handleURL:(NSURL *)url
{
    if (((AppDelegate *)UIApplication.sharedApplication.delegate).storageStartupMessage) return;
    if ([url.scheme.lowercaseString isEqualToString:@"readerprime"]) {
        [self handleScheme:url];
        return;
    }
    UIViewController *controller = self.window.rootViewController;
    if (![RRAccountsViewController isOPMLFileURL:url]) {
        RRReaderShowFeedback(controller, NSLocalizedString(@"reader.only-opml-files-are-supported", nil));
        return;
    }
    [RRAccountsViewController importOPMLAtURL:url fromController:controller];
}





@end
