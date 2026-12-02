// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static BOOL CapturedScreen(id object, SEL selector) {
    (void)object;
    (void)selector;
    return YES;
}

static NSInteger ActiveScene(id object, SEL selector) {
    (void)object;
    (void)selector;
    return 1;
}

static void Require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(1);
    }
}

static void Replace(Class target, SEL selector, IMP implementation) {
    Method method = class_getInstanceMethod(target, selector);
    Require(method != NULL, "required UIKit capture API is unavailable");
    class_replaceMethod(target, selector, implementation, method_getTypeEncoding(method));
}

static void PostAllWays(NSNotificationCenter *center, NSNotificationName name) {
    [center postNotification:[NSNotification notificationWithName:name object:nil]];
    [center postNotificationName:name object:nil];
    [center postNotificationName:name object:nil userInfo:@{@"test": @YES}];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Require(argc == 3, "expected dylib path and patched/unpatched mode");
        BOOL expectPatched = strcmp(argv[2], "patched") == 0;
        SEL screenSelector = NSSelectorFromString(@"isCaptured");
        SEL sceneSelector = NSSelectorFromString(@"sceneCaptureState");
        Replace(UIScreen.class, screenSelector, (IMP)CapturedScreen);
        Replace(UITraitCollection.class, sceneSelector, (IMP)ActiveScene);

        UIScreen *screen = UIScreen.mainScreen;
        UITraitCollection *traits = [UITraitCollection traitCollectionWithTraits:^(id<UIMutableTraits> mutableTraits) {
            mutableTraits.sceneCaptureState = UISceneCaptureStateActive;
            mutableTraits.userInterfaceStyle = UIUserInterfaceStyleDark;
        }];
        CGRect originalBounds = screen.bounds;
        CGRect originalNativeBounds = screen.nativeBounds;
        BOOL (*screenState)(id, SEL) = (void *)objc_msgSend;
        NSInteger (*sceneState)(id, SEL) = (void *)objc_msgSend;
        Require(screenState(screen, screenSelector), "baseline screen should report capture");
        Require(sceneState(traits, sceneSelector) == 1, "baseline scene should report active capture");
        Require([traits valueForNSIntegerTrait:UITraitSceneCaptureState.class] == UISceneCaptureStateActive,
                "baseline generic trait should report active capture");
        Require([traits valueForNSIntegerTrait:UITraitUserInterfaceStyle.class] == UIUserInterfaceStyleDark,
                "baseline unrelated integer trait should retain its value");

        NSNotificationCenter *center = [NSNotificationCenter new];
        __block NSUInteger captured = 0;
        __block NSUInteger unrelated = 0;
        __block NSUInteger screenshot = 0;
        id captureObserver = [center addObserverForName:@"UIScreenCapturedDidChangeNotification"
            object:nil queue:nil usingBlock:^(NSNotification *notification) {
                (void)notification;
                captured++;
            }];
        id unrelatedObserver = [center addObserverForName:@"PlayCoverCompatibilityTestNotification"
            object:nil queue:nil usingBlock:^(NSNotification *notification) {
                (void)notification;
                unrelated++;
            }];
        id screenshotObserver = [center addObserverForName:@"UIApplicationUserDidTakeScreenshotNotification"
            object:nil queue:nil usingBlock:^(NSNotification *notification) {
                (void)notification;
                screenshot++;
            }];
        PostAllWays(center, @"UIScreenCapturedDidChangeNotification");
        Require(captured == 3, "baseline capture notifications should reach observers");
        captured = 0;

        void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (library == NULL) {
            fprintf(stderr, "dlopen: %s\n", dlerror());
            return 1;
        }
        Require(screenState(screen, screenSelector) == !expectPatched, "unexpected screen capture state");
        Require(sceneState(traits, sceneSelector) == (expectPatched ? 0 : 1), "unexpected scene capture state");
        Require([traits valueForNSIntegerTrait:UITraitSceneCaptureState.class] ==
                (expectPatched ? UISceneCaptureStateInactive : UISceneCaptureStateActive),
                "unexpected generic capture trait state");
        Require([traits valueForNSIntegerTrait:UITraitUserInterfaceStyle.class] == UIUserInterfaceStyleDark,
                "unrelated integer trait must retain its value");
        if (expectPatched) {
            Require(CGSizeEqualToSize(screen.bounds.size, CGSizeMake(390, 844)),
                    "Clapper must start with a phone-sized portrait canvas before creating its window");
            Require(fabs(screen.nativeBounds.size.width - screen.bounds.size.width * screen.scale) < 0.01,
                    "native screen width must match the portrait canvas and display scale");
            Require(fabs(screen.nativeBounds.size.height - screen.bounds.size.height * screen.scale) < 0.01,
                    "native screen height must match the portrait canvas and display scale");
        } else {
            Require(CGRectEqualToRect(screen.bounds, originalBounds), "unrelated screen bounds must be unchanged");
            Require(CGRectEqualToRect(screen.nativeBounds, originalNativeBounds),
                    "unrelated native screen bounds must be unchanged");
        }
        PostAllWays(center, @"UIScreenCapturedDidChangeNotification");
        PostAllWays(center, @"PlayCoverCompatibilityTestNotification");
        PostAllWays(center, @"UIApplicationUserDidTakeScreenshotNotification");
        Require(captured == (expectPatched ? 0 : 3), "unexpected capture notification delivery");
        Require(unrelated == 3, "ordinary notifications must reach observers");
        Require(screenshot == 3, "screenshot notifications must reach observers");
        [center removeObserver:captureObserver];
        [center removeObserver:unrelatedObserver];
        [center removeObserver:screenshotObserver];
        printf("PASS: %s — capture getters and traits, portrait bounds, three notification APIs, normal and screenshot delivery\n",
               NSBundle.mainBundle.bundleIdentifier.UTF8String);
        // Keep the library loaded while its Objective-C method implementations are installed.
        (void)library;
    }
    return 0;
}
