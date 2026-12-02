// SPDX-License-Identifier: GPL-3.0-or-later
// Model recognizer values without synthesizing or dispatching any input events.
#import "ClapperLiveScroll.m"
#import <assert.h>

__attribute__((objc_runtime_name("mars_ios_base.HeeeNoScreenShotView")))
@interface PCScrollRoot : UIView {
@public
    UITextField *textField;
    UIView *clearView;
}
@property(nonatomic, weak) UIWindow *testWindow;
@property(nonatomic) BOOL testHidden;
@end
@implementation PCScrollRoot
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        textField = [[UITextField alloc] initWithFrame:self.bounds];
        textField.secureTextEntry = YES;
        [self addSubview:textField];
        UIView *canvas = textField.subviews.firstObject;
        assert(canvas != nil);
        canvas.userInteractionEnabled = YES;
        clearView = [[UIView alloc] initWithFrame:self.bounds];
        [canvas addSubview:clearView];
        [self layoutIfNeeded];
    }
    return self;
}
- (UIWindow *)window { return self.testWindow; }
- (BOOL)isHidden { return self.testHidden || [super isHidden]; }
@end

__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCScrollController : UIViewController
@property(nonatomic) NSUInteger appearances;
@property(nonatomic) BOOL lastAnimated;
@property(nonatomic) BOOL originalSawBridge;
@property(nonatomic) NSUInteger swipeCalls;
@property(nonatomic, strong) UISwipeGestureRecognizer *lastSwipe;
@property(nonatomic, strong) UIViewController *testPresented;
@end
@implementation PCScrollController
- (void)viewDidAppear:(BOOL)animated {
    self.appearances++;
    self.lastAnimated = animated;
    self.originalSawBridge = objc_getAssociatedObject(self.view, &PCLiveScrollBridgeKey) != nil;
}
- (UIViewController *)presentedViewController { return self.testPresented; }
- (void)handleSwipe:(UISwipeGestureRecognizer *)swipe { self.swipeCalls++; self.lastSwipe = swipe; }
- (void)wrongAction:(NSInteger)value { (void)value; }
- (id)wrongReturn:(id)value { return value; }
@end

@interface PCScrollPan : UIPanGestureRecognizer
@property(nonatomic) CGPoint testMovement;
@property(nonatomic) CGPoint testVelocity;
@property(nonatomic) CGPoint testLocation;
@property(nonatomic) NSUInteger testTouches;
@property(nonatomic) UIGestureRecognizerState testState;
@end
@implementation PCScrollPan
- (CGPoint)translationInView:(UIView *)view { (void)view; return self.testMovement; }
- (CGPoint)velocityInView:(UIView *)view { (void)view; return self.testVelocity; }
- (CGPoint)locationInView:(UIView *)view { (void)view; return self.testLocation; }
- (NSUInteger)numberOfTouches { return self.testTouches; }
- (UIGestureRecognizerState)state { return self.testState; }
@end

@interface PCScrollDelegate : NSObject <UIGestureRecognizerDelegate>
@end
@implementation PCScrollDelegate
@end

static BOOL PCScrollRun(PCLiveScrollBridge *bridge, PCScrollPan *pan, CGFloat x, CGFloat y, NSUInteger touches) {
    pan.testTouches = touches;
    pan.testMovement = CGPointMake(x < 0 ? -8 : 8, 0);
    pan.testVelocity = CGPointZero;
    if (![bridge gestureRecognizerShouldBegin:pan]) return NO;
    pan.testState = UIGestureRecognizerStateBegan;
    [bridge handlePan:pan];
    pan.testMovement = CGPointMake(x, y);
    pan.testState = UIGestureRecognizerStateChanged;
    [bridge handlePan:pan];
    [bridge handlePan:pan];
    pan.testState = UIGestureRecognizerStateEnded;
    [bridge handlePan:pan];
    [bridge handlePan:pan];
    return YES;
}

static void (*PCScrollOuterOriginal)(id, SEL, BOOL);
static void PCScrollOuterAppear(id object, SEL selector, BOOL animated) { PCScrollOuterOriginal(object, selector, animated); }

