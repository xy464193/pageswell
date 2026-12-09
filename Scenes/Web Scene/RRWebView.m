//
//  RRWebView.m
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRWebView.h"
#include <math.h>
#import "RRWebPresenter.h"
#import "../../Functions/Custom/RRReaderPresentation.h"
@import WebKit;
@import ui_base;
@import Classy;
@import SVProgressHUD;
@import oc_string;
#import "RRFeedArticleModel.h"
#import "RRFeedLoader.h"
#import "RRWebHandler.h"
//@import Fork_MWFeedParser;

@import SafariServices;
@import ReactiveObjC;
@import RegexKitLite;
#import "RRFeedAction.h"
#import "RRPhotoBrowser.h"
@import SDWebImage;
#import "RRWebStyleModel.h"
#import "RRSafariViewController.h"
@import TYSnapshotScroll;
@import MessageUI;
@import MagicalRecord;
#import "RRCoreDataModel.h"
#import "targetconditionals.h"
@import Masonry;
#import "MVPView+iOS13.h"
#import "SceneDelegate.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/Custom/RRInternalDiagnostics.h"
#import "../../Functions/Extra Partment/RRSplitViewController.h"
#import "RRReaderPosition.inc"
#import "../../Functions/Parser/Classes/GTMNSString+HTML.h"

static NSString *PWReaderText(NSString *value) { return [[(value ?: @"") gtm_stringByUnescapingFromHTML] gtm_stringByEscapingForHTML]; }
static NSString *PWReaderBase64(NSString *value) { return [[(value ?: @"") dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0] ?: @""; }
static BOOL PWReaderHTTPURL(NSURL *url) { return url.host.length && !url.user && !url.password && [@[@"http",@"https"] containsObject:url.scheme.lowercaseString ?: @""]; }

@interface RRWebView () <WKUIDelegate,WKNavigationDelegate,UIScrollViewDelegate,MWPhotoBrowserDelegate,WKScriptMessageHandler,MFMailComposeViewControllerDelegate,UIGestureRecognizerDelegate>
{
    
}

@property (nonatomic, assign) BOOL voiceover;

@property (nonatomic, strong) NSString* originURL;
@property (nonatomic, assign) BOOL isSub;
@property (nonatomic, assign) BOOL readerArticleDocument;
@property (nonatomic, strong) UIProgressView* progressView;

@property (nonatomic, strong) UIView* upView;
@property (nonatomic, strong) UIView* downView;

@property (nonatomic, assign) BOOL loadFinished;
@property (nonatomic, assign) BOOL hideNaviBar;
@property (nonatomic, assign) CGPoint startOffset;

@property (nonatomic, strong) UIView* statusCover;
@property (nonatomic, strong) UINavigationBarAppearance* previousNavigationAppearance;
@property (nonatomic, strong) UINavigationBarAppearance* previousNavigationScrollAppearance;
@property (nonatomic, strong) UIToolbarAppearance* previousToolbarAppearance;
@property (nonatomic, strong) UIToolbarAppearance* previousToolbarScrollAppearance;

@property (nonatomic, strong) MWFeedInfo* currentFeed;
@property (nonatomic, strong) RRFeedArticleModel* currentArticle;

@property (nonatomic, assign) BOOL canDragPage;
@property (nonatomic, assign) BOOL showToolbar;

@property (nonatomic, assign) CGFloat savedReadingPosition;
@property (nonatomic, copy) NSDictionary *savedReaderAnchor;
@property (nonatomic, strong) WKNavigation *articleNavigation;
@property (nonatomic, assign) BOOL canSaveReadingPosition;
@property (nonatomic, assign) BOOL pendingReadingRestore;
@property (nonatomic, assign) BOOL readerPositionRequestInFlight;
@property (nonatomic, assign) NSUInteger readerLoadGeneration;
@property (nonatomic, assign) BOOL readerFirstVisible;
@property (nonatomic) BOOL readerRendererPrewarmed;
@property (nonatomic, strong) UIView *readerTransitionView;
@property (nonatomic, strong) UIImageView *readerTransitionImage;
@property (nonatomic, strong) UIActivityIndicatorView *readerTransitionIndicator;
@property (nonatomic) BOOL readerTransitionWaitIsVisible;
- (void)showArticleWhenRestored;
- (void)prepareReaderLayout;
- (void)presentReaderPreviewForArticle:(RRFeedArticleModel *)article;
- (void)captureReaderViewportIfPossible;
- (void)updateReaderPreviewForCurrentViewport;
- (NSString *)readerViewportKeyForArticle:(RRFeedArticleModel *)article;
- (NSString *)applyInitialReaderTypography:(NSString *)html;

@property (nonatomic, strong) NSMutableArray* showImage;
@property (nonatomic, strong) NSMutableArray* tumblrImage;

@property (nonatomic, assign) BOOL prepareLoadLast;
@property (nonatomic, assign) BOOL prepareLoadNext;

@property (nonatomic, strong) UIImpactFeedbackGenerator* g;

@property (nonatomic, assign) BOOL openedFeed;

@property (nonatomic, assign) BOOL articleLiked;
@property (nonatomic, assign) BOOL articleReadLatered;
@property (nonatomic, strong) UIPanGestureRecognizer *readerEdgePan;
@property (nonatomic, strong) UIPanGestureRecognizer *shortArticlePan;
- (void)restoreReadingPositionIfReady;
- (void)applyReadingPosition:(CGFloat)position fallback:(BOOL)fallback;

@property (nonatomic) BOOL readerNumericPositionBlocked;
@end

static NSString *const RRReaderLayoutMessage = @"readerLayoutReady";
static NSString *const RRPreparedReaderKey = @"reader";

static NSString *RRReaderAnchorKey(NSString *articleID)
{
    return [@"RRReaderAnchor." stringByAppendingString:articleID];
}

static NSCache<NSString *, RRWKWebview *> *RRPreparedReaderCache(void)
{
    static NSCache<NSString *, RRWKWebview *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    return cache;
}

@interface RRReaderScriptMessageHandler : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> delegate;
@end

@implementation RRReaderScriptMessageHandler
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message
{
    [self.delegate userContentController:controller didReceiveScriptMessage:message];
}
@end

// A small, volatile cache of the *visible viewport*, not an article data store.
// It is never written to disk and is evicted by iOS on memory pressure.
static NSCache<NSString *, NSDictionary *> *RRReaderViewportCache(void)
{
    static NSCache<NSString *, NSDictionary *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 3;
        cache.totalCostLimit = 16 * 1024 * 1024;
    });
    return cache;
}


// Do not assume every article fixture, legacy feed, or detached model exposes
// a managed account relationship. Only a verified Core Data account identity
// may participate in cross-navigation viewport snapshot reuse.
static NSString *RRReaderVerifiedAccountID(RRFeedArticleModel *article)
{
    id candidate = article.feedEntity;
    if (![candidate isKindOfClass:[NSManagedObject class]]) return nil;
    NSManagedObject *feed = (NSManagedObject *)candidate;
    if (!feed.entity.relationshipsByName[@"account"]) return nil;
    id account = [feed valueForKey:@"account"];
    if (![account isKindOfClass:[NSManagedObject class]]) return nil;
    NSManagedObject *managedAccount = (NSManagedObject *)account;
    if (!managedAccount.entity.attributesByName[@"uuid"]) return nil;
    id value = [managedAccount valueForKey:@"uuid"];
    return [value isKindOfClass:NSString.class] && [value length] > 0 ? value : nil;
}

@implementation RRWebView

- (void)motionBegan:(UIEventSubtype)motion withEvent:(UIEvent *)event
{
    [super motionBegan:motion withEvent:event];
    if (motion == UIEventSubtypeMotionShake) {
        [self.presenter mvp_runAction:@"openAction2:" value:self];
    }
}

- (UIImpactFeedbackGenerator *)g
{
    if (!_g) {
        _g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
    return _g;
}

- (UIView *)statusCover
{
    if (!_statusCover) {
        CGRect sf = [self statusframe];
        _statusCover = [[UIView alloc] initWithFrame: sf];
        [_statusCover setUserInteractionEnabled:NO];
        _statusCover.cas_styleClass = @"statuCover";
    }
    return _statusCover;
}

- (void)setUpViewText:(NSString*)text
{
    UILabel* l = [self.upView viewWithTag:10001];
    l.text = text;
}

- (UIView *)upView
{
    if (!_upView) {
//TODO
        _upView = [[UIView alloc] initWithFrame:CGRectMake(0, -100, self.view.frame.size.width, 80)];
//        [_upView setBackgroundColor:[UIColor grayColor]];
        UILabel * label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.frame.size.width, 80)];
        [_upView addSubview:label];
        [label setText:NSLocalizedString(@"reader.previous-article", nil)];
        [label setNumberOfLines:0];
        [label setTextAlignment:NSTextAlignmentCenter];
        [label setCas_styleClass:@"TipLabel"];
        [label setTag:10001];
        _upView.alpha = 0;
    }
    return _upView;
}

- (void)setDownViewText:(NSString*)text
{
    UILabel* l = [self.downView viewWithTag:100002];
    l.text = text;
}

- (UIView *)downView
{
    if (!_downView) {
        _downView = [[UIView alloc] initWithFrame:CGRectMake(0, self.webView.scrollView.contentSize.height + 50, self.view.frame.size.width, 80)];
        //        [_upView setBackgroundColor:[UIColor grayColor]];
        UILabel * label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.frame.size.width, 80)];
        [_downView addSubview:label];
        [label setText:@""];
        [label setNumberOfLines:0];
        [label setTextAlignment:NSTextAlignmentCenter];
        [label setCas_styleClass:@"TipLabel"];
        [label setTag:100002];
        _downView.alpha = 0;
    }
    return _downView;
}

- (UIProgressView *)progressView
{
    if (!_progressView) {
        _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    }
    return _progressView;
}
    
- (RRWKWebview *)webView
{
    if (!_webView) {
        _webView = [RRPreparedReaderCache() objectForKey:RRPreparedReaderKey];
        [RRPreparedReaderCache() removeObjectForKey:RRPreparedReaderKey];
        self.readerRendererPrewarmed = _webView != nil;
        if (!_webView) _webView = [RRWebView newArticleRenderer];
        [_webView stopLoading];
        _webView.frame = self.view.bounds;
        RRReaderScriptMessageHandler *handler = [RRReaderScriptMessageHandler new];
        handler.delegate = self;
        WKContentWorld *world = WKContentWorld.defaultClientWorld;
        [_webView.configuration.userContentController addScriptMessageHandler:handler contentWorld:world name:RRReaderLayoutMessage];
    }
    return _webView;
}

+ (RRWKWebview *)newArticleRenderer
{
    WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
    WKUserContentController *controller = [WKUserContentController new];
    [controller addUserScript:[[WKUserScript alloc] initWithSource:RRReaderPositionScript
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                forMainFrameOnly:YES
                                                  inContentWorld:WKContentWorld.defaultClientWorld]];
    configuration.userContentController = controller;
    configuration.dataDetectorTypes = WKDataDetectorTypeAll;
    RRWebHandler *handler = [RRWebHandler new];
    [configuration setURLSchemeHandler:handler forURLScheme:@"innerhttp"];
    [configuration setURLSchemeHandler:handler forURLScheme:@"innerhttps"];
    [configuration setURLSchemeHandler:handler forURLScheme:@"local"];
    RRWKWebview *renderer = [[RRWKWebview alloc] initWithFrame:CGRectZero configuration:configuration];
    renderer.scrollView.alwaysBounceHorizontal = NO;
    renderer.scrollView.showsHorizontalScrollIndicator = NO;
    return renderer;
}

