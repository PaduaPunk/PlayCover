// SPDX-License-Identifier: GPL-3.0-or-later
// The Live screenshot container uses an empty, nonediting text field as its
// video host. Keep the existing Live content group outside that private text
// canvas using public UIView routing. Keep that decorative field capturable
// even when a delayed room-policy update tries to secure it again.
// Credential fields and actual child text inputs keep their own secure modes.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <dlfcn.h>
#import <string.h>
#import <math.h>

@interface PCLiveInputCanvasState : NSObject
@property(nonatomic, weak) UITextField *field;
@property(nonatomic, weak) UIView *clearView;
@property(nonatomic, weak) UIView *canvas;
@property(nonatomic) BOOL lifted;
@property(nonatomic) CGRect originalFrame, originalBounds;
@property(nonatomic) CGPoint originalCenter;
@property(nonatomic) UIViewAutoresizing originalAutoresizing;
@property(nonatomic) BOOL originalTranslates;
@property(nonatomic, strong) NSArray<NSLayoutConstraint *> *originalConstraints;
@end
@implementation PCLiveInputCanvasState @end

@interface PCLiveInputCaptureState : NSObject
@property(nonatomic, weak) UITextField *field;
@property(nonatomic, weak) UIView *wrapper;
@property(nonatomic) BOOL requestedSecure;
@property(nonatomic) BOOL diagnosticObserved;
@property(nonatomic) BOOL diagnosticSecure;
@end
@implementation PCLiveInputCaptureState @end

static const char *PCLiveInputMangledName = "_TtC13mars_ios_base20HeeeNoScreenShotView";
static NSString *const PCLiveInputSwiftName = @"mars_ios_base.HeeeNoScreenShotView";
static Class PCLiveInputTarget;
static Ivar PCLiveInputFieldIvar;
static Ivar PCLiveInputClearIvar;
static void (*PCLiveInputOriginalLayout)(id, SEL);
static void (*PCLiveInputOriginalMove)(id, SEL);
static void (*PCLiveInputOriginalSuperview)(id, SEL);
static void (*PCLiveInputBaseAddSubview)(id, SEL, UIView *);
static UIView *(*PCLiveInputOriginalHitTest)(UIView *, SEL, CGPoint, UIEvent *);
static void (*PCLiveInputOriginalSecure)(UITextField *, SEL, BOOL);
static NSMutableArray *PCLiveInputObservers;
static BOOL PCLiveInputInstalled;
static BOOL PCLiveInputLoggedApplied;
static BOOL PCLiveInputLoggedCanvas;
static NSInteger PCLiveInputLastInstallStatus = -1;
static char PCLiveInputCanvasKey;
static char PCLiveInputCaptureKey;
static _Thread_local BOOL PCLiveInputAdjusting;
static void PCLivePrepareDecorativeInput(UIView *wrapper);

