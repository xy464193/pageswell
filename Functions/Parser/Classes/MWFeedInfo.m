// Independent Pageswell data model implementation.
#import "MWFeedInfo.h"
@implementation MWFeedInfo
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        for (NSString *key in @[@"title", @"link", @"summary", @"language", @"managingEditor", @"ttl", @"copyright", @"icon", @"generator", @"url", @"pubDate", @"lastBuildDate"]) {
            id value = [coder decodeObjectForKey:key];
            if (value) [self setValue:value forKey:key];
        }
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    for (NSString *key in @[@"title", @"link", @"summary", @"language", @"managingEditor", @"ttl", @"copyright", @"icon", @"generator", @"url", @"pubDate", @"lastBuildDate"]) {
        id value = [self valueForKey:key];
        if (value) [coder encodeObject:value forKey:key];
    }
}
@end
