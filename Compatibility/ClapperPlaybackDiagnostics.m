// SPDX-License-Identifier: GPL-3.0-or-later
// Read-only SDK status callbacks. Never inspect object arguments, media,
// dictionaries, error text, engines, user IDs, credentials, or network data.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <os/lock.h>
#import <stdint.h>
#import <string.h>
#import <math.h>

typedef NS_ENUM(NSUInteger, PCPlaybackDiagnosticEvent) {
    PCPlaybackTRTCError,
    PCPlaybackTRTCWarning,
    PCPlaybackTRTCEnterRoom,
    PCPlaybackTRTCFirstVideoFrame,
    PCPlaybackAgoraError,
    PCPlaybackAgoraConnection,
    PCPlaybackAgoraRemoteVideoState,
    PCPlaybackEventCount
};

static void PCPlaybackTRTCErrorCallback(id, SEL, int, id, id);
static void PCPlaybackTRTCWarningCallback(id, SEL, int, id, id);
static void PCPlaybackTRTCEnterCallback(id, SEL, NSInteger);
static void PCPlaybackTRTCFrameCallback(id, SEL, id, NSInteger, int, int);
static void PCPlaybackAgoraErrorCallback(id, SEL, id, NSInteger);
static void PCPlaybackAgoraConnectionCallback(id, SEL, id, NSInteger, NSInteger);
static void PCPlaybackAgoraVideoCallback(id, SEL, id, NSUInteger, NSUInteger, NSUInteger, NSInteger);

typedef struct {
    const char *swiftName, *mangledName, *selectorName, *eventName;
    unsigned int argumentCount;
    const char *arguments[5];
    IMP wrapper, original;
    Class target;
    BOOL emitted;
    int64_t lastValues[3];
    NSTimeInterval lastEmission, windowStart;
    NSUInteger windowCount, suppressed;
} PCPlaybackDiagnosticHook;

// Logged field order:
// TRTC_ERROR/WARNING and AGORA_ERROR: code, 0, 0.
// TRTC_ENTER_ROOM: native result, 0, 0 (negative is an SDK error).
// TRTC_FIRST_VIDEO_FRAME: stream type, width, height; the event itself confirms
// receipt of a frame, without retaining or identifying its participant.
// AGORA_CONNECTION and AGORA_REMOTE_VIDEO_STATE: state, reason, 0.
static PCPlaybackDiagnosticHook PCPlaybackHooks[PCPlaybackEventCount] = {
    { .swiftName = "Clapper.TRTCRtcManager", .mangledName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onError:errMsg:extInfo:", .eventName = "TRTC_ERROR", .argumentCount = 3,
      .arguments = {"i", "@", "@"}, .wrapper = (IMP)PCPlaybackTRTCErrorCallback },
    { .swiftName = "Clapper.TRTCRtcManager", .mangledName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onWarning:warningMsg:extInfo:", .eventName = "TRTC_WARNING", .argumentCount = 3,
      .arguments = {"i", "@", "@"}, .wrapper = (IMP)PCPlaybackTRTCWarningCallback },
    { .swiftName = "Clapper.TRTCRtcManager", .mangledName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onEnterRoom:", .eventName = "TRTC_ENTER_ROOM", .argumentCount = 1,
      .arguments = {"q"}, .wrapper = (IMP)PCPlaybackTRTCEnterCallback },
    { .swiftName = "Clapper.TRTCRtcManager", .mangledName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onFirstVideoFrame:streamType:width:height:", .eventName = "TRTC_FIRST_VIDEO_FRAME", .argumentCount = 4,
      .arguments = {"@", "q", "i", "i"}, .wrapper = (IMP)PCPlaybackTRTCFrameCallback },
    { .swiftName = "Clapper.TRAgoraRtcManager", .mangledName = "_TtC7Clapper17TRAgoraRtcManager",
      .selectorName = "rtcEngine:didOccurError:", .eventName = "AGORA_ERROR", .argumentCount = 2,
      .arguments = {"@", "q"}, .wrapper = (IMP)PCPlaybackAgoraErrorCallback },
    { .swiftName = "Clapper.TRAgoraRtcManager", .mangledName = "_TtC7Clapper17TRAgoraRtcManager",
      .selectorName = "rtcEngine:connectionChangedToState:reason:", .eventName = "AGORA_CONNECTION", .argumentCount = 3,
      .arguments = {"@", "q", "q"}, .wrapper = (IMP)PCPlaybackAgoraConnectionCallback },
    { .swiftName = "Clapper.TRAgoraRtcManager", .mangledName = "_TtC7Clapper17TRAgoraRtcManager",
      .selectorName = "rtcEngine:remoteVideoStateChangedOfUid:state:reason:elapsed:", .eventName = "AGORA_REMOTE_VIDEO_STATE", .argumentCount = 5,
      .arguments = {"@", "Q", "Q", "Q", "q"}, .wrapper = (IMP)PCPlaybackAgoraVideoCallback }
};
static os_unfair_lock PCPlaybackDiagnosticLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray *PCPlaybackDiagnosticObservers;
static Class PCPlaybackBlurClass;
static NSHashTable<UIView *> *PCPlaybackBlurViews;
static void (*PCPlaybackBlurOriginalLayout)(id, SEL);
static void (*PCPlaybackBlurOriginalMove)(id, SEL);
static void (*PCPlaybackBlurOriginalHidden)(id, SEL, BOOL);
static NSInteger PCPlaybackBlurLastVisible = -1;

