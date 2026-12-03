// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in SDK log classification. Never persist or print a log message, module,
// participant identifier, URL, token, or signature. Native callbacks are forwarded
// untouched; only a bounded prefix is inspected transiently.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/log.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

typedef NS_OPTIONS(uint16_t, PCSDKLogFlags) {
    PCSDKLogDuplicateUser = 1 << 0,
    PCSDKLogServerKick = 1 << 1,
    PCSDKLogAuthentication = 1 << 2,
    PCSDKLogExpired = 1 << 3,
    PCSDKLogLicence = 1 << 4,
    PCSDKLogCapture = 1 << 5,
    PCSDKLogScreen = 1 << 6
};

typedef struct {
    PCSDKLogFlags flags;
    BOOL kickCodePresent;
    int32_t kickCode;
} PCSDKLogClassification;

static BOOL PCSDKLogHas(NSString *text, NSString *part) {
    return [text rangeOfString:part].location != NSNotFound;
}

static PCSDKLogClassification PCSDKLogClassify(id message) {
    PCSDKLogClassification result = {0};
    if (![message isKindOfClass:NSString.class]) return result;
    NSString *bounded = [(NSString *)message substringToIndex:MIN([(NSString *)message length], (NSUInteger)8192)];
    NSString *text = bounded.lowercaseString;
    BOOL user = PCSDKLogHas(text, @"user") || PCSDKLogHas(text, @"uid");
    if (user && (PCSDKLogHas(text, @"duplicate") || PCSDKLogHas(text, @"repeat") ||
                 PCSDKLogHas(text, @"same user") || PCSDKLogHas(text, @"same uid"))) {
        result.flags |= PCSDKLogDuplicateUser;
    }
    // RemoveUser by itself is also an audio spatial-effector operation.
    if (PCSDKLogHas(text, @"kickout") || PCSDKLogHas(text, @"kicked out") ||
        PCSDKLogHas(text, @"kickedout") || PCSDKLogHas(text, @"removed by server") ||
        PCSDKLogHas(text, @"remove user by server") || PCSDKLogHas(text, @"removeuser by server")) {
        result.flags |= PCSDKLogServerKick;
    }
    if (PCSDKLogHas(text, @"auth fail") || PCSDKLogHas(text, @"authentication fail") ||
        PCSDKLogHas(text, @"auth error") || PCSDKLogHas(text, @"autherror") ||
        PCSDKLogHas(text, @"invalid signature") || PCSDKLogHas(text, @"signature invalid") ||
        PCSDKLogHas(text, @"signature check fail") || PCSDKLogHas(text, @"invalid usersig") ||
        PCSDKLogHas(text, @"usersig invalid") || PCSDKLogHas(text, @"usersig expired")) {
        result.flags |= PCSDKLogAuthentication;
    }
    if (PCSDKLogHas(text, @"expired") || PCSDKLogHas(text, @"expire error")) result.flags |= PCSDKLogExpired;
    if (PCSDKLogHas(text, @"licence") || PCSDKLogHas(text, @"license")) result.flags |= PCSDKLogLicence;
    if (PCSDKLogHas(text, @"capture")) result.flags |= PCSDKLogCapture;
    if (PCSDKLogHas(text, @"screen")) result.flags |= PCSDKLogScreen;

    // The only extracted number follows this verified SDK kick-notification
    // prefix. Never extract numbers from room, user, URL, or generic code fields.
    NSString *prefix = @"User kicked out|code:";
    NSRange range = [bounded rangeOfString:prefix];
    if (range.location != NSNotFound) {
        NSUInteger index = NSMaxRange(range), length = bounded.length;
        int32_t sign = 1, number = 0;
        if (index < length && ([bounded characterAtIndex:index] == '-' || [bounded characterAtIndex:index] == '+')) {
            if ([bounded characterAtIndex:index] == '-') sign = -1;
            index++;
        }
        NSUInteger digits = 0;
        while (index < length) {
            unichar character = [bounded characterAtIndex:index];
            if (character < '0' || character > '9') break;
            if (++digits > 5) break;
            number = number * 10 + character - '0';
            index++;
        }
        BOOL boundary = index == length || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[bounded characterAtIndex:index]];
        // A truncated bounded prefix cannot prove the numeric field ended.
        BOOL truncatedEnd = index == length && [(NSString *)message length] > length;
        if (digits >= 1 && digits <= 5 && boundary && !truncatedEnd) {
            result.kickCodePresent = YES;
            result.kickCode = sign * number;
            result.flags |= PCSDKLogServerKick;
        }
    }
    return result;
}

