// SPDX-License-Identifier: GPL-3.0-or-later
// Present goal-bearing entries from the app's already decoded Live list.
// Never mutate Swift models, remap native rows, or issue networking requests.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <math.h>
#import <string.h>
#import <os/log.h>

@protocol PCGoalCandidate <NSObject>
@property(nonatomic, readonly) NSInteger sourceIndex;
@property(nonatomic, readonly, copy) NSString *title;
@property(nonatomic, readonly, copy) NSString *goalDescription;
@property(nonatomic, readonly) NSInteger target;
@end
@protocol PCGoalSnapshot <NSObject>
@property(nonatomic, readonly) NSInteger totalCount;
@property(nonatomic, readonly) NSInteger unknownCount;
@property(nonatomic, readonly) NSInteger selectedIndex;
@property(nonatomic, readonly, strong) NSArray<id<PCGoalCandidate>> *candidates;
@end
@protocol PCGoalReader <NSObject>
+ (id<PCGoalSnapshot>)snapshotForPage:(id)page;
+ (NSInteger)sourceRowForCandidate:(id<PCGoalCandidate>)candidate inPage:(id)page;
+ (NSInteger)observeRoom:(id)room inPage:(id)page;
+ (id)sourceEntryForRow:(NSInteger)row inPage:(id)page;
+ (NSInteger)sourceRowForEntry:(id)entry inPage:(id)page;
@end

static NSString *const PCGoalPreference = @"io.playcover.clapper.live-goals-only";
static NSString *const PCGoalMenuIdentifier = @"io.playcover.clapper.live-goals-menu";
static Class PCGoalPageClass;
static BOOL PCGoalInstalled;
static void (*PCGoalOriginalAppear)(id, SEL, BOOL);
static NSInteger (*PCGoalOriginalRows)(id, SEL, UITableView *, NSInteger);
static void (*PCGoalOriginalDecelerate)(id, SEL, UIScrollView *);
static void (*PCGoalOriginalDrag)(id, SEL, UIScrollView *, BOOL);
static NSMutableArray *PCGoalObservers;
static BOOL PCGoalRoomInstalled, PCGoalEntryInstalled;
static void (*PCGoalOriginalRoomAppear)(id, SEL, BOOL);
static void (*PCGoalOriginalEntryLayout)(id, SEL);
static BOOL PCGoalExactRoom(id object) {
    const char *name = object != nil ? class_getName(object_getClass(object)) : "";
    return strcmp(name, "Clapper.TRLiveRoomViewController") == 0 ||
           strcmp(name, "_TtC7Clapper24TRLiveRoomViewController") == 0;
}

static BOOL PCGoalExactPage(id page) {
    if (page == nil) return NO;
    const char *name = class_getName(object_getClass(page));
    return strcmp(name, "Clapper.TRLivePageViewController") == 0 ||
           strcmp(name, "_TtC7Clapper24TRLivePageViewController") == 0;
}

static Class<PCGoalReader> PCGoalReaderClass(void) {
    Class reader = NSClassFromString(@"PCClapperLiveGoalReflection");
    return [reader respondsToSelector:@selector(snapshotForPage:)] &&
           [reader respondsToSelector:@selector(sourceRowForCandidate:inPage:)] &&
           [reader respondsToSelector:@selector(observeRoom:inPage:)] &&
           [reader respondsToSelector:@selector(sourceEntryForRow:inPage:)] &&
           [reader respondsToSelector:@selector(sourceRowForEntry:inPage:)] ? reader : Nil;
}

static BOOL PCGoalVisible(UIView *view) {
    if (view == nil) return NO;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01) return NO;
    }
    return view.bounds.size.width > 0 && view.bounds.size.height > 0;
}

static BOOL PCGoalBlockingContent(UIView *view) {
    if (!PCGoalVisible(view)) return NO;
    if (([view isKindOfClass:UITextField.class] || [view isKindOfClass:UITextView.class]) && view.isFirstResponder) return YES;
    const char *name = class_getName(object_getClass(view));
    for (NSString *known in @[@"Clapper.TRLiveGiftView", @"_TtC7Clapper14TRLiveGiftView",
            @"Clapper.TRLiveDNDChooseGiftView", @"_TtC7Clapper23TRLiveDNDChooseGiftView",
            @"Clapper.TRLiveSendGiftAlertView", @"_TtC7Clapper23TRLiveSendGiftAlertView"]) {
        if (strcmp(name, known.UTF8String) == 0 && view.bounds.size.width >= 200 && view.bounds.size.height >= 180) {
            BOOL intersects = YES;
            for (UIView *ancestor = view.superview; ancestor != nil; ancestor = ancestor.superview) {
                if ((ancestor.clipsToBounds || ancestor.superview == nil) &&
                    !CGRectIntersectsRect([view convertRect:view.bounds toView:ancestor], ancestor.bounds)) {
                    intersects = NO;
                    break;
                }
            }
            if (intersects) return YES;
        }
    }
    for (UIView *child in view.subviews) if (PCGoalBlockingContent(child)) return YES;
    return NO;
}

