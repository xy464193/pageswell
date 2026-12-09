//
//  RRFeedPresenter.m
//  rework-reader
//
//  Created by 张超 on 2019/2/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRReaderPresentation.h"
#import "RRFeedPresenter.h"
#import "RRFeedInfoInputer.h"
#import "RRFeedInfoModel.h"
#import "RRFeedArticleModel.h"
#import "RRFeedLoader.h"
@import DateTools;
//@import Fork_MWFeedParser;
#import "NSString+HTML.h"
#import "MWFeedItem.h"
#import "MWFeedInfo.h"
#import "RRCoreDataModel.h"
#import "RPDataManager.h"
@import ui_base;
#import "RRProvideDataProtocol.h"
@import oc_string;
@import oc_base;
#import "RRFeedAction.h"
@import RegexKitLite;
#import "AppleAPIHelper.h"
#import "RRExtraViewController.h"
#import "SceneDelegate.h"

@interface RRFeedPresenter ()
{
    
}
@property (nonatomic, strong) RRFeedInfoInputer* inputer;
@property (nonatomic, weak) RRFeedInfoModel* directOpenSwitch;
@property (nonatomic, weak) RRFeedInfoModel* tllSwitch;
@property (nonatomic, assign) CGFloat count;
@property (nonatomic, assign) CGFloat allWords;
@property (nonatomic, assign) CGFloat allImgs;
@property (nonatomic, assign) BOOL canceled;
@property (nonatomic, strong) MWFeedInfo* feedInfo;
@property (nonatomic, strong) NSString* ttl;

@property (nonatomic, assign) BOOL cancelFeed;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL feedError;

@end

@implementation RRFeedPresenter

- (RRFeedInfoInputer *)inputer
{
    if (!_inputer) {
        _inputer = [[RRFeedInfoInputer alloc] init];
    }
    return _inputer;
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    self.count = 0;
    self.allWords = 0;
    self.canceled = NO;
    self.feedError = YES;
    self.finished = NO;
//    self.cancelFeed = YES;
}

- (id)mvp_inputerWithOutput:(id<MVPOutputProtocol>)output
{
    return self.inputer;
}

- (void)loadError:(NSError *)error
{
//    self.feedError = YES;
    NSLog(@"%@",error);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RRReaderShowFeedback((UIViewController *)(self.view), [error localizedDescription]);
    });
}

- (NSNumber*)canFeed
{
    return @(!self.feedError);
}

- (void)loadData:(id)data
{
    if (self.canceled) {
        return;
    }
    id<MVPOutputProtocol> output = self.inputer.outputer;
    self.inputer.outputer = nil;
    [self appendPreviewData:data];
    self.inputer.outputer = output;
}

