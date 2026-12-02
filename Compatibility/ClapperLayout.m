// SPDX-License-Identifier: GPL-3.0-or-later
// Scale Clapper's cached phone canvas uniformly inside a portrait window.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static const CGSize PCPhoneCanvas = {390.0, 844.0};
static __weak UIWindow *PCPhoneWindow;
static __weak id PCNativeWindow;
static NSMutableArray *PCLayoutObservers;
static NSHashTable *PCConfiguredNativeWindows;
static CGRect (*PCOriginalScreenBounds)(id, SEL);
static CGRect (*PCOriginalNativeBounds)(id, SEL);
static BOOL PCAdjustingNativeWindow;
static CGFloat PCCanvasScale;
static void (*PCOriginalWindowLayout)(id, SEL);
static _Thread_local BOOL PCScalingCanvas;
@interface PCCanvasLayoutState : NSObject
@property(nonatomic) UIViewAutoresizing resizingMask;
@property(nonatomic) CGRect nativeBounds;
@property(nonatomic) CGPoint nativeCenter;
@property(nonatomic) CGPoint scaledCenter;
@property(nonatomic) CGAffineTransform zoom;
@end
@implementation PCCanvasLayoutState @end
static NSMapTable<UIView *, PCCanvasLayoutState *> *PCPhoneContainers;
static void PCUsePhoneWindow(UIWindow *window);
static void PCRefreshPhoneWindow(void);

// Catalyst cannot import AppKit. These messages use public AppKit APIs, with
// the same 64-bit geometry types used by CoreGraphics and UIKit.
static id PCObject(id object, NSString *name) {
    return ((id (*)(id, SEL))objc_msgSend)(object, NSSelectorFromString(name));
}

static CGRect PCNativeRect(id object, NSString *name) {
    return ((CGRect (*)(id, SEL))objc_msgSend)(object, NSSelectorFromString(name));
}

static CGRect PCContentRect(id window, CGRect frame) {
    return ((CGRect (*)(id, SEL, CGRect))objc_msgSend)(window,
        NSSelectorFromString(@"contentRectForFrameRect:"), frame);
}

static void PCSetSize(id object, NSString *name, CGSize size) {
    ((void (*)(id, SEL, CGSize))objc_msgSend)(object, NSSelectorFromString(name), size);
}

static BOOL PCBool(id object, NSString *name) {
    return ((BOOL (*)(id, SEL))objc_msgSend)(object, NSSelectorFromString(name));
}

static BOOL PCIsMainNativeWindow(id window) {
    if (window == nil || [window isKindOfClass:NSClassFromString(@"NSPanel")]) {
        return NO;
    }
    NSUInteger style = ((NSUInteger (*)(id, SEL))objc_msgSend)(window,
        NSSelectorFromString(@"styleMask"));
    NSInteger level = ((NSInteger (*)(id, SEL))objc_msgSend)(window,
        NSSelectorFromString(@"level"));
    return (style & 1U) != 0 && level == 0 && !PCBool(window, @"isSheet");
}

static id PCFindNativeWindow(void) {
    id application = PCObject(NSClassFromString(@"NSApplication"), @"sharedApplication");
    id candidate = PCObject(application, @"mainWindow");
    if (PCIsMainNativeWindow(candidate)) {
        return candidate;
    }
    candidate = PCObject(application, @"keyWindow");
    if (PCIsMainNativeWindow(candidate)) {
        return candidate;
    }
    for (id window in PCObject(application, @"windows")) {
        if (PCIsMainNativeWindow(window) && PCBool(window, @"isVisible")) {
            return window;
        }
    }
    return nil;
}

static CGRect PCPhoneBounds(void) {
    // Clapper caches screen geometry during startup. Returning new dimensions
    // after a resize leaves cached video/header frames and live tab frames out
    // of sync. Keep one phone canvas throughout the process lifetime.
    return (CGRect){CGPointZero, PCPhoneCanvas};
}

static CGRect PCWindowScreenBounds(UIScreen *screen, SEL selector) {
    UIWindow *window = PCPhoneWindow;
    if (window != nil && screen != window.screen) {
        return PCOriginalScreenBounds(screen, selector);
    }
    return PCPhoneBounds();
}

static CGRect PCWindowNativeBounds(UIScreen *screen, SEL selector) {
    UIWindow *window = PCPhoneWindow;
    if (window != nil && screen != window.screen) {
        return PCOriginalNativeBounds(screen, selector);
    }
    CGRect bounds = PCPhoneBounds();
    CGFloat scale = screen.scale;
    if (!isfinite(scale) || scale <= 0) {
        scale = 2.0;
    }
    return CGRectMake(0, 0, bounds.size.width * scale, bounds.size.height * scale);
}

