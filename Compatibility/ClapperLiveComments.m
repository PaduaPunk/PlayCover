// SPDX-License-Identifier: GPL-3.0-or-later
// The phone composer dismisses itself from hitTest, including passive Catalyst
// pointer queries. Preserve its touch behavior and support physical-keyboard
// focus without depending on the software keyboard's appearance notification.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

static const char *PCCommentsMangledName = "_TtC7Clapper15TRLiveInputView";
static NSString *const PCCommentsSwiftName = @"Clapper.TRLiveInputView";
static Class PCCommentsTarget;
static UIView *(*PCCommentsOriginalHitTest)(UIView *, SEL, CGPoint, UIEvent *);
static UIView *(*PCCommentsSuperHitTest)(UIView *, SEL, CGPoint, UIEvent *);
static BOOL PCCommentsInstalled;
static BOOL PCCommentsLoggedFocus;
static BOOL PCCommentsSoftwareKeyboardVisible;
static Ivar PCCommentsBackgroundIvar;
static NSMutableArray *PCCommentsObservers;

static BOOL PCCommentsApp(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}

static UIView *PCCommentsHitTest(UIView *view, SEL selector, CGPoint point, UIEvent *event) {
    // Early hit testing can receive a touch event with an empty allTouches set.
    // Its type is sufficient; never change the app's active-touch dismissal.
    if (event != nil && event.type == UIEventTypeTouches) {
        return PCCommentsOriginalHitTest(view, selector, point, event);
    }
    return PCCommentsSuperHitTest(view, selector, point, event);
}

static BOOL PCCommentsHitTestMethod(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 4) return NO;
    char type[96] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type));
    if (strcmp(type, ":") != 0) return NO;
    method_getArgumentType(method, 2, type, sizeof(type));
    if (strcmp(type, @encode(CGPoint)) != 0) return NO;
    method_getArgumentType(method, 3, type, sizeof(type));
    return strcmp(type, "@") == 0;
}

static BOOL PCInstallLiveComments(Class target) {
    if (!PCCommentsApp() || target == Nil) return NO;
    const char *name = class_getName(target);
    if (strcmp(name, PCCommentsMangledName) != 0 && strcmp(name, PCCommentsSwiftName.UTF8String) != 0) return NO;
    // The inspected composer directly subclasses UIView. Fail closed if an
    // updated app changes that relationship instead of skipping new behavior.
    if (class_getSuperclass(target) != UIView.class) return NO;
    @synchronized(target) {
        if (PCCommentsInstalled) return target == PCCommentsTarget;
        SEL selector = @selector(hitTest:withEvent:);
        Method original = class_getInstanceMethod(target, selector);
        Method superclass = class_getInstanceMethod(UIView.class, selector);
        if (!PCCommentsHitTestMethod(original) || !PCCommentsHitTestMethod(superclass)) return NO;
        IMP originalImplementation = method_getImplementation(original);
        IMP superImplementation = method_getImplementation(superclass);
        if (originalImplementation == (IMP)PCCommentsHitTest || superImplementation == NULL) return NO;
        PCCommentsOriginalHitTest = (void *)originalImplementation;
        PCCommentsSuperHitTest = (void *)superImplementation;
        PCCommentsTarget = target;
        PCCommentsBackgroundIvar = class_getInstanceVariable(target, "bgView");
        if (!class_addMethod(target, selector, (IMP)PCCommentsHitTest, method_getTypeEncoding(original))) {
            class_replaceMethod(target, selector, (IMP)PCCommentsHitTest, method_getTypeEncoding(original));
        }
        PCCommentsInstalled = YES;
        NSLog(@"[PlayCover] Live comments compatibility loaded");
        NSLog(@"[PlayCover] Live comments physical keyboard compatibility ready");
        return YES;
    }
}

static void PCCommentsRetryInstall(void) {
    Class target = objc_getClass(PCCommentsMangledName);
    if (target == Nil) target = NSClassFromString(PCCommentsSwiftName);
    PCInstallLiveComments(target);
}

static UIView *PCCommentsComposerForTextView(UITextView *textView) {
    UIView *composer = textView.superview;
    while (composer != nil && object_getClass(composer) != PCCommentsTarget) composer = composer.superview;
    return composer;
}

static void PCCommentsObserveKeyboard(NSNotification *notification) {
    if (!PCCommentsApp()) return;
    if ([notification.name isEqualToString:UIKeyboardWillHideNotification]) {
        PCCommentsSoftwareKeyboardVisible = NO;
        return;
    }
    if (![notification.name isEqualToString:UIKeyboardWillShowNotification]) return;
    id value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    // An incomplete software-keyboard notification is ambiguous: let the app
    // retain its layout rather than applying a physical-keyboard adjustment.
    if (![value isKindOfClass:NSValue.class] || strcmp([value objCType], @encode(CGRect)) != 0) {
        PCCommentsSoftwareKeyboardVisible = YES;
        return;
    }
    CGFloat height = CGRectGetHeight([value CGRectValue]);
    PCCommentsSoftwareKeyboardVisible = !isfinite(height) || height > 1.0;
}

