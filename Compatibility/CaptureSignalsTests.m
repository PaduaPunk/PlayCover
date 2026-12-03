// SPDX-License-Identifier: GPL-3.0-or-later
// Native-shaped fixtures only; every payload below is synthetic.
#define PC_CAPTURE_SIGNALS_TEST 1
#define PC_ENVIRONMENT_DIAGNOSTICS_TEST 1
#import "ClapperCaptureSignals.m"
#import "ClapperEnvironmentDiagnostics.m"
#import <stdio.h>
#import <stdlib.h>

static void PCCaptureSignalRequire(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); abort(); }
}

typedef struct {
    NSUInteger calls;
    __unsafe_unretained id receiver, payload, page;
    SEL selector;
} PCCaptureSignalNativeCall;
static PCCaptureSignalNativeCall PCCaptureSignalNativeCalls[8];
static BOOL PCCaptureSignalNativeMutatesReport;
static BOOL PCCaptureSignalNativeInvokesBaseCompletion;
static NSUInteger PCCaptureSignalNativeEnvironmentChecks;

static void PCCaptureSignalRecord(NSUInteger index, id receiver, SEL selector, id payload, id page) {
    PCCaptureSignalNativeCalls[index].calls++;
    PCCaptureSignalNativeCalls[index].receiver = receiver;
    PCCaptureSignalNativeCalls[index].selector = selector;
    PCCaptureSignalNativeCalls[index].payload = payload;
    PCCaptureSignalNativeCalls[index].page = page;
}

@interface AppDelegate : NSObject
- (void)appTakeScreenshotNotification;
- (void)checkEnvironment;
@end
@implementation AppDelegate
- (void)appTakeScreenshotNotification { PCCaptureSignalRecord(0, self, _cmd, nil, nil); }
- (void)checkEnvironment { PCCaptureSignalNativeEnvironmentChecks++; }
@end

#if PC_CAPTURE_FIXTURE_CANONICAL
#define PC_CAPTURE_LIVE_RUNTIME_NAME "Clapper.TRLiveRoomViewController"
#define PC_CAPTURE_BASE_RUNTIME_NAME "mars_ios_base.TRBaseReport"
#else
#define PC_CAPTURE_LIVE_RUNTIME_NAME "_TtC7Clapper24TRLiveRoomViewController"
#define PC_CAPTURE_BASE_RUNTIME_NAME "_TtC13mars_ios_base12TRBaseReport"
#endif
__attribute__((objc_runtime_name(PC_CAPTURE_LIVE_RUNTIME_NAME)))
@interface PCCaptureSignalLiveFixture : NSObject
- (void)systemScreenshotReport;
- (void)appCaptured;
- (void)snapshotVideoPhoto;
@end

__attribute__((objc_runtime_name(PC_CAPTURE_BASE_RUNTIME_NAME)))
@interface PCCaptureSignalBaseFixture : NSObject
+ (void)reportDataWithDic:(id)payload complete:(void (^)(id))completion;
@end
@implementation PCCaptureSignalBaseFixture
+ (void)reportDataWithDic:(id)payload complete:(void (^)(id))completion {
    PCCaptureSignalRecord(7, self, _cmd, payload, completion);
    if (PCCaptureSignalNativeInvokesBaseCompletion && completion != nil) completion(payload);
}
@end
@implementation PCCaptureSignalLiveFixture
- (void)systemScreenshotReport { PCCaptureSignalRecord(1, self, _cmd, nil, nil); }
- (void)appCaptured { PCCaptureSignalRecord(2, self, _cmd, nil, nil); }
- (void)snapshotVideoPhoto { PCCaptureSignalRecord(6, self, _cmd, nil, nil); }
@end