+ (void)prepareArticleRenderer
{
    NSCache<NSString *, RRWKWebview *> *cache = RRPreparedReaderCache();
    if ([cache objectForKey:RRPreparedReaderKey]) return;
    RRWKWebview *renderer = [self newArticleRenderer];
    [cache setObject:renderer forKey:RRPreparedReaderKey];
    // Load the bundled stylesheet and start the web process without fetching article content.
    [renderer loadHTMLString:@"<!doctype html><link rel='stylesheet' href='style1.css'>" baseURL:NSBundle.mainBundle.resourceURL];
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message
{
    if (![message.name isEqualToString:RRReaderLayoutMessage] || !message.frameInfo.isMainFrame) return;
    if ([message.body isKindOfClass:NSNumber.class]) {
        if ([message.body unsignedIntegerValue] == self.readerLoadGeneration) [self prepareReaderLayout];
        return;
    }
    if (self.readerNumericPositionBlocked || ![message.body isKindOfClass:NSDictionary.class] || !self.canSaveReadingPosition || !self.currentArticle.uuid.length) return;
    NSDictionary *anchor = message.body;
    if (![[anchor objectForKey:@"load"] isKindOfClass:NSNumber.class] || [anchor[@"load"] unsignedIntegerValue] != self.readerLoadGeneration ||
        ![anchor[@"path"] isKindOfClass:NSArray.class] || ![anchor[@"position"] isKindOfClass:NSNumber.class] ||
        ![anchor[@"signature"] isKindOfClass:NSNumber.class] || ![anchor[@"delta"] isKindOfClass:NSNumber.class] ||
        ![anchor[@"fraction"] isKindOfClass:NSNumber.class]) return;
    UIScrollView *scroll = self.webView.scrollView;
    CGFloat position = [anchor[@"position"] doubleValue] * scroll.zoomScale;
    if (!isfinite(position) || position <= 0 || fabs(scroll.contentOffset.y + scroll.adjustedContentInset.top - position) > 8) return;
    if (![RRFeedAction recordArticle:self.currentArticle.uuid position:position]) {
        self.readerNumericPositionBlocked = YES;
        RRReaderShowFeedback(self, NSLocalizedString(@"reader.numeric-storage-unavailable",nil));
        return;
    }
    [NSUserDefaults.standardUserDefaults setObject:@{@"position": @(position), @"path": anchor[@"path"],
        @"signature": anchor[@"signature"], @"delta": anchor[@"delta"], @"fraction": anchor[@"fraction"]}
        forKey:RRReaderAnchorKey(self.currentArticle.uuid)];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    
}

- (void)webView:(WKWebView *)webView runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(nullable NSString *)defaultText initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString * _Nullable result))completionHandler {
    
    ////NSLog(@"prompt %@",prompt);
    ////NSLog(@" defaultText%@",defaultText);
    if (!frame.isMainFrame || self.originURL.length || !(frame.request.URL.isFileURL || [frame.request.URL.absoluteString isEqualToString:@"about:blank"])) { completionHandler(defaultText); return; }
    RRWebStyleModel* m = [RRWebStyleModel currentStyle];
    if ([prompt isEqualToString:@"getFontSize"]) {
        completionHandler([NSString stringWithFormat:@"%@",@(m.fontSize)]);
    }
    else if([prompt isEqualToString:@"getLineHeight"])
    {
        completionHandler([NSString stringWithFormat:@"%@",@(m.lineHeight)]);
    }
    else if([prompt isEqualToString:@"getAlign"])
    {
        completionHandler(m.align);
    }
    else if([prompt isEqualToString:@"getFont"])
    {
        completionHandler([RRWebStyleModel CSSFontFamilyForIdentifier:m.font]);
    }
    else {
        completionHandler(defaultText);
    }
}

- (void)loadLast
{
 
    if (!self.canDragPage && !self.voiceover) {
        return;
    }
    if (!self.lastFeed || !self.lastArticle) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, NSLocalizedString(@"reader.no-previous-article", nil));
        });
        return;
    }
    id lastArticle = self.lastArticle(self.currentArticle);
    id lastFeed = lastArticle ? self.lastFeed(self.currentArticle) : nil;
    if (!lastFeed || !lastArticle) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
             UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, NSLocalizedString(@"reader.no-previous-article", nil));
        });
        [self.g impactOccurred];
        
        return;
    }
    
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,[self.currentArticle title]);
    });
    if (self.voiceover) {
        [self.g impactOccurred];
    }
    [self saveReadingPosition];
    UIView* fakeCover = [[weakSelf webView] snapshotViewAfterScreenUpdates:YES];
    [weakSelf.view addSubview:fakeCover];

    self.canDragPage = NO;
    [weakSelf preloadData:lastArticle feed:lastFeed];
    [UIView animateWithDuration:0.6 animations:^{
        fakeCover.transform = CGAffineTransformMakeTranslation(0, fakeCover.frame.size.height);
    } completion:^(BOOL finished) {
        [fakeCover removeFromSuperview];
    }];
}

- (void)loadNext
{
 
    if (!self.canDragPage && !self.voiceover) {
        return;
    }
    if (!self.nextFeed || !self.nextArticle) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, NSLocalizedString(@"reader.no-next-article", nil));
        });
        return;
    }
    id nextArticle = self.nextArticle(self.currentArticle);
    id nextFeed = nextArticle ? self.nextFeed(self.currentArticle) : nil;
    if (!nextArticle || !nextFeed) {
        [self.g impactOccurred];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, NSLocalizedString(@"reader.no-next-article", nil));
        });
        return;
    }
    
    __weak typeof(self) weakSelf = self;
    UIView* fakeCover = [[weakSelf webView] snapshotViewAfterScreenUpdates:YES];
    [weakSelf.view addSubview:fakeCover];
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,[self.currentArticle title]);
    });
    if (self.voiceover) {
        [self.g impactOccurred];
    }
    self.canDragPage = NO;
    [weakSelf preloadData:nextArticle feed:nextFeed];

    [UIView animateWithDuration:0.4 animations:^{
        //        [fakeCover setAlpha:0];
        fakeCover.transform = CGAffineTransformMakeTranslation(0, -fakeCover.frame.size.height);
        //        self.webView.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        [fakeCover removeFromSuperview];
    }];

}

- (void)pageUp
{
    CGFloat y = self.webView.scrollView.contentOffset.y - 100> 0? self.webView.scrollView.contentOffset.y - 100 : 0;
    [[self.webView scrollView] setContentOffset:CGPointMake(self.webView.scrollView.contentOffset.x, y) animated:YES];
}
- (void)pageDown
{
//    //NSLog(@"%@",@(self.webView.scrollView.contentSize.height));
     CGFloat y = self.webView.scrollView.contentOffset.y + 100 < self.webView.scrollView.contentSize.height - self.webView.scrollView.frame.size.height? self.webView.scrollView.contentOffset.y + 100 : self.webView.scrollView.contentSize.height - self.webView.scrollView.frame.size.height;
    [[self.webView scrollView] setContentOffset:CGPointMake(self.webView.scrollView.contentOffset.x, y) animated:YES];
}


- (CGFloat)bottomOffsetForReaderScrollView:(UIScrollView *)scrollView
{
    UIEdgeInsets inset = scrollView.adjustedContentInset;
    return MAX(-inset.top, scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds) + inset.bottom);
}

- (BOOL)readerNeedsVerticalScrolling
{
    UIScrollView *scrollView = self.webView.scrollView;
    return [self bottomOffsetForReaderScrollView:scrollView] + scrollView.adjustedContentInset.top > 1;
}

- (void)updateReaderBounce
{
    self.webView.scrollView.bounces = !self.currentArticle || [self readerNeedsVerticalScrolling];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView
{
    if ([self voiceover] || (self.currentArticle && ![self readerNeedsVerticalScrolling])) {
        return;
    }
    CGFloat top = -scrollView.adjustedContentInset.top;
    CGFloat bottom = [self bottomOffsetForReaderScrollView:scrollView];
    CGFloat offset = scrollView.contentOffset.y;
    CGFloat overscroll = offset - bottom;
    #if !TARGET_OS_MACCATALYST
    if (self.automaticallyHidesReadingChrome && (scrollView.isDragging || scrollView.isDecelerating)) {
        CGFloat distance = MIN(bottom, MAX(top, offset)) - MIN(bottom, MAX(top, self.startOffset.y));
        if (offset <= top || distance < -44) {
            [self setReadingChromeHidden:NO];
        } else if (distance > 44 && offset > top + 44) {
            [self setReadingChromeHidden:YES];
        }
    }
    #endif
    
//    //NSLog(@"%@",@(scrollView.contentOffset.y));
    if (offset < top - 130) {
        
        CGFloat da = (top - offset - 130) / 100;
        self.upView.alpha = da;
        
        //        [self loadLast];
        if (!self.prepareLoadLast) {
            self.prepareLoadLast = YES;
            //            UIImpactFeedbackGenerator* g;
            if (scrollView.isDragging) {
                [self.g impactOccurred];
            }
            
        }
    }
    else {
        
        self.upView.alpha = 0;
        if (self.prepareLoadLast) {
            self.prepareLoadLast = NO;
            if (scrollView.isDragging) {
                [self.g impactOccurred];
            }
        }
    }
    
    if (overscroll > 90)
    {
        
        CGFloat da = MIN(1, (overscroll - 90) / 40);
        self.downView.alpha = da;
        
        //        [self loadNext];
        if (!self.prepareLoadNext) {
            self.prepareLoadNext = YES;
            if (scrollView.isDragging) {
                [self.g impactOccurred];
            }
        }
    }
    else {
        
        self.downView.alpha = 0;
        if (self.prepareLoadNext) {
            self.prepareLoadNext = NO;
            if (scrollView.isDragging) {
                [self.g impactOccurred];
            }
        }
    }
}



- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (!decelerate) {
        [self saveReadingPosition];
        [self captureReaderViewportIfPossible];
    }
    if (self.voiceover || !self.currentArticle || ![self readerNeedsVerticalScrolling]) {
        return;
    }
    
    if (self.splitViewController) {
        UIViewController* vc = [[self.splitViewController viewControllers] firstObject];
        while ([vc isKindOfClass:[UINavigationController class]]) {
            vc = [(UINavigationController*)vc topViewController];
        }
        [vc becomeFirstResponder];
    }
    
    if (scrollView.contentOffset.y < -scrollView.adjustedContentInset.top - 130) {
        [self loadLast];
    }
    
    else if (scrollView.contentOffset.y - [self bottomOffsetForReaderScrollView:scrollView] > 90)
    {
        [self loadNext];
    }
}


- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    [self saveReadingPosition];
    [self captureReaderViewportIfPossible];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView
{
    self.loadFinished = YES;
    if (self.pendingReadingRestore) {
        self.pendingReadingRestore = NO;
        self.canSaveReadingPosition = YES;
    }
    self.startOffset = scrollView.contentOffset;
}

- (void)setReadingChromeHidden:(BOOL)hidden
{
    if (self.hideNaviBar == hidden) return;
    self.hideNaviBar = hidden;
    [self.navigationController setNavigationBarHidden:hidden animated:NO];
    [self.navigationController setToolbarHidden:hidden || !self.showToolbar animated:NO];
    self.progressView.alpha = hidden ? 0 : 1;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.voiceover = UIAccessibilityIsVoiceOverRunning();
    self.view.cas_styleClass = @"bgView";
    self.restorationIdentifier = @"RRWebRestoreView";
//    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    
}

- (void)encodeRestorableStateWithCoder:(NSCoder *)coder
{
    [super encodeRestorableStateWithCoder:coder];
    [coder encodeObject:self.currentArticle forKey:@"article"];
    if ([self.currentFeed isKindOfClass:[MWFeedInfo class]]) {
        [coder encodeObject:self.currentFeed forKey:@"feed"];
    }
    else if([self.currentFeed isKindOfClass:[EntityFeedInfo class]])
    {
        [coder encodeObject:self.currentFeed.url forKey:@"url"];
    }
}

- (void)decodeRestorableStateWithCoder:(NSCoder *)coder
{
    [super decodeRestorableStateWithCoder:coder];
    RRFeedArticleModel *restored = [coder decodeObjectForKey:@"article"];
    if (!restored.uuid.length) return;
    EntityFeedArticle *article = [EntityFeedArticle MR_findFirstByAttribute:@"uuid" withValue:restored.uuid];
    if (!article) return; // The original account/article may have been removed.
    self.currentArticle = [RRFeedArticleModel readerModelFromArticle:article];
    self.currentFeed = (id)article.feed;
    [self preloadData:self.currentArticle feed:self.currentFeed];
}




- (Class)mvp_presenterClass
{
    return NSClassFromString(@"RRWebPresenter");
}



- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    if (_webView) {
        [self updateReaderBounce];
        [self updateReaderPreviewForCurrentViewport];
        [self restoreReadingPositionIfReady];
    }
//    return;
    CGRect sf = [self statusframe];
       
//    //NSLog(@"%@",@(self.navigationController.navigationBar.height));
//    //NSLog(@"%@",@(sf.size.height));
    #if !TARGET_OS_MACCATALYST
        [self.progressView setFrame:CGRectMake(0, self.navigationController.navigationBar.height+sf.size.height, self.view.frame.size.width, 2)];
    #else
        [self.progressView setFrame:CGRectMake(0, 10, self.view.frame.size.width, 2)];
    #endif
    
