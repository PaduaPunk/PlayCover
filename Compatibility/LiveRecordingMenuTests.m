// SPDX-License-Identifier: GPL-3.0-or-later
#define PC_RECORDING_MENU_TEST 1
#define PC_RECORDING_RECOVERY_TEST 1
#pragma clang diagnostic ignored "-Wunused-variable"
#import "ClapperRecordingRecovery.m"
#import "ClapperLiveRecording.m"
#import <stdlib.h>

static NSUserDefaults *testDefaults;
static id isolatedDefaults(id self, SEL selector) { (void)self; (void)selector; return testDefaults; }
static void check(BOOL value, const char *message) { if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); } }
static BOOL menuEnabled(PCLiveRecordingController *controller, id item) {
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(controller, sel_registerName("validateMenuItem:"), item);
}
static void settle(PCLiveRecordingController *controller) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while (controller.finishing && end.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    check(!controller.finishing, "bounded file completion");
}
@interface FixtureRecordingBackend : NSObject<PCLiveRecordingBackend>
@property(nonatomic) CGFloat area;
@property(nonatomic) NSInteger stops;
@property(nonatomic) NSInteger starts;
@property(nonatomic) BOOL failStart;
@property(nonatomic) PCLiveRecordingVideoMode recordingVideoMode;
@end
@implementation FixtureRecordingBackend
- (CGFloat)visibleVideoArea { return self.area; }
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    (void)completion;
    self.starts++;
    if (self.failStart) {
        if (error != NULL) *error = PCLiveRecordingError(900, @"Synthetic start failure");
        return NO;
    }
    return [[@"new received media" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:url options:0 error:error];
}
- (void)stop { self.stops++; }
@end
@interface FixtureRecordingMenuItem : NSObject
@property(nonatomic) SEL action;
@property(nonatomic, copy) NSString *title;
@end
@implementation FixtureRecordingMenuItem @end
@interface FixtureRecordingController : PCLiveRecordingController
@property(nonatomic, copy) NSArray<NSURL *> *fixtureDestinations;
@property(nonatomic) NSUInteger fixtureChoices;
@property(nonatomic) NSUInteger fixtureAlerts;
@end
@implementation FixtureRecordingController
- (BOOL)hasRecordingPresenter { return YES; }
- (void)chooseDestination:(void (^)(NSURL *))completion {
    self.fixtureChoices++;
    NSURL *url = self.fixtureDestinations.firstObject;
    if (url == nil) return; // The user cancelled this Save dialog.
    self.fixtureDestinations = [self.fixtureDestinations subarrayWithRange:NSMakeRange(1, self.fixtureDestinations.count - 1)];
    completion(url);
}
- (void)alert:(NSString *)title message:(NSString *)message { (void)title; (void)message; self.fixtureAlerts++; }
@end
static NSURL *pendingFixture(NSString *contents, NSTimeInterval age) {
    NSURL *directory = PCCreatePendingRecordingDirectory(NULL);
    check(directory != nil, "create owned pending directory");
    NSURL *url = [directory URLByAppendingPathComponent:@"recording.mp4"];
    check([[contents dataUsingEncoding:NSUTF8StringEncoding] writeToURL:url atomically:NO], "create synthetic pending clip");
    NSDate *date = [NSDate dateWithTimeIntervalSinceNow:-age];
    check([NSFileManager.defaultManager setAttributes:@{NSFileCreationDate:date, NSFileModificationDate:date} ofItemAtPath:url.path error:NULL], "set pending queue order");
    return url;
}
static void settlePending(FixtureRecordingController *controller) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while ((controller.finishing || controller.pendingRecordings.count > 0) && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    check(!controller.finishing && controller.pendingRecordings.count == 0, "bounded pending queue completion");
}
int main(void) {
    @autoreleasepool {
        NSString *suite = [@"io.playcover.recording-test." stringByAppendingString:NSUUID.UUID.UUIDString];
        testDefaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        Method defaultsMethod = class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults));
        IMP originalDefaults = method_setImplementation(defaultsMethod, (IMP)isolatedDefaults);
        NSURL *root = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        check([NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:NO attributes:nil error:NULL], "create isolated files");
        PCRecoveryFixtureSupport = [root URLByAppendingPathComponent:@"private-staging" isDirectory:YES];
        PCRecoveryFixtureTemporary = [root URLByAppendingPathComponent:@"legacy-staging" isDirectory:YES];
        FixtureRecordingBackend *small = [FixtureRecordingBackend new], *large = [FixtureRecordingBackend new];
        small.area = 10; large.area = 100;
        PCRegisterLiveRecordingBackend(small); PCRegisterLiveRecordingBackend(large);
        if (!PCRecordingScope()) {
            check(PCRecordingController == nil, "unrelated app never registers recording");
            puts("PASS: unrelated bundle leaves recording inactive");
        } else {
            FixtureRecordingController *controller = [FixtureRecordingController new];
            controller.backends = PCRecordingShared().backends;
            PCRecordingController = controller;
            check(controller.availableBackend == large, "select supported visible source");
            [controller chooseAll:nil]; check(controller.videoMode == PCLiveRecordingVideoModeAllVisible, "all participants option");
            controller.recording = YES; controller.activeBackend = large;
            [controller choosePrimary:nil]; check(controller.videoMode == PCLiveRecordingVideoModeAllVisible, "freeze selection during capture");
            PCStopLiveRecordingForSourceChange(small); check(large.stops == 0, "ignore other media source");
            PCStopLiveRecordingForSourceChange(large); PCStopLiveRecordingForSourceChange(large);
            check(large.stops == 1 && controller.finishing && !controller.recording, "stop once on live source change");
            controller.finishing = NO; controller.activeBackend = nil;
            NSData *first = [@"synthetic media payload" dataUsingEncoding:NSUTF8StringEncoding];
            NSURL *work = [root URLByAppendingPathComponent:@"work" isDirectory:YES];
            [NSFileManager.defaultManager createDirectoryAtURL:work withIntermediateDirectories:NO attributes:nil error:NULL];
            NSURL *source = [work URLByAppendingPathComponent:@"recording.mp4"];
            NSURL *destination = [root URLByAppendingPathComponent:@"chosen.mp4"];
            [first writeToURL:source atomically:YES];
            controller.workingURL = source; controller.workingDirectory = work;
            controller.destination = destination; controller.destinationState = PCRecordingFileState(destination);
            [controller saveWorkingToDestination]; settle(controller);
            check([[NSData dataWithContentsOfURL:destination] isEqualToData:first] && controller.workingURL == nil, "publish completed file exactly once");
            [NSFileManager.defaultManager createDirectoryAtURL:work withIntermediateDirectories:NO attributes:nil error:NULL];
            [first writeToURL:source atomically:YES];
            controller.workingURL = source; controller.workingDirectory = work;
            controller.destination = destination; controller.destinationState = PCRecordingFileState(destination);
            NSData *external = [@"newer user contents must survive" dataUsingEncoding:NSUTF8StringEncoding];
            [external writeToURL:destination atomically:YES];
            [controller saveWorkingToDestination]; settle(controller);
            check([[NSData dataWithContentsOfURL:destination] isEqualToData:external] && controller.workingURL != nil,
                "changed destination survives and clip stays recoverable");
            NSURL *recovered = [root URLByAppendingPathComponent:@"recovered.mp4"];
            controller.destination = recovered; controller.destinationState = PCRecordingFileState(recovered);
            [controller saveWorkingToDestination]; settle(controller);
            check([[NSData dataWithContentsOfURL:recovered] isEqualToData:first] && controller.workingURL == nil, "save pending clip to another folder");

            NSURL *oldest = pendingFixture(@"oldest received media", 1000);
            NSURL *second = pendingFixture(@"second received media", 500);
            [controller restorePendingRecording];
            check([controller.workingURL isEqual:oldest] && controller.pendingRecordings.count == 2, "restore entire persistent oldest-first queue");
            FixtureRecordingMenuItem *start = [FixtureRecordingMenuItem new], *pending = [FixtureRecordingMenuItem new], *status = [FixtureRecordingMenuItem new];
            start.action = @selector(start:); pending.action = @selector(savePending:);
            controller.pendingItem = (id<PCRecordingMenuItem>)pending; controller.statusItem = (id<PCRecordingMenuItem>)status;
            check(menuEnabled(controller, start), "pending clips never disable a supported new recording");
            controller.fixtureDestinations = @[[root URLByAppendingPathComponent:@"new-choice.mp4"]];
            [controller start:nil];
            NSURL *newClip = controller.workingURL;
            check(controller.recording && large.starts == 1 && ![newClip isEqual:oldest] && ![newClip isEqual:second], "new recording gets independent staging despite backlog");
            check(controller.pendingRecordings.count == 2 && PCFindPendingLiveRecordings().count == 3, "active clip excluded from pending count");
            check([status.title containsString:@"2 grabaciones pendientes"] && [pending.title containsString:@"(2)"], "menu shows backlog while recording");
            check(!menuEnabled(controller, pending) && !menuEnabled(controller, start), "active capture serializes save dialogs and second starts");
            [controller finishGeneration:controller.generation error:PCLiveRecordingError(901, @"Synthetic interruption")];
            check(!controller.recording && !controller.finishing && controller.pendingRecordings.count == 3, "interrupted nonempty new clip joins recoverable backlog");
            check([NSFileManager.defaultManager fileExistsAtPath:oldest.path] && [NSFileManager.defaultManager fileExistsAtPath:second.path], "earlier pending clips untouched by new capture");

            large.failStart = YES;
            controller.fixtureDestinations = @[[root URLByAppendingPathComponent:@"failed-choice.mp4"]];
            [controller start:nil];
            check(!controller.recording && [controller.workingURL isEqual:oldest] && controller.pendingRecordings.count == 3, "failed new start restores backlog without deleting prior clips");
            large.failStart = NO;
            FixtureRecordingController *restarted = [FixtureRecordingController new];
            restarted.backends = controller.backends;
            [restarted restorePendingRecording];
            check([restarted.workingURL isEqual:oldest] && restarted.pendingRecordings.count == 3, "relaunch recovers all queued clips in order");
            restarted.fixtureDestinations = @[]; [restarted savePending:nil];
            check(restarted.pendingRecordings.count == 3 && !restarted.finishing, "cancel preserves entire queue");

            NSURL *conflict = [root URLByAppendingPathComponent:@"conflict.mp4"];
            [first writeToURL:conflict atomically:YES];
            restarted.destination = conflict; restarted.destinationState = PCRecordingFileState(conflict);
            [external writeToURL:conflict atomically:YES];
            [restarted saveWorkingToDestination]; settle(restarted);
            check(restarted.pendingRecordings.count == 3 && [[NSData dataWithContentsOfURL:conflict] isEqualToData:external], "failed queue export preserves each clip and external destination");
            NSURL *one = [root URLByAppendingPathComponent:@"one.mp4"], *two = [root URLByAppendingPathComponent:@"two.mp4"], *three = [root URLByAppendingPathComponent:@"three.mp4"];
            restarted.fixtureDestinations = @[one, two, three];
            [restarted savePending:nil]; settlePending(restarted);
            check([[NSString stringWithContentsOfURL:one encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"oldest received media"] &&
                [[NSString stringWithContentsOfURL:two encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"second received media"] &&
                [[NSString stringWithContentsOfURL:three encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"new received media"], "individual Save dialogs export each queued clip in oldest-first order");
            check(restarted.fixtureChoices == 4 && restarted.workingURL == nil && PCFindPendingLiveRecording() == nil, "successful queue exports remove only their own staging and finish once");
            NSURL *late = pendingFixture(@"", 0);
            restarted.workingURL = late;
            restarted.workingDirectory = late.URLByDeletingLastPathComponent;
            restarted.activeBackend = large;
            restarted.recording = YES;
            NSUInteger lateGeneration = ++restarted.generation;
            [restarted finishGeneration:lateGeneration error:PCLiveRecordingError(902, @"Synthetic native close timeout")];
            check([NSFileManager.defaultManager fileExistsAtPath:late.URLByDeletingLastPathComponent.path] &&
                restarted.pendingRecordings.count == 0 && menuEnabled(restarted, start), "empty timed-out SDK directory survives without blocking new recordings");
            check([[@"late received media" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:late atomically:NO], "late native SDK completion still has its private destination");
            check(restarted.pendingRecordings.count == 1, "late native file joins the persistent queue");
            NSURL *lateExport = [root URLByAppendingPathComponent:@"late.mp4"];
            restarted.fixtureDestinations = @[lateExport];
            [restarted savePending:nil]; settlePending(restarted);
            check([[NSString stringWithContentsOfURL:lateExport encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"late received media"], "late native clip remains exportable after timeout");
            puts("PASS: recording selection, source changes, coordinated saving, independent pending queue, new starts, export failure, cancellation and relaunch");
        }
        [NSFileManager.defaultManager removeItemAtURL:root error:NULL];
        method_setImplementation(defaultsMethod, originalDefaults);
        [testDefaults removePersistentDomainForName:suite];
    }
    return 0;
}
