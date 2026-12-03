// SPDX-License-Identifier: GPL-3.0-or-later
// Passive observation of verified Clapper 14.6.1 capture callbacks. No payload,
// page name, identifier, URL, screenshot, or arbitrary field is logged.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdatomic.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <math.h>

typedef NS_ENUM(uint8_t, PCCaptureSignalEvent) {
    PCCaptureSignalSystemNotification = 1,
    PCCaptureSignalSystemScreenshot,
    PCCaptureSignalCapturedCallback,
    PCCaptureSignalScreenshotReporter,
    PCCaptureSignalRecordingReporter,
    PCCaptureSignalReport,
    PCCaptureSignalAutoSnapshot,
    PCCaptureSignalBaseReport
};
typedef NS_ENUM(uint8_t, PCCaptureSignalAction) {
    PCCaptureSignalActionOther,
    PCCaptureSignalActionScreenshot,
    PCCaptureSignalActionRecording,
    PCCaptureSignalActionCaptureLike
};
typedef struct {
    PCCaptureSignalAction action;
    BOOL interceptedPresent, screenRecordingStatePresent, screenshotWayPresent, typePresent;
    BOOL typeIsString;
    int32_t intercepted, screenRecordingState, screenshotWay, type;
    uint8_t scalarMask, conflictMask, actionMask, nodes, maxDepth;
    int32_t captureValues[7];
} PCCaptureSignalSummary;
typedef struct {
    const char *className, *selectorName, *encoding;
    BOOL classMethod;
    unsigned int argumentCount;
    PCCaptureSignalEvent event;
    IMP replacement, original;
    Class target;
    BOOL installed;
} PCCaptureSignalHook;

static void PCCaptureSignalNotification(id, SEL);
static void PCCaptureSignalScreenshot(id, SEL);
static void PCCaptureSignalCaptured(id, SEL);
static void PCCaptureSignalAutoSnapshotCallback(id, SEL);
static void PCCaptureSignalScreenshotReport(id, SEL, id, id);
static void PCCaptureSignalRecordingReport(id, SEL, id, id);
static void PCCaptureSignalReportData(id, SEL, id);
static void PCCaptureSignalBaseReportData(id, SEL, id, id);
static PCCaptureSignalHook PCCaptureSignalHooks[] = {
    { .className = "AppDelegate", .selectorName = "appTakeScreenshotNotification", .encoding = "v16@0:8",
      .argumentCount = 2, .event = PCCaptureSignalSystemNotification, .replacement = (IMP)PCCaptureSignalNotification },
    { .className = "_TtC7Clapper24TRLiveRoomViewController", .selectorName = "systemScreenshotReport", .encoding = "v16@0:8",
      .argumentCount = 2, .event = PCCaptureSignalSystemScreenshot, .replacement = (IMP)PCCaptureSignalScreenshot },
    { .className = "_TtC7Clapper24TRLiveRoomViewController", .selectorName = "appCaptured", .encoding = "v16@0:8",
      .argumentCount = 2, .event = PCCaptureSignalCapturedCallback, .replacement = (IMP)PCCaptureSignalCaptured },
    { .className = "TRReportManager", .selectorName = "reportAppScreenshot:pageName:", .encoding = "v32@0:8@16@24",
      .classMethod = YES, .argumentCount = 4, .event = PCCaptureSignalScreenshotReporter,
      .replacement = (IMP)PCCaptureSignalScreenshotReport },
    { .className = "TRReportManager", .selectorName = "reportAppTakeScreenshot:pageName:", .encoding = "v32@0:8@16@24",
      .classMethod = YES, .argumentCount = 4, .event = PCCaptureSignalRecordingReporter,
      .replacement = (IMP)PCCaptureSignalRecordingReport },
    { .className = "TRReportManager", .selectorName = "reportData:", .encoding = "v24@0:8@16",
      .classMethod = YES, .argumentCount = 3, .event = PCCaptureSignalReport, .replacement = (IMP)PCCaptureSignalReportData },
    { .className = "_TtC7Clapper24TRLiveRoomViewController", .selectorName = "snapshotVideoPhoto", .encoding = "v16@0:8",
      .argumentCount = 2, .event = PCCaptureSignalAutoSnapshot, .replacement = (IMP)PCCaptureSignalAutoSnapshotCallback },
    { .className = "_TtC13mars_ios_base12TRBaseReport", .selectorName = "reportDataWithDic:complete:", .encoding = "v32@0:8@16@?24",
      .classMethod = YES, .argumentCount = 4, .event = PCCaptureSignalBaseReport, .replacement = (IMP)PCCaptureSignalBaseReportData }
};
static atomic_uint_fast64_t PCCaptureSignalSequence;