typedef struct {
    PCSDKLogClassification classification;
    uint64_t count;
    NSTimeInterval lastEmission;
    BOOL occupied;
    BOOL pendingKick;
} PCSDKLogSignature;

typedef struct {
    PCSDKLogClassification classification;
    uint64_t count, suppressed;
} PCSDKLogEmission;

static os_unfair_lock PCSDKLogCounterLock = OS_UNFAIR_LOCK_INIT;
static PCSDKLogSignature PCSDKLogSignatures[64];
static NSUInteger PCSDKLogNextSignature, PCSDKLogNextEmission;
static NSTimeInterval PCSDKLogEmissionTimes[8];
static uint64_t PCSDKLogSuppressed;
static BOOL PCSDKLogFlushScheduled;

static BOOL PCSDKLogTakeEmission(PCSDKLogSignature *signature, NSTimeInterval now, PCSDKLogEmission *emission) {
    NSTimeInterval oldest = PCSDKLogEmissionTimes[PCSDKLogNextEmission];
    if ((signature->lastEmission != 0 && now - signature->lastEmission < 1) ||
        (oldest != 0 && now - oldest < 1)) return NO;
    signature->lastEmission = now;
    signature->pendingKick = NO;
    *emission = (PCSDKLogEmission){ signature->classification, signature->count, PCSDKLogSuppressed };
    PCSDKLogSuppressed = 0;
    PCSDKLogEmissionTimes[PCSDKLogNextEmission] = now;
    PCSDKLogNextEmission = (PCSDKLogNextEmission + 1) % 8;
    return YES;
}

static void PCSDKLogReport(PCSDKLogEmission emission) {
    PCSDKLogClassification classification = emission.classification;
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK log classification flags=%{public}u duplicateUser=%{public}d serverKick=%{public}d authentication=%{public}d expired=%{public}d licence=%{public}d capture=%{public}d screen=%{public}d kickCodePresent=%{public}d kickCode=%{public}d count=%{public}llu suppressed=%{public}llu",
        (unsigned int)classification.flags, (classification.flags & PCSDKLogDuplicateUser) != 0,
        (classification.flags & PCSDKLogServerKick) != 0, (classification.flags & PCSDKLogAuthentication) != 0,
        (classification.flags & PCSDKLogExpired) != 0, (classification.flags & PCSDKLogLicence) != 0,
        (classification.flags & PCSDKLogCapture) != 0, (classification.flags & PCSDKLogScreen) != 0,
        classification.kickCodePresent, classification.kickCode, (unsigned long long)emission.count,
        (unsigned long long)emission.suppressed);
}

static void PCSDKLogFlushPending(void);

static void PCSDKLogScheduleFlush(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        PCSDKLogFlushPending();
    });
}

// The SDK can stop logging immediately after a kick. Keep only numeric/enum
// classifications pending so a busy rate window cannot discard its only code.
static NSUInteger PCSDKLogCollectPending(NSTimeInterval now, PCSDKLogEmission emissions[8], BOOL *schedule) {
    NSUInteger count = 0;
    BOOL pending = NO;
    os_unfair_lock_lock(&PCSDKLogCounterLock);
    PCSDKLogFlushScheduled = NO;
    for (NSUInteger index = 0; index < 64; index++) {
        PCSDKLogSignature *signature = &PCSDKLogSignatures[index];
        if (!signature->pendingKick) continue;
        if (count < 8 && PCSDKLogTakeEmission(signature, now, &emissions[count])) count++;
        else pending = YES;
    }
    *schedule = pending && !PCSDKLogFlushScheduled;
    if (*schedule) PCSDKLogFlushScheduled = YES;
    os_unfair_lock_unlock(&PCSDKLogCounterLock);
    return count;
}

static void PCSDKLogFlushPending(void) {
    PCSDKLogEmission emissions[8];
    BOOL schedule = NO;
    NSUInteger count = PCSDKLogCollectPending(NSProcessInfo.processInfo.systemUptime, emissions, &schedule);
    for (NSUInteger index = 0; index < count; index++) PCSDKLogReport(emissions[index]);
    if (schedule) PCSDKLogScheduleFlush();
}

