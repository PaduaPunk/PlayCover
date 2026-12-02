// SPDX-License-Identifier: GPL-3.0-or-later
// Exercise production navigation/scan code with windowless UIKit views and an
// in-memory reader fixture. No app models, accounts, network or input events.
#define PC_GOAL_FILTER_TEST 1
#import "ClapperLiveGoalFilter.m"
#import <assert.h>

@interface PCGoalTestEntry : NSObject
@property(nonatomic) NSInteger sourceIndex;
@property(nonatomic, weak) NSObject *model;
@end
@implementation PCGoalTestEntry @end
@interface PCGoalTestCandidate : PCGoalTestEntry <PCGoalCandidate>
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *goalDescription;
@property(nonatomic) NSInteger target;
@end
@implementation PCGoalTestCandidate @end
@interface PCGoalTestSnapshot : NSObject <PCGoalSnapshot>
@property(nonatomic) NSInteger totalCount, unknownCount, selectedIndex;
@property(nonatomic, strong) NSArray<id<PCGoalCandidate>> *candidates;
@end
@implementation PCGoalTestSnapshot @end

@class PCGoalTestPage;
@interface PCGoalTestTable : UIView
@property(nonatomic, weak) id dataSource, delegate;
@property(nonatomic) CGPoint contentOffset;
@property(nonatomic, getter=isTracking) BOOL tracking;
@property(nonatomic, getter=isDragging) BOOL dragging;
@property(nonatomic, getter=isDecelerating) BOOL decelerating;
@property(nonatomic) BOOL refuseScroll, wrongCenter;
@property(nonatomic) NSUInteger scrollCalls;
@property(nonatomic, copy) void (^onScroll)(void);
- (NSInteger)numberOfSections;
- (NSInteger)numberOfRowsInSection:(NSInteger)section;
- (UIEdgeInsets)adjustedContentInset;
- (CGRect)rectForRowAtIndexPath:(NSIndexPath *)path;
- (NSIndexPath *)indexPathForRowAtPoint:(CGPoint)point;
- (void)scrollToRowAtIndexPath:(NSIndexPath *)path atScrollPosition:(UITableViewScrollPosition)position animated:(BOOL)animated;
@end

__attribute__((objc_runtime_name("Clapper.TRLivePageViewController")))
@interface PCGoalTestPage : UIViewController
@property(nonatomic, strong) NSMutableArray<NSObject *> *models;
@property(nonatomic, strong) NSMutableIndexSet *positiveRows;
@property(nonatomic) NSInteger selected;
@property(nonatomic) NSUInteger appearCalls, rowCalls, finishCalls, dragCalls;
@property(nonatomic) BOOL finishUpdatesSelected;
@end
@implementation PCGoalTestPage
- (void)viewDidAppear:(BOOL)animated { (void)animated; self.appearCalls++; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    (void)table; (void)section; self.rowCalls++; return self.models.count;
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    self.finishCalls++;
    if (self.finishUpdatesSelected) self.selected = (NSInteger)llround(scroll.contentOffset.y / scroll.bounds.size.height);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
    (void)scroll; (void)decelerate; self.dragCalls++;
}
@end
@implementation PCGoalTestTable
- (NSInteger)numberOfSections { return 1; }
- (NSInteger)numberOfRowsInSection:(NSInteger)section { return [(PCGoalTestPage *)self.dataSource tableView:(id)self numberOfRowsInSection:section]; }
- (UIEdgeInsets)adjustedContentInset { return UIEdgeInsetsZero; }
- (CGRect)rectForRowAtIndexPath:(NSIndexPath *)path { return CGRectMake(0, path.row * 844, 390, 844); }
- (NSIndexPath *)indexPathForRowAtPoint:(CGPoint)point {
    NSInteger row = (NSInteger)floor(point.y / 844);
    return self.wrongCenter ? nil : [NSIndexPath indexPathForRow:row inSection:0];
}
- (void)setContentOffset:(CGPoint)offset {
    _contentOffset = offset;
    CGRect bounds = self.bounds; bounds.origin = offset; self.bounds = bounds;
}
- (void)scrollToRowAtIndexPath:(NSIndexPath *)path atScrollPosition:(UITableViewScrollPosition)position animated:(BOOL)animated {
    assert(position == UITableViewScrollPositionTop && !animated);
    self.scrollCalls++;
    if (!self.refuseScroll) self.contentOffset = CGPointMake(0, path.row * 844);
    if (self.onScroll != nil) self.onScroll();
}
@end