#if defined(PC_CAPTURE_SIGNALS_TEST)
static void (*PCCaptureSignalTestObserver)(PCCaptureSignalEvent, uint64_t, PCCaptureSignalSummary);
#endif

static BOOL PCCaptureSignalScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

// Inspect runtime ancestry without invoking methods on an opaque argument.
static BOOL PCCaptureSignalKind(id object, Class base) {
    Class cls = object_getClass(object);
    for (NSUInteger depth = 0; cls != Nil && depth < 32; depth++, cls = class_getSuperclass(cls)) {
        if (cls == base) return YES;
    }
    return NO;
}

static BOOL PCCaptureSignalInteger(id value, int32_t maximum, int32_t *result) {
    if (!PCCaptureSignalKind(value, NSNumber.class)) return NO;
    double number = [(NSNumber *)value doubleValue];
    if (!isfinite(number) || number < 0 || number > maximum || trunc(number) != number) return NO;
    *result = (int32_t)number;
    return YES;
}

static PCCaptureSignalSummary PCCaptureSignalSummarize(id payload) {
    PCCaptureSignalSummary summary = {0};
    if (!PCCaptureSignalKind(payload, NSDictionary.class)) return summary;
    @try {
        NSDictionary *dictionary = payload;
        id action = [dictionary objectForKey:@"action"];
        if (!PCCaptureSignalKind(action, NSString.class)) return summary;
        NSUInteger length = [(NSString *)action length];
        if (length == 10 && [(NSString *)action isEqualToString:@"screenshot"]) {
            summary.action = PCCaptureSignalActionScreenshot;
        } else if (length == 9 && [(NSString *)action isEqualToString:@"recording"]) {
            summary.action = PCCaptureSignalActionRecording;
        } else {
            return summary;
        }
        summary.interceptedPresent = PCCaptureSignalInteger([dictionary objectForKey:@"intercepted"], 1, &summary.intercepted);
        summary.screenRecordingStatePresent = PCCaptureSignalInteger([dictionary objectForKey:@"screen_recording_state"], 2, &summary.screenRecordingState);
        summary.screenshotWayPresent = PCCaptureSignalInteger([dictionary objectForKey:@"screenshot_way"], 1, &summary.screenshotWay);
        id type = [dictionary objectForKey:@"type"];
        summary.typePresent = PCCaptureSignalInteger(type, 2, &summary.type);
        // reportApp* supplies a page name as type. Classify its class only;
        // never send length, equality, description, or other messages to it.
        summary.typeIsString = PCCaptureSignalKind(type, NSString.class);
    } @catch (__unused NSException *exception) {
        return (PCCaptureSignalSummary){0};
    }
    return summary;
}

