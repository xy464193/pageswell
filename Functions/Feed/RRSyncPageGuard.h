#import <Foundation/Foundation.h>
#import <math.h>

// Server stream timestamp is seconds, not an item's published date or the client clock.
static inline NSDate *RRFreshRSSServerWatermark(id value)
{
    if (![value isKindOfClass:NSNumber.class] && ![value isKindOfClass:NSString.class]) return nil;
    NSScanner *scanner = [NSScanner scannerWithString:[value description]];
    long long seconds = 0;
    if (![scanner scanLongLong:&seconds] || !scanner.isAtEnd || seconds < 946684800LL || seconds >= 4102444800LL) return nil;
    return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)seconds];
}

static inline long long RRFreshRSSOverlapStart(NSDate *cursor)
{
    return (long long)floor(MAX(0, cursor.timeIntervalSince1970 - 3600));
}

// A continuation is admitted once, across the entire traversal (not only the adjacent page).
static inline BOOL RRSyncAdmitPageKey(NSMutableSet<NSString *> *seen, NSString *key)
{
    if (!key.length || [seen containsObject:key]) return NO;
    [seen addObject:key];
    return YES;
}

static inline BOOL RRFreshRSSValidContinuation(id value)
{
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *token = value;
    return token.length && [token rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location == NSNotFound;
}
