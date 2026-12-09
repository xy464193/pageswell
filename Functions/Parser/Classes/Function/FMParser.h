// Pageswell independent RSS/Atom parser.
#import <Foundation/Foundation.h>
#import "../MWFeedInfo.h"
#import "../MWFeedItem.h"
NS_ASSUME_NONNULL_BEGIN
@interface FMParser : NSObject
+ (nullable NSDictionary *)parseData:(NSData *)data subscriptionURL:(NSURL *)subscriptionURL documentURL:(NSURL *)documentURL error:(NSError **)error;
+ (nullable NSDictionary *)parseData:(NSData *)data subscriptionURL:(NSURL *)subscriptionURL documentURL:(NSURL *)documentURL transportEncoding:(nullable NSString *)encoding error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
