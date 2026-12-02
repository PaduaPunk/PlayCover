// SPDX-License-Identifier: GPL-3.0-or-later
#define PC_RECORDING_RECOVERY_TEST 1
#import "ClapperRecordingRecovery.m"
#import <assert.h>

static NSURL *PCRecoveryFixtureDirectory(NSURL *root, NSString *name) {
    NSURL *directory = [root URLByAppendingPathComponent:name isDirectory:YES];
    assert([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO
        attributes:@{NSFilePosixPermissions:@0700} error:NULL]);
    return directory.URLByResolvingSymlinksInPath;
}
static NSURL *PCRecoveryFixtureFile(NSURL *directory, BOOL nonempty, NSTimeInterval age) {
    NSURL *file = [directory URLByAppendingPathComponent:@"recording.mp4"];
    NSData *fixture = [nonempty ? @"synthetic-test-media-placeholder" : @"" dataUsingEncoding:NSUTF8StringEncoding];
    assert([fixture writeToURL:file options:NSDataWritingAtomic error:NULL]);
    NSDate *date = [NSDate dateWithTimeIntervalSinceNow:-age];
    assert(([NSFileManager.defaultManager setAttributes:@{NSFileCreationDate:date, NSFileModificationDate:date}
        ofItemAtPath:file.path error:NULL]));
    return file;
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 2);
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *root = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        PCRecoveryFixtureSupport = [root URLByAppendingPathComponent:@"private-support" isDirectory:YES];
        PCRecoveryFixtureTemporary = PCRecoveryFixtureDirectory(root, @"legacy-temp");
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        NSError *error = nil;
        NSURL *pending = PCCreatePendingRecordingDirectory(&error);
        assert((pending != nil) == scoped);
        if (!scoped) {
            assert(error != nil && PCFindPendingLiveRecording() == nil && PCFindPendingLiveRecordings().count == 0);
            assert(![manager fileExistsAtPath:PCRecoveryFixtureSupport.path]);
            puts("Recording recovery unrelated scope PASS"); return 0;
        }
        assert(error == nil && PCRecoveryPendingName(pending.lastPathComponent));
        assert([[manager attributesOfItemAtPath:pending.path error:NULL][NSFilePosixPermissions] unsignedIntValue] == 0700);
        assert([[manager attributesOfItemAtPath:PCRecoveryFixtureSupport.path error:NULL][NSFilePosixPermissions] unsignedIntValue] == 0700);
        assert(PCFindPendingLiveRecording() == nil);
        NSURL *current = PCRecoveryFixtureFile(pending, YES, 100);
        assert([PCFindPendingLiveRecording() isEqual:current]);
        assert([PCFindPendingLiveRecordings() isEqualToArray:@[current]]);
        NSURL *legacyDirectory = PCRecoveryFixtureDirectory(PCRecoveryFixtureTemporary,
            [PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]);
        NSURL *legacy = PCRecoveryFixtureFile(legacyDirectory, YES, 1000);
        assert([PCFindPendingLiveRecording() isEqual:legacy]);
        assert(([PCFindPendingLiveRecordings() isEqualToArray:@[legacy, current]]));
        // Names, empty files, symlink directories/files, and directories named
        // recording.mp4 are rejected even if older than the valid fixtures.
        PCRecoveryFixtureFile(PCRecoveryFixtureDirectory(PCRecoveryFixtureSupport, @"PCLiveRecording-invalid"), YES, 2000);
        NSURL *empty = PCRecoveryFixtureDirectory(PCRecoveryFixtureSupport, [PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]);
        PCRecoveryFixtureFile(empty, NO, 3000);
        NSURL *linkDirectory = [PCRecoveryFixtureSupport URLByAppendingPathComponent:[PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]];
        assert([manager createSymbolicLinkAtURL:linkDirectory withDestinationURL:legacyDirectory error:NULL]);
        NSURL *fileLinkDirectory = PCRecoveryFixtureDirectory(PCRecoveryFixtureSupport, [PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]);
        assert([manager createSymbolicLinkAtURL:[fileLinkDirectory URLByAppendingPathComponent:@"recording.mp4"] withDestinationURL:legacy error:NULL]);
        NSURL *notFileDirectory = PCRecoveryFixtureDirectory(PCRecoveryFixtureSupport, [PCRecoveryPrefix stringByAppendingString:NSUUID.UUID.UUIDString]);
        PCRecoveryFixtureDirectory(notFileDirectory, @"recording.mp4");
        assert([PCFindPendingLiveRecording() isEqual:legacy]);
        assert(([PCFindPendingLiveRecordings() isEqualToArray:@[legacy, current]]));
        assert([manager fileExistsAtPath:legacy.path] && [manager fileExistsAtPath:current.path]);
        // Equal creation timestamps still yield a deterministic queue. Repeated
        // discovery, as on relaunch, never consumes or changes a pending clip.
        NSDate *sameDate = [NSDate dateWithTimeIntervalSinceNow:-4000];
        assert(([manager setAttributes:@{NSFileCreationDate:sameDate, NSFileModificationDate:sameDate} ofItemAtPath:legacy.path error:NULL]));
        assert(([manager setAttributes:@{NSFileCreationDate:sameDate, NSFileModificationDate:sameDate} ofItemAtPath:current.path error:NULL]));
        NSArray *sameAge = [@[legacy, current] sortedArrayUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
            return [left.path compare:right.path options:NSLiteralSearch];
        }];
        assert([PCFindPendingLiveRecordings() isEqualToArray:sameAge]);
        assert([PCFindPendingLiveRecordings() isEqualToArray:sameAge]);
        // Reject a preexisting symlink staging root for both create and find.
        PCRecoveryFixtureSupport = [root URLByAppendingPathComponent:@"linked-support"];
        assert([manager createSymbolicLinkAtURL:PCRecoveryFixtureSupport withDestinationURL:legacyDirectory error:NULL]);
        assert(PCCreatePendingRecordingDirectory(&error) == nil);
        assert([PCFindPendingLiveRecording() isEqual:legacy]);
        assert([PCFindPendingLiveRecordings() isEqualToArray:@[legacy]]);
        puts("Recording recovery private staging/ordered queue/metadata-only PASS");
    }
    return 0;
}
