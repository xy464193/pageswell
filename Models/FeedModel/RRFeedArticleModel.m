//
//  RRFeedArticleModel.m
//  rework-reader
//
//  Created by 张超 on 2019/2/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRFeedArticleModel.h"
#import "RRCoreDataModel.h"
#import "NSString+HTML.h"
@import oc_base;
@import MagicalRecord;

//@property (nonatomic, copy) NSString *identifier;
//@property (nonatomic, copy) NSString *title;
//@property (nonatomic, copy) NSString *link;
//@property (nonatomic, copy) NSDate *date;
//@property (nonatomic, copy) NSDate *updated;
//@property (nonatomic, copy) NSString *summary;
//@property (nonatomic, copy) NSString *content;
//@property (nonatomic, copy) NSString *author;
//@property (nonatomic, copy) NSArray *enclosures;

@implementation RRFeedArticleModel

+ (instancetype)readerModelFromArticle:(id)article
{
    if ([article isKindOfClass:RRFeedArticleModel.class]) return article;
    if ([article isKindOfClass:EntityFeedArticle.class]) return [[self alloc] initWithEntity:article];
    return nil;
}

+ (NSURL *)webURLForLink:(NSString *)link
{
    NSString *address = [link stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([address hasPrefix:@"//"]) address = [@"https:" stringByAppendingString:address];
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (!url.host.length || url.user || url.password || !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) return nil;
    return url;
}

static NSURL *RRThumbnailURL(NSString *value, NSURL *baseURL)
{
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *address = [[value stringByDecodingHTMLEntities] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!address.length || [address hasPrefix:@"#"]) return nil;
    if ([address hasPrefix:@"//"] && !baseURL) address = [@"https:" stringByAppendingString:address];
    return [RRFeedArticleModel webURLForLink:[NSURL URLWithString:address relativeToURL:baseURL].absoluteURL.absoluteString];
}

static NSURL *RRThumbnailURLFromHTML(NSString *html, NSURL *baseURL)
{
    if (!html.length || [html rangeOfString:@"<img" options:NSCaseInsensitiveSearch].location == NSNotFound) return nil;
    static NSRegularExpression *tagPattern;
    static NSRegularExpression *attributePattern;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tagPattern = [NSRegularExpression regularExpressionWithPattern:@"<img\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>" options:NSRegularExpressionCaseInsensitive error:nil];
        attributePattern = [NSRegularExpression regularExpressionWithPattern:@"\\s([a-z][a-z0-9:-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))"
                                                                      options:NSRegularExpressionCaseInsensitive error:nil];
    });
    __block NSURL *result = nil;
    [tagPattern enumerateMatchesInString:html options:0 range:NSMakeRange(0, html.length)
                              usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        if (!match) return;
        NSString *tag = [html substringWithRange:match.range];
        NSMutableDictionary<NSString *, NSString *> *attributes = [NSMutableDictionary dictionary];
        for (NSTextCheckingResult *attribute in [attributePattern matchesInString:tag options:0 range:NSMakeRange(0, tag.length)]) {
            NSString *key = [[tag substringWithRange:[attribute rangeAtIndex:1]] lowercaseString];
            for (NSUInteger group = 2; group < attribute.numberOfRanges; group++) {
                NSRange range = [attribute rangeAtIndex:group];
                if (range.location == NSNotFound) continue;
                attributes[key] = [tag substringWithRange:range];
                break;
            }
        }
        if ([attributes[@"width"] isEqualToString:@"1"] || [attributes[@"height"] isEqualToString:@"1"]) return;
        for (NSString *key in @[@"data-src", @"data-original", @"src"]) {
            result = RRThumbnailURL(attributes[key], baseURL);
            if (result) break;
        }
        *stop = result != nil;
    }];
    return result;
}

+ (NSURL *)thumbnailURLForContent:(NSString *)content summary:(NSString *)summary
                       enclosures:(NSArray *)enclosures articleLink:(NSString *)articleLink
{
    NSURL *baseURL = [self webURLForLink:articleLink];
    NSURL *url = RRThumbnailURLFromHTML(content, baseURL);
    if (!url && ![content isEqualToString:summary]) url = RRThumbnailURLFromHTML(summary, baseURL);
    if (url || ![enclosures isKindOfClass:NSArray.class]) return url;
    for (id enclosure in enclosures) {
        if (![enclosure isKindOfClass:NSDictionary.class]) continue;
        id type = enclosure[@"type"];
        if (![type isKindOfClass:NSString.class] || ![[type lowercaseString] hasPrefix:@"image/"]) continue;
        url = RRThumbnailURL(enclosure[@"url"], baseURL);
        if (url) return url;
    }
    return nil;
}

