// SPDX-License-Identifier: GPL-3.0-or-later
// Real UIKit hierarchy; events and focus state are controlled test fixtures.
#import "ClapperLiveComments.m"
#import <assert.h>

#if PC_COMMENTS_TEST_MANGLED
#define PCCommentsFixtureName "_TtC7Clapper15TRLiveInputView"
#else
#define PCCommentsFixtureName "Clapper.TRLiveInputView"
#endif

__attribute__((objc_runtime_name(PCCommentsFixtureName)))
@interface PCCommentsFixture : UIView {
@public
    UIView *bgView;
}
@property(nonatomic, strong) UIView *panel;
@property(nonatomic) NSUInteger originalCalls;
@end

@implementation PCCommentsFixture
@synthesize panel = bgView;
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    self.originalCalls++;
    if (!CGRectContainsPoint(self.panel.frame, point)) self.hidden = YES;
    return [super hitTest:point withEvent:event];
}
@end

@interface PCCommentsEvent : UIEvent
@property(nonatomic) UIEventType fixtureType;
@end
@implementation PCCommentsEvent
- (UIEventType)type { return self.fixtureType; }
- (NSSet<UITouch *> *)allTouches { return [NSSet set]; }
@end

@interface PCCommentsFocusView : UITextView
@property(nonatomic) BOOL fixtureFocused;
@end
@implementation PCCommentsFocusView
- (BOOL)isFirstResponder { return self.fixtureFocused; }
@end

static UIView *(*PCCommentsTestWrappedHook)(UIView *, SEL, CGPoint, UIEvent *);
static UIView *PCCommentsThirdPartyHitTest(UIView *view, SEL selector, CGPoint point, UIEvent *event) {
    return PCCommentsTestWrappedHook(view, selector, point, event);
}

static void PCCommentsFocusNotification(id object) {
    [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidBeginEditingNotification object:object];
}

static void PCCommentsEndNotification(id object) {
    [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidEndEditingNotification object:object];
}

