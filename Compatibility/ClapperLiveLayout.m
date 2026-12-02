// SPDX-License-Identifier: GPL-3.0-or-later
// Prepare Live's logical canvas before its controller caches child positions.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <string.h>

static const char *PCLivePageClassName = "_TtC7Clapper24TRLivePageViewController";
static NSString *const PCLivePageSwiftName = @"Clapper.TRLivePageViewController";
static const CGSize PCLiveCanvasSize = {390, 844};
static void (*PCLiveOriginalLoadView)(UIViewController *, SEL);
static NSMutableArray *PCLiveLayoutObservers;
static NSInteger PCLiveLayoutLastInstalled = -1;

static void PCLiveLoadView(UIViewController *controller, SEL selector) {
    PCLiveOriginalLoadView(controller, selector);
    UIView *view = controller.viewIfLoaded;
    if (view == nil) {
        return;
    }
    // loadView finishes before viewDidLoad. Both frame and bounds must be
    // logical phone coordinates when Live creates its cached empty/list views.
    CGRect canvas = (CGRect){CGPointZero, PCLiveCanvasSize};
    view.frame = canvas;
    view.bounds = canvas;
    NSLog(@"[PlayCover] Live canvas prepared %@ %.0fx%.0f",
          NSStringFromClass(controller.class), view.bounds.size.width, view.bounds.size.height);
}

static BOOL PCInstallLiveLayout(Class target) {
    if (target == Nil) return NO;
    const char *name = class_getName(target);
    // Real Swift classes report Module.Class through class_getName, even when
    // objc_getClass resolved their old mangled runtime name.
    if (strcmp(name, PCLivePageClassName) != 0 && strcmp(name, PCLivePageSwiftName.UTF8String) != 0) return NO;
    Class ancestor = target;
    Class controllerClass = objc_getClass("UIViewController");
    while (ancestor != Nil && ancestor != controllerClass) ancestor = class_getSuperclass(ancestor);
    if (controllerClass == Nil || ancestor == Nil) return NO;
    SEL selector = @selector(loadView);
    Method method = class_getInstanceMethod(target, selector);
    if (method == NULL || method_getNumberOfArguments(method) != 2) {
        return NO;
    }
    if (method_getImplementation(method) == (IMP)PCLiveLoadView) {
        return YES;
    }
    char returnType[8] = {0};
    method_getReturnType(method, returnType, sizeof(returnType));
    if (strcmp(returnType, "v") != 0) {
        return NO;
    }
    PCLiveOriginalLoadView = (void *)method_getImplementation(method);
    // The current Live page inherits loadView. Add a method on this class so
    // UIViewController and sibling/authentication controllers remain untouched.
    if (!class_addMethod(target, selector, (IMP)PCLiveLoadView, method_getTypeEncoding(method))) {
        class_replaceMethod(target, selector, (IMP)PCLiveLoadView, method_getTypeEncoding(method));
    }
    return YES;
}

static void PCLiveRetryLayoutInstall(void) {
    Class target = objc_getClass(PCLivePageClassName);
    if (target == Nil) target = NSClassFromString(PCLivePageSwiftName);
    BOOL installed = PCInstallLiveLayout(target);
    if (PCLiveLayoutLastInstalled != installed) {
        PCLiveLayoutLastInstalled = installed;
        NSLog(@"[PlayCover] Live layout observer installed=%d", installed ? 1 : 0);
    }
}

@interface PCClapperLiveLayout : NSObject
@end

@implementation PCClapperLiveLayout
+ (void)load {
    @autoreleasepool {
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) {
            PCLiveLayoutObservers = [NSMutableArray new];
            for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                    UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
                id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                    queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                        PCLiveRetryLayoutInstall();
                    }];
                [PCLiveLayoutObservers addObject:observer];
            }
            PCLiveRetryLayoutInstall();
        }
    }
}
@end