static void PCCommentsFitPhysicalKeyboard(UIView *composer, UITextView *textView) {
    if (PCCommentsSoftwareKeyboardVisible || PCCommentsBackgroundIvar == NULL ||
        object_getClass(composer) != PCCommentsTarget || !textView.isFirstResponder) return;
    id backgroundObject = object_getIvar(composer, PCCommentsBackgroundIvar);
    if (![backgroundObject isKindOfClass:UIView.class]) return;
    UIView *background = backgroundObject;
    if (background == composer || background.superview != composer ||
        ![textView isDescendantOfView:background] ||
        !CGAffineTransformIsIdentity(background.transform)) return;
    [composer layoutIfNeeded];
    CGRect frame = background.frame;
    CGFloat height = CGRectGetHeight(frame);
    CGRect bounds = composer.bounds;
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y) || !isfinite(frame.size.width) ||
        !isfinite(height) || frame.size.width <= 0 || height <= 0 ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width <= 0 || bounds.size.height < height || CGRectIntersectsRect(frame, bounds)) return;

    NSLayoutConstraint *anchor = nil;
    CGFloat newConstant = 0;
    for (NSLayoutConstraint *constraint in composer.constraints) {
        if (!constraint.active || constraint.relation != NSLayoutRelationEqual || constraint.multiplier != 1.0) continue;
        BOOL forward = constraint.firstItem == background && constraint.firstAttribute == NSLayoutAttributeTop &&
            constraint.secondItem == composer && constraint.secondAttribute == NSLayoutAttributeBottom;
        BOOL reverse = constraint.firstItem == composer && constraint.firstAttribute == NSLayoutAttributeBottom &&
            constraint.secondItem == background && constraint.secondAttribute == NSLayoutAttributeTop;
        if (!forward && !reverse) continue;
        if (anchor != nil) return;
        anchor = constraint;
        newConstant = forward ? -height : height;
    }
    if (anchor == nil) return;
    anchor.constant = newConstant;
    [composer setNeedsLayout];
    [composer layoutIfNeeded];
    NSLog(@"[PlayCover] Live comments physical keyboard layout adapted y=%.1f height=%.1f",
        background.frame.origin.y, background.frame.size.height);
}

static void PCCommentsDidBeginEditing(NSNotification *notification) {
    if (!PCCommentsApp() || !PCCommentsInstalled || ![notification.object isKindOfClass:UITextView.class]) return;
    UITextView *textView = notification.object;
    if (!textView.isFirstResponder) return;
    UIView *composer = PCCommentsComposerForTextView(textView);
    if (composer == nil) return;
    BOOL changed = composer.hidden || composer.alpha != 1.0;
    composer.hidden = NO;
    composer.alpha = 1.0;
    PCCommentsFitPhysicalKeyboard(composer, textView);
    if (changed && !PCCommentsLoggedFocus) {
        PCCommentsLoggedFocus = YES;
        NSLog(@"[PlayCover] Live comments focus compatibility applied");
    }
}

static BOOL PCCommentsHasFirstResponder(UIView *composer) {
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:composer];
    while (pending.count != 0) {
        UIView *view = pending.lastObject;
        [pending removeLastObject];
        if (view.isFirstResponder) return YES;
        [pending addObjectsFromArray:view.subviews];
    }
    return NO;
}

static void PCCommentsDidEndEditing(NSNotification *notification) {
    if (!PCCommentsApp() || !PCCommentsInstalled || ![notification.object isKindOfClass:UITextView.class]) return;
    UIView *composer = PCCommentsComposerForTextView(notification.object);
    if (composer == nil) return;
    __weak UIView *weakComposer = composer;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakComposer;
        if (current == nil || object_getClass(current) != PCCommentsTarget ||
            PCCommentsSoftwareKeyboardVisible || PCCommentsHasFirstResponder(current)) return;
        current.hidden = YES;
        current.alpha = 0;
    });
}

@interface PCClapperLiveComments : NSObject
@end

@implementation PCClapperLiveComments
+ (void)load {
    @autoreleasepool {
        if (!PCCommentsApp()) return;
        PCCommentsObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                    PCCommentsRetryInstall();
                }];
            [PCCommentsObservers addObject:observer];
        }
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidBeginEditingNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                PCCommentsDidBeginEditing(notification);
            }];
        [PCCommentsObservers addObject:observer];
        observer = [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidEndEditingNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                PCCommentsDidEndEditing(notification);
            }];
        [PCCommentsObservers addObject:observer];
        for (NSNotificationName name in @[UIKeyboardWillShowNotification, UIKeyboardWillHideNotification]) {
            observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    PCCommentsObserveKeyboard(notification);
                }];
            [PCCommentsObservers addObject:observer];
        }
        PCCommentsRetryInstall();
    }
}
@end
