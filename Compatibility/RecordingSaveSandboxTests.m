// SPDX-License-Identifier: GPL-3.0-or-later
// Run the production saver in a separate process with a literal-file sandbox
// grant. All fixtures are synthetic and the source must survive every result.
#import "ClapperRecordingSave.h"
#import <objc/runtime.h>
#import <assert.h>

static NSString *PCTestCase;
static NSURL *PCTestDestination, *PCTestRedirect;
static NSData *PCTestConcurrent;
static BOOL PCTestInjected, PCTestRedirected, PCTestAppropriateURL;
static BOOL (*PCTestOriginalCopy)(id, SEL, NSURL *, NSURL *, NSError **);
static NSURL *(*PCTestOriginalDirectory)(id, SEL, NSSearchPathDirectory, NSSearchPathDomainMask, NSURL *, BOOL, NSError **);
static void (*PCTestOriginalCoordinate)(id, SEL, NSURL *, NSFileCoordinatorWritingOptions, NSError **, void (^)(NSURL *));

static BOOL PCTestCopy(id manager, SEL selector, NSURL *source, NSURL *destination, NSError **error) {
    if ([PCTestCase isEqualToString:@"stage-failure"] && [destination.lastPathComponent isEqualToString:@"recording.mp4"]) {
        PCTestInjected = YES;
        if (error != NULL) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteNoPermissionError userInfo:nil];
        return NO;
    }
    if ([PCTestCase isEqualToString:@"race-new"] && [destination isEqual:PCTestDestination]) {
        assert([PCTestConcurrent writeToURL:destination options:0 error:NULL]); PCTestInjected = YES;
    }
    BOOL copied = PCTestOriginalCopy(manager, selector, source, destination, error);
    if (copied && [PCTestCase isEqualToString:@"race-existing"] && [destination.lastPathComponent isEqualToString:@"recording.mp4"]) {
        assert([PCTestConcurrent writeToURL:PCTestDestination options:0 error:NULL]); PCTestInjected = YES;
    }
    return copied;
}
static NSURL *PCTestDirectory(id manager, SEL selector, NSSearchPathDirectory directory, NSSearchPathDomainMask domain, NSURL *appropriate, BOOL create, NSError **error) {
    if ([PCTestCase isEqualToString:@"redirect"] && directory == NSItemReplacementDirectory) {
        PCTestAppropriateURL = [appropriate isEqual:PCTestRedirect];
    }
    return PCTestOriginalDirectory(manager, selector, directory, domain, appropriate, create, error);
}
static void PCTestCoordinate(id coordinator, SEL selector, NSURL *url, NSFileCoordinatorWritingOptions options, NSError **error, void (^accessor)(NSURL *)) {
    if ([PCTestCase isEqualToString:@"redirect"]) {
        assert([url isEqual:PCTestDestination] && options == NSFileCoordinatorWritingForReplacing);
        PCTestRedirected = YES; accessor(PCTestRedirect); return;
    }
    PCTestOriginalCoordinate(coordinator, selector, url, options, error, accessor);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 5) return 2;
        PCTestCase = @(argv[1]);
        NSURL *source = [NSURL fileURLWithPath:@(argv[2])];
        PCTestDestination = [NSURL fileURLWithPath:@(argv[3])];
        PCTestRedirect = [NSURL fileURLWithPath:@(argv[4])];
        NSData *originalSource = [NSData dataWithContentsOfURL:source]; assert(originalSource != nil);
        NSData *oldDestination = [NSData dataWithContentsOfURL:PCTestDestination];
        PCTestConcurrent = [@"different-concurrent-user-document" dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *expected = PCRecordingDestinationState([PCTestCase isEqualToString:@"redirect"] ? PCTestRedirect : PCTestDestination);
        assert(expected != nil);
        if ([PCTestCase isEqualToString:@"changed-before-save"]) assert([PCTestConcurrent writeToURL:PCTestDestination options:0 error:NULL]);
        Method copy = class_getInstanceMethod(NSFileManager.class, @selector(copyItemAtURL:toURL:error:));
        PCTestOriginalCopy = (void *)method_setImplementation(copy, (IMP)PCTestCopy);
        Method directory = class_getInstanceMethod(NSFileManager.class, @selector(URLForDirectory:inDomain:appropriateForURL:create:error:));
        PCTestOriginalDirectory = (void *)method_setImplementation(directory, (IMP)PCTestDirectory);
        Method coordinate = class_getInstanceMethod(NSFileCoordinator.class, @selector(coordinateWritingItemAtURL:options:error:byAccessor:));
        PCTestOriginalCoordinate = (void *)method_setImplementation(coordinate, (IMP)PCTestCoordinate);

        if ([PCTestCase isEqualToString:@"new"] || [PCTestCase isEqualToString:@"replace"]) {
            // The policy must reject the previous implementation's sibling.
            NSError *denied = nil;
            NSURL *sibling = [PCTestDestination.URLByDeletingLastPathComponent URLByAppendingPathComponent:@".recording-not-selected"];
            assert(!PCTestOriginalCopy(NSFileManager.defaultManager, @selector(copyItemAtURL:toURL:error:), source, sibling, &denied));
            assert(denied != nil && ![NSFileManager.defaultManager fileExistsAtPath:sibling.path]);
        }
        NSError *error = nil;
        BOOL saved = PCSaveCompletedRecording(source, PCTestDestination, expected, &error);
        assert([[NSData dataWithContentsOfURL:source] isEqual:originalSource]); // never consume the only recording
        BOOL success = [@[@"new", @"replace", @"redirect"] containsObject:PCTestCase];
        assert(saved == success);
        if (success) {
            assert(error == nil);
            NSURL *written = [PCTestCase isEqualToString:@"redirect"] ? PCTestRedirect : PCTestDestination;
            assert([[NSData dataWithContentsOfURL:written] isEqual:originalSource]);
            if ([PCTestCase isEqualToString:@"redirect"]) {
                assert(PCTestRedirected && PCTestAppropriateURL);
                assert([[NSData dataWithContentsOfURL:PCTestDestination] isEqual:oldDestination]);
            }
        } else {
            assert(error != nil);
            // Public errors must not expose paths, native filesystem details or content.
            assert([error.localizedDescription rangeOfString:source.path].location == NSNotFound);
            assert([error.localizedDescription rangeOfString:PCTestDestination.path].location == NSNotFound);
            if ([@[@"changed-before-save", @"race-new", @"race-existing"] containsObject:PCTestCase]) {
                assert([[NSData dataWithContentsOfURL:PCTestDestination] isEqual:PCTestConcurrent]);
                if (![PCTestCase isEqualToString:@"changed-before-save"]) assert(PCTestInjected);
            } else if (oldDestination != nil) {
                assert([[NSData dataWithContentsOfURL:PCTestDestination] isEqual:oldDestination]);
            } else {
                assert(![NSFileManager.defaultManager fileExistsAtPath:PCTestDestination.path]);
            }
            if ([PCTestCase isEqualToString:@"stage-failure"]) assert(PCTestInjected && error.code == 31);
            if ([PCTestCase isEqualToString:@"changed-before-save"]) assert(error.code == 30);
            if ([PCTestCase isEqualToString:@"race-new"]) assert(error.code == 31);
            if ([PCTestCase isEqualToString:@"race-existing"]) assert(error.code == 34);
            if ([PCTestCase isEqualToString:@"write-denied"]) assert(error.code == 31);
            if ([PCTestCase isEqualToString:@"replace-denied"]) assert(error.code == 32);
            if ([PCTestCase isEqualToString:@"source-empty"] || [PCTestCase isEqualToString:@"symlink"]) assert(error.code == 36);
        }
        printf("Recording saver %s PASS\n", PCTestCase.UTF8String);
    }
    return 0;
}
