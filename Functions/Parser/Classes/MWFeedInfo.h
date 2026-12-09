// Pageswell feed data contract. Legacy class name retained for archive compatibility.
#import <Foundation/Foundation.h>
@interface MWFeedInfo : NSObject <NSCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *link;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, copy) NSString *managingEditor;
@property (nonatomic, copy) NSString *ttl;
@property (nonatomic, copy) NSString *copyright;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic, copy) NSString *generator;
@property (nonatomic, copy) NSURL *url;
@property (nonatomic, copy) NSDate *pubDate;
@property (nonatomic, copy) NSDate *lastBuildDate;
@end