#ifdef PC_PLAYBACK_DIAGNOSTICS_TEST
static NSTimeInterval PCPlaybackFixtureTime;
static void PCPlaybackTestEmit(PCPlaybackDiagnosticEvent event, int64_t first, int64_t second, int64_t third, NSUInteger suppressed);
static void PCPlaybackTestEmitBlur(BOOL visible);
#endif

static BOOL PCPlaybackDiagnosticScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static BOOL PCPlaybackDiagnosticClass(Class kind, PCPlaybackDiagnosticHook *hook) {
    if (kind == Nil) return NO;
    const char *name = class_getName(kind);
    return strcmp(name, hook->swiftName) == 0 || strcmp(name, hook->mangledName) == 0;
}
static NSTimeInterval PCPlaybackDiagnosticTime(void) {
#ifdef PC_PLAYBACK_DIAGNOSTICS_TEST
    return PCPlaybackFixtureTime;
#else
    return NSProcessInfo.processInfo.systemUptime;
#endif
}
static BOOL PCPlaybackDiagnosticSignature(Method method, PCPlaybackDiagnosticHook *hook) {
    if (method == NULL || method_getNumberOfArguments(method) != hook->argumentCount + 2) return NO;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "v") != 0) return NO;
    for (unsigned int index = 0; index < hook->argumentCount + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : index == 1 ? ":" : hook->arguments[index - 2];
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}
static BOOL PCPlaybackBlurExactClass(Class kind) {
    const char *name = kind != Nil ? class_getName(kind) : "";
    return strcmp(name, "Clapper.TRLiveCanvasBlurView") == 0 || strcmp(name, "_TtC7Clapper20TRLiveCanvasBlurView") == 0;
}
static BOOL PCPlaybackBlurVisible(UIView *view) {
    UIWindow *window = view.window;
    if (window == nil || window.hidden || !isfinite(view.bounds.size.width) || !isfinite(view.bounds.size.height) ||
        view.bounds.size.width <= 0 || view.bounds.size.height <= 0) return NO;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || !isfinite(ancestor.alpha) || ancestor.alpha <= 0.01) return NO;
        if (ancestor.clipsToBounds && !CGRectIntersectsRect([view convertRect:view.bounds toView:ancestor], ancestor.bounds)) return NO;
    }
    return CGRectIntersectsRect([view convertRect:view.bounds toView:window], window.bounds);
}
static void PCPlaybackBlurObserve(UIView *view) {
    if (!PCPlaybackDiagnosticScope() || !NSThread.isMainThread || PCPlaybackBlurClass == Nil || object_getClass(view) != PCPlaybackBlurClass) return;
    [PCPlaybackBlurViews addObject:view];
    BOOL visible = NO;
    for (UIView *candidate in PCPlaybackBlurViews.allObjects) {
        if (PCPlaybackBlurVisible(candidate)) { visible = YES; break; }
    }
    if (PCPlaybackBlurLastVisible == (NSInteger)visible) return;
    PCPlaybackBlurLastVisible = visible;
#ifdef PC_PLAYBACK_DIAGNOSTICS_TEST
    PCPlaybackTestEmitBlur(visible);
#else
    os_log(OS_LOG_DEFAULT, "[PlayCover] Playback blur moderationVisible=%{public}d", visible ? 1 : 0);
#endif
}
static void PCPlaybackBlurLayout(id target, SEL selector) {
    PCPlaybackBlurOriginalLayout(target, selector);
    PCPlaybackBlurObserve(target);
}
static void PCPlaybackBlurMove(id target, SEL selector) {
    PCPlaybackBlurOriginalMove(target, selector);
    PCPlaybackBlurObserve(target);
}
static void PCPlaybackBlurHidden(id target, SEL selector, BOOL hidden) {
    PCPlaybackBlurOriginalHidden(target, selector, hidden);
    PCPlaybackBlurObserve(target);
}
static BOOL PCPlaybackDiagnosticInstallBlurClass(Class target) {
    if (!PCPlaybackDiagnosticScope() || !NSThread.isMainThread || !PCPlaybackBlurExactClass(target) ||
        ![target isSubclassOfClass:UIView.class]) return NO;
    if (PCPlaybackBlurClass != Nil) return PCPlaybackBlurClass == target;
    Method layout = class_getInstanceMethod(target, @selector(layoutSubviews));
    Method move = class_getInstanceMethod(target, @selector(didMoveToWindow));
    Method hidden = class_getInstanceMethod(target, @selector(setHidden:));
    PCPlaybackDiagnosticHook noArguments = {.argumentCount = 0};
    PCPlaybackDiagnosticHook boolArgument = {.argumentCount = 1, .arguments = {"B"}};
    if (!PCPlaybackDiagnosticSignature(layout, &noArguments) || !PCPlaybackDiagnosticSignature(move, &noArguments) ||
        !PCPlaybackDiagnosticSignature(hidden, &boolArgument)) return NO;
    PCPlaybackBlurOriginalLayout = (void *)method_getImplementation(layout);
    PCPlaybackBlurOriginalMove = (void *)method_getImplementation(move);
    PCPlaybackBlurOriginalHidden = (void *)method_getImplementation(hidden);
    PCPlaybackBlurClass = target;
    PCPlaybackBlurViews = [NSHashTable weakObjectsHashTable];
    // Inherited UIView methods become local overrides on this exact subclass.
    // The global UIView implementations and every original argument stay intact.
    class_replaceMethod(target, @selector(layoutSubviews), (IMP)PCPlaybackBlurLayout, method_getTypeEncoding(layout));
    class_replaceMethod(target, @selector(didMoveToWindow), (IMP)PCPlaybackBlurMove, method_getTypeEncoding(move));
    class_replaceMethod(target, @selector(setHidden:), (IMP)PCPlaybackBlurHidden, method_getTypeEncoding(hidden));
    return YES;
}
static void PCPlaybackDiagnosticObserve(id target, PCPlaybackDiagnosticEvent event, int64_t first, int64_t second, int64_t third) {
    PCPlaybackDiagnosticHook *hook = &PCPlaybackHooks[event];
    if (!PCPlaybackDiagnosticScope() || hook->target == Nil || object_getClass(target) != hook->target) return;
    NSTimeInterval now = PCPlaybackDiagnosticTime();
    NSUInteger suppressed = 0;
    os_unfair_lock_lock(&PCPlaybackDiagnosticLock);
    if (!hook->emitted || now < hook->windowStart || now - hook->windowStart >= 10) {
        hook->windowStart = now; hook->windowCount = 0;
    }
    BOOL same = hook->emitted && hook->lastValues[0] == first && hook->lastValues[1] == second && hook->lastValues[2] == third;
    // Changed numeric states are useful transitions. Permit a small burst of
    // them while deduplicating identical states for five seconds. Retain no
    // participant or engine identity when maintaining these per-hook limits.
    if ((same && now >= hook->lastEmission && now - hook->lastEmission < 5) || hook->windowCount >= 8) {
        if (hook->suppressed < UINT32_MAX) hook->suppressed++;
        os_unfair_lock_unlock(&PCPlaybackDiagnosticLock);
        return;
    }
    hook->emitted = YES;
    hook->lastValues[0] = first; hook->lastValues[1] = second; hook->lastValues[2] = third;
    hook->lastEmission = now; hook->windowCount++;
    suppressed = hook->suppressed; hook->suppressed = 0;
    os_unfair_lock_unlock(&PCPlaybackDiagnosticLock);
#ifdef PC_PLAYBACK_DIAGNOSTICS_TEST
    PCPlaybackTestEmit(event, first, second, third, suppressed);
#else
    os_log(OS_LOG_DEFAULT, "[PlayCover] Playback diagnostic event=%{public}s first=%{public}lld second=%{public}lld third=%{public}lld suppressed=%{public}lu",
        hook->eventName, (long long)first, (long long)second, (long long)third, (unsigned long)suppressed);
#endif
}