@interface TRReportManager : NSObject
+ (void)reportAppScreenshot:(id)payload pageName:(id)page;
+ (void)reportAppTakeScreenshot:(id)payload pageName:(id)page;
+ (void)reportData:(id)payload;
@end
@implementation TRReportManager
+ (void)reportAppScreenshot:(id)payload pageName:(id)page { PCCaptureSignalRecord(3, self, _cmd, payload, page); }
+ (void)reportAppTakeScreenshot:(id)payload pageName:(id)page { PCCaptureSignalRecord(4, self, _cmd, payload, page); }
+ (void)reportData:(id)payload {
    PCCaptureSignalRecord(5, self, _cmd, payload, nil);
    if (PCCaptureSignalNativeMutatesReport) [(NSMutableDictionary *)payload setObject:@0 forKey:@"intercepted"];
}
@end

@interface PCCaptureSignalChildDelegate : AppDelegate @end
@implementation PCCaptureSignalChildDelegate @end
@interface PCCaptureSignalChildLive : PCCaptureSignalLiveFixture @end
@implementation PCCaptureSignalChildLive @end
@interface PCCaptureSignalChildReporter : TRReportManager @end
@implementation PCCaptureSignalChildReporter @end
@interface PCCaptureSignalChildBase : PCCaptureSignalBaseFixture @end
@implementation PCCaptureSignalChildBase @end