//    //NSLog(@"%@",NSStringFromCGRect(self.progressView.frame));
//    [self.webView setFrame:self.view.bounds];
    CGFloat toolHeight = [self.navigationController toolbar].frame.size.height + sf.size.height;

    self.upView.frame = CGRectMake(0, -toolHeight, self.view.frame.size.width, 80);
    [[self.upView subviews] enumerateObjectsUsingBlock:^(__kindof UIView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [obj setFrame:self.upView.bounds];
    }];
    self.downView.frame = ({
        CGRect r = self.downView.frame;
        r.size.width = self.view.frame.size.width;
        r;
    });
    [[self.downView subviews] enumerateObjectsUsingBlock:^(__kindof UIView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [obj setFrame:self.downView.bounds];
        
    }];
}

- (void)setProgress:(CGFloat)progress
{
    if (self.currentArticle) {
        self.progressView.alpha = 0;
        self.progressView.hidden = YES;
        return;
    }
    self.progressView.hidden = NO;
//    if (progress > 0.8 && self.webView.alpha == 0) {
//        [UIView animateWithDuration:0.8 animations:^{
//            self. webView.alpha = 1;
//        }];
//    }
//    ////NSLog(@"1 %f",progress);
    if (fabs(progress - 1) < 0.00001 || fabs(progress) < 0.00001) {
        if (self.navigationController.navigationBar.alpha == 0) {
            self.navigationController.navigationBar.alpha = 1;
            self.navigationController.toolbar.alpha = 1;
        }
    }
    
    [self.progressView setProgress:progress animated:YES];
    if (self.progressView.alpha == 0) {
        [UIView animateWithDuration:0.24 animations:^{
            self.progressView.alpha = 1;
        }];
    }
    else if(self.progressView.alpha == 1)
    {
        if (fabs(progress - 1) < 0.00001) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.24 animations:^{
                    self.progressView.alpha = 0;
                    self.progressView.progress = 0;
                }];
            });
        }
    }
}

- (void)setFontSize:(NSInteger)size
{
    NSString* js = [NSString stringWithFormat:@"setFontSize(%@);",@(size)];
    [self.webView evaluateJavaScript:js completionHandler:^(id _Nullable x, NSError * _Nullable error) {
    }];
}

- (void)setLineHeight:(double)lineHeight
{
    NSString* js = [NSString stringWithFormat:@"setLineHeight(%@);",@(lineHeight)];
    [self.webView evaluateJavaScript:js completionHandler:^(id _Nullable x, NSError * _Nullable error) {
    }];
}

- (void)setAlign:(NSString*)align
{
    NSString* js = [NSString stringWithFormat:@"setAlign(\"%@\");",align];
    [self.webView evaluateJavaScript:js completionHandler:^(id _Nullable x, NSError * _Nullable error) {
    }];
}

- (void)setFont:(NSString*)font
{
    NSString* js = [NSString stringWithFormat:@"setFont(\"%@\");", [RRWebStyleModel CSSFontFamilyForIdentifier:font]];
    [self.webView evaluateJavaScript:js completionHandler:^(id _Nullable x, NSError * _Nullable error) {
    }];
}

- (void)setTitleFontSize:(NSInteger)size
{
    if (!self.currentArticle || size <= 0) return;
    NSString *script = [NSString stringWithFormat:@"var t=document.querySelector('.article-header h1'); if(t)t.style.fontSize='%ldpx';", (long)size];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (BOOL)automaticallyHidesReadingChrome
{
    NSNumber *setting = [NSUserDefaults.standardUserDefaults objectForKey:@"RRReaderAutomaticallyHidesChrome"];
    return setting ? setting.boolValue : YES;
}

- (void)setAutomaticallyHidesReadingChrome:(BOOL)enabled
{
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"RRReaderAutomaticallyHidesChrome"];
    if (!enabled) [self setReadingChromeHidden:NO];
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    [[self presenter] mvp_bindBlock:^(RRWebView* view, id value) {
        [view setFontSize:[value integerValue]];
        [view resetDownView];
    } keypath:@"webStyle.fontSize"];

    [[self presenter] mvp_bindBlock:^(RRWebView *view, id value) {
        [view setTitleFontSize:[value integerValue]];
        [view resetDownView];
    } keypath:@"webStyle.titleFontSize"];
    
    [[self presenter] mvp_bindBlock:^(RRWebView* view, id value) {
        [view setLineHeight:[value doubleValue]];
        [view resetDownView];
    } keypath:@"webStyle.lineHeight"];

    [[self presenter] mvp_bindBlock:^(RRWebView* view, id value) {
        [view setAlign:value];
        [view resetDownView];
    } keypath:@"webStyle.align"];
    
    [[self presenter] mvp_bindBlock:^(RRWebView* view, id value) {
        [view setFont:value];
        [view resetDownView];
    } keypath:@"webStyle.font"];
    
//    [[[self navigationController] navigationBar] setPrefersLargeTitles:NO];
    
    self.prepareLoadLast = NO;
    self.prepareLoadNext = NO;
    self.hideNaviBar = NO;
    self.loadFinished = NO;
    self.canDragPage = NO;
    
    
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.webView];
    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.webView.topAnchor constraintEqualToAnchor:safeArea.topAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor]
    ]];
    
//#if TARGET_OS_MACCATALYST
//    [self setAdditionalSafeAreaInsets:UIEdgeInsetsMake(50, 0, 0, 0)];
//#endif
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"reader.back", nil) style:UIBarButtonItemStylePlain target:nil action:nil];
    
    [[self view] addSubview:self.progressView];
//    //NSLog(@"%@",self.webView.scrollView);

    self.webView.scrollView.delegate = self;
    if ([self isVoiceoverRunning]) {
        
    }
    else{
        #if !TARGET_OS_MACCATALYST
        [self.webView.scrollView addSubview:self.upView];
        [self.webView.scrollView addSubview:self.downView];
        #endif
    }
//    [self.webView.scrollView setDirectionalLockEnabled:YES];
//    [self.webView.scrollView setAlwaysBounceHorizontal:NO];
    
    [self.webView setUIDelegate:self];
    [self.webView setNavigationDelegate:self];
    [self.view addSubview:self.statusCover];
//    [self.progressView setProgress:0.5];
    
    __weak typeof(self) weakSelf = self;
    [[RACObserve(self.webView, estimatedProgress) takeUntil:[self rac_willDeallocSignal]]  subscribeNext:^(id  _Nullable x) {
        //        ////NSLog(@"%@",x);
        [weakSelf setProgress:[x doubleValue]];
    }];
    
    NSString* filename = model.userInfo[@"name"];
    if (!filename) {
        filename = @"";
    }
    RRFeedArticleModel* m = model.userInfo[@"model"];
    MWFeedInfo* feedInfo = model.userInfo[@"feed"];
    
    [self loadContent:filename model:m initial:model feed:feedInfo];
}

- (void)loadContent:(NSString*)filename model:(RRFeedArticleModel*)m initial:(MVPInitModel*)model feed:(MWFeedInfo*)feedInfo
{
    NSURL * url = [[NSBundle mainBundle] URLForResource:[filename stringByDeletingPathExtension] withExtension:[filename pathExtension]];
    if (!m && ![filename hasPrefix:@"http"] && ![[NSFileManager defaultManager] fileExistsAtPath:[url path]]) {
//        DDLogWarn(@"文件%@不存在",filename);
        return;
    }
    
    self.showToolbar = NO;
    self.readerArticleDocument = NO;
    self.originURL = nil;
    self.isSub = NO;
    if ([filename hasPrefix:@"http"]) {
        self.originURL = filename;
        self.isSub = [model.userInfo[@"sub"] boolValue];
        [self.webView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:filename]]];
    }
    else if ([filename hasSuffix:@"html"]) {
        [self.webView loadFileURL:url allowingReadAccessToURL:[[NSBundle mainBundle] bundleURL]];
    }
    else if([filename hasSuffix:@"md"])
    {
        NSString* string = [[NSString alloc] initWithContentsOfURL:[[NSBundle mainBundle] URLForResource:@"templete" withExtension:@"html"] encoding:NSUTF8StringEncoding error:nil];
        
        string = [self addMarddownJS:string];
        string = [self addMarddownHTML:string];
        
        NSString* mdString = [[NSString alloc] initWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
        
        if (mdString.length) {
            string = [self addHighlight:string];
        }
        else {
            string = [self removeHighlight:string];
        }
        
        //        NSDictionary* style = [[NSUserDefaults standardUserDefaults] valueForKey:@"style"];
        string = [self preloadSystemCSSStyle:string];
        
        string = [string stringByReplacingOccurrencesOfString:@"<#title#>" withString:[filename stringByDeletingPathExtension]];
        string = [string stringByReplacingOccurrencesOfString:@"<#article-date#>" withString:@""];
        string = [string stringByReplacingOccurrencesOfString:@"<#article-source#>" withString:@""];
        
        string = [string stringByReplacingOccurrencesOfString:@"<#useMarkdown#>" withString:@"1"];
        
        string = [string stringByReplacingOccurrencesOfString:@"<#markdown#>" withString:PWReaderBase64(mdString)];
        
        string = [string stringByReplacingOccurrencesOfString:@"<#host#>" withString:@""];
        
        
        if ([self hasLatex:mdString]) {
            ////NSLog(@"有latex");
            string = [self addLatex:string];
        }
        else {
            ////NSLog(@"没有latex");
            string = [self removeLatex:string];
        }
        
        NSString *csp = @"<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'self' file: 'unsafe-inline' 'unsafe-eval'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; connect-src 'none'; img-src 'self' file:; font-src 'self' file: data:; style-src 'self' file: 'unsafe-inline'\">";
        string = [string stringByReplacingOccurrencesOfString:@"<meta charset=\"utf-8\">" withString:[@"<meta charset=\"utf-8\">" stringByAppendingString:csp]];
        [self.webView loadHTMLString:string baseURL:[[NSBundle mainBundle] resourceURL]];
//        [self.webView loadHTMLString:string baseURL:nil];
    }
    else {
        self.showToolbar = YES;

        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"xmark", NSLocalizedString(@"reader.close-article", nil), self, @selector(closeArticle));
        [self installReaderBackGestures];
        
        [self preloadData:m feed:feedInfo];
    }
}

- (void)installReaderBackGestures
{
    self.readerEdgePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(closeArticleFromEdge:)];
    self.readerEdgePan.maximumNumberOfTouches = 1;
    self.readerEdgePan.delegate = self;
    [self.view addGestureRecognizer:self.readerEdgePan];
    [self.webView.scrollView.panGestureRecognizer requireGestureRecognizerToFail:self.readerEdgePan];

    self.shortArticlePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(advanceShortArticle:)];
    self.shortArticlePan.maximumNumberOfTouches = 1;
    self.shortArticlePan.delegate = self;
    [self.webView addGestureRecognizer:self.shortArticlePan];
    [self.shortArticlePan requireGestureRecognizerToFail:self.readerEdgePan];
    [self.webView.scrollView.panGestureRecognizer requireGestureRecognizerToFail:self.shortArticlePan];
    __weak typeof(self) weakSelf = self;
    [[RACObserve(self.webView.scrollView, contentSize) takeUntil:[self rac_willDeallocSignal]] subscribeNext:^(__unused id size) {
        [weakSelf updateReaderBounce];
        [weakSelf restoreReadingPositionIfReady];
    }];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer
{
    if (recognizer == self.shortArticlePan) {
        CGPoint velocity = [self.shortArticlePan velocityInView:self.webView];
        return self.canDragPage && !self.voiceover && !self.presentedViewController &&
            ![self readerNeedsVerticalScrolling] && fabs(velocity.y) > fabs(velocity.x);
    }
    if (recognizer != self.readerEdgePan) return YES;
    if (self.presentedViewController || self.navigationController.transitionCoordinator) return NO;
    CGPoint travel = [self.readerEdgePan translationInView:self.view];
    CGPoint velocity = [self.readerEdgePan velocityInView:self.view];
    CGFloat startX = [self.readerEdgePan locationInView:self.view].x - travel.x;
    CGFloat width = CGRectGetWidth(self.view.bounds);
    return (startX <= 32 && velocity.x > fabs(velocity.y)) ||
           (startX >= width - 32 && -velocity.x > fabs(velocity.y));
}

