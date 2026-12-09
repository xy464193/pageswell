// Included once from AppDelegate.m in Debug simulator builds only. The fixture
// serves synthetic HTTP responses through the real NSURLSession clients. The
// host controls article publication by atomically replacing phase.json; there
// is no test-only invocation of the background task handler.
@interface RRPW109AuditProtocol : NSURLProtocol
@end
@implementation RRPW109AuditProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return RRPW109AuditEnabled(); }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}
- (void)startLoading
{
    NSURL *file = [RRPW109AuditDirectory() URLByAppendingPathComponent:@"phase.json"];
    NSData *phaseData = [NSData dataWithContentsOfURL:file];
    NSArray *times = phaseData ? [NSJSONSerialization JSONObjectWithData:phaseData options:0 error:nil] : nil;
    if (![times isKindOfClass:NSArray.class] || times.count > 2 || ![self.request.HTTPMethod isEqualToString:@"GET"]) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil]];
        return;
    }
    for (id value in times) if (![value isKindOfClass:NSNumber.class]) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil]];
        return;
    }
    NSURL *url = self.request.URL;
    NSString *host = url.host;
    NSString *path = url.path;
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in components.queryItems) if (item.value) query[item.name] = item.value;
    NSMutableArray *fresh = [NSMutableArray array];
    NSMutableArray *feedbin = [NSMutableArray array];
    NSMutableArray *refs = [NSMutableArray array];
    NSMutableArray *unread = [NSMutableArray array];
    NSMutableString *xml = [@"<?xml version=\"1.0\" encoding=\"UTF-8\"?><rss version=\"2.0\"><channel><title>PW109 local</title><link>https://pw109-local.invalid/</link><description>Audit</description>" mutableCopy];
    NSDateFormatter *rssDate = [NSDateFormatter new];
    rssDate.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    rssDate.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    rssDate.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss Z";
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSUInteger i = 0;
    for (NSNumber *value in times) {
        i++;
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:value.doubleValue];
        NSString *stamp = [iso stringFromDate:date];
        NSString *freshID = [NSString stringWithFormat:@"tag:google.com,2005:reader/item/%016llx", (unsigned long long)i];
        NSString *link = [NSString stringWithFormat:@"https://pw109-local.invalid/article/%lu", (unsigned long)i];
        NSString *freshLink = [NSString stringWithFormat:@"https://pw109-fresh.invalid/article/%lu", (unsigned long)i];
        NSString *binLink = [NSString stringWithFormat:@"https://pw109-feedbin.invalid/article/%lu", (unsigned long)i];
        [xml appendFormat:@"<item><title>PW109-local-%lu</title><guid isPermaLink=\"false\">pw109-local-%lu</guid><link>%@</link><pubDate>%@</pubDate><description>Audit body</description></item>", (unsigned long)i, (unsigned long)i, link, [rssDate stringFromDate:date]];
        [refs addObject:@{@"id": [NSString stringWithFormat:@"%lu", (unsigned long)i]}];
        [unread addObject:@(i)];
        if (!query[@"ot"] || value.longLongValue >= [query[@"ot"] longLongValue]) {
            [fresh addObject:@{@"id":freshID, @"title":[NSString stringWithFormat:@"PW109-freshrss-%lu",(unsigned long)i], @"published":@((long long)value.doubleValue), @"updated":@((long long)value.doubleValue), @"timestampUsec":[NSString stringWithFormat:@"%lld", (long long)(value.doubleValue*1000000)], @"crawlTimeMsec":[NSString stringWithFormat:@"%lld", (long long)(value.doubleValue*1000)], @"origin":@{@"streamId":@"feed/1"}, @"categories":@[@"user/-/state/com.google/reading-list"], @"alternate":@[@{@"href":freshLink}], @"summary":@{@"content":@"Audit body"}}];
        }
        NSDate *since = query[@"since"] ? [iso dateFromString:query[@"since"]] : nil;
        if (!since || [date compare:since] != NSOrderedAscending) {
            [feedbin addObject:@{@"id":@(i), @"feed_id":@1, @"title":[NSString stringWithFormat:@"PW109-feedbin-%lu",(unsigned long)i], @"url":binLink, @"published":stamp, @"created_at":stamp, @"content":@"Audit body"}];
        }
    }
    [xml appendString:@"</channel></rss>"];
    id body = nil;
    NSInteger provider = 0, articleResponse = 0;
    NSString *mime = @"application/json";
    if ([host isEqualToString:@"pw109-local.invalid"] && [path isEqualToString:@"/rss"]) {
        provider = 1; articleResponse = 1; body = xml; mime = @"application/rss+xml; charset=utf-8";
    } else if ([host isEqualToString:@"pw109-fresh.invalid"]) {
        provider = 2;
        if ([path hasSuffix:@"/subscription/list"]) body = @{@"subscriptions":@[@{@"id":@"feed/1",@"title":@"PW109 fresh",@"url":@"https://pw109-fresh.invalid/rss",@"categories":@[]}]};
        else if ([path hasSuffix:@"/tag/list"]) body = @{@"tags":@[]};
        else if ([path hasSuffix:@"/stream/contents/reading-list"]) { articleResponse=1; body=@{@"updated":@((long long)NSDate.date.timeIntervalSince1970),@"items":fresh}; }
        else if ([path hasSuffix:@"/stream/items/ids"]) body=@{@"itemRefs":[query[@"s"] hasSuffix:@"/unread"] ? refs : @[]};
    } else if ([host isEqualToString:@"api.feedbin.com"]) {
        provider=3;
        if ([path isEqualToString:@"/v2/subscriptions.json"]) body=@[@{@"id":@1,@"feed_id":@1,@"title":@"PW109 feedbin",@"feed_url":@"https://pw109-feedbin.invalid/rss",@"site_url":@"https://pw109-feedbin.invalid/"}];
        else if ([path isEqualToString:@"/v2/taggings.json"] || [path isEqualToString:@"/v2/starred_entries.json"]) body=@[];
        else if ([path isEqualToString:@"/v2/unread_entries.json"]) body=unread;
        else if ([path isEqualToString:@"/v2/entries.json"]) { articleResponse=1; body=feedbin; }
    }
    NSData *data = [body isKindOfClass:NSString.class] ? [body dataUsingEncoding:NSUTF8StringEncoding] : (body ? [NSJSONSerialization dataWithJSONObject:body options:0 error:nil] : nil);
    if (!data) {
        PWDiagnosticsRecord(@"pw109_audit", @"unexpected_request", @{@"provider":@(provider)});
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil]];
        return;
    }
    if (articleResponse) PWDiagnosticsRecord(@"pw109_audit", @"article_response", @{@"provider":@(provider), @"phase":@(times.count)});
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":mime,@"Cache-Control":@"no-store"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:data];
    [self.client URLProtocolDidFinishLoading:self];
}
@end
