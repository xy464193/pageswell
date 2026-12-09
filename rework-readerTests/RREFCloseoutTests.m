#import <XCTest/XCTest.h>
#import <WebKit/WebKit.h>
#import "../Functions/Parser/Classes/Function/FMParser.h"
#import "../Functions/Parser/Classes/Function/FMFeedParserOperation.h"

@interface FMFeedParserOperation (RREFTestConfiguration)
- (NSURLSessionConfiguration *)configurationForFeedRequest;
@end
@interface RREFTestProtocol : NSURLProtocol
@property (atomic) BOOL stopped;
@end
@implementation RREFTestProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqualToString:@"pageswell-ef.invalid"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    if ([self.request.URL.path isEqualToString:@"/slow"]) return;
    NSInteger status=[self.request.URL.path isEqualToString:@"/error"] ? 503 : 200;
    BOOL truncated=[self.request.URL.path isEqualToString:@"/truncated"];
    NSString *xml=truncated ? @"<rss><channel><item><title>Partial</title></item>" : @"<rss><channel><title>Fixture</title><item><guid>one</guid><title>Article</title></item></channel></rss>";
    NSHTTPURLResponse *response=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"application/xml; charset=utf-8"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading { self.stopped=YES; }
@end
@interface RREFTestOperation : FMFeedParserOperation
@end
@implementation RREFTestOperation
- (NSURLSessionConfiguration *)configurationForFeedRequest {
    NSURLSessionConfiguration *c=[NSURLSessionConfiguration ephemeralSessionConfiguration]; c.protocolClasses=@[RREFTestProtocol.class]; return c;
}
@end

