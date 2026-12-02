// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperRecordingRecovery.h"

static NSString *const PCRecoveryPrefix = @"PCLiveRecording-";

#if defined(PC_RECORDING_RECOVERY_TEST)
static NSURL *PCRecoveryFixtureSupport;
static NSURL *PCRecoveryFixtureTemporary;
#endif

static BOOL PCRecoveryScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static NSError *PCRecoveryError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"io.playcover.ClapperRecordingRecovery" code:code
        userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSURL *PCRecoverySupportDirectory(void) {
#if defined(PC_RECORDING_RECOVERY_TEST)
    return PCRecoveryFixtureSupport;
#else
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
        inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"PlayCoverLiveRecordings" isDirectory:YES];
#endif
}
static NSURL *PCRecoveryTemporaryDirectory(void) {
#if defined(PC_RECORDING_RECOVERY_TEST)
    return PCRecoveryFixtureTemporary;
#else
    return [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
#endif
}

static NSDictionary<NSURLResourceKey, id> *PCRecoveryMetadata(NSURL *url) {
    if (!url.isFileURL) return nil;
    return [url resourceValuesForKeys:@[NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey, NSURLIsRegularFileKey,
        NSURLFileSizeKey, NSURLCreationDateKey, NSURLContentModificationDateKey] error:NULL];
}
static BOOL PCRecoveryRealDirectory(NSURL *url) {
    NSDictionary *values = PCRecoveryMetadata(url);
    return values != nil && [values[NSURLIsSymbolicLinkKey] isEqual:@NO] &&
        [values[NSURLIsDirectoryKey] isEqual:@YES];
}
static BOOL PCRecoveryPendingName(NSString *name) {
    if (![name hasPrefix:PCRecoveryPrefix]) return NO;
    NSString *suffix = [name substringFromIndex:PCRecoveryPrefix.length];
    if (suffix.length != 36) return NO;
    NSUUID *identifier = [[NSUUID alloc] initWithUUIDString:suffix];
    return identifier != nil && [identifier.UUIDString caseInsensitiveCompare:suffix] == NSOrderedSame;
}

NSURL *PCCreatePendingRecordingDirectory(NSError **error) {
    if (!PCRecoveryScope()) {
        if (error != NULL) *error = PCRecoveryError(1, @"La recuperación no está disponible para esta app.");
        return nil;
    }
    NSURL *root = PCRecoverySupportDirectory();
    if (root == nil || !root.isFileURL) {
        if (error != NULL) *error = PCRecoveryError(2, @"No se encontró almacenamiento privado para la grabación.");
        return nil;
    }
    NSFileManager *manager = NSFileManager.defaultManager;
    NSDictionary *metadata = PCRecoveryMetadata(root);
    if (metadata == nil) {
        if (![manager createDirectoryAtURL:root withIntermediateDirectories:YES
            attributes:@{NSFilePosixPermissions:@0700} error:error]) return nil;
    }
    if (!PCRecoveryRealDirectory(root)) {
        if (error != NULL) *error = PCRecoveryError(3, @"El almacenamiento de grabaciones no es un directorio privado válido.");
        return nil;
    }
    if (![manager setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:root.path error:error]) return nil;
    NSURL *directory = [root URLByAppendingPathComponent:[PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]
        isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:NO
        attributes:@{NSFilePosixPermissions:@0700} error:error]) return nil;
    if (!PCRecoveryRealDirectory(directory)) {
        if (error != NULL) *error = PCRecoveryError(4, @"No se pudo verificar el directorio privado de la grabación.");
        return nil;
    }
    // The temporary/support root can have a legitimate symlink ancestor (for
    // example /var -> /private/var). Return one canonical spelling only after
    // rejecting symlinks at the owned root and staging directory themselves.
    return directory.URLByResolvingSymlinksInPath;
}

NSArray<NSURL *> *PCFindPendingLiveRecordings(void) {
    if (!PCRecoveryScope()) return @[];
    NSURL *support = PCRecoverySupportDirectory(), *temporary = PCRecoveryTemporaryDirectory();
    NSMutableArray<NSURL *> *roots = [NSMutableArray new];
    if (support != nil) [roots addObject:support];
    if (temporary != nil && ![temporary isEqual:support]) [roots addObject:temporary];
    NSMutableDictionary<NSURL *, NSDate *> *recordings = [NSMutableDictionary new];
    for (NSURL *root in roots) {
        if (!PCRecoveryRealDirectory(root)) continue;
        NSArray<NSURL *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtURL:root
            includingPropertiesForKeys:@[NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey]
            options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
        for (NSURL *entry in entries) {
            if (!PCRecoveryPendingName(entry.lastPathComponent) || !PCRecoveryRealDirectory(entry)) continue;
            NSURL *recording = [entry URLByAppendingPathComponent:@"recording.mp4" isDirectory:NO];
            NSDictionary *values = PCRecoveryMetadata(recording);
            NSNumber *size = values[NSURLFileSizeKey];
            if (![values[NSURLIsSymbolicLinkKey] isEqual:@NO] || ![values[NSURLIsRegularFileKey] isEqual:@YES] ||
                ![size isKindOfClass:NSNumber.class] || size.unsignedLongLongValue == 0) continue;
            NSDate *date = values[NSURLCreationDateKey] ?: values[NSURLContentModificationDateKey];
            if (![date isKindOfClass:NSDate.class]) continue;
            recordings[recording.URLByResolvingSymlinksInPath] = date;
        }
    }
    return [recordings.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
        NSComparisonResult order = [recordings[left] compare:recordings[right]];
        return order == NSOrderedSame ? [left.path compare:right.path options:NSLiteralSearch] : order;
    }];
}

NSURL *PCFindPendingLiveRecording(void) {
    return PCFindPendingLiveRecordings().firstObject;
}
