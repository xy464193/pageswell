#import <Foundation/Foundation.h>

static inline BOOL RRBackgroundSubmissionAllowed(BOOL pending, NSTimeInterval lastAttempt, NSTimeInterval now, BOOL lastAccepted, BOOL sameProcess)
{
    if (pending) return NO;
    // A confirmed successful admission with no matching pending task is restored
    // immediately. The caller serializes scheduler queries/submission callbacks.
    // Failed or unknown attempts retain their persistent backoff across relaunches.
    (void)sameProcess;
    if (lastAccepted) return YES;
    return lastAttempt <= 0 || now < lastAttempt || now - lastAttempt >= 15 * 60;
}

static inline BOOL RRBackgroundFeedIsDue(BOOL enabled, BOOL useTTL, NSDate *lastUpdate, NSString *ttl, NSDate *now)
{
    if (!enabled) return NO;
    if (!useTTL || !lastUpdate || !now || !ttl.length) return YES;
    NSScanner *scanner = [NSScanner scannerWithString:ttl];
    long long minutes = 0;
    if (![scanner scanLongLong:&minutes] || !scanner.isAtEnd || minutes <= 0) return YES;
    NSTimeInterval elapsed = [now timeIntervalSinceDate:lastUpdate];
    // A clock change must not suppress a feed indefinitely.
    return elapsed < 0 || elapsed >= (double)minutes * 60.0;
}