static void PCSDKLogObserve(PCSDKLogClassification classification) {
    if (classification.flags == 0 && !classification.kickCodePresent) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    PCSDKLogEmission emission = {0};
    BOOL emit = NO, schedule = NO;
    os_unfair_lock_lock(&PCSDKLogCounterLock);
    PCSDKLogSignature *signature = NULL;
    for (NSUInteger index = 0; index < 64; index++) {
        PCSDKLogSignature *candidate = &PCSDKLogSignatures[index];
        PCSDKLogClassification prior = candidate->classification;
        if (candidate->occupied && prior.flags == classification.flags &&
            prior.kickCodePresent == classification.kickCodePresent && prior.kickCode == classification.kickCode) {
            signature = candidate;
            break;
        }
    }
    if (signature == NULL) {
        // Never evict a kick awaiting emission for unrelated log categories.
        for (NSUInteger attempt = 0; attempt < 64; attempt++) {
            PCSDKLogSignature *candidate = &PCSDKLogSignatures[PCSDKLogNextSignature++ % 64];
            if (!candidate->pendingKick) { signature = candidate; break; }
        }
        if (signature == NULL) {
            PCSDKLogSuppressed++;
            os_unfair_lock_unlock(&PCSDKLogCounterLock);
            return;
        }
        *signature = (PCSDKLogSignature){ .classification = classification, .occupied = YES };
    }
    signature->count++;
    emit = PCSDKLogTakeEmission(signature, now, &emission);
    if (!emit) {
        PCSDKLogSuppressed++;
        if (classification.kickCodePresent) {
            signature->pendingKick = YES;
            schedule = !PCSDKLogFlushScheduled;
            if (schedule) PCSDKLogFlushScheduled = YES;
        }
    }
    os_unfair_lock_unlock(&PCSDKLogCounterLock);
    if (emit) PCSDKLogReport(emission);
    if (schedule) PCSDKLogScheduleFlush();
}

@interface PCSDKLogDelegateProxy : NSObject
@property (atomic, weak) id downstream;
// Verified IXLiveBaseDelegate encoding: v36@0:8@16i24@28.
- (void)onLog:(NSString *)message LogLevel:(int32_t)level WhichModule:(NSString *)module;
@end

@implementation PCSDKLogDelegateProxy
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.downstream respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector {
    id downstream = self.downstream;
    return [downstream respondsToSelector:selector] ? downstream : [super forwardingTargetForSelector:selector];
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *signature = [super methodSignatureForSelector:selector] ?: [self.downstream methodSignatureForSelector:selector];
    if (signature != nil) return signature;
    Protocol *protocol = objc_getProtocol("IXLiveBaseDelegate");
    if (protocol != nil) {
        struct objc_method_description description = protocol_getMethodDescription(protocol, selector, NO, YES);
        if (description.types != NULL) return [NSMethodSignature signatureWithObjCTypes:description.types];
    }
    return nil;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    id downstream = self.downstream;
    if ([downstream respondsToSelector:invocation.selector]) [invocation invokeWithTarget:downstream];
    // A weak native delegate can disappear after respondsToSelector:. Dropping
    // that optional callback has the same effect as an absent native delegate.
}
- (void)onLog:(NSString *)message LogLevel:(int32_t)level WhichModule:(NSString *)module {
    id downstream = self.downstream;
    PCSDKLogClassification classification;
    @autoreleasepool { classification = PCSDKLogClassify(message); }
    if ([downstream respondsToSelector:_cmd]) {
        ((void (*)(id, SEL, NSString *, int32_t, NSString *))objc_msgSend)(downstream, _cmd, message, level, module);
    }
    PCSDKLogObserve(classification);
}
@end

static PCSDKLogDelegateProxy *PCSDKLogProxy;
static IMP PCSDKLogOriginalSetDelegate;
static atomic_bool PCSDKLogAppDelegateObserved;
static atomic_bool PCSDKLogInstalled;

static BOOL PCSDKLogScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverSDKLogDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

