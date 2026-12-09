#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

// Hosted XCTest and natural scheduler tests use distinct Debug-only identities.
static inline BOOL RRPW109InjectedAuditEnabled(void)
{
#if DEBUG && TARGET_OS_SIMULATOR
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.pw109injected.rework-reader"];
#else
    return NO;
#endif
}

// This namespace is used only for the dedicated Debug simulator audit. Normal
// Debug, UI audit, unit audit, devices and Release never use the fixture.
static inline BOOL RRPW109AuditEnabled(void)
{
#if DEBUG && TARGET_OS_SIMULATOR
    return RRPW109InjectedAuditEnabled() || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.pw109audit.rework-reader"];
#else
    return NO;
#endif
}

static inline NSURL *RRPW109AuditRoot(void)
{
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"PW109Audit" isDirectory:YES];
}

static inline NSURL *RRPW109AuditDirectory(void)
{
    NSString *run = [NSUserDefaults.standardUserDefaults stringForKey:@"PW109AuditRun"];
    if (!RRPW109AuditEnabled() || ![[NSUUID alloc] initWithUUIDString:run ?: @""]) return nil;
    return [RRPW109AuditRoot() URLByAppendingPathComponent:run isDirectory:YES];
}

static inline BOOL RRPW109AuditPrepareRun(void)
{
#if DEBUG && TARGET_OS_SIMULATOR
    if (!RRPW109AuditEnabled()) return NO;
    BOOL newRun = NO;
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *run = env[@"PAGESWELL_PW109_AUDIT_RUN"];
    NSString *interval = env[@"PAGESWELL_PW109_TEST_INTERVAL"];
    if (RRPW109InjectedAuditEnabled()) {
        // Every hosted XCTest launch has an empty isolated store. No persisted
        // natural-wake run or actual account data is reused.
        run = NSUUID.UUID.UUIDString;
        interval = @"120";
    }
    if (run.length) {
        if (![[NSUUID alloc] initWithUUIDString:run] || ![@[@"120", @"300"] containsObject:interval ?: @""]) {
            @throw [NSException exceptionWithName:@"PW109Audit" reason:@"Invalid isolated audit configuration" userInfo:nil];
        }
        newRun = ![[defaults stringForKey:@"PW109AuditRun"] isEqualToString:run];
        [defaults setObject:run forKey:@"PW109AuditRun"];
        [defaults setObject:interval forKey:@"PW109AuditInterval"];
        if (newRun) {
            NSURL *dir = RRPW109AuditDirectory();
            if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil] ||
                ![[NSData dataWithBytes:"[]" length:2] writeToURL:[dir URLByAppendingPathComponent:@"phase.json"] options:NSDataWritingAtomic error:nil]) {
                @throw [NSException exceptionWithName:@"PW109Audit" reason:@"Unable to initialize isolated audit store" userInfo:nil];
            }
            NSDictionary *current = @{@"run": run, @"interval": @([interval integerValue]), @"at": @(NSDate.date.timeIntervalSince1970)};
            NSData *json = [NSJSONSerialization dataWithJSONObject:current options:0 error:nil];
            if (![json writeToURL:[RRPW109AuditRoot() URLByAppendingPathComponent:@"current.json"] options:NSDataWritingAtomic error:nil]) {
                @throw [NSException exceptionWithName:@"PW109Audit" reason:@"Unable to publish audit identity" userInfo:nil];
            }
        }
    }
    if (!RRPW109AuditDirectory() || ![@[@"120", @"300"] containsObject:[defaults stringForKey:@"PW109AuditInterval"] ?: @""]) {
        @throw [NSException exceptionWithName:@"PW109Audit" reason:@"Missing isolated audit run" userInfo:nil];
    }
    return newRun;
#else
    return NO;
#endif
}

static inline void RRPW109AuditConfigureSession(NSURLSessionConfiguration *configuration)
{
#if DEBUG && TARGET_OS_SIMULATOR
    if (!RRPW109AuditEnabled()) return;
    Class protocol = NSClassFromString(@"RRPW109AuditProtocol");
    if (!protocol) @throw [NSException exceptionWithName:@"PW109Audit" reason:@"Fixture transport missing" userInfo:nil];
    configuration.protocolClasses = @[protocol];
    configuration.URLCache = nil;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
#else
    (void)configuration;
#endif
}

// Numeric stage IDs only; do not emit URL, parameters or authorization data.
static inline NSInteger RRPW109FreshStage(NSString *path)
{
    if ([path containsString:@"subscription/list"]) return 1;
    if ([path containsString:@"tag/list"]) return 2;
    if ([path containsString:@"stream/contents/"]) return 3;
    if ([path containsString:@"stream/items/ids"]) return 4;
    if ([path hasSuffix:@"/token"]) return 5;
    if ([path hasSuffix:@"/edit-tag"]) return 6;
    return 0;
}
static inline NSInteger RRPW109FeedbinStage(NSString *path)
{
    if ([path hasSuffix:@"/subscriptions.json"]) return 1;
    if ([path hasSuffix:@"/taggings.json"]) return 2;
    if ([path hasSuffix:@"/entries.json"]) return 3;
    if ([path hasSuffix:@"/unread_entries.json"]) return 4;
    if ([path hasSuffix:@"/starred_entries.json"]) return 5;
    return 0;
}