- (void)appendPreviewData:(id)data
{
    
    RRFeedInfoModel* (^ model)(NSString*,NSString*,NSString*) = ^(NSString* t,NSString* k,NSString* v){
      
        RRFeedInfoModel* model = [[RRFeedInfoModel alloc] init];
        model.title = t;
        model.key = k;
        model.value = v;
        model.origin_value = v;
        return model;
    };
    
    if ([data isKindOfClass:[MWFeedInfo class]]) {
        MWFeedInfo* info = data;
        self.feedInfo = info;
        self.title = info.title;
        self.feedError = NO;
       
        self.cancelFeed = [self existingLocalFeed] != nil;
        
        if (info.title && info.title.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.name", nil),@"title",info.title)];
        }
        
        if (info.summary && info.summary.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.summary", nil),@"summary",info.summary)];
        }
       
        if (info.link && info.link.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.website", nil),@"link",info.link)];
        }
        
        if (info.url && info.url.absoluteString.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.rss-address", nil),@"url",[info.url absoluteString])];
        }
        
        if (info.language && info.language.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.language", nil),@"language",info.language)];
        }
        
        if (info.pubDate || info.lastBuildDate) {
            NSDate* d = info.pubDate ? info.pubDate : info.lastBuildDate;
            RRFeedInfoModel* m = model(NSLocalizedString(@"reader.last-updated", nil),@"updateDate",[NSString stringWithFormat:@"%@ · %@",[d timeAgoSinceNow],[[RRFeedLoader sharedLoader].shortDateFormatter stringFromDate:d]]);
            [self.inputer mvp_addModel:m];
            m.origin_value = d;
        }
        
        if (info.copyright && info.copyright.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.copyright", nil),@"copyright",info.copyright)];
        }
        
        if (info.managingEditor && info.managingEditor.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.contact-email", nil),@"managingEditor",info.managingEditor)];
        }
        
        if (info.generator && info.generator.length > 0) {
            [self.inputer mvp_addModel:model(NSLocalizedString(@"reader.generator", nil),@"generator",info.generator)];
        }
        
        if (info.ttl) {
            RRFeedInfoModel* m2 = model(NSLocalizedString(@"reader.respect-the-feeds-cache-interval", nil),@"usettl",[NSString stringWithFormat:NSLocalizedString(@"reader.this-feed-has-a-minute-cache-interval-when-enabled-reader-waits", nil),info.ttl]);
            m2.type = RRFeedInfoTypeSwitch;
            m2.switchValue = @(YES);
            self.tllSwitch = m2;
            [self.inputer mvp_addModel:m2];
            
            self.ttl = info.ttl;
        }
        
        RRFeedInfoModel* m1 = model(NSLocalizedString(@"reader.open-original-pages-directly", nil),@"usesafari",NSLocalizedString(@"reader.open-articles-from-this-feed-in-the-built-in-browser", nil));
        m1.type = RRFeedInfoTypeSwitch;
        m1.switchValue = @(NO);
        self.directOpenSwitch = m1;
        
        [self.inputer mvp_addModel:m1];
        
        RRFeedInfoModel* m = model(NSLocalizedString(@"reader.articles", nil),@"",@"");
        m.type = RRFeedInfoTypeTitle;
        
        [self.inputer mvp_addModel:m];
        
    }
    else if([data isKindOfClass:[MWFeedItem class]])
    {
        RRFeedArticleModel* m = [[RRFeedArticleModel alloc] initWithItem:data];
        m.feed = self.feedInfo;
        NSString* temp = m.content.length>30?m.content:m.summary;
        NSArray* imgs = [temp componentsMatchedByRegex:@"(?<=<img).*?(?=\\>)"];
        temp = [temp stringByConvertingHTMLToPlainText];
        self.count ++;
        self.allWords += temp.length;
        self.allImgs += imgs.count;
        [self.inputer mvp_addModel:m];
        
//        ////NSLog(@"%@",m);
    }
}

- (void)cancelit
{
    self.canceled = YES;
    
}

- (void)loadIcon:(NSString *)icon
{
    self.feedInfo.icon = icon;
}

- (void)loadFinish
{
    if (self.canceled) {
        return;
    }
    
    self.finished = YES;
    
    
//    ////NSLog(@"%@",@());
    CGFloat avg = self.count ? self.allWords / self.count : 0;
    CGFloat imgavg = self.count ? self.allImgs / self.count : 0;
//    ////NSLog(@"avg %@",@(avg));
    if (avg > 250 || imgavg > 3) {
        self.directOpenSwitch.switchValue = @(NO);
    }
    else {
        self.directOpenSwitch.switchValue = @(YES);
        self.directOpenSwitch.value = [NSLocalizedString(@"reader.open-articles-from-this-feed-in-the-built-in-browser", nil) stringByAppendingString:NSLocalizedString(@"reader.this-feeds-articles-are-usually-short-and-have-few-images-you-ma", nil)];
    }
    
    [self.view mvp_reloadData];
}

- (void)mvp_action_selectItemAtIndexPath:(NSIndexPath *)path
{
    id model = [[self inputer] mvp_modelAtIndexPath:path];
    if ([model isKindOfClass:[RRFeedArticleModel class]]) {
        RRFeedArticleModel* m = model;
        [self loadArticle:m];
    }
}

- (NSNumber*)feeded
{
    return @(self.cancelFeed);
}

- (MWFeedInfo*)lastFeed:(id)current
{
    return self.feedInfo;
}

- (MWFeedInfo*)nextFeed:(id)current
{
    return self.feedInfo;
}

- (RRFeedArticleModel*)last:(id)current
{
    NSArray* all = [self.inputer allModels];
    NSInteger x = [all indexOfObject:current];
//    ////NSLog(@"%@ %ld" ,current,x);
    if (x == 0) {
        return nil;
    }
    NSInteger lastidx = x-1;
    id last = [all objectAtIndex:lastidx];
    if ([last isKindOfClass:[RRFeedArticleModel class]]) {
        return last;
    }
    return nil;
}

