// SPDX-License-Identifier: GPL-3.0-or-later
// Real UIKit coverage for moving the existing Live content group, with no
// UIWindow or application session required by this standalone executable.
#import <assert.h>
#import <dlfcn.h>
#import "ClapperLiveInput.m"

__attribute__((objc_runtime_name("mars_ios_base.HeeeNoScreenShotView")))
@interface PCDisplayHost : UIView <UITextFieldDelegate> {
@public
    UITextField *textField;
    UIView *clearView;
}
@property(nonatomic, strong) UIView *nativeCanvas;
@property(nonatomic) NSUInteger layouts;
@end

@implementation PCDisplayHost
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self != nil) {
        textField = [[UITextField alloc] initWithFrame:self.bounds];
        textField.secureTextEntry = YES;
        textField.delegate = self;
        [super addSubview:textField];
        _nativeCanvas = textField.subviews.firstObject;
        assert(_nativeCanvas != nil);
        _nativeCanvas.userInteractionEnabled = YES;
        clearView = [[UIView alloc] initWithFrame:self.bounds];
        [_nativeCanvas addSubview:clearView];
    }
    return self;
}
- (void)addSubview:(UIView *)view {
    [super addSubview:view];
    // Match the native wrapper: its public override routes every content
    // insertion into the SAME stored group. Calling it with clearView itself
    // would incorrectly attempt to insert that group into itself.
    if (view != textField) [clearView addSubview:view];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layouts++;
    textField.frame = self.bounds;
    clearView.frame = self.bounds;
}
- (void)didMoveToWindow { [super didMoveToWindow]; }
- (void)didMoveToSuperview { [super didMoveToSuperview]; }
- (BOOL)textFieldShouldBeginEditing:(UITextField *)field {
    (void)field;
    return NO;
}
@end

__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCDisplayLive : UIViewController @end
@implementation PCDisplayLive @end
__attribute__((objc_runtime_name("_TtC7Clapper25TRVideoLiveRoomController")))
@interface PCDisplayVideoLive : UIViewController @end
@implementation PCDisplayVideoLive @end
__attribute__((objc_runtime_name("Clapper.TRProfileViewController")))
@interface PCDisplayProfile : UIViewController @end
@implementation PCDisplayProfile @end

