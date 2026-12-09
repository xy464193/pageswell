// Synthetic MMKV 1.0.24 unencrypted pair. Independent of the retired SDK/parser.
static void RRTestVarint(NSMutableData *d, uint64_t n) {
    while (n > 127) { uint8_t b = (n & 127) | 128; [d appendBytes:&b length:1]; n >>= 7; }
    uint8_t b = (uint8_t)n; [d appendBytes:&b length:1];
}
static void RRTestLE32(NSMutableData *d, uint32_t n) {
    uint8_t b[] = {n & 255,(n >> 8) & 255,(n >> 16) & 255,(n >> 24) & 255}; [d appendBytes:b length:4];
}
@interface RRTestLegacyFixture : NSObject
@property (nonatomic,strong) NSURL *directory;
@property (nonatomic,strong) NSMutableData *records;
@property (nonatomic) NSUInteger baseLength;
- (instancetype)initWithDirectory:(NSURL *)directory;
- (BOOL)setInt64:(int64_t)n forKey:(NSString *)key;
- (BOOL)setFloat:(float)n forKey:(NSString *)key;
- (BOOL)setDouble:(double)n forKey:(NSString *)key;
- (BOOL)setString:(NSString *)s forKey:(NSString *)key;
- (void)removeValueForKey:(NSString *)key;
- (void)trim;
- (void)sync;
- (void)close;
@end
@implementation RRTestLegacyFixture
- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) { _directory = directory; _records = [NSMutableData data]; } return self;
}
- (BOOL)append:(NSData *)value key:(NSString *)key {
    NSData *k = [key dataUsingEncoding:NSUTF8StringEncoding];
    RRTestVarint(self.records,k.length); [self.records appendData:k];
    RRTestVarint(self.records,value.length); [self.records appendData:value]; return YES;
}
- (BOOL)setInt64:(int64_t)n forKey:(NSString *)key { NSMutableData *d = [NSMutableData data]; RRTestVarint(d,(uint64_t)n); return [self append:d key:key]; }
- (BOOL)setFloat:(float)n forKey:(NSString *)key { return [self append:[NSData dataWithBytes:&n length:sizeof(n)] key:key]; }
- (BOOL)setDouble:(double)n forKey:(NSString *)key { return [self append:[NSData dataWithBytes:&n length:sizeof(n)] key:key]; }
- (BOOL)setString:(NSString *)s forKey:(NSString *)key { return [self append:[s dataUsingEncoding:NSUTF8StringEncoding] key:key]; }
- (void)removeValueForKey:(NSString *)key { [self append:NSData.data key:key]; }
- (void)trim { self.baseLength = self.records.length; }
- (void)sync { [self close]; }
- (void)close {
    NSMutableData *payload = [NSMutableData data]; RRTestVarint(payload,self.baseLength); [payload appendData:self.records];
    uint32_t crc = UINT32_MAX; const uint8_t *bytes = payload.bytes;
    for (NSUInteger i=0;i<payload.length;i++) { crc ^= bytes[i]; for (int j=0;j<8;j++) crc = (crc & 1) ? (crc >> 1)^0xedb88320U : crc >> 1; }
    NSMutableData *data = [NSMutableData data], *meta = [NSMutableData data];
    RRTestLE32(data,(uint32_t)payload.length); [data appendData:payload];
    RRTestLE32(meta,crc^UINT32_MAX); RRTestLE32(meta,1); RRTestLE32(meta,1);
    data.length = MAX(data.length,4096); meta.length = 4096;
    if (![data writeToURL:[self.directory URLByAppendingPathComponent:@"mmkv.default"] atomically:YES] || ![meta writeToURL:[self.directory URLByAppendingPathComponent:@"mmkv.default.crc"] atomically:YES]) @throw [NSException exceptionWithName:@"FixtureWriteFailed" reason:@"Unable to write synthetic legacy pair" userInfo:nil];
}
@end