@protocol PCGoalNativeMenuItem;
@protocol PCGoalNativeMenu <NSObject>
- (instancetype)initWithTitle:(NSString *)title;
@property(nonatomic, readonly) NSArray<id<PCGoalNativeMenuItem>> *itemArray;
- (void)addItem:(id<PCGoalNativeMenuItem>)item;
@end
@protocol PCGoalNativeMenuItem <NSObject>
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) id target;
@property(nonatomic) SEL action;
@property(nonatomic) NSInteger state;
@property(nonatomic, strong) id<PCGoalNativeMenu> submenu;
@end

@class PCGoalPicker;
@interface PCGoalFilterController : NSObject
@property(nonatomic, weak) UIViewController *page;
@property(nonatomic, weak) UITableView *nativeTable;
@property(nonatomic, strong) NSUserDefaults *defaults;
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL refreshQueued;
@property(nonatomic) BOOL refreshing;
@property(nonatomic) BOOL navigating;
@property(nonatomic) BOOL searching;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) NSUInteger navigationGeneration;
@property(nonatomic) NSUInteger searchAttempt;
@property(nonatomic) NSInteger searchRow;
@property(nonatomic, weak) UIViewController *lastRoom;
@property(nonatomic) NSTimeInterval lastRoomRefresh;
@property(nonatomic) NSInteger lastObservationFlags;
@property(nonatomic, strong) UIView *cover;
@property(nonatomic, strong) UILabel *coverLabel;
@property(nonatomic, strong) UIButton *searchButton;
@property(nonatomic, strong) UIButton *cancelButton;
@property(nonatomic, strong) id<PCGoalNativeMenuItem> checkItem;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (void)notePage:(UIViewController *)page;
- (void)queueRefresh;
- (void)refresh;
- (BOOL)canOperate;
- (id<PCGoalSnapshot>)snapshot;
- (UITableView *)findTableForSnapshot:(id<PCGoalSnapshot>)snapshot;
- (BOOL)table:(UITableView *)table matchesSnapshot:(id<PCGoalSnapshot>)snapshot;
- (void)navigateToCandidate:(id<PCGoalCandidate>)candidate automatic:(BOOL)automatic;
- (void)showCover:(NSString *)message;
- (void)removeCover;
- (void)searchMore:(id)sender;
- (void)cancelSearch:(id)sender;
- (void)noteRoom:(UIViewController *)room;
- (NSInteger)observeCurrentRoom;
- (void)afterDelay:(NSTimeInterval)delay perform:(void (^)(void))block;
- (void)observeSearch:(NSUInteger)generation stage:(NSUInteger)stage;
- (void)navigateEntry:(id)entry row:(NSInteger)row completion:(void (^)(BOOL))completion;
- (void)showAll:(id)sender;
- (void)checkAgain:(id)sender;
- (void)installMenu;
@end
static PCGoalFilterController *PCGoalFilter;

@interface PCGoalPicker : UITableViewController
@property(nonatomic, weak) PCGoalFilterController *filter;
@property(nonatomic, copy) NSArray<id<PCGoalCandidate>> *entries;
@property(nonatomic) NSInteger totalCount;
@end

