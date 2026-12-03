// SPDX-License-Identifier: GPL-3.0-or-later
#define PC_ENVIRONMENT_DIAGNOSTICS_TEST 1
#import "ClapperEnvironmentDiagnostics.m"
#import <stdio.h>
#import <stdlib.h>

static void PCEnvironmentRequire(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); abort(); }
}

static NSUInteger PCEnvironmentNativeChecks, PCEnvironmentNativeReports;
static __unsafe_unretained id PCEnvironmentNativePayload, PCEnvironmentNestedPayload;
static __unsafe_unretained id PCEnvironmentNativeReceiver;
static SEL PCEnvironmentNativeSelector;
static BOOL PCEnvironmentMutatePayload;

@interface TRReportManager : NSObject
+ (void)reportData:(id)payload;
@end
@implementation TRReportManager
+ (void)reportData:(id)payload {
    PCEnvironmentNativeReports++;
    PCEnvironmentNativePayload = payload;
    PCEnvironmentNativeReceiver = self;
    PCEnvironmentNativeSelector = _cmd;
    if (PCEnvironmentMutatePayload) [(NSMutableDictionary *)payload setObject:@3 forKey:@"env"];
}
@end

@interface AppDelegate : NSObject
- (void)checkEnvironment;
@end
@implementation AppDelegate
- (void)checkEnvironment {
    PCEnvironmentNativeChecks++;
    PCEnvironmentNativeReceiver = self;
    PCEnvironmentNativeSelector = _cmd;
    if (PCEnvironmentNestedPayload != nil) [TRReportManager reportData:PCEnvironmentNestedPayload];
}
@end

@interface PCEnvironmentChildDelegate : AppDelegate @end
@implementation PCEnvironmentChildDelegate @end
@interface PCEnvironmentChildReporter : TRReportManager @end
@implementation PCEnvironmentChildReporter @end