static void PCPlaybackTRTCErrorCallback(id target, SEL selector, int code, id message, id info) {
    IMP original = PCPlaybackHooks[PCPlaybackTRTCError].original;
    if (original != NULL) ((void (*)(id, SEL, int, id, id))original)(target, selector, code, message, info);
    PCPlaybackDiagnosticObserve(target, PCPlaybackTRTCError, code, 0, 0);
}
static void PCPlaybackTRTCWarningCallback(id target, SEL selector, int code, id message, id info) {
    IMP original = PCPlaybackHooks[PCPlaybackTRTCWarning].original;
    if (original != NULL) ((void (*)(id, SEL, int, id, id))original)(target, selector, code, message, info);
    PCPlaybackDiagnosticObserve(target, PCPlaybackTRTCWarning, code, 0, 0);
}
static void PCPlaybackTRTCEnterCallback(id target, SEL selector, NSInteger result) {
    IMP original = PCPlaybackHooks[PCPlaybackTRTCEnterRoom].original;
    if (original != NULL) ((void (*)(id, SEL, NSInteger))original)(target, selector, result);
    PCPlaybackDiagnosticObserve(target, PCPlaybackTRTCEnterRoom, result, 0, 0);
}
static void PCPlaybackTRTCFrameCallback(id target, SEL selector, id user, NSInteger stream, int width, int height) {
    IMP original = PCPlaybackHooks[PCPlaybackTRTCFirstVideoFrame].original;
    if (original != NULL) ((void (*)(id, SEL, id, NSInteger, int, int))original)(target, selector, user, stream, width, height);
    PCPlaybackDiagnosticObserve(target, PCPlaybackTRTCFirstVideoFrame, stream, width, height);
}
static void PCPlaybackAgoraErrorCallback(id target, SEL selector, id engine, NSInteger code) {
    IMP original = PCPlaybackHooks[PCPlaybackAgoraError].original;
    if (original != NULL) ((void (*)(id, SEL, id, NSInteger))original)(target, selector, engine, code);
    PCPlaybackDiagnosticObserve(target, PCPlaybackAgoraError, code, 0, 0);
}
static void PCPlaybackAgoraConnectionCallback(id target, SEL selector, id engine, NSInteger state, NSInteger reason) {
    IMP original = PCPlaybackHooks[PCPlaybackAgoraConnection].original;
    if (original != NULL) ((void (*)(id, SEL, id, NSInteger, NSInteger))original)(target, selector, engine, state, reason);
    PCPlaybackDiagnosticObserve(target, PCPlaybackAgoraConnection, state, reason, 0);
}
static void PCPlaybackAgoraVideoCallback(id target, SEL selector, id engine, NSUInteger user, NSUInteger state, NSUInteger reason, NSInteger elapsed) {
    IMP original = PCPlaybackHooks[PCPlaybackAgoraRemoteVideoState].original;
    if (original != NULL) ((void (*)(id, SEL, id, NSUInteger, NSUInteger, NSUInteger, NSInteger))original)(target, selector, engine, user, state, reason, elapsed);
    PCPlaybackDiagnosticObserve(target, PCPlaybackAgoraRemoteVideoState, (int64_t)state, (int64_t)reason, 0);
}