static BOOL PCLiveInputPreserveNativeSecureField(void) {
    id enabled = [NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverPreserveNativeLiveSecureField"];
    return [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

static void PCLiveInputObserveSecureRequest(PCLiveInputCaptureState *state, BOOL nativeSetter) {
    id enabled = [NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    if (state == nil || ![enabled isKindOfClass:NSNumber.class] || ![enabled boolValue]) return;
    BOOL changed = !state.diagnosticObserved || state.diagnosticSecure != state.requestedSecure;
    if (changed) {
        state.diagnosticObserved = YES;
        state.diagnosticSecure = state.requestedSecure;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API nativeSecureRequested=%{public}d actualSecure=%{public}d captured=%{public}d",
            state.requestedSecure, state.field.secureTextEntry, UIScreen.mainScreen.isCaptured);
    }
    if (!changed && !nativeSetter) return;
    // Optional exported bridge; no undefined symbol or weak interposition is
    // required in standalone fixtures. Retry lookup if the module loads later.
    void (*observePolicy)(UIView *) = (void *)dlsym(RTLD_DEFAULT, "PCCaptureObserveNativeLivePolicy");
    if (observePolicy != NULL) observePolicy(state.wrapper);
}

static BOOL PCLiveInputHasLiveOwner(UIView *wrapper) {
    UIResponder *responder = wrapper;
    for (NSUInteger depth = 0; responder != nil && depth < 64; depth++, responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        const char *name = class_getName(object_getClass(responder));
        // Use the actual owning controller. A profile, DM or login controller
        // embedded/presented over a Live must retain its own rendering policy.
        return strcmp(name, "Clapper.TRLiveRoomViewController") == 0 ||
            strcmp(name, "_TtC7Clapper24TRLiveRoomViewController") == 0 ||
            strcmp(name, "Clapper.TRVideoLiveRoomController") == 0 ||
            strcmp(name, "_TtC7Clapper25TRVideoLiveRoomController") == 0;
    }
    return NO;
}

static BOOL PCLiveInputDecorativeHost(UITextField *field, UIView *expectedWrapper) {
    if (!NSThread.isMainThread || ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] ||
        PCLiveInputTarget == Nil || object_getClass(field) != UITextField.class ||
        PCLiveInputFieldIvar == NULL || PCLiveInputClearIvar == NULL) return NO;
    id wrapper = field.delegate;
    if (object_getClass(wrapper) != PCLiveInputTarget || (expectedWrapper != nil && wrapper != expectedWrapper) ||
        object_getIvar(wrapper, PCLiveInputFieldIvar) != field || field.isFirstResponder || field.text.length != 0 ||
        !PCLiveInputHasLiveOwner(wrapper)) return NO;
    id clearView = object_getIvar(wrapper, PCLiveInputClearIvar);
    if (![clearView isKindOfClass:UIView.class] || clearView == field || ![field isDescendantOfView:wrapper]) return NO;
    PCLiveInputCanvasState *state = objc_getAssociatedObject(wrapper, &PCLiveInputCanvasKey);
    if (state != nil && (state.field != field || state.clearView != clearView)) return NO;
    if (state.lifted) return [clearView superview] == wrapper;
    return [clearView isDescendantOfView:field];
}

static void PCLiveInputForgetCapture(PCLiveInputCaptureState *state) {
    if (state == nil) return;
    if (objc_getAssociatedObject(state.field, &PCLiveInputCaptureKey) == state)
        objc_setAssociatedObject(state.field, &PCLiveInputCaptureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (objc_getAssociatedObject(state.wrapper, &PCLiveInputCaptureKey) == state)
        objc_setAssociatedObject(state.wrapper, &PCLiveInputCaptureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void PCLiveInputRestoreCapture(PCLiveInputCaptureState *state) {
    if (state == nil) return;
    UITextField *field = state.field;
    PCLiveInputForgetCapture(state);
    if (field != nil) PCLiveInputOriginalSecure(field, @selector(setSecureTextEntry:), state.requestedSecure);
}

static PCLiveInputCaptureState *PCLiveInputPrepareCapture(UIView *wrapper, UITextField *field) {
    PCLiveInputCaptureState *state = objc_getAssociatedObject(wrapper, &PCLiveInputCaptureKey);
    BOOL decorative = PCLiveInputDecorativeHost(field, wrapper);
    if (state != nil && (state.field != field || !decorative)) {
        PCLiveInputRestoreCapture(state);
        state = nil;
    }
    if (!decorative) return nil;
    if (state == nil) {
        state = [PCLiveInputCaptureState new];
        state.field = field;
        state.wrapper = wrapper;
        state.requestedSecure = field.secureTextEntry;
        objc_setAssociatedObject(wrapper, &PCLiveInputCaptureKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(field, &PCLiveInputCaptureKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Keep the remembered native request independent from the canvas A/B mode.
    // The opt-in experiment forwards that request; the default stays capturable.
    BOOL actualSecure = PCLiveInputPreserveNativeSecureField() ? state.requestedSecure : NO;
    if (field.secureTextEntry != actualSecure)
        PCLiveInputOriginalSecure(field, @selector(setSecureTextEntry:), actualSecure);
    PCLiveInputObserveSecureRequest(state, NO);
    return state;
}

static void PCLiveInputSetSecure(UITextField *field, SEL selector, BOOL secure) {
    if (PCLiveInputDecorativeHost(field, nil)) {
        PCLiveInputCaptureState *state = PCLiveInputPrepareCapture((UIView *)field.delegate, field);
        state.requestedSecure = secure;
        PCLiveInputOriginalSecure(field, selector, PCLiveInputPreserveNativeSecureField() ? secure : NO);
        PCLiveInputObserveSecureRequest(state, YES);
        return;
    }
    // A field that becomes a real input or leaves Live immediately resumes its
    // native behavior. Do not later restore an older request over this setter.
    PCLiveInputForgetCapture(objc_getAssociatedObject(field, &PCLiveInputCaptureKey));
    PCLiveInputOriginalSecure(field, selector, secure);
}

static UIView *PCLiveInputConstraintView(id item) {
    if ([item isKindOfClass:UIView.class]) return item;
    if ([item isKindOfClass:UILayoutGuide.class]) return [(UILayoutGuide *)item owningView];
    return nil;
}

static BOOL PCLiveInputFiniteRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) && isfinite(rect.size.width) &&
        isfinite(rect.size.height) && rect.size.width > 0 && rect.size.height > 0;
}

static void PCLiveInputRestoreCanvas(UIView *wrapper, UITextField *field, UIView *clearView, PCLiveInputCanvasState *state) {
    UIView *canvas = state.canvas;
    if (!state.lifted || state.field != field || state.clearView != clearView ||
        canvas == nil || canvas == field || ![canvas isDescendantOfView:field] || ![field isDescendantOfView:wrapper]) return;
    if (clearView.superview != wrapper && clearView.superview != canvas) return;
    if (clearView.superview == wrapper) PCLiveInputBaseAddSubview(canvas, @selector(addSubview:), clearView);
    clearView.autoresizingMask = state.originalAutoresizing;
    clearView.translatesAutoresizingMaskIntoConstraints = state.originalTranslates;
    if (CGAffineTransformIsIdentity(clearView.transform)) clearView.frame = state.originalFrame;
    else { clearView.bounds = state.originalBounds; clearView.center = state.originalCenter; }
    NSMutableArray<NSLayoutConstraint *> *restorable = [NSMutableArray new];
    for (NSLayoutConstraint *constraint in state.originalConstraints) {
        UIView *other = PCLiveInputConstraintView(constraint.firstItem == clearView ? constraint.secondItem : constraint.firstItem);
        if (other != nil && [clearView isDescendantOfView:other]) [restorable addObject:constraint];
    }
    [NSLayoutConstraint activateConstraints:restorable];
    state.originalConstraints = nil;
    state.lifted = NO;
    [wrapper setNeedsLayout];
}

static void PCLiveInputPrepareCanvas(UIView *wrapper, UITextField *field, UIView *clearView) {
    PCLiveInputCanvasState *state = objc_getAssociatedObject(wrapper, &PCLiveInputCanvasKey);
    // Replacing either native ivar invalidates our ownership proof. Never move
    // an old or unrelated subtree based on an association from another host.
    if (state != nil && (state.field != field || state.clearView != clearView)) return;
    // Control the content hierarchy independently from the secure-field A/B.
    id nativeCanvas = [NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverKeepNativeLiveCanvas"];
    if ([nativeCanvas isKindOfClass:NSNumber.class] && [nativeCanvas boolValue]) {
        PCLiveInputRestoreCanvas(wrapper, field, clearView, state);
        return;
    }
    if (state.lifted && clearView.superview != wrapper) PCLiveInputRestoreCanvas(wrapper, field, clearView, state);
    if (!PCLiveInputDecorativeHost(field, wrapper)) {
        PCLiveInputRestoreCanvas(wrapper, field, clearView, state);
        return;
    }
    if (!PCLiveInputFiniteRect(wrapper.bounds) || !CGAffineTransformIsIdentity(clearView.transform)) return;
    if (state.lifted) {
        if (clearView.superview == wrapper) {
            clearView.frame = wrapper.bounds;
            clearView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            if (wrapper.subviews.lastObject != clearView) [wrapper bringSubviewToFront:clearView];
        }
        return;
    }
    UIView *canvas = clearView.superview;
    if (canvas == nil || canvas == field || ![clearView isDescendantOfView:field] || clearView.window != wrapper.window) return;
    NSMutableSet<UIView *> *oldAncestors = [NSMutableSet new];
    for (UIView *ancestor = canvas; ancestor != nil && ancestor != wrapper; ancestor = ancestor.superview) {
        if (!CGAffineTransformIsIdentity(ancestor.transform) || ancestor.hidden || ancestor.alpha < 0.99) return;
        [oldAncestors addObject:ancestor];
    }
    if (![oldAncestors containsObject:field]) return;
    NSMutableArray<NSLayoutConstraint *> *anchors = [NSMutableArray new];
    BOOL otherClearConstraint = NO;
    for (UIView *owner = clearView; owner != nil; owner = owner.superview) {
        for (NSLayoutConstraint *constraint in owner.constraints) {
            if (!constraint.active) continue;
            BOOL firstClear = constraint.firstItem == clearView, secondClear = constraint.secondItem == clearView;
            UIView *first = PCLiveInputConstraintView(constraint.firstItem), *second = PCLiveInputConstraintView(constraint.secondItem);
            if (firstClear || secondClear) {
                UIView *other = firstClear ? second : first;
                if (other != nil && [oldAncestors containsObject:other]) [anchors addObject:constraint];
                else if (other == nil || [other isDescendantOfView:clearView]) otherClearConstraint = YES;
                else return;
            } else if ((first != nil && second != nil && [first isDescendantOfView:clearView] && ![second isDescendantOfView:clearView]) ||
                       (second != nil && first != nil && [second isDescendantOfView:clearView] && ![first isDescendantOfView:clearView])) {
                // An unknown constraint crosses a child-media boundary. Keep
                // every view and constraint in place rather than rewriting it.
                return;
            }
        }
        if (owner == wrapper) break;
    }
    if (state == nil) {
        state = [PCLiveInputCanvasState new]; state.field = field; state.clearView = clearView;
        objc_setAssociatedObject(wrapper, &PCLiveInputCanvasKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.canvas = canvas; state.originalFrame = clearView.frame; state.originalBounds = clearView.bounds;
    state.originalCenter = clearView.center; state.originalAutoresizing = clearView.autoresizingMask;
    state.originalTranslates = clearView.translatesAutoresizingMaskIntoConstraints; state.originalConstraints = anchors;
    [NSLayoutConstraint deactivateConstraints:anchors];
    state.lifted = YES;
    // HeeeNoScreenShotView overrides addSubview to route content back into its
    // stored clearView. Call UIView's public implementation for this group only.
    PCLiveInputBaseAddSubview(wrapper, @selector(addSubview:), clearView);
    if (!otherClearConstraint) clearView.translatesAutoresizingMaskIntoConstraints = YES;
    clearView.frame = wrapper.bounds;
    clearView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (!PCLiveInputLoggedCanvas) {
        PCLiveInputLoggedCanvas = YES;
        NSLog(@"[PlayCover] Desktop Live canvas compatibility applied");
    }
}

static void PCLivePrepareDecorativeInput(UIView *wrapper) {
    if (!NSThread.isMainThread || PCLiveInputAdjusting || object_getClass(wrapper) != PCLiveInputTarget ||
        PCLiveInputFieldIvar == NULL || PCLiveInputClearIvar == NULL) return;
    id fieldObject = object_getIvar(wrapper, PCLiveInputFieldIvar);
    id clearObject = object_getIvar(wrapper, PCLiveInputClearIvar);
    if (![fieldObject isKindOfClass:UITextField.class] || ![clearObject isKindOfClass:UIView.class]) {
        PCLiveInputRestoreCapture(objc_getAssociatedObject(wrapper, &PCLiveInputCaptureKey));
        return;
    }
    UITextField *field = fieldObject;
    UIView *clearView = clearObject;
    if (field == clearView || ![field isDescendantOfView:wrapper]) {
        PCLiveInputRestoreCapture(objc_getAssociatedObject(wrapper, &PCLiveInputCaptureKey));
        return;
    }

    PCLiveInputAdjusting = YES;
    PCLiveInputPrepareCanvas(wrapper, field, clearView);
    PCLiveInputPrepareCapture(wrapper, field);
    BOOL changed = NO;
    for (UIGestureRecognizer *gesture in [field.gestureRecognizers copy]) {
        // Descendant controls, text inputs, scrolling views, and the wrapper
        // retain every gesture they own. The field remains interactive.
        if (gesture.view == field && gesture.enabled) {
            gesture.enabled = NO;
            changed = YES;
        }
    }
    PCLiveInputAdjusting = NO;
    if (changed && !PCLiveInputLoggedApplied) {
        PCLiveInputLoggedApplied = YES;
        NSLog(@"[PlayCover] Live decorative input compatibility applied");
    }
}

static void PCLiveInputLayout(UIView *wrapper, SEL selector) {
    PCLiveInputOriginalLayout(wrapper, selector);
    PCLivePrepareDecorativeInput(wrapper);
}

static void PCLiveInputMove(UIView *wrapper, SEL selector) {
    PCLiveInputOriginalMove(wrapper, selector);
    PCLivePrepareDecorativeInput(wrapper);
}

static void PCLiveInputSuperview(UIView *wrapper, SEL selector) {
    PCLiveInputOriginalSuperview(wrapper, selector);
    PCLivePrepareDecorativeInput(wrapper);
}

static UIView *PCLiveInputHitTest(UIView *wrapper, SEL selector, CGPoint point, UIEvent *event) {
    // UIKit can add or reactivate text-editing gestures when the pointer enters
    // the field, after its last layout. Yield before routing that same event.
    PCLivePrepareDecorativeInput(wrapper);
    return PCLiveInputOriginalHitTest(wrapper, selector, point, event);
}

static BOOL PCLiveInputHitMethod(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 4) return NO;
    char type[96] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 2, type, sizeof(type));
    if (strcmp(type, @encode(CGPoint)) != 0) return NO;
    method_getArgumentType(method, 3, type, sizeof(type));
    return strcmp(type, "@") == 0;
}

static BOOL PCLiveInputVoidMethod(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 2) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "v") != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type));
    return strcmp(type, ":") == 0;
}

static BOOL PCLiveInputAddMethod(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 3) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type)); if (strcmp(type, "v") != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type)); if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type)); if (strcmp(type, ":") != 0) return NO;
    method_getArgumentType(method, 2, type, sizeof(type)); return strcmp(type, "@") == 0;
}

