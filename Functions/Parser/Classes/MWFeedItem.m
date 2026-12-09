// Independent Pageswell data model implementation.
#import "MWFeedItem.h"
@implementation MWFeedItem
@synthesize categories = _categories;
- (NSMutableArray *)categories { if (!_categories) _categories = [NSMutableArray new]; return _categories; }
- (void)setCategories:(NSMutableArray *)categories { _categories=[categories mutableCopy]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        for (NSString *key in @[@"identifier", @"title", @"link", @"summary", @"content", @"author", @"date", @"updated", @"enclosures", @"categories"]) {
            id value = [coder decodeObjectForKey:key];
            if (value) [self setValue:value forKey:key];
        }
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    for (NSString *key in @[@"identifier", @"title", @"link", @"summary", @"content", @"author", @"date", @"updated", @"enclosures", @"categories"]) {
        id value = [self valueForKey:key];
        if (value) [coder encodeObject:value forKey:key];
    }
}
@end
