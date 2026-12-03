// SPDX-License-Identifier: GPL-3.0-or-later
// SDK-shaped fixtures only. All strings below are synthetic placeholders.
#define PC_SDK_LOG_DIAGNOSTICS_TEST 1
#import "ClapperSDKLogDiagnostics.m"
#import <stdio.h>
#import <stdlib.h>

@protocol IXLiveBaseDelegate <NSObject>
@optional
- (void)onLog:(NSString *)message LogLevel:(int32_t)level WhichModule:(NSString *)module;
- (void)onLicenceLoaded:(int32_t)code Reason:(NSString *)reason;
@end

static void PCSDKLogTestRequire(BOOL condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    abort();
}

static __weak id PCSDKLogTestNativeDelegate;
static NSUInteger PCSDKLogTestSetterCalls, PCSDKLogTestConsoleCalls, PCSDKLogTestLevelCalls;
static BOOL PCSDKLogTestConsoleEnabled = YES;
static NSInteger PCSDKLogTestLevel = -1;

@interface IRTCCloud : NSObject
+ (void)setLogDelegate:(id)delegate;
+ (void)setLogLevel:(NSInteger)level;
+ (void)setConsoleEnabled:(BOOL)enabled;
@end
@implementation IRTCCloud
+ (void)setLogDelegate:(id)delegate { PCSDKLogTestNativeDelegate = delegate; PCSDKLogTestSetterCalls++; }
+ (void)setLogLevel:(NSInteger)level { PCSDKLogTestLevel = level; PCSDKLogTestLevelCalls++; }
+ (void)setConsoleEnabled:(BOOL)enabled { PCSDKLogTestConsoleEnabled = enabled; PCSDKLogTestConsoleCalls++; }
@end

