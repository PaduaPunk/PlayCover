// SPDX-License-Identifier: GPL-3.0-or-later
// Translate pointer dragging and horizontal scrolling into Live's swipe action.
// Never change the original recognizers, their state, or the app's UI rules.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

static const char *PCLiveScrollMangledName = "_TtC7Clapper24TRLiveRoomViewController";
static NSString *const PCLiveScrollSwiftName = @"Clapper.TRLiveRoomViewController";
static Class PCLiveScrollTarget;
static void (*PCLiveScrollOriginalAppear)(id, SEL, BOOL);
static BOOL PCLiveScrollInstalled;
static BOOL PCLiveScrollLogged;
static NSInteger PCLiveScrollLastInstallStatus = -1;
static NSInteger PCLiveScrollLastAppearExact = -1;
static NSMutableArray *PCLiveScrollObservers;
static char PCLiveScrollBridgeKey;

static BOOL PCLiveScrollMethodMatches(Method method, const char *result, const char *argument) {
    if (method == NULL || method_getNumberOfArguments(method) != 3) return NO;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type));
    if (strcmp(type, ":") != 0) return NO;
    method_getArgumentType(method, 2, type, sizeof(type));
    return strcmp(type, argument) == 0;
}

@interface PCLiveScrollBridge : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UIViewController *controller;
@property(nonatomic, weak) UIView *root;
@property(nonatomic, strong) UIPanGestureRecognizer *pan;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL fired;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
@end

static BOOL PCLiveScrollVisible(UIView *view) {
    if (view == nil) return NO;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01 || !ancestor.userInteractionEnabled) return NO;
    }
    UIWindow *window = view.window;
    return window != nil && !window.hidden && window.alpha > 0.01;
}

static BOOL PCLiveScrollHorizontalChild(UIScrollView *scrollView) {
    if (!scrollView.scrollEnabled) return NO;
    if (scrollView.alwaysBounceHorizontal || scrollView.contentSize.width > scrollView.bounds.size.width + 1) return YES;
    if ([scrollView isKindOfClass:UICollectionView.class]) {
        UICollectionViewLayout *layout = ((UICollectionView *)scrollView).collectionViewLayout;
        if ([layout isKindOfClass:UICollectionViewFlowLayout.class] &&
            ((UICollectionViewFlowLayout *)layout).scrollDirection == UICollectionViewScrollDirectionHorizontal) return YES;
    }
    return NO;
}

static UITextField *PCLiveScrollDecorativeField(UIView *root) {
    const char *name = class_getName(object_getClass(root));
    if (strcmp(name, "mars_ios_base.HeeeNoScreenShotView") != 0 &&
        strcmp(name, "_TtC13mars_ios_base20HeeeNoScreenShotView") != 0) return nil;
    Ivar fieldIvar = class_getInstanceVariable(object_getClass(root), "textField");
    Ivar clearIvar = class_getInstanceVariable(object_getClass(root), "clearView");
    if (fieldIvar == NULL || clearIvar == NULL) return nil;
    id field = object_getIvar(root, fieldIvar);
    id clearView = object_getIvar(root, clearIvar);
    if (![field isKindOfClass:UITextField.class] || ![clearView isKindOfClass:UIView.class] ||
        field == clearView || ![field isDescendantOfView:root] || ![clearView isDescendantOfView:field]) return nil;
    return field;
}

@implementation PCLiveScrollBridge
- (BOOL)validContextForPan:(UIPanGestureRecognizer *)pan {
    UIViewController *controller = self.controller;
    UIView *root = self.root;
    if (pan != self.pan || !pan.enabled || pan.view != root || pan.numberOfTouches > 1 ||
        controller == nil || object_getClass(controller) != PCLiveScrollTarget ||
        controller.viewIfLoaded != root || !PCLiveScrollVisible(root)) return NO;
    for (UIViewController *ancestor = controller; ancestor != nil; ancestor = ancestor.parentViewController) {
        if (ancestor.presentedViewController != nil) return NO;
    }
    return PCLiveScrollMethodMatches(class_getInstanceMethod(object_getClass(controller),
        NSSelectorFromString(@"handleSwipe:")), "v", "@");
}

