// Independent text conversion; not an HTML security sanitizer.
#import "NSString+HTML.h"
#import "GTMNSString+HTML.h"
@implementation NSString (HTML)
- (NSString *)stringByDecodingHTMLEntities { return [self gtm_stringByUnescapingFromHTML]; }
- (NSString *)stringByConvertingHTMLToPlainText {
    NSString *s = [self stringByReplacingOccurrencesOfString:@"<!--[\\s\\S]*?-->" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0,self.length)];
    s = [s stringByReplacingOccurrencesOfString:@"<[^>]*>" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    s = [s gtm_stringByUnescapingFromHTML];
    return [[s stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
@end