@interface PCCaptureSignalOpaque : NSObject @end
@implementation PCCaptureSignalOpaque
- (NSString *)description { PCCaptureSignalRequire(NO, "opaque description inspected"); return nil; }
- (NSString *)debugDescription { PCCaptureSignalRequire(NO, "opaque debugDescription inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCCaptureSignalRequire(NO, "opaque kind messaged"); return NO; }
- (id)objectForKey:(id)key { (void)key; PCCaptureSignalRequire(NO, "opaque dictionary messaged"); return nil; }
- (double)doubleValue { PCCaptureSignalRequire(NO, "opaque numeric value inspected"); return 0; }
@end

// A page-name value must only be classified by runtime ancestry, even if it is
// a real NSString subclass. None of its contents may be inspected or copied.
@interface PCCaptureSignalPrivateString : NSString @end
@implementation PCCaptureSignalPrivateString
- (NSUInteger)length { PCCaptureSignalRequire(NO, "private string length inspected"); return 0; }
- (unichar)characterAtIndex:(NSUInteger)index { (void)index; PCCaptureSignalRequire(NO, "private string content inspected"); return 0; }
- (BOOL)isEqualToString:(NSString *)other { (void)other; PCCaptureSignalRequire(NO, "private string compared"); return NO; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCCaptureSignalRequire(NO, "private string kind messaged"); return NO; }
- (NSString *)description { PCCaptureSignalRequire(NO, "private string described"); return nil; }
- (NSString *)debugDescription { PCCaptureSignalRequire(NO, "private string debugDescription inspected"); return nil; }
@end

@interface PCCaptureSignalPrivateDictionary : NSDictionary
@property(nonatomic, strong) NSDictionary *storage;
@property(nonatomic) NSUInteger reads;
@property(nonatomic) BOOL onlyAction;
@property(nonatomic) BOOL baseParser;
@end
@implementation PCCaptureSignalPrivateDictionary
- (NSUInteger)count { PCCaptureSignalRequire(NO, "payload enumerated"); return 0; }
- (NSEnumerator *)keyEnumerator { PCCaptureSignalRequire(NO, "payload keys inspected"); return nil; }
- (id)objectForKey:(id)key {
    NSArray *allowed = self.baseParser ? @[@"action", @"intercepted", @"screen_recording_state", @"screenshot_way",
        @"is_captured", @"is_recording", @"is_screen_recording", @"captured", @"data", @"params"] :
        @[@"action", @"intercepted", @"screen_recording_state", @"screenshot_way", @"type"];
    PCCaptureSignalRequire([allowed containsObject:key],
        "non-allowlisted payload key inspected");
    PCCaptureSignalRequire(!self.onlyAction || [key isEqual:@"action"], "unrelated report fields inspected");
    self.reads++;
    return [self.storage objectForKey:key];
}
@end

@interface PCCaptureSignalForbiddenDictionary : NSDictionary @end
@implementation PCCaptureSignalForbiddenDictionary
- (NSUInteger)count { PCCaptureSignalRequire(NO, "forbidden nested payload counted"); return 0; }
- (NSEnumerator *)keyEnumerator { PCCaptureSignalRequire(NO, "forbidden nested payload enumerated"); return nil; }
- (id)objectForKey:(id)key { (void)key; PCCaptureSignalRequire(NO, "forbidden nested payload inspected"); return nil; }
@end

@interface PCCaptureSignalWrongABI : NSObject
- (NSInteger)systemScreenshotReport;
+ (id)reportAppScreenshot:(id)payload pageName:(id)page;
+ (void)reportDataWithDic:(id)payload complete:(id)completion;
@end
@implementation PCCaptureSignalWrongABI
- (NSInteger)systemScreenshotReport { return 0; }
+ (id)reportAppScreenshot:(id)payload pageName:(id)page { (void)page; return payload; }
+ (void)reportDataWithDic:(id)payload complete:(id)completion { (void)payload; (void)completion; }
@end

static PCCaptureSignalEvent PCCaptureSignalEvents[64];
static PCCaptureSignalSummary PCCaptureSignalSummaries[64];
static NSUInteger PCCaptureSignalNativeCallsAtEvent[64];
static NSUInteger PCCaptureSignalEventCount, PCCaptureSignalEnvironmentEventCount;
static uint64_t PCCaptureSignalLastSequence;
static void PCCaptureSignalObserve(PCCaptureSignalEvent event, uint64_t sequence, PCCaptureSignalSummary summary) {
    PCCaptureSignalRequire(event >= 1 && event <= 8 && PCCaptureSignalEventCount < 64 && sequence > PCCaptureSignalLastSequence,
        "event domain/sequence differs");
    PCCaptureSignalLastSequence = sequence;
    PCCaptureSignalEvents[PCCaptureSignalEventCount] = event;
    PCCaptureSignalNativeCallsAtEvent[PCCaptureSignalEventCount] = PCCaptureSignalNativeCalls[event - 1].calls;
    PCCaptureSignalSummaries[PCCaptureSignalEventCount++] = summary;
}
static void PCCaptureSignalObserveEnvironment(const char *event, uint64_t sequence, PCEnvironmentSummary summary) {
    (void)sequence;
    PCCaptureSignalRequire(strcmp(event, "report") == 0 && summary.relevant && summary.envPresent && summary.env == 2 &&
        summary.detectedPresent && summary.detected && summary.reason == PCEnvironmentReasonJailbreak, "environment chain summary differs");
    PCCaptureSignalEnvironmentEventCount++;
}

static void PCCaptureSignalTestSummaries(void) {
    id opaque = [PCCaptureSignalOpaque new];
    id privateString = [PCCaptureSignalPrivateString new];
    PCCaptureSignalPrivateDictionary *payload = [PCCaptureSignalPrivateDictionary new];
    payload.storage = @{@"action": @"screenshot", @"intercepted": @1, @"screen_recording_state": @2,
        @"screenshot_way": @1, @"type": privateString, @"payload_SYNTHETIC_PRIVATE": opaque,
        @"reason_msg": opaque, @"token_SYNTHETIC_PRIVATE": opaque};
    PCCaptureSignalSummary summary = PCCaptureSignalSummarize(payload);
    PCCaptureSignalRequire(payload.reads == 5 && summary.action == PCCaptureSignalActionScreenshot &&
        summary.interceptedPresent && summary.intercepted == 1 && summary.screenRecordingStatePresent && summary.screenRecordingState == 2 &&
        summary.screenshotWayPresent && summary.screenshotWay == 1 && !summary.typePresent && summary.typeIsString, "screenshot summary differs");
    summary = PCCaptureSignalSummarize(@{@"action": @"recording", @"intercepted": @0, @"screen_recording_state": @0,
        @"screenshot_way": @0, @"type": @2});
    PCCaptureSignalRequire(summary.action == PCCaptureSignalActionRecording && summary.interceptedPresent && summary.intercepted == 0 &&
        summary.screenRecordingStatePresent && summary.screenRecordingState == 0 && summary.screenshotWayPresent && summary.screenshotWay == 0 &&
        summary.typePresent && summary.type == 2 && !summary.typeIsString, "recording numeric summary differs");
    payload.onlyAction = YES;
    payload.storage = @{@"action": @"SYNTHETIC_PRIVATE_ACTION", @"type": privateString};
    PCCaptureSignalRequire(PCCaptureSignalSummarize(payload).action == PCCaptureSignalActionOther && payload.reads == 6,
        "unknown action fields inspected");
    PCCaptureSignalRequire(PCCaptureSignalSummarize(opaque).action == PCCaptureSignalActionOther &&
        PCCaptureSignalSummarize(nil).action == PCCaptureSignalActionOther, "opaque/nil payload accepted");
    for (id value in @[@(NAN), @(INFINITY), @(-INFINITY), @(-1), @3, @0.5, opaque, @"1"]) {
        summary = PCCaptureSignalSummarize(@{@"action": @"recording", @"intercepted": value,
            @"screen_recording_state": value, @"screenshot_way": value, @"type": value});
        PCCaptureSignalRequire(!summary.interceptedPresent && !summary.screenRecordingStatePresent && !summary.screenshotWayPresent && !summary.typePresent,
            "out-of-domain scalar accepted");
    }
    summary = PCCaptureSignalSummarize(@{@"action": @"screenshot", @"intercepted": @2, @"screen_recording_state": @1, @"screenshot_way": @2, @"type": @1});
    PCCaptureSignalRequire(!summary.interceptedPresent && summary.screenRecordingStatePresent && summary.screenRecordingState == 1 &&
        !summary.screenshotWayPresent && summary.typePresent && summary.type == 1, "per-field scalar limits differ");
}

static void PCCaptureSignalTestBaseSummaries(void) {
    id opaque = [PCCaptureSignalOpaque new], privateString = [PCCaptureSignalPrivateString new];
    id forbidden = [PCCaptureSignalForbiddenDictionary new];
    PCCaptureSignalPrivateDictionary *payload = [PCCaptureSignalPrivateDictionary new];
    payload.baseParser = YES;
    payload.storage = @{@"action": @"ordinary", @"intercepted": @0,
        @"data": @{@"params": @{@"is_captured": @1, @"data": forbidden}},
        @"params": @{@"screen_recording_state": @2, @"is_recording": @0},
        @"type": privateString, @"pageName": privateString, @"session_id": opaque,
        @"userSig": opaque, @"reason_msg": opaque, @"unknown_container": forbidden};
    PCCaptureSignalSummary summary = PCCaptureSignalSummarizeBase(payload);
    PCCaptureSignalRequire(payload.reads == 10 && summary.action == PCCaptureSignalActionOther && summary.scalarMask == 27 &&
        summary.nodes == 4 && summary.maxDepth == 2 && summary.conflictMask == 0 && summary.captureValues[3] == 1 &&
        summary.captureValues[1] == 2 && summary.captureValues[4] == 0 && !summary.typePresent && !summary.typeIsString,
        "base field-only/nesting/privacy summary differs");
    summary = PCCaptureSignalSummarizeBase(@{@"action": @"screen_record_begin", @"is_captured": @0,
        @"screen_recording_state": @2, @"params": @{@"action": @"recording", @"is_captured": @1,
        @"screen_recording_state": @1, @"is_screen_recording": @0, @"captured": @1}});
    PCCaptureSignalRequire(summary.action == PCCaptureSignalActionCaptureLike && summary.actionMask == 6 &&
        summary.conflictMask == 10 && summary.captureValues[3] == 1 && summary.captureValues[1] == 2 &&
        summary.captureValues[5] == 0 && summary.captureValues[6] == 1, "base conflicting fields/action categories differ");
    for (NSString *action in @[@"capture_start", @"app_screenshot", @"SCREEN_RECORDING_BEGIN"]) {
        PCCaptureSignalRequire(PCCaptureSignalSummarizeBase(@{@"action": action}).action == PCCaptureSignalActionCaptureLike,
            "fixed capture action token not classified");
    }
    PCCaptureSignalRequire(PCCaptureSignalSummarizeBase(@{@"action": @"screenshot"}).action == PCCaptureSignalActionScreenshot &&
        PCCaptureSignalSummarizeBase(@{@"action": @"recording"}).action == PCCaptureSignalActionRecording &&
        PCCaptureSignalSummarizeBase(@{@"action": @"ordinary"}).action == PCCaptureSignalActionOther &&
        PCCaptureSignalSummarizeBase(@{@"action": [@"capture" stringByPaddingToLength:200 withString:@"x" startingAtIndex:0]}).action == PCCaptureSignalActionOther,
        "base exact categories/action size bound differs");
    for (id value in @[@(NAN), @(INFINITY), @(-INFINITY), @(-1), @3, @0.5, @"1", opaque]) {
        summary = PCCaptureSignalSummarizeBase(@{@"action": @"ordinary", @"intercepted": value, @"screen_recording_state": value,
            @"screenshot_way": value, @"is_captured": value, @"is_recording": value, @"is_screen_recording": value, @"captured": value});
        PCCaptureSignalRequire(summary.scalarMask == 0, "base invalid scalar accepted");
    }
    summary = PCCaptureSignalSummarizeBase(@{@"screen_recording_state": @2, @"intercepted": @2, @"screenshot_way": @2,
        @"is_captured": @2, @"is_recording": @2, @"is_screen_recording": @2, @"captured": @2});
    PCCaptureSignalRequire(summary.scalarMask == 2 && summary.captureValues[1] == 2, "base per-field scalar bounds differ");
    NSMutableDictionary *cycle = [@{@"captured": @0} mutableCopy];
    id cycleValue = cycle;
    [cycle setObject:cycleValue forKey:@"data"];
    summary = PCCaptureSignalSummarizeBase(cycle);
    PCCaptureSignalRequire(summary.nodes == 1 && summary.scalarMask == 64 && summary.captureValues[6] == 0, "base cycle/zero-presence handling differs");
    [cycle removeAllObjects];
    PCCaptureSignalRequire(PCCaptureSignalSummarizeBase(opaque).nodes == 0 && PCCaptureSignalSummarizeBase(nil).nodes == 0,
        "base opaque/nil payload inspected");
}

static void (*PCCaptureSignalOuterOriginal)(id, SEL, id);
static NSUInteger PCCaptureSignalOuterCalls;
static void PCCaptureSignalOuter(id receiver, SEL selector, id payload) {
    PCCaptureSignalOuterCalls++;
    PCCaptureSignalOuterOriginal(receiver, selector, payload);
}
static void (*PCCaptureSignalBaseOuterOriginal)(id, SEL, id, id);
static NSUInteger PCCaptureSignalBaseOuterCalls;
static void PCCaptureSignalBaseOuter(id receiver, SEL selector, id payload, id completion) {
    PCCaptureSignalBaseOuterCalls++;
    PCCaptureSignalBaseOuterOriginal(receiver, selector, payload, completion);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCCaptureSignalRequire(argc == 2, "mode missing");
        BOOL enabled = strcmp(argv[1], "enabled") == 0 || strcmp(argv[1], "environment-first") == 0;
        BOOL environmentFirst = strcmp(argv[1], "environment-first") == 0;
        PCCaptureSignalTestObserver = PCCaptureSignalObserve;
        PCEnvironmentTestObserver = PCCaptureSignalObserveEnvironment;
        IMP originals[8];
        for (NSUInteger index = 0; index < 8; index++) {
            PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
            Class cls = PCCaptureSignalResolveClass(hook);
            Class target = hook->classMethod ? object_getClass(cls) : cls;
            originals[index] = class_getMethodImplementation(target, sel_registerName(hook->selectorName));
        }
        if (environmentFirst) PCEnvironmentInstall();
        PCCaptureSignalInstall();
        if (!environmentFirst) PCEnvironmentInstall();
        PCCaptureSignalInstall(); PCEnvironmentInstall();
        for (NSUInteger index = 0; index < 8; index++) {
            PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
            Class cls = PCCaptureSignalResolveClass(hook);
            Class target = hook->classMethod ? object_getClass(cls) : cls;
            IMP current = class_getMethodImplementation(target, sel_registerName(hook->selectorName));
            IMP expectedCurrent = index == 5 && enabled && !environmentFirst ? PCEnvironmentHooks[1].replacement : hook->replacement;
            IMP expectedOriginal = index == 5 && enabled && environmentFirst ? PCEnvironmentHooks[1].replacement : originals[index];
            PCCaptureSignalRequire(hook->installed == enabled && current == (enabled ? expectedCurrent : originals[index]) &&
                (!enabled || hook->original == expectedOriginal), "hook scope/original/chain differs");
        }
        PCCaptureSignalRequire(PCEnvironmentHooks[1].installed == enabled && (!enabled || PCEnvironmentHooks[1].original ==
            (environmentFirst ? originals[5] : PCCaptureSignalHooks[5].replacement)), "environment observer chain differs");
        PCCaptureSignalRequire(!PCCaptureSignalSignature(NULL, &PCCaptureSignalHooks[1]) &&
            !PCCaptureSignalSignature(class_getInstanceMethod(PCCaptureSignalWrongABI.class, @selector(systemScreenshotReport)), &PCCaptureSignalHooks[1]) &&
            !PCCaptureSignalSignature(class_getClassMethod(PCCaptureSignalWrongABI.class, @selector(reportAppScreenshot:pageName:)), &PCCaptureSignalHooks[3]) &&
            !PCCaptureSignalSignature(class_getClassMethod(PCCaptureSignalWrongABI.class, @selector(reportDataWithDic:complete:)), &PCCaptureSignalHooks[7]) &&
            PCCaptureSignalOwnMethod(PCCaptureSignalChildLive.class, @selector(appCaptured)) == NULL, "incorrect/inherited method ABI accepted");
        AppDelegate *delegate = [AppDelegate new];
        PCCaptureSignalLiveFixture *live = [PCCaptureSignalLiveFixture new];
        id opaque = [PCCaptureSignalOpaque new];
        id privateString = [PCCaptureSignalPrivateString new];
        [delegate appTakeScreenshotNotification];
        [live systemScreenshotReport]; [live appCaptured];
        [TRReportManager reportAppScreenshot:opaque pageName:privateString];
        [TRReportManager reportAppTakeScreenshot:privateString pageName:opaque];
        NSMutableDictionary *capture = [@{@"action": @"recording", @"intercepted": @1, @"screen_recording_state": @2,
            @"screenshot_way": @0, @"type": privateString, @"reason_msg": opaque} mutableCopy];
        PCCaptureSignalNativeMutatesReport = YES;
        [TRReportManager reportData:capture];
        PCCaptureSignalNativeMutatesReport = NO;
        [live snapshotVideoPhoto];
        NSDictionary *baseCapture = @{@"action": @"ordinary", @"params": @{@"is_captured": @1}, @"type": privateString};
        __block NSUInteger completionCalls = 0;
        void (^completion)(id) = ^(id result) {
            PCCaptureSignalRequire(result == baseCapture, "native completion payload changed");
            completionCalls++;
        };
        PCCaptureSignalNativeInvokesBaseCompletion = YES;
        [PCCaptureSignalBaseFixture reportDataWithDic:baseCapture complete:completion];
        PCCaptureSignalNativeInvokesBaseCompletion = NO;
        PCCaptureSignalRequire(completionCalls == 1 && PCCaptureSignalNativeCalls[7].payload == baseCapture &&
            PCCaptureSignalNativeCalls[7].page == completion, "base opaque block forwarding changed");
        PCCaptureSignalRequire(PCCaptureSignalEventCount == (enabled ? 8u : 0u) && PCCaptureSignalEnvironmentEventCount == 0,
            "callback count/scope differs");
        for (NSUInteger index = 0; index < 8; index++) {
            PCCaptureSignalNativeCall call = PCCaptureSignalNativeCalls[index];
            id expectedReceiver = index == 0 ? (id)delegate : (index < 3 || index == 6 ? (id)live :
                (index == 7 ? (id)PCCaptureSignalBaseFixture.class : (id)TRReportManager.class));
            PCCaptureSignalRequire(call.calls == 1 && call.receiver == expectedReceiver &&
                sel_isEqual(call.selector, sel_registerName(PCCaptureSignalHooks[index].selectorName)), "native receiver/selector/count changed");
            if (enabled) PCCaptureSignalRequire(PCCaptureSignalEvents[index] == PCCaptureSignalHooks[index].event &&
                PCCaptureSignalNativeCallsAtEvent[index] == 0, "callback event order differs");
        }
        PCCaptureSignalRequire(PCCaptureSignalNativeCalls[3].payload == opaque && PCCaptureSignalNativeCalls[3].page == privateString &&
            PCCaptureSignalNativeCalls[4].payload == privateString && PCCaptureSignalNativeCalls[4].page == opaque && PCCaptureSignalNativeCalls[5].payload == capture,
            "opaque callback arguments changed");
        if (enabled) PCCaptureSignalRequire(PCCaptureSignalSummaries[5].intercepted == 1 && PCCaptureSignalSummaries[5].typeIsString,
            "report snapshot did not precede native mutation");
        [TRReportManager reportAppScreenshot:nil pageName:nil];
        [TRReportManager reportAppTakeScreenshot:nil pageName:nil];
        [TRReportManager reportData:nil]; [TRReportManager reportData:opaque];
        [PCCaptureSignalBaseFixture reportDataWithDic:nil complete:nil];
        [PCCaptureSignalBaseFixture reportDataWithDic:opaque complete:completion];
        PCCaptureSignalRequire(PCCaptureSignalNativeCalls[7].calls == 3 && PCCaptureSignalNativeCalls[7].payload == opaque &&
            PCCaptureSignalNativeCalls[7].page == completion && completionCalls == 1, "base nil/opaque forwarding changed");
        PCCaptureSignalRequire(PCCaptureSignalNativeCalls[3].calls == 2 && PCCaptureSignalNativeCalls[3].payload == nil && PCCaptureSignalNativeCalls[3].page == nil &&
            PCCaptureSignalNativeCalls[4].calls == 2 && PCCaptureSignalNativeCalls[5].calls == 3 && PCCaptureSignalNativeCalls[5].payload == opaque,
            "nil/opaque native forwarding changed");
        NSUInteger events = PCCaptureSignalEventCount;
        [[PCCaptureSignalChildDelegate new] appTakeScreenshotNotification];
        [[PCCaptureSignalChildLive new] systemScreenshotReport]; [[PCCaptureSignalChildLive new] appCaptured];
        [[PCCaptureSignalChildLive new] snapshotVideoPhoto];
        [PCCaptureSignalChildReporter reportAppScreenshot:opaque pageName:privateString];
        [PCCaptureSignalChildReporter reportAppTakeScreenshot:privateString pageName:opaque];
        [PCCaptureSignalChildReporter reportData:capture];
        [PCCaptureSignalChildBase reportDataWithDic:baseCapture complete:completion];
        PCCaptureSignalRequire(PCCaptureSignalEventCount == events && PCCaptureSignalEnvironmentEventCount == 0, "subclass callbacks observed");
        NSDictionary *environment = @{@"action": @"environment", @"env": @2, @"detected": @YES,
            @"reason_code": @"jailbreak_detected", @"reason_msg": opaque};
        [TRReportManager reportData:environment];
        PCCaptureSignalRequire(PCCaptureSignalEventCount == events && PCCaptureSignalEnvironmentEventCount == (enabled ? 1u : 0u),
            "report observers misclassified one another's actions");
        if (enabled) {
            Class target = object_getClass(TRReportManager.class);
            Method method = class_getInstanceMethod(target, @selector(reportData:));
            IMP captureOriginal = PCCaptureSignalHooks[5].original, environmentOriginal = PCEnvironmentHooks[1].original;
            PCCaptureSignalOuterOriginal = (void *)method_getImplementation(method);
            class_replaceMethod(target, @selector(reportData:), (IMP)PCCaptureSignalOuter, method_getTypeEncoding(method));
            PCCaptureSignalInstall(); PCEnvironmentInstall(); PCCaptureSignalInstall(); PCEnvironmentInstall();
            PCCaptureSignalRequire(class_getMethodImplementation(target, @selector(reportData:)) == (IMP)PCCaptureSignalOuter &&
                PCCaptureSignalHooks[5].original == captureOriginal && PCEnvironmentHooks[1].original == environmentOriginal,
                "reinstall recaptured outer observer chain");
            NSUInteger nativeCalls = PCCaptureSignalNativeCalls[5].calls;
            [TRReportManager reportData:capture]; [TRReportManager reportData:environment];
            PCCaptureSignalRequire(PCCaptureSignalOuterCalls == 2 && PCCaptureSignalNativeCalls[5].calls == nativeCalls + 2 &&
                PCCaptureSignalEventCount == events + 1 && PCCaptureSignalEnvironmentEventCount == 2,
                "outer observer chain duplicated or lost forwarding");
            Class baseTarget = object_getClass(PCCaptureSignalBaseFixture.class);
            Method baseMethod = class_getInstanceMethod(baseTarget, @selector(reportDataWithDic:complete:));
            IMP baseOriginal = PCCaptureSignalHooks[7].original;
            PCCaptureSignalBaseOuterOriginal = (void *)method_getImplementation(baseMethod);
            class_replaceMethod(baseTarget, @selector(reportDataWithDic:complete:), (IMP)PCCaptureSignalBaseOuter, method_getTypeEncoding(baseMethod));
            PCCaptureSignalInstall(); PCCaptureSignalInstall();
            NSUInteger baseCalls = PCCaptureSignalNativeCalls[7].calls, baseEvents = PCCaptureSignalEventCount;
            PCCaptureSignalNativeInvokesBaseCompletion = YES;
            [PCCaptureSignalBaseFixture reportDataWithDic:baseCapture complete:completion];
            PCCaptureSignalNativeInvokesBaseCompletion = NO;
            PCCaptureSignalRequire(class_getMethodImplementation(baseTarget, @selector(reportDataWithDic:complete:)) == (IMP)PCCaptureSignalBaseOuter &&
                PCCaptureSignalHooks[7].original == baseOriginal && PCCaptureSignalBaseOuterCalls == 1 &&
                PCCaptureSignalNativeCalls[7].calls == baseCalls + 1 && PCCaptureSignalEventCount == baseEvents + 1 && completionCalls == 2,
                "base outer wrapper duplicated/lost native or completion forwarding");
        }
        PCCaptureSignalTestSummaries();
        PCCaptureSignalTestBaseSummaries();
        printf("PASS: capture signals %s aliases=%s\n", argv[1], PC_CAPTURE_FIXTURE_CANONICAL ? "canonical" : "mangled");
    }
    return 0;
}