- (UISwipeGestureRecognizer *)swipeForTranslation:(CGFloat)x {
    UISwipeGestureRecognizerDirection direction = x < 0 ? UISwipeGestureRecognizerDirectionLeft : UISwipeGestureRecognizerDirectionRight;
    UISwipeGestureRecognizer *selected = nil;
    NSUInteger matches = 0;
    for (UIGestureRecognizer *gesture in self.root.gestureRecognizers) {
        if (![gesture isKindOfClass:UISwipeGestureRecognizer.class] || gesture.view != self.root) continue;
        UISwipeGestureRecognizer *swipe = (UISwipeGestureRecognizer *)gesture;
        if (swipe.numberOfTouchesRequired == 1 && swipe.direction == direction) {
            selected = swipe;
            matches++;
        }
    }
    return matches == 1 && selected.enabled ? selected : nil;
}

- (BOOL)allowsHitView:(UIView *)hit {
    UIView *root = self.root;
    if (hit == nil || ![hit isDescendantOfView:root]) return NO;
    UITextField *decorativeField = PCLiveScrollDecorativeField(root);
    for (UIView *view = hit; view != root; view = view.superview) {
        if (([view isKindOfClass:UIControl.class] && view != decorativeField) ||
            [view isKindOfClass:UITextView.class]) return NO;
        if ([view isKindOfClass:UIScrollView.class] && PCLiveScrollHorizontalChild((UIScrollView *)view)) return NO;
    }
    return YES;
}

- (BOOL)locationAllowsPan:(UIPanGestureRecognizer *)pan {
    UIView *root = self.root;
    CGPoint point = [pan locationInView:root];
    if (![root pointInside:point withEvent:nil]) return NO;
    UIWindow *window = root.window;
    UIView *hit = [window hitTest:[root convertPoint:point toView:window] withEvent:nil];
    return [self allowsHitView:hit];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    // Catalyst can translate a pressed mouse drag to one direct touch. Check
    // its initial target too, before the pointer can leave a child control.
    return recognizer == self.pan && [self validContextForPan:self.pan] && [self allowsHitView:touch.view];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != self.pan || ![self validContextForPan:self.pan] || ![self locationAllowsPan:self.pan]) return NO;
    CGPoint movement = [self.pan translationInView:self.root];
    if (MAX(fabs(movement.x), fabs(movement.y)) < 3) {
        movement = [self.pan velocityInView:self.root];
        if (MAX(fabs(movement.x), fabs(movement.y)) < 30) return NO;
    }
    if (fabs(movement.x) < 3 || fabs(movement.x) <= fabs(movement.y) * 1.25 ||
        [self swipeForTranslation:movement.x] == nil) return NO;
    self.active = YES;
    self.fired = NO;
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)other;
    return recognizer == self.pan;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (![self validContextForPan:pan]) { self.active = NO; return; }
    UIGestureRecognizerState state = pan.state;
    if (state == UIGestureRecognizerStateBegan) {
        self.active = YES;
        self.fired = NO;
    } else if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        self.active = NO;
        return;
    } else if (state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded) {
        return;
    }
    if (self.active && !self.fired && [self locationAllowsPan:pan]) {
        CGPoint movement = [pan translationInView:self.root];
        if (fabs(movement.x) >= 36 && fabs(movement.x) > fabs(movement.y) * 1.25) {
            UISwipeGestureRecognizer *swipe = [self swipeForTranslation:movement.x];
            if (swipe != nil) {
                self.fired = YES;
                // The existing action reads direction and retains its own UI
                // guards. Pass the original object without changing its state.
                ((void (*)(id, SEL, UISwipeGestureRecognizer *))objc_msgSend)(self.controller,
                    NSSelectorFromString(@"handleSwipe:"), swipe);
            }
        }
    }
    if (state == UIGestureRecognizerStateEnded) self.active = NO;
}
@end

