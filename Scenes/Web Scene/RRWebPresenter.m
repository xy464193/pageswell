//
//  RRWebPresenter.m
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <math.h>
#import "RRWebPresenter.h"
#import "RRWebView.h"
@import WebKit;
@import ui_base;
#import "RPDataManager.h"
#import "RRFeedArticleModel.h"
//@import Fork_MWFeedParser;
#import "RRFeedAction.h"
#import "RRExtraViewController.h"
@import Classy;
#import "RRWebStyleModel.h"
#import "../../Functions/Custom/RRReaderPresentation.h"

@interface RRWebPresenter ()
{
    
}
@property (nonatomic, strong) RRFeedArticleModel* model;
@property (nonatomic, strong) MWFeedInfo* info;

@property (nonatomic, assign) BOOL articleLiked;
@property (nonatomic, assign) BOOL articleReadLaterd;
@property (nonatomic, strong) RRWebStyleModel* webStyle;
@end

@implementation RRWebPresenter

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    RRFeedArticleModel* m = [RRFeedArticleModel readerModelFromArticle:model.userInfo[@"model"]];
    MWFeedInfo* feedInfo = model.userInfo[@"feed"];
    self.model = m;
    self.info = feedInfo;
    self.articleLiked = self.model.liked;
    self.articleReadLaterd = self.model.readlater;
//    self.hasModel = self.model!=nil;
    self.webStyle = [RRWebStyleModel currentStyle];
    
    ////NSLog(@"%ld %ld",self.webStyle.fontSize,self.webStyle.titleFontSize);
}

- (NSNumber*)hasModel
{
    return @(self.model != nil);
}

- (void)loadData:(RRFeedArticleModel *)m feed:(MWFeedInfo *)feedInfo
{
    self.model = [RRFeedArticleModel readerModelFromArticle:m];
    self.info = feedInfo;
    self.articleLiked = self.model.liked;
    self.articleReadLaterd = self.model.readlater;
    id view = self.view;
    if ([view conformsToProtocol:@protocol(RRProvideDataProtocol)]) {
        [view loadData:self.model feed:feedInfo];
    }
}

- (void)activeShare:(id)data sender:(id)sender
{
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[data] applicationActivities:nil];
    [self presentShareActivity:activity sender:sender cleanup:nil];
}

- (void)presentShareActivity:(UIActivityViewController *)activity sender:(id)sender cleanup:(dispatch_block_t)cleanup
{
    UIViewController *reader = (UIViewController *)self.view;
    if (!reader.viewIfLoaded.window || reader.presentedViewController) {
        if (cleanup) cleanup();
        return;
    }
    if ([UIDevice currentDevice].iPad()) {
        activity.modalPresentationStyle = UIModalPresentationPopover;
        UIPopoverPresentationController *p = activity.popoverPresentationController;
        if ([sender isKindOfClass:UIBarButtonItem.class]) {
            p.barButtonItem = sender;
        } else {
            p.sourceView = reader.view;
            p.sourceRect = CGRectMake(CGRectGetMidX(p.sourceView.bounds), CGRectGetMidY(p.sourceView.bounds), 1, 1);
        }
    }
    __weak UIViewController *weakReader = reader;
    activity.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
        if (cleanup) cleanup();
        if (error) RRReaderShowFeedback(weakReader, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
    };
    [reader presentViewController:activity animated:YES completion:nil];
}

- (void)openAction2:(id)sender
{
    NSURL *url = [RRFeedArticleModel webURLForLink:self.model.link];
    if (url) [self activeShare:url sender:sender];
}

- (void)copyOriginalLink
{
    NSURL *url = [RRFeedArticleModel webURLForLink:self.model.link];
    if (!url) return;
    UIPasteboard.generalPasteboard.string = url.absoluteString;
    RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.copied-to-clipboard", nil));
}