- (void)advanceShortArticle:(UIPanGestureRecognizer *)gesture
{
    if (gesture.state != UIGestureRecognizerStateEnded || [self readerNeedsVerticalScrolling]) return;
    CGPoint travel = [gesture translationInView:self.webView];
    CGPoint velocity = [gesture velocityInView:self.webView];
    CGFloat vertical = fabs(travel.y);
    if (vertical <= fabs(travel.x)) return;
    CGFloat speed = travel.y < 0 ? -velocity.y : velocity.y;
    if (vertical < 110 && (vertical < 55 || speed < 850)) return;
    if (travel.y < 0) [self loadNext];
    else [self loadLast];
}

- (void)closeArticleFromEdge:(UIPanGestureRecognizer *)gesture
{
    if (gesture.state != UIGestureRecognizerStateEnded || self.presentedViewController || self.navigationController.transitionCoordinator) return;
    CGPoint travel = [gesture translationInView:self.view];
    CGFloat horizontal = fabs(travel.x);
    if (horizontal >= 55 && horizontal > fabs(travel.y)) [self closeArticle];
}

- (void)showArticleActions
{
    [self.presenter mvp_runAction:@"openReadingOptions"];
}

- (void)shareArticleURL
{
    [self.presenter mvp_runAction:@"openAction2:" value:self.navigationItem.rightBarButtonItems.firstObject];
}

- (void)closeArticle
{
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    UISplitViewController *split = self.splitViewController;
    NSArray<UIViewController *> *columns = split.viewControllers;
    if ([split isKindOfClass:RRSplitViewController.class] && columns.count == 2 && columns.lastObject == self.navigationController) {
        split.viewControllers = @[columns.firstObject, [RRSplitViewController readerPlaceholder]];
        return;
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSString*)preloadSystemCSSStyle:(NSString*)string
{
    NSDictionary* style = [[NSUserDefaults standardUserDefaults] valueForKey:@"style"];
    string = [string stringByReplacingOccurrencesOfString:@"<#main-tint-color#>" withString:style[@"$main-tint-color"]];
    string = [string stringByReplacingOccurrencesOfString:@"<#bgColor#>" withString:style[@"$main-bg-color"]];
    string = [string stringByReplacingOccurrencesOfString:@"<#main-color#>" withString:style[@"$main-text-color"]];
    string = [string stringByReplacingOccurrencesOfString:@"<#sub-color#>" withString:style[@"$sub-text-color"]];
    string = [string stringByReplacingOccurrencesOfString:@"<#sub-bg-color#>" withString:style[@"$sub-bg-color"]];
    return string;
}

- (void)preloadData:(RRFeedArticleModel*)m feed:(MWFeedInfo*)feedInfo
{
    //FIXBUG 切换位移bug
    [self setReadingChromeHidden:NO];
    self.title = @"";
    // The presenter converts stored articles before the preview reads reader-model properties.
    if ([self.presenter conformsToProtocol:@protocol(RRProvideDataProtocol)]) {
        [(id)self.presenter loadData:m feed:feedInfo];
    }
}

- (void)loadData:(RRFeedArticleModel*)m feed:(MWFeedInfo*)feedInfo
{
    if (!m && ! feedInfo) {
        return;
    }
   
    [self saveReadingPosition];
    self.canSaveReadingPosition = NO;
    self.pendingReadingRestore = NO;
    self.readerPositionRequestInFlight = NO;
    self.articleNavigation = nil;
    self.readerLoadGeneration += 1;
    self.readerFirstVisible = NO;
    self.webView.alpha = 1;
    self.webView.userInteractionEnabled = NO;
    self.prepareLoadNext = NO;
    self.prepareLoadLast = NO;
    
    self.currentFeed = feedInfo;
    BOOL articleChanged = ![self.currentArticle.uuid isEqualToString:m.uuid];
    self.currentArticle = m;
    self.readerArticleDocument = YES;
    self.originURL = nil;
    self.isSub = NO;
    [self setProgress:0];
    CGFloat savedPosition = 0;
    self.readerNumericPositionBlocked = ![RRFeedAction loadPositionWithArticle:m.uuid value:&savedPosition];
    if (self.readerNumericPositionBlocked) RRReaderShowFeedback(self, NSLocalizedString(@"reader.numeric-storage-unavailable",nil));
    self.savedReadingPosition = isfinite(savedPosition) ? MAX(0, savedPosition) : 0;
    self.savedReaderAnchor = nil;
    if (m.uuid.length && self.savedReadingPosition > 0) {
        NSDictionary *anchor = [NSUserDefaults.standardUserDefaults dictionaryForKey:RRReaderAnchorKey(m.uuid)];
        if (anchor && fabs([anchor[@"position"] doubleValue] - self.savedReadingPosition) <= 8) self.savedReaderAnchor = anchor;
    }
    PWDiagnosticsRecord(@"reader", @"article_load_start", @{@"prewarmed_webview": @(self.readerRendererPrewarmed)});
    self.readerRendererPrewarmed = NO;
    [self presentReaderPreviewForArticle:m];
    [self.webView stopLoading];
    if (m.uuid.length && articleChanged) {
        [RRFeedAction setRead:YES withUUID:m.uuid recordVisit:YES completion:^(NSError *error){
            if (!error) { m.readed=YES; m.lastread=NSDate.date; }
            else RRReaderShowFeedback(self, NSLocalizedString(@"reader.couldnt-mark-as-read",nil));
        }];
    }
    NSURL *originalURL = [RRFeedArticleModel webURLForLink:m.link];
    UIBarButtonItem *more = RRReaderPlainBarItem(@"ellipsis", NSLocalizedString(@"reader.more-options", nil), self, @selector(showArticleActions));
    UIBarButtonItem *share = originalURL ? RRReaderPlainBarItem(@"square.and.arrow.up", NSLocalizedString(@"reader.share-original-link", nil), self, @selector(shareArticleURL)) : nil;
    self.navigationItem.rightBarButtonItems = share ? @[share, more] : @[more];
    [self reloadItems];

    NSString *string = [[NSString alloc] initWithContentsOfURL:[[NSBundle mainBundle] URLForResource:@"templete" withExtension:@"html"] encoding:NSUTF8StringEncoding error:nil];
    string = [self removeMarddownJS:string];
    string = [self removeMarddownHTML:string];
    string = [self preloadSystemCSSStyle:string];
    string = [self applyInitialReaderTypography:string];
    string = [string stringByReplacingOccurrencesOfString:@"<#useMarkdown#>" withString:@"0"];
    NSString *body = [m readableHTMLUsingSummary:NULL];
    BOOL fallback = !body;
    if (!body) {
        NSString *link = originalURL ? [NSString stringWithFormat:@" <a href=\"reader-action://original\">%@</a>", PWReaderText(NSLocalizedString(@"reader.open-original-page", nil))] : @"";
        body = [NSString stringWithFormat:@"<p class=\"reader-content-status\">%@%@</p>", PWReaderText(NSLocalizedString(@"reader.feed-has-no-article-content", nil)), link];
    }
    body = RRReaderCachedImageHTML(body, originalURL);
    body = [body stringByReplacingOccurrencesOfString:@"|*.*|" withString:@"\n"];
    string = [self hasPreMark:body isMd:NO] ? [self addHighlight:string] : [self removeHighlight:string];
    BOOL math = [self hasLatex:body] || [body rangeOfString:@"math/tex" options:NSCaseInsensitiveSearch].location != NSNotFound || [body rangeOfString:@"<math" options:NSCaseInsensitiveSearch].location != NSNotFound;
    // Load the unchanged offline MathJax only after the sanitized article has been inserted.
    NSString *mathTag = math ? [self addLatex:@"<#latex#>"] : @"";
    string = [self removeLatex:string];
    string = [string stringByReplacingOccurrencesOfString:@"<#host#>" withString:@""];
    NSDate *date = m.date;
    NSString *dateText = date ? [[RRFeedLoader sharedLoader].shortDateAndTimeFormatter stringFromDate:date] : @"";
    NSString *source = (![feedInfo isKindOfClass:[NSNull class]] && feedInfo.title.length) ? feedInfo.title : (m.feedEntity.title ?: m.retainedFeedTitle ?: @"");
    string = [string stringByReplacingOccurrencesOfString:@"<#title#>" withString:PWReaderText(m.title ?: NSLocalizedString(@"reader.untitled", nil))];
    string = [string stringByReplacingOccurrencesOfString:@"<#article-date#>" withString:PWReaderText(dateText)];
    string = [string stringByReplacingOccurrencesOfString:@"<#article-source#>" withString:PWReaderText(source)];
    // Base64 is a data transport, not a sanitizer. Only DOMPurify output reaches the document.
    NSString *render = [NSString stringWithFormat:@"<script src=\"purify.js\"></script><script src=\"reader-sanitize.js\"></script><script>if(window.PageswellRenderArticle){window.PageswellRenderArticle(document.getElementById('markdown-body'),'%@','%@',%@);}</script>%@", PWReaderBase64(body), PWReaderBase64(originalURL.absoluteString), fallback ? @"true" : @"false", mathTag];
    // Leave the article element tree free of loader scripts so existing reading anchors remain meaningful.
    string = [string stringByReplacingOccurrencesOfString:@"<#html#>" withString:@""];
    NSString *action = @"<script type=\"text/javascript\" src=\"action.js\"></script>";
    string = [string stringByReplacingOccurrencesOfString:action withString:[render stringByAppendingString:action]];
    // The old MathJax engine needs local scripts, inline style and eval; do not grant remote script/network execution.
    NSString *csp = @"<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'self' file: 'unsafe-inline' 'unsafe-eval'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; connect-src 'none'; img-src 'self' file: data: innerhttp: innerhttps:; font-src 'self' file: data:; style-src 'self' file: 'unsafe-inline'\">";
    string = [string stringByReplacingOccurrencesOfString:@"<meta charset=\"utf-8\">" withString:[@"<meta charset=\"utf-8\">" stringByAppendingString:csp]];
    self.articleNavigation = [self.webView loadHTMLString:string baseURL:NSBundle.mainBundle.resourceURL];

}

- (BOOL)hasPreMark:(NSString*)html isMd:(BOOL)isMd
{
    if (isMd) {
        return [html rangeOfRegex:@"```.*?```"].location != NSNotFound || [html rangeOfString:@"<pre>"].location != NSNotFound;
    }
    return [html rangeOfRegex:@"(?i)<pre(?:\\s|>)"].location != NSNotFound;
}

- (NSString*)addHighlight:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#highlight#>" withString:@"<script src=\"h.js\"></script>\
            <script>if(window.hljs){hljs.registerAliases('nimrod',{languageName:'nim'});hljs.highlightAll();}</script>"];
    return html;
}

- (NSString*)removeHighlight:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#highlight#>" withString:@""];
    return html;
}

- (NSString*)addMarddownJS:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#mardownjs#>" withString:@"<script src=\"marked.js\"></script><script src=\"purify.js\"></script><script src=\"reader-sanitize.js\"></script>"];
    return html;
}

- (NSString*)removeMarddownJS:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#mardownjs#>" withString:@""];
    return html;
}


- (NSString*)addMarddownHTML:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#markdownhtml#>" withString:@"if(window.PageswellRenderMarkdown){window.PageswellRenderMarkdown(document.getElementById('markdown-body'),'<#markdown#>');}"];
    return html;
}

- (NSString*)removeMarddownHTML:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#markdownhtml#>" withString:@""];
    return html;
}


- (NSString*)removeLatex:(NSString*)html
{
    html = [html stringByReplacingOccurrencesOfString:@"<#latex#>" withString:@""];
    return html;
}

- (NSString*)addLatex:(NSString*)html
{
    NSURL *script = [NSBundle.mainBundle URLForResource:@"MathJax" withExtension:@"js" subdirectory:@"MathJax"];
    if (!script || ![NSBundle.mainBundle URLForResource:@"Pageswell-CommonHTML" withExtension:@"js" subdirectory:@"MathJax/config"]) {
        RRReaderShowFeedback(self, NSLocalizedString(@"reader.mathjax-local-unavailable",nil));
        return [html stringByReplacingOccurrencesOfString:@"<#latex#>" withString:@""];
    }
    NSString *tag = [NSString stringWithFormat:@"<script src=\"%@?config=TeX-MML-AM_CHTML,Pageswell-CommonHTML\" async></script>",script.absoluteString];
    return [html stringByReplacingOccurrencesOfString:@"<#latex#>" withString:tag];
}

- (BOOL)hasLatex:(NSString*)text
{
    NSRange r = [text rangeOfRegex:@"\\$\\$.*?\\$\\$"];
    return r.location != NSNotFound;
}

