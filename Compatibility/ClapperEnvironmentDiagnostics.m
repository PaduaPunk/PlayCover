// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in observation of the application's environment report. Never inspect
// reason_msg, arbitrary dictionary fields, paths, headers, or native objects.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdatomic.h>
#import <stdint.h>
#import <string.h>
#import <math.h>

typedef NS_ENUM(uint8_t, PCEnvironmentReason) {
    PCEnvironmentReasonOther,
    PCEnvironmentReasonJailbreak,
    PCEnvironmentReasonDebugger
};

typedef struct {
    BOOL relevant, envPresent, detectedPresent;
    int32_t env;
    BOOL detected;
    PCEnvironmentReason reason;
} PCEnvironmentSummary;

typedef struct {
    const char *className, *selectorName, *encoding;
    BOOL classMethod;
    IMP replacement, original;
    Class target;
    BOOL installed;
} PCEnvironmentHook;

static void PCEnvironmentCheck(id, SEL);
static void PCEnvironmentReport(id, SEL, id);
static PCEnvironmentHook PCEnvironmentHooks[] = {
    { .className = "AppDelegate", .selectorName = "checkEnvironment", .encoding = "v16@0:8",
      .replacement = (IMP)PCEnvironmentCheck },
    { .className = "TRReportManager", .selectorName = "reportData:", .encoding = "v24@0:8@16",
      .classMethod = YES, .replacement = (IMP)PCEnvironmentReport }
};
static atomic_uint_fast64_t PCEnvironmentSequence;

#if defined(PC_ENVIRONMENT_DIAGNOSTICS_TEST)
static void (*PCEnvironmentTestObserver)(const char *, uint64_t, PCEnvironmentSummary);
#endif

static BOOL PCEnvironmentScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverEnvironmentDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

// Check runtime ancestry without messaging an opaque forwarded argument.
static BOOL PCEnvironmentKind(id object, Class base) {
    Class cls = object_getClass(object);
    for (NSUInteger depth = 0; cls != Nil && depth < 32; depth++, cls = class_getSuperclass(cls)) {
        if (cls == base) return YES;
    }
    return NO;
}

static BOOL PCEnvironmentInteger(id value, int32_t minimum, int32_t maximum, int32_t *result) {
    if (!PCEnvironmentKind(value, NSNumber.class)) return NO;
    double number = [(NSNumber *)value doubleValue];
    if (!isfinite(number) || number < minimum || number > maximum || trunc(number) != number) return NO;
    *result = (int32_t)number;
    return YES;
}

static PCEnvironmentReason PCEnvironmentClassifyReason(id code) {
    if (!PCEnvironmentKind(code, NSString.class) || [(NSString *)code length] > 64) return PCEnvironmentReasonOther;
    if ([(NSString *)code isEqualToString:@"debugger_attached"]) return PCEnvironmentReasonDebugger;
    for (NSString *known in @[@"jailbreak_detected", @"jb_loaded_image", @"jb_dyld_insert",
            @"jb_file_exists", @"jb_cydia_scheme", @"jb_write_system_dir"]) {
        if ([(NSString *)code isEqualToString:known]) return PCEnvironmentReasonJailbreak;
    }
    return PCEnvironmentReasonOther;
}

static PCEnvironmentSummary PCEnvironmentSummarize(id payload) {
    PCEnvironmentSummary summary = {0};
    if (!PCEnvironmentKind(payload, NSDictionary.class)) return summary;
    @try {
        NSDictionary *dictionary = payload;
        id action = [dictionary objectForKey:@"action"];
        if (!PCEnvironmentKind(action, NSString.class) || [(NSString *)action length] != 11 ||
            ![(NSString *)action isEqualToString:@"environment"]) return summary;
        summary.relevant = YES;
        summary.envPresent = PCEnvironmentInteger([dictionary objectForKey:@"env"], -1, 99999, &summary.env);
        int32_t detected = 0;
        summary.detectedPresent = PCEnvironmentInteger([dictionary objectForKey:@"detected"], 0, 1, &detected);
        summary.detected = detected != 0;
        summary.reason = PCEnvironmentClassifyReason([dictionary objectForKey:@"reason_code"]);
    } @catch (__unused NSException *exception) {
        // A diagnostic must not introduce an exception after native forwarding.
        return (PCEnvironmentSummary){0};
    }
    return summary;
}

