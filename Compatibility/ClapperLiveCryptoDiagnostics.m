// SPDX-License-Identifier: GPL-3.0-or-later
// Observe only the app's own Live key-manager calls. Do not fetch, decode,
// repair, replace, inspect, or log any key, cipher, header, token, or payload.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

static const char *PCLiveCryptoManagerName = "_TtC13mars_ios_base21TRLiveTokenKeyManager";
static NSString *const PCLiveCryptoManagerSwiftName = @"mars_ios_base.TRLiveTokenKeyManager";
static Class PCLiveCryptoManagerClass;
static NSMutableArray *PCLiveCryptoObservers;
static NSInteger PCLiveCryptoLastHookCount = -1;

typedef struct {
    const char *name;
    const char *returnType;
    unsigned int argumentCount;
    IMP wrapper;
    IMP original;
    SEL selector;
} PCLiveCryptoMethod;

static BOOL PCLiveObserveKeyMaterial(id manager, SEL selector);
static BOOL PCLiveObserveAESKey(id manager, SEL selector);
static id PCLiveObservePublicHeader(id manager, SEL selector);
static id PCLiveObserveContainer(id manager, SEL selector, id container);

// These are instance methods in this Clapper version's ObjC metadata. No class
// methods or Swift implementation addresses are patched.
static PCLiveCryptoMethod PCLiveCryptoMethods[] = {
    {"ensureKeyMaterialAvailable", "B", 2, (IMP)PCLiveObserveKeyMaterial, NULL, NULL},
    {"ensureAESKeyAvailable", "B", 2, (IMP)PCLiveObserveAESKey, NULL, NULL},
    {"dgwPublicKeyHeaderValue", "@", 2, (IMP)PCLiveObservePublicHeader, NULL, NULL},
    {"liveTokenContainerPayloadFrom:", "@", 3, (IMP)PCLiveObserveContainer, NULL, NULL}
};

static IMP PCLiveCryptoOriginal(SEL selector) {
    for (size_t index = 0; index < sizeof(PCLiveCryptoMethods) / sizeof(PCLiveCryptoMethods[0]); index++) {
        if (sel_isEqual(PCLiveCryptoMethods[index].selector, selector)) {
            return PCLiveCryptoMethods[index].original;
        }
    }
    return NULL;
}

static void PCLiveCryptoObserve(id manager, const char *method, const char *state, BOOL value) {
    // A subclass inheriting the wrapper still gets its original behavior, but
    // only the exact manager class contributes diagnostic events.
    if (object_getClass(manager) == PCLiveCryptoManagerClass) {
        NSLog(@"[PlayCover] Live crypto diagnostic method=%s %s=%d", method, state, value ? 1 : 0);
    }
}

static BOOL PCLiveObserveKeyMaterial(id manager, SEL selector) {
    BOOL result = ((BOOL (*)(id, SEL))PCLiveCryptoOriginal(selector))(manager, selector);
    PCLiveCryptoObserve(manager, "ensureKeyMaterialAvailable", "available", result);
    return result;
}

static BOOL PCLiveObserveAESKey(id manager, SEL selector) {
    BOOL result = ((BOOL (*)(id, SEL))PCLiveCryptoOriginal(selector))(manager, selector);
    PCLiveCryptoObserve(manager, "ensureAESKeyAvailable", "available", result);
    return result;
}

static id PCLiveObservePublicHeader(id manager, SEL selector) {
    id result = ((id (*)(id, SEL))PCLiveCryptoOriginal(selector))(manager, selector);
    PCLiveCryptoObserve(manager, "dgwPublicKeyHeaderValue", "present", result != nil);
    return result;
}

static id PCLiveObserveContainer(id manager, SEL selector, id container) {
    id result = ((id (*)(id, SEL, id))PCLiveCryptoOriginal(selector))(manager, selector, container);
    PCLiveCryptoObserve(manager, "liveTokenContainerPayloadFrom:", "present", result != nil);
    return result;
}

static BOOL PCLiveCryptoTypeMatches(Method method, const PCLiveCryptoMethod *entry) {
    if (method_getNumberOfArguments(method) != entry->argumentCount) return NO;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, entry->returnType) != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type));
    if (strcmp(type, ":") != 0) return NO;
    if (entry->argumentCount == 3) {
        method_getArgumentType(method, 2, type, sizeof(type));
        if (strcmp(type, "@") != 0) return NO;
    }
    return YES;
}

static NSUInteger PCInstallLiveCryptoDiagnostics(Class target) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] ||
        target == Nil) return 0;
    const char *name = class_getName(target);
    if (strcmp(name, PCLiveCryptoManagerName) != 0 &&
        strcmp(name, PCLiveCryptoManagerSwiftName.UTF8String) != 0) return 0;
    Class ancestor = target;
    Class objectClass = objc_getClass("NSObject");
    while (ancestor != Nil && ancestor != objectClass) ancestor = class_getSuperclass(ancestor);
    if (objectClass == Nil || ancestor == Nil) return 0;

    @synchronized(target) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(target, &count);
        NSUInteger installed = 0;
        PCLiveCryptoManagerClass = target;
        for (size_t index = 0; index < sizeof(PCLiveCryptoMethods) / sizeof(PCLiveCryptoMethods[0]); index++) {
            PCLiveCryptoMethod *entry = &PCLiveCryptoMethods[index];
            SEL selector = sel_registerName(entry->name);
            // Require a method declared on this class so an inherited NSObject
            // implementation can never be changed by this observer.
            for (unsigned int methodIndex = 0; methodIndex < count; methodIndex++) {
                Method method = methods[methodIndex];
                if (!sel_isEqual(method_getName(method), selector) || !PCLiveCryptoTypeMatches(method, entry)) continue;
                IMP implementation = method_getImplementation(method);
                if (implementation == entry->wrapper) {
                    if (entry->original != NULL) installed++;
                } else {
                    entry->selector = selector;
                    entry->original = implementation;
                    method_setImplementation(method, entry->wrapper);
                    installed++;
                }
                break;
            }
        }
        free(methods);
        return installed;
    }
}

static void PCLiveRetryCryptoInstall(void) {
    Class target = objc_getClass(PCLiveCryptoManagerName);
    if (target == Nil) target = NSClassFromString(PCLiveCryptoManagerSwiftName);
    NSUInteger count = PCInstallLiveCryptoDiagnostics(target);
    if (PCLiveCryptoLastHookCount != (NSInteger)count) {
        PCLiveCryptoLastHookCount = (NSInteger)count;
        NSLog(@"[PlayCover] Live crypto observer methods=%lu", (unsigned long)count);
    }
}

@interface PCClapperLiveCryptoDiagnostics : NSObject
@end

@implementation PCClapperLiveCryptoDiagnostics
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCLiveCryptoObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                    PCLiveRetryCryptoInstall();
                }];
            [PCLiveCryptoObservers addObject:observer];
        }
        PCLiveRetryCryptoInstall();
    }
}
@end