static NSUInteger PCPlaybackDiagnosticInstallClass(Class target) {
    if (!PCPlaybackDiagnosticScope() || !NSThread.isMainThread || target == Nil || ![target isSubclassOfClass:NSObject.class]) return 0;
    NSUInteger installed = 0;
    @synchronized(target) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(target, &count);
        for (NSUInteger index = 0; index < PCPlaybackEventCount; index++) {
            PCPlaybackDiagnosticHook *hook = &PCPlaybackHooks[index];
            if (!PCPlaybackDiagnosticClass(target, hook)) continue;
            // Do not capture a later outer wrapper as our own original. That
            // wrapper may already forward to us, so doing so would recurse.
            if (hook->original != NULL) {
                if (hook->target == target) installed++;
                continue;
            }
            SEL selector = sel_registerName(hook->selectorName);
            for (unsigned int methodIndex = 0; methodIndex < count; methodIndex++) {
                Method method = methods[methodIndex];
                if (!sel_isEqual(method_getName(method), selector) || !PCPlaybackDiagnosticSignature(method, hook)) continue;
                IMP original = method_getImplementation(method);
                if (original == NULL || original == hook->wrapper) break;
                hook->original = original; hook->target = target;
                method_setImplementation(method, hook->wrapper);
                installed++;
                break;
            }
        }
        free(methods);
    }
    return installed;
}
static void PCPlaybackDiagnosticInstall(void) {
    if (!PCPlaybackDiagnosticScope() || !NSThread.isMainThread) return;
    NSUInteger installed = 0;
    for (NSUInteger index = 0; index < PCPlaybackEventCount; index++) {
        PCPlaybackDiagnosticHook *hook = &PCPlaybackHooks[index];
        Class target = objc_getClass(hook->swiftName);
        if (target == Nil) target = objc_getClass(hook->mangledName);
        if (target != Nil) PCPlaybackDiagnosticInstallClass(target);
        if (hook->original != NULL) installed++;
    }
    Class blur = objc_getClass("Clapper.TRLiveCanvasBlurView");
    if (blur == Nil) blur = objc_getClass("_TtC7Clapper20TRLiveCanvasBlurView");
    PCPlaybackDiagnosticInstallBlurClass(blur);
    static NSInteger lastCount = -1;
    if (lastCount != (NSInteger)installed) {
        lastCount = (NSInteger)installed;
#ifndef PC_PLAYBACK_DIAGNOSTICS_TEST
        os_log(OS_LOG_DEFAULT, "[PlayCover] Playback observer methods=%{public}lu", (unsigned long)installed);
#endif
    }
}