static PCDisplayHost *PCDisplayMake(void) {
    return [[PCDisplayHost alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
}

static PCLiveInputCanvasState *PCDisplayState(PCDisplayHost *host) {
    return objc_getAssociatedObject(host, &PCLiveInputCanvasKey);
}

static void PCDisplayOwn(UIViewController *owner, PCDisplayHost *host) {
    owner.view = host;
    assert(host.nextResponder == owner);
}

static void PCDisplayConstraintRestore(void) {
    PCDisplayHost *host = PCDisplayMake();
    UIView *group = host->clearView;
    UIView *canvas = host.nativeCanvas;
    UITextField *field = host->textField;
    CGRect initial = CGRectMake(11, 17, 301, 607);
    group.frame = initial;
    group.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
    UIViewAutoresizing oldMask = group.autoresizingMask;
    group.translatesAutoresizingMaskIntoConstraints = NO;
    CGRect oldBounds = group.bounds;
    CGPoint oldCenter = group.center;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(20, 30, 90, 44);
    [group addSubview:button];
    UITextField *password = [[UITextField alloc] initWithFrame:CGRectMake(10, 100, 100, 30)];
    password.secureTextEntry = YES;
    [group addSubview:password];
    NSArray<UIView *> *children = group.subviews.copy;
    NSLayoutConstraint *left = [group.leadingAnchor constraintEqualToAnchor:canvas.leadingAnchor constant:11];
    NSLayoutConstraint *top = [group.topAnchor constraintEqualToAnchor:canvas.topAnchor constant:17];
    NSLayoutConstraint *childWidth = [button.widthAnchor constraintEqualToConstant:90];
    NSLayoutConstraint *unrelated = [field.widthAnchor constraintEqualToConstant:390];
    [NSLayoutConstraint activateConstraints:@[left, top, childWidth, unrelated]];
    PCDisplayLive *live = [PCDisplayLive new];
    PCDisplayOwn(live, host);
    PCLivePrepareDecorativeInput(host);
    PCLiveInputCanvasState *state = PCDisplayState(host);
    assert(state != nil && state.lifted);
    assert(state.field == field && state.clearView == group && state.canvas == canvas);
    assert(group.superview == host && CGRectEqualToRect(group.frame, host.bounds));
    assert(CGRectEqualToRect(state.originalFrame, initial));
    assert([NSSet setWithArray:state.originalConstraints].count == 2);
    assert([state.originalConstraints containsObject:left] && [state.originalConstraints containsObject:top]);
    assert(!left.active && !top.active && childWidth.active && unrelated.active);
    assert([group.subviews isEqualToArray:children] && password.secureTextEntry && !field.secureTextEntry);
    assert(group.translatesAutoresizingMaskIntoConstraints);

    // Moving the wrapper to an unrelated owning controller restores exactly
    // the previous group and constraints, without changing credential fields.
    live.view = [UIView new];
    PCDisplayProfile *profile = [PCDisplayProfile new];
    PCDisplayOwn(profile, host);
    PCLivePrepareDecorativeInput(host);
    assert(PCDisplayState(host) == state && !state.lifted && state.originalConstraints == nil);
    assert(group.superview == canvas && host->clearView == group && host->textField == field);
    assert(CGRectEqualToRect(group.frame, initial) && CGRectEqualToRect(group.bounds, oldBounds));
    assert(CGPointEqualToPoint(group.center, oldCenter));
    assert(group.autoresizingMask == oldMask && !group.translatesAutoresizingMaskIntoConstraints);
    assert(left.active && top.active && childWidth.active && unrelated.active);
    assert([group.subviews isEqualToArray:children] && password.secureTextEntry);
    assert(field.secureTextEntry); // Restore the requested native policy on reuse.
    field.secureTextEntry = YES;
    assert(field.secureTextEntry); // Native policy is allowed again outside Live.
    [NSLayoutConstraint deactivateConstraints:@[left, top, childWidth, unrelated]];
}

static void PCDisplayCrossChildSkip(void) {
    PCDisplayHost *host = PCDisplayMake();
    UIView *group = host->clearView;
    UIView *canvas = host.nativeCanvas;
    UIView *child = [[UIView alloc] initWithFrame:CGRectMake(4, 5, 30, 40)];
    [group addSubview:child];
    NSLayoutConstraint *cross = [child.leadingAnchor constraintEqualToAnchor:canvas.leadingAnchor];
    NSLayoutConstraint *groupTop = [group.topAnchor constraintEqualToAnchor:canvas.topAnchor];
    NSLayoutConstraint *internal = [child.widthAnchor constraintEqualToConstant:30];
    [NSLayoutConstraint activateConstraints:@[cross, groupTop, internal]];
    CGRect oldFrame = group.frame;
    PCDisplayLive *live = [PCDisplayLive new];
    PCDisplayOwn(live, host);
    PCLivePrepareDecorativeInput(host);
    assert(!PCDisplayState(host).lifted && group.superview == canvas);
    assert(!host->textField.secureTextEntry);
    host->textField.secureTextEntry = YES;
    assert(!host->textField.secureTextEntry);
    assert(cross.active && groupTop.active && internal.active);
    assert(CGRectEqualToRect(group.frame, oldFrame) && child.superview == group);
    [NSLayoutConstraint deactivateConstraints:@[cross, groupTop, internal]];
}

static void PCDisplayTransformSkip(void) {
    for (NSUInteger candidate = 0; candidate < 3; candidate++) {
        PCDisplayHost *host = PCDisplayMake();
        UIView *group = host->clearView;
        UIView *canvas = host.nativeCanvas;
        UIView *transformed = candidate == 0 ? group : (candidate == 1 ? canvas : host->textField);
        transformed.transform = CGAffineTransformMakeScale(0.95, 0.95);
        CGRect oldBounds = group.bounds;
        CGPoint oldCenter = group.center;
        PCDisplayLive *live = [PCDisplayLive new];
        PCDisplayOwn(live, host);
        PCLivePrepareDecorativeInput(host);
        assert(!PCDisplayState(host).lifted && group.superview == canvas);
        assert(!host->textField.secureTextEntry);
        host->textField.secureTextEntry = YES;
        assert(!host->textField.secureTextEntry);
        assert(CGRectEqualToRect(group.bounds, oldBounds) && CGPointEqualToPoint(group.center, oldCenter));
        assert(!CGAffineTransformIsIdentity(transformed.transform));
    }
}

static void PCDisplayCrossSiblingSkip(void) {
    for (NSUInteger candidate = 0; candidate < 2; candidate++) {
        PCDisplayHost *host = PCDisplayMake();
        UIView *group = host->clearView;
        UIView *canvas = host.nativeCanvas;
        UIView *sibling = [[UIView alloc] initWithFrame:CGRectMake(1, 2, 20, 30)];
        UIView *child = [[UIView alloc] initWithFrame:CGRectMake(4, 5, 20, 30)];
        [canvas addSubview:sibling];
        [group addSubview:child];
        UIView *inside = candidate == 0 ? group : child;
        NSLayoutConstraint *cross = [inside.leadingAnchor constraintEqualToAnchor:sibling.leadingAnchor];
        NSLayoutConstraint *ancestor = [group.topAnchor constraintEqualToAnchor:canvas.topAnchor];
        [NSLayoutConstraint activateConstraints:@[cross, ancestor]];
        NSArray<UIView *> *oldCanvasChildren = canvas.subviews.copy;
        CGRect oldFrame = group.frame;
        PCDisplayLive *live = [PCDisplayLive new];
        PCDisplayOwn(live, host);
        PCLivePrepareDecorativeInput(host);
        assert(!PCDisplayState(host).lifted && group.superview == canvas);
        assert(!host->textField.secureTextEntry);
        host->textField.secureTextEntry = YES;
        assert(!host->textField.secureTextEntry);
        assert(cross.active && ancestor.active && [canvas.subviews isEqualToArray:oldCanvasChildren]);
        assert(CGRectEqualToRect(group.frame, oldFrame) && child.superview == group);
        [NSLayoutConstraint deactivateConstraints:@[cross, ancestor]];
    }
}

static void PCDisplayNativeSecurePolicy(void) {
    for (NSUInteger candidate = 0; candidate < 4; candidate++) {
        BOOL initial = (candidate & 1) != 0;
        BOOL requested = (candidate & 2) != 0;
        PCDisplayHost *host = PCDisplayMake();
        host->textField.secureTextEntry = initial;
        assert(host->textField.secureTextEntry == initial);
        PCDisplayLive *live = [PCDisplayLive new];
        PCDisplayOwn(live, host);
        PCLivePrepareDecorativeInput(host);
        assert(PCDisplayState(host).lifted && !host->textField.secureTextEntry);
        // Repeated host updates are intercepted before any next layout, and
        // the final native request is remembered independently of suppression.
        host->textField.secureTextEntry = !requested;
        assert(!host->textField.secureTextEntry);
        host->textField.secureTextEntry = requested;
        assert(!host->textField.secureTextEntry);
        PCLivePrepareDecorativeInput(host);
        assert(!host->textField.secureTextEntry);
        live.view = [UIView new];
        PCDisplayProfile *profile = [PCDisplayProfile new];
        PCDisplayOwn(profile, host);
        PCLivePrepareDecorativeInput(host);
        assert(host->textField.secureTextEntry == requested);
        assert(!PCDisplayState(host).lifted && host->clearView.superview == host.nativeCanvas);

        // A second supported Live owner suppresses the same field again;
        // leaving without another native request still restores that value.
        profile.view = [UIView new];
        PCDisplayVideoLive *videoLive = [PCDisplayVideoLive new];
        PCDisplayOwn(videoLive, host);
        PCLivePrepareDecorativeInput(host);
        assert(PCDisplayState(host).lifted && !host->textField.secureTextEntry);
        videoLive.view = [UIView new];
        PCDisplayOwn(profile, host);
        PCLivePrepareDecorativeInput(host);
        assert(host->textField.secureTextEntry == requested);
    }
}

static void PCDisplayStaleIdentity(void) {
    PCDisplayHost *host = PCDisplayMake();
    PCDisplayLive *live = [PCDisplayLive new];
    PCDisplayOwn(live, host);
    PCLivePrepareDecorativeInput(host);
    UIView *oldGroup = host->clearView;
    PCLiveInputCanvasState *state = PCDisplayState(host);
    assert(state.lifted && oldGroup.superview == host);
    UIView *replacement = [[UIView alloc] initWithFrame:CGRectMake(2, 3, 40, 50)];
    [host.nativeCanvas addSubview:replacement];
    host->clearView = replacement;
    CGRect replacementFrame = replacement.frame;
    PCLivePrepareDecorativeInput(host);
    assert(state.clearView == oldGroup && state.lifted);
    assert(host->textField.secureTextEntry);
    assert(oldGroup.superview == host && replacement.superview == host.nativeCanvas);
    assert(CGRectEqualToRect(replacement.frame, replacementFrame));

    // A replacement native field must likewise never reuse the old group's
    // stored ownership proof or accidentally move its new content.
    PCDisplayHost *second = PCDisplayMake();
    PCDisplayLive *secondLive = [PCDisplayLive new];
    PCDisplayOwn(secondLive, second);
    PCLivePrepareDecorativeInput(second);
    UIView *secondGroup = second->clearView;
    PCLiveInputCanvasState *secondState = PCDisplayState(second);
    UITextField *replacementField = [[UITextField alloc] initWithFrame:second.bounds];
    replacementField.delegate = second;
    PCLiveInputBaseAddSubview(second, @selector(addSubview:), replacementField);
    second->textField = replacementField;
    PCLivePrepareDecorativeInput(second);
    assert(secondState.field != replacementField && secondGroup.superview == second);
    assert(secondState.field.secureTextEntry);
    assert(replacementField.superview == second && secondState.lifted);
}

static void PCDisplayLiveReuseAndResize(void) {
    PCDisplayHost *host = PCDisplayMake();
    UIView *group = host->clearView;
    UIView *canvas = host.nativeCanvas;
    UIButton *bottom = [UIButton buttonWithType:UIButtonTypeCustom];
    bottom.frame = CGRectMake(20, 40, 90, 50);
    UIButton *top = [UIButton buttonWithType:UIButtonTypeCustom];
    top.frame = bottom.frame;
    [group addSubview:bottom];
    [group addSubview:top];
    NSArray<UIView *> *children = group.subviews.copy;
    PCDisplayLive *live = [PCDisplayLive new];
    PCDisplayOwn(live, host);
    PCLivePrepareDecorativeInput(host);
    PCLiveInputCanvasState *state = PCDisplayState(host);
    assert(state.lifted && group.superview == host);
    assert([host hitTest:CGPointMake(30, 50) withEvent:nil] == top);
    live.view = [UIView new];
    PCDisplayVideoLive *videoLive = [PCDisplayVideoLive new];
    PCDisplayOwn(videoLive, host);
    for (NSUInteger repeat = 0; repeat < 5; repeat++) PCLivePrepareDecorativeInput(host);
    assert(state == PCDisplayState(host) && state.lifted && state.canvas == canvas);
    assert(group.superview == host && [group.subviews isEqualToArray:children]);
    assert([host.subviews filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *view, NSDictionary *bindings) {
        (void)bindings;
        return view == group;
    }]].count == 1);
    host.bounds = CGRectMake(0, 0, 585, 1266);
    [host layoutSubviews];
    assert(host.layouts > 0 && CGRectEqualToRect(group.frame, host.bounds));
    assert(group.autoresizingMask == (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight));
    assert([group.subviews isEqualToArray:children] && [host hitTest:CGPointMake(30, 50) withEvent:nil] == top);
    // Native readdition of its own field must not put the empty text canvas
    // over the existing video/buttons. Preparing repairs only their ordering.
    [host addSubview:host->textField];
    assert([host.subviews indexOfObjectIdenticalTo:host->textField] > [host.subviews indexOfObjectIdenticalTo:group]);
    PCLivePrepareDecorativeInput(host);
    assert([host.subviews indexOfObjectIdenticalTo:group] > [host.subviews indexOfObjectIdenticalTo:host->textField]);
    assert([group.subviews isEqualToArray:children] && [host hitTest:CGPointMake(30, 50) withEvent:nil] == top);
    // Future content still uses the native wrapper's addSubview routing.
    UIView *lateChild = [[UIView alloc] initWithFrame:CGRectMake(200, 200, 20, 20)];
    [host addSubview:lateChild];
    assert(lateChild.superview == group && group.superview == host);
}

