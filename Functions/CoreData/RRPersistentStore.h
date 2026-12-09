#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

NS_ASSUME_NONNULL_BEGIN

// Explicit request, independent of the test bundle identity. The environment
// channel also works when launch arguments are transformed by the runner.
static inline BOOL RRReaderUITestRequested(void)
{
#if DEBUG && TARGET_OS_SIMULATOR
    NSProcessInfo *process = NSProcessInfo.processInfo;
    return [process.environment[@"PAGESWELL_UI_FIXTURE"] isEqualToString:@"1"] ||
        [process.arguments containsObject:@"--pageswell-ui-fixture"];
#else
    return NO;
#endif
}

// Debug-only fixture mode; Release and physical devices cannot activate it.
static inline BOOL RRReaderUITestMode(void)
{
#if DEBUG && TARGET_OS_SIMULATOR
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.pageswell.uiaudit.rework-reader"] &&
        RRReaderUITestRequested();
#else
    return NO;
#endif
}

static inline NSURL *RRReaderPersistentStoreURL(void)
{
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSURL *support = [fileManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].lastObject;
    NSURL *originalStore = [support URLByAppendingPathComponent:@"rework-reader/Model"];
    NSURL *renamedStore = [support URLByAppendingPathComponent:@"Pageswell/Model"];

    // Open each SQLite store in place so its journal and unmerged data stay intact.
    if (![fileManager fileExistsAtPath:originalStore.path] && [fileManager fileExistsAtPath:renamedStore.path]) {
        return renamedStore;
    }
    return originalStore;
}

NS_ASSUME_NONNULL_END