static void PCCollectCanvas(UIView *view, UIWindow *window, BOOL root, NSMutableSet<UIView *> *canvases) {
    UIView *container = view;
    while (container.superview != nil && container.superview != window) {
        container = container.superview;
    }
    if (container.superview != window || [canvases containsObject:container]) return;

    if (!root) {
        // A toast or sheet can have a separate top-level container, including
        // one with a full-window backdrop. Check the presented view as well.
        CGRect content = [view convertRect:view.bounds toView:container];
        if (!CGRectContainsRect(content, CGRectInset(container.bounds, 0.5, 0.5))) return;
        BOOL coversWindow = CGRectContainsRect(container.frame, CGRectInset(window.bounds, 0.5, 0.5));
        // The pre-layout hook temporarily removes our zoom. Such a container
        // can still be in logical phone coordinates until UIKit resizes it.
        BOOL alreadyScaled = [PCPhoneContainers objectForKey:container] != nil &&
            CGSizeEqualToSize(container.bounds.size, PCPhoneCanvas);
        if (!coversWindow && !alreadyScaled) return;
    }
    [canvases addObject:container];
}

static void PCScalePhoneCanvas(UIWindow *window) {
    if (PCScalingCanvas || window != PCPhoneWindow) {
        return;
    }
    CGSize viewport = window.bounds.size;
    CGFloat scale = MIN(viewport.width / PCPhoneCanvas.width, viewport.height / PCPhoneCanvas.height);
    if (!isfinite(scale) || scale <= 0) {
        return;
    }
    PCScalingCanvas = YES;
    NSMutableSet<UIView *> *canvases = [NSMutableSet new];
    for (UIViewController *controller = window.rootViewController; controller != nil;
         controller = controller.presentedViewController) {
        PCCollectCanvas(controller.viewIfLoaded, window, controller == window.rootViewController, canvases);
    }
    for (UIView *canvas in PCPhoneContainers.keyEnumerator.allObjects) {
        if ([canvases containsObject:canvas]) continue;
        PCCanvasLayoutState *state = [PCPhoneContainers objectForKey:canvas];
        if (CGAffineTransformEqualToTransform(canvas.transform, state.zoom)) {
            canvas.transform = CGAffineTransformIdentity;
        }
        if (CGRectEqualToRect(canvas.bounds, (CGRect){CGPointZero, PCPhoneCanvas}) &&
            CGPointEqualToPoint(canvas.center, state.scaledCenter)) {
            canvas.bounds = state.nativeBounds;
            canvas.center = state.nativeCenter;
        }
        canvas.autoresizingMask = state.resizingMask;
        [PCPhoneContainers removeObjectForKey:canvas];
    }
    for (UIView *canvas in canvases) {
        CGRect bounds = (CGRect){CGPointZero, PCPhoneCanvas};
        CGAffineTransform transform = CGAffineTransformMakeScale(scale, scale);
        CGPoint center = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds));
        PCCanvasLayoutState *state = [PCPhoneContainers objectForKey:canvas];
        if (state == nil) {
            state = [PCCanvasLayoutState new];
            state.resizingMask = canvas.autoresizingMask;
            state.nativeBounds = canvas.bounds;
            state.nativeCenter = canvas.center;
            [PCPhoneContainers setObject:state forKey:canvas];
        } else if (CGAffineTransformIsIdentity(canvas.transform) && !CGRectEqualToRect(canvas.bounds, bounds)) {
            state.nativeBounds = canvas.bounds;
            state.nativeCenter = canvas.center;
        }
        state.zoom = transform;
        state.scaledCenter = center;
        canvas.autoresizingMask = UIViewAutoresizingNone;
        if (!CGRectEqualToRect(canvas.bounds, bounds)) {
            canvas.bounds = bounds;
        }
        if (!CGAffineTransformEqualToTransform(canvas.transform, transform)) {
            canvas.transform = transform;
        }
        if (!CGPointEqualToPoint(canvas.center, center)) {
            canvas.center = center;
        }
        [canvas layoutIfNeeded];
    }
    PCScalingCanvas = NO;
}

static void PCLayoutPhoneWindow(UIWindow *window, SEL selector) {
    if (window.isKeyWindow && window != PCPhoneWindow) {
        PCUsePhoneWindow(window);
    }
    if (window == PCPhoneWindow && !PCScalingCanvas) {
        for (UIView *canvas in PCPhoneContainers.keyEnumerator.allObjects) {
            if (canvas.superview == window) {
                // UIKit assigns frames during layout. Remove the previous
                // zoom first so shrinking cannot collapse flexible controls.
                canvas.transform = CGAffineTransformIdentity;
            }
        }
    }
    PCOriginalWindowLayout(window, selector);
    PCScalePhoneCanvas(window);
}

