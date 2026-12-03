// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in numeric error diagnostics at three verified application call sites.
// Preserve -code exactly; never inspect error messages, domains or userInfo.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <dlfcn.h>
#import <stdint.h>
#import <string.h>

typedef NSInteger (*PCLiveCheckCodeIMP)(id, SEL);
static NSInteger PCLiveCheckNSErrorCode(id, SEL);
static NSInteger PCLiveCheckCFErrorCode(id, SEL);

typedef struct {
    const char *name;
    IMP replacement;
    Class target;
    PCLiveCheckCodeIMP original;
    BOOL installed;
} PCLiveCheckCodeHook;

static PCLiveCheckCodeHook PCLiveCheckHooks[] = {
    { .name = "NSError", .replacement = (IMP)PCLiveCheckNSErrorCode },
    { .name = "__NSCFError", .replacement = (IMP)PCLiveCheckCFErrorCode }
};
static NSMutableArray *PCLiveCheckObservers;

static BOOL PCLiveCheckDiagnosticScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureDiagnostics"];
    id apiEnabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        (([enabled isKindOfClass:NSNumber.class] && [enabled boolValue]) ||
         ([apiEnabled isKindOfClass:NSNumber.class] && [apiEnabled boolValue]));
}

static void PCLiveCheckObserve(uintptr_t caller, NSInteger code) {
    Dl_info info = {0};
    if (dladdr((const void *)caller, &info) == 0 || info.dli_fname == NULL || info.dli_fbase == NULL) return;
    const char *separator = strrchr(info.dli_fname, '/');
    const char *basename = separator != NULL ? separator + 1 : info.dli_fname;
    if (strcmp(basename, "Clapper") != 0 || caller < (uintptr_t)info.dli_fbase) return;

    const char *label = NULL;
    switch (caller - (uintptr_t)info.dli_fbase) {
        case 0x7f809c: label = "OLD_JOIN_CHECK"; break;
        case 0x7fcc08: label = "OLD_JOIN_ERROR"; break;
        case 0x463648: label = "NEW_REC_CHECK"; break;
        default: return;
    }
    os_log(OS_LOG_DEFAULT, "[PlayCover] Live check diagnostic event=%{public}s code=%{public}ld", label, (long)code);
}

__attribute__((noinline))
static NSInteger PCLiveCheckNSErrorCode(id object, SEL selector) {
    uintptr_t caller = (uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0));
    NSInteger code = PCLiveCheckHooks[0].original(object, selector);
    PCLiveCheckObserve(caller, code);
    return code;
}

__attribute__((noinline))
static NSInteger PCLiveCheckCFErrorCode(id object, SEL selector) {
    uintptr_t caller = (uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0));
    NSInteger code = PCLiveCheckHooks[1].original(object, selector);
    PCLiveCheckObserve(caller, code);
    return code;
}

static void PCLiveCheckInstall(void) {
    if (!NSThread.isMainThread || !PCLiveCheckDiagnosticScope()) return;
    SEL selector = @selector(code);
    typedef struct {
        Class target;
        Method method;
        IMP original;
        const char *encoding;
        BOOL ready;
    } PCLiveCheckCandidate;
    PCLiveCheckCandidate candidates[2] = {0};

    // Collect both originals before replacing either implementation. In
    // particular, an inherited CF method must never capture our NSError hook.
    for (NSUInteger index = 0; index < 2; index++) {
        PCLiveCheckCodeHook *hook = &PCLiveCheckHooks[index];
        Class target = objc_getClass(hook->name);
        candidates[index].target = target;
        if (hook->installed || target == Nil) continue;
        Method method = class_getInstanceMethod(target, selector);
        const char *encoding = method != NULL ? method_getTypeEncoding(method) : NULL;
        if (encoding == NULL || strcmp(encoding, "q16@0:8") != 0 || method_getNumberOfArguments(method) != 2) continue;
        IMP original = method_getImplementation(method);
        if (original == NULL) continue;
        candidates[index].method = method;
        candidates[index].original = original;
        candidates[index].encoding = encoding;
        candidates[index].ready = original != PCLiveCheckHooks[0].replacement &&
            original != PCLiveCheckHooks[1].replacement;
    }

    BOOL inheritedCovered = NO;
    BOOL baseCovered = PCLiveCheckHooks[0].installed || candidates[0].ready;
    Class base = PCLiveCheckHooks[0].installed ? PCLiveCheckHooks[0].target : candidates[0].target;
    Method baseMethod = base != Nil ? class_getInstanceMethod(base, selector) : NULL;
    if (!PCLiveCheckHooks[1].installed && baseCovered && candidates[1].method != NULL &&
        candidates[1].method == baseMethod) {
        // NSError already covers this inherited method. Do not add a redundant
        // local override to __NSCFError (or manufacture an absent CF class).
        candidates[1].ready = NO;
        inheritedCovered = YES;
    }

    // Publish every saved original before any wrapper can be dispatched.
    for (NSUInteger index = 0; index < 2; index++) {
        if (!candidates[index].ready) continue;
        PCLiveCheckHooks[index].target = candidates[index].target;
        PCLiveCheckHooks[index].original = (PCLiveCheckCodeIMP)candidates[index].original;
    }
    for (NSUInteger index = 0; index < 2; index++) {
        if (!candidates[index].ready) continue;
        PCLiveCheckCodeHook *hook = &PCLiveCheckHooks[index];
        // Replace on this class only; never change an inherited superclass
        // method through method_setImplementation.
        class_replaceMethod(hook->target, selector, hook->replacement, candidates[index].encoding);
        hook->installed = class_getMethodImplementation(hook->target, selector) == hook->replacement;
    }

    NSUInteger installed = (PCLiveCheckHooks[0].installed ? 1 : 0) + (PCLiveCheckHooks[1].installed ? 1 : 0);
    BOOL cfPresent = candidates[1].target != Nil;
    static NSUInteger lastInstalled = NSNotFound;
    static BOOL lastCFPresent, lastInheritedCovered;
    if (lastInstalled == installed && lastCFPresent == cfPresent && lastInheritedCovered == inheritedCovered) return;
    lastInstalled = installed;
    lastCFPresent = cfPresent;
    lastInheritedCovered = inheritedCovered;
    os_log(OS_LOG_DEFAULT, "[PlayCover] Live check diagnostics installed=%{public}lu cfPresent=%{public}d cfInheritedCovered=%{public}d",
        (unsigned long)installed, cfPresent, inheritedCovered);
}

@interface PCClapperLiveCheckDiagnostics : NSObject @end
@implementation PCClapperLiveCheckDiagnostics
+ (void)load {
    @autoreleasepool {
        if (!PCLiveCheckDiagnosticScope()) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            PCLiveCheckObservers = [NSMutableArray new];
            for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                    UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
                id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                    queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                        PCLiveCheckInstall();
                    }];
                [PCLiveCheckObservers addObject:observer];
            }
            PCLiveCheckInstall();
        });
    }
}
@end