static void PCEnvironmentEmit(const char *event, uint64_t sequence, PCEnvironmentSummary summary) {
#if defined(PC_ENVIRONMENT_DIAGNOSTICS_TEST)
    if (PCEnvironmentTestObserver != NULL) PCEnvironmentTestObserver(event, sequence, summary);
#endif
    const char *reason = summary.reason == PCEnvironmentReasonJailbreak ? "jailbreak" :
        (summary.reason == PCEnvironmentReasonDebugger ? "debugger" : "other");
    os_log(OS_LOG_DEFAULT, "[PlayCover] Environment diagnostic event=%{public}s sequence=%{public}llu envPresent=%{public}d env=%{public}d detectedPresent=%{public}d detected=%{public}d reason=%{public}s",
        event, (unsigned long long)sequence, summary.envPresent, summary.env,
        summary.detectedPresent, summary.detected, reason);
}

static void PCEnvironmentCheck(id receiver, SEL selector) {
    PCEnvironmentHook *hook = &PCEnvironmentHooks[0];
    BOOL observe = object_getClass(receiver) == hook->target;
    uint64_t sequence = observe ? atomic_fetch_add_explicit(&PCEnvironmentSequence, 1, memory_order_relaxed) + 1 : 0;
    if (observe) PCEnvironmentEmit("check_enter", sequence, (PCEnvironmentSummary){0});
    ((void (*)(id, SEL))hook->original)(receiver, selector);
    if (observe) PCEnvironmentEmit("check_return", sequence, (PCEnvironmentSummary){0});
}

static void PCEnvironmentReport(id receiver, SEL selector, id payload) {
    PCEnvironmentHook *hook = &PCEnvironmentHooks[1];
    ((void (*)(id, SEL, id))hook->original)(receiver, selector, payload);
    if (object_getClass(receiver) != hook->target) return;
    PCEnvironmentSummary summary = PCEnvironmentSummarize(payload);
    if (!summary.relevant) return;
    uint64_t sequence = atomic_fetch_add_explicit(&PCEnvironmentSequence, 1, memory_order_relaxed) + 1;
    PCEnvironmentEmit("report", sequence, summary);
}

static Method PCEnvironmentOwnMethod(Class target, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);
    Method result = NULL;
    for (unsigned int index = 0; index < count; index++) {
        if (sel_isEqual(method_getName(methods[index]), selector)) { result = methods[index]; break; }
    }
    free(methods);
    return result;
}

static BOOL PCEnvironmentSignature(Method method, const PCEnvironmentHook *hook) {
    if (method == NULL || method_getNumberOfArguments(method) != (hook->classMethod ? 3u : 2u)) return NO;
    const char *encoding = method_getTypeEncoding(method);
    return encoding != NULL && strcmp(encoding, hook->encoding) == 0;
}

static void PCEnvironmentInstall(void) {
    if (!NSThread.isMainThread || !PCEnvironmentScope()) return;
    Method methods[2] = {0};
    // Publish both saved originals before either replacement is callable.
    for (NSUInteger index = 0; index < 2; index++) {
        PCEnvironmentHook *hook = &PCEnvironmentHooks[index];
        if (hook->installed) continue;
        Class cls = objc_getClass(hook->className);
        Class target = hook->classMethod ? object_getClass(cls) : cls;
        if (cls == Nil || strcmp(class_getName(cls), hook->className) != 0) continue;
        Method method = PCEnvironmentOwnMethod(target, sel_registerName(hook->selectorName));
        if (!PCEnvironmentSignature(method, hook)) continue;
        IMP original = method_getImplementation(method);
        if (original == NULL || original == hook->replacement) continue;
        hook->target = target;
        hook->original = original;
        methods[index] = method;
    }
    for (NSUInteger index = 0; index < 2; index++) {
        if (methods[index] == NULL) continue;
        PCEnvironmentHook *hook = &PCEnvironmentHooks[index];
        SEL selector = sel_registerName(hook->selectorName);
        class_replaceMethod(hook->target, selector, hook->replacement, method_getTypeEncoding(methods[index]));
        hook->installed = class_getMethodImplementation(hook->target, selector) == hook->replacement;
    }
    NSUInteger installed = (PCEnvironmentHooks[0].installed ? 1u : 0u) + (PCEnvironmentHooks[1].installed ? 1u : 0u);
    static NSUInteger previous = NSNotFound;
    if (previous != installed) {
        previous = installed;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Environment diagnostics installed=%{public}lu", (unsigned long)installed);
    }
}

@interface PCEnvironmentDiagnosticsBootstrap : NSObject @end
@implementation PCEnvironmentDiagnosticsBootstrap
+ (void)load {
#if !defined(PC_ENVIRONMENT_DIAGNOSTICS_TEST)
    @autoreleasepool {
        if (!PCEnvironmentScope()) return;
        PCEnvironmentInstall();
        dispatch_async(dispatch_get_main_queue(), ^{ PCEnvironmentInstall(); });
    }
#endif
}
@end