static void PCDisplayScopeGuard(void) {
    PCDisplayHost *host = PCDisplayMake();
    PCDisplayProfile *profile = [PCDisplayProfile new];
    PCDisplayOwn(profile, host);
    UIView *canvas = host.nativeCanvas;
    PCLivePrepareDecorativeInput(host);
    assert(host->clearView.superview == canvas && host->textField.secureTextEntry);
    assert(!PCDisplayState(host).lifted);
    // A real user input on the same exact wrapper is never a decorative host.
    host->textField.text = @"synthetic-user-input";
    profile.view = [UIView new];
    PCDisplayLive *live = [PCDisplayLive new];
    PCDisplayOwn(live, host);
    PCLivePrepareDecorativeInput(host);
    assert(host->clearView.superview == canvas && host->textField.secureTextEntry);
    assert(!PCDisplayState(host).lifted);
}

int main(void) {
    @autoreleasepool {
        assert(NSThread.isMainThread);
        IMP baseAdd = method_getImplementation(class_getInstanceMethod(UIView.class, @selector(addSubview:)));
        IMP baseLayout = method_getImplementation(class_getInstanceMethod(UIView.class, @selector(layoutSubviews)));
        IMP nativeSecure = method_getImplementation(class_getInstanceMethod(UITextField.class, @selector(setSecureTextEntry:)));
        BOOL clapper = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        if (!clapper) {
            // An unrelated application's setter remains owned by UIKit even
            // though the compatibility fixture's +load has already executed.
            Dl_info setterImage = {0}, compatibilityImage = {0};
            assert(dladdr((const void *)nativeSecure, &setterImage) != 0);
            assert(dladdr((const void *)PCLivePrepareDecorativeInput, &compatibilityImage) != 0);
            assert(setterImage.dli_fbase != compatibilityImage.dli_fbase);
        }
        assert(PCInstallLiveInput(PCDisplayHost.class) == clapper);
        if (clapper) {
            PCDisplayConstraintRestore();
            PCDisplayCrossChildSkip();
            PCDisplayCrossSiblingSkip();
            PCDisplayTransformSkip();
            PCDisplayNativeSecurePolicy();
            PCDisplayStaleIdentity();
            PCDisplayLiveReuseAndResize();
            PCDisplayScopeGuard();
        } else {
            PCDisplayHost *host = PCDisplayMake();
            PCDisplayLive *live = [PCDisplayLive new];
            PCDisplayOwn(live, host);
            PCLivePrepareDecorativeInput(host);
            assert(host->clearView.superview == host.nativeCanvas && host->textField.secureTextEntry);
            assert(PCDisplayState(host) == nil);
        }
        assert(method_getImplementation(class_getInstanceMethod(UIView.class, @selector(addSubview:))) == baseAdd);
        assert(method_getImplementation(class_getInstanceMethod(UIView.class, @selector(layoutSubviews))) == baseLayout);
        assert(method_getImplementation(class_getInstanceMethod(UITextField.class, @selector(setSecureTextEntry:))) == nativeSecure);
        puts(clapper ? "Live display host tests: PASS (Clapper)" : "Live display host tests: PASS (unrelated app)");
    }
    return 0;
}
