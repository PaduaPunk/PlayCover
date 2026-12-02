// SPDX-License-Identifier: GPL-3.0-or-later
// Exercise production hooks with an actual secure UITextField/canvas hierarchy.
#import "ClapperLiveInput.m"
#import "ClapperLayout.m"
#import <assert.h>

__attribute__((objc_runtime_name("mars_ios_base.HeeeNoScreenShotView")))
@interface PCInputFixture : UIView <UITextFieldDelegate> {
@public
    UITextField *textField;
    UIView *clearView;
}
@property(nonatomic) NSUInteger layoutCalls;
@property(nonatomic) NSUInteger moveCalls;
@end

@implementation PCInputFixture
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        textField = [UITextField new];
        textField.secureTextEntry = YES;
        textField.delegate = self;
        [super addSubview:textField];
        UIView *canvas = textField.subviews.firstObject;
        assert(canvas != nil);
        canvas.userInteractionEnabled = YES;
        clearView = [UIView new];
        [canvas addSubview:clearView];
    }
    return self;
}
- (void)addSubview:(UIView *)view {
    [super addSubview:view];
    if (view != textField) [clearView addSubview:view];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layoutCalls++;
    textField.frame = self.bounds;
    clearView.frame = self.bounds;
}
- (void)didMoveToWindow { [super didMoveToWindow]; self.moveCalls++; }
- (BOOL)textFieldShouldBeginEditing:(UITextField *)field { (void)field; return NO; }
@end

@interface PCInputFixtureSubclass : PCInputFixture @end
@implementation PCInputFixtureSubclass @end
__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCInputLiveRoom : UIViewController @end
@implementation PCInputLiveRoom @end
__attribute__((objc_runtime_name("_TtC7Clapper25TRVideoLiveRoomController")))
@interface PCInputVideoLiveRoom : UIViewController @end
@implementation PCInputVideoLiveRoom @end

@interface PCInputViewport : UIView
@property(nonatomic, strong) UIViewController *rootViewController;
@end
@implementation PCInputViewport
- (BOOL)isKeyWindow { return NO; }
@end

static void PCInputOriginalViewportLayout(id object, SEL selector) {
    (void)selector;
    PCInputViewport *viewport = object;
    UIView *root = viewport.rootViewController.view;
    root.frame = viewport.bounds;
    [root setNeedsLayout];
    [root layoutIfNeeded];
}

static NSArray<NSNumber *> *PCInputGestureStates(UIView *view) {
    NSMutableArray *states = [NSMutableArray new];
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) [states addObject:@(gesture.enabled)];
    return states;
}

static void (*PCInputOuterOriginalLayout)(id, SEL);
static NSUInteger PCInputOuterLayoutCalls;
static void PCInputOuterLayout(id object, SEL selector) {
    PCInputOuterLayoutCalls++;
    PCInputOuterOriginalLayout(object, selector);
}