@interface PCClapperPlaybackDiagnostics : NSObject @end
@implementation PCClapperPlaybackDiagnostics
+ (void)load {
#ifndef PC_PLAYBACK_DIAGNOSTICS_TEST
    @autoreleasepool {
        if (!PCPlaybackDiagnosticScope()) return;
        PCPlaybackDiagnosticObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification,
                UISceneDidActivateNotification]) {
            [PCPlaybackDiagnosticObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) { PCPlaybackDiagnosticInstall(); }]];
        }
        for (NSNotificationName name in @[UIApplicationDidEnterBackgroundNotification, UIApplicationWillEnterForegroundNotification]) {
            [PCPlaybackDiagnosticObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    BOOL background = [notification.name isEqualToString:UIApplicationDidEnterBackgroundNotification];
                    os_log(OS_LOG_DEFAULT, "[PlayCover] Playback lifecycle background=%{public}d", background ? 1 : 0);
                }]];
        }
        for (NSNotificationName name in @[UIApplicationWillResignActiveNotification, UIApplicationDidBecomeActiveNotification]) {
            [PCPlaybackDiagnosticObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    BOOL active = [notification.name isEqualToString:UIApplicationDidBecomeActiveNotification];
                    os_log(OS_LOG_DEFAULT, "[PlayCover] Playback lifecycle active=%{public}d", active ? 1 : 0);
                }]];
        }
        for (NSNotificationName name in @[UISceneDidEnterBackgroundNotification, UISceneDidActivateNotification]) {
            [PCPlaybackDiagnosticObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    BOOL background = [notification.name isEqualToString:UISceneDidEnterBackgroundNotification];
                    os_log(OS_LOG_DEFAULT, "[PlayCover] Playback lifecycle sceneBackground=%{public}d", background ? 1 : 0);
                }]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ PCPlaybackDiagnosticInstall(); });
    }
#endif
}
@end