static BOOL RRHasReadableArticleHTML(NSString *html)
{
    if (!html.length) return NO;
    // Ignore non-rendered markup when deciding whether a summary is needed.
    // Keep the original HTML intact when it actually contains readable content.
    static NSRegularExpression *nonRendered;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        nonRendered = [NSRegularExpression regularExpressionWithPattern:@"<!--[\\s\\S]*?(?:-->|$)|<(script|style)\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>[\\s\\S]*?(?:</\\1\\s*>|$)"
                                                               options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSString *visible = [nonRendered stringByReplacingMatchesInString:html options:0 range:NSMakeRange(0, html.length) withTemplate:@""];
    NSMutableCharacterSet *blank = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
    [blank addCharactersInString:@"\u200B\uFEFF"];
    NSString *text = [[visible stringByConvertingHTMLToPlainText] stringByTrimmingCharactersInSet:blank];
    return text.length > 0 || [visible rangeOfString:@"<(img|picture|video|audio|iframe|svg|object|embed)\\b"
                                          options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
}

- (NSString *)readableHTMLUsingSummary:(BOOL *)usesSummary
{
    if (usesSummary) *usesSummary = NO;
    if (RRHasReadableArticleHTML(self.content)) return self.content;
    if (!RRHasReadableArticleHTML(self.summary)) return nil;
    if (usesSummary) *usesSummary = YES;
    return self.summary;
}

- (void)encodeWithCoder:(NSCoder *)aCoder
{
    [[self propertys] enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        id target = [self valueForKey:obj];
        if ([target conformsToProtocol:@protocol(NSCoding)]) {
            [aCoder encodeObject:target forKey:obj];
        }
    }];
}

- (instancetype)initWithCoder:(NSCoder *)aDecoder
{
    self = [super init];
    if (self) {
        [[self propertys] enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            if (![obj isEqualToString:@"feedEntity"]) {
                 [self setValue:[aDecoder decodeObjectForKey:obj] forKey:obj];
            }
        }];
        if (self.uuid.length) {
            EntityFeedArticle *article = [EntityFeedArticle MR_findFirstByAttribute:@"uuid" withValue:self.uuid];
            self.feedEntity = article.feed;
        }
    }
    return self;
}

- (instancetype)initWithItem:(MWFeedItem *)item
{
    self = [super init];
    if (self) {
        self.title = item.title;
        self.identifier = item.identifier;
        self.link = item.link;
        self.date = item.date;
        self.updateTime = item.updated;
        self.summary = item.summary;
        self.content = item.content;
        self.author = item.author;
        self.enclosures = item.enclosures;
        self.categories = item.categories;
        self.readed = NO;
        self.liked = NO;
    }
    return self;
}

- (instancetype)initWithEntity:(EntityFeedArticle*)article
{
    self = [super init];
    if (self) {
        self.title = article.title;
        self.identifier = article.identifier;
        self.link = article.link;
        self.date = article.date;
        self.updateTime = article.updateTime;
        self.summary = article.summary;
        self.content = article.content;
        self.author = article.author;
        self.readed = article.readed;
        self.readlater = article.readlater;
        if (article.enclosures) {
            NSData* d = [article.enclosures dataUsingEncoding:NSUTF8StringEncoding];
            self.enclosures = [NSJSONSerialization JSONObjectWithData:d options:kNilOptions error:nil];
        }
//        self.enclosures =
        if (article.categories) {
            self.categories = [article.categories componentsSeparatedByString:@","];
        }
        self.feedEntity = article.feed;
        self.retainedFeedTitle = [article valueForKey:@"retainedFeedTitle"];
        self.uuid = article.uuid;
        self.liked = article.liked;
        self.lastread = article.lastread;
    }
    return self;
}

- (NSString *)description
{
    return [[super description] stringByAppendingFormat:@"%@ %@ %@ %@",self.title,self.date,self.updateTime,self.link];
}

@end