- (void)sharePDFData:(NSData *)data title:(NSString *)title sender:(UIBarButtonItem *)sender
{
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CGDataProviderRef pdfBytes = data.length ? CGDataProviderCreateWithCFData((__bridge CFDataRef)data) : NULL;
        CGPDFDocumentRef document = pdfBytes ? CGPDFDocumentCreateWithProvider(pdfBytes) : NULL;
        BOOL valid = document && CGPDFDocumentGetNumberOfPages(document) > 0;
        if (document) CGPDFDocumentRelease(document);
        if (pdfBytes) CGDataProviderRelease(pdfBytes);

        NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSMutableCharacterSet *invalid = [NSCharacterSet.controlCharacterSet mutableCopy];
        [invalid addCharactersInString:@"/\\:"];
        NSString *name = [[(title ?: @"") componentsSeparatedByCharactersInSet:invalid] componentsJoinedByString:@" "];
        if (name.length > 64) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:64].location];
        NSMutableCharacterSet *edges = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
        [edges addCharactersInString:@"."];
        name = [name stringByTrimmingCharactersInSet:edges];
        if (!name.length) name = NSLocalizedString(@"reader.untitled", nil);
        NSURL *file = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"pdf"]];
        NSFileManager *files = NSFileManager.defaultManager;
        BOOL created = valid && [files createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:nil];
        BOOL saved = created && [data writeToURL:file options:NSDataWritingAtomic error:nil];
        dispatch_block_t cleanup = ^{
            if (created) [files removeItemAtURL:directory error:nil];
        };

        dispatch_async(dispatch_get_main_queue(), ^{
            RRWebPresenter *presenter = weakSelf;
            UIViewController *reader = (UIViewController *)presenter.view;
            if (!saved || !reader.viewIfLoaded.window) {
                cleanup();
                if (!saved) RRReaderShowFeedback(reader, NSLocalizedString(@"reader.couldnt-save-the-file", nil));
                return;
            }
            RRReaderSetProgress(reader, nil);
            UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
            [presenter presentShareActivity:activity sender:sender cleanup:cleanup];
        });
    });
}

- (void)openReadingOptions
{
    RRReaderOptionsSheet *sheet = [[RRReaderOptionsSheet alloc] initWithTitle:NSLocalizedString(@"reader.typography-layout", nil)];
    RRWebStyleModel *style = self.webStyle;
    NSArray<NSString *> *fonts = [RRWebStyleModel fontIdentifiers];
    NSMutableArray<NSString *> *fontTitles = [NSMutableArray arrayWithCapacity:fonts.count];
    for (NSString *font in fonts) [fontTitles addObject:[RRWebStyleModel fontTitleForIdentifier:font]];
    NSUInteger fontIndex = [fonts indexOfObject:style.font ?: @"-apple-system"];
    [sheet addChoice:NSLocalizedString(@"reader.reading.body-font", nil) options:fontTitles selected:fontIndex
             changed:^(NSUInteger index) {
        style.font = fonts[index];
        [style syncToCurrentStyle];
    }];
    [sheet addSlider:NSLocalizedString(@"reader.body-text-size", nil) minimum:14 maximum:32 value:style.fontSize step:1 changed:^(float value) {
        style.fontSize = (NSInteger)lroundf(value);
    } committed:^(float value) { [style syncToCurrentStyle]; }];
    [sheet addSlider:NSLocalizedString(@"reader.title-size", nil) minimum:20 maximum:48 value:style.titleFontSize step:1 changed:^(float value) {
        style.titleFontSize = (NSInteger)lroundf(value);
    } committed:^(float value) { [style syncToCurrentStyle]; }];
    [sheet addSlider:NSLocalizedString(@"reader.line-spacing-2", nil) minimum:1 maximum:3 value:style.lineHeight step:0.1 changed:^(float value) {
        style.lineHeight = roundf(value * 10) / 10.0;
    } committed:^(float value) { [style syncToCurrentStyle]; }];
    [sheet addChoice:NSLocalizedString(@"reader.alignment", nil) options:@[NSLocalizedString(@"reader.align-left", nil), NSLocalizedString(@"reader.justify", nil)] selected:[style.align isEqualToString:@"justify"] ? 1 : 0 changed:^(NSUInteger index) {
        style.align = index == 1 ? @"justify" : @"left";
        [style syncToCurrentStyle];
    }];
    RRWebView *reader = (RRWebView *)self.view;
    __weak RRWebView *weakReader = reader;
    [sheet addToggle:NSLocalizedString(@"reader.automatically-hide-toolbars-while-reading", nil) enabled:reader.automaticallyHidesReadingChrome changed:^(BOOL enabled) {
        weakReader.automaticallyHidesReadingChrome = enabled;
    }];
    __weak typeof(self) weakSelf = self;
    RRFeedArticleModel *article = self.model;
    BOOL nextRead = !article.readed;
    [sheet addAction:NSLocalizedString(nextRead?@"reader.mark-as-read":@"reader.offline.mark-unread",nil) handler:^{
        [RRFeedAction setRead:nextRead withUUID:article.uuid recordVisit:NO completion:^(NSError *error){
            if(!error) article.readed=nextRead;
            RRReaderShowFeedback((UIViewController *)weakSelf.view,NSLocalizedString(error?@"reader.couldnt-complete-the-action":@"reader.offline.state-saved",nil));
        }];
    }];
    if ([RRFeedArticleModel webURLForLink:self.model.link]) {
        [sheet addAction:NSLocalizedString(@"reader.copy-link", nil) handler:^{ [weakSelf copyOriginalLink]; }];
    }
    [sheet addAction:NSLocalizedString(@"reader.export-pdf", nil) handler:^{ [weakSelf.view mvp_runAction:NSSelectorFromString(@"exportPDF")]; }];
    [sheet addAction:NSLocalizedString(@"reader.export-by-email", nil) handler:^{ [weakSelf.view mvp_runAction:NSSelectorFromString(@"exportEmail")]; }];
    [sheet showFrom:reader];
}