@interface PCEnvironmentOpaque : NSObject @end
@implementation PCEnvironmentOpaque
- (NSString *)description { PCEnvironmentRequire(NO, "opaque description inspected"); return nil; }
- (NSString *)debugDescription { PCEnvironmentRequire(NO, "opaque debugDescription inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCEnvironmentRequire(NO, "opaque kind messaged"); return NO; }
- (id)objectForKey:(id)key { (void)key; PCEnvironmentRequire(NO, "opaque dictionary messaged"); return nil; }
- (double)doubleValue { PCEnvironmentRequire(NO, "opaque number messaged"); return 0; }
@end

@interface PCEnvironmentPrivateDictionary : NSDictionary
@property(nonatomic, strong) NSDictionary *storage;
@property(nonatomic) NSUInteger reads;
@property(nonatomic) BOOL onlyAction;
@end
@implementation PCEnvironmentPrivateDictionary
- (NSUInteger)count { PCEnvironmentRequire(NO, "payload enumerated"); return 0; }
- (NSEnumerator *)keyEnumerator { PCEnvironmentRequire(NO, "payload keys inspected"); return nil; }
- (id)objectForKey:(id)key {
    PCEnvironmentRequire([@[@"action", @"env", @"detected", @"reason_code"] containsObject:key], "non-allowlisted payload field inspected");
    PCEnvironmentRequire(!self.onlyAction || [key isEqual:@"action"], "unrelated action fields inspected");
    self.reads++;
    return [self.storage objectForKey:key];
}
@end

@interface PCEnvironmentWrongABI : NSObject
- (id)checkEnvironment;
@end
@implementation PCEnvironmentWrongABI
- (id)checkEnvironment { return nil; }
@end

static const char *PCEnvironmentEvents[32];
static uint64_t PCEnvironmentEventSequences[32];
static PCEnvironmentSummary PCEnvironmentEventSummaries[32];
static NSUInteger PCEnvironmentEventCount;
static void PCEnvironmentObserve(const char *event, uint64_t sequence, PCEnvironmentSummary summary) {
    PCEnvironmentRequire(PCEnvironmentEventCount < 32, "event budget exceeded");
    PCEnvironmentEvents[PCEnvironmentEventCount] = event;
    PCEnvironmentEventSequences[PCEnvironmentEventCount] = sequence;
    PCEnvironmentEventSummaries[PCEnvironmentEventCount++] = summary;
}

static void (*PCEnvironmentOuterOriginal)(id, SEL);
static NSUInteger PCEnvironmentOuterCalls;
static void PCEnvironmentOuter(id receiver, SEL selector) {
    PCEnvironmentOuterCalls++;
    PCEnvironmentOuterOriginal(receiver, selector);
}

static void PCEnvironmentTestClassification(void) {
    id opaque = [PCEnvironmentOpaque new];
    PCEnvironmentPrivateDictionary *payload = [PCEnvironmentPrivateDictionary new];
    payload.storage = @{@"action": @"environment", @"env": @2, @"detected": @YES,
        @"reason_code": @"jailbreak_detected", @"reason_msg": opaque,
        @"token_SYNTHETIC_PRIVATE": opaque, @"raw_SYNTHETIC_PRIVATE": opaque};
    PCEnvironmentSummary summary = PCEnvironmentSummarize(payload);
    PCEnvironmentRequire(summary.relevant && summary.envPresent && summary.env == 2 && summary.detectedPresent &&
        summary.detected && summary.reason == PCEnvironmentReasonJailbreak && payload.reads == 4, "valid report summary differs");
    PCEnvironmentRequire(!PCEnvironmentSummarize(opaque).relevant, "opaque payload accepted");
    payload.onlyAction = YES;
    payload.storage = @{@"action": @"SYNTHETIC_PRIVATE_ACTION", @"env": opaque};
    PCEnvironmentRequire(!PCEnvironmentSummarize(payload).relevant && payload.reads == 5, "unrelated report inspected");
    for (NSString *code in @[@"jailbreak_detected", @"jb_loaded_image", @"jb_dyld_insert", @"jb_file_exists", @"jb_cydia_scheme", @"jb_write_system_dir"]) {
        PCEnvironmentRequire(PCEnvironmentClassifyReason(code) == PCEnvironmentReasonJailbreak, "known jailbreak reason differs");
    }
    PCEnvironmentRequire(PCEnvironmentClassifyReason(@"debugger_attached") == PCEnvironmentReasonDebugger &&
        PCEnvironmentClassifyReason(@"jailbreak_detected_SYNTHETIC_PRIVATE") == PCEnvironmentReasonOther &&
        PCEnvironmentClassifyReason(opaque) == PCEnvironmentReasonOther &&
        PCEnvironmentClassifyReason([@"SYNTHETIC_PRIVATE" stringByPaddingToLength:1000 withString:@"x" startingAtIndex:0]) == PCEnvironmentReasonOther,
        "reason code escaped fixed categories");
    for (id value in @[@(NAN), @(INFINITY), @(-INFINITY), @2.5, @100000, @(-2), opaque, @"2"]) {
        summary = PCEnvironmentSummarize(@{@"action": @"environment", @"env": value, @"detected": @2});
        PCEnvironmentRequire(summary.relevant && !summary.envPresent && !summary.detectedPresent, "invalid numeric scalar accepted");
    }
    summary = PCEnvironmentSummarize(@{@"action": @"environment", @"env": @99999, @"detected": @NO, @"reason_code": @"debugger_attached"});
    PCEnvironmentRequire(summary.envPresent && summary.env == 99999 && summary.detectedPresent && !summary.detected &&
        summary.reason == PCEnvironmentReasonDebugger, "numeric boundary or debugger category differs");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCEnvironmentRequire(argc == 2, "mode missing");
        BOOL enabled = strcmp(argv[1], "enabled") == 0;
        PCEnvironmentTestObserver = PCEnvironmentObserve;
        IMP originals[2] = { class_getMethodImplementation(AppDelegate.class, @selector(checkEnvironment)),
            class_getMethodImplementation(object_getClass(TRReportManager.class), @selector(reportData:)) };
        PCEnvironmentInstall(); PCEnvironmentInstall();
        for (NSUInteger index = 0; index < 2; index++) {
            PCEnvironmentHook *hook = &PCEnvironmentHooks[index];
            Class target = index == 0 ? AppDelegate.class : object_getClass(TRReportManager.class);
            IMP current = class_getMethodImplementation(target, sel_registerName(hook->selectorName));
            PCEnvironmentRequire(hook->installed == enabled && current == (enabled ? hook->replacement : originals[index]), "hook scope differs");
            PCEnvironmentRequire(!enabled || hook->original == originals[index], "original implementation changed");
        }
        PCEnvironmentRequire(!PCEnvironmentSignature(NULL, &PCEnvironmentHooks[0]) &&
            !PCEnvironmentSignature(class_getInstanceMethod(PCEnvironmentWrongABI.class, @selector(checkEnvironment)), &PCEnvironmentHooks[0]) &&
            PCEnvironmentOwnMethod(PCEnvironmentChildDelegate.class, @selector(checkEnvironment)) == NULL, "wrong or inherited ABI accepted");
        AppDelegate *delegate = [AppDelegate new];
        NSMutableDictionary *payload = [@{@"action": @"environment", @"env": @2, @"detected": @YES,
            @"reason_code": @"debugger_attached", @"reason_msg": [PCEnvironmentOpaque new]} mutableCopy];
        PCEnvironmentNestedPayload = payload;
        PCEnvironmentMutatePayload = YES;
        [delegate checkEnvironment];
        PCEnvironmentMutatePayload = NO;
        PCEnvironmentNestedPayload = nil;
        PCEnvironmentRequire(PCEnvironmentNativeChecks == 1 && PCEnvironmentNativeReports == 1 &&
            PCEnvironmentNativePayload == payload && PCEnvironmentNativeReceiver == TRReportManager.class &&
            sel_isEqual(PCEnvironmentNativeSelector, @selector(reportData:)), "native nested calls or arguments changed");
        PCEnvironmentRequire(PCEnvironmentEventCount == (enabled ? 3u : 0u), "event scope/count differs");
        if (enabled) {
            PCEnvironmentRequire(strcmp(PCEnvironmentEvents[0], "check_enter") == 0 && strcmp(PCEnvironmentEvents[1], "report") == 0 &&
                strcmp(PCEnvironmentEvents[2], "check_return") == 0 && PCEnvironmentEventSequences[0] == PCEnvironmentEventSequences[2] &&
                PCEnvironmentEventSummaries[1].env == 3 && PCEnvironmentEventSummaries[1].reason == PCEnvironmentReasonDebugger,
                "native call order or post-forwarding report summary differs");
        }
        id opaque = [PCEnvironmentOpaque new];
        [TRReportManager reportData:opaque];
        [TRReportManager reportData:nil];
        [PCEnvironmentChildReporter reportData:opaque];
        [[PCEnvironmentChildDelegate new] checkEnvironment];
        PCEnvironmentRequire(PCEnvironmentNativeChecks == 2 && PCEnvironmentNativeReports == 4 && PCEnvironmentNativePayload == opaque &&
            PCEnvironmentEventCount == (enabled ? 3u : 0u), "opaque/nil/subclass forwarding changed");
        if (enabled) {
            Method method = class_getInstanceMethod(AppDelegate.class, @selector(checkEnvironment));
            PCEnvironmentOuterOriginal = (void *)class_getMethodImplementation(AppDelegate.class, @selector(checkEnvironment));
            class_replaceMethod(AppDelegate.class, @selector(checkEnvironment), (IMP)PCEnvironmentOuter, method_getTypeEncoding(method));
            PCEnvironmentInstall(); PCEnvironmentInstall();
            PCEnvironmentRequire(class_getMethodImplementation(AppDelegate.class, @selector(checkEnvironment)) == (IMP)PCEnvironmentOuter &&
                PCEnvironmentHooks[0].original == originals[0], "reinstall recaptured forwarding chain");
            [delegate checkEnvironment];
            PCEnvironmentRequire(PCEnvironmentOuterCalls == 1 && PCEnvironmentNativeChecks == 3 && PCEnvironmentEventCount == 5,
                "outer forwarding chain changed");
        }
        PCEnvironmentTestClassification();
        printf("PASS: environment diagnostics %s\n", argv[1]);
    }
    return 0;
}
