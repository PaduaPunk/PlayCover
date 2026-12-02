// SPDX-License-Identifier: GPL-3.0-or-later
// Compile the production implementation into this test so the actual layout
// hook is exercised, including its pre-layout and post-layout ordering.
#import "ClapperLayout.m"

@interface PCLayoutTestViewport : UIView
@property(nonatomic, strong) UIViewController *rootViewController;
@end
@implementation PCLayoutTestViewport
- (BOOL)isKeyWindow { return NO; }
@end

@interface PCLayoutTestController : UIViewController
@property(nonatomic, strong) UIViewController *testPresentation;
@end
@implementation PCLayoutTestController
- (UIViewController *)presentedViewController { return self.testPresentation; }
@end

static void PCRequire(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(1);
    }
}

static BOOL PCNear(CGFloat left, CGFloat right) {
    return fabs(left - right) < 0.01;
}

static BOOL PCSameRect(CGRect left, CGRect right) {
    return PCNear(left.origin.x, right.origin.x) && PCNear(left.origin.y, right.origin.y) &&
           PCNear(left.size.width, right.size.width) && PCNear(left.size.height, right.size.height);
}

static void PCTestOriginalLayout(id object, SEL selector) {
    (void)selector;
    PCLayoutTestViewport *viewport = object;
    // Simulate UIKit assigning the direct transition container to its resized
    // window before laying out the controller hierarchy.
    UIView *container = viewport.rootViewController.view;
    while (container.superview != nil && container.superview != viewport) {
        container = container.superview;
    }
    container.frame = viewport.bounds;
    [container setNeedsLayout];
    [container layoutIfNeeded];
}

static PCLayoutTestViewport *PCMakeViewport(UIView **containerOut, UIView **rootOut) {
    PCLayoutTestViewport *viewport = [[PCLayoutTestViewport alloc]
        initWithFrame:(CGRect){CGPointZero, PCPhoneCanvas}];
    UIView *container = [[UIView alloc] initWithFrame:viewport.bounds];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [viewport addSubview:container];
    UIView *root = [[UIView alloc] initWithFrame:container.bounds];
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [container addSubview:root];
    UIViewController *controller = [PCLayoutTestController new];
    controller.view = root;
    viewport.rootViewController = controller;
    *containerOut = container;
    *rootOut = root;
    return viewport;
}

