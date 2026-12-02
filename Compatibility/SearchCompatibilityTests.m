// SPDX-License-Identifier: GPL-3.0-or-later
// Native UIKit fixtures, with no real window, account, query service or network.
#define PC_SEARCH_COMPAT_TEST 1
#pragma clang diagnostic ignored "-Wunused-variable"
#import "ClapperSearchCompatibility.m"
#import <stdlib.h>

static void check(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static void pump(NSTimeInterval duration) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:duration];
    while (end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
@interface PCSearchFixtureView : UIView
@property(nonatomic, weak) UIView *fixtureWindow;
@property(nonatomic) NSUInteger layoutCalls;
@end
@implementation PCSearchFixtureView
- (UIWindow *)window { return (UIWindow *)self.fixtureWindow; }
- (void)layoutIfNeeded { self.layoutCalls++; }
@end
__attribute__((objc_runtime_name("TYPagerController")))
@interface PCSearchFixturePager : UIViewController
@property(nonatomic, weak) id dataSource;
@property(nonatomic) NSInteger curIndex, countOfControllers;
@property(nonatomic) NSUInteger scrollCalls;
@property(nonatomic) NSUInteger reloadCalls;
@property(nonatomic) BOOL repairAllowed, reloadPopulates;
@property(nonatomic, copy) void (^onReload)(void);
- (void)scrollToControllerAtIndex:(NSInteger)index animate:(BOOL)animated;
- (void)reloadData;
@end
@implementation PCSearchFixturePager
- (void)scrollToControllerAtIndex:(NSInteger)index animate:(BOOL)animated {
    check(index == 0 && !animated, "repair uses real first tab without animation");
    self.scrollCalls++;
    if (self.repairAllowed) self.curIndex = index;
}
- (void)reloadData {
    self.reloadCalls++;
    if (self.reloadPopulates) self.countOfControllers = 2;
    if (self.onReload != nil) self.onReload();
}
@end
__attribute__((objc_runtime_name("Clapper.TRSearchViewController")))
@interface PCSearchFixtureController : UIViewController {
@public
    id pagerController;
    id backButton, searchBar, searchTabView, historyView, searchHistoryDSM;
    id controllerArray, searchUserVc, searchVideoVc;
}
@property(nonatomic) NSInteger expectedCount;
@property(nonatomic) NSUInteger searchCalls, clearCalls;
@property(nonatomic, copy) NSString *query, *lastQuery;
- (void)searchText;
- (void)searchTextAndClearHistoryView;
- (NSInteger)numberOfControllersInPagerController;
@end
@implementation PCSearchFixtureController
- (void)dealloc {
    ((PCSearchFixtureView *)self.viewIfLoaded).fixtureWindow = nil;
    PCSearchFixturePager *pager = pagerController;
    ((PCSearchFixtureView *)pager.viewIfLoaded).fixtureWindow = nil;
}
- (NSInteger)numberOfControllersInPagerController { return self.expectedCount; }
- (void)nativeSearchBody {
    PCSearchFixturePager *pager = pagerController;
    check(pager.curIndex >= 0 && pager.curIndex < (NSInteger)[controllerArray count], "original Swift subscript receives a valid index");
    self.searchCalls++; self.lastQuery = self.query;
}
- (void)searchText { [self nativeSearchBody]; }
- (void)searchTextAndClearHistoryView {
    // Model the app's direct Swift-helper call: it bypasses the ObjC searchText
    // selector, so guarding only searchText would leave the reported trap.
    [self nativeSearchBody]; self.clearCalls++;
}
@end
@interface PCSearchOtherController : PCSearchFixtureController @end
@implementation PCSearchOtherController @end
@interface PCSearchBadSignatures : NSObject
- (NSInteger)wrongReturn;
- (void)wrongArgument:(NSInteger)argument;
@end
@implementation PCSearchBadSignatures
- (NSInteger)wrongReturn { return 0; }
- (void)wrongArgument:(NSInteger)argument { (void)argument; }
@end

static char PCSearchFixtureWindowKey;
static PCSearchFixtureController *fixture(Class kind, NSInteger index) {
    PCSearchFixtureController *controller = [kind new];
    UIView *window = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
    PCSearchFixtureView *root = [[PCSearchFixtureView alloc] initWithFrame:window.bounds];
    PCSearchFixtureView *pagerView = [[PCSearchFixtureView alloc] initWithFrame:window.bounds];
    [root addSubview:pagerView]; controller.view = root;
    objc_setAssociatedObject(controller, &PCSearchFixtureWindowKey, window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PCSearchFixturePager *pager = [PCSearchFixturePager new];
    pager.view = pagerView; pager.curIndex = index; pager.countOfControllers = 2;
    pager.repairAllowed = YES; pager.dataSource = controller;
    controller->pagerController = pager;
    controller->controllerArray = @[[UIViewController new], [UIViewController new]];
    controller.expectedCount = 2; controller.query = @"fixture query";
    root.fixtureWindow = window; pagerView.fixtureWindow = window;
    return controller;
}
static PCSearchFixturePager *pagerOf(PCSearchFixtureController *controller) { return controller->pagerController; }
static void navigateAway(PCSearchFixtureController *controller) {
    ((PCSearchFixtureView *)controller.view).fixtureWindow = nil;
    ((PCSearchFixtureView *)pagerOf(controller).view).fixtureWindow = nil;
}

int main(void) {
    @autoreleasepool {
        check((size_t)ivar_getOffset(class_getInstanceVariable(PCSearchFixtureController.class, "pagerController")) >=
            class_getInstanceSize(UIViewController.class), "named ivar follows the runtime-adjusted UIKit base");
        if (!PCSearchScope()) {
            check(!PCSearchInstall(), "unrelated bundle is not hooked");
            PCSearchFixtureController *other = fixture(PCSearchFixtureController.class, 1);
            [other searchTextAndClearHistoryView];
            check(other.searchCalls == 1 && other.clearCalls == 1 && pagerOf(other).scrollCalls == 0, "unrelated search remains unchanged");
            puts("PASS: unrelated app search unchanged"); return 0;
        }
        check(!PCSearchExactClass(PCSearchOtherController.class), "unrelated or subclassed search class excluded");
        check(!PCSearchSignature(class_getInstanceMethod(PCSearchBadSignatures.class, @selector(wrongReturn)), "v", @[]), "return signature checked");
        check(!PCSearchSignature(class_getInstanceMethod(PCSearchBadSignatures.class, @selector(wrongArgument:)), "v", @[@"B"]), "argument signature checked");
        check(PCSearchInstall(), "verified native search methods hooked");
        check(PCSearchInstall(), "installation is idempotent");

        PCSearchFixtureController *negative = fixture(PCSearchFixtureController.class, -1);
        [negative searchTextAndClearHistoryView];
        check(negative.searchCalls == 1 && negative.clearCalls == 1 && pagerOf(negative).curIndex == 0 &&
            pagerOf(negative).scrollCalls == 1, "delayed clear-history path repairs initial negative index before direct Swift helper");

        PCSearchFixtureController *cold = fixture(PCSearchFixtureController.class, -1);
        PCSearchFixturePager *coldPager = pagerOf(cold);
        coldPager.countOfControllers = 0; coldPager.reloadPopulates = YES;
        coldPager.view.hidden = YES; // Native history may still cover a loaded pager.
        [cold searchTextAndClearHistoryView];
        check(cold.searchCalls == 1 && cold.clearCalls == 1 && coldPager.reloadCalls == 1 &&
            coldPager.countOfControllers == 2 && coldPager.curIndex == 0 && coldPager.scrollCalls == 1,
            "cold native-like pager needs reload before selecting and searching its actual first child");
        check(coldPager.view.hidden, "readiness never changes native pager visibility");
        pump(0.07); check(cold.searchCalls == 1 && coldPager.reloadCalls == 1, "completed cold search neither reloads nor dispatches twice");

        PCSearchFixtureController *reentrant = fixture(PCSearchFixtureController.class, -1);
        PCSearchFixturePager *reentrantPager = pagerOf(reentrant);
        reentrantPager.countOfControllers = 0; reentrantPager.reloadPopulates = YES;
        __weak PCSearchFixtureController *weakReentrant = reentrant;
        reentrantPager.onReload = ^{ [weakReentrant searchTextAndClearHistoryView]; };
        [reentrant searchText]; pump(0.07);
        check(reentrant.searchCalls == 1 && reentrant.clearCalls == 1 && reentrantPager.reloadCalls == 1,
            "native reload callback coalesces into the latest selector without recursive query or reload");

        PCSearchFixtureController *tabOne = fixture(PCSearchFixtureController.class, 1);
        [tabOne searchText];
        check(tabOne.searchCalls == 1 && tabOne.clearCalls == 0 && pagerOf(tabOne).curIndex == 1 && pagerOf(tabOne).scrollCalls == 0,
            "valid second tab and original selector preserved");

        PCSearchFixtureController *pending = fixture(PCSearchFixtureController.class, -1);
        pagerOf(pending).countOfControllers = 0;
        pending.query = @"old fixture query";
        [pending searchText]; [pending searchTextAndClearHistoryView];
        pending.query = @"latest fixture query";
        pump(0.08);
        check(pending.searchCalls == 0 && pagerOf(pending).reloadCalls == 2,
            "unpopulated pager never reaches original search and reload is bounded per request");
        pagerOf(pending).countOfControllers = 2;
        pump(0.12);
        check(pending.searchCalls == 1 && pending.clearCalls == 1 && [pending.lastQuery isEqualToString:@"latest fixture query"],
            "latest selector coalesces pending work and native query stays current");
        pump(0.08); check(pending.searchCalls == 1, "stale callbacks cannot duplicate a completed query");

        PCSearchFixtureController *lateRepair = fixture(PCSearchFixtureController.class, -1);
        pagerOf(lateRepair).repairAllowed = NO;
        [lateRepair searchTextAndClearHistoryView];
        pump(0.06); check(lateRepair.searchCalls == 0, "pager may postpone first-tab selection");
        pagerOf(lateRepair).repairAllowed = YES;
        pump(0.10); check(lateRepair.searchCalls == 1, "deferred first layout retries without losing the query");

        PCSearchFixtureController *gone = fixture(PCSearchFixtureController.class, -1);
        pagerOf(gone).countOfControllers = 0; [gone searchTextAndClearHistoryView];
        navigateAway(gone); pagerOf(gone).countOfControllers = 2;
        pump(0.09); check(gone.searchCalls == 0 && !PCSearchState(gone).pending, "navigation away cancels pending search");

        __weak PCSearchFixtureController *released;
        @autoreleasepool {
            PCSearchFixtureController *temporary = fixture(PCSearchFixtureController.class, -1);
            pagerOf(temporary).countOfControllers = 0; [temporary searchText]; released = temporary;
        }
        check(released == nil, "retry retains no view controller"); pump(0.07);

        PCSearchFixtureController *outside = fixture(PCSearchFixtureController.class, 2);
        [outside searchTextAndClearHistoryView];
        pump(PCSearchRetryLimit + 0.12);
        check(outside.searchCalls == 0 && !PCSearchState(outside).pending && PCSearchTestWarnings == 1,
            "upper out-of-bounds index ends with one graceful warning instead of a trap");

        PCSearchFixtureController *wrongCount = fixture(PCSearchFixtureController.class, -1);
        wrongCount.expectedCount = 3; [wrongCount searchText];
        check(wrongCount.searchCalls == 0 && pagerOf(wrongCount).scrollCalls == 0 && pagerOf(wrongCount).reloadCalls == 0,
            "unknown native controller contract is not indexed, reloaded or repaired");
        navigateAway(wrongCount); pump(0.07);

        PCSearchFixtureController *otherClass = fixture(PCSearchOtherController.class, 1);
        [otherClass searchText];
        check(otherClass.searchCalls == 1 && pagerOf(otherClass).scrollCalls == 0, "subclass receives original behavior only");
        puts("PASS: cold-pager reload, hidden pager, reload reentrancy, negative and upper-bound guards,");
        puts("      deferred readiness, current query, coalescing,");
        puts("      valid tab preservation, weak lifetime, navigation cancellation, bounded failure and native contracts");
    }
    return 0;
}