static void PCCommentsDrainMainQueue(void) {
    __block BOOL completed = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ completed = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while (!completed && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    assert(completed);
}

static void PCCommentsKeyboard(BOOL visible) {
    NSNotification *notification = [NSNotification notificationWithName:visible ? UIKeyboardWillShowNotification : UIKeyboardWillHideNotification
        object:nil userInfo:visible ? @{UIKeyboardFrameEndUserInfoKey: [NSValue valueWithCGRect:CGRectMake(0, 544, 390, 300)]} : nil];
    // Exercise the production observer callback without asking UIKit to show a
    // keyboard or posting a fabricated system notification to the application.
    PCCommentsObserveKeyboard(notification);
}

int main(void) {
    @autoreleasepool {
        BOOL scoped = PCCommentsApp();
        Class target = PCCommentsFixture.class;
        IMP baseHitTest = class_getMethodImplementation(UIView.class, @selector(hitTest:withEvent:));
        assert(PCInstallLiveComments(target) == scoped);
        assert(PCInstallLiveComments(target) == scoped);
        assert(!PCInstallLiveComments(UITextView.class));
        if (scoped) {
            // A later wrapper must remain installed without cycling the IMPs.
            SEL selector = @selector(hitTest:withEvent:);
            PCCommentsTestWrappedHook = (void *)class_getMethodImplementation(target, selector);
            class_replaceMethod(target, selector, (IMP)PCCommentsThirdPartyHitTest,
                method_getTypeEncoding(class_getInstanceMethod(target, selector)));
            assert(PCInstallLiveComments(target));
            assert(class_getMethodImplementation(target, selector) == (IMP)PCCommentsThirdPartyHitTest);
        }

        PCCommentsFixture *composer = [[PCCommentsFixture alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        composer.panel = [[UIView alloc] initWithFrame:CGRectMake(0, 780, 390, 64)];
        [composer addSubview:composer.panel];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(20, 10, 40, 40);
        [composer.panel addSubview:button];
        CGPoint inside = CGPointMake(35, 805);
        CGPoint outside = CGPointMake(10, 10);
        NSArray *events = @[[NSNull null], @(UIEventTypeHover), @(UIEventTypeScroll), @(UIEventTypePresses)];
        for (id kind in events) {
            PCCommentsEvent *event = nil;
            if (kind != NSNull.null) { event = [PCCommentsEvent new]; event.fixtureType = [kind integerValue]; }
            composer.hidden = NO;
            NSUInteger before = composer.originalCalls;
            assert([composer hitTest:inside withEvent:event] == button);
            assert(composer.originalCalls == before + (scoped ? 0 : 1));
            composer.hidden = NO;
            [composer hitTest:outside withEvent:event];
            assert(composer.hidden == !scoped);
        }
        PCCommentsEvent *touch = [PCCommentsEvent new];
        touch.fixtureType = UIEventTypeTouches;
        assert(touch.allTouches.count == 0);
        composer.hidden = NO;
        NSUInteger before = composer.originalCalls;
        assert([composer hitTest:inside withEvent:touch] == button);
        assert(composer.originalCalls == before + 1);
        [composer hitTest:outside withEvent:touch];
        assert(composer.hidden);

        // Reproduce the inspected app: a 50-point panel starts wholly below
        // the full-screen composer and waits for a software-keyboard callback.
        composer.hidden = NO;
        composer.panel.translatesAutoresizingMaskIntoConstraints = NO;
        NSLayoutConstraint *top = [composer.panel.topAnchor constraintEqualToAnchor:composer.bottomAnchor];
        [NSLayoutConstraint activateConstraints:@[top,
            [composer.panel.centerXAnchor constraintEqualToAnchor:composer.centerXAnchor],
            [composer.panel.widthAnchor constraintEqualToConstant:390],
            [composer.panel.heightAnchor constraintEqualToConstant:50]]];
        [composer setNeedsLayout];
        [composer layoutIfNeeded];
        assert(CGRectEqualToRect(composer.panel.frame, CGRectMake(0, 844, 390, 50)));
        UIView *nested = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 50)];
        [composer.panel addSubview:nested];
        PCCommentsFocusView *editor = [[PCCommentsFocusView alloc] initWithFrame:CGRectMake(15, 10, 360, 30)];
        [nested addSubview:editor];
        CGRect composerFrame = composer.frame;
        CGRect editorFrame = editor.frame;
        composer.hidden = YES;
        composer.alpha = 0;
        editor.fixtureFocused = NO;
        PCCommentsFocusNotification(editor);
        assert(composer.hidden && composer.alpha == 0);
        editor.fixtureFocused = YES;
        PCCommentsKeyboard(YES);
        PCCommentsFocusNotification(editor);
        assert(composer.hidden == !scoped && composer.alpha == (scoped ? 1.0 : 0.0));
        assert(CGRectEqualToRect(composer.panel.frame, CGRectMake(0, 844, 390, 50)));
        assert(top.constant == 0);
        PCCommentsKeyboard(NO);
        PCCommentsFocusNotification(editor);
        assert(composer.hidden == !scoped && composer.alpha == (scoped ? 1.0 : 0.0));
        assert(CGRectEqualToRect(composer.frame, composerFrame));
        assert(CGRectEqualToRect(editor.frame, editorFrame));
        assert(CGRectEqualToRect(composer.panel.frame, CGRectMake(0, scoped ? 794 : 844, 390, 50)));
        assert(top.constant == (scoped ? -50 : 0));

        // Software keyboard callbacks remain free to replace the original
        // anchor. A later focus notification preserves their visible layout.
        top.active = NO;
        NSLayoutConstraint *softwareBottom = [composer.panel.bottomAnchor constraintEqualToAnchor:composer.bottomAnchor constant:-300];
        softwareBottom.active = YES;
        [composer setNeedsLayout];
        [composer layoutIfNeeded];
        CGRect softwareFrame = composer.panel.frame;
        assert(CGRectEqualToRect(softwareFrame, CGRectMake(0, 494, 390, 50)));
        PCCommentsKeyboard(YES);
        PCCommentsFocusNotification(editor);
        assert(CGRectEqualToRect(composer.panel.frame, softwareFrame));
        assert(softwareBottom.constant == -300 && !top.active);
        PCCommentsKeyboard(NO);
        PCCommentsFocusNotification(editor);
        assert(CGRectEqualToRect(composer.panel.frame, softwareFrame));

        // Reversed form: composer.bottom == bgView.top + height.
        PCCommentsFixture *reversed = [[PCCommentsFixture alloc] initWithFrame:composerFrame];
        reversed.panel = [UIView new];
        reversed.panel.translatesAutoresizingMaskIntoConstraints = NO;
        [reversed addSubview:reversed.panel];
        NSLayoutConstraint *reverseTop = [reversed.bottomAnchor constraintEqualToAnchor:reversed.panel.topAnchor];
        [NSLayoutConstraint activateConstraints:@[reverseTop,
            [reversed.panel.centerXAnchor constraintEqualToAnchor:reversed.centerXAnchor],
            [reversed.panel.widthAnchor constraintEqualToConstant:390],
            [reversed.panel.heightAnchor constraintEqualToConstant:50]]];
        [reversed setNeedsLayout];
        [reversed layoutIfNeeded];
        PCCommentsFocusView *reverseEditor = [PCCommentsFocusView new];
        [reversed.panel addSubview:reverseEditor];
        reverseEditor.fixtureFocused = YES;
        PCCommentsFocusNotification(reverseEditor);
        assert(reverseTop.constant == (scoped ? 50 : 0));
        assert(CGRectEqualToRect(reversed.panel.frame, CGRectMake(0, scoped ? 794 : 844, 390, 50)));

        // Deferred end-editing keeps the composer while a sibling input has
        // focus, then restores the app's hidden/alpha-zero physical exit.
        PCCommentsFocusView *secondEditor = [PCCommentsFocusView new];
        [nested addSubview:secondEditor];
        composer.hidden = NO;
        composer.alpha = 1;
        editor.fixtureFocused = NO;
        secondEditor.fixtureFocused = YES;
        PCCommentsEndNotification(editor);
        PCCommentsDrainMainQueue();
        assert(!composer.hidden && composer.alpha == 1);
        secondEditor.fixtureFocused = NO;
        PCCommentsEndNotification(secondEditor);
        PCCommentsDrainMainQueue();
        assert(composer.hidden == scoped && composer.alpha == (scoped ? 0.0 : 1.0));
        assert(CGRectEqualToRect(composer.frame, composerFrame) && CGRectEqualToRect(editor.frame, editorFrame));

        UIView *auth = [UIView new];
        PCCommentsFocusView *authEditor = [PCCommentsFocusView new];
        authEditor.fixtureFocused = YES;
        [auth addSubview:authEditor];
        auth.hidden = YES;
        auth.alpha = 0.25;
        PCCommentsFocusNotification(authEditor);
        assert(auth.hidden && auth.alpha == 0.25);
        authEditor.fixtureFocused = NO;
        PCCommentsEndNotification(authEditor);
        PCCommentsDrainMainQueue();
        assert(auth.hidden && auth.alpha == 0.25);
        UITextField *field = [UITextField new];
        field.secureTextEntry = YES;
        PCCommentsFocusNotification(field);
        assert(field.secureTextEntry);
        assert(class_getMethodImplementation(UIView.class, @selector(hitTest:withEvent:)) == baseHitTest);
        printf("PASS: Live composer passive/touch hit testing, keyboard constraints, focus/end observers, auth scope and preserved frames; scoped=%d mangled=%d\n",
            scoped, PC_COMMENTS_TEST_MANGLED);
    }
    return 0;
}