typedef NS_ENUM(NSUInteger, PCSDKLogRouteEvent) {
    PCSDKLogRouteIXDelegate, PCSDKLogRoutePremierObserver,
    PCSDKLogRoutePremierConfig, PCSDKLogRouteNativeConsumer, PCSDKLogRouteCount
};

static void PCSDKLogIXDelegate(id, SEL, id);
static void PCSDKLogPremierObserver(id, SEL, id);
static NSInteger PCSDKLogPremierConfig(id, SEL, id);
static void PCSDKLogNativeConsumer(id, SEL, id, int32_t, id);

typedef struct {
    const char *className, *selectorName, *eventName, *returnType;
    BOOL classMethod;
    unsigned int argumentCount;
    const char *arguments[3];
    IMP replacement, original;
    Class target;
    BOOL installed;
} PCSDKLogRouteHook;

static PCSDKLogRouteHook PCSDKLogRouteHooks[PCSDKLogRouteCount] = {
    {.className="IXLiveBase", .selectorName="setDelegate:", .eventName="IX_BASE_DELEGATE",
     .returnType="v", .argumentCount=1, .arguments={"@"}, .replacement=(IMP)PCSDKLogIXDelegate},
    {.className="V2IXLivePremier", .selectorName="setObserver:", .eventName="PREMIER_OBSERVER",
     .classMethod=YES, .returnType="v", .argumentCount=1, .arguments={"@"}, .replacement=(IMP)PCSDKLogPremierObserver},
    {.className="V2IXLivePremier", .selectorName="setLogConfig:", .eventName="PREMIER_LOG_CONFIG",
     .classMethod=YES, .returnType="q", .argumentCount=1, .arguments={"@"}, .replacement=(IMP)PCSDKLogPremierConfig},
    // The native TCLog consumer is fixed-arity. Do not wrap variadic logger
    // methods such as IXCVideoLogger logAtLevel:message: using their metadata.
    {.className="TCLog", .selectorName="onLog:LogLevel:WhichModule:", .eventName="NATIVE_LOG_CONSUMER",
     .returnType="v", .argumentCount=3, .arguments={"@", "i", "@"}, .replacement=(IMP)PCSDKLogNativeConsumer}
};
static atomic_uint_fast64_t PCSDKLogRouteSequence, PCSDKLogNativeMessages;

typedef struct {
    BOOL getterVerified, present, matchesArgument, respondsOnLog, exactTCLog, ownOnLogMethod, exactProxy, callbackABI;
} PCSDKLogDelegateState;
static PCSDKLogDelegateState PCSDKLogReadIXDelegate(id, id);

static uint_fast64_t PCSDKLogRouteObserve(PCSDKLogRouteEvent event) {
    uint_fast64_t order = atomic_fetch_add_explicit(&PCSDKLogRouteSequence, 1, memory_order_relaxed) + 1;
    // Completion order only; no argument, class name or return value is
    // emitted here. Nested calls appear before their outer call.
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK log route event=%{public}s order=%{public}llu",
        PCSDKLogRouteHooks[event].eventName, (unsigned long long)order);
    return order;
}

static void PCSDKLogIXDelegate(id base, SEL selector, id delegate) {
    ((void (*)(id, SEL, id))PCSDKLogRouteHooks[PCSDKLogRouteIXDelegate].original)(base, selector, delegate);
    PCSDKLogDelegateState state = PCSDKLogReadIXDelegate(base, delegate);
    uint_fast64_t order = PCSDKLogRouteObserve(PCSDKLogRouteIXDelegate);
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK IX delegate order=%{public}llu getterVerified=%{public}d present=%{public}d matchesArgument=%{public}d respondsOnLog=%{public}d isTCLog=%{public}d ownOnLogMethod=%{public}d isDiagnosticProxy=%{public}d onLogABI=%{public}d",
        (unsigned long long)order, state.getterVerified, state.present, state.matchesArgument,
        state.respondsOnLog, state.exactTCLog, state.ownOnLogMethod, state.exactProxy, state.callbackABI);
}
static void PCSDKLogPremierObserver(id premier, SEL selector, id observer) {
    ((void (*)(id, SEL, id))PCSDKLogRouteHooks[PCSDKLogRoutePremierObserver].original)(premier, selector, observer);
    PCSDKLogRouteObserve(PCSDKLogRoutePremierObserver);
}
static NSInteger PCSDKLogPremierConfig(id premier, SEL selector, id config) {
    NSInteger result = ((NSInteger (*)(id, SEL, id))PCSDKLogRouteHooks[PCSDKLogRoutePremierConfig].original)(premier, selector, config);
    PCSDKLogRouteObserve(PCSDKLogRoutePremierConfig);
    return result;
}
static void PCSDKLogNativeConsumer(id consumer, SEL selector, id message, int32_t level, id module) {
    ((void (*)(id, SEL, id, int32_t, id))PCSDKLogRouteHooks[PCSDKLogRouteNativeConsumer].original)
        (consumer, selector, message, level, module);
    atomic_fetch_add_explicit(&PCSDKLogNativeMessages, 1, memory_order_relaxed);
    PCSDKLogClassification classification;
    @autoreleasepool { classification = PCSDKLogClassify(message); }
    PCSDKLogObserve(classification);
}