__attribute__((objc_runtime_name("PCClapperLiveGoalReflection")))
@interface PCGoalTestReader : NSObject <PCGoalReader>
@end
@implementation PCGoalTestReader
+ (id<PCGoalSnapshot>)snapshotForPage:(PCGoalTestPage *)page {
    PCGoalTestSnapshot *snapshot = [PCGoalTestSnapshot new];
    snapshot.totalCount = page.models.count;
    snapshot.selectedIndex = page.selected;
    snapshot.unknownCount = snapshot.totalCount - page.positiveRows.count;
    NSMutableArray *candidates = [NSMutableArray new];
    [page.positiveRows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        (void)stop;
        if (row >= page.models.count) return;
        PCGoalTestCandidate *candidate = [PCGoalTestCandidate new];
        candidate.sourceIndex = row; candidate.model = page.models[row];
        candidate.title = @"Live con meta"; candidate.goalDescription = @"Meta"; candidate.target = 100;
        [candidates addObject:candidate];
    }];
    snapshot.candidates = candidates;
    return snapshot;
}
+ (NSInteger)sourceRowForEntry:(PCGoalTestEntry *)entry inPage:(PCGoalTestPage *)page {
    if (entry.model == nil) return -1;
    NSUInteger index = [page.models indexOfObjectIdenticalTo:entry.model];
    if (index == NSNotFound || [page.models indexOfObjectIdenticalTo:entry.model inRange:NSMakeRange(index + 1, page.models.count - index - 1)] != NSNotFound) return -1;
    return (NSInteger)index;
}
+ (id)sourceEntryForRow:(NSInteger)row inPage:(PCGoalTestPage *)page {
    if (row < 0 || (NSUInteger)row >= page.models.count) return nil;
    PCGoalTestEntry *entry = [PCGoalTestEntry new];
    entry.sourceIndex = row; entry.model = page.models[row]; return entry;
}
+ (NSInteger)sourceRowForCandidate:(PCGoalTestCandidate *)candidate inPage:(PCGoalTestPage *)page {
    NSInteger row = [self sourceRowForEntry:candidate inPage:page];
    return row >= 0 && [page.positiveRows containsIndex:(NSUInteger)row] ? row : -1;
}
+ (NSInteger)observeRoom:(id)room inPage:(id)page { (void)room; (void)page; return 0; }
@end

@interface PCGoalTestFilter : PCGoalFilterController
@property(nonatomic, strong) PCGoalTestTable *fixtureTable;
@property(nonatomic, strong) NSMutableArray<void (^)(void)> *pending;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *delays;
@property(nonatomic) BOOL allowed, roomMatches, reportsPositive;
@property(nonatomic, copy) NSString *message;
@property(nonatomic) NSUInteger removeCalls;
@end
@implementation PCGoalTestFilter
- (BOOL)canOperate { return self.allowed; }
- (UITableView *)findTableForSnapshot:(id<PCGoalSnapshot>)snapshot { (void)snapshot; return (id)self.fixtureTable; }
- (void)afterDelay:(NSTimeInterval)delay perform:(void (^)(void))block { [self.delays addObject:@(delay)]; [self.pending addObject:[block copy]]; }
- (void)showCover:(NSString *)message { self.message = message; }
- (void)removeCover { self.message = nil; self.removeCalls++; }
- (void)queueRefresh { [self refresh]; }
- (NSInteger)observeCurrentRoom {
    PCGoalTestPage *page = (id)self.page;
    return self.roomMatches ? (self.reportsPositive && [page.positiveRows containsIndex:page.selected] ? 15 : 13) : 5;
}
@end

