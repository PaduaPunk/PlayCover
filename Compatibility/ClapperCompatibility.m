// SPDX-License-Identifier: GPL-3.0-or-later
// Loaded only in Clapper. Keep the app's own camera/ReplayKit recording intact.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static void (*PCPostNotification)(id, SEL, NSNotification *);
static void (*PCPostName)(id, SEL, NSNotificationName, id);
static void (*PCPostNameWithInfo)(id, SEL, NSNotificationName, id, NSDictionary *);
static NSInteger (*PCValueForIntegerTrait)(id, SEL, Class);
static Class PCCaptureStateTrait;

static BOOL PCIsCaptureNotification(NSNotificationName name) {
    return [name isEqualToString:@"UIScreenCapturedDidChangeNotification"];
}

static BOOL PCNotCaptured(id object, SEL selector) {
    (void)object;
    (void)selector;
    return NO;
}

static NSInteger PCInactiveCaptureState(id object, SEL selector) {
    (void)object;
    (void)selector;
    if (@available(macCatalyst 17.0, *)) {
        return UISceneCaptureStateInactive;
    }
    return 0;
}

static NSInteger PCFilteredIntegerTrait(id object, SEL selector, Class trait) {
    if (PCCaptureStateTrait != Nil && trait == PCCaptureStateTrait) {
        return PCInactiveCaptureState(object, selector);
    }
    return PCValueForIntegerTrait(object, selector, trait);
}

static void PCFilteredNotification(id object, SEL selector, NSNotification *notification) {
    if (!PCIsCaptureNotification(notification.name)) {
        PCPostNotification(object, selector, notification);
    }
}

static void PCFilteredName(id object, SEL selector, NSNotificationName name, id sender) {
    if (!PCIsCaptureNotification(name)) {
        PCPostName(object, selector, name, sender);
    }
}

static void PCFilteredNameWithInfo(id object, SEL selector, NSNotificationName name,
                                 id sender, NSDictionary *userInfo) {
    if (!PCIsCaptureNotification(name)) {
        PCPostNameWithInfo(object, selector, name, sender, userInfo);
    }
}

// Use class_replaceMethod so an inherited method is never changed on its superclass.
static IMP PCReplaceMethod(Class target, SEL selector, IMP replacement) {
    Method method = class_getInstanceMethod(target, selector);
    if (method == NULL) {
        return NULL;
    }
    IMP previous = method_getImplementation(method);
    class_replaceMethod(target, selector, replacement, method_getTypeEncoding(method));
    return previous;
}

@interface PCClapperCompatibility : NSObject
@end

@implementation PCClapperCompatibility
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) {
            return;
        }
        PCReplaceMethod(NSClassFromString(@"UIScreen"), NSSelectorFromString(@"isCaptured"),
                        (IMP)PCNotCaptured);
        // Present only on newer OS versions. Missing selectors are left alone.
        PCReplaceMethod(NSClassFromString(@"UITraitCollection"),
                        NSSelectorFromString(@"sceneCaptureState"), (IMP)PCInactiveCaptureState);
        // The generic trait API can read the stored value without calling the
        // sceneCaptureState getter, including through Swift's trait subscript.
        PCCaptureStateTrait = NSClassFromString(@"UITraitSceneCaptureState");
        if (PCCaptureStateTrait != Nil) {
            PCValueForIntegerTrait = (void *)PCReplaceMethod(UITraitCollection.class,
                NSSelectorFromString(@"valueForNSIntegerTrait:"), (IMP)PCFilteredIntegerTrait);
        }

        Class center = NSNotificationCenter.class;
        PCPostNotification = (void *)PCReplaceMethod(center, @selector(postNotification:),
                                                     (IMP)PCFilteredNotification);
        PCPostName = (void *)PCReplaceMethod(center, @selector(postNotificationName:object:),
                                            (IMP)PCFilteredName);
        PCPostNameWithInfo = (void *)PCReplaceMethod(center,
            @selector(postNotificationName:object:userInfo:), (IMP)PCFilteredNameWithInfo);
        NSLog(@"[PlayCover] Clapper screen capture compatibility loaded");
    }
}
@end