- (RRFeedArticleModel*)next:(id)current
{
    NSArray* all = [self.inputer allModels];
    NSInteger x = [all indexOfObject:current];
    //    ////NSLog(@"%@ %ld" ,current,x);
    if (x == all.count - 1) {
        return nil;
    }
    NSInteger lastidx = x+1;
    id last = [all objectAtIndex:lastidx];
    if ([last isKindOfClass:[RRFeedArticleModel class]]) {
        return last;
    }
    return nil;
}


- (void)loadArticle:(RRFeedArticleModel*)model
{
    id web = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"model":model,@"feed":self.feedInfo}];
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
    
    UIViewController* v = (id)self.view;
    BOOL isTrait = [[NSUserDefaults standardUserDefaults] boolForKey:@"RRSplit"];
    if (@available(iOS 13.0, *)) {
          UIView* view = [(UIViewController*)self.view view];
          SceneDelegate* sceneDelegate = (SceneDelegate*)view.window.windowScene.delegate;
          isTrait =  sceneDelegate.isSplit;
     } else {
         
     }
    if (v.splitViewController && !isTrait) {
        RRExtraViewController* n = [[RRExtraViewController alloc] initWithRootViewController:web];
        n.handleTrait = YES;
        NSArray* vcArray = @[v.navigationController,n];
        [v.splitViewController setViewControllers:vcArray];
    }
    else
    {
        [self.view mvp_pushViewController:web];
    }
}

- (EntityFeedInfo *)existingLocalFeed
{
    if (!self.feedInfo.url) return nil;
    NSPredicate *scope = [NSPredicate predicateWithFormat:@"url == %@ AND (account.kind == %@ OR account == nil)", self.feedInfo.url, @"local"];
    return [[RPDataManager sharedManager] getFirst:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:@"sort" asc:YES];
}

- (void)unfeedit:(id)sender
{
    EntityFeedInfo *x = [self existingLocalFeed];
    if (!x) return;
    
    __weak typeof(self) weakSelf = self;
    UIBarButtonItem* i = sender;
    CGRect r =({
        CGRect r = [[i valueForKeyPath:@"view.frame"] CGRectValue];
        r.origin.x -= r.size.width/4;
        r.origin.y += r.size.height/2;
        r;
    });
   
    r = [[[(UIViewController*)self.view navigationController] toolbar] convertRect:r toView:nil];
    r.origin.x += r.size.width/2;
    r.origin.y -= r.size.height;
    r.size.width = 0;
    r.size.height = 0;
    [RRFeedAction delFeed:x view:(id)self.view  item:sender arrow:UIPopoverArrowDirectionDown finish:^{
         weakSelf.cancelFeed = NO;
    }];
}

- (void)feedit:(UIBarButtonItem*)sender
{
    sender.enabled = NO;
    NSMutableDictionary* d = [[[RPDataManager sharedManager] dictionaryWithModels:self.inputer.allModels getKeys:@[@"title",@"summary",@"link",@"url",@"language",@"updateDate",@"managingEditor",@"ttl",@"copyright",@"icon",@"generator",@"usettl",@"usesafari"] getModel:NO] mutableCopy];
    
//    ////NSLog(@"%@",d);
    d[@"icon"] = self.feedInfo.icon;
    d[@"ttl"] = self.ttl;
    
//    return;
    
    [[RPDataManager sharedManager] insertClass:@"EntityFeedInfo" keysAndValues:d modify:^id _Nonnull(id  _Nonnull key, id  _Nonnull value) {
        if ([key isEqualToString:@"url"]) {
            return [NSURL URLWithString:value];
        }
        return value;
    } finish:^(__kindof NSManagedObject * _Nonnull obj, NSError * _Nonnull e) {
        
//        NSArray* articles = [
        NSArray* a = self.inputer.allModels;
        a = a.filter(^BOOL(id  _Nonnull x) {
            return [x isKindOfClass:[RRFeedArticleModel class]];
        });
//        [self insertArticle:a withFeed:obj];
        [RRFeedAction insertArticle:a withFeed:obj finish:^(NSUInteger x) {
            dispatch_async(dispatch_get_main_queue(), ^{
                RRReaderShowFeedback((UIViewController *)((UIViewController*)self.view), NSLocalizedString(@"reader.subscribed", nil));
                [self.view mvp_popViewController:nil];
                sender.enabled = YES;
                [AppleAPIHelper review];
            });
        }];
    }];
}

 


@end