@implementation PCGoalFilterController
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        self.defaults = defaults;
        [defaults registerDefaults:@{PCGoalPreference:@NO}];
        self.enabled = [defaults boolForKey:PCGoalPreference];
        self.lastObservationFlags = -1;

    }
    return self;
}
- (void)notePage:(UIViewController *)page {
    if (!PCGoalExactPage(page) || page.viewIfLoaded.window == nil) return;
    if (self.page != page) {
        [self removeCover];
        self.page = page;
        self.nativeTable = nil;

        self.searching = NO;
        self.searchGeneration++;
        self.navigationGeneration++;
        self.navigating = NO;
        self.lastRoom = nil;
    }
    [self queueRefresh];
}
- (void)queueRefresh {
    if (self.refreshQueued || self.refreshing || self.navigating) return;
    self.refreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.refreshQueued = NO;
        [self refresh];
    });
}
- (id<PCGoalSnapshot>)snapshot {
    Class<PCGoalReader> reader = PCGoalReaderClass();
    return reader != Nil && self.page != nil ? [reader snapshotForPage:self.page] : nil;
}
- (BOOL)canOperate {
    UIViewController *page = self.page;
    UIView *view = page.viewIfLoaded;
    UIWindow *window = view.window;
    if (!PCGoalExactPage(page) || !PCGoalVisible(view) || window == nil || !window.isKeyWindow ||
        window.hidden || page.isBeingDismissed || page.isMovingFromParentViewController ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    for (UIViewController *ancestor = page; ancestor != nil; ancestor = ancestor.parentViewController) {
        if (ancestor.presentedViewController != nil) return NO;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow && candidate != window) return NO;
        }
    }
    return !PCGoalBlockingContent(window);
}
- (BOOL)table:(UITableView *)table matchesSnapshot:(id<PCGoalSnapshot>)snapshot {
    return table != nil && snapshot != nil && table.dataSource == (id)self.page &&
        table.delegate == (id)self.page && table.numberOfSections == 1 &&
        [table numberOfRowsInSection:0] == snapshot.totalCount &&
        PCGoalVisible(table) && !table.tracking && !table.dragging && !table.decelerating;
}
- (void)collectTables:(UIView *)view snapshot:(id<PCGoalSnapshot>)snapshot into:(NSMutableArray *)found {
    if ([view isKindOfClass:UITableView.class] && [self table:(UITableView *)view matchesSnapshot:snapshot]) [found addObject:view];
    for (UIView *child in view.subviews) [self collectTables:child snapshot:snapshot into:found];
}
- (UITableView *)findTableForSnapshot:(id<PCGoalSnapshot>)snapshot {
    NSMutableArray *found = [NSMutableArray new];
    [self collectTables:self.page.viewIfLoaded snapshot:snapshot into:found];
    return found.count == 1 ? found.firstObject : nil;
}
- (NSString *)countText:(id<PCGoalSnapshot>)snapshot {
    return [NSString stringWithFormat:@"%lu metas confirmadas · %ld lives cargados", (unsigned long)snapshot.candidates.count, (long)snapshot.totalCount];
}
- (void)afterDelay:(NSTimeInterval)delay perform:(void (^)(void))block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
- (void)noteRoom:(UIViewController *)room {
    if (!PCGoalExactRoom(room)) return;
    self.lastRoom = room;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now - self.lastRoomRefresh < 0.25) return;
    self.lastRoomRefresh = now;
    [self queueRefresh];
}
- (void)collectRoomsFromController:(UIViewController *)controller into:(NSMutableSet *)rooms {
    if (PCGoalExactRoom(controller)) [rooms addObject:controller];
    for (UIViewController *child in controller.childViewControllers) [self collectRoomsFromController:child into:rooms];
}
- (void)collectRoomsFromView:(UIView *)view into:(NSMutableSet *)rooms {
    if (view == self.cover || !PCGoalVisible(view)) return;
    UIResponder *responder = view;
    for (NSUInteger count = 0; responder != nil && count < 32; count++, responder = responder.nextResponder) {
        if (PCGoalExactRoom(responder)) { [rooms addObject:responder]; break; }
    }
    for (UIView *child in view.subviews) [self collectRoomsFromView:child into:rooms];
}
- (NSInteger)observeCurrentRoom {
    UIView *root = self.page.viewIfLoaded;
    if (root.window == nil) return 0;
    NSMutableSet *rooms = [NSMutableSet new];
    [self collectRoomsFromController:self.page into:rooms];
    [self collectRoomsFromView:root into:rooms];
    if (self.lastRoom != nil) [rooms addObject:self.lastRoom];
    UIViewController *current = nil;
    for (UIViewController *room in rooms) {
        UIView *view = room.viewIfLoaded;
        if (!PCGoalVisible(view) || view.window != root.window ||
            (view != root && ![view isDescendantOfView:root]) ||
            !CGRectIntersectsRect([view convertRect:view.bounds toView:root], root.bounds)) continue;
        if (current != nil && current != room) return 0;
        current = room;
    }
    Class<PCGoalReader> reader = PCGoalReaderClass();
    NSInteger flags = current != nil && reader != Nil ? [reader observeRoom:current inPage:self.page] : 0;
    if (flags != self.lastObservationFlags) {
        self.lastObservationFlags = flags;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Goal room observed=%ld", (long)flags);
    }
    return flags;
}
- (BOOL)snapshot:(id<PCGoalSnapshot>)snapshot confirmsRow:(NSInteger)row {
    for (id<PCGoalCandidate> candidate in snapshot.candidates) {
        if (candidate.sourceIndex == row) return YES;
    }
    return NO;
}
- (BOOL)table:(UITableView *)table centeredAtRow:(NSInteger)row {
    CGPoint center = CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds));
    NSIndexPath *visible = [table indexPathForRowAtPoint:center];
    return visible != nil && visible.section == 0 && visible.row == row;
}
- (void)refresh {
    if (self.refreshing || self.navigating) return;
    self.refreshing = YES;
    if (![self canOperate]) {
        if (self.searching) [self cancelSearch:nil];
        self.refreshing = NO;
        return;
    }
    NSInteger flags = [self observeCurrentRoom];
    if (!self.enabled) { [self removeCover]; self.refreshing = NO; return; }
    id<PCGoalSnapshot> snapshot = [self snapshot];
    UITableView *table = [self findTableForSnapshot:snapshot];
    if (![self table:table matchesSnapshot:snapshot]) { self.refreshing = NO; return; }
    self.nativeTable = table;
    if (!self.searching) {
        if ((flags & 14) == 14 && [self snapshot:snapshot confirmsRow:snapshot.selectedIndex] &&
            [self table:table centeredAtRow:snapshot.selectedIndex]) {
            [self removeCover];
        } else {
            [self showCover:[NSString stringWithFormat:@"Este live todavía no tiene una meta confirmada.\n\n%@\n\nBusca metas o elige un live confirmado.", [self countText:snapshot]]];
        }
    }
    self.refreshing = NO;
}
- (void)navigationFailed:(NSString *)message completion:(void (^)(BOOL))completion {
    self.navigating = NO;
    [self showCover:message];
    if (completion != nil) completion(NO);
}
- (void)verifyEntry:(id)entry row:(NSInteger)row table:(UITableView *)table page:(UIViewController *)page
        generation:(NSUInteger)generation attempt:(NSUInteger)attempt completion:(void (^)(BOOL))completion {
    if (self.navigationGeneration != generation || self.page != page) return;
    id<PCGoalSnapshot> snapshot = [self snapshot];
    NSInteger actualRow = [PCGoalReaderClass() sourceRowForEntry:entry inPage:page];
    if (![self canOperate] || ![self table:table matchesSnapshot:snapshot] || actualRow != row ||
        ![self table:table centeredAtRow:row]) {
        [self navigationFailed:@"La sala cambió. La búsqueda se ha detenido." completion:completion];
        return;
    }
    if (snapshot.selectedIndex == row) {
        self.navigating = NO;
        if (completion != nil) completion(YES);
        return;
    }
    if (attempt >= 3) {
        [self navigationFailed:@"No se pudo confirmar el cambio de sala. Puedes volver a intentarlo." completion:completion];
        return;
    }
    const NSTimeInterval delays[] = {0.1, 0.25, 0.5};
    [self afterDelay:delays[attempt] perform:^{
        [self verifyEntry:entry row:row table:table page:page generation:generation attempt:attempt + 1 completion:completion];
    }];
}
- (void)navigateEntry:(id)entry row:(NSInteger)row completion:(void (^)(BOOL))completion {
    if (self.navigating || ![self canOperate] || entry == nil) { if (completion != nil) completion(NO); return; }
    id<PCGoalSnapshot> before = [self snapshot];
    UITableView *table = [self findTableForSnapshot:before];
    Class<PCGoalReader> reader = PCGoalReaderClass();
    if (![self table:table matchesSnapshot:before] || row < 0 || row >= before.totalCount ||
        [reader sourceRowForEntry:entry inPage:self.page] != row || PCGoalOriginalDecelerate == NULL) {
        [self navigationFailed:@"La lista cambió. Vuelve a elegir una sala." completion:completion];
        return;
    }
    UIViewController *page = self.page;
    NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:0];
    CGFloat targetY = [table rectForRowAtIndexPath:path].origin.y - table.adjustedContentInset.top;
    NSUInteger generation = ++self.navigationGeneration;
    self.navigating = YES;
    [table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionTop animated:NO];
    // Scrolling may synchronously invoke native callbacks that replace/reorder models.
    // Revalidate identity, counts, center cell and all interaction gates BEFORE finish.
    id<PCGoalSnapshot> landed = [self snapshot];
    if (self.navigationGeneration != generation || self.page != page || ![self canOperate] ||
        ![self table:table matchesSnapshot:landed] || landed.totalCount != before.totalCount ||
        [reader sourceRowForEntry:entry inPage:page] != row || ![self table:table centeredAtRow:row] ||
        fabs(table.contentOffset.y - targetY) > 2) {
        [self navigationFailed:@"La app no permite cambiar a esa sala ahora. La búsqueda se ha detenido." completion:completion];
        return;
    }
    PCGoalOriginalDecelerate(page, @selector(scrollViewDidEndDecelerating:), table);
    [self afterDelay:0 perform:^{
        [self verifyEntry:entry row:row table:table page:page generation:generation attempt:0 completion:completion];
    }];
}
- (void)navigateToCandidate:(id<PCGoalCandidate>)candidate automatic:(BOOL)automatic {
    (void)automatic;
    if (self.searching || self.navigating || ![self canOperate]) return;
    Class<PCGoalReader> reader = PCGoalReaderClass();
    NSInteger row = [reader sourceRowForCandidate:candidate inPage:self.page];
    id entry = row >= 0 ? [reader sourceEntryForRow:row inPage:self.page] : nil;
    if (entry == nil) { [self showCover:@"La meta ya no está confirmada. Vuelve a elegir un live."]; return; }
    [self showCover:@"Abriendo un live con meta confirmada…"];
    [self navigateEntry:entry row:row completion:^(BOOL success) {
        if (success) [self queueRefresh];
    }];
}
- (void)showCover:(NSString *)message {
    UIView *parent = self.page.viewIfLoaded;
    if (parent == nil) return;
    if (self.cover == nil || self.cover.superview != parent) {
        [self removeCover];
        UIView *cover = [[UIView alloc] initWithFrame:parent.bounds];
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.backgroundColor = UIColor.systemBackgroundColor;
        cover.opaque = YES;
        cover.accessibilityViewIsModal = YES;
        UILabel *label = [UILabel new];
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        UIButton *showAll = [UIButton buttonWithType:UIButtonTypeSystem];
        [showAll setTitle:@"Mostrar todos" forState:UIControlStateNormal];
        [showAll addTarget:self action:@selector(showAll:) forControlEvents:UIControlEventTouchUpInside];
        UIButton *search = [UIButton buttonWithType:UIButtonTypeSystem];
        [search setTitle:@"Buscar metas (hasta 10 salas)" forState:UIControlStateNormal];
        [search addTarget:self action:@selector(searchMore:) forControlEvents:UIControlEventTouchUpInside];
        UIButton *confirmed = [UIButton buttonWithType:UIButtonTypeSystem];
        [confirmed setTitle:@"Ver metas confirmadas" forState:UIControlStateNormal];
        [confirmed addTarget:self action:@selector(showPicker:) forControlEvents:UIControlEventTouchUpInside];
        UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
        [cancel setTitle:@"Cancelar búsqueda" forState:UIControlStateNormal];
        [cancel addTarget:self action:@selector(cancelSearch:) forControlEvents:UIControlEventTouchUpInside];
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[label, search, confirmed, cancel, showAll]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 18;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [cover addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
            [stack.leadingAnchor constraintEqualToAnchor:cover.leadingAnchor constant:24],
            [stack.trailingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:-24]]];
        [parent addSubview:cover];
        self.cover = cover;
        self.coverLabel = label;
        self.searchButton = search;
        self.cancelButton = cancel;
    }
    self.coverLabel.text = message;
    self.searchButton.enabled = !self.searching && !self.navigating;
    self.cancelButton.hidden = !self.searching;
    [parent bringSubviewToFront:self.cover];
}
- (void)removeCover {
    [self.cover removeFromSuperview];
    self.cover = nil;
    self.coverLabel = nil;
    self.searchButton = nil;
    self.cancelButton = nil;
}
- (void)showAll:(id)sender {
    (void)sender;
    self.enabled = NO;
    [self.defaults setBool:NO forKey:PCGoalPreference];
    self.checkItem.state = 0;
    self.searching = NO;
    self.navigating = NO;
    self.searchGeneration++;
    self.navigationGeneration++;
    [self removeCover];
}
- (void)checkAgain:(id)sender { (void)sender; [self queueRefresh]; }
- (void)cancelSearch:(id)sender {
    (void)sender;
    self.searching = NO;
    self.navigating = NO;
    self.searchGeneration++;
    self.navigationGeneration++;
    if (self.enabled) [self showCover:@"Búsqueda detenida. Puedes ver metas confirmadas o mostrar todos los lives."];
}
- (void)stopSearch:(NSString *)message {
    self.searching = NO;
    self.searchGeneration++;
    [self showCover:message];
}
- (void)observeSearch:(NSUInteger)generation stage:(NSUInteger)stage {
    if (!self.searching || self.searchGeneration != generation) return;
    if (![self canOperate]) { [self cancelSearch:nil]; return; }
    id<PCGoalSnapshot> snapshot = [self snapshot];
    UITableView *table = [self findTableForSnapshot:snapshot];
    if (![self table:table matchesSnapshot:snapshot] || snapshot.selectedIndex != self.searchRow ||
        ![self table:table centeredAtRow:self.searchRow]) {
        [self stopSearch:@"La sala cambió. La búsqueda se ha detenido."];
        return;
    }
    NSInteger flags = [self observeCurrentRoom];
    snapshot = [self snapshot];
    if ((flags & 14) == 14 && [self snapshot:snapshot confirmsRow:self.searchRow]) {
        self.searching = NO;
        self.searchGeneration++;
        [self removeCover];
        return;
    }
    if (stage < 4) {
        const NSTimeInterval delays[] = {0.25, 0.5, 0.75, 1.5};
        [self afterDelay:delays[stage] perform:^{ [self observeSearch:generation stage:stage + 1]; }];
        return;
    }
    // A zero goal is incomplete discovery/detail information, never a negative.
    // Advance only if the currently observed room identity matches the selected row.
    if ((flags & 12) != 12) {
        [self stopSearch:@"No se pudo confirmar qué sala está abierta. La búsqueda se ha detenido."];
        return;
    }
    if (self.searchAttempt >= 10) {
        [self stopSearch:@"No se confirmó una meta en estas 10 salas. Puedes buscar de nuevo o ver las metas confirmadas."];
        return;
    }
    NSInteger next = self.searchRow + 1;
    if (next >= snapshot.totalCount) {
        [self stopSearch:@"No quedan más salas cargadas por explorar. Puedes buscar de nuevo o mostrar todos."];
        return;
    }
    id entry = [PCGoalReaderClass() sourceEntryForRow:next inPage:self.page];
    self.searchAttempt++;
    [self showCover:[NSString stringWithFormat:@"Buscando metas… %lu/10\n\n%@\n\nLas salas sin datos suficientes siguen sin confirmar.", (unsigned long)self.searchAttempt, [self countText:snapshot]]];
    [self navigateEntry:entry row:next completion:^(BOOL success) {
        if (!self.searching || self.searchGeneration != generation) return;
        if (!success) { [self stopSearch:@"La app no permitió cambiar de sala. La búsqueda se ha detenido."]; return; }
        self.searchRow = next;
        [self observeSearch:generation stage:0];
    }];
}
- (void)searchMore:(id)sender {
    (void)sender;
    if (self.navigating || self.searching || ![self canOperate]) return;
    id<PCGoalSnapshot> snapshot = [self snapshot];
    UITableView *table = [self findTableForSnapshot:snapshot];
    if (![self table:table matchesSnapshot:snapshot] || snapshot.selectedIndex < 0 ||
        snapshot.selectedIndex >= snapshot.totalCount || ![self table:table centeredAtRow:snapshot.selectedIndex]) {
        [self showCover:@"No se pudo confirmar la sala actual. Puedes mostrar todos y volver a intentarlo."];
        return;
    }
    self.enabled = YES;
    [self.defaults setBool:YES forKey:PCGoalPreference];
    self.checkItem.state = 1;
    self.searching = YES;
    self.searchAttempt = 1;
    self.searchRow = snapshot.selectedIndex;
    NSUInteger generation = ++self.searchGeneration;
    [self showCover:[NSString stringWithFormat:@"Buscando metas… 1/10\n\n%@", [self countText:snapshot]]];
    [self observeSearch:generation stage:0];
}
- (void)toggleFilter:(id)sender {
    (void)sender;
    if (self.enabled) { [self showAll:nil]; return; }
    self.enabled = YES;
    [self.defaults setBool:YES forKey:PCGoalPreference];
    self.checkItem.state = 1;
    [self checkAgain:nil];
}
- (void)showPicker:(id)sender {
    (void)sender;
    if (self.searching || self.navigating || ![self canOperate]) return;
    [self observeCurrentRoom];
    id<PCGoalSnapshot> snapshot = [self snapshot];
    if (snapshot == nil) return;
    PCGoalPicker *picker = [[PCGoalPicker alloc] initWithStyle:UITableViewStylePlain];
    picker.filter = self;
    picker.entries = snapshot.candidates;
    picker.totalCount = snapshot.totalCount;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    navigation.preferredContentSize = CGSizeMake(390, 560);
    [self.page presentViewController:navigation animated:YES completion:nil];
}
- (BOOL)validateMenuItem:(id<PCGoalNativeMenuItem>)item {
    (void)item;
    self.checkItem.state = self.enabled ? 1 : 0;
    return self.page.viewIfLoaded.window != nil && !self.searching && !self.navigating;
}
- (void)installMenu {
    // Reading NSApp avoids creating an application during early load/tests.
    id __unsafe_unretained *slot = (id __unsafe_unretained *)dlsym(RTLD_DEFAULT, "NSApp");
    id application = slot != NULL ? *slot : nil;
    id<PCGoalNativeMenu> mainMenu = application != nil ? ((id (*)(id, SEL))objc_msgSend)(application, sel_registerName("mainMenu")) : nil;
    if (mainMenu == nil) return;
    for (id<PCGoalNativeMenuItem> item in mainMenu.itemArray) if ([item.identifier isEqualToString:PCGoalMenuIdentifier]) return;
    id<PCGoalNativeMenu> menu = [(id<PCGoalNativeMenu>)[NSClassFromString(@"NSMenu") alloc] initWithTitle:@"Metas"];
    id<PCGoalNativeMenuItem> check = [(id<PCGoalNativeMenuItem>)[NSClassFromString(@"NSMenuItem") alloc]
        initWithTitle:@"Solo lives con metas" action:@selector(toggleFilter:) keyEquivalent:@""];
    check.target = self;
    check.state = self.enabled ? 1 : 0;
    [menu addItem:check];
    self.checkItem = check;
    id<PCGoalNativeMenuItem> search = [(id<PCGoalNativeMenuItem>)[NSClassFromString(@"NSMenuItem") alloc]
        initWithTitle:@"Buscar metas (hasta 10 salas)" action:@selector(searchMore:) keyEquivalent:@""];
    search.target = self;
    [menu addItem:search];
    id<PCGoalNativeMenuItem> picker = [(id<PCGoalNativeMenuItem>)[NSClassFromString(@"NSMenuItem") alloc]
        initWithTitle:@"Ver metas confirmadas…" action:@selector(showPicker:) keyEquivalent:@""];
    picker.target = self;
    [menu addItem:picker];
    id<PCGoalNativeMenuItem> top = [(id<PCGoalNativeMenuItem>)[NSClassFromString(@"NSMenuItem") alloc]
        initWithTitle:@"Metas" action:NULL keyEquivalent:@""];
    top.identifier = PCGoalMenuIdentifier;
    top.submenu = menu;
    [mainMenu addItem:top];
}
@end