static BOOL PCSDKLogRouteSignature(Method method, PCSDKLogRouteHook *hook) {
    if (method == NULL || method_getNumberOfArguments(method) != hook->argumentCount + 2) return NO;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, hook->returnType) != 0) return NO;
    for (unsigned int index = 0; index < hook->argumentCount + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : index == 1 ? ":" : hook->arguments[index - 2];
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}

static PCSDKLogDelegateState PCSDKLogReadIXDelegate(id base, id argument) {
    PCSDKLogDelegateState state = {0};
    if (base == nil) return state;
    // Query the verified SDK getter, rather than inspecting ivars or arbitrary
    // objects passed to the setter. Only pointer equality and scalar metadata
    // are observed; no class name or object identifier is emitted or retained.
    Class baseClass = objc_getClass("IXLiveBase");
    SEL getter = sel_registerName("delegate");
    Method method = class_getInstanceMethod(baseClass, getter);
    PCSDKLogRouteHook expected = {.returnType="@", .argumentCount=0};
    if (!PCSDKLogRouteSignature(method, &expected)) return state;
    state.getterVerified = YES;
    id target = ((id (*)(id, SEL))method_getImplementation(method))(base, getter);
    state.present = target != nil;
    state.matchesArgument = target == argument;
    if (target == nil) return state;
    SEL callback = sel_registerName("onLog:LogLevel:WhichModule:");
    state.respondsOnLog = [target respondsToSelector:callback];
    Class targetClass = object_getClass(target);
    state.callbackABI = PCSDKLogRouteSignature(class_getInstanceMethod(targetClass, callback),
        &PCSDKLogRouteHooks[PCSDKLogRouteNativeConsumer]);
    state.exactTCLog = targetClass == objc_getClass("TCLog");
    state.exactProxy = targetClass == PCSDKLogDelegateProxy.class;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(targetClass, &count);
    for (unsigned int index = 0; index < count; index++)
        if (sel_isEqual(method_getName(methods[index]), callback)) { state.ownOnLogMethod = YES; break; }
    free(methods);
    return state;
}

static void PCSDKLogInstallRouteObservers(void) {
    if (!PCSDKLogScope()) return;
    Method methods[PCSDKLogRouteCount] = {0};
    IMP originals[PCSDKLogRouteCount] = {0};
    Class targets[PCSDKLogRouteCount] = {Nil};
    // Gather every original before changing any class or metaclass method.
    for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++) {
        PCSDKLogRouteHook *hook = &PCSDKLogRouteHooks[index];
        if (hook->installed) continue;
        Class cls = objc_getClass(hook->className);
        if (cls == Nil) continue;
        Class target = hook->classMethod ? object_getClass(cls) : cls;
        Method method = class_getInstanceMethod(target, sel_registerName(hook->selectorName));
        if (!PCSDKLogRouteSignature(method, hook)) continue;
        IMP original = method_getImplementation(method);
        BOOL ours = NO;
        for (NSUInteger other = 0; other < PCSDKLogRouteCount; other++)
            if (original == PCSDKLogRouteHooks[other].replacement) { ours = YES; break; }
        if (original == NULL || ours) continue;
        methods[index] = method; originals[index] = original; targets[index] = target;
    }
    for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++) {
        if (originals[index] == NULL) continue;
        PCSDKLogRouteHooks[index].original = originals[index];
        PCSDKLogRouteHooks[index].target = targets[index];
    }
    for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++) {
        if (originals[index] == NULL) continue;
        PCSDKLogRouteHook *hook = &PCSDKLogRouteHooks[index];
        SEL selector = sel_registerName(hook->selectorName);
        class_replaceMethod(hook->target, selector, hook->replacement, method_getTypeEncoding(methods[index]));
        hook->installed = class_getMethodImplementation(hook->target, selector) == hook->replacement;
    }
    NSUInteger installed = 0;
    for (NSUInteger index = 0; index < PCSDKLogRouteCount; index++) if (PCSDKLogRouteHooks[index].installed) installed++;
    static NSUInteger lastInstalled = NSNotFound;
    if (lastInstalled != installed) {
        lastInstalled = installed;
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK log route observers installed=%{public}lu", (unsigned long)installed);
    }
}

