// Pageswell text conversion interface.
#import <Foundation/Foundation.h>
@interface NSString (HTML)
- (NSString *)stringByDecodingHTMLEntities;
- (NSString *)stringByConvertingHTMLToPlainText;
@end