@implementation PCGoalPicker
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Metas confirmadas";
    self.tableView.rowHeight = 90;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Cancelar" style:UIBarButtonItemStylePlain target:self action:@selector(cancel:)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Mostrar todos" style:UIBarButtonItemStylePlain target:self action:@selector(showAll:)];
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, 358, 36)];
    count.textAlignment = NSTextAlignmentCenter;
    count.text = [NSString stringWithFormat:@"%lu metas confirmadas · %ld lives cargados", (unsigned long)self.entries.count, (long)self.totalCount];
    self.tableView.tableHeaderView = count;
    UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
    more.frame = CGRectMake(0, 0, 390, 60);
    [more setTitle:@"Buscar metas (hasta 10 salas)" forState:UIControlStateNormal];
    [more addTarget:self action:@selector(searchMore:) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableFooterView = more;
    if (self.entries.count == 0) {
        UILabel *empty = [UILabel new];
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.text = @"Aún no hay metas confirmadas.\nPuedes buscar metas para explorar hasta 10 salas.";
        self.tableView.backgroundView = empty;
    }
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section; return self.entries.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"goal"];
    if (cell == nil) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"goal"];
    id<PCGoalCandidate> candidate = self.entries[indexPath.row];
    cell.textLabel.text = candidate.title;
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = candidate.goalDescription.length > 0 ?
        [NSString stringWithFormat:@"Meta: %ld · %@", (long)candidate.target, candidate.goalDescription] :
        [NSString stringWithFormat:@"Meta: %ld", (long)candidate.target];
    cell.detailTextLabel.numberOfLines = 2;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= self.entries.count) return;
    id<PCGoalCandidate> candidate = self.entries[indexPath.row];
    PCGoalFilterController *filter = self.filter;
    [self dismissViewControllerAnimated:YES completion:^{ [filter navigateToCandidate:candidate automatic:NO]; }];
}
- (void)cancel:(id)sender { (void)sender; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)showAll:(id)sender { [self.filter showAll:sender]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)searchMore:(id)sender {
    PCGoalFilterController *filter = self.filter;
    [self dismissViewControllerAnimated:YES completion:^{ [filter searchMore:sender]; }];
}
@end