static PCCaptureSignalAction PCCaptureSignalClassifyBaseAction(id action) {
    if (!PCCaptureSignalKind(action, NSString.class)) return PCCaptureSignalActionOther;
    NSUInteger length = [(NSString *)action length];
    if (length == 10 && [(NSString *)action isEqualToString:@"screenshot"]) return PCCaptureSignalActionScreenshot;
    if (length == 9 && [(NSString *)action isEqualToString:@"recording"]) return PCCaptureSignalActionRecording;
    if (length == 0 || length > 128) return PCCaptureSignalActionOther;
    for (NSString *token in @[@"capture", @"screenshot", @"screen_record"]) {
        if ([(NSString *)action rangeOfString:token options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return PCCaptureSignalActionCaptureLike;
        }
    }
    return PCCaptureSignalActionOther;
}

// This separate parser never reads type/pageName. It follows only data/params
// edges, with root depth zero, at most two edges and seven distinct dictionaries.
// Conflicting bounded scalars keep the maximum and set an explicit conflict bit.
static void PCCaptureSignalCollectBase(id payload, uint8_t depth, __unsafe_unretained id visited[7], PCCaptureSignalSummary *summary) {
    if (depth > 2 || summary->nodes >= 7 || !PCCaptureSignalKind(payload, NSDictionary.class)) return;
    for (NSUInteger index = 0; index < summary->nodes; index++) if (visited[index] == payload) return;
    visited[summary->nodes++] = payload;
    if (depth > summary->maxDepth) summary->maxDepth = depth;
    NSDictionary *dictionary = payload;
    PCCaptureSignalAction action = PCCaptureSignalClassifyBaseAction([dictionary objectForKey:@"action"]);
    if (action != PCCaptureSignalActionOther) {
        summary->actionMask |= (uint8_t)(1u << (action - 1));
        if (summary->action == PCCaptureSignalActionOther) summary->action = action;
    }
    NSArray<NSString *> *keys = @[@"intercepted", @"screen_recording_state", @"screenshot_way",
        @"is_captured", @"is_recording", @"is_screen_recording", @"captured"];
    for (NSUInteger index = 0; index < 7; index++) {
        int32_t value = 0;
        if (!PCCaptureSignalInteger([dictionary objectForKey:keys[index]], index == 1 ? 2 : 1, &value)) continue;
        uint8_t bit = (uint8_t)(1u << index);
        if ((summary->scalarMask & bit) != 0 && summary->captureValues[index] != value) summary->conflictMask |= bit;
        if ((summary->scalarMask & bit) == 0 || value > summary->captureValues[index]) summary->captureValues[index] = value;
        summary->scalarMask |= bit;
    }
    if (depth == 2) return;
    PCCaptureSignalCollectBase([dictionary objectForKey:@"data"], depth + 1, visited, summary);
    PCCaptureSignalCollectBase([dictionary objectForKey:@"params"], depth + 1, visited, summary);
}

static PCCaptureSignalSummary PCCaptureSignalSummarizeBase(id payload) {
    PCCaptureSignalSummary summary = {0};
    __unsafe_unretained id visited[7] = {nil};
    @try {
        PCCaptureSignalCollectBase(payload, 0, visited, &summary);
        summary.interceptedPresent = (summary.scalarMask & 1u) != 0;
        summary.screenRecordingStatePresent = (summary.scalarMask & 2u) != 0;
        summary.screenshotWayPresent = (summary.scalarMask & 4u) != 0;
        summary.intercepted = summary.captureValues[0];
        summary.screenRecordingState = summary.captureValues[1];
        summary.screenshotWay = summary.captureValues[2];
    } @catch (__unused NSException *exception) {
        return (PCCaptureSignalSummary){0};
    }
    return summary;
}

static void PCCaptureSignalEmit(PCCaptureSignalEvent event, PCCaptureSignalSummary summary) {
    uint64_t sequence = atomic_fetch_add_explicit(&PCCaptureSignalSequence, 1, memory_order_relaxed) + 1;
#if defined(PC_CAPTURE_SIGNALS_TEST)
    if (PCCaptureSignalTestObserver != NULL) PCCaptureSignalTestObserver(event, sequence, summary);
#endif
    if (event == PCCaptureSignalBaseReport) {
        os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API diagnostic event=%{public}u sequence=%{public}llu action=%{public}u actionMask=%{public}u scalarMask=%{public}u conflictMask=%{public}u intercepted=%{public}d screenRecordingState=%{public}d screenshotWay=%{public}d isCaptured=%{public}d isRecording=%{public}d isScreenRecording=%{public}d captured=%{public}d nodes=%{public}u maxDepth=%{public}u",
            (unsigned int)event, (unsigned long long)sequence, (unsigned int)summary.action, (unsigned int)summary.actionMask,
            (unsigned int)summary.scalarMask, (unsigned int)summary.conflictMask,
            summary.captureValues[0], summary.captureValues[1], summary.captureValues[2], summary.captureValues[3],
            summary.captureValues[4], summary.captureValues[5], summary.captureValues[6], (unsigned int)summary.nodes, (unsigned int)summary.maxDepth);
        return;
    }
    os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API diagnostic event=%{public}u sequence=%{public}llu action=%{public}u interceptedPresent=%{public}d intercepted=%{public}d screenRecordingStatePresent=%{public}d screenRecordingState=%{public}d screenshotWayPresent=%{public}d screenshotWay=%{public}d typePresent=%{public}d type=%{public}d typeIsString=%{public}d",
        (unsigned int)event, (unsigned long long)sequence, (unsigned int)summary.action,
        summary.interceptedPresent, summary.intercepted, summary.screenRecordingStatePresent, summary.screenRecordingState,
        summary.screenshotWayPresent, summary.screenshotWay, summary.typePresent, summary.type, summary.typeIsString);
}

