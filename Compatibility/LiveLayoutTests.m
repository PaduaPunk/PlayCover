// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <math.h>

static IMP PCLiveUIKitLoadBeforeHooks;
static IMP PCLiveTestBaseLoadBeforeHooks;

@interface PCLiveTestBaseController : UIViewController
@property(nonatomic, strong) UIView *createdRoot;
@property(nonatomic, strong) UILabel *emptyLabel;
@property(nonatomic) CGPoint cachedEmptyCenter;
@property(nonatomic) NSUInteger didLoadCount;
@end

@implementation PCLiveTestBaseController
+ (void)load {
    PCLiveUIKitLoadBeforeHooks = class_getMethodImplementation(UIViewController.class, @selector(loadView));
    PCLiveTestBaseLoadBeforeHooks = class_getMethodImplementation(self, @selector(loadView));
}
- (void)loadView {
    self.createdRoot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 780, 1688)];
    self.view = self.createdRoot;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.didLoadCount++;
    self.cachedEmptyCenter = CGPointMake(CGRectGetMidX(self.view.frame), CGRectGetMidY(self.view.frame));
    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 160, 40)];
    self.emptyLabel.text = @"No Live available";
    self.emptyLabel.center = self.cachedEmptyCenter;
    [self.view addSubview:self.emptyLabel];
}
@end

// Use the exact runtime name from the app. The production +load finds it.
@interface _TtC7Clapper24TRLivePageViewController : PCLiveTestBaseController
@end
@implementation _TtC7Clapper24TRLivePageViewController
@end

@interface PCLiveTestAuthController : PCLiveTestBaseController
@end
@implementation PCLiveTestAuthController
@end

@interface PCLiveTestViewport : UIView
@property(nonatomic, strong) UIViewController *rootViewController;
@end
@implementation PCLiveTestViewport
- (BOOL)isKeyWindow { return NO; }
@end

// Exercise both production implementations; no duplicate scaling algorithm.
#import "ClapperLayout.m"
#import "ClapperLiveLayout.m"

static void PCLiveRequire(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(1);
    }
}

static BOOL PCLiveNear(CGFloat a, CGFloat b) {
    return fabs(a - b) < 0.01;
}

static void PCLiveTestWindowLayout(id object, SEL selector) {
    (void)selector;
    PCLiveTestViewport *viewport = object;
    UIView *canvas = viewport.rootViewController.view;
    while (canvas.superview != nil && canvas.superview != viewport) {
        canvas = canvas.superview;
    }
    canvas.frame = viewport.bounds;
    [canvas setNeedsLayout];
    [canvas layoutIfNeeded];
}

int main(void) {
    @autoreleasepool {
        BOOL patched = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        _TtC7Clapper24TRLivePageViewController *live = [_TtC7Clapper24TRLivePageViewController new];
        [live loadViewIfNeeded];
        PCLiveRequire(live.view == live.createdRoot, "normalization must keep the original root view");
        PCLiveRequire(live.didLoadCount == 1, "viewDidLoad must run exactly once");
        CGSize expected = patched ? CGSizeMake(390, 844) : CGSizeMake(780, 1688);
        PCLiveRequire(CGSizeEqualToSize(live.view.bounds.size, expected), "unexpected initial Live canvas");
        PCLiveRequire(CGSizeEqualToSize(live.view.frame.size, expected) &&
                      CGPointEqualToPoint(live.view.frame.origin, CGPointZero), "frame origin and size must match the logical canvas");
        PCLiveRequire(PCLiveNear(live.cachedEmptyCenter.x, expected.width / 2) &&
                      PCLiveNear(live.cachedEmptyCenter.y, expected.height / 2), "empty-state position must be cached after normalization");
        [live loadViewIfNeeded];
        PCLiveRequire(live.didLoadCount == 1, "reloading an existing view must not rebuild it");

        PCLiveTestAuthController *auth = [PCLiveTestAuthController new];
        [auth loadViewIfNeeded];
        PCLiveRequire(CGSizeEqualToSize(auth.view.bounds.size, CGSizeMake(780, 1688)), "authentication controllers must remain untouched");
        PCLiveRequire(class_getMethodImplementation(UIViewController.class, @selector(loadView)) == PCLiveUIKitLoadBeforeHooks &&
                      class_getMethodImplementation(PCLiveTestBaseController.class, @selector(loadView)) == PCLiveTestBaseLoadBeforeHooks,
                      "the shared UIKit/base methods must not be replaced");
        PCLiveRequire(!PCInstallLiveLayout(PCLiveTestAuthController.class), "the installer must refuse another class");

        if (patched) {
            PCLiveRequire(PCInstallLiveLayout(live.class), "repeated installation must be idempotent");
            PCLiveTestViewport *viewport = [[PCLiveTestViewport alloc] initWithFrame:CGRectMake(0, 0, 780, 1688)];
            UIView *container = [[UIView alloc] initWithFrame:viewport.bounds];
            [viewport addSubview:container];
            [container addSubview:live.view];
            live.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            // UIKit attaches the prepared controller to its physical viewport.
            // Cached child coordinates must survive this later assignment.
            live.view.frame = viewport.bounds;
            viewport.rootViewController = live;
            PCPhoneWindow = (UIWindow *)viewport;
            PCPhoneContainers = [NSHashTable weakObjectsHashTable];
            PCOriginalWindowLayout = PCLiveTestWindowLayout;
            for (NSNumber *factor in @[@2.0, @1.0, @1.5, @2.0]) {
                CGFloat scale = factor.doubleValue;
                viewport.bounds = CGRectMake(0, 0, 390 * scale, 844 * scale);
                PCLayoutPhoneWindow((UIWindow *)viewport, @selector(layoutSubviews));
                PCLiveRequire(CGSizeEqualToSize(live.view.bounds.size, CGSizeMake(390, 844)), "zoom must keep Live's logical bounds");
                PCLiveRequire(PCLiveNear(live.emptyLabel.center.x, 195) && PCLiveNear(live.emptyLabel.center.y, 422),
                              "zoom must not move the cached empty-state center");
                CGPoint point = [live.view convertPoint:live.emptyLabel.center toView:viewport];
                PCLiveRequire(PCLiveNear(point.x, 195 * scale) && PCLiveNear(point.y, 422 * scale),
                              "the existing root scaler must center the empty state at every zoom");
                PCLiveRequire(CGRectContainsPoint(viewport.bounds, point), "the empty state must remain visible");
            }
            puts("PASS: Live loads on 390x844 before viewDidLoad; cached empty state stays centered at 1x/1.5x/2x; auth/base controllers unchanged");
        } else {
            PCLiveRequire(PCLiveOriginalLoadView == NULL, "another bundle must not install the Live hook");
            puts("PASS: unrelated bundle keeps the original Live lifecycle");
        }
    }
    return 0;
}