static BOOL PCSDKLogSignatureMatches(Method method, const char *argument) {
    if (method == NULL || method_getNumberOfArguments(method) != 3) return NO;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "v") != 0) return NO;
    const char *expected[] = { "@", ":", argument };
    for (unsigned int index = 0; index < 3; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        if (strcmp(type, expected[index]) != 0) return NO;
    }
    return YES;
}

static void PCSDKLogSetDelegate(id cloudClass, SEL selector, id delegate) {
    atomic_store_explicit(&PCSDKLogAppDelegateObserved, true, memory_order_release);
    if (delegate != PCSDKLogProxy) PCSDKLogProxy.downstream = delegate;
    ((void (*)(id, SEL, id))PCSDKLogOriginalSetDelegate)(cloudClass, selector, PCSDKLogProxy);
}

static void PCSDKLogInstall(void) {
    if (!PCSDKLogScope()) return;
    PCSDKLogInstallRouteObservers();
    if (atomic_load_explicit(&PCSDKLogInstalled, memory_order_acquire)) return;
    Class cloud = NSClassFromString(@"IRTCCloud");
    SEL setter = NSSelectorFromString(@"setLogDelegate:");
    Method method = class_getClassMethod(cloud, setter);
    Method console = class_getClassMethod(cloud, NSSelectorFromString(@"setConsoleEnabled:"));
    Method level = class_getClassMethod(cloud, NSSelectorFromString(@"setLogLevel:"));
    if (!PCSDKLogSignatureMatches(method, "@") || !PCSDKLogSignatureMatches(console, "B") ||
        !PCSDKLogSignatureMatches(level, "q")) return;
    bool expected = false;
    if (!atomic_compare_exchange_strong_explicit(&PCSDKLogInstalled, &expected, true,
                                                memory_order_acq_rel, memory_order_acquire)) return;
    PCSDKLogProxy = [PCSDKLogDelegateProxy new];
    PCSDKLogOriginalSetDelegate = method_getImplementation(method);
    Class metaclass = object_getClass(cloud);
    if (!class_addMethod(metaclass, setter, (IMP)PCSDKLogSetDelegate, method_getTypeEncoding(method))) {
        method_setImplementation(method, (IMP)PCSDKLogSetDelegate);
    }
    // Prevent SDK raw console output while enabling transient classification.
    ((void (*)(id, SEL, BOOL))method_getImplementation(console))(cloud, NSSelectorFromString(@"setConsoleEnabled:"), NO);
    ((void (*)(id, SEL, NSInteger))method_getImplementation(level))(cloud, NSSelectorFromString(@"setLogLevel:"), 0);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!atomic_load_explicit(&PCSDKLogAppDelegateObserved, memory_order_acquire)) {
            ((void (*)(id, SEL, id))PCSDKLogOriginalSetDelegate)(cloud, setter, PCSDKLogProxy);
        }
    });
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK log classification installed; raw console disabled");
}

@interface PCSDKLogDiagnosticsBootstrap : NSObject @end
@implementation PCSDKLogDiagnosticsBootstrap
+ (void)load {
#if !defined(PC_SDK_LOG_DIAGNOSTICS_TEST)
    @autoreleasepool {
        PCSDKLogInstall();
        // A statically linked SDK is available during +load; also cover a class
        // that finishes loading later, without replacing an observed delegate.
        dispatch_async(dispatch_get_main_queue(), ^{ PCSDKLogInstall(); });
    }
#endif
}
@end