static void PCFitNativeWindow(BOOL firstAppearance) {
    if (PCAdjustingNativeWindow || PCPhoneWindow == nil) {
        return;
    }
    id window = PCNativeWindow ?: PCFindNativeWindow();
    if (!PCIsMainNativeWindow(window)) {
        return;
    }
    PCNativeWindow = window;
    id screen = PCObject(window, @"screen");
    if (screen == nil) {
        screen = PCObject(NSClassFromString(@"NSScreen"), @"mainScreen");
    }
    if (screen == nil) {
        return;
    }
    CGRect visible = PCNativeRect(screen, @"visibleFrame");
    CGRect frame = PCNativeRect(window, @"frame");
    CGRect content = PCContentRect(window, frame);
    CGFloat titleHeight = MAX(0, frame.size.height - content.size.height);
    CGFloat margin = 12;
    CGFloat availableWidth = MAX(1, visible.size.width - margin * 2);
    CGFloat availableHeight = MAX(1, visible.size.height - titleHeight - margin * 2);
    BOOL newWindow = ![PCConfiguredNativeWindows containsObject:window];

    if (PCCanvasScale == 0) {
        CGFloat logicalWidth = PCPhoneWindow.bounds.size.width;
        CGFloat scale = logicalWidth > 0 ? content.size.width / logicalWidth : 0;
        PCCanvasScale = isfinite(scale) && scale >= 0.25 && scale <= 2.0 ? scale : 0.77;
    }
    CGFloat ratio = PCPhoneCanvas.width / PCPhoneCanvas.height;
    CGFloat maximumHeight = MIN(availableHeight, availableWidth / ratio);
    CGFloat minimumHeight = MIN(maximumHeight, PCPhoneCanvas.height * PCCanvasScale);
    CGFloat height = content.size.height;
    if (newWindow && firstAppearance) {
        height = PCPhoneCanvas.height * PCCanvasScale;
    }
    height = MIN(maximumHeight, MAX(minimumHeight, height));
    CGSize desired = CGSizeMake(round(height * ratio), round(height));

    PCAdjustingNativeWindow = YES;
    UISceneSizeRestrictions *restrictions = PCPhoneWindow.windowScene.sizeRestrictions;
    restrictions.minimumSize = PCPhoneCanvas;
    restrictions.maximumSize = CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX);
    if (@available(macCatalyst 16.0, *)) {
        restrictions.allowsFullScreen = NO;
    }
    PCSetSize(window, @"setContentAspectRatio:", PCPhoneCanvas);
    PCSetSize(window, @"setContentMinSize:", CGSizeMake(minimumHeight * ratio, minimumHeight));
    PCSetSize(window, @"setContentMaxSize:", CGSizeMake(maximumHeight * ratio, maximumHeight));
    NSUInteger style = ((NSUInteger (*)(id, SEL))objc_msgSend)(window,
        NSSelectorFromString(@"styleMask"));
    if ((style & (1U << 3)) == 0) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(window,
            NSSelectorFromString(@"setStyleMask:"), style | (1U << 3));
    }
    if (fabs(content.size.width - desired.width) > 1 ||
        fabs(content.size.height - desired.height) > 1) {
        PCSetSize(window, @"setContentSize:", desired);
    }
    // A display change can leave a portrait window partially outside the new
    // visible frame. Keep its title bar and bottom controls reachable.
    frame = PCNativeRect(window, @"frame");
    CGPoint previousOrigin = frame.origin;
    CGFloat left = visible.origin.x + margin;
    CGFloat bottom = visible.origin.y + margin;
    CGFloat right = CGRectGetMaxX(visible) - margin - frame.size.width;
    CGFloat top = CGRectGetMaxY(visible) - margin - frame.size.height;
    frame.origin.x = MIN(MAX(frame.origin.x, left), MAX(left, right));
    frame.origin.y = MIN(MAX(frame.origin.y, bottom), MAX(bottom, top));
    if (!CGPointEqualToPoint(frame.origin, previousOrigin)) {
        ((void (*)(id, SEL, CGRect, BOOL))objc_msgSend)(window,
            NSSelectorFromString(@"setFrame:display:"), frame, YES);
    }
    [PCConfiguredNativeWindows addObject:window];
    PCAdjustingNativeWindow = NO;
    PCScalePhoneCanvas(PCPhoneWindow);
    if (newWindow) {
        NSArray *screens = PCObject(NSClassFromString(@"NSScreen"), @"screens");
        CGRect desktop = PCNativeRect(screens.firstObject, @"frame");
        NSLog(@"[PlayCover] Clapper portrait window %.0fx%.0f; UIKit canvas %.0fx%.0f; "
              "frame %.0f,%.0f,%.0f,%.0f; desktop height %.0f",
              desired.width, desired.height, PCPhoneBounds().size.width, PCPhoneBounds().size.height,
              frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, desktop.size.height);
    }
}

