// Internal-only, bounded, privacy-preserving event journal.
// No account IDs, URLs, titles, text, tokens, request headers or free-form errors.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifndef PW_INTERNAL_DIAGNOSTICS
#define PW_INTERNAL_DIAGNOSTICS 0
#endif

static inline BOOL PWDiagnosticsEnabled(void) {
#if PW_INTERNAL_DIAGNOSTICS
    return YES;
#else
    return NO;
#endif
}

#if PW_INTERNAL_DIAGNOSTICS
static inline NSURL *PWDiagnosticsDirectory(void) {
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"PageswellInternalDiagnostics" isDirectory:YES];
}

static inline void PWDiagnosticsRecord(NSString *module, NSString *event, NSDictionary<NSString *, NSNumber *> *metrics) {
    NSCharacterSet *eventCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    if (!module.length || !event.length || module.length > 30 || event.length > 40 ||
        [module rangeOfCharacterFromSet:eventCharacters.invertedSet].location != NSNotFound ||
        [event rangeOfCharacterFromSet:eventCharacters.invertedSet].location != NSNotFound) return;
    @synchronized(NSFileManager.class) {
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *dir = PWDiagnosticsDirectory();
        if (![manager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]) return;
        NSDate *now = NSDate.date;
        NSDateFormatter *day = [NSDateFormatter new];
        day.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        day.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        day.dateFormat = @"yyyyMMdd";
        NSURL *file = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"events-%@.jsonl", [day stringFromDate:now]]];
        NSDictionary *attrs = [manager attributesOfItemAtPath:file.path error:nil];
        if ([attrs[NSFileSize] unsignedLongLongValue] > 2 * 1024 * 1024) return;
        // Strictly numeric metrics. Caller-supplied strings can never enter the diagnostic payload.
        NSMutableDictionary *safe = [NSMutableDictionary dictionary];
        [metrics enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSNumber *value, BOOL *stop) {
            NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
            if (key.length <= 40 && [key rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound && [value isKindOfClass:NSNumber.class]) safe[key] = value;
        }];
        NSDictionary *entry = @{ @"at": @([now timeIntervalSince1970]), @"module":module, @"event":event, @"metrics":safe };
        NSData *data = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
        if (!data) return;
        NSMutableData *line = [data mutableCopy]; [line appendBytes:"\n" length:1];
        if (![manager fileExistsAtPath:file.path]) {
            [manager createFileAtPath:file.path contents:nil attributes:@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication}];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:file.path];
        @try { [handle seekToEndOfFile]; [handle writeData:line]; [handle closeFile]; }
        @catch (NSException *exception) { [handle closeFile]; }
        for (NSURL *other in [manager contentsOfDirectoryAtURL:dir includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:nil]) {
            if (![other.lastPathComponent hasPrefix:@"events-"] || ![other.pathExtension isEqualToString:@"jsonl"]) continue;
            NSDate *modified = nil; [other getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
            if (modified && [now timeIntervalSinceDate:modified] > 7 * 24 * 3600) [manager removeItemAtURL:other error:nil];
        }
    }
}

static inline NSURL *PWDiagnosticsPrepareExport(NSError **error) {
    @synchronized(NSFileManager.class) {
        NSFileManager *manager = NSFileManager.defaultManager;
        NSMutableArray *events = [NSMutableArray array];
        NSArray *files = [[manager contentsOfDirectoryAtURL:PWDiagnosticsDirectory() includingPropertiesForKeys:nil options:0 error:nil] sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) { return [a.lastPathComponent compare:b.lastPathComponent]; }];
        for (NSURL *file in files) {
            if (![file.lastPathComponent hasPrefix:@"events-"] || ![file.pathExtension isEqualToString:@"jsonl"]) continue;
            NSData *bytes = [NSData dataWithContentsOfURL:file options:0 error:nil];
            if (bytes.length > 2 * 1024 * 1024) continue;
            NSString *content = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
            for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
                if (!line.length) continue;
                NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if ([event isKindOfClass:NSDictionary.class] && events.count < 50000) [events addObject:event];
            }
        }
        NSOperatingSystemVersion osVersion = [NSProcessInfo processInfo].operatingSystemVersion;
        NSDictionary *manifest = @{ @"schema": @1,
                                    @"createdAt": @([NSDate.date timeIntervalSince1970]),
                                    @"appVersion": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"unknown",
                                    @"build": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown",
                                    @"osMajor": @(osVersion.majorVersion),
                                    @"osMinor": @(osVersion.minorVersion),
                                    @"events": events };
        NSData *data = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:error];
        if (!data) return nil;
        NSURL *file = [manager.temporaryDirectory URLByAppendingPathComponent:[NSString stringWithFormat:@"Pageswell-Diagnostics-%@.json", NSUUID.UUID.UUIDString]];
        if (![data writeToURL:file options:NSDataWritingAtomic error:error]) return nil;
        return file;
    }
}
#else
static inline void PWDiagnosticsRecord(NSString *module, NSString *event, NSDictionary<NSString *, NSNumber *> *metrics) {
    (void)module; (void)event; (void)metrics;
}
#endif