- (void)viewWillAppear:(BOOL)animated
{
    if (self.openedFeed) {
        [self mvp_popViewController:nil];
    }
    
    [super viewWillAppear:animated];
    NSDictionary* style = [[NSUserDefaults standardUserDefaults] objectForKey:@"style"];
    NSString* backgroundHex = style[@"$main-bg-color"];
    UIColor* background = backgroundHex.length ? UIColor.hex(backgroundHex) : UIColor.whiteColor;
    self.view.backgroundColor = background;
    self.webView.backgroundColor = background;
    self.webView.scrollView.backgroundColor = background;
    self.webView.underPageBackgroundColor = background;
    self.statusCover.backgroundColor = background;

    UINavigationBar* navigationBar = self.navigationController.navigationBar;
    UIToolbar* toolbar = self.navigationController.toolbar;
    self.previousNavigationAppearance = navigationBar.standardAppearance;
    self.previousNavigationScrollAppearance = navigationBar.scrollEdgeAppearance;
    self.previousToolbarAppearance = toolbar.standardAppearance;
    self.previousToolbarScrollAppearance = toolbar.scrollEdgeAppearance;
    UINavigationBarAppearance* navigationAppearance = [UINavigationBarAppearance new];
    [navigationAppearance configureWithOpaqueBackground];
    navigationAppearance.backgroundColor = background;
    navigationAppearance.shadowColor = UIColor.clearColor;
    navigationBar.standardAppearance = navigationAppearance;
    navigationBar.scrollEdgeAppearance = navigationAppearance;
    UIToolbarAppearance* toolbarAppearance = [UIToolbarAppearance new];
    [toolbarAppearance configureWithOpaqueBackground];
    toolbarAppearance.backgroundColor = background;
    toolbarAppearance.shadowColor = UIColor.clearColor;
    toolbar.standardAppearance = toolbarAppearance;
    toolbar.scrollEdgeAppearance = toolbarAppearance;
    [self.navigationController setToolbarHidden:NO animated:animated];
    [self configToolBar];
//    [[[self navigationController] navigationBar] setPrefersLargeTitles:NO];
    
    [self.navigationItem setLargeTitleDisplayMode:UINavigationItemLargeTitleDisplayModeNever];
    
    __weak typeof(self) weakSelf = self;
//    static dispatch_once_t onceToken;
//    dispatch_once(&onceToken, ^{
//        if (@available(iOS 11, *)) {
//            weakSelf.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
//            CGRect sf = [self statusframe];
//            CGFloat height = sf.size.height + weakSelf.navigationController.navigationBar.frame.size.height;
//            CGFloat toolHeight = [weakSelf.navigationController toolbar].frame.size.height;
//            weakSelf.webView.scrollView.contentInset = UIEdgeInsetsMake(height, 0, toolHeight, 0);
//        }
//    });
    CGRect sf = [self statusframe];
    CGFloat toolHeight = [weakSelf.navigationController toolbar].frame.size.height + sf.size.height;
    self.upView.frame = CGRectMake(0, -toolHeight, self.view.frame.size.width, 80);
    [[NSNotificationCenter defaultCenter] addObserverForName:@"RRWebNeedReload" object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf loadData:weakSelf.currentArticle feed:weakSelf.currentFeed];
        });
    }];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saveReadingPositionForDeactivatingScene:) name:UISceneWillDeactivateNotification object:nil];
    UISplitViewController *split = self.splitViewController;
    if (split && split.viewControllers.firstObject != self.navigationController && !self.navigationItem.leftBarButtonItem) {
        self.navigationItem.leftBarButtonItem = split.displayModeButtonItem;
        self.navigationItem.leftItemsSupplementBackButton = YES;
    }
}

- (void)viewIsAppearing:(BOOL)animated
{
    [super viewIsAppearing:animated];
    if (!self.readerTransitionView) return;
    [self.view layoutIfNeeded];
    [self updateReaderPreviewForCurrentViewport];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self saveReadingPosition];
    [self captureReaderViewportIfPossible];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UISceneWillDeactivateNotification object:nil];
    self.navigationController.navigationBar.standardAppearance = self.previousNavigationAppearance;
    self.navigationController.navigationBar.scrollEdgeAppearance = self.previousNavigationScrollAppearance;
    self.navigationController.toolbar.standardAppearance = self.previousToolbarAppearance;
    self.navigationController.toolbar.scrollEdgeAppearance = self.previousToolbarScrollAppearance;
    [self setReadingChromeHidden:NO];
    [self.navigationController setToolbarHidden:NO animated:animated];
    RRReaderSetProgress((UIViewController *)(self), nil);
    [self resetToolBar];
//    [[[self navigationController] navigationBar] setPrefersLargeTitles:YES];

    
    
    #if !TARGET_OS_MACCATALYST
    self.hideNaviBar = NO;
    #endif

    [[NSNotificationCenter defaultCenter] removeObserver:self name:@"RRWebNeedReload" object:nil];
}

- (void)saveReadingPositionForDeactivatingScene:(NSNotification *)notification
{
    if (notification.object == self.viewIfLoaded.window.windowScene) [self saveReadingPosition];
}

- (void)scheduleReaderRestoreFallbackForGeneration:(NSUInteger)generation
{
    // The document has laid out, but images can still expand its height.
    // Wait briefly for a reachable saved position; cap it once rather than jumping visibly later.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.readerLoadGeneration != generation || weakSelf.readerFirstVisible) return;
        UIScrollView *scroll = weakSelf.webView.scrollView;
        CGFloat maxPosition = [weakSelf bottomOffsetForReaderScrollView:scroll] + scroll.adjustedContentInset.top;
        [weakSelf applyReadingPosition:MIN(weakSelf.savedReadingPosition, maxPosition) fallback:YES];
    });
}

- (void)showArticleWhenRestored
{
    if (self.readerFirstVisible || !self.currentArticle) return;
    self.readerFirstVisible = YES;
    self.webView.alpha = 1;
    self.webView.userInteractionEnabled = YES;
    UIView *preview = self.readerTransitionView;
    BOOL blendViewport = self.readerTransitionImage.image && !UIAccessibilityIsReduceMotionEnabled();
    self.readerTransitionView = nil;
    self.readerTransitionImage = nil;
    self.readerTransitionIndicator = nil;
    if (blendViewport) {
        [UIView animateWithDuration:0.12 animations:^{ preview.alpha = 0; }
                         completion:^(BOOL finished) { [preview removeFromSuperview]; }];
    } else {
        [preview removeFromSuperview];
    }
    PWDiagnosticsRecord(@"reader", @"first_visible", @{});
    if (self.canSaveReadingPosition && self.savedReadingPosition > 0) {
        [self.webView callAsyncJavaScript:@"window.pageswellReadingPosition?.publish()"
                               arguments:@{} inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
    }
    [self captureReaderViewportIfPossible];
}

- (void)prepareReaderLayout
{
    if (!self.articleNavigation || self.readerFirstVisible || !self.currentArticle.uuid.length) return;
    if (!self.pendingReadingRestore) {
        self.pendingReadingRestore = YES;
        PWDiagnosticsRecord(@"reader", @"html_ready", @{});
        [self scheduleReaderRestoreFallbackForGeneration:self.readerLoadGeneration];
    }
    [self restoreReadingPositionIfReady];
}

- (NSString *)readerViewportKeyForArticle:(RRFeedArticleModel *)article
{
    if (!article.uuid.length || CGRectGetWidth(self.webView.bounds) < 1 ||
        CGRectGetHeight(self.webView.bounds) < 1) return nil;
    // Include account identity: two Local accounts can subscribe to the same URL.
    NSString *accountID = RRReaderVerifiedAccountID(article);
    // Unknown identity must never reuse a viewport belonging to another Local account.
    if (!accountID.length) return nil;
    RRWebStyleModel *settings = [RRWebStyleModel currentStyle];
    NSDictionary *colors = [NSUserDefaults.standardUserDefaults objectForKey:@"style"];
    NSString *background = [colors isKindOfClass:NSDictionary.class] ? colors[@"$main-bg-color"] : @"";
    CGFloat scale = UIScreen.mainScreen.scale;
    return [NSString stringWithFormat:@"%@|%@|%.0f|%.0f|%ld|%@|%@|%ld|%ld|%.3f|%@|%@",
            accountID, article.uuid,
            round(CGRectGetWidth(self.webView.bounds) * scale),
            round(CGRectGetHeight(self.webView.bounds) * scale),
            (long)self.traitCollection.userInterfaceStyle,
            article.updateTime ? @((long long)article.updateTime.timeIntervalSince1970) : @0, background ?: @"",
            (long)settings.fontSize, (long)settings.titleFontSize, settings.lineHeight,
            settings.font ?: @"", settings.align ?: @""];
}

- (void)captureReaderViewportIfPossible
{
    if (!self.readerFirstVisible || !self.canSaveReadingPosition || !self.currentArticle.uuid.length ||
        !self.webView.window || self.pendingReadingRestore) return;
    NSString *key = [self readerViewportKeyForArticle:self.currentArticle];
    if (!key.length) return;
    UIScrollView *scroll = self.webView.scrollView;
    CGFloat position = MAX(0, scroll.contentOffset.y + scroll.adjustedContentInset.top);
    NSTimeInterval capturedAt = NSProcessInfo.processInfo.systemUptime;
    [self.webView takeSnapshotWithConfiguration:nil completionHandler:^(UIImage *image, NSError *error) {
        if (!image || error) return;
        NSDictionary *current = [RRReaderViewportCache() objectForKey:key];
        if ([current[@"captured_at"] doubleValue] > capturedAt) return;
        NSUInteger cost = (NSUInteger)(image.size.width * image.scale * image.size.height * image.scale * 4);
        [RRReaderViewportCache() setObject:@{@"image":image, @"position":@(position), @"captured_at":@(capturedAt)}
                                   forKey:key cost:cost];
    }];
}

- (void)presentReaderPreviewForArticle:(RRFeedArticleModel *)article
{
    if (!article.uuid.length || !self.webView.superview) return;
    [self.readerTransitionView removeFromSuperview];

    NSDictionary *style = [NSUserDefaults.standardUserDefaults objectForKey:@"style"];
    NSString *backgroundHex = [style isKindOfClass:NSDictionary.class] ? style[@"$main-bg-color"] : nil;
    UIColor *background = backgroundHex.length ? UIColor.hex(backgroundHex) : RRReaderCanvasColor();
    self.webView.underPageBackgroundColor = background;
    UIView *preview = [UIView new];
    preview.backgroundColor = background;
    preview.translatesAutoresizingMaskIntoConstraints = NO;
    preview.userInteractionEnabled = NO;
    [self.view insertSubview:preview aboveSubview:self.webView];
    [NSLayoutConstraint activateConstraints:@[
        [preview.topAnchor constraintEqualToAnchor:self.webView.topAnchor],
        [preview.bottomAnchor constraintEqualToAnchor:self.webView.bottomAnchor],
        [preview.leadingAnchor constraintEqualToAnchor:self.webView.leadingAnchor],
        [preview.trailingAnchor constraintEqualToAnchor:self.webView.trailingAnchor]
    ]];
    self.readerTransitionView = preview;
    self.webView.userInteractionEnabled = NO;

    UIImageView *viewport = [UIImageView new];
    viewport.contentMode = UIViewContentModeScaleToFill;
    viewport.translatesAutoresizingMaskIntoConstraints = NO;
    [preview addSubview:viewport];
    self.readerTransitionImage = viewport;

    UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    NSString *textHex = [style isKindOfClass:NSDictionary.class] ? style[@"$sub-text-color"] : nil;
    indicator.color = textHex.length ? UIColor.hex(textHex) : RRReaderMutedColor();
    indicator.accessibilityLabel = NSLocalizedString(@"reader.loading", nil);
    indicator.isAccessibilityElement = YES;
    indicator.translatesAutoresizingMaskIntoConstraints = NO;
    [preview addSubview:indicator];
    self.readerTransitionIndicator = indicator;
    self.readerTransitionWaitIsVisible = NO;
    [NSLayoutConstraint activateConstraints:@[
        [viewport.topAnchor constraintEqualToAnchor:preview.topAnchor],
        [viewport.bottomAnchor constraintEqualToAnchor:preview.bottomAnchor],
        [viewport.leadingAnchor constraintEqualToAnchor:preview.leadingAnchor],
        [viewport.trailingAnchor constraintEqualToAnchor:preview.trailingAnchor],
        [indicator.centerXAnchor constraintEqualToAnchor:preview.centerXAnchor],
        [indicator.centerYAnchor constraintEqualToAnchor:preview.centerYAnchor]
    ]];
    [self updateReaderPreviewForCurrentViewport];
    // Fast opens and cached viewports need no loading indicator.
    NSUInteger generation = self.readerLoadGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.readerLoadGeneration != generation || !weakSelf.readerTransitionView) return;
        weakSelf.readerTransitionWaitIsVisible = YES;
        [weakSelf updateReaderPreviewForCurrentViewport];
    });
    PWDiagnosticsRecord(@"reader", @"preview_visible", @{
        @"cached_viewport": @(viewport.image != nil), @"has_saved_position": @(self.savedReadingPosition > 0)
    });
}