int main(void) {
    @autoreleasepool {
        PCRequire(![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"],
                  "the test bundle must use its own identifier so production +load does not install hooks");
        UIView *container;
        UIView *root;
        PCLayoutTestViewport *viewport = PCMakeViewport(&container, &root);
        UIView *fixed = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 40, 30)];
        [root addSubview:fixed];
        UIView *flexible = [[UIView alloc] initWithFrame:CGRectMake(50, 60, 100, 50)];
        flexible.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [root addSubview:flexible];
        UIView *constrained = [UIView new];
        constrained.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:constrained];
        [NSLayoutConstraint activateConstraints:@[
            [constrained.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
            [constrained.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
            [constrained.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
            [constrained.heightAnchor constraintEqualToConstant:50]
        ]];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:@"Scaled button" forState:UIControlStateNormal];
        button.frame = CGRectMake(80, 250, 120, 32);
        [root addSubview:button];
        [viewport setNeedsLayout];
        [viewport layoutIfNeeded];

        CGRect fixedBefore = fixed.frame;
        CGRect flexibleBefore = flexible.frame;
        CGRect constrainedBefore = constrained.frame;
        CGRect buttonBefore = button.frame;
        PCPhoneWindow = (UIWindow *)viewport;
        PCPhoneContainers = [NSMapTable weakToStrongObjectsMapTable];
        PCOriginalWindowLayout = PCTestOriginalLayout;
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));

        for (NSNumber *factor in @[@1.5, @2.0, @1.0, @1.5, @1.0]) {
            CGFloat scale = factor.doubleValue;
            viewport.bounds = CGRectMake(0, 0, PCPhoneCanvas.width * scale, PCPhoneCanvas.height * scale);
            // Repeated layout passes expose transform accumulation and the
            // flexible-child collapse that previously occurred while shrinking.
            for (NSUInteger pass = 0; pass < 3; pass++) {
                PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
                PCRequire(PCSameRect(root.bounds, (CGRect){CGPointZero, PCPhoneCanvas}),
                          "root controller must retain its logical phone canvas");
                PCRequire(PCSameRect(fixed.frame, fixedBefore), "cached control frames must remain fixed");
                PCRequire(PCSameRect(flexible.frame, flexibleBefore),
                          "flexible child frames must survive enlarging and shrinking");
                PCRequire(PCSameRect(constrained.frame, constrainedBefore),
                          "Auto Layout must retain the original logical frames");
                PCRequire(PCSameRect(button.frame, buttonBefore), "button logical frame must remain fixed");
                CGPoint logical = CGPointMake(CGRectGetMidX(button.frame), CGRectGetMidY(button.frame));
                CGPoint physical = [root convertPoint:logical toView:viewport];
                PCRequire(PCNear(physical.x, logical.x * scale) && PCNear(physical.y, logical.y * scale),
                          "button drawing coordinates must scale uniformly");
                PCRequire([viewport hitTest:physical withEvent:nil] == button,
                          "a click at the enlarged button position must reach that button");
            }
        }

        // A notice and a full-screen presentation can both live in their own
        // sibling of the primary canvas. Only the latter should adopt its zoom.
        viewport.bounds = CGRectMake(0, 0, 585, 1266);
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
        PCLayoutTestController *presenter = (PCLayoutTestController *)viewport.rootViewController;
        UIViewController *presentation = [UIViewController new];
        presenter.testPresentation = presentation;
        CGRect noticeRect = CGRectMake(24, 40, 220, 44);
        UIView *notice = [[UIView alloc] initWithFrame:noticeRect];
        UIViewAutoresizing noticeMask = UIViewAutoresizingFlexibleRightMargin;
        notice.autoresizingMask = noticeMask;
        [viewport addSubview:notice];
        presentation.view = notice;
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
        PCRequire(PCSameRect(notice.frame, noticeRect) && CGAffineTransformIsIdentity(notice.transform)
                  && notice.autoresizingMask == noticeMask, "a presented banner must retain its native geometry");
        [notice removeFromSuperview];
        UIView *backdrop = [[UIView alloc] initWithFrame:viewport.bounds];
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [viewport addSubview:backdrop];
        [backdrop addSubview:notice];
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
        PCRequire(CGAffineTransformIsIdentity(backdrop.transform) && PCSameRect(notice.frame, noticeRect),
                  "a small presentation inside a screen-sized backdrop must remain at its native size");
        [notice removeFromSuperview];
        presentation.view = backdrop;
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
        PCRequire(PCSameRect(backdrop.bounds, (CGRect){CGPointZero, PCPhoneCanvas}) && PCNear(backdrop.transform.a, 1.5),
                  "a separate full-screen presentation must still scale like the main window");
        [backdrop addSubview:notice];
        presentation.view = notice;
        PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
        PCRequire(CGAffineTransformIsIdentity(backdrop.transform), "a reused backdrop must regain its native transform");
        PCRequire(PCSameRect(backdrop.frame, viewport.bounds), "a reused backdrop must regain its native frame");
        PCRequire(backdrop.autoresizingMask == (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight),
                  "reusing a full-screen container for a partial presentation must restore its resizing policy");
        [backdrop removeFromSuperview];
        presenter.testPresentation = nil;

        UIView *unrelatedContainer;
        UIView *unrelatedRoot;
        PCLayoutTestViewport *unrelated = PCMakeViewport(&unrelatedContainer, &unrelatedRoot);
        unrelated.bounds = CGRectMake(0, 0, 585, 1266);
        PCLayoutPhoneWindow((UIWindow *)unrelated, @selector(layoutSubviews));
        PCRequire(CGAffineTransformIsIdentity(unrelatedContainer.transform),
                  "another window must keep its normal transform");
        PCRequire(PCSameRect(unrelatedRoot.bounds, unrelated.bounds),
                  "another window must retain its normal resizing behavior");
        PCRequire(viewport.rootViewController.view == root, "the root view controller must not be replaced");
        puts("PASS: proportional zoom and hit testing, unrelated window, partial and full-screen presentations");
    }
    return 0;
}