static void PCGoalPageAppear(id page, SEL selector, BOOL animated) {
    PCGoalOriginalAppear(page, selector, animated);
    [PCGoalFilter notePage:page];
}
static NSInteger PCGoalPageRows(id page, SEL selector, UITableView *table, NSInteger section) {
    NSInteger count = PCGoalOriginalRows(page, selector, table, section);
    if (section == 0) [PCGoalFilter notePage:page];
    return count;
}
static void PCGoalPageDecelerate(id page, SEL selector, UIScrollView *scrollView) {
    PCGoalOriginalDecelerate(page, selector, scrollView);
    [PCGoalFilter notePage:page];
}
static void PCGoalPageDrag(id page, SEL selector, UIScrollView *scrollView, BOOL decelerate) {
    PCGoalOriginalDrag(page, selector, scrollView, decelerate);
    if (!decelerate) [PCGoalFilter notePage:page];
}
static BOOL PCGoalSignature(Method method, const char *result, unsigned int count, const char *third, const char *fourth) {
    if (method == NULL || method_getNumberOfArguments(method) != count) return NO;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    for (unsigned int index = 0; index < count; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : index == 1 ? ":" : index == 2 ? third : fourth;
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}
static BOOL PCInstallGoalFilter(Class target) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] || target == Nil) return NO;
    const char *name = class_getName(target);
    if (strcmp(name, "Clapper.TRLivePageViewController") != 0 && strcmp(name, "_TtC7Clapper24TRLivePageViewController") != 0) return NO;
    Class ancestor = target;
    while (ancestor != Nil && ancestor != UIViewController.class) ancestor = class_getSuperclass(ancestor);
    if (ancestor == Nil) return NO;
    @synchronized(target) {
        if (PCGoalInstalled) return target == PCGoalPageClass;
        SEL appear = @selector(viewDidAppear:), rows = @selector(tableView:numberOfRowsInSection:);
        SEL end = @selector(scrollViewDidEndDecelerating:), drag = @selector(scrollViewDidEndDragging:willDecelerate:);
        Method a = class_getInstanceMethod(target, appear), r = class_getInstanceMethod(target, rows);
        Method e = class_getInstanceMethod(target, end), d = class_getInstanceMethod(target, drag);
        if (!PCGoalSignature(a, "v", 3, "B", NULL) || !PCGoalSignature(r, "q", 4, "@", "q") ||
            !PCGoalSignature(e, "v", 3, "@", NULL) || !PCGoalSignature(d, "v", 4, "@", "B")) return NO;
        PCGoalPageClass = target;
        PCGoalOriginalAppear = (void *)method_getImplementation(a);
        PCGoalOriginalRows = (void *)method_getImplementation(r);
        PCGoalOriginalDecelerate = (void *)method_getImplementation(e);
        PCGoalOriginalDrag = (void *)method_getImplementation(d);
        class_replaceMethod(target, appear, (IMP)PCGoalPageAppear, method_getTypeEncoding(a));
        class_replaceMethod(target, rows, (IMP)PCGoalPageRows, method_getTypeEncoding(r));
        class_replaceMethod(target, end, (IMP)PCGoalPageDecelerate, method_getTypeEncoding(e));
        class_replaceMethod(target, drag, (IMP)PCGoalPageDrag, method_getTypeEncoding(d));
        PCGoalInstalled = YES;
        return YES;
    }
}
static void PCGoalRoomAppear(id room, SEL selector, BOOL animated) {
    PCGoalOriginalRoomAppear(room, selector, animated);
    [PCGoalFilter noteRoom:room];
}
static void PCGoalEntryLayout(id entry, SEL selector) {
    PCGoalOriginalEntryLayout(entry, selector);
    UIResponder *responder = entry;
    for (NSUInteger count = 0; responder != nil && count < 32; count++, responder = responder.nextResponder) {
        if (PCGoalExactRoom(responder)) { [PCGoalFilter noteRoom:(UIViewController *)responder]; break; }
    }
}
static void PCInstallGoalObservation(Class room, Class entry) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
    if (room != Nil && !PCGoalRoomInstalled) {
        const char *name = class_getName(room);
        Class ancestor = room;
        while (ancestor != Nil && ancestor != UIViewController.class) ancestor = class_getSuperclass(ancestor);
        Method method = class_getInstanceMethod(room, @selector(viewDidAppear:));
        if (ancestor != Nil && (strcmp(name, "Clapper.TRLiveRoomViewController") == 0 ||
            strcmp(name, "_TtC7Clapper24TRLiveRoomViewController") == 0) && PCGoalSignature(method, "v", 3, "B", NULL)) {
            PCGoalOriginalRoomAppear = (void *)method_getImplementation(method);
            class_replaceMethod(room, @selector(viewDidAppear:), (IMP)PCGoalRoomAppear, method_getTypeEncoding(method));
            PCGoalRoomInstalled = YES;
        }
    }
    if (entry != Nil && !PCGoalEntryInstalled) {
        const char *name = class_getName(entry);
        Class ancestor = entry;
        while (ancestor != Nil && ancestor != UIView.class) ancestor = class_getSuperclass(ancestor);
        Method method = class_getInstanceMethod(entry, @selector(layoutSubviews));
        if (ancestor != Nil && (strcmp(name, "Clapper.TRLiveGoalEntry") == 0 ||
            strcmp(name, "_TtC7Clapper15TRLiveGoalEntry") == 0) && PCGoalSignature(method, "v", 2, NULL, NULL)) {
            PCGoalOriginalEntryLayout = (void *)method_getImplementation(method);
            class_replaceMethod(entry, @selector(layoutSubviews), (IMP)PCGoalEntryLayout, method_getTypeEncoding(method));
            PCGoalEntryInstalled = YES;
        }
    }
}
static void PCGoalBrowseGroupsRequested(void) {
    if (PCGoalFilter.searching || PCGoalFilter.navigating) [PCGoalFilter cancelSearch:nil];
}
static void PCGoalRetry(void) {
    Class target = objc_getClass("_TtC7Clapper24TRLivePageViewController");
    if (target == Nil) target = NSClassFromString(@"Clapper.TRLivePageViewController");
    BOOL installed = PCInstallGoalFilter(target);
    static NSInteger lastInstallState = -1;
    if (lastInstallState != (NSInteger)installed) {
        lastInstallState = installed;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Goal filter installed=%d", installed);
    }
    Class room = objc_getClass("_TtC7Clapper24TRLiveRoomViewController");
    if (room == Nil) room = NSClassFromString(@"Clapper.TRLiveRoomViewController");
    Class entry = objc_getClass("_TtC7Clapper15TRLiveGoalEntry");
    if (entry == Nil) entry = NSClassFromString(@"Clapper.TRLiveGoalEntry");
    PCInstallGoalObservation(room, entry);
    static BOOL logged;
    if (PCGoalInstalled && !logged) { logged = YES; os_log(OS_LOG_DEFAULT, "Live goal filtering compatibility loaded"); }
    [PCGoalFilter installMenu];
    [PCGoalFilter queueRefresh];
}
@interface PCClapperLiveGoalFilter : NSObject
@end
@implementation PCClapperLiveGoalFilter
+ (void)load {
#if !defined(PC_GOAL_FILTER_TEST)
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCGoalFilter = [[PCGoalFilterController alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
        PCGoalObservers = [NSMutableArray new];
        [PCGoalObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:@"PCClapperBrowseGroupsRequested" object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) { PCGoalBrowseGroupsRequested(); }]];
        [PCGoalObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:@"PCClapperPrivacyWillMask" object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) { PCGoalBrowseGroupsRequested(); }]];
        for (NSString *name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification,
                UISceneDidActivateNotification, @"NSApplicationDidFinishLaunchingNotification", @"NSApplicationDidBecomeActiveNotification"]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { PCGoalRetry(); }];
            [PCGoalObservers addObject:observer];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ PCGoalRetry(); });
    }
#endif
}
@end