int main(void) {
    @autoreleasepool {
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        Class target = PCInputFixture.class;
        assert(strcmp(class_getName(target), "mars_ios_base.HeeeNoScreenShotView") == 0);
        IMP baseLayout = class_getMethodImplementation(UIView.class, @selector(layoutSubviews));
        IMP baseSecureSetter = class_getMethodImplementation(UITextField.class, @selector(setSecureTextEntry:));
        assert(PCInstallLiveInput(target) == scoped);
        assert(PCInstallLiveInput(target) == scoped);
        assert(!PCInstallLiveInput(UITextField.class));
        if (scoped) {
            Method layout = class_getInstanceMethod(target, @selector(layoutSubviews));
            PCInputOuterOriginalLayout = (void *)method_getImplementation(layout);
            method_setImplementation(layout, (IMP)PCInputOuterLayout);
            // A later diagnostic hook must remain outside this one. Retrying
            // may never recapture it as our original and create an IMP cycle.
            assert(PCInstallLiveInput(target));
            assert(method_getImplementation(layout) == (IMP)PCInputOuterLayout);
        }

        PCInputFixture *root = [[PCInputFixture alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        // The host is initially secure before it belongs to a Live. Runtime
        // identity alone must not change unattached, DM or credential content.
        assert(root->textField.secureTextEntry);
        UIView *originalCanvas = root->clearView.superview;
        NSArray *originalWrapperChildren = [root.subviews copy];
        UIView *expectedGroupParent = scoped ? root : originalCanvas;
        NSMutableArray *expectedWrapperChildren = [originalWrapperChildren mutableCopy];
        if (scoped) [expectedWrapperChildren addObject:root->clearView];
        PCInputLiveRoom *controller = [PCInputLiveRoom new]; controller.view = root;
        UITapGestureRecognizer *hostGesture = [UITapGestureRecognizer new];
        [root->textField addGestureRecognizer:hostGesture];
        UITapGestureRecognizer *wrapperGesture = [UITapGestureRecognizer new];
        [root addGestureRecognizer:wrapperGesture];
        UITapGestureRecognizer *clearGesture = [UITapGestureRecognizer new];
        [root->clearView addGestureRecognizer:clearGesture];

        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(340, 30, 40, 40);
        [root addSubview:button];
        UITapGestureRecognizer *buttonGesture = [UITapGestureRecognizer new];
        [button addGestureRecognizer:buttonGesture];
        UITextField *childInput = [[UITextField alloc] initWithFrame:CGRectMake(20, 400, 200, 44)];
        [root addSubview:childInput];
        childInput.delegate = root;
        childInput.secureTextEntry = YES; // A real password child is never the host ivar.
        UITapGestureRecognizer *childGesture = [UITapGestureRecognizer new];
        [childInput addGestureRecognizer:childGesture];
        NSArray *childStates = PCInputGestureStates(childInput);
        UITextField *normalInput = [UITextField new];
        normalInput.secureTextEntry = YES;
        UITapGestureRecognizer *normalGesture = [UITapGestureRecognizer new];
        [normalInput addGestureRecognizer:normalGesture];

        NSUInteger layouts = root.layoutCalls;
        NSUInteger outerLayouts = PCInputOuterLayoutCalls;
        [root layoutSubviews];
        assert(root.layoutCalls == layouts + 1);
        assert(PCInputOuterLayoutCalls == outerLayouts + (scoped ? 1 : 0));
        assert(hostGesture.enabled == !scoped);
        assert(wrapperGesture.enabled && clearGesture.enabled && buttonGesture.enabled && childGesture.enabled && normalGesture.enabled);
        assert([PCInputGestureStates(childInput) isEqualToArray:childStates]);
        assert(root->textField.secureTextEntry == !scoped && root->textField.userInteractionEnabled && root->clearView.userInteractionEnabled);
        assert(childInput.secureTextEntry && normalInput.secureTextEntry);
        assert(root->clearView.superview == expectedGroupParent && button.superview == root->clearView && childInput.superview == root->clearView);
        assert([root.subviews isEqualToArray:expectedWrapperChildren]);
        // Host policy can arrive after layout. Its public setter must be
        // suppressed immediately, without waiting for another preparation.
        root->textField.secureTextEntry = YES;
        assert(root->textField.secureTextEntry == !scoped);
        [root->textField setNeedsLayout]; [root->textField layoutIfNeeded];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        assert(root->clearView.superview == expectedGroupParent && [root->clearView isDescendantOfView:root]);
        assert(button.superview == root->clearView && childInput.superview == root->clearView);
        assert(childInput.secureTextEntry && normalInput.secureTextEntry);

        UITapGestureRecognizer *lateGesture = [UITapGestureRecognizer new];
        [root->textField addGestureRecognizer:lateGesture];
        NSUInteger moves = root.moveCalls;
        [root didMoveToWindow];
        assert(root.moveCalls == moves + 1 && lateGesture.enabled == !scoped);
        assert(childGesture.enabled && buttonGesture.enabled && wrapperGesture.enabled && normalGesture.enabled);

        // Pointer entry can reactivate the field's editing gestures without
        // another layout pass. The event must still reach the actual button.
        [root setNeedsLayout];
        [root layoutIfNeeded];
        [root->textField layoutIfNeeded];
        hostGesture.enabled = YES;
        UITapGestureRecognizer *pointerGesture = [UITapGestureRecognizer new];
        [root->textField addGestureRecognizer:pointerGesture];
        assert([root hitTest:CGPointMake(360, 50) withEvent:nil] == button);
        assert(hostGesture.enabled == !scoped && pointerGesture.enabled == !scoped);
        assert(childGesture.enabled && buttonGesture.enabled && wrapperGesture.enabled);

        PCInputViewport *viewport = [[PCInputViewport alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        viewport.rootViewController = controller;
        [viewport addSubview:root];
        PCPhoneWindow = (UIWindow *)viewport;
        PCPhoneContainers = [NSMapTable weakToStrongObjectsMapTable];
        PCOriginalWindowLayout = PCInputOriginalViewportLayout;
        for (NSNumber *factor in @[@0.77, @1.0, @1.5, @0.77]) {
            CGFloat scale = factor.doubleValue;
            viewport.bounds = CGRectMake(0, 0, 390 * scale, 844 * scale);
            PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
            CGPoint center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
            CGPoint physical = [button convertPoint:center toView:viewport];
            assert([viewport hitTest:physical withEvent:nil] == button);
            assert(root->textField.secureTextEntry == !scoped && childInput.secureTextEntry && normalInput.secureTextEntry &&
                childGesture.enabled && buttonGesture.enabled && wrapperGesture.enabled);
            if (scoped) {
                for (UIGestureRecognizer *gesture in root->textField.gestureRecognizers) {
                    if (gesture.view == root->textField) assert(!gesture.enabled);
                }
            }
        }

        // Repeated native policy changes preserve the very same UIKit canvas,
        // media/controls and physical hit coordinates, even after field layout.
        root->textField.secureTextEntry = NO;
        UITapGestureRecognizer *nonsecureGesture = [UITapGestureRecognizer new];
        [root->textField addGestureRecognizer:nonsecureGesture];
        [root layoutSubviews];
        assert(nonsecureGesture.enabled == !scoped);
        assert(!root->textField.secureTextEntry);
        assert(root->textField.userInteractionEnabled && root->clearView.userInteractionEnabled);
        assert(childGesture.enabled && buttonGesture.enabled && wrapperGesture.enabled && normalGesture.enabled);
        assert([PCInputGestureStates(childInput) isEqualToArray:childStates]);
        assert(root->clearView.superview == expectedGroupParent && childInput.superview == root->clearView);
        assert([root.subviews isEqualToArray:expectedWrapperChildren]);
        root->textField.secureTextEntry = YES;
        assert(root->textField.secureTextEntry == !scoped);
        [root layoutSubviews];
        [root->textField setNeedsLayout]; [root->textField layoutIfNeeded];
        assert(root->textField.secureTextEntry == !scoped && childGesture.enabled && buttonGesture.enabled);
        assert(root->clearView.superview == expectedGroupParent && [originalCanvas isDescendantOfView:root]);
        assert([root hitTest:CGPointMake(360, 50) withEvent:nil] == button);

        // Nonempty or differently-delegated fields are not decorative proof.
        // Restore the last native request even when no new setter call arrives.
        root->textField.text = @"fixture";
        [root layoutSubviews];
        assert(root->textField.secureTextEntry);
        root->textField.text = nil; [root layoutSubviews];
        assert(root->textField.secureTextEntry == !scoped);
        root->textField.delegate = nil;
        [root layoutSubviews];
        assert(root->textField.secureTextEntry);
        root->textField.delegate = root; [root layoutSubviews];
        assert(root->textField.secureTextEntry == !scoped);
        [root->clearView removeFromSuperview];
        root->textField.secureTextEntry = YES;
        assert(root->textField.secureTextEntry);
        [originalCanvas addSubview:root->clearView]; [root layoutSubviews];
        assert(root->textField.secureTextEntry == !scoped && childInput.secureTextEntry);

        PCPhoneWindow = nil; // New controllers below use the real UIScreen fixture.
        PCInputFixture *nonLive = [[PCInputFixture alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        UIViewController *nonLiveController = [UIViewController new]; nonLiveController.view = nonLive;
        [nonLive layoutSubviews]; nonLive->textField.secureTextEntry = YES;
        assert(nonLive->textField.secureTextEntry);
        PCInputFixtureSubclass *subclass = [[PCInputFixtureSubclass alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        PCInputLiveRoom *subclassRoom = [PCInputLiveRoom new]; subclassRoom.view = subclass;
        [subclass layoutSubviews]; subclass->textField.secureTextEntry = YES;
        assert(subclass->textField.secureTextEntry);

        PCInputFixture *newLive = [[PCInputFixture alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        UIView *newCanvas = newLive->clearView.superview;
        PCInputVideoLiveRoom *newRoom = [PCInputVideoLiveRoom new]; newRoom.view = newLive;
        [newLive layoutSubviews]; newLive->textField.secureTextEntry = YES;
        assert(newLive->textField.secureTextEntry == !scoped);
        [newLive->textField setNeedsLayout]; [newLive->textField layoutIfNeeded];
        assert(newLive->textField.secureTextEntry == !scoped && newLive->clearView.superview == (scoped ? newLive : newCanvas));
        assert(childInput.secureTextEntry && normalInput.secureTextEntry);
        assert(class_getMethodImplementation(UIView.class, @selector(layoutSubviews)) == baseLayout);
        assert(class_getMethodImplementation(UITextField.class, @selector(setSecureTextEntry:)) == baseSecureSetter);
        printf("PASS: Live display group scoped=%d; late capture mode, both Live owners, child/auth isolation, content identity, hit testing and lifecycle preserved\n", scoped);
    }
    return 0;
}
