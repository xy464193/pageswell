// Included by RRWebHandler.m. All UI/coordinator state is confined to the main queue.
#import "../../Functions/CoreData/RRPersistentStore.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Feed/RRFreshRSSService.h"
#import "../../Functions/Feed/RRFeedbinService.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/Parser/Classes/NSString+HTML.h"
@import MagicalRecord;
@import Network;

static BOOL RRPathOnline, RRForeground;
static NSHashTable<UIScene *> *RRActiveScenes;
static NSTimer *RRRecoveryTimer;
static NSMutableSet<NSString *> *RRRecoveringAccounts;

static BOOL RRIsIsolatedTest(void)
{
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    return RRReaderUITestMode() || [bundleID hasPrefix:@"org.pageswell.uiaudit."] || [bundleID hasPrefix:@"org.pageswell.unitaudit."];
}
static SDImageCache *RRArticleImageCache(void)
{
    static SDImageCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[SDImageCache alloc] initWithNamespace:@"pageswell-article-images-v1"];
        cache.config.shouldCacheImagesInMemory = NO;
        cache.config.diskCacheExpireType = SDImageCacheConfigExpireTypeAccessDate;
        cache.config.shouldDisableiCloud = YES;
    });
    return cache;
}
// Internal policy only: cached viewed images are disposable, article data is not.
static void RRApplyCachePolicy(void)
{
    SDImageCache *cache = RRArticleImageCache();
    cache.config.maxCacheSize = 500 * 1024 * 1024;
    cache.config.maxCacheAge = 30 * 86400;
}
static void RRPruneImages(dispatch_block_t completion)
{
    RRApplyCachePolicy();
    [RRArticleImageCache() deleteOldFilesWithCompletionBlock:^{ if (completion) dispatch_async(dispatch_get_main_queue(),completion); }];
}
static NSURL *RRImageURL(NSString *value, NSURL *baseURL)
{
    NSString *address = [[value stringByDecodingHTMLEntities] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([address hasPrefix:@"//"] && !baseURL) address = [@"https:" stringByAppendingString:address];
    if (!address.length) return nil;
    NSURL *url = [NSURL URLWithString:address relativeToURL:baseURL].absoluteURL;
    if (!url.host.length || url.user || url.password || ![@[@"http",@"https"] containsObject:url.scheme.lowercaseString ?: @""]) return nil;
    return url;
}
// Rewrites actual img source before WebKit parses HTML, using the on-demand cache.
NSString *RRReaderCachedImageHTML(NSString *html, NSURL *baseURL)
{
    if (!html.length) return html ?: @"";
    static NSRegularExpression *tags, *attrs; static dispatch_once_t once;
    dispatch_once(&once, ^{
        tags = [NSRegularExpression regularExpressionWithPattern:@"<img\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>" options:NSRegularExpressionCaseInsensitive error:nil];
        attrs = [NSRegularExpression regularExpressionWithPattern:@"\\s([a-z][a-z0-9:-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))" options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSMutableString *output = [html mutableCopy];
    NSArray *matches = [tags matchesInString:html options:0 range:NSMakeRange(0, html.length)];
    // Process from end to preserve offsets.
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        NSString *tag = [html substringWithRange:match.range];
        NSArray *attributes = [attrs matchesInString:tag options:0 range:NSMakeRange(0,tag.length)];
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (NSTextCheckingResult *a in attributes) {
            NSString *key = [[tag substringWithRange:[a rangeAtIndex:1]] lowercaseString];
            for (NSUInteger i=2; i<a.numberOfRanges; i++) { NSRange r=[a rangeAtIndex:i]; if(r.location!=NSNotFound){ values[key]=[tag substringWithRange:r]; break; } }
        }
        // Do not rewrite 1px tracking images.
        if ([values[@"width"] isEqual:@"1"] || [values[@"height"] isEqual:@"1"]) continue;
        NSURL *url = nil;
        for (NSString *key in @[@"data-src",@"data-original",@"src"]) { url=RRImageURL(values[key],baseURL); if(url) break; }
        if (!url) continue;
        NSMutableString *newTag = tag.mutableCopy;
        for (NSTextCheckingResult *a in attributes.reverseObjectEnumerator) {
            NSString *key = [[tag substringWithRange:[a rangeAtIndex:1]] lowercaseString];
            if ([@[@"src",@"srcset",@"data-src",@"data-original",@"data-srcset"] containsObject:key]) [newTag deleteCharactersInRange:a.range];
        }
        NSString *escaped = [url.absoluteString stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
        escaped = [escaped stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
        // Keep unsized images eager so a saved reading position can account for their height.
        NSString *width = values[@"width"], *height = values[@"height"];
        NSCharacterSet *nonDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
        BOOL hasDimensions = width.integerValue > 1 && height.integerValue > 1 &&
            [width rangeOfCharacterFromSet:nonDigits].location == NSNotFound &&
            [height rangeOfCharacterFromSet:nonDigits].location == NSNotFound;
        NSString *loading = hasDimensions && !values[@"loading"] ? @" loading=\"lazy\"" : @"";
        [newTag insertString:[NSString stringWithFormat:@" src=\"inner%@\"%@", escaped, loading] atIndex:4];
        [output replaceCharactersInRange:match.range withString:newTag];
    }
    // The chosen img is the cache-backed fallback; picture alternatives must not override it.
    NSRegularExpression *pictures = [NSRegularExpression regularExpressionWithPattern:@"<picture\\b[^>]*>[\\s\\S]*?</picture\\s*>" options:NSRegularExpressionCaseInsensitive error:nil];
    NSArray *pictureMatches = [pictures matchesInString:output options:0 range:NSMakeRange(0,output.length)];
    for (NSTextCheckingResult *match in pictureMatches.reverseObjectEnumerator) {
        NSString *picture = [output substringWithRange:match.range];
        if ([picture rangeOfString:@"src=\"inner"].location == NSNotFound) continue;
        picture = [picture stringByReplacingOccurrencesOfString:@"<source\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>" withString:@"" options:NSRegularExpressionSearch|NSCaseInsensitiveSearch range:NSMakeRange(0,picture.length)];
        [output replaceCharactersInRange:match.range withString:picture];
    }
    return output;
}
static SDWebImageManager *RRImageManager(void)
{
    static SDWebImageManager *manager; static dispatch_once_t once;
    dispatch_once(&once, ^{ manager=[[SDWebImageManager alloc] initWithCache:RRArticleImageCache() downloader:SDWebImageDownloader.sharedDownloader]; });
    return manager;
}
UIImage *RRReaderCachedImageForURL(NSURL *url)
{
    if (!url) return nil;
    return [RRArticleImageCache() imageFromCacheForKey:url.absoluteString];
}
static id<SDWebImageOperation> RRLoadArticleImage(SDWebImageManager *manager, NSURL *url, void (^completion)(UIImage *, NSData *, NSError *, BOOL))
{
    return [manager loadImageWithURL:url options:SDWebImageCacheMemoryOnly|SDWebImageRetryFailed|SDWebImageQueryDataWhenInMemory|SDWebImageHighPriority progress:nil completed:^(UIImage *image, NSData *data, NSError *error, SDImageCacheType cacheType, BOOL finished, NSURL *imageURL) {
        if (!finished) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSData *bytes = data ?: [image sd_imageData];
            if (!image || !bytes.length || error) { completion(nil,nil,error ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotDecodeContentData userInfo:nil],NO); return; }
            if (cacheType==SDImageCacheTypeDisk) { completion(image,bytes,nil,YES); return; }
            RRApplyCachePolicy();
            if (bytes.length > RRArticleImageCache().config.maxCacheSize) { completion(image,bytes,nil,NO); return; }
            [RRArticleImageCache() storeImage:image imageData:bytes forKey:url.absoluteString toDisk:YES completion:^{
                RRPruneImages(^{ completion(image,bytes,nil,[RRArticleImageCache() diskImageDataExistsWithKey:url.absoluteString]); });
            }];
        });
    }];
}
static void RRRetryDurableActions(void)
{
    if (!RRForeground || !RRPathOnline || RRIsIsolatedTest()) return;
    NSManagedObjectContext *context=[NSManagedObjectContext MR_rootSavingContext]; if(!context)return;
    __block NSArray *rows=nil;
    [context performBlockAndWait:^{
        NSFetchRequest *request=[NSFetchRequest fetchRequestWithEntityName:@"ReaderPendingAction"];
        request.resultType=NSDictionaryResultType; request.propertiesToFetch=@[@"accountID"]; request.returnsDistinctResults=YES;
        rows=[context executeFetchRequest:request error:nil];
    }];
    if (!rows.count) return;
    NSSet *pendingAccountIDs = [NSSet setWithArray:[rows valueForKey:@"accountID"]];
    if (!RRRecoveringAccounts) RRRecoveringAccounts = [NSMutableSet set];
    for (NSDictionary *account in [RRAccountStore visibleAccounts:nil]) {
        NSString *accountID = account[@"id"];
        if (![pendingAccountIDs containsObject:accountID] || [RRRecoveringAccounts containsObject:accountID]) continue;
        NSString *kind = account[@"kind"];
        Class service = [kind isEqualToString:@"freshrss"] ? RRFreshRSSService.class : RRFeedbinService.class;
        if (![kind isEqualToString:@"freshrss"] && ![kind isEqualToString:@"feedbin"]) continue;
        [RRRecoveringAccounts addObject:accountID];
        [service sendPendingActionsForAccountID:accountID completion:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ [RRRecoveringAccounts removeObject:accountID]; });
        }];
    }
}
void RRReaderOfflineDidBecomeActive(UIScene *scene)
{
    if(RRIsIsolatedTest()) return;
    if(!RRActiveScenes) RRActiveScenes=[NSHashTable weakObjectsHashTable];
    [RRActiveScenes addObject:scene];
    RRForeground=YES; RRPruneImages(nil);
    static nw_path_monitor_t monitor; static dispatch_once_t once;
    dispatch_once(&once, ^{
        monitor=nw_path_monitor_create(); nw_path_monitor_set_queue(monitor,dispatch_get_main_queue());
        nw_path_monitor_set_update_handler(monitor,^(nw_path_t path){
            BOOL oldOnline=RRPathOnline;
            RRPathOnline=nw_path_get_status(path)==nw_path_status_satisfied;
            if(RRPathOnline && !oldOnline) RRRetryDurableActions();
        }); nw_path_monitor_start(monitor);
    });
    if(!RRRecoveryTimer) RRRecoveryTimer=[NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *timer){ RRRetryDurableActions(); }];
    RRRetryDurableActions();
}
void RRReaderOfflineDidResignActive(UIScene *scene)
{
    if(RRIsIsolatedTest()) return;
    [RRActiveScenes removeObject:scene]; if(RRActiveScenes.count) return;
    RRForeground=NO; [RRRecoveryTimer invalidate]; RRRecoveryTimer=nil; [RRArticleImageCache() clearMemory];
}
