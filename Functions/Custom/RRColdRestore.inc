// Compiled by RRDataBackuper.m, after the snapshot/inspection helpers.
// One explicit request per launch; only private, local-account databases.
// Keep all candidates and original snapshots for recovery/evidence.
static NSURL *RRRestoreRoot(void)
{
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].lastObject;
    return [support URLByAppendingPathComponent:@"PageswellColdRestore-v1" isDirectory:YES];
}
static NSURL *RRRestoreRequest(NSURL *root)
{
    return [root URLByAppendingPathComponent:@"Request.plist"];
}
static BOOL RRRestoreLocalOnly(NSDictionary *inspection)
{
    return inspection && [inspection[@"remoteAccountCount"] isEqual:@0] &&
        [inspection[@"pendingActionCount"] isEqual:@0] && [inspection[@"hasDefaultLocalAccount"] isEqual:@YES];
}
static BOOL RRRestoreWriteRecord(NSURL *root, NSDictionary *record, NSError **error)
{
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return data && [data writeToURL:RRRestoreRequest(root) options:NSDataWritingAtomic error:error];
}
// Distinguish absence from inaccessible/corrupt records. Never interpret a failed
// read as an absent request; an armed transaction could already have replaced the store.
static NSDictionary *RRRestoreReadRecord(NSURL *root, NSError **error)
{
    struct stat st;
    NSURL *url = RRRestoreRequest(root);
    if (lstat(url.fileSystemRepresentation, &st) != 0) {
        if (errno == ENOENT) return @{};
        RRSnapshotFail(error, 40, @"Restore request cannot be read."); return nil;
    }
    if (!S_ISREG(st.st_mode)) { RRSnapshotFail(error, 40, @"Invalid restore request file."); return nil; }
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    id parsed = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:error] : nil;
    NSDictionary *r = [parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
    NSString *candidate = r[@"candidate"];
    if (![r[@"version"] isEqual:@1] || ![candidate isKindOfClass:NSString.class] ||
        ![candidate hasPrefix:@"candidate-"] || ![[NSUUID alloc] initWithUUIDString:[candidate substringFromIndex:@"candidate-".length]] ||
        ![@[@"staged", @"armed", @"committed", @"rolled-back", @"rejected"] containsObject:r[@"state"] ?: @""] ||
        ![r[@"store"] isKindOfClass:NSString.class] || ![r[@"parent"] isKindOfClass:NSString.class] ||
        ![r[@"candidateSHA"] isKindOfClass:NSString.class] || [r[@"candidateSHA"] length] != 64) {
        RRSnapshotFail(error, 40, @"Invalid restore request record."); return nil;
    }
    return r;
}
static BOOL RRRestoreSetState(NSURL *root, NSDictionary *record, NSString *state, NSError **error)
{
    NSMutableDictionary *next = [record mutableCopy];
    next[@"state"] = state;
    NSError *writeError = nil;
    BOOL written = RRRestoreWriteRecord(root,next,&writeError);
    if (error) *error = written ? nil : writeError;
    return written;
}
static BOOL RRRestoreMatchesStore(NSDictionary *record, NSURL *store)
{
    return [record[@"store"] isEqual:store.lastPathComponent] && [record[@"parent"] isEqual:store.URLByDeletingLastPathComponent.lastPathComponent];
}
static BOOL RRRestoreRegularFile(NSURL *url)
{
    struct stat st;
    return url.isFileURL && url.fileSystemRepresentation && lstat(url.fileSystemRepresentation,&st) == 0 && S_ISREG(st.st_mode);
}
// Cold only: checkpoint committed WAL through SQLite, never unlink a sidecar.
// Atomic same-volume rename is allowed only after SQLite closes and all companions
// are absent. Neither the candidate nor the original backup is ever renamed away.
static BOOL RRRestoreReplaceClosedStore(NSURL *source, NSURL *live, NSString *expectedSHA, NSError **error)
{
    if (!RRRestoreRegularFile(live) || !RRValidateRestoreSQLite(source,error)) return RRSnapshotFail(error,41,@"Restore source or existing database is invalid.");
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *temporary = [live.URLByDeletingLastPathComponent URLByAppendingPathComponent:[@"RestoreSwap-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    if (![fm copyItemAtURL:source toURL:temporary error:error]) return NO;
    BOOL success = NO;
    @try {
        if (!RRValidateRestoreSQLite(temporary,error) ||
            ![RRRestoreDigest(temporary,error) isEqualToString:expectedSHA]) return RRSnapshotFail(error,41,@"Restore copy digest changed.");
        int rc = RRColdSwapClosedSQLite(live.fileSystemRepresentation,temporary.fileSystemRepresentation);
        if (rc != SQLITE_OK) return RRSnapshotFail(error,42,@"Existing database could not be checkpointed, closed or replaced.");
        if (![RRRestoreDigest(live,error) isEqualToString:expectedSHA]) return RRSnapshotFail(error,43,@"Replacement digest changed.");
        success = YES;
        return YES;
    } @finally {
        if (!success) [fm removeItemAtURL:temporary error:nil];
    }
}