static void PCLivePrepareScroll(UIViewController *controller) {
    if (object_getClass(controller) != PCLiveScrollTarget) return;
    UIView *root = controller.viewIfLoaded;
    if (root == nil || objc_getAssociatedObject(root, &PCLiveScrollBridgeKey) != nil) return;
    PCLiveScrollBridge *bridge = [PCLiveScrollBridge new];
    bridge.controller = controller;
    bridge.root = root;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:bridge action:@selector(handlePan:)];
    pan.allowedScrollTypesMask = UIScrollTypeMaskAll;
    // Keep UIKit's touch-type defaults for Catalyst's mouse-as-touch bridge.
    // Indirect scrolls report zero touches; pressed pointer drags report one.
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = NO;
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    pan.delegate = bridge;
    bridge.pan = pan;
    objc_setAssociatedObject(root, &PCLiveScrollBridgeKey, bridge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [root addGestureRecognizer:pan];
    if (!PCLiveScrollLogged) {
        PCLiveScrollLogged = YES;
        NSLog(@"[PlayCover] Live horizontal input compatibility loaded");
    }
}

static void PCLiveScrollAppear(UIViewController *controller, SEL selector, BOOL animated) {
    PCLiveScrollOriginalAppear(controller, selector, animated);
    BOOL exact = object_getClass(controller) == PCLiveScrollTarget;
    if (PCLiveScrollLastAppearExact != exact) {
        PCLiveScrollLastAppearExact = exact;
        NSLog(@"[PlayCover] Live scroll appear exact=%d", exact ? 1 : 0);
    }
    PCLivePrepareScroll(controller);
}

static BOOL PCInstallLiveScroll(Class target) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] || target == Nil) return NO;
    const char *name = class_getName(target);
    if (strcmp(name, PCLiveScrollMangledName) != 0 && strcmp(name, PCLiveScrollSwiftName.UTF8String) != 0) return NO;
    Class ancestor = target;
    Class controllerClass = objc_getClass("UIViewController");
    while (ancestor != Nil && ancestor != controllerClass) ancestor = class_getSuperclass(ancestor);
    if (controllerClass == Nil || ancestor == Nil) return NO;
    @synchronized(target) {
        if (PCLiveScrollInstalled) return target == PCLiveScrollTarget;
        SEL selector = @selector(viewDidAppear:);
        Method appear = class_getInstanceMethod(target, selector);
        Method action = class_getInstanceMethod(target, NSSelectorFromString(@"handleSwipe:"));
        if (!PCLiveScrollMethodMatches(appear, "v", "B") || !PCLiveScrollMethodMatches(action, "v", "@")) return NO;
        PCLiveScrollTarget = target;
        PCLiveScrollOriginalAppear = (void *)method_getImplementation(appear);
        if (!class_addMethod(target, selector, (IMP)PCLiveScrollAppear, method_getTypeEncoding(appear))) {
            class_replaceMethod(target, selector, (IMP)PCLiveScrollAppear, method_getTypeEncoding(appear));
        }
        PCLiveScrollInstalled = YES;
        return YES;
    }
}

static void PCLiveRetryScrollInstall(void) {
    Class target = objc_getClass(PCLiveScrollMangledName);
    if (target == Nil) target = NSClassFromString(PCLiveScrollSwiftName);
    BOOL signature = target != Nil &&
        PCLiveScrollMethodMatches(class_getInstanceMethod(target, @selector(viewDidAppear:)), "v", "B") &&
        PCLiveScrollMethodMatches(class_getInstanceMethod(target, NSSelectorFromString(@"handleSwipe:")), "v", "@");
    BOOL installed = PCInstallLiveScroll(target);
    NSInteger status = (target != Nil ? 1 : 0) | (signature ? 2 : 0) | (installed ? 4 : 0);
    if (status != PCLiveScrollLastInstallStatus) {
        PCLiveScrollLastInstallStatus = status;
        NSLog(@"[PlayCover] Live scroll installation found=%d signature=%d installed=%d",
              target != Nil ? 1 : 0, signature ? 1 : 0, installed ? 1 : 0);
    }
}

@interface PCClapperLiveScroll : NSObject
@end
@implementation PCClapperLiveScroll
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCLiveScrollObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                    PCLiveRetryScrollInstall();
                }];
            [PCLiveScrollObservers addObject:observer];
        }
        PCLiveRetryScrollInstall();
    }
}
@end