static void PCCaptureSignalNoArguments(NSUInteger index, id receiver, SEL selector) {
    PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
    if (object_getClass(receiver) == hook->target) PCCaptureSignalEmit(hook->event, (PCCaptureSignalSummary){0});
    ((void (*)(id, SEL))hook->original)(receiver, selector);
}
static void PCCaptureSignalNotification(id receiver, SEL selector) { PCCaptureSignalNoArguments(0, receiver, selector); }
static void PCCaptureSignalScreenshot(id receiver, SEL selector) { PCCaptureSignalNoArguments(1, receiver, selector); }
static void PCCaptureSignalCaptured(id receiver, SEL selector) { PCCaptureSignalNoArguments(2, receiver, selector); }
static void PCCaptureSignalAutoSnapshotCallback(id receiver, SEL selector) { PCCaptureSignalNoArguments(6, receiver, selector); }

static void PCCaptureSignalTwoArguments(NSUInteger index, id receiver, SEL selector, id payload, id pageName) {
    PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
    // These arguments are forwarded without inspecting even their classes.
    if (object_getClass(receiver) == hook->target) PCCaptureSignalEmit(hook->event, (PCCaptureSignalSummary){0});
    ((void (*)(id, SEL, id, id))hook->original)(receiver, selector, payload, pageName);
}
static void PCCaptureSignalScreenshotReport(id receiver, SEL selector, id payload, id pageName) {
    PCCaptureSignalTwoArguments(3, receiver, selector, payload, pageName);
}
static void PCCaptureSignalRecordingReport(id receiver, SEL selector, id payload, id pageName) {
    PCCaptureSignalTwoArguments(4, receiver, selector, payload, pageName);
}
static void PCCaptureSignalReportData(id receiver, SEL selector, id payload) {
    PCCaptureSignalHook *hook = &PCCaptureSignalHooks[5];
    if (object_getClass(receiver) == hook->target) {
        PCCaptureSignalSummary summary = PCCaptureSignalSummarize(payload);
        if (summary.action != PCCaptureSignalActionOther) PCCaptureSignalEmit(hook->event, summary);
    }
    ((void (*)(id, SEL, id))hook->original)(receiver, selector, payload);
}

static void PCCaptureSignalBaseReportData(id receiver, SEL selector, id payload, id completion) {
    PCCaptureSignalHook *hook = &PCCaptureSignalHooks[7];
    if (object_getClass(receiver) == hook->target) {
        PCCaptureSignalSummary summary = PCCaptureSignalSummarizeBase(payload);
        if (summary.action != PCCaptureSignalActionOther || summary.scalarMask != 0) PCCaptureSignalEmit(hook->event, summary);
    }
    // The completion block is opaque: never inspect, copy, replace, or invoke it.
    ((void (*)(id, SEL, id, id))hook->original)(receiver, selector, payload, completion);
}