- (void)updateReaderPreviewForCurrentViewport
{
    UIImageView *viewport = self.readerTransitionImage;
    if (!viewport) return;
    NSString *key = UIAccessibilityIsVoiceOverRunning() ? nil : [self readerViewportKeyForArticle:self.currentArticle];
    NSDictionary *cached = key.length ? [RRReaderViewportCache() objectForKey:key] : nil;
    NSNumber *position = cached[@"position"];
    UIImage *image = position && fabs(self.savedReadingPosition - position.doubleValue) <= 24 ? cached[@"image"] : nil;
    if (image && viewport.image != image) PWDiagnosticsRecord(@"reader", @"viewport_reused", @{});
    viewport.image = image;
    if (image) [self.readerTransitionIndicator stopAnimating];
    else if (self.readerTransitionWaitIsVisible && !self.readerTransitionIndicator.isAnimating) {
        [self.readerTransitionIndicator startAnimating];
        PWDiagnosticsRecord(@"reader", @"loading_indicator_visible", @{});
    }
}

- (NSString *)applyInitialReaderTypography:(NSString *)html
{
    RRWebStyleModel *settings = [RRWebStyleModel currentStyle];
    NSInteger title = MAX(16, MIN(64, settings.titleFontSize));
    NSInteger fontSize = MAX(12, MIN(42, settings.fontSize));
    double lineHeight = MAX(1.0, MIN(3.5, settings.lineHeight));
    NSString *font = [RRWebStyleModel CSSFontFamilyForIdentifier:settings.font];
    NSString *align = [@[@"left",@"right",@"center",@"justify"] containsObject:settings.align] ? settings.align : @"left";
    NSString *css = [NSString stringWithFormat:@"<style id=\"pageswell-article-typography\" data-reader-load=\"%lu\">html,body{font-family:%@!important;font-size:%ldpx!important;line-height:%.3frem!important;text-align:%@!important}.article-header h1{font-size:%ldpx}</style>", (unsigned long)self.readerLoadGeneration, font, (long)fontSize, lineHeight, align, (long)title];
    return [html stringByReplacingOccurrencesOfString:@"</head>" withString:[css stringByAppendingString:@"</head>"]];
}

- (void)restoreReadingPositionIfReady
{
    if (!self.pendingReadingRestore || !self.articleNavigation || !self.currentArticle.uuid.length) return;
    UIScrollView *scrollView = self.webView.scrollView;
    if (CGRectGetHeight(scrollView.bounds) <= 0 || scrollView.contentSize.height <= 0) return;
    CGFloat top = -scrollView.adjustedContentInset.top;
    CGFloat bottom = [self bottomOffsetForReaderScrollView:scrollView];
    // Images and typesetting can still expand content after didFinishNavigation.
    // Keep the old saved position until it is reachable, or until the user scrolls.
    if (!self.savedReaderAnchor && self.savedReadingPosition > bottom - top + 1) return;
    [self applyReadingPosition:MIN(self.savedReadingPosition, bottom - top) fallback:NO];
}

- (void)applyReadingPosition:(CGFloat)position fallback:(BOOL)fallback
{
    if (!self.pendingReadingRestore || (self.readerPositionRequestInFlight && !fallback)) return;
    void (^complete)(CGFloat, BOOL) = ^(CGFloat applied, BOOL anchorRestored) {
        self.pendingReadingRestore = NO;
        self.canSaveReadingPosition = YES;
        PWDiagnosticsRecord(@"reader", fallback ? @"restore_fallback" : @"position_restored", @{
            @"has_saved_position": @(self.savedReadingPosition > 0),
            @"requested_points": @(lround(self.savedReadingPosition)),
            @"applied_points": @(lround(applied)),
            @"anchor_restored": @(anchorRestored)
        });
        [self showArticleWhenRestored];
    };
    UIScrollView *scroll = self.webView.scrollView;
    if (self.savedReadingPosition == 0) {
        self.pendingReadingRestore = NO;
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x, -scroll.adjustedContentInset.top) animated:NO];
        complete(0, NO);
        return;
    }

    self.readerPositionRequestInFlight = YES;
    NSUInteger generation = self.readerLoadGeneration;
    CGFloat scale = scroll.zoomScale > 0 ? scroll.zoomScale : 1;
    NSString *script = @"return await window.pageswellReadingPosition?.restore(position, anchor, waitForImages);";
    [self.webView callAsyncJavaScript:script
                           arguments:@{@"position": @(position / scale), @"anchor": self.savedReaderAnchor ?: NSNull.null,
                                       @"waitForImages": @(!fallback)}
                             inFrame:nil
                      inContentWorld:WKContentWorld.defaultClientWorld
                   completionHandler:^(id result, NSError *error) {
        if (self.readerLoadGeneration != generation || !self.pendingReadingRestore) return;
        self.readerPositionRequestInFlight = NO;
        if ([result isKindOfClass:NSDictionary.class]) {
            CGFloat applied = [result[@"position"] doubleValue] * scale;
            BOOL anchorRestored = [result[@"usedAnchor"] boolValue];
            if (fallback || anchorRestored || fabs(applied - self.savedReadingPosition) <= 2) complete(applied, anchorRestored);
        } else if (fallback) {
            PWDiagnosticsRecord(@"reader", @"restore_failed", @{@"error_code": @(error.code)});
            [scroll setContentOffset:CGPointMake(scroll.contentOffset.x, position - scroll.adjustedContentInset.top) animated:NO];
            complete(position, NO);
        }
    }];
}

- (void)saveReadingPosition
{
    if (self.canSaveReadingPosition && !self.readerNumericPositionBlocked) {
        UIScrollView *scrollView = self.webView.scrollView;
        UIEdgeInsets inset = scrollView.adjustedContentInset;
        CGFloat maxPosition = MAX(0, scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds) + inset.top + inset.bottom);
        CGFloat position = MIN(maxPosition, MAX(0, scrollView.contentOffset.y + inset.top));
        if (![RRFeedAction recordArticle:self.currentArticle.uuid position:position]) {
            self.readerNumericPositionBlocked = YES;
            RRReaderShowFeedback(self, NSLocalizedString(@"reader.numeric-storage-unavailable",nil));
        }
    }
}

- (void)resetToolBar
{
    self.navigationController.toolbar.hidden = NO;
}

- (void)configToolBar
{
    if (self.showToolbar) {
        self.navigationController.toolbar.hidden = NO;
    }
    else {
        self.navigationController.toolbar.hidden = YES;
        [[self.webView scrollView] setContentInset:({
            UIEdgeInsets i = self.webView.scrollView.contentInset;
            i.bottom = 0;
            i;
        })];
//        [[self.webView scrollView] setScrollIndicatorInsets:({
//            UIEdgeInsets i = self.webView.scrollView.scrollIndicatorInsets;
//            i.bottom = 0;
//            i;
//        })];
    }
}

- (UIBarButtonItem*)fixedItem
{
    UIBarButtonItem* b = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    return b;
}

- (NSArray*)barItems
{
    NSMutableArray *items = [NSMutableArray array];
    if (self.currentArticle && self.nextFeed && self.nextArticle && self.nextFeed(self.currentArticle)) {
        UIBarButtonItem *next = [[UIBarButtonItem alloc] initWithImage:RRReaderSymbol(@"chevron.down", 14) style:UIBarButtonItemStylePlain target:self action:@selector(loadNext)];
        next.accessibilityLabel = NSLocalizedString(@"reader.next-article-2", nil);
        [items addObject:next];
    }
    if ([RRFeedArticleModel webURLForLink:self.currentArticle.link]) {
        UIBarButtonItem *reader = [[UIBarButtonItem alloc] initWithImage:RRReaderSymbol(@"text.page", 14) style:UIBarButtonItemStylePlain target:self action:@selector(openReaderView)];
        reader.accessibilityLabel = NSLocalizedString(@"reader.open-in-safari-reader", nil);
        if (items.count) [items addObject:[self fixedItem]];
        [items addObject:reader];
    }
    return items;
}

- (void)mvp_configOther
{
//    __weak typeof(self) weakSelf = self;
    [self.presenter mvp_bindBlock:^(RRWebView* view, id value) {
        dispatch_async(dispatch_get_main_queue(), ^{
            view.articleLiked = [value boolValue];
            [view reloadItems];
        });
    } keypath:@"articleLiked"];
    
    [self.presenter mvp_bindBlock:^(RRWebView* view, id value) {
        dispatch_async(dispatch_get_main_queue(), ^{
            view.articleReadLatered = [value boolValue];
            [view reloadItems];
        });
    } keypath:@"articleReadLaterd"];
}

- (void)reloadItems
{
    NSMutableArray* items = [NSMutableArray array];
    [items addObjectsFromArray:[self likedItem]];
    [items addObject:[self fixedItem]];
    [items addObjectsFromArray:[self readerLaterItem]];
    [items addObject:[self fixedItem]];
    [items addObjectsFromArray:[self barItems]];
    for (UIBarButtonItem *item in items) RRReaderHideSharedBarBackground(item);
    [self setToolbarItems:items animated:NO];
    self.navigationController.toolbar.tintColor = RRReaderAccentColor();
}

- (NSArray*)readerLaterItem
{
    __weak typeof(self) weakSelf = self;
    BOOL hasModel = [[weakSelf.presenter mvp_valueWithSelectorName:@"hasModel"] boolValue];
    if (!hasModel) {
        return @[];
    }
    NSMutableArray* result = [NSMutableArray array];
    if (self.articleReadLatered) {
        UIBarButtonItem* favItem = [self mvp_buttonItemWithActionName:@"cancelReadLater" title:NSLocalizedString(@"reader.remove-from-read-later-2", nil)];
        favItem.image = RRReaderSymbol(@"bookmark.fill", 14);
        [result addObject:favItem];
    }
    else {
        UIBarButtonItem* favItem = [self mvp_buttonItemWithActionName:@"readLater" title:NSLocalizedString(@"reader.read-later", nil)];
        favItem.image = RRReaderSymbol(@"bookmark", 14);
        [result addObject:favItem];
    }
    return result;
}

- (void)switchReadlater
{
    if (self.articleReadLatered) {
        [self.presenter mvp_runAction:@"cancelReadLater"];
    }
    else {
        [self.presenter mvp_runAction:@"readLater"];
    }
    [self reloadItems];
}

- (NSArray*)likedItem
{
    __weak typeof(self) weakSelf = self;
    BOOL hasModel = [[weakSelf.presenter mvp_valueWithSelectorName:@"hasModel"] boolValue];
    if (!hasModel) {
        return @[];
    }
    NSMutableArray* result = [NSMutableArray array];
    if (self.articleLiked) {
        UIBarButtonItem* favItem = [self mvp_buttonItemWithActionName:@"unfavIt" title:NSLocalizedString(@"reader.unstar", nil)];
        favItem.image = RRReaderSymbol(@"star.fill", 14);
        [result addObject:favItem];
    }
    else {
        UIBarButtonItem* favItem = [self mvp_buttonItemWithActionName:@"favIt" title:NSLocalizedString(@"reader.star", nil)];
        favItem.image = RRReaderSymbol(@"star", 14);
        [result addObject:favItem];
    }
    return result;
}

- (void)switchFavorite
{
    if (self.articleLiked) {
        [self.presenter mvp_runAction:@"unfavIt"];
    }
    else {
        [self.presenter mvp_runAction:@"favIt"];
    }
    [self reloadItems];
}


- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
//    ////NSLog(@"1 %@",navigationAction.request.URL.absoluteString);
    NSString* url = navigationAction.request.URL.absoluteString;
    if (self.readerArticleDocument) {
        NSURL *address = navigationAction.request.URL;
        BOOL userLink = navigationAction.navigationType == WKNavigationTypeLinkActivated && navigationAction.sourceFrame.isMainFrame;
        if (userLink && [url isEqualToString:@"reader-action://original"]) {
            decisionHandler(WKNavigationActionPolicyCancel); [self openOriginalPage]; return;
        }
        if (userLink && PWReaderHTTPURL(address)) {
            decisionHandler(WKNavigationActionPolicyCancel); [self openURLWithSafari:url]; return;
        }
        NSURL *root = NSBundle.mainBundle.resourceURL;
        BOOL localDocument = [address isEqual:root] || ([address.path isEqual:root.path] && address.isFileURL) || [url isEqualToString:@"about:blank"];
        BOOL fragment = address.fragment.length && address.isFileURL && [address.path isEqual:root.path];
        decisionHandler((localDocument && navigationAction.targetFrame.isMainFrame && navigationAction.navigationType == WKNavigationTypeOther) || (userLink && fragment) ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
        return;
    }
    if ([url isEqualToString:@"reader-action://original"]) {
        decisionHandler(WKNavigationActionPolicyCancel);
        if (navigationAction.navigationType == WKNavigationTypeLinkActivated) [self openOriginalPage];
        return;
    }
    if (![self.originURL isEqualToString:url]) {
        
        if (navigationAction.navigationType == WKNavigationTypeLinkActivated) {
            if (self.isSub) {
                 decisionHandler(WKNavigationActionPolicyAllow);
            }
            else {
                [self openURL:url];
                decisionHandler(WKNavigationActionPolicyCancel);
            }
        }
        else {
            decisionHandler(WKNavigationActionPolicyAllow);
        }
    }
    else {
        decisionHandler(WKNavigationActionPolicyAllow);
    }
}
    
- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler
{
//    ////NSLog(@"2 %@",navigationResponse.response.URL.absoluteString);
//    ////NSLog(@"%@",navigationResponse.response);
//    ////NSLog(@"%@",navigationResponse.response.MIMEType);
//    ////NSLog(@"%@",navigationResponse.response.textEncodingName);
    
    if ([navigationResponse.response.MIMEType rangeOfString:@"xml"].location != NSNotFound || [navigationResponse.response.MIMEType rangeOfString:@"rss"].location != NSNotFound || [navigationResponse.response.MIMEType rangeOfString:@"atom"].location != NSNotFound) {
        
        dispatch_async(dispatch_get_main_queue(), ^{
//            [self hudDismiss];
//            [self mvp_popViewController:nil];
            self.openedFeed = YES;
            [self loadFeed:navigationResponse.response.URL.absoluteString];
        });
        decisionHandler(WKNavigationResponsePolicyCancel);
        
    }
    else {
        decisionHandler(WKNavigationResponsePolicyAllow);
    }
    
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures
{
    NSString* html = navigationAction.request.URL.absoluteString;
    if (self.readerArticleDocument) {
        if (navigationAction.navigationType == WKNavigationTypeLinkActivated && navigationAction.sourceFrame.isMainFrame && PWReaderHTTPURL(navigationAction.request.URL)) [self openURLWithSafari:html];
        return nil;
    }
    [self openURL:html];
    return nil;
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation
{
//    [self hudWait:@"加载中"];
 

}

- (void)handleReaderNavigationFailure:(WKNavigation *)navigation error:(NSError *)error
{
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) return;
    if (self.currentArticle && navigation != self.articleNavigation) return;
    if (navigation && navigation == self.articleNavigation) {
        self.pendingReadingRestore = NO;
        self.canSaveReadingPosition = NO;
        PWDiagnosticsRecord(@"reader", @"load_failed", @{ @"error_code": @(error.code) });
        [self showArticleWhenRestored];
    }
    RRReaderSetProgress((UIViewController *)(self), nil);
    if (self.viewIfLoaded.window) RRReaderShowFeedback(self, NSLocalizedString(@"reader.couldnt-load-try-again", nil));
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self handleReaderNavigationFailure:navigation error:error];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self handleReaderNavigationFailure:navigation error:error];
}

- (NSString*)cutString:(NSString*)str
{
    if ([UIDevice currentDevice].iPad()) {
        return str;
    }
    if (str.length < 24) {
        return str;
    }
    return [NSString stringWithFormat:@"%@...",[str substringToIndex:24] ];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation
{
    __weak typeof(self) weakSelf = self;
//    if (@available(iOS 11, *)) {
//        weakSelf.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
//        CGFloat height = [UIApplication sharedApplication].statusBarFrame.size.height + weakSelf.navigationController.navigationBar.frame.size.height;
//        CGFloat toolHeight = [weakSelf.navigationController toolbar].frame.size.height;
//        weakSelf.webView.scrollView.contentInset = UIEdgeInsetsMake(height, 0, toolHeight, 0);
//    }
    
    if (navigation && navigation == self.articleNavigation && self.currentArticle.uuid.length) {
        [self prepareReaderLayout];
    }

    RRReaderSetProgress((UIViewController *)(self), nil);
    
//    if(0){
    
//    }
//    __weak typeof(self) weakSelf = self;
    [webView evaluateJavaScript:@"document.title;" completionHandler:^(id _Nullable title, NSError * _Nullable error) {
        if (weakSelf.currentArticle && navigation != weakSelf.articleNavigation) return;
        weakSelf.title = weakSelf.currentArticle ? @"" : title;
    }];
    
//    ////NSLog(@"%f",webView.scrollView.contentSize.height);
    [webView evaluateJavaScript:@"document.body.scrollHeight" completionHandler:^(id _Nullable h, NSError * _Nullable error) {
        if (weakSelf.currentArticle && navigation != weakSelf.articleNavigation) return;
//        ////NSLog(@"%@",h);
        weakSelf.downView.frame = ({
            CGRect r = weakSelf.downView.frame;
            r.origin.y = [h doubleValue] < [webView frame].size.height ? [webView frame].size.height - 30 : [h doubleValue] + 50;
            r;
        });
        
        // RRTODOIt:非订阅源打开情况，关闭上下翻文章的功能
        if (!weakSelf.currentArticle || !weakSelf.currentFeed) {
            
        }
        else {
            weakSelf.canDragPage = YES;
            if (weakSelf.lastFeed && weakSelf.lastArticle) {
                RRFeedArticleModel* m = weakSelf.lastArticle(weakSelf.currentArticle);
                MWFeedInfo* feed = weakSelf.lastFeed(weakSelf.currentArticle);
//                ////NSLog(@"1 %@ %@",m,feed);
                if (m && feed) {
                    [weakSelf setUpViewText:[NSString stringWithFormat:@"%@\n%@",[weakSelf cutString:m.title],feed.title]];
                    [RRFeedAction preloadImages:m.uuid];
                }
                else {
                    [weakSelf setUpViewText:NSLocalizedString(@"reader.no-more-articles", nil)];
                }
            }
            else {
                [weakSelf setUpViewText:@""];
            }
            if (weakSelf.nextFeed && weakSelf.nextArticle) {
                RRFeedArticleModel* m = weakSelf.nextArticle(weakSelf.currentArticle);
                MWFeedInfo* feed = weakSelf.nextFeed(weakSelf.currentArticle);
//                ////NSLog(@"2 %@ %@",m,feed);
                if (m && feed) {
                    [weakSelf setDownViewText:[NSString stringWithFormat:@"%@\n%@",[weakSelf cutString:m.title],feed.title]];
                    [RRFeedAction preloadImages:m.uuid];
                }
                else {
                    [weakSelf setDownViewText:NSLocalizedString(@"reader.no-more-articles", nil)];
                }
            }
            else {
                [weakSelf setDownViewText:@""];
            }
        }
    }];
   
}

- (void)resetDownView
{
    __weak typeof(self) weakSelf = self;
    [self.webView evaluateJavaScript:@"document.body.scrollHeight" completionHandler:^(id _Nullable h, NSError * _Nullable error) {
//        //NSLog(@"**()@%@",h);
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.downView.frame = ({
                CGRect r = weakSelf.downView.frame;
                r.origin.y = [h doubleValue];
                r;
            });
        });
    }];
}

- (void)setCanDragPage:(BOOL)canDragPage
{
    if ([self isVoiceoverRunning]) {
        _canDragPage = NO;
    }
    else {
        _canDragPage = canDragPage;
    }
    if (canDragPage) {
        [self.downView setAlpha:0];
        [self.upView setAlpha:0];
    }
    else {
        [self.downView setAlpha:0];
        [self.upView setAlpha:0];
    }
}

- (void)openURLWithSafari:(NSString*)url
{
    if ([url hasPrefix:@"http"]) {
        __weak typeof(self) weakSelf = self;
        NSURLSessionConfiguration* c = [NSURLSessionConfiguration defaultSessionConfiguration];
        NSURLSession* s = [NSURLSession sessionWithConfiguration:c];
        NSURLSessionDataTask* d = [s dataTaskWithURL:[NSURL URLWithString:url] completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
            if ([response.MIMEType rangeOfString:@"xml"].location != NSNotFound || [response.MIMEType rangeOfString:@"rss"].location != NSNotFound || [response.MIMEType rangeOfString:@"atom"].location != NSNotFound ) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf loadFeed:url];
                    [weakSelf mvp_dismissViewControllerAnimated:YES completion:^{
                        
                    }];
                });
            }
            else {
                
            }
        }];
        [d resume];
    }

    if ([url hasPrefix:@"http"]) {
        RRSafariViewController* ss = [[RRSafariViewController alloc] initWithURL:[NSURL URLWithString:url]];
        [self mvp_presentViewController:ss animated:YES completion:nil];
    }
    else {
        NSURL * u = [NSURL URLWithString:url];
        if ([[UIApplication sharedApplication] canOpenURL:u]) {
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL success) {
                
            }];
        }
    }
}

- (void)openOriginalPage
{
    [self openArticlePageInReaderMode:NO];
}

- (void)openReaderView
{
    [self openArticlePageInReaderMode:YES];
}

- (void)openArticlePageInReaderMode:(BOOL)readerMode
{
    NSURL *url = [RRFeedArticleModel webURLForLink:self.currentArticle.link];
    if (!url || self.presentedViewController) return;
    SFSafariViewControllerConfiguration *configuration = [[SFSafariViewControllerConfiguration alloc] init];
    configuration.entersReaderIfAvailable = readerMode;
    RRSafariViewController *browser = [[RRSafariViewController alloc] initWithURL:url configuration:configuration];
    [self presentViewController:browser animated:YES completion:nil];
}

- (void)openURL:(NSString*)url
{
    if ([url hasPrefix:@"innerweb"]) {
        url = [url substringFromIndex:8];
        id vc = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":url,@"sub":@(1)}];
//        TODOFIX
        [self mvp_pushViewController:vc];
        return;
    }
    if ([url hasPrefix:@"inner"]) {
        url = [url substringFromIndex:5];
//        id vc = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":url,@"sub":@(1)}];
//        [self mvp_pushViewController:vc];
        //TODOFIX
 
        id vc = [[RRFeedLoader sharedLoader] feedItem:url errorBlock:^(NSError * _Nonnull error) {
            
        } cancelBlock:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                RRReaderSetProgress((UIViewController *)(self), nil);
            });
        } finishBlock:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                RRReaderSetProgress((UIViewController *)(self), nil);
            });
        }];
        [self mvp_pushViewController:vc];
        return;
    }
    else if([url hasPrefix:@"safari"])
    {
        [self openURLWithSafari:[url substringFromIndex:6]];
    }
    else {
//        id vc = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":url,@"sub":@(1)}];
//        [self mvp_pushViewController:vc];
        [self openURLWithSafari:url];
        return;
    }
    
  
}

- (BOOL)navigationShouldPopOnBackButton
{
//    BOOL isTrait = [[NSUserDefaults standardUserDefaults] boolForKey:@"RRSplit"];
//    if (self.splitViewController && !isTrait) {
////        //NSLog(@"123123");
//    }
//
    if (self.webView.backForwardList.backItem) {
        [self.webView goBack];
//        [self addCloseBtn];
        return NO;
    }
    return YES;
}

- (void)addCloseBtn
{
    UIButton* btn = [[UIButton alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
    [btn setImage:[UIImage imageNamed:@"Chevron"] forState:UIControlStateNormal];
    [btn setTitle:NSLocalizedString(@"reader.back", nil) forState:UIControlStateNormal];
    btn.cas_styleClass = @"RRBackBtn";
    UIBarButtonItem* ff = [[UIBarButtonItem alloc] initWithCustomView:btn];
    
    UIBarButtonItem* b = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"reader.close", nil) style:UIBarButtonItemStylePlain target:self action:@selector(closePage)];
    self.navigationItem.leftBarButtonItems = @[ff,b];
}

