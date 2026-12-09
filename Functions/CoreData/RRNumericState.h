#import <Foundation/Foundation.h>
@class NSManagedObjectContext;
NS_ASSUME_NONNULL_BEGIN

// Production always selects SQLite.
// The selected authority never falls back to the old mirror or MMKV.
@interface RRNumericState : NSObject
+ (instancetype)sharedState;
// Prepare before Core Data and business access.
+ (void)prepareSharedStateForLaunch;
+ (BOOL)prepareSharedStateForLaunchWithError:(NSError **)error;
+ (void)reconcileSelectedSortCountersInContext:(NSManagedObjectContext *)context;
// Startup only: call before admitting business operations. Never lower a counter.
- (BOOL)reconcileSortCountersInContext:(NSManagedObjectContext *)context error:(NSError **)error;
+ (nullable instancetype)openOrMigrateAuthorityUnderSupport:(NSURL *)support
                                             legacyDirectory:(NSURL *)legacyDirectory
                                                        error:(NSError **)error;
@property (nonatomic, readonly) BOOL authoritySelected;
@property (nonatomic, readonly) BOOL sortReconciliationCompleted;
- (BOOL)readValueForKey:(NSString *)key value:(NSNumber * _Nullable * _Nonnull)value error:(NSError **)error;
- (BOOL)reserveSortForKey:(NSString *)key value:(int32_t *)value error:(NSError **)error;
- (NSInteger)integerForKey:(NSString *)key;
- (double)floatForKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)setFloat:(double)value forKey:(NSString *)key;
- (BOOL)writeInteger:(int64_t)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)writeFloat:(double)value forKey:(NSString *)key error:(NSError **)error;
// Direct-upgrade preflight for a quiescent, explicitly unencrypted MMKV 1.0.24
// data/CRC pair. Returns a new isolated SQLite candidate, never the live mirror.
// Unknown active keys, unsupported values or corrupt input reject the entire import.
+ (nullable NSURL *)importUnencryptedLegacyData:(NSData *)data metadata:(NSData *)metadata
                              intoNewCandidateUnder:(NSURL *)parent error:(NSError **)error;
@end
// Isolated SQLite authority. Activation is explicit and only accepts a complete
// local import; never pass an untrusted or currently written candidate here.
// No implicit MMKV fallback, no automatic creation on open. Missing values are
// successful reads with a nil result; all storage failures are returned.
@interface RRNumericAuthority : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (nullable instancetype)activateImportedCandidateAtURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)openAtURL:(NSURL *)url error:(NSError **)error;
- (BOOL)readValueForKey:(NSString *)key value:(NSNumber * _Nullable * _Nonnull)value error:(NSError **)error;
- (BOOL)writeInteger:(int64_t)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)writeFloat:(double)value forKey:(NSString *)key error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