__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCGoalTestRoom : UIViewController
@property(nonatomic) NSUInteger appearCalls;
@end
@implementation PCGoalTestRoom
- (void)viewDidAppear:(BOOL)animated { (void)animated; self.appearCalls++; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveGoalEntry")))
@interface PCGoalTestGoalView : UIView
@property(nonatomic) NSUInteger layoutCalls;
@end
@implementation PCGoalTestGoalView
- (void)layoutSubviews { self.layoutCalls++; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveGiftView")))
@interface PCGoalTestGift : UIView @end
@implementation PCGoalTestGift @end
@interface PCGoalTestEditingField : UITextField @end
@implementation PCGoalTestEditingField
- (BOOL)isFirstResponder { return YES; }
@end

static PCGoalTestFilter *PCGoalMake(NSInteger count) {
    NSString *suite = [@"io.playcover.LiveGoalFilterTests." stringByAppendingString:NSUUID.UUID.UUIDString];
    PCGoalTestFilter *filter = [[PCGoalTestFilter alloc] initWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:suite]];
    [filter.defaults removePersistentDomainForName:suite];
    PCGoalTestPage *page = [PCGoalTestPage new];
    page.models = [NSMutableArray new]; page.positiveRows = [NSMutableIndexSet new];
    for (NSInteger index = 0; index < count; index++) [page.models addObject:[NSObject new]];
    page.finishUpdatesSelected = YES;
    UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; page.view = root;
    PCGoalTestTable *table = [[PCGoalTestTable alloc] initWithFrame:root.bounds];
    table.dataSource = page; table.delegate = page; [root addSubview:table];
    // Production holds Page weakly. A test-only associated owner keeps it alive.
    objc_setAssociatedObject(filter, @selector(page), page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    filter.page = page; filter.fixtureTable = table;
    filter.pending = [NSMutableArray new]; filter.delays = [NSMutableArray new];
    filter.allowed = YES; filter.roomMatches = YES; filter.reportsPositive = YES;
    return filter;
}
static void PCGoalRunOne(PCGoalTestFilter *filter) {
    assert(filter.pending.count > 0);
    void (^block)(void) = filter.pending.firstObject;
    [filter.pending removeObjectAtIndex:0]; block();
}
static void PCGoalDrain(PCGoalTestFilter *filter) {
    NSUInteger count = 0;
    while (filter.pending.count != 0) { assert(++count < 200); PCGoalRunOne(filter); }
}
static void (*PCGoalOuterOriginal)(id, SEL, BOOL);
static void PCGoalOuterAppear(id object, SEL selector, BOOL animated) { PCGoalOuterOriginal(object, selector, animated); }

int main(void) {
    @autoreleasepool {
        (void)PCGoalRetry; (void)PCGoalObservers;
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        IMP baseAppear = class_getMethodImplementation(UIViewController.class, @selector(viewDidAppear:));
        IMP baseLayout = class_getMethodImplementation(UIView.class, @selector(layoutSubviews));
        assert(!PCInstallGoalFilter(UIViewController.class));
        assert(PCInstallGoalFilter(PCGoalTestPage.class) == scoped);
        assert(PCInstallGoalFilter(PCGoalTestPage.class) == scoped);
        PCInstallGoalObservation(PCGoalTestRoom.class, PCGoalTestGoalView.class);
        assert(PCGoalRoomInstalled == scoped && PCGoalEntryInstalled == scoped);
        assert(class_getMethodImplementation(UIViewController.class, @selector(viewDidAppear:)) == baseAppear);
        assert(class_getMethodImplementation(UIView.class, @selector(layoutSubviews)) == baseLayout);
        PCGoalTestPage *hookPage = [PCGoalTestPage new];
        [hookPage viewDidAppear:NO]; assert(hookPage.appearCalls == 1);
        PCGoalTestRoom *room = [PCGoalTestRoom new]; [room viewDidAppear:NO]; assert(room.appearCalls == 1);
        PCGoalTestGoalView *goal = [PCGoalTestGoalView new]; [goal layoutSubviews]; assert(goal.layoutCalls == 1);
        if (!scoped) { puts("Live goal filter unrelated scope PASS"); return 0; }
        PCGoalOuterOriginal = (void *)class_getMethodImplementation(PCGoalTestPage.class, @selector(viewDidAppear:));
        class_replaceMethod(PCGoalTestPage.class, @selector(viewDidAppear:), (IMP)PCGoalOuterAppear, "v@:B");
        assert(PCInstallGoalFilter(PCGoalTestPage.class));
        [hookPage viewDidAppear:NO]; assert(hookPage.appearCalls == 2); // no IMP recapture cycle

        PCGoalTestFilter *filter = PCGoalMake(12);
        assert(!filter.enabled); // default OFF and isolated test defaults
        [filter toggleFilter:nil]; assert(filter.enabled && [filter.defaults boolForKey:PCGoalPreference]);
        [filter showAll:nil]; assert(!filter.enabled && ![filter.defaults boolForKey:PCGoalPreference]);
        PCGoalTestPage *page = (id)filter.page;
        [page.positiveRows addIndex:4];
        [filter searchMore:nil]; PCGoalDrain(filter);
        assert(!filter.searching && filter.enabled && page.selected == 4);
        assert(filter.searchAttempt == 5 && filter.fixtureTable.scrollCalls == 4 && page.finishCalls == 4);
        assert(filter.message == nil); // confirmed current room is revealed
        for (NSNumber *delay in filter.delays) assert(delay.doubleValue >= 0 && delay.doubleValue <= 1.5);

        filter = PCGoalMake(20); page = (id)filter.page;
        [filter searchMore:nil]; PCGoalDrain(filter);
        assert(!filter.searching && filter.searchAttempt == 10 && page.selected == 9);
        assert(page.finishCalls == 9 && filter.fixtureTable.scrollCalls == 9 && filter.message != nil);
        assert([filter.message containsString:@"No se confirmó"]);

        filter = PCGoalMake(3); page = (id)filter.page;
        [page.positiveRows addIndex:0]; [filter searchMore:nil];
        assert(!filter.searching && page.finishCalls == 0 && filter.message == nil);
        // A cached goal alone cannot reveal the current room while detail is incomplete.
        filter.reportsPositive = NO; filter.enabled = YES; [filter refresh]; assert(filter.message != nil);

        filter = PCGoalMake(4); page = (id)filter.page; filter.roomMatches = NO;
        [filter searchMore:nil]; PCGoalDrain(filter);
        assert(!filter.searching && page.finishCalls == 0 && filter.searchAttempt == 1);
        assert([filter.message containsString:@"qué sala"]);

        filter = PCGoalMake(20); page = (id)filter.page;
        [filter searchMore:nil]; [filter cancelSearch:nil]; PCGoalDrain(filter);
        assert(!filter.searching && page.finishCalls == 0);
        filter = PCGoalMake(20); page = (id)filter.page;
        [filter searchMore:nil]; filter.allowed = NO; PCGoalDrain(filter); // modal/inactive gate
        assert(!filter.searching && page.finishCalls == 0);
        filter = PCGoalMake(20); page = (id)filter.page;
        [filter searchMore:nil];
        while (page.finishCalls == 0) PCGoalRunOne(filter);
        [filter showAll:nil]; PCGoalDrain(filter);
        assert(!filter.searching && !filter.navigating && page.finishCalls == 1 && !filter.enabled && filter.message == nil);

        filter = PCGoalMake(20); filter.enabled = YES; [filter searchMore:nil];
        PCGoalFilter = filter; PCGoalBrowseGroupsRequested(); PCGoalFilter = nil; PCGoalDrain(filter);
        assert(!filter.searching && !filter.navigating && filter.enabled && ((PCGoalTestPage *)filter.page).finishCalls == 0);

        // Every failure below occurs BEFORE invoking the native finish callback.
        for (NSUInteger failure = 0; failure < 5; failure++) {
            filter = PCGoalMake(6); page = (id)filter.page; [page.positiveRows addIndex:2];
            if (failure == 0) filter.fixtureTable.refuseScroll = YES;
            if (failure == 1) filter.fixtureTable.wrongCenter = YES;
            if (failure == 2) filter.fixtureTable.onScroll = ^{ [page.models exchangeObjectAtIndex:2 withObjectAtIndex:3]; };
            if (failure == 3) filter.fixtureTable.onScroll = ^{ [page.models addObject:[NSObject new]]; };
            if (failure == 4) { __weak PCGoalTestFilter *weak = filter; filter.fixtureTable.onScroll = ^{ weak.allowed = NO; }; }
            id<PCGoalCandidate> candidate = [filter snapshot].candidates.firstObject;
            [filter navigateToCandidate:candidate automatic:NO]; PCGoalDrain(filter);
            assert(page.finishCalls == 0 && filter.message != nil && !filter.navigating);
        }
        filter = PCGoalMake(6); page = (id)filter.page; [page.positiveRows addIndex:2]; page.finishUpdatesSelected = NO;
        [filter navigateToCandidate:[filter snapshot].candidates.firstObject automatic:NO]; PCGoalDrain(filter);
        assert(page.finishCalls == 1 && page.selected == 0 && !filter.navigating && filter.message != nil);
        assert(filter.pending.count == 0); // bounded late verification cannot loop

        // Gift overlays and actual first-responder editors block; small/offscreen decorations do not.
        UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; root.clipsToBounds = YES;
        PCGoalTestGift *gift = [[PCGoalTestGift alloc] initWithFrame:CGRectMake(0, 500, 390, 344)]; [root addSubview:gift];
        assert(PCGoalBlockingContent(root));
        gift.frame = CGRectMake(0, 900, 390, 344); assert(!PCGoalBlockingContent(root));
        gift.frame = CGRectMake(0, 0, 100, 50); assert(!PCGoalBlockingContent(root));
        PCGoalTestEditingField *editor = [[PCGoalTestEditingField alloc] initWithFrame:CGRectMake(0, 0, 100, 40)]; [root addSubview:editor];
        assert(PCGoalBlockingContent(root)); editor.hidden = YES; assert(!PCGoalBlockingContent(root));
        puts("Live goal filter navigation, finite search, cancellation and UI guards PASS");
    }
    return 0;
}