int main(void) {
    @autoreleasepool {
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        IMP baseAppear = class_getMethodImplementation(UIViewController.class, @selector(viewDidAppear:));
        assert(PCInstallLiveScroll(PCScrollController.class) == scoped);
        assert(PCInstallLiveScroll(PCScrollController.class) == scoped);
        assert(!PCInstallLiveScroll(UIViewController.class));
        assert(!PCLiveScrollMethodMatches(NULL, "v", "@"));
        assert(!PCLiveScrollMethodMatches(class_getInstanceMethod(PCScrollController.class, @selector(wrongAction:)), "v", "@"));
        assert(!PCLiveScrollMethodMatches(class_getInstanceMethod(PCScrollController.class, @selector(wrongReturn:)), "v", "@"));
        if (scoped) {
            Method method = class_getInstanceMethod(PCScrollController.class, @selector(viewDidAppear:));
            PCScrollOuterOriginal = (void *)method_getImplementation(method);
            method_setImplementation(method, (IMP)PCScrollOuterAppear);
            assert(PCInstallLiveScroll(PCScrollController.class));
            assert(method_getImplementation(method) == (IMP)PCScrollOuterAppear);
        }

        PCScrollController *controller = [PCScrollController new];
        PCScrollRoot *root = [[PCScrollRoot alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        UIView *viewport = [[UIView alloc] initWithFrame:root.bounds];
        controller.view = root;
        [viewport addSubview:root];
        PCScrollDelegate *originalDelegate = [PCScrollDelegate new];
        UISwipeGestureRecognizer *left = [[UISwipeGestureRecognizer alloc] initWithTarget:controller action:@selector(handleSwipe:)];
        left.direction = UISwipeGestureRecognizerDirectionLeft;
        left.delegate = originalDelegate;
        UISwipeGestureRecognizer *right = [[UISwipeGestureRecognizer alloc] initWithTarget:controller action:@selector(handleSwipe:)];
        right.direction = UISwipeGestureRecognizerDirectionRight;
        right.delegate = originalDelegate;
        [root addGestureRecognizer:left];
        [root addGestureRecognizer:right];
        [controller viewDidAppear:YES];
        assert(controller.appearances == 1 && controller.lastAnimated && !controller.originalSawBridge);
        PCLiveScrollBridge *bridge = objc_getAssociatedObject(root, &PCLiveScrollBridgeKey);
        assert((bridge != nil) == scoped);
        if (!scoped) {
            assert(root.gestureRecognizers.count == 2 && controller.swipeCalls == 0);
            puts("PASS: unrelated bundle leaves Live gestures and actions untouched");
            return 0;
        }
        [controller viewDidAppear:NO];
        assert(controller.appearances == 2 && !controller.lastAnimated && controller.originalSawBridge);
        assert(root.gestureRecognizers.count == 3 && bridge.controller == controller && bridge.root == root);
        assert(bridge.pan.allowedScrollTypesMask == UIScrollTypeMaskAll && bridge.pan.maximumNumberOfTouches == 1);
        assert(!bridge.pan.cancelsTouchesInView && !bridge.pan.delaysTouchesBegan && !bridge.pan.delaysTouchesEnded);

        // Match the app's two-page driver: horizontal paging, scrollEnabled NO.
        UIScrollView *driver = [[UIScrollView alloc] initWithFrame:root.bounds];
        driver.contentSize = CGSizeMake(780, 844);
        driver.pagingEnabled = YES;
        driver.scrollEnabled = NO;
        [root->clearView addSubview:driver];
        UIView *body = [[UIView alloc] initWithFrame:root.bounds];
        [driver addSubview:body];
        UIButton *giftButton = [UIButton buttonWithType:UIButtonTypeSystem];
        giftButton.frame = CGRectMake(300, 750, 60, 40);
        [body addSubview:giftButton];
        UITextField *comment = [[UITextField alloc] initWithFrame:CGRectMake(10, 700, 200, 44)];
        [body addSubview:comment];
        UIScrollView *giftPages = [[UIScrollView alloc] initWithFrame:CGRectMake(100, 300, 200, 100)];
        giftPages.contentSize = CGSizeMake(600, 100);
        [body addSubview:giftPages];
        UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
        layout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
        UICollectionView *giftGrid = [[UICollectionView alloc] initWithFrame:CGRectMake(100, 500, 200, 100) collectionViewLayout:layout];
        [body addSubview:giftGrid];
        assert(PCLiveScrollDecorativeField(root) == root->textField);
        assert([bridge allowsHitView:body] && ![bridge allowsHitView:comment] && ![bridge allowsHitView:giftButton]);
        assert(![bridge allowsHitView:giftPages] && ![bridge allowsHitView:giftGrid]);

        UIPanGestureRecognizer *installed = bridge.pan;
        [root removeGestureRecognizer:installed];
        PCScrollPan *pan = [PCScrollPan new];
        bridge.pan = pan;
        [root addGestureRecognizer:pan];
        // Keep UIKit construction windowless. Model only the public visibility,
        // coordinate-conversion and hit-testing surface used by the bridge.
        root.testWindow = (UIWindow *)viewport;
        pan.testLocation = CGPointMake(50, 200);
        assert(PCScrollRun(bridge, pan, 90, 2, 0));
        assert(controller.swipeCalls == 1 && controller.lastSwipe == right);
        assert(PCScrollRun(bridge, pan, -90, 2, 1));
        assert(controller.swipeCalls == 2 && controller.lastSwipe == left);
        assert(PCScrollRun(bridge, pan, 20, 0, 0) && controller.swipeCalls == 2);
        assert(!PCScrollRun(bridge, pan, 90, 0, 2) && controller.swipeCalls == 2);
        pan.testMovement = CGPointMake(2, 30);
        pan.testTouches = 0;
        assert(![bridge gestureRecognizerShouldBegin:pan]);
        pan.testMovement = CGPointMake(1, 0);
        assert(![bridge gestureRecognizerShouldBegin:pan]);
        root.testWindow = nil;
        left.enabled = NO;
        root.testWindow = (UIWindow *)viewport;
        assert(!PCScrollRun(bridge, pan, -90, 0, 0) && controller.swipeCalls == 2);
        root.testWindow = nil;
        left.enabled = YES;
        UISwipeGestureRecognizer *duplicate = [UISwipeGestureRecognizer new];
        duplicate.direction = UISwipeGestureRecognizerDirectionLeft;
        [root addGestureRecognizer:duplicate];
        root.testWindow = (UIWindow *)viewport;
        assert(!PCScrollRun(bridge, pan, -90, 0, 0));
        root.testWindow = nil;
        [root removeGestureRecognizer:duplicate];
        root.testWindow = (UIWindow *)viewport;
        for (NSValue *point in @[[NSValue valueWithCGPoint:CGPointMake(150, 350)],
                [NSValue valueWithCGPoint:CGPointMake(150, 550)],
                [NSValue valueWithCGPoint:CGPointMake(100, 720)],
                [NSValue valueWithCGPoint:CGPointMake(330, 770)]]) {
            pan.testLocation = point.CGPointValue;
            assert(!PCScrollRun(bridge, pan, 90, 0, 0));
        }
        pan.testLocation = CGPointMake(50, 200);
        root.testWindow = nil;
        UIView *overlay = [[UIView alloc] initWithFrame:viewport.bounds];
        [viewport addSubview:overlay];
        root.testWindow = (UIWindow *)viewport;
        assert(!PCScrollRun(bridge, pan, 90, 0, 0));
        root.testWindow = nil;
        [overlay removeFromSuperview];
        root.testWindow = (UIWindow *)viewport;
        root.testHidden = YES;
        assert(!PCScrollRun(bridge, pan, 90, 0, 0));
        root.testHidden = NO;
        controller.testPresented = [UIViewController new];
        assert(!PCScrollRun(bridge, pan, 90, 0, 0));
        controller.testPresented = nil;
        root.testWindow = nil;
        controller.view = [UIView new];
        assert(!PCScrollRun(bridge, pan, 90, 0, 0));
        controller.view = root;
        root->textField.secureTextEntry = NO;
        root.testWindow = (UIWindow *)viewport;
        assert(PCScrollRun(bridge, pan, 90, 0, 1) && controller.swipeCalls == 3);
        assert(left.enabled && right.enabled && left.delegate == originalDelegate && right.delegate == originalDelegate);
        assert(left.state == UIGestureRecognizerStatePossible && right.state == UIGestureRecognizerStatePossible);
        assert(left.direction == UISwipeGestureRecognizerDirectionLeft && right.direction == UISwipeGestureRecognizerDirectionRight);
        assert(!root->textField.secureTextEntry && comment.userInteractionEnabled && giftPages.scrollEnabled && !driver.scrollEnabled);
        assert(class_getMethodImplementation(UIViewController.class, @selector(viewDidAppear:)) == baseAppear);
        puts("PASS: Live pointer/scroll bridge, secure proxy, two-page driver, child controls, scopes, signatures and original lifecycle");
    }
    return 0;
}
