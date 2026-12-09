// Pageswell feed data contract. Legacy class name retained for archive compatibility.
#import <Foundation/Foundation.h>
@interface MWFeedItem : NSObject <NSCoding>
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *link;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, copy) NSString *content;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSDate *date;
@property (nonatomic, copy) NSDate *updated;
@property (nonatomic, copy) NSArray *enclosures;
@property (nonatomic, strong) NSMutableArray *categories;
@end