static BOOL PCLiveInputSecureMethod(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 3) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type)); if (strcmp(type, "v") != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type)); if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type)); if (strcmp(type, ":") != 0) return NO;
    method_getArgumentType(method, 2, type, sizeof(type)); return strcmp(type, @encode(BOOL)) == 0;
}

static BOOL PCInstallLiveInput(Class target) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] || target == Nil) return NO;
    const char *name = class_getName(target);
    if (strcmp(name, PCLiveInputMangledName) != 0 && strcmp(name, PCLiveInputSwiftName.UTF8String) != 0) return NO;
    Class ancestor = target;
    Class viewClass = objc_getClass("UIView");
    while (ancestor != Nil && ancestor != viewClass) ancestor = class_getSuperclass(ancestor);
    if (viewClass == Nil || ancestor == Nil) return NO;

    @synchronized(target) {
        // Another compatibility/diagnostic layer may wrap our methods later.
        // Reinstalling then would capture that layer and form an IMP cycle.
        if (PCLiveInputInstalled) return target == PCLiveInputTarget;
        Ivar field = class_getInstanceVariable(target, "textField");
        Ivar clearView = class_getInstanceVariable(target, "clearView");
        SEL layoutSelector = @selector(layoutSubviews);
        SEL moveSelector = @selector(didMoveToWindow);
        SEL hitSelector = @selector(hitTest:withEvent:);
        Method layout = class_getInstanceMethod(target, layoutSelector);
        Method move = class_getInstanceMethod(target, moveSelector);
        Method hit = class_getInstanceMethod(target, hitSelector);
        Method superview = class_getInstanceMethod(target, @selector(didMoveToSuperview));
        Method add = class_getInstanceMethod(UIView.class, @selector(addSubview:));
        Method secure = class_getInstanceMethod(UITextField.class, @selector(setSecureTextEntry:));
        if (field == NULL || clearView == NULL || !PCLiveInputVoidMethod(layout) ||
            !PCLiveInputVoidMethod(move) || !PCLiveInputHitMethod(hit) ||
            !PCLiveInputVoidMethod(superview) || !PCLiveInputAddMethod(add) || !PCLiveInputSecureMethod(secure)) return NO;
        PCLiveInputTarget = target;
        PCLiveInputFieldIvar = field;
        PCLiveInputClearIvar = clearView;
        PCLiveInputBaseAddSubview = (void *)method_getImplementation(add);
        PCLiveInputOriginalSecure = (void *)method_getImplementation(secure);
        class_replaceMethod(UITextField.class, @selector(setSecureTextEntry:),
                            (IMP)PCLiveInputSetSecure, method_getTypeEncoding(secure));
        if (method_getImplementation(layout) != (IMP)PCLiveInputLayout) {
            PCLiveInputOriginalLayout = (void *)method_getImplementation(layout);
            if (!class_addMethod(target, layoutSelector, (IMP)PCLiveInputLayout, method_getTypeEncoding(layout))) {
                class_replaceMethod(target, layoutSelector, (IMP)PCLiveInputLayout, method_getTypeEncoding(layout));
            }
        }
        if (method_getImplementation(move) != (IMP)PCLiveInputMove) {
            PCLiveInputOriginalMove = (void *)method_getImplementation(move);
            if (!class_addMethod(target, moveSelector, (IMP)PCLiveInputMove, method_getTypeEncoding(move))) {
                class_replaceMethod(target, moveSelector, (IMP)PCLiveInputMove, method_getTypeEncoding(move));
            }
        }
        PCLiveInputOriginalHitTest = (void *)method_getImplementation(hit);
        if (!class_addMethod(target, hitSelector, (IMP)PCLiveInputHitTest, method_getTypeEncoding(hit))) {
            class_replaceMethod(target, hitSelector, (IMP)PCLiveInputHitTest, method_getTypeEncoding(hit));
        }
        PCLiveInputOriginalSuperview = (void *)method_getImplementation(superview);
        if (!class_addMethod(target, @selector(didMoveToSuperview), (IMP)PCLiveInputSuperview, method_getTypeEncoding(superview)))
            class_replaceMethod(target, @selector(didMoveToSuperview), (IMP)PCLiveInputSuperview, method_getTypeEncoding(superview));
        PCLiveInputInstalled = PCLiveInputOriginalLayout != NULL && PCLiveInputOriginalMove != NULL &&
                               PCLiveInputOriginalHitTest != NULL &&
                               PCLiveInputOriginalSuperview != NULL && PCLiveInputBaseAddSubview != NULL;
        return PCLiveInputInstalled;
    }
}

static void PCLiveRetryInputInstall(void) {
    Class target = objc_getClass(PCLiveInputMangledName);
    if (target == Nil) target = NSClassFromString(PCLiveInputSwiftName);
    BOOL installed = PCInstallLiveInput(target);
    NSInteger status = (target != Nil ? 1 : 0) | (installed ? 2 : 0);
    if (PCLiveInputLastInstallStatus != status) {
        PCLiveInputLastInstallStatus = status;
        NSLog(@"[PlayCover] Live input/capture installation found=%d installed=%d", target != Nil, installed);
    }
}

@interface PCClapperLiveInput : NSObject
@end

@implementation PCClapperLiveInput
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCLiveInputObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                    PCLiveRetryInputInstall();
                }];
            [PCLiveInputObservers addObject:observer];
        }
        PCLiveRetryInputInstall();
        NSLog(@"[PlayCover] Live input/capture compatibility v6 ready");
    }
}
@end