- (void)backOrClose
{
    if ([self navigationShouldPopOnBackButton]) {
        [self mvp_popViewController:nil];
    }
}

- (void)closePage
{
    [self mvp_popViewController:nil];
}


- (void)dealloc
{
    //NSLog(@"%s",__func__);
}

- (void)loadFeed:(NSString*)url
{
    __weak typeof(self) weakself = self;
    id vc = [[RRFeedLoader sharedLoader] feedItem:url errorBlock:^(NSError * _Nonnull error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RRReaderShowFeedback(weakself, error.localizedDescription);
        });
    } finishBlock:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            RRReaderSetProgress((UIViewController *)(weakself), nil);
        });
    }];
    if (vc) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.splitViewController) {
                BOOL split = [[NSUserDefaults standardUserDefaults] boolForKey:@"RRSplit"];
                if (@available(iOS 13.0, *)) {
                       UIView* view = [(UIViewController*)self.view view];
                       SceneDelegate* sceneDelegate = (SceneDelegate*)view.window.windowScene.delegate;
                       split =  sceneDelegate.isSplit;
                  } else {
                      
                  }
                if (split) {
                    [self mvp_pushViewController:vc];
                }
                else {
                    id vv = [[self.splitViewController viewControllers] firstObject];
                    if ([vv isKindOfClass:[UINavigationController class]]) {
                        UINavigationController* nvc = vv;
                        [nvc pushViewController:vc animated:YES];
                    }
                    else {
                        UI_Alert()
                        .titled(NSLocalizedString(@"reader.an-unexpected-error-occurred-you-can-send-a-screenshot-to-the-de", nil))
                        .cancel(NSLocalizedString(@"reader.close", nil), ^(UIAlertAction * _Nonnull action) {
                            
                        })
                        .show(self);
                    }
                }
            }
            else {
                [self mvp_pushViewController:vc];
            }
        });
    }
}

- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completionHandler
{
    if (self.readerArticleDocument && frame.isMainFrame && [message hasPrefix:@"openimage:"]) {
        NSString *indexString = [message substringFromIndex:10];
        NSScanner *scanner = [NSScanner scannerWithString:indexString];
        NSInteger idx = -1;
        if ([scanner scanInteger:&idx] && scanner.isAtEnd && idx >= 0 && idx < 10000) {
            NSUInteger generation = self.readerLoadGeneration;
            __weak typeof(self) weakSelf = self;
            [webView evaluateJavaScript:@"images" completionHandler:^(id x, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (error || !weakSelf.readerArticleDocument || generation != weakSelf.readerLoadGeneration || ![x isKindOfClass:NSArray.class] || (NSUInteger)idx >= [x count] || [x count] > 10000) return;
                    NSMutableArray *valid = [NSMutableArray new]; NSUInteger selected = NSNotFound;
                    for (NSUInteger i=0; i<[x count]; i++) {
                        id entry=x[i]; if (![entry isKindOfClass:NSString.class]) continue;
                        NSString *value=entry; NSURL *u=[NSURL URLWithString:[value hasPrefix:@"inner"] ? [value substringFromIndex:5] : value];
                        if (!PWReaderHTTPURL(u)) continue;
                        if (i==(NSUInteger)idx) selected=valid.count;
                        [valid addObject:value];
                    }
                    if (selected != NSNotFound) [weakSelf showImage:valid index:selected];
                });
            }];
        }
    } else if (!self.readerArticleDocument && frame.isMainFrame && ![message hasPrefix:@"openimage:"]) {
        UI_Alert().descripted(message).cancel(NSLocalizedString(@"reader.confirm", nil), ^(UIAlertAction *action) {}).show(self);
    }
    completionHandler();
}


@synthesize lastArticle = _lastArticle;
@synthesize lastFeed = _lastFeed;
@synthesize nextFeed = _nextFeed;
@synthesize nextArticle = _nextArticle;


- (NSMutableArray *)showImage
{
    if (!_showImage) {
        _showImage = [[NSMutableArray alloc] init];
    }
    return _showImage;
}

- (NSMutableArray *)tumblrImage
{
    if (!_tumblrImage) {
        _tumblrImage = [[NSMutableArray alloc] init];
    }
    return _tumblrImage;
}

- (void)showImage:(NSArray*)imgs index:(NSUInteger)idx
{
    //    ////NSLog(@"%@",imgs);
    if (idx >= imgs.count || imgs.count == 0) {
        return;
    }
    
    [self.showImage removeAllObjects];
    [self.tumblrImage removeAllObjects];
    
    NSArray* temp =
    imgs.filter(^BOOL(id  _Nonnull x) {
        return [x isKindOfClass:[NSString class]];
    });
    
    [self.tumblrImage addObjectsFromArray:temp.map(^id _Nonnull(NSString* url) {
//        url = [@"thumb" stringByAppendingString:url];
        NSURL *original = [NSURL URLWithString:[url hasPrefix:@"inner"] ? [url substringFromIndex:5] : url];
        UIImage *cached = RRReaderCachedImageForURL(original);
        return cached ? [MWPhoto photoWithImage:cached] : [MWPhoto photoWithURL:original];
    })];
    
    [self.showImage addObjectsFromArray:temp.map(^id _Nonnull(NSString* url) {
        //NSLog(@"%@",url);
        NSURL *original = [NSURL URLWithString:[url hasPrefix:@"inner"] ? [url substringFromIndex:5] : url];
        UIImage *cached = RRReaderCachedImageForURL(original);
        return cached ? [MWPhoto photoWithImage:cached] : [MWPhoto photoWithURL:original];
    })];
    
    RRPhotoBrowser *browser = [[RRPhotoBrowser alloc] initWithDelegate:self];
    
    // Set options
    browser.displayActionButton = YES; // Show action button to allow sharing, copying, etc (defaults to YES)
    browser.displayNavArrows = YES; // Whether to display left and right nav arrows on toolbar (defaults to NO)
    browser.displaySelectionButtons = NO; // Whether selection buttons are shown on each image (defaults to NO)
    browser.zoomPhotosToFill = YES; // Images that almost fill the screen will be initially zoomed to fill (defaults to YES)
    browser.alwaysShowControls = NO; // Allows to control whether the bars and controls are always visible or whether they fade away to show the photo full (defaults to NO)
    browser.enableGrid = YES; // Whether to allow the viewing of all the photo thumbnails on a grid (defaults to YES)
    browser.startOnGrid = NO; // Whether to start on the grid of thumbnails instead of the first photo (defaults to NO)
    
    browser.autoPlayOnAppear = NO; // Auto-play first video
    
    // Customise selection images to change colours if required
    browser.customImageSelectedIconName = @"ImageSelected.png";
    browser.customImageSelectedSmallIconName = @"ImageSelectedSmall.png";
    
    // Optionally set the current visible photo before displaying
//    [browser setCurrentPhotoIndex:idx];
    
    // Present
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPhone) {
//        [self.navigationController pushViewController:browser animated:YES];
        [self mvp_pushViewController:browser];
    }
    else{
        UINavigationController* n = [[UINavigationController alloc] initWithRootViewController:browser];
        [self.navigationController.splitViewController presentViewController:n animated:YES completion:nil];
    }
    
    // Manipulate
    //    [browser showNextPhotoAnimated:YES];
    [browser showPreviousPhotoAnimated:YES];
    [browser setCurrentPhotoIndex:idx];
}


- (NSUInteger)numberOfPhotosInPhotoBrowser:(MWPhotoBrowser *)photoBrowser {
    return self.showImage.count;
}

- (id <MWPhoto>)photoBrowser:(MWPhotoBrowser *)photoBrowser photoAtIndex:(NSUInteger)index {
    if (index < self.showImage.count) {
        return [self.showImage objectAtIndex:index];
    }
    return nil;
}



- (id<MWPhoto>)photoBrowser:(MWPhotoBrowser *)photoBrowser thumbPhotoAtIndex:(NSUInteger)index
{
    if (index < self.tumblrImage.count) {
        return [self.tumblrImage objectAtIndex:index];
    }
    return nil;
}

- (void)exportPic
{
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("Pageswell.ImageExport", DISPATCH_QUEUE_SERIAL); });
    __weak typeof(self) weakSelf = self;
    RRReaderSetProgress(self, NSLocalizedString(@"reader.preparing-the-file", nil));
    [self.webView screenSnapshotNeedMask:NO addMaskAfterBlock:^{
        
    } finishBlock:^(UIImage *snapShotImage) {
        dispatch_async(q, ^{
            NSData* d = UIImageJPEGRepresentation(snapShotImage, 1.0);
            NSString* file = [[[UIApplication sharedApplication].doucumentDictionary() URLByAppendingPathComponent:@"export_img.jpg"] path];
            BOOL result = [d writeToFile:file atomically:NO];
            if (!result) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderShowFeedback(weakSelf, NSLocalizedString(@"reader.couldnt-save-the-file", nil));
                });
            }
            else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RRReaderSetProgress(weakSelf, nil);
                    NSDictionary* t = @{
                                        @"file":file,
                                        @"sender":weakSelf.navigationItem.rightBarButtonItems.firstObject ?: NSNull.null
                                        };
                    [weakSelf.presenter mvp_runAction:@"shareFile:" value:t];
                });
            }
        });
    }];
}

- (void)exportPDF
{
    __weak typeof(self) weakSelf = self;
    RRReaderSetProgress(self, NSLocalizedString(@"reader.preparing-the-file", nil));
    dispatch_async(dispatch_get_main_queue(), ^{
        RRWebView *reader = weakSelf;
        if (!reader.viewIfLoaded.window) return;
        [(RRWebPresenter *)reader.presenter sharePDFData:[reader.webView PDFData]
                                                 title:reader.currentArticle.title
                                                sender:reader.navigationItem.rightBarButtonItems.firstObject];
    });
}

- (void)exportEmail
{
    if (![MFMailComposeViewController canSendMail]) {
        RRReaderShowFeedback(self, NSLocalizedString(@"reader.no-mail-account", nil));
        return;
    }
    __weak typeof(self) weakSelf = self;
    [weakSelf.webView emailString:^(NSString * _Nonnull x) {
        UI_Alert()
        .titled(NSLocalizedString(@"reader.use-readers-formatting-in-the-email", nil))
        .recommend(NSLocalizedString(@"reader.use-formatting", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            [weakSelf emailString:x useCss:YES];
        })
        .action(NSLocalizedString(@"reader.skip-formatting", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
            [weakSelf emailString:x useCss:NO];
        })
        .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
            
        })
        .show(weakSelf);
    }];
}

- (void)emailString:(NSString*)str useCss:(BOOL)useCss
{
    MFMailComposeViewController* c = [[MFMailComposeViewController alloc] init];
    if (!c) {
        // 在设备还没有添加邮件账户的时候mailViewController为空，
        // 下面的present view controller会导致程序崩溃，这里要作出判断
        RRReaderShowFeedback(self, NSLocalizedString(@"reader.no-mail-account", nil));
        return;
    }
    c.mailComposeDelegate = self;
    [c setSubject:self.currentArticle.title ?: @""];
    if (useCss) {
        NSString* cssFile = [[NSBundle mainBundle] pathForResource:@"style1" ofType:@"css"];
        NSString* cssFileContent = [[NSString alloc] initWithContentsOfFile:cssFile encoding:NSUTF8StringEncoding error:nil];
        NSString* cssStyle = [[NSString alloc] initWithFormat:@"<style>%@</style>",cssFileContent];
        str = [str stringByReplacingOccurrencesOfString:@"<link rel=\"stylesheet\" href=\"style1.css\" type=\"text/css\">" withString:cssStyle];
    }
    [c setMessageBody:str isHTML:YES];
    [self presentViewController:c animated:YES completion:nil];
}

- (void)mailComposeController:(MFMailComposeViewController *)controller didFinishWithResult:(MFMailComposeResult)result error:(NSError *)error
{
    NSString *message = nil;
    switch (result) {
        case MFMailComposeResultSent:
            message = NSLocalizedString(@"reader.email-sent", nil);
            break;
        case MFMailComposeResultSaved:
            message = NSLocalizedString(@"reader.email-draft-saved", nil);
            break;
        case MFMailComposeResultFailed:
            message = error.localizedDescription ?: NSLocalizedString(@"reader.couldnt-send-email", nil);
            break;
        case MFMailComposeResultCancelled:
            break;
    }
    [controller dismissViewControllerAnimated:YES completion:^{
        if (message) RRReaderShowFeedback(self, message);
    }];
}

- (BOOL)isVoiceoverRunning
{
    return self.voiceover;
}


@end
