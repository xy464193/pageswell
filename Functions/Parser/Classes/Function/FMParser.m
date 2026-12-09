// Pageswell independent implementation of RSS 2.0, RSS 1.0 and Atom.
#import "FMParser.h"
#import "../GTMNSString+HTML.h"
#include <string.h>
#import <CoreFoundation/CoreFoundation.h>

static const NSUInteger PWFeedMaxBytes = 16 * 1024 * 1024;
static NSString * const PWAtom = @"http://www.w3.org/2005/Atom";
static NSString * const PWRSS = @"http://purl.org/rss/1.0/";
static NSString * const PWRDF = @"http://www.w3.org/1999/02/22-rdf-syntax-ns#";
static NSString * const PWDC = @"http://purl.org/dc/elements/1.1/";
static NSString * const PWContent = @"http://purl.org/rss/1.0/modules/content/";
static NSError *PWFeedError(void) { return [NSError errorWithDomain:@"Pageswell.FeedParser" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Invalid or unsupported feed document"}]; }
static NSString *PWTrim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
static NSString *PWAddress(NSString *s, NSURL *base) {
    if (!PWTrim(s).length) return nil;
    NSURL *u = [NSURL URLWithString:PWTrim(s) relativeToURL:base].absoluteURL;
    return u.host.length && !u.user && !u.password && [@[@"http",@"https"] containsObject:u.scheme.lowercaseString ?: @""] ? u.absoluteString : nil;
}
static NSDate *PWDate(NSString *value) {
    NSString *s = PWTrim(value); if (!s.length) return nil;
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *d = [iso dateFromString:s]; if (d) return d;
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    d = [iso dateFromString:s]; if (d) return d;
    NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0]; f.lenient = NO;
    for (NSString *format in @[@"EEE, dd MMM yyyy HH:mm:ss Z",@"dd MMM yyyy HH:mm:ss Z",@"EEE, dd MMM yyyy HH:mm Z",@"dd MMM yyyy HH:mm Z",@"EEE, dd MMM yyyy HH:mm:ss zzz",@"dd MMM yyyy HH:mm:ss zzz",@"EEE, dd MMM yy HH:mm:ss Z",@"dd MMM yy HH:mm:ss Z",@"yyyy-MM-dd'T'HH:mm:ss",@"yyyy-MM-dd"]) {
        f.dateFormat = format; d = [f dateFromString:s]; if (d) return d;
    }
    return nil;
}
@interface PWFeedNode : NSObject
@property (nonatomic, strong) NSString *name;
@property (nonatomic, strong) NSString *ns;
@property (nonatomic, strong) NSDictionary<NSString *,NSString *> *attrs;
@property (nonatomic, strong) NSURL *base;
@property (nonatomic, strong) NSMutableArray<PWFeedNode *> *children;
@property (nonatomic, strong) NSMutableArray *parts;
@end
@implementation PWFeedNode
@end
static PWFeedNode *PWChild(PWFeedNode *n, NSString *name, NSString *ns) {
    for (PWFeedNode *c in n.children) if ([c.name isEqual:name] && [c.ns isEqual:ns]) return c;
    return nil;
}
static NSString *PWRawText(PWFeedNode *n) {
    if (!n) return nil;
    NSMutableString *s = [NSMutableString new];
    for (id part in n.parts) [s appendString:[part isKindOfClass:NSString.class] ? part : PWRawText(part) ?: @""];
    return s;
}
static NSString *PWText(PWFeedNode *n) { return PWTrim(PWRawText(n)); }
static NSString *PWMarkup(PWFeedNode *n) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"<%@",n.name];
    for (NSString *key in n.attrs) {
        if ([key hasPrefix:@"xmlns"] || [key isEqual:@"xml:base"]) continue;
        NSString *v = n.attrs[key];
        if ([@[@"src",@"href"] containsObject:key]) v = PWAddress(v,n.base) ?: @"";
        [s appendFormat:@" %@=\"%@\"",key,[v gtm_stringByEscapingForHTML]];
    }
    [s appendString:@">"];
    for (id part in n.parts) [s appendString:[part isKindOfClass:NSString.class] ? [part gtm_stringByEscapingForHTML] : PWMarkup(part)];
    [s appendFormat:@"</%@>",n.name]; return s;
}
static NSString *PWBody(PWFeedNode *n) {
    if (!n) return nil;
    if (!n.children.count) {
        NSString *text=PWText(n);
        if ([n.ns isEqual:PWAtom] && (!n.attrs[@"type"] || [n.attrs[@"type"] isEqual:@"text"])) return [text gtm_stringByEscapingForHTML];
        return text;
    }
    NSMutableString *s = [NSMutableString new];
    for (id part in n.parts) [s appendString:[part isKindOfClass:NSString.class] ? [part gtm_stringByEscapingForHTML] : PWMarkup(part)];
    return s;
}
static NSString *PWVal(PWFeedNode *n,NSString *name,NSString *ns) { return PWText(PWChild(n,name,ns)); }
static NSString *PWLink(PWFeedNode *n,BOOL atom,NSString *ns) {
    for (PWFeedNode *c in n.children) {
        if (![c.name isEqual:@"link"] || ![c.ns isEqual:ns]) continue;
        NSString *rel=c.attrs[@"rel"];
        if (atom && rel.length && ![rel isEqual:@"alternate"]) continue;
        NSString *link=PWAddress(atom ? c.attrs[@"href"] : PWText(c),c.base);
        if (link) return link;
    }
    return nil;
}
// Only the XML prolog can declare a DTD. Inspect the decoded prolog, not
// literal markup inside article CDATA or XML comments.
static BOOL PWPrologSafe(NSString *text) {
    NSUInteger i=0;
    while (i<text.length) {
        unichar c=[text characterAtIndex:i];
        if (c==' ' || c=='\t' || c=='\r' || c=='\n') { i++; continue; }
        if (c!='<') return NO;
        NSString *end=nil; NSUInteger prefix=0;
        if (i+4<=text.length && [text compare:@"<!--" options:NSLiteralSearch range:NSMakeRange(i,4)]==NSOrderedSame) { end=@"-->"; prefix=4; }
        else if (i+2<=text.length && [text compare:@"<?" options:NSLiteralSearch range:NSMakeRange(i,2)]==NSOrderedSame) { end=@"?>"; prefix=2; }
        else if (i+1<text.length) {
            unichar next=[text characterAtIndex:i+1];
            return next!='!' && next!='/' && next!='?' && next!='<';
        } else return NO;
        NSRange close=[text rangeOfString:end options:NSLiteralSearch range:NSMakeRange(i+prefix,text.length-i-prefix)];
        if (close.location==NSNotFound) return NO;
        i=NSMaxRange(close);
    }
    return NO;
}
// Decode once, reject DTD in the exact Unicode text handed to XMLParser, and
// normalize the declaration to UTF-8. No second encoding interpretation is allowed.
static NSData *PWNormalizedXML(NSData *data, NSString *transportEncoding) {
    if (!data.length || data.length>PWFeedMaxBytes) return nil;
    const unsigned char *b=data.bytes; NSUInteger length=data.length;
    NSStringEncoding enc=0;
    if (length>=4 && ((b[0]==0 && b[1]==0 && b[2]==0 && b[3]==0x3c) || (b[0]==0 && b[1]==0 && b[2]==0xfe && b[3]==0xff))) enc=NSUTF32BigEndianStringEncoding;
    else if (length>=4 && ((b[0]==0x3c && b[1]==0 && b[2]==0 && b[3]==0) || (b[0]==0xff && b[1]==0xfe && b[2]==0 && b[3]==0))) enc=NSUTF32LittleEndianStringEncoding;
    else if (length>=2 && ((b[0]==0xfe && b[1]==0xff) || (b[0]==0 && b[1]==0x3c))) enc=NSUTF16BigEndianStringEncoding;
    else if (length>=2 && ((b[0]==0xff && b[1]==0xfe) || (b[0]==0x3c && b[1]==0))) enc=NSUTF16LittleEndianStringEncoding;
    BOOL bomUTF8=length>=3 && b[0]==0xef && b[1]==0xbb && b[2]==0xbf;
    if (!enc) {
        if (b[0]==0x4c || memchr(b,0,length)) return nil;
        NSString *head=[[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0,MIN(length,1024))] encoding:NSISOLatin1StringEncoding];
        if (bomUTF8) head=[head substringFromIndex:3];
        NSString *name=nil;
        if ([head hasPrefix:@"<?xml"] && head.length>5 && [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[head characterAtIndex:5]]) {
            NSRange close=[head rangeOfString:@"?>"];
            if (close.location==NSNotFound) return nil;
            NSString *prolog=[head substringToIndex:close.location];
            NSRegularExpression *pattern=[NSRegularExpression regularExpressionWithPattern:@"encoding\\s*=\\s*['\"]([^'\"]+)['\"]" options:0 error:nil];
            NSTextCheckingResult *match=[pattern firstMatchInString:prolog options:0 range:NSMakeRange(0,prolog.length)];
            if (match) name=[[prolog substringWithRange:[match rangeAtIndex:1]] lowercaseString];
        }
        if (!name.length && !bomUTF8) name=transportEncoding.lowercaseString;
        if ([name isEqual:@"utf8"]) name=@"utf-8";
        if ([name isEqual:@"latin1"]) name=@"iso-8859-1";
        if (bomUTF8 && name.length && ![name isEqual:@"utf-8"]) return nil;
        NSArray *admitted=@[@"utf-8",@"us-ascii",@"iso-8859-1",@"windows-1252",@"gb18030",@"gb2312",@"gbk",@"big5",@"shift_jis",@"euc-jp",@"euc-kr"];
        if (name.length && ![admitted containsObject:name]) return nil;
        if (name.length) {
            CFStringEncoding cf=CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)name);
            if (cf==kCFStringEncodingInvalidId) return nil;
            enc=CFStringConvertEncodingToNSStringEncoding(cf);
        } else enc=NSUTF8StringEncoding;
    }
    NSString *text=[[NSString alloc] initWithData:data encoding:enc];
    if (!text) return nil;
    if (text.length && [text characterAtIndex:0]==0xfeff) text=[text substringFromIndex:1];
    if (!PWPrologSafe(text)) return nil;
    if ([text hasPrefix:@"<?xml"] && text.length>5 && [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[text characterAtIndex:5]]) {
        NSRange end=[text rangeOfString:@"?>"];
        if (end.location==NSNotFound || end.location>1024) return nil;
        NSString *decl=[text substringToIndex:end.location];
        NSRegularExpression *pattern=[NSRegularExpression regularExpressionWithPattern:@"encoding\\s*=\\s*(['\"])[^'\"]+['\"]" options:0 error:nil];
        NSString *fixed=[pattern stringByReplacingMatchesInString:decl options:0 range:NSMakeRange(0,decl.length) withTemplate:@"encoding=\"UTF-8\""];
        text=[fixed stringByAppendingString:[text substringFromIndex:end.location]];
    }
    NSData *normalized=[text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
    return normalized.length && normalized.length<=PWFeedMaxBytes ? normalized : nil;
}
@interface PWFeedXML : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<PWFeedNode *> *stack;
@property (nonatomic, strong) PWFeedNode *root;
@property (nonatomic, strong) NSURL *base;
@property NSUInteger nodes;
@property NSUInteger chars;
@property BOOL bad;
@property BOOL ended;
@end
@implementation PWFeedXML
- (void)reject:(NSXMLParser *)p { self.bad=YES; [p abortParsing]; }
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)name namespaceURI:(NSString *)ns qualifiedName:(NSString *)q attributes:(NSDictionary *)attrs {
    if (++_nodes>100000 || self.stack.count>=128) { [self reject:p]; return; }
    PWFeedNode *n=[PWFeedNode new]; n.name=name; n.ns=ns ?: @""; n.attrs=attrs; n.children=[NSMutableArray new]; n.parts=[NSMutableArray new];
    PWFeedNode *parent=self.stack.lastObject; n.base=parent.base ?: self.base;
    if ([attrs[@"xml:base"] length]) n.base=[NSURL URLWithString:attrs[@"xml:base"] relativeToURL:n.base].absoluteURL ?: n.base;
    if (parent) { [parent.children addObject:n]; [parent.parts addObject:n]; } else if (self.root) { [self reject:p]; return; } else self.root=n;
    [self.stack addObject:n];
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)ns qualifiedName:(NSString *)q {
    PWFeedNode *n=self.stack.lastObject; if (![n.name isEqual:name] || ![n.ns isEqual:ns ?: @""]) { [self reject:p]; return; } [self.stack removeLastObject];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s {
    _chars+=s.length; if (_chars>PWFeedMaxBytes) { [self reject:p]; return; }
    [self.stack.lastObject.parts addObject:s];
}
- (void)parser:(NSXMLParser *)p foundCDATA:(NSData *)data { NSString *s=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]; if (!s) [self reject:p]; else [self parser:p foundCharacters:s]; }
- (void)parser:(NSXMLParser *)p parseErrorOccurred:(NSError *)error { self.bad=YES; }
- (void)parser:(NSXMLParser *)p validationErrorOccurred:(NSError *)error { self.bad=YES; }
- (void)parserDidEndDocument:(NSXMLParser *)p { self.ended=YES; }
- (NSData *)parser:(NSXMLParser *)p resolveExternalEntityName:(NSString *)name systemID:(NSString *)systemID { [self reject:p]; return nil; }
- (void)parser:(NSXMLParser *)p foundInternalEntityDeclarationWithName:(NSString *)name value:(NSString *)value { [self reject:p]; }
- (void)parser:(NSXMLParser *)p foundExternalEntityDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID { [self reject:p]; }
@end
@implementation FMParser
+ (NSDictionary *)parseData:(NSData *)data subscriptionURL:(NSURL *)subscriptionURL documentURL:(NSURL *)documentURL error:(NSError **)error {
    if (error) *error=nil;
    return [self parseData:data subscriptionURL:subscriptionURL documentURL:documentURL transportEncoding:nil error:error];
}
+ (NSDictionary *)parseData:(NSData *)data subscriptionURL:(NSURL *)subscriptionURL documentURL:(NSURL *)documentURL transportEncoding:(NSString *)encoding error:(NSError **)error {
    if (error) *error=nil;
    data=PWNormalizedXML(data,encoding);
    if (!data) { if(error)*error=PWFeedError(); return nil; }
    PWFeedXML *d=[PWFeedXML new]; d.base=documentURL; d.stack=[NSMutableArray new];
    NSXMLParser *p=[[NSXMLParser alloc] initWithData:data]; p.delegate=d; p.shouldProcessNamespaces=YES; p.shouldReportNamespacePrefixes=YES; p.shouldResolveExternalEntities=NO; p.externalEntityResolvingPolicy=NSXMLParserResolveExternalEntitiesNever;
    if (![p parse] || d.bad || !d.ended || d.stack.count) { if(error)*error=PWFeedError(); return nil; }
    PWFeedNode *root=d.root;
    BOOL atom=[root.name isEqual:@"feed"] && [root.ns isEqual:PWAtom];
    BOOL rdf=[root.name isEqual:@"RDF"] && [root.ns isEqual:PWRDF];
    BOOL rss=[root.name isEqual:@"rss"] && !root.ns.length;
    NSString *ns=atom ? PWAtom : rdf ? PWRSS : @"";
    PWFeedNode *channel=atom ? root : PWChild(root,@"channel",ns);
    if ((!atom && !rdf && !rss) || !channel) { if(error)*error=PWFeedError(); return nil; }
    MWFeedInfo *info=[MWFeedInfo new]; info.url=subscriptionURL;
    info.title=PWVal(channel,@"title",ns); info.link=PWLink(channel,atom,ns);
    info.summary=PWBody(PWChild(channel,atom ? @"subtitle" : @"description",ns)) ?: PWBody(PWChild(channel,@"description",ns));
    PWFeedNode *icon=atom ? (PWChild(channel,@"icon",ns) ?: PWChild(channel,@"logo",ns)) : PWChild(PWChild(channel,@"image",ns),@"url",ns);
    info.icon=PWAddress(PWText(icon),icon.base);
    info.language=channel.attrs[@"xml:lang"] ?: PWVal(channel,@"language",ns);
    info.pubDate=PWDate(PWVal(channel,@"pubDate",ns)); info.lastBuildDate=PWDate(PWVal(channel,atom ? @"updated" : @"lastBuildDate",ns));
    info.managingEditor=PWVal(channel,@"managingEditor",ns); info.ttl=PWVal(channel,@"ttl",ns); info.copyright=PWVal(channel,atom ? @"rights" : @"copyright",ns); info.generator=PWVal(channel,@"generator",ns);
    NSMutableArray *items=[NSMutableArray new];
    for (PWFeedNode *n in (rdf ? root : channel).children) {
        if (![n.name isEqual:atom ? @"entry" : @"item"] || ![n.ns isEqual:ns]) continue;
        MWFeedItem *i=[MWFeedItem new]; i.title=PWVal(n,@"title",ns); i.link=PWLink(n,atom,ns);
        i.identifier=PWVal(n,atom ? @"id" : @"guid",ns) ?: PWVal(n,@"identifier",PWDC);
        i.summary=PWBody(PWChild(n,atom ? @"summary" : @"description",ns)); i.content=PWBody(PWChild(n,atom ? @"content" : @"encoded",atom ? ns : PWContent));
        i.date=PWDate(PWVal(n,atom ? @"published" : @"pubDate",ns) ?: PWVal(n,@"date",PWDC)); i.updated=PWDate(PWVal(n,@"updated",ns)); if (!i.date) i.date=i.updated;
        i.author=atom ? PWVal(PWChild(n,@"author",ns),@"name",ns) : PWVal(n,@"author",ns); if (!i.author) i.author=PWVal(n,@"creator",PWDC);
        NSMutableArray *categories=[NSMutableArray new], *enclosures=[NSMutableArray new];
        for (PWFeedNode *c in n.children) {
            if (![c.ns isEqual:ns]) continue;
            if ([c.name isEqual:@"category"]) { NSString *v=atom ? c.attrs[@"term"] : PWText(c); if(v.length)[categories addObject:v]; }
            if ((!atom && [c.name isEqual:@"enclosure"]) || (atom && [c.name isEqual:@"link"] && [c.attrs[@"rel"] isEqual:@"enclosure"])) {
                NSString *u=PWAddress(c.attrs[atom ? @"href" : @"url"],c.base);
                if (u) [enclosures addObject:@{@"url":u,@"length":@([c.attrs[@"length"] longLongValue]),@"type":c.attrs[@"type"] ?: @""}];
            }
        }
        if (!i.summary.length) { i.summary=i.content; i.content=nil; }
        i.categories=categories; i.enclosures=enclosures; [items addObject:i];
    }
    return @{@"info":info,@"items":items};
}
@end