@interface PCSDKLogRouteOpaque : NSObject @end
@implementation PCSDKLogRouteOpaque
- (NSString *)description { PCSDKLogTestRequire(NO, "opaque route description inspected"); return nil; }
- (NSString *)debugDescription { PCSDKLogTestRequire(NO, "opaque route debug description inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCSDKLogTestRequire(NO, "opaque route object inspected"); return NO; }
@end

typedef struct {
    __unsafe_unretained id receiver, argument, module;
    SEL selector;
    NSInteger level;
    NSUInteger calls;
} PCSDKLogRouteCall;
static PCSDKLogRouteCall PCSDKLogRouteCalls[PCSDKLogRouteCount];
static NSInteger PCSDKLogRouteNativeResult;
static BOOL PCSDKLogRouteRewriteMessage;
static __weak id PCSDKLogRouteIXDelegateValue;
static NSUInteger PCSDKLogRouteIXGetterCalls;

static void PCSDKLogRouteRecord(PCSDKLogRouteEvent event, id receiver, SEL selector, id argument, id module, NSInteger level) {
    PCSDKLogRouteCall *call = &PCSDKLogRouteCalls[event];
    call->receiver = receiver; call->selector = selector; call->argument = argument;
    call->module = module; call->level = level; call->calls++;
}

@interface IXLiveBase : PCSDKLogRouteOpaque
- (void)setDelegate:(id)delegate;
- (id)delegate;
@end
@implementation IXLiveBase
- (void)setDelegate:(id)delegate {
    PCSDKLogRouteRecord(PCSDKLogRouteIXDelegate, self, _cmd, delegate, nil, 0);
    PCSDKLogRouteIXDelegateValue = delegate;
}
- (id)delegate { PCSDKLogRouteIXGetterCalls++; return PCSDKLogRouteIXDelegateValue; }
@end

@interface V2IXLivePremier : PCSDKLogRouteOpaque
+ (void)setObserver:(id)observer;
+ (NSInteger)setLogConfig:(id)config;
@end
@implementation V2IXLivePremier
+ (void)setObserver:(id)observer { PCSDKLogRouteRecord(PCSDKLogRoutePremierObserver, self, _cmd, observer, nil, 0); }
+ (NSInteger)setLogConfig:(id)config {
    PCSDKLogRouteRecord(PCSDKLogRoutePremierConfig, self, _cmd, config, nil, 0);
    return PCSDKLogRouteNativeResult;
}
@end

@interface TCLog : PCSDKLogRouteOpaque
- (void)onLog:(id)message LogLevel:(int32_t)level WhichModule:(id)module;
@end
@implementation TCLog
- (void)onLog:(id)message LogLevel:(int32_t)level WhichModule:(id)module {
    PCSDKLogRouteRecord(PCSDKLogRouteNativeConsumer, self, _cmd, message, module, level);
    if (PCSDKLogRouteRewriteMessage) [(NSMutableString *)message setString:@"User kicked out|code:-18|synthetic"];
}
@end

@interface PCSDKLogRouteWrongABI : NSObject
+ (int32_t)setLogConfig:(id)config;
@end
@implementation PCSDKLogRouteWrongABI
+ (int32_t)setLogConfig:(id)config { (void)config; return 0; }
@end

static Class PCSDKLogRouteTarget(NSUInteger index) {
    PCSDKLogRouteHook *hook = &PCSDKLogRouteHooks[index];
    Class cls = objc_getClass(hook->className);
    return hook->classMethod ? object_getClass(cls) : cls;
}

static void (*PCSDKLogRouteOuterOriginal)(id, SEL, id);
static NSUInteger PCSDKLogRouteOuterCalls;
static void PCSDKLogRouteOuter(id receiver, SEL selector, id argument) {
    PCSDKLogRouteOuterCalls++;
    PCSDKLogRouteOuterOriginal(receiver, selector, argument);
}

static void PCSDKLogTestRoutes(BOOL enabled, IMP originals[PCSDKLogRouteCount]) {
    for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++) {
        PCSDKLogRouteHook *hook = &PCSDKLogRouteHooks[index];
        IMP current = class_getMethodImplementation(PCSDKLogRouteTarget(index), sel_registerName(hook->selectorName));
        PCSDKLogTestRequire(hook->installed == enabled && current == (enabled ? hook->replacement : originals[index]), "route hook scope/implementation changed");
        if (enabled) PCSDKLogTestRequire(hook->original == originals[index], "route original captured after mutation");
    }
    PCSDKLogTestRequire(!PCSDKLogRouteSignature(NULL, &PCSDKLogRouteHooks[PCSDKLogRoutePremierConfig]) &&
        !PCSDKLogRouteSignature(class_getClassMethod(PCSDKLogRouteWrongABI.class, @selector(setLogConfig:)),
            &PCSDKLogRouteHooks[PCSDKLogRoutePremierConfig]), "incorrect route return ABI accepted");
    IXLiveBase *base = [IXLiveBase new];
    id opaque = [PCSDKLogRouteOpaque new];
    [base setDelegate:opaque];
    PCSDKLogTestRequire(PCSDKLogRouteIXGetterCalls == (enabled ? 1 : 0), "delegate getter observed outside hook scope");
    if (enabled) {
        PCSDKLogDelegateState state = PCSDKLogReadIXDelegate(base, opaque);
        PCSDKLogTestRequire(state.getterVerified && state.present && state.matchesArgument && !state.respondsOnLog &&
            !state.exactTCLog && !state.ownOnLogMethod && !state.exactProxy && !state.callbackABI, "opaque delegate scalar state differs");
    }
    [V2IXLivePremier setObserver:opaque];
    PCSDKLogRouteNativeResult = -((NSInteger)UINT32_MAX + 123);
    PCSDKLogTestRequire([V2IXLivePremier setLogConfig:opaque] == PCSDKLogRouteNativeResult, "wide native config return changed");
    PCSDKLogTestRequire(atomic_load(&PCSDKLogRouteSequence) == (enabled ? 3 : 0), "setter completion sequence differs");
    for (NSUInteger index = 0; index < PCSDKLogRouteNativeConsumer; index++) {
        PCSDKLogRouteCall call = PCSDKLogRouteCalls[index];
        PCSDKLogTestRequire(call.calls == 1 && call.argument == opaque && call.module == nil &&
            call.receiver == (index == PCSDKLogRouteIXDelegate ? (id)base : (id)V2IXLivePremier.class) &&
            sel_isEqual(call.selector, sel_registerName(PCSDKLogRouteHooks[index].selectorName)), "opaque setter arguments changed");
    }
    TCLog *consumer = [TCLog new];
    if (enabled) {
        // Directly set fixture storage to test metadata without adding a native
        // setter call or retaining the observed object in production state.
        PCSDKLogRouteIXDelegateValue = consumer;
        PCSDKLogDelegateState state = PCSDKLogReadIXDelegate(base, consumer);
        PCSDKLogTestRequire(state.present && state.matchesArgument && state.respondsOnLog && state.exactTCLog &&
            state.ownOnLogMethod && !state.exactProxy && state.callbackABI, "fixed native consumer scalar state differs");
        PCSDKLogRouteIXDelegateValue = opaque;
    }
    NSMutableString *message = [@"User kicked out|code:17|synthetic" mutableCopy];
    PCSDKLogRouteRewriteMessage = YES;
    [consumer onLog:message LogLevel:INT32_MIN WhichModule:opaque];
    PCSDKLogRouteRewriteMessage = NO;
    PCSDKLogRouteCall call = PCSDKLogRouteCalls[PCSDKLogRouteNativeConsumer];
    PCSDKLogTestRequire(call.receiver == consumer && call.argument == message && call.module == opaque &&
        call.level == INT32_MIN && call.calls == 1, "native fixed log callback arguments changed");
    BOOL observedAfterOriginal = NO;
    for (NSUInteger index = 0; index < 64; index++) {
        PCSDKLogSignature signature = PCSDKLogSignatures[index];
        if (signature.occupied && signature.classification.kickCodePresent && signature.classification.kickCode == -18)
            observedAfterOriginal = YES;
        PCSDKLogTestRequire(!signature.occupied || signature.classification.kickCode != 17, "classification preceded native callback");
    }
    PCSDKLogTestRequire(observedAfterOriginal == enabled && atomic_load(&PCSDKLogNativeMessages) == (enabled ? 1 : 0),
        "native consumer classification scope/order differs");
    [consumer onLog:nil LogLevel:INT32_MAX WhichModule:opaque];
    call = PCSDKLogRouteCalls[PCSDKLogRouteNativeConsumer];
    PCSDKLogTestRequire(call.argument == nil && call.module == opaque && call.level == INT32_MAX && call.calls == 2,
        "nil native callback arguments changed");
    if (enabled) {
        SEL setter = @selector(setDelegate:);
        PCSDKLogRouteOuterOriginal = (void *)class_getMethodImplementation(IXLiveBase.class, setter);
        Method method = class_getInstanceMethod(IXLiveBase.class, setter);
        class_replaceMethod(IXLiveBase.class, setter, (IMP)PCSDKLogRouteOuter, method_getTypeEncoding(method));
        PCSDKLogInstallRouteObservers(); PCSDKLogInstallRouteObservers();
        PCSDKLogTestRequire(class_getMethodImplementation(IXLiveBase.class, setter) == (IMP)PCSDKLogRouteOuter,
            "route reinstall recaptured outer wrapper");
        [base setDelegate:nil];
        PCSDKLogTestRequire(PCSDKLogRouteOuterCalls == 1 && PCSDKLogRouteCalls[PCSDKLogRouteIXDelegate].calls == 2 &&
            PCSDKLogRouteCalls[PCSDKLogRouteIXDelegate].argument == nil && atomic_load(&PCSDKLogRouteSequence) == 4 &&
            PCSDKLogRouteHooks[PCSDKLogRouteIXDelegate].original == originals[PCSDKLogRouteIXDelegate], "route forwarding chain cycled or changed nil");
    }
}

@interface PCSDKLogTestDelegate : NSObject <IXLiveBaseDelegate>
@property(nonatomic) NSUInteger calls;
@property(nonatomic) int32_t level, licenceCode;
@property(nonatomic, strong) NSString *message, *module, *reason;
@end
@implementation PCSDKLogTestDelegate
- (void)onLog:(NSString *)message LogLevel:(int32_t)level WhichModule:(NSString *)module {
    self.calls++; self.level = level; self.message = message; self.module = module;
}
- (void)onLicenceLoaded:(int32_t)code Reason:(NSString *)reason { self.licenceCode = code; self.reason = reason; }
@end

// A valid native delegate may implement its callbacks through ObjC forwarding.
@interface PCSDKLogTestForwarder : NSObject
@property(nonatomic, strong) PCSDKLogTestDelegate *target;
@end
@implementation PCSDKLogTestForwarder
- (BOOL)respondsToSelector:(SEL)selector { return [super respondsToSelector:selector] || [self.target respondsToSelector:selector]; }
- (id)forwardingTargetForSelector:(SEL)selector { return [self.target respondsToSelector:selector] ? self.target : [super forwardingTargetForSelector:selector]; }
@end

static void PCSDKLogTestParser(void) {
    PCSDKLogTestRequire(PCSDKLogClassify(nil).flags == 0, "nil log classified");
    PCSDKLogTestRequire(PCSDKLogClassify(@42).flags == 0, "non-string log classified");
    PCSDKLogTestRequire(PCSDKLogClassify(@"RemoveUser user_id=PLACEHOLDER_UID").flags == 0, "spatial RemoveUser classified as kick");
    PCSDKLogTestRequire(!PCSDKLogClassify(@"RoomID:12345 token=PLACEHOLDER_TOKEN code:99").kickCodePresent, "generic number extracted");
    PCSDKLogClassification result = PCSDKLogClassify(@"UID=PLACEHOLDER_UID token=PLACEHOLDER_TOKEN User kicked out|code:-31|delay:4");
    PCSDKLogTestRequire(result.kickCodePresent && result.kickCode == -31 && (result.flags & PCSDKLogServerKick), "verified kick code missing");
    PCSDKLogTestRequire(PCSDKLogClassify(@"User kicked out|code:+12345 ").kickCode == 12345, "five digit signed kick code missing");
    PCSDKLogTestRequire(PCSDKLogClassify(@"User kicked out|code:0").kickCodePresent, "zero code missing");
    for (NSString *invalid in @[@"User kicked out|code:123456", @"User kicked out|code:12345a",
                               @"User kicked out|code:+", @"User kicked out|code:",
                               @"User kicked out|code:12é", @"user kicked out|code:9"]) {
        PCSDKLogTestRequire(!PCSDKLogClassify(invalid).kickCodePresent, "invalid or unverified numeric field accepted");
    }
    PCSDKLogTestRequire(PCSDKLogClassify(@"duplicate user PLACEHOLDER_UID").flags & PCSDKLogDuplicateUser, "duplicate user flag missing");
    PCSDKLogTestRequire(PCSDKLogClassify(@"repeat user uid=PLACEHOLDER_UID").flags & PCSDKLogDuplicateUser, "repeat user flag missing");
    PCSDKLogTestRequire(!(PCSDKLogClassify(@"duplicate frame").flags & PCSDKLogDuplicateUser), "non-user duplicate flag");
    PCSDKLogTestRequire(PCSDKLogClassify(@"usersig expired license capture screen").flags ==
        (PCSDKLogAuthentication | PCSDKLogExpired | PCSDKLogLicence | PCSDKLogCapture | PCSDKLogScreen), "classification flags missing");
    NSString *padding = [@"x" stringByPaddingToLength:8192 withString:@"x" startingAtIndex:0];
    PCSDKLogTestRequire(PCSDKLogClassify([padding stringByAppendingString:@" User kicked out|code:17"]).flags == 0, "message beyond cap inspected");
    NSUInteger length = 8192 - [@"User kicked out|code:12" length];
    NSString *truncated = [[@"x" stringByPaddingToLength:length withString:@"x" startingAtIndex:0] stringByAppendingString:@"User kicked out|code:123"];
    PCSDKLogTestRequire(!PCSDKLogClassify(truncated).kickCodePresent, "truncated numeric field accepted");
}

static void PCSDKLogTestDrainMain(void) {
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
    while (!drained && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    PCSDKLogTestRequire(drained, "main bootstrap did not run");
}

static void PCSDKLogTestForwarding(void) {
    __weak PCSDKLogTestDelegate *released;
    @autoreleasepool {
        PCSDKLogTestDelegate *downstream = [PCSDKLogTestDelegate new];
        released = downstream;
        [IRTCCloud setLogDelegate:downstream];
        PCSDKLogTestRequire(PCSDKLogTestNativeDelegate == PCSDKLogProxy, "native setter did not receive proxy");
        NSString *message = @"UID=PLACEHOLDER_UID token=PLACEHOLDER_TOKEN User kicked out|code:-31|delay:4";
        NSString *module = @"PLACEHOLDER_MODULE";
        [(id<IXLiveBaseDelegate>)PCSDKLogTestNativeDelegate onLog:message LogLevel:INT32_MIN WhichModule:module];
        PCSDKLogTestRequire(downstream.calls == 1 && downstream.level == INT32_MIN && downstream.message == message && downstream.module == module, "log callback arguments changed");
        [(id<IXLiveBaseDelegate>)PCSDKLogTestNativeDelegate onLog:nil LogLevel:INT32_MAX WhichModule:nil];
        PCSDKLogTestRequire(downstream.calls == 2 && downstream.level == INT32_MAX && downstream.message == nil && downstream.module == nil, "nil callback arguments changed");
        NSString *reason = @"PLACEHOLDER_REASON";
        PCSDKLogTestRequire([PCSDKLogProxy respondsToSelector:@selector(onLicenceLoaded:Reason:)], "optional callback not advertised");
        [(id<IXLiveBaseDelegate>)PCSDKLogProxy onLicenceLoaded:INT32_MIN Reason:reason];
        PCSDKLogTestRequire(downstream.licenceCode == INT32_MIN && downstream.reason == reason, "optional callback ABI or arguments changed");
        PCSDKLogTestForwarder *forwarder = [PCSDKLogTestForwarder new];
        forwarder.target = downstream;
        [IRTCCloud setLogDelegate:forwarder];
        [PCSDKLogProxy onLog:message LogLevel:123 WhichModule:module];
        PCSDKLogTestRequire(downstream.calls == 3 && downstream.level == 123 && downstream.message == message, "forwarding native delegate bypassed");
        [IRTCCloud setLogDelegate:downstream];
    }
    PCSDKLogTestRequire(released == nil && PCSDKLogProxy.downstream == nil, "native delegate retained");
    PCSDKLogTestRequire([PCSDKLogProxy methodSignatureForSelector:@selector(onLicenceLoaded:Reason:)] != nil, "optional ABI lost after weak delegate disappeared");
    [(id<IXLiveBaseDelegate>)PCSDKLogProxy onLicenceLoaded:-9 Reason:@"PLACEHOLDER_REASON"];
    [IRTCCloud setLogDelegate:nil];
    PCSDKLogTestRequire(PCSDKLogProxy.downstream == nil && PCSDKLogTestNativeDelegate == PCSDKLogProxy, "nil native delegate not preserved");
    Method callback = class_getInstanceMethod(PCSDKLogDelegateProxy.class, @selector(onLog:LogLevel:WhichModule:));
    char type[16] = {0}; method_getArgumentType(callback, 3, type, sizeof(type));
    PCSDKLogTestRequire(strcmp(type, "i") == 0, "SDK callback level was not 32 bit");
}

static void PCSDKLogTestLimits(void) {
    memset(PCSDKLogSignatures, 0, sizeof(PCSDKLogSignatures));
    memset(PCSDKLogEmissionTimes, 0, sizeof(PCSDKLogEmissionTimes));
    PCSDKLogNextSignature = PCSDKLogNextEmission = 0;
    PCSDKLogSuppressed = 0; PCSDKLogFlushScheduled = NO;
    for (NSUInteger index = 1; index <= 20; index++) PCSDKLogObserve((PCSDKLogClassification){ .flags = (PCSDKLogFlags)index });
    NSUInteger count = 0;
    for (NSUInteger index = 0; index < 8; index++) if (PCSDKLogEmissionTimes[index] > 0) count++;
    PCSDKLogTestRequire(count == 8 && PCSDKLogSuppressed == 12, "eight per second limit failed");
    PCSDKLogClassification kick = PCSDKLogClassify(@"User kicked out|code:-47|delay:0");
    PCSDKLogObserve(kick);
    PCSDKLogTestRequire(PCSDKLogFlushScheduled, "critical kick code was dropped by rate limit");
    for (NSUInteger index = 1; index <= 200; index++) PCSDKLogObserve((PCSDKLogClassification){ .flags = (PCSDKLogFlags)index });
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    PCSDKLogEmission emissions[8]; BOOL schedule = NO;
    PCSDKLogTestRequire(PCSDKLogCollectPending(now + 0.1, emissions, &schedule) == 0 && schedule, "deferred kick violated rate limit");
    PCSDKLogTestRequire(PCSDKLogCollectPending(now + 1.1, emissions, &schedule) == 1 && !schedule, "deferred kick lost during unrelated log flood");
    PCSDKLogTestRequire(emissions[0].classification.kickCodePresent && emissions[0].classification.kickCode == -47 && emissions[0].count == 1, "deferred kick code or counter changed");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCSDKLogTestRequire(argc == 2, "expected test mode");
        BOOL enabled = strcmp(argv[1], "enabled") == 0 || strcmp(argv[1], "early-delegate") == 0;
        IMP original = method_getImplementation(class_getClassMethod(IRTCCloud.class, @selector(setLogDelegate:)));
        IMP routeOriginals[PCSDKLogRouteCount] = {0};
        for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++)
            routeOriginals[index] = class_getMethodImplementation(PCSDKLogRouteTarget(index), sel_registerName(PCSDKLogRouteHooks[index].selectorName));
        PCSDKLogInstall();
        PCSDKLogTestRoutes(enabled, routeOriginals);
        if (!enabled) {
            PCSDKLogTestRequire(!atomic_load(&PCSDKLogInstalled) && PCSDKLogProxy == nil, "diagnostics enabled outside scope");
            PCSDKLogTestRequire(method_getImplementation(class_getClassMethod(IRTCCloud.class, @selector(setLogDelegate:))) == original && PCSDKLogTestConsoleCalls == 0 && PCSDKLogTestLevelCalls == 0, "disabled SDK configuration changed");
            puts("SDK log diagnostics scope tests passed");
            return 0;
        }
        PCSDKLogTestRequire(PCSDKLogProxy != nil && PCSDKLogOriginalSetDelegate == original, "class setter hook missing");
        PCSDKLogTestRequire(PCSDKLogTestConsoleCalls == 1 && !PCSDKLogTestConsoleEnabled && PCSDKLogTestLevelCalls == 1 && PCSDKLogTestLevel == 0, "initial log configuration missing");
        PCSDKLogInstall();
        PCSDKLogTestRequire(PCSDKLogOriginalSetDelegate == original && PCSDKLogTestConsoleCalls == 1 && PCSDKLogTestLevelCalls == 1, "installation not idempotent");
        PCSDKLogTestDelegate *earlyDelegate = nil;
        if (strcmp(argv[1], "early-delegate") == 0) {
            earlyDelegate = [PCSDKLogTestDelegate new];
            [IRTCCloud setLogDelegate:earlyDelegate];
        }
        PCSDKLogTestDrainMain();
        PCSDKLogTestRequire(PCSDKLogTestSetterCalls == 1 && PCSDKLogTestNativeDelegate == PCSDKLogProxy, "bootstrap duplicated or omitted native setter");
        PCSDKLogTestRequire(PCSDKLogProxy.downstream == earlyDelegate, "bootstrap replaced observed native delegate");
        [IRTCCloud setLogLevel:2];
        PCSDKLogTestRequire(PCSDKLogTestLevel == 2, "later native log level changed");
        PCSDKLogTestParser();
        PCSDKLogTestForwarding();
        PCSDKLogTestLimits();
        puts("SDK log diagnostics parser, forwarding, bootstrap, and rate tests passed");
    }
    return 0;
}