@interface RREFCloseoutTests : XCTestCase
@end
@implementation RREFCloseoutTests
- (NSDictionary *)parse:(NSString *)xml error:(NSError **)error {
    NSURL *subscription=[NSURL URLWithString:@"https://pageswell-ef.invalid/feed.xml"];
    NSURL *document=[NSURL URLWithString:@"https://pageswell-ef.invalid/redirect/feed.xml"];
    return [FMParser parseData:[xml dataUsingEncoding:NSUTF8StringEncoding] subscriptionURL:subscription documentURL:document error:error];
}
- (void)testRSSContractAndOriginalSubscriptionIdentity {
    NSError *error=nil;
    NSDictionary *result=[self parse:@"<rss version='2.0' xmlns:c='http://purl.org/rss/1.0/modules/content/'><channel><title>测试</title><link>../</link><item><guid isPermaLink='false'>opaque:01</guid><title>Same</title><link>article</link><description>Summary</description><c:encoded><![CDATA[<p>正文 & text</p>]]></c:encoded><pubDate>Wed, 01 Jan 2025 08:00:00 +0800</pubDate><category>A</category><enclosure url='audio.mp3' length='12' type='audio/mpeg'/></item><item><guid>opaque:02</guid><title>Same</title><link>article</link></item></channel></rss>" error:&error];
    XCTAssertNotNil(result); XCTAssertNil(error);
    MWFeedInfo *info=result[@"info"]; NSArray<MWFeedItem *> *items=result[@"items"];
    XCTAssertEqualObjects(info.url.absoluteString,@"https://pageswell-ef.invalid/feed.xml");
    XCTAssertEqualObjects(info.title,@"测试"); XCTAssertEqual(items.count,2u);
    MWFeedItem *first=items.firstObject;
    XCTAssertEqualObjects(first.identifier,@"opaque:01"); XCTAssertEqualObjects(items.lastObject.identifier,@"opaque:02");
    XCTAssertEqualObjects(first.link,@"https://pageswell-ef.invalid/redirect/article");
    XCTAssertEqualObjects(first.summary,@"Summary"); XCTAssertEqualObjects(first.content,@"<p>正文 & text</p>");
    XCTAssertEqualWithAccuracy(first.date.timeIntervalSince1970,1735689600,0.5);
    XCTAssertEqualObjects(first.categories.firstObject,@"A");
    XCTAssertEqualObjects(first.enclosures.firstObject[@"url"],@"https://pageswell-ef.invalid/redirect/audio.mp3");
}
- (void)testAtomAndRDFContract {
    NSError *error=nil;
    NSDictionary *atom=[self parse:@"<feed xmlns='http://www.w3.org/2005/Atom' xml:base='https://pageswell-ef.invalid/blog/'><title>Atom</title><entry><id>URN:Exact%2f</id><title>T</title><link rel='self' href='api'/><link href='article'/><updated>2025-01-01T08:00:00+08:00</updated><author><name>Author</name></author><category term='C'/><summary type='text'>a &lt; b</summary><content type='xhtml'><div xmlns='http://www.w3.org/1999/xhtml'><p>Hello <b>world</b></p></div></content></entry></feed>" error:&error];
    XCTAssertNil(error); MWFeedItem *item=[atom[@"items"] firstObject]; XCTAssertNotNil(item);
    XCTAssertEqualObjects(item.identifier,@"URN:Exact%2f"); XCTAssertEqualObjects(item.link,@"https://pageswell-ef.invalid/blog/article");
    XCTAssertEqualObjects(item.author,@"Author"); XCTAssertEqualObjects(item.categories.firstObject,@"C");
    XCTAssertEqualObjects(item.summary,@"a &lt; b"); XCTAssertTrue([item.content containsString:@"<b>world</b>"]);
    XCTAssertEqualWithAccuracy(item.date.timeIntervalSince1970,1735689600,0.5);
    NSDictionary *rdf=[self parse:@"<r:RDF xmlns:r='http://www.w3.org/1999/02/22-rdf-syntax-ns#' xmlns='http://purl.org/rss/1.0/' xmlns:d='http://purl.org/dc/elements/1.1/'><channel><title>RDF</title></channel><item><title>Article</title><d:identifier>rdf-id</d:identifier></item></r:RDF>" error:&error];
    XCTAssertNil(error); XCTAssertEqualObjects([(MWFeedItem *)[rdf[@"items"] firstObject] identifier],@"rdf-id");
}
- (void)testRejectMalformedAndDTDWithoutPartialResult {
    NSArray *bad=@[@"<rss><channel><item><title>A</title></item>",@"<html><item/></html>",@"<!DOCTYPE rss [<!ENTITY e 'internal'>]><rss><channel><title>&e;</title></channel></rss>",@"<?xml version='1.0'?><!-- comment --><!DOCTYPE rss SYSTEM 'https://pageswell-ef.invalid/entity'><rss><channel/></rss>"];
    for (NSString *xml in bad) { NSError *e=nil; XCTAssertNil([self parse:xml error:&e]); XCTAssertNotNil(e); }
    NSError *error=nil; NSDictionary *empty=[self parse:@"<rss><channel/></rss>" error:&error]; XCTAssertNotNil(empty); XCTAssertEqual([empty[@"items"] count],0u); XCTAssertNil(error);
    NSDictionary *literal=[self parse:@"<rss><channel><item><description><![CDATA[<pre>&lt;!DOCTYPE html&gt;</pre>]]></description></item></channel></rss>" error:&error]; XCTAssertNotNil(literal); XCTAssertNil(error);
    NSString *xml=@"<?xml version='1.0' encoding='UTF-16'?><rss><channel><title>中文</title></channel></rss>";
    NSURL *u=[NSURL URLWithString:@"https://pageswell-ef.invalid/feed.xml"];
    NSDictionary *wide=[FMParser parseData:[xml dataUsingEncoding:NSUTF16StringEncoding] subscriptionURL:u documentURL:u error:&error];
    XCTAssertEqualObjects([(MWFeedInfo *)wide[@"info"] title],@"中文"); XCTAssertNil(error);
    NSString *dtd=@"<?xml version='1.0' encoding='UTF-16'?><!DOCTYPE rss [<!ENTITY e 'test'>]><rss><channel/></rss>";
    XCTAssertNil([FMParser parseData:[dtd dataUsingEncoding:NSUTF16StringEncoding] subscriptionURL:u documentURL:u error:&error]); XCTAssertNotNil(error);
}
- (void)testTransportBatchCompletionAndCancellation {
    for (NSString *path in @[@"/valid",@"/error",@"/truncated",@"/slow",@"/pre-cancel"]) {
        RREFTestOperation *op=[RREFTestOperation new]; op.feedURL=[NSURL URLWithString:[@"https://pageswell-ef.invalid" stringByAppendingString:path]]; op.timeout=5;
        XCTestExpectation *done=[self expectationWithDescription:path];
        __block NSUInteger infos=0,items=0,errors=0,cancels=0,success=0;
        op.parseInfoBlock=^(MWFeedInfo *info){ infos++; }; op.parseItemBlock=^(MWFeedItem *item){items++;};
        op.parseErrorBlock=^(NSError *error){errors++;}; op.parseCanncelBlock=^{cancels++;}; op.parseFinishBlock=^{success++;};
        op.completionBlock=^{[done fulfill];};
        if ([path isEqual:@"/pre-cancel"]) [op cancel];
        NSOperationQueue *queue=[NSOperationQueue new]; [queue addOperation:op];
        if ([path isEqual:@"/slow"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[op cancel];});
        [self waitForExpectationsWithTimeout:10 handler:nil];
        XCTAssertTrue(op.finished); XCTAssertFalse(op.executing);
        if ([path isEqual:@"/valid"]) { XCTAssertEqual(infos,1u); XCTAssertEqual(items,1u); XCTAssertEqual(success,1u); XCTAssertEqual(errors+cancels,0u); }
        else { XCTAssertEqual(infos+items+success,0u); XCTAssertEqual(errors+cancels,1u); }
    }
}
- (void)testBundledSanitizerInWKWebView {
    XCTAssertNotNil([NSBundle.mainBundle URLForResource:@"purify" withExtension:@"js"]);
    XCTAssertNotNil([NSBundle.mainBundle URLForResource:@"reader-sanitize" withExtension:@"js"]);
    WKWebView *web=[[WKWebView alloc] initWithFrame:CGRectMake(0,0,320,600)];
    NSString *body=@"<p>正文</p><script>window.pwExecuted=1</script><img src='file:///private/example' onerror='window.pwExecuted=1'><a href='javascript:void(0)'>bad</a><table><tr><td>cell</td></tr></table><math xmlns='http://www.w3.org/1998/Math/MathML'><mfrac><mi>x</mi><mn>2</mn></mfrac></math><pre><code>code</code></pre>";
    NSString *b64=[[body dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *base=[[@"https://pageswell-ef.invalid/article" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *html=[NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><meta http-equiv='Content-Security-Policy' content=\"script-src 'self' file: 'unsafe-inline' 'unsafe-eval'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; connect-src 'none'; img-src 'self' file: data: innerhttp: innerhttps:; font-src 'self' file: data:; style-src 'self' file: 'unsafe-inline'\"><div id='markdown-body'><header>Title</header></div><script src='purify.js'></script><script src='reader-sanitize.js'></script><script>window.pwRendered=PageswellRenderArticle(document.getElementById('markdown-body'),'%@','%@',false)</script>",b64,base];
    [web loadHTMLString:html baseURL:NSBundle.mainBundle.resourceURL];
    XCTestExpectation *done=[self expectationWithDescription:@"Actual bundle sanitizer executes in WKWebView"];
    __block NSUInteger attempts=0; __block void (^poll)(void)=nil;
    poll=^{
        [web evaluateJavaScript:@"!!(window.pwRendered && !window.pwExecuted && DOMPurify.version==='3.5.0' && document.querySelector('#markdown-body table td') && document.querySelector('#markdown-body math mfrac') && document.querySelector('#markdown-body pre code') && !document.querySelector('#markdown-body script,#markdown-body [onerror],#markdown-body img[src],#markdown-body a[href]') && document.getElementById('markdown-body').children[0].tagName==='HEADER')" completionHandler:^(id value,NSError *error){
            if ([value boolValue]) {poll=nil; [done fulfill]; return;}
            if (++attempts>=60) {XCTFail(@"Bundled sanitizer did not satisfy fixture: %@",error); poll=nil; [done fulfill]; return;}
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),poll);
        }];
    }; poll(); [self waitForExpectationsWithTimeout:20 handler:nil];
}
- (void)testSanitizedMathAndHighlightTogether {
    NSURL *math=[NSBundle.mainBundle URLForResource:@"MathJax" withExtension:@"js" subdirectory:@"MathJax"];
    XCTAssertNotNil(math); if (!math) return;
    WKWebView *web=[[WKWebView alloc] initWithFrame:CGRectMake(0,0,320,600)];
    NSString *body=@"<p>$$\\frac{1}{2}$$</p><math xmlns='http://www.w3.org/1998/Math/MathML'><mi>x</mi></math><pre><code class='python'>def f(): return 1</code></pre>";
    NSString *payload=[[body dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *base=[[@"https://pageswell-ef.invalid/article" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *html=[NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><meta http-equiv='Content-Security-Policy' content=\"script-src 'self' file: 'unsafe-inline' 'unsafe-eval'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; connect-src 'none'; img-src 'self' file: data: innerhttp: innerhttps:; font-src 'self' file: data:; style-src 'self' file: 'unsafe-inline'\"><div id='markdown-body'><header>Title</header></div><script src='purify.js'></script><script src='reader-sanitize.js'></script><script>window.pwRendered=PageswellRenderArticle(document.getElementById('markdown-body'),'%@','%@',false)</script><script src=\"%@?config=TeX-MML-AM_CHTML,Pageswell-CommonHTML\" async></script><script src='h.js'></script><script>hljs.registerAliases('nimrod',{languageName:'nim'});hljs.highlightAll();</script>",payload,base,math.absoluteString];
    [web loadHTMLString:html baseURL:NSBundle.mainBundle.resourceURL];
    XCTestExpectation *done=[self expectationWithDescription:@"Sanitized TeX, MathML and code render together"];
    __block NSUInteger attempts=0; __block void (^poll)(void)=nil;
    poll=^{
        [web evaluateJavaScript:@"!!(window.pwRendered && window.MathJax && MathJax.Hub && MathJax.Hub.getAllJax().length===2 && document.querySelectorAll('.mjx-chtml').length>=2 && !document.querySelector('.MathJax_Error,.mjx-merror') && document.querySelector('pre code .hljs-keyword'))" completionHandler:^(id value,NSError *error){
            if ([value isKindOfClass:NSNumber.class] && [value boolValue]) {poll=nil; [done fulfill]; return;}
            if (++attempts>=100) {XCTFail(@"Combined render did not finish: %@",error); poll=nil; [done fulfill]; return;}
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),poll);
        }];
    }; poll(); [self waitForExpectationsWithTimeout:35 handler:nil];
}


- (void)testBundledMarkdownAndLegacyHighlightInWKWebView {
    WKWebView *web=[[WKWebView alloc] initWithFrame:CGRectMake(0,0,320,600)];
    NSString *md=@"# 中文\n\nIt's a test \\ path.\n\n[Feed](innerhttps://example.invalid/rss)\n\n<img src='1@2x.png' onerror='window.pwBad=1'>\n\n<script>window.pwBad=1</script>\n\n[bad](javascript:alert(1))\n\n```nimrod\nlet x = 1\n```";
    NSString *payload=[[md dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *html=[NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><div id='markdown-body'></div><script src='marked.js'></script><script src='purify.js'></script><script src='reader-sanitize.js'></script><script>window.pwRendered=PageswellRenderMarkdown(document.getElementById('markdown-body'),'%@')</script><script src='h.js'></script><script>hljs.registerAliases('nimrod',{languageName:'nim'});hljs.highlightAll();</script>",payload];
    [web loadHTMLString:html baseURL:NSBundle.mainBundle.resourceURL];
    XCTestExpectation *done=[self expectationWithDescription:@"Bundled Markdown and legacy Nimrod alias"];
    __block NSUInteger attempts=0; __block void (^poll)(void)=nil;
    poll=^{
        [web evaluateJavaScript:@"!!(window.pwRendered && !window.pwBad && document.querySelector('h1').textContent==='中文' && document.querySelector('a[href=\"innerhttps://example.invalid/rss\"]') && document.querySelector('img[src=\"1@2x.png\"]:not([onerror])') && !document.querySelector('a[href^=\"javascript:\"]') && document.querySelector('pre code .hljs-keyword') && hljs.getLanguage('nimrod')===hljs.getLanguage('nim'))" completionHandler:^(id value,NSError *error){
            if ([value isKindOfClass:NSNumber.class] && [value boolValue]) {poll=nil; [done fulfill]; return;}
            if (++attempts>=60) {XCTFail(@"Markdown fixture did not render: %@",error); poll=nil; [done fulfill]; return;}
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),poll);
        }];
    }; poll(); [self waitForExpectationsWithTimeout:20 handler:nil];
}

@end

#import "../Scenes/Account Scene/RRAccountsViewController.h"

@interface UITableViewCell (RRAccountSyncLayoutTesting)
- (void)updateSyncStatus:(NSString *)status unreadText:(NSString *)unreadText;
@end

@interface RRAccountsViewController (RRAccountSyncLayoutTesting)
- (void)updateVisibleAccountCardsForID:(NSString *)accountID;
- (void)updateAccountCard:(UITableViewCell *)cell statusForAccount:(NSDictionary *)account;
@end

@interface RRAccountSyncTableSpy : UITableView
@property (nonatomic, copy) NSArray<UITableViewCell *> *fixtureCells;
@property (nonatomic) NSUInteger reloadCalls;
@end

@implementation RRAccountSyncTableSpy
- (NSArray<NSIndexPath *> *)indexPathsForVisibleRows
{
    NSMutableArray *paths = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.fixtureCells.count; i++) [paths addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    return paths;
}
- (UITableViewCell *)cellForRowAtIndexPath:(NSIndexPath *)indexPath { return self.fixtureCells[indexPath.row]; }
- (void)reloadRowsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths withRowAnimation:(UITableViewRowAnimation)animation { self.reloadCalls++; }
- (void)reloadData { self.reloadCalls++; }
@end

@interface RRAccountSyncOverviewSpy : RRAccountsViewController
@property (nonatomic, strong) NSMutableArray<NSString *> *updatedIDs;
@end

@implementation RRAccountSyncOverviewSpy
- (void)loadView { self.view = [[RRAccountSyncTableSpy alloc] initWithFrame:CGRectMake(0, 0, 390, 700) style:UITableViewStylePlain]; }
- (void)viewDidLoad {} // No account store, observers, or network in this routing test.
- (void)updateAccountCard:(UITableViewCell *)cell statusForAccount:(NSDictionary *)account
{
    [self.updatedIDs addObject:account[@"id"]];
    [cell updateSyncStatus:@"Syncing…" unreadText:@"3 unread"];
}
@end

@interface RRAccountSyncLayoutTests : XCTestCase
@end

@implementation RRAccountSyncLayoutTests

- (UITableViewCell *)cardWithName:(NSString *)name detail:(NSString *)detail
{
    Class cardClass = NSClassFromString(@"RRAccountCardCell");
    XCTAssertNotNil(cardClass);
    UITableViewCell *cell = [[cardClass alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"AccountCard"];
    ((UILabel *)[cell valueForKey:@"nameLabel"]).text = name;
    ((UILabel *)[cell valueForKey:@"detailLabel"]).text = detail;
    return cell;
}

- (CGFloat)layoutCard:(UITableViewCell *)cell width:(CGFloat)width
{
    cell.frame = CGRectMake(0, 0, width, 200);
    [cell setNeedsLayout];
    [cell layoutIfNeeded];
    CGSize fitting = [cell.contentView systemLayoutSizeFittingSize:CGSizeMake(width, 0)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    XCTAssertGreaterThan(fitting.height, 80.0);
    cell.frame = CGRectMake(0, 0, width, ceil(fitting.height));
    [cell setNeedsLayout];
    [cell layoutIfNeeded];
    return fitting.height;
}

- (void)assertStableCard:(UITableViewCell *)cell detail:(NSString *)detail width:(CGFloat)width
{
    NSArray *states = @[@"Not yet synced", @"Syncing…", @"Last synced Today, 09:56", @"正在同步…", @"上次同步 今天 09:57", @"Last successful sync time unavailable"];
    [cell updateSyncStatus:states.firstObject unreadText:@"0 unread"];
    CGFloat baseline = [self layoutCard:cell width:width];
    UILabel *detailLabel = [cell valueForKey:@"detailLabel"];
    UILabel *statusLabel = [cell valueForKey:@"syncStatusLabel"];
    UILabel *unreadLabel = [cell valueForKey:@"unreadLabel"];
    CGRect detailFrame = detailLabel.frame;
    CGRect statusFrame = statusLabel.frame;
    CGRect unreadFrame = unreadLabel.frame;
    XCTAssertGreaterThan(CGRectGetHeight(statusFrame), 0.0);
    for (NSString *status in states) {
        [cell updateSyncStatus:status unreadText:@"12345 unread"];
        XCTAssertEqualWithAccuracy([self layoutCard:cell width:width], baseline, 1.0);
        XCTAssertEqualObjects(detailLabel.text, detail);
        XCTAssertEqualObjects(statusLabel.text, status);
        XCTAssertEqualWithAccuracy(CGRectGetMinY(detailLabel.frame), CGRectGetMinY(detailFrame), 1.0);
        XCTAssertEqualWithAccuracy(CGRectGetHeight(detailLabel.frame), CGRectGetHeight(detailFrame), 1.0);
        XCTAssertEqualWithAccuracy(CGRectGetMinY(statusLabel.frame), CGRectGetMinY(statusFrame), 1.0);
        XCTAssertEqualWithAccuracy(CGRectGetHeight(statusLabel.frame), CGRectGetHeight(statusFrame), 1.0);
        XCTAssertEqualWithAccuracy(CGRectGetMinY(unreadLabel.frame), CGRectGetMinY(unreadFrame), 1.0);
        XCTAssertTrue([cell.accessibilityLabel containsString:detail]);
        XCTAssertTrue([cell.accessibilityLabel containsString:status]);
        XCTAssertTrue([cell.accessibilityLabel containsString:@"12345 unread"]);
    }
}

- (void)testLocalCardKeepsHeightDuringSync
{
    NSString *detail = @"Stored on this device";
    UITableViewCell *cell = [self cardWithName:@"Local subscriptions" detail:detail];
    [self assertStableCard:cell detail:detail width:390];
}

- (void)testRemoteCardKeepsWrappedDetailsDuringSync
{
    NSString *detail = @"Example reader · very-long-subscription-host.example.invalid";
    UITableViewCell *cell = [self cardWithName:@"FreshRSS" detail:detail];
    [self assertStableCard:cell detail:detail width:320];
    XCTAssertGreaterThan(CGRectGetHeight(((UILabel *)[cell valueForKey:@"detailLabel"]).frame), ((UILabel *)[cell valueForKey:@"detailLabel"]).font.lineHeight);
}

- (void)testLargeFontStatusReservesTwoLines
{
    NSString *detail = @"Example reader · subscription.example.invalid";
    UITableViewCell *cell = [self cardWithName:@"FreshRSS" detail:detail];
    UILabel *status = [cell valueForKey:@"syncStatusLabel"];
    status.numberOfLines = 2;
    status.font = [UIFont systemFontOfSize:28];
    ((UILabel *)[cell valueForKey:@"detailLabel"]).font = status.font;
    [self assertStableCard:cell detail:detail width:320];
    XCTAssertGreaterThanOrEqual(status.intrinsicContentSize.height, status.font.lineHeight * 2);
}

- (void)testSharedHeaderStatusKeepsIntrinsicHeight
{
    Class labelClass = NSClassFromString(@"RRAccountSyncStatusLabel");
    XCTAssertNotNil(labelClass);
    UILabel *label = [[labelClass alloc] initWithFrame:CGRectZero];
    label.numberOfLines = 1;
    label.font = [UIFont systemFontOfSize:13];
    label.text = @"Last successful sync time unavailable";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[label]];
    stack.axis = UILayoutConstraintAxisVertical;
    CGSize width = CGSizeMake(200, 0);
    CGSize before = [stack systemLayoutSizeFittingSize:width withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    label.text = @"Syncing…";
    CGSize during = [stack systemLayoutSizeFittingSize:width withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    XCTAssertGreaterThan(before.height, 0.0);
    XCTAssertEqualWithAccuracy(before.height, during.height, 0.5);
}

- (void)testVisibleStatusRefreshDoesNotReloadOrUpdateWrongCard
{
    RRAccountSyncOverviewSpy *controller = [RRAccountSyncOverviewSpy new];
    controller.updatedIDs = [NSMutableArray array];
    RRAccountSyncTableSpy *table = (RRAccountSyncTableSpy *)controller.tableView;
    UITableViewCell *local = [self cardWithName:@"Local" detail:@"Stored on this device"];
    UITableViewCell *remote = [self cardWithName:@"FreshRSS" detail:@"Example reader"];
    local.accessibilityIdentifier = @"reader-account-local-fixture";
    remote.accessibilityIdentifier = @"reader-account-remote-fixture";
    table.fixtureCells = @[local, remote];
    [controller setValue:@[@{@"id": @"local-fixture"}, @{@"id": @"remote-fixture"}] forKey:@"accounts"];
    NSUInteger reloads = table.reloadCalls;
    [controller updateVisibleAccountCardsForID:@"remote-fixture"];
    XCTAssertEqualObjects(controller.updatedIDs, (@[@"remote-fixture"]));
    [controller.updatedIDs removeAllObjects];
    [controller updateVisibleAccountCardsForID:@"unknown-fixture"];
    XCTAssertEqual(controller.updatedIDs.count, 0u);
    [controller updateVisibleAccountCardsForID:nil];
    XCTAssertEqualObjects(controller.updatedIDs, (@[@"local-fixture", @"remote-fixture"]));
    [controller.updatedIDs removeAllObjects];
    remote.accessibilityIdentifier = @"reader-account-reused-fixture";
    [controller updateVisibleAccountCardsForID:@"remote-fixture"];
    XCTAssertEqual(controller.updatedIDs.count, 0u);
    XCTAssertEqual(table.reloadCalls, reloads);
    XCTAssertEqual([table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]], local);
}

@end