- (void)shareFile:(NSDictionary*)t
{
//    //NSLog(@"%@",t[@"sender"]);
    [self activeShare:[NSURL fileURLWithPath:t[@"file"]] sender:t[@"sender"]];
}

- (WKWebView*)webView
{
    return [(RRWebView*)self.view webView];
}

- (void)outputHTML
{
    __weak typeof(self) weakSelf = self;
    [[self webView] evaluateJavaScript:@"document.getElementsByTagName('html')[0].innerHTML;" completionHandler:^(NSString* _Nullable all, NSError * _Nullable error) {
        NSURL* u = [[UIApplication sharedApplication].doucumentDictionary() URLByAppendingPathComponent:@"output_temp.html"];
        NSError* e;
        [all writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:&e];
        if (!e) {
            NSArray* items = @[u];
            NSArray* activies = @[];
            UIActivityViewController* a = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:activies];
            [weakSelf.view mvp_presentViewController:a animated:YES completion:^{
                
            }];
        }
    }];
}

- (void)favIt
{
    __weak typeof(self) weakSelf = self;
    RRFeedArticleModel *article = self.model;
    [RRFeedAction likeArticle:YES withUUID:article.uuid block:^(NSError * _Nonnull e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (e) {
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-star-the-article", nil));
            }
            else {
                article.liked = YES;
                if ([weakSelf.model.uuid isEqualToString:article.uuid]) weakSelf.articleLiked = YES;
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.article-starred", nil));
            }
        });
    }];
}

- (void)readLater
{
    __weak typeof(self) weakSelf = self;
    RRFeedArticleModel *article = self.model;
    [RRFeedAction readLaterArticle:YES withUUID:article.uuid block:^(NSError * _Nonnull e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (e) {
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
            }
            else {
                article.readlater = YES;
                if ([weakSelf.model.uuid isEqualToString:article.uuid]) weakSelf.articleReadLaterd = YES;
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.save-to-read-later", nil));
            }
        });
    }];
}

- (void)cancelReadLater
{
    __weak typeof(self) weakSelf = self;
    RRFeedArticleModel *article = self.model;
    [RRFeedAction readLaterArticle:NO withUUID:article.uuid block:^(NSError * _Nonnull e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (e) {
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
            }
            else {
                article.readlater = NO;
                if ([weakSelf.model.uuid isEqualToString:article.uuid]) weakSelf.articleReadLaterd = NO;
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.removed-from-read-later", nil));
            }
        });
    }];
}

- (void)testf
{
    self.webStyle.fontSize ++;
}

- (void)unfavIt
{
    __weak typeof(self) weakSelf = self;
    RRFeedArticleModel *article = self.model;
    [RRFeedAction likeArticle:NO withUUID:article.uuid block:^(NSError * _Nonnull e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (e) {
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-unstar-the-article", nil));
            }
            else {
                article.liked = NO;
                if ([weakSelf.model.uuid isEqualToString:article.uuid]) weakSelf.articleLiked = NO;
                RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.article-unstarred", nil));
            }
        });
    }];
}

- (void)acBack
{
    [self.view mvp_popViewController:nil];
}

- (void)dealloc
{
    //NSLog(@"%s",__func__);
}

@end