static Method PCCaptureSignalOwnMethod(Class target, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);
    Method result = NULL;
    for (unsigned int index = 0; index < count; index++) {
        if (sel_isEqual(method_getName(methods[index]), selector)) { result = methods[index]; break; }
    }
    free(methods);
    return result;
}
static BOOL PCCaptureSignalSignature(Method method, const PCCaptureSignalHook *hook) {
    if (method == NULL || method_getNumberOfArguments(method) != hook->argumentCount) return NO;
    const char *encoding = method_getTypeEncoding(method);
    return encoding != NULL && strcmp(encoding, hook->encoding) == 0;
}

static Class PCCaptureSignalResolveClass(const PCCaptureSignalHook *hook) {
    NSString *canonicalName = nil;
    if (strcmp(hook->className, "_TtC7Clapper24TRLiveRoomViewController") == 0) {
        canonicalName = @"Clapper.TRLiveRoomViewController";
    } else if (strcmp(hook->className, "_TtC13mars_ios_base12TRBaseReport") == 0) {
        canonicalName = @"mars_ios_base.TRBaseReport";
    }
    Class cls = objc_getClass(hook->className);
    if (canonicalName == nil) {
        return cls != Nil && strcmp(class_getName(cls), hook->className) == 0 ? cls : Nil;
    }
    // Swift can expose this same class under its canonical runtime name.
    // Resolve both exact aliases and reject an ambiguous pair of identities.
    Class canonical = NSClassFromString(canonicalName);
    if (cls != Nil && canonical != Nil && cls != canonical) return Nil;
    if (cls == Nil) cls = canonical;
    if (cls == Nil) return Nil;
    const char *name = class_getName(cls);
    return strcmp(name, hook->className) == 0 || strcmp(name, canonicalName.UTF8String) == 0 ? cls : Nil;
}

static void PCCaptureSignalInstall(void) {
    if (!NSThread.isMainThread || !PCCaptureSignalScope()) return;
    enum { count = sizeof(PCCaptureSignalHooks) / sizeof(PCCaptureSignalHooks[0]) };
    Method methods[count] = {0};
    for (NSUInteger index = 0; index < count; index++) {
        PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
        // A later outer wrapper may save our IMP. Never recapture that chain.
        if (hook->installed) continue;
        Class cls = PCCaptureSignalResolveClass(hook);
        if (cls == Nil) continue;
        Class target = hook->classMethod ? object_getClass(cls) : cls;
        Method method = PCCaptureSignalOwnMethod(target, sel_registerName(hook->selectorName));
        if (!PCCaptureSignalSignature(method, hook)) continue;
        IMP original = method_getImplementation(method);
        if (original == NULL || original == hook->replacement) continue;
        hook->target = target;
        hook->original = original;
        methods[index] = method;
    }
    for (NSUInteger index = 0; index < count; index++) {
        if (methods[index] == NULL) continue;
        PCCaptureSignalHook *hook = &PCCaptureSignalHooks[index];
        class_replaceMethod(hook->target, sel_registerName(hook->selectorName), hook->replacement, method_getTypeEncoding(methods[index]));
        hook->installed = YES;
    }
    NSUInteger installed = 0;
    for (NSUInteger index = 0; index < count; index++) installed += PCCaptureSignalHooks[index].installed ? 1u : 0u;
    static NSUInteger previous = NSNotFound;
    if (previous != installed) {
        previous = installed;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API diagnostics installed=%{public}lu", (unsigned long)installed);
    }
}

@interface PCCaptureSignalsBootstrap : NSObject @end
@implementation PCCaptureSignalsBootstrap
+ (void)load {
#if !defined(PC_CAPTURE_SIGNALS_TEST)
    @autoreleasepool {
        if (!PCCaptureSignalScope()) return;
        PCCaptureSignalInstall();
        dispatch_async(dispatch_get_main_queue(), ^{ PCCaptureSignalInstall(); });
    }
#endif
}
@end