static void PCUsePhoneWindow(UIWindow *window) {
    NSString *role = window.windowScene.session.role;
    if (window.windowLevel != UIWindowLevelNormal || window.rootViewController == nil ||
        (role != nil && ![role isEqualToString:UIWindowSceneSessionRoleApplication])) {
        return;
    }
    if (PCPhoneWindow == nil || window == PCPhoneWindow || window.isKeyWindow) {
        PCPhoneWindow = window;
        PCFitNativeWindow(YES);
        // AppKit's main window can become available just after UIKit's event.
        dispatch_async(dispatch_get_main_queue(), ^{ PCFitNativeWindow(YES); });
    }
}

static void PCRefreshPhoneWindow(void) {
    UIWindow *candidate = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.windowLevel == UIWindowLevelNormal && !window.hidden && window.rootViewController != nil) {
                candidate = window;
                if (window.isKeyWindow) {
                    PCUsePhoneWindow(window);
                    return;
                }
            }
        }
    }
    if (candidate != nil) {
        PCUsePhoneWindow(candidate);
    }
}

void PCSetClapperZoom(CGFloat factor) {
    PCRefreshPhoneWindow();
    id window = PCNativeWindow ?: PCFindNativeWindow();
    if (window == nil || PCPhoneWindow == nil || !isfinite(factor) || factor < 0) {
        return;
    }
    PCFitNativeWindow(NO);
    CGRect frame = PCNativeRect(window, @"frame");
    CGRect content = PCContentRect(window, frame);
    CGFloat height = factor == 0 ? PCPhoneCanvas.height * PCCanvasScale : content.size.height * factor;
    PCSetSize(window, @"setContentSize:", CGSizeMake(height * PCPhoneCanvas.width / PCPhoneCanvas.height, height));
    PCFitNativeWindow(NO);
    dispatch_async(dispatch_get_main_queue(), ^{
        PCScalePhoneCanvas(PCPhoneWindow);
    });
}

@interface PCClapperLayout : NSObject
@end

@implementation PCClapperLayout
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) {
            return;
        }
        Method bounds = class_getInstanceMethod(UIScreen.class, @selector(bounds));
        Method native = class_getInstanceMethod(UIScreen.class, @selector(nativeBounds));
        PCOriginalScreenBounds = (void *)method_getImplementation(bounds);
        PCOriginalNativeBounds = (void *)method_getImplementation(native);
        class_replaceMethod(UIScreen.class, @selector(bounds), (IMP)PCWindowScreenBounds,
                            method_getTypeEncoding(bounds));
        class_replaceMethod(UIScreen.class, @selector(nativeBounds), (IMP)PCWindowNativeBounds,
                            method_getTypeEncoding(native));
        PCLayoutObservers = [NSMutableArray new];
        PCConfiguredNativeWindows = [NSHashTable weakObjectsHashTable];
        PCPhoneContainers = [NSMapTable weakToStrongObjectsMapTable];
        Method layout = class_getInstanceMethod(UIWindow.class, @selector(layoutSubviews));
        PCOriginalWindowLayout = (void *)method_getImplementation(layout);
        class_replaceMethod(UIWindow.class, @selector(layoutSubviews), (IMP)PCLayoutPhoneWindow,
                            method_getTypeEncoding(layout));
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                                          UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            [PCLayoutObservers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) {
                    (void)notification;
                    // Storyboard apps can set their root controller after the
                    // initial visible/key event, so retry after activation.
                    dispatch_async(dispatch_get_main_queue(), ^{ PCRefreshPhoneWindow(); });
                }]];
        }
        for (NSNotificationName name in @[UIWindowDidBecomeKeyNotification, UIWindowDidBecomeVisibleNotification]) {
            [PCLayoutObservers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) {
                    if ([notification.object isKindOfClass:UIWindow.class]) {
                        PCUsePhoneWindow(notification.object);
                    }
                }]];
        }
        for (NSNotificationName name in @[@"NSWindowDidBecomeKeyNotification", @"NSWindowDidChangeScreenNotification",
                                          @"NSWindowDidResizeNotification", @"NSWindowDidEndLiveResizeNotification",
                                          @"NSApplicationDidChangeScreenParametersNotification"]) {
            [PCLayoutObservers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) {
                    if ([notification.name isEqualToString:@"NSWindowDidResizeNotification"]) {
                        // AppKit manages the dragged edge and aspect ratio.
                        // Reapplying a window size here fights live resizing.
                        if (notification.object == PCNativeWindow) {
                            PCScalePhoneCanvas(PCPhoneWindow);
                        }
                    } else if (notification.object == PCNativeWindow ||
                        [notification.name isEqualToString:@"NSApplicationDidChangeScreenParametersNotification"]) {
                        PCFitNativeWindow(NO);
                    } else if (PCNativeWindow == nil) {
                        PCFitNativeWindow(YES);
                    }
                }]];
        }
    }
}
@end
