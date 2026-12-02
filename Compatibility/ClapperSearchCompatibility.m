// SPDX-License-Identifier: GPL-3.0-or-later
// Clapper's delayed search indexes a Swift array with TYPagerController.curIndex.
// The native pager starts at -1 until its first layout. Keep native search and
// its query intact, but wait for a real, bounded pager index before dispatching.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <string.h>

static Class PCSearchPagerClass;
static Ivar PCSearchPagerIvar;
static void (*PCSearchOriginalText)(id, SEL);
static void (*PCSearchOriginalClear)(id, SEL);
static NSMutableArray *PCSearchObservers;
static char PCSearchRequestKey;
static BOOL PCSearchInstalled;
static const NSTimeInterval PCSearchRetryInterval = 0.05;
static const NSTimeInterval PCSearchRetryLimit = 1.5;

@interface PCSearchRequest : NSObject
@property(nonatomic) NSUInteger generation;
@property(nonatomic) SEL selector;
@property(nonatomic) NSTimeInterval deadline;
@property(nonatomic) BOOL pending, preparing, reloadAttempted;
@end
@implementation PCSearchRequest @end

static BOOL PCSearchScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static BOOL PCSearchExactClass(Class kind) {
    const char *name = kind != Nil ? class_getName(kind) : "";
    return strcmp(name, "Clapper.TRSearchViewController") == 0 ||
        strcmp(name, "_TtC7Clapper22TRSearchViewController") == 0;
}
static BOOL PCSearchSignature(Method method, const char *result, NSArray<NSString *> *arguments) {
    if (method == NULL || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    for (unsigned int index = 0; index < arguments.count + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : (index == 1 ? ":" : arguments[index - 2].UTF8String);
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}
static BOOL PCSearchFront(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    if (view == nil || view.window == nil || view.window.hidden ||
        controller.isBeingDismissed || controller.isMovingFromParentViewController) return NO;
    UINavigationController *navigation = controller.navigationController;
    if (navigation != nil && navigation.visibleViewController != controller) return NO;
    for (UIViewController *parent = controller; parent != nil; parent = parent.parentViewController)
        if (parent.presentedViewController != nil) return NO;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview)
        if (ancestor.hidden || ancestor.alpha <= 0.01) return NO;
    return YES;
}
static PCSearchRequest *PCSearchState(id target) {
    PCSearchRequest *state = objc_getAssociatedObject(target, &PCSearchRequestKey);
    if (state == nil) {
        state = [PCSearchRequest new];
        objc_setAssociatedObject(target, &PCSearchRequestKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}
static BOOL PCSearchReady(UIViewController *controller) {
    PCSearchRequest *state = PCSearchState(controller);
    if (state.preparing || !PCSearchFront(controller)) return NO;
    state.preparing = YES;
    BOOL ready = NO;
    @try {
        id pager = object_getIvar(controller, PCSearchPagerIvar);
        if (object_getClass(pager) != PCSearchPagerClass) return NO;
        UIViewController *pagerController = pager;
        SEL dataSelector = sel_registerName("dataSource");
        id dataSource = ((id (*)(id, SEL))objc_msgSend)(pager, dataSelector);
        if (dataSource != controller) return NO;
        SEL expectedSelector = sel_registerName("numberOfControllersInPagerController");
        NSInteger expected = ((NSInteger (*)(id, SEL))objc_msgSend)(dataSource, expectedSelector);
        // The native controller creates its two Swift search children in
        // viewDidLoad, before installing this pager's data source. Loading the
        // verified pager view does not create or mutate those Swift children.
        if (expected != 2) return NO;
        [pagerController loadViewIfNeeded];
        UIView *view = controller.viewIfLoaded, *pagerView = pagerController.viewIfLoaded;
        if (pagerView == nil || pagerView.window != view.window) return NO;
        [view setNeedsLayout];
        [view layoutIfNeeded];
        [pagerView setNeedsLayout];
        [pagerView layoutIfNeeded];
        if (view.bounds.size.width <= 0 || view.bounds.size.height <= 0 ||
            pagerView.bounds.size.width <= 0 || pagerView.bounds.size.height <= 0) return NO;
        NSInteger count = ((NSInteger (*)(id, SEL))objc_msgSend)(pager, sel_registerName("countOfControllers"));
        if (count == 0 && !state.reloadAttempted) {
            // Merely waiting for count==2 can never repair the native cold
            // pager: its item count is populated by reloadData/updateData.
            // Ask its public API once per user request, then verify the real
            // count and selection again instead of fabricating an index.
            state.reloadAttempted = YES;
            ((void (*)(id, SEL))objc_msgSend)(pager, sel_registerName("reloadData"));
            [pagerView setNeedsLayout];
            [pagerView layoutIfNeeded];
            count = ((NSInteger (*)(id, SEL))objc_msgSend)(pager, sel_registerName("countOfControllers"));
        }
        if (count != expected) return NO;
        NSInteger index = ((NSInteger (*)(id, SEL))objc_msgSend)(pager, sel_registerName("curIndex"));
        if (index < 0) {
            ((void (*)(id, SEL, NSInteger, BOOL))objc_msgSend)(pager,
                sel_registerName("scrollToControllerAtIndex:animate:"), 0, NO);
            [pagerView setNeedsLayout];
            [pagerView layoutIfNeeded];
            index = ((NSInteger (*)(id, SEL))objc_msgSend)(pager, sel_registerName("curIndex"));
        }
        ready = PCSearchFront(controller) && index >= 0 && index < count;
    } @catch (__unused NSException *exception) {
        // A changed native object contract must not reach the Swift subscript.
    } @finally { state.preparing = NO; }
    return ready;
}

#ifdef PC_SEARCH_COMPAT_TEST
static NSUInteger PCSearchTestWarnings;
#endif
static void PCSearchWarn(UIViewController *controller) {
    if (!PCSearchFront(controller)) return;
#ifdef PC_SEARCH_COMPAT_TEST
    PCSearchTestWarnings++;
#else
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Buscar usuarios"
        message:@"El buscador todavía no está listo. Vuelve a abrir la búsqueda e inténtalo otra vez."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
#endif
}
static void PCSearchRunOriginal(id target, SEL selector) {
    if (selector == sel_registerName("searchTextAndClearHistoryView")) PCSearchOriginalClear(target, selector);
    else PCSearchOriginalText(target, selector);
}
static void PCSearchAttempt(UIViewController *controller, NSUInteger generation);
static void PCSearchSchedule(UIViewController *controller, NSUInteger generation) {
    __weak UIViewController *weakController = controller;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(PCSearchRetryInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *target = weakController;
        if (target != nil) PCSearchAttempt(target, generation);
    });
}
static void PCSearchAttempt(UIViewController *controller, NSUInteger generation) {
    PCSearchRequest *state = PCSearchState(controller);
    if (!state.pending || state.generation != generation) return;
    if (!PCSearchFront(controller)) { state.pending = NO; state.generation++; return; }
    if (PCSearchReady(controller)) {
        SEL selector = state.selector;
        state.pending = NO; state.generation++;
        PCSearchRunOriginal(controller, selector);
    } else if (NSProcessInfo.processInfo.systemUptime >= state.deadline) {
        state.pending = NO; state.generation++;
        PCSearchWarn(controller);
    } else PCSearchSchedule(controller, generation);
}
static void PCSearchHandle(UIViewController *controller, SEL selector) {
    if (!PCSearchScope() || !PCSearchExactClass(object_getClass(controller))) {
        PCSearchRunOriginal(controller, selector); return;
    }
    // Search callbacks are UIKit-main-thread operations. Do not run native UI
    // or its array subscript on a worker if an unexpected caller appears.
    if (!NSThread.isMainThread) {
        __weak UIViewController *weakController = controller;
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakController != nil) PCSearchHandle(weakController, selector); });
        return;
    }
    PCSearchRequest *state = PCSearchState(controller);
    if (state.preparing) { state.selector = selector; return; }
    state.generation++;
    state.reloadAttempted = NO;
    state.selector = selector;
    state.deadline = NSProcessInfo.processInfo.systemUptime + PCSearchRetryLimit;
    state.pending = YES;
    PCSearchAttempt(controller, state.generation);
}
static void PCSearchText(id target, SEL selector) { PCSearchHandle(target, selector); }
static void PCSearchClear(id target, SEL selector) { PCSearchHandle(target, selector); }

static BOOL PCSearchInstall(void) {
    if (PCSearchInstalled || !PCSearchScope() || !NSThread.isMainThread) return PCSearchInstalled;
    Class target = NSClassFromString(@"Clapper.TRSearchViewController") ?: NSClassFromString(@"_TtC7Clapper22TRSearchViewController");
    Class pager = NSClassFromString(@"TYPagerController");
    Ivar ivar = target != Nil ? class_getInstanceVariable(target, "pagerController") : NULL;
    const char *ivarType = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    ptrdiff_t offset = ivar != NULL ? ivar_getOffset(ivar) : -1;
    size_t size = target != Nil ? class_getInstanceSize(target) : 0;
    size_t baseSize = target != Nil ? class_getInstanceSize(class_getSuperclass(target)) : 0;
    // A named, verified object pointer; no Swift array storage or vtable offsets.
    // Catalyst adjusts the foreign superclass layout, so use runtime offsets.
    if (!PCSearchExactClass(target) || ![target isSubclassOfClass:UIViewController.class] ||
        pager == Nil || strcmp(class_getName(pager), "TYPagerController") != 0 ||
        ![pager isSubclassOfClass:UIViewController.class] || ivar == NULL ||
        offset < 0 || (size_t)offset < baseSize || (size_t)offset % sizeof(id) != 0 ||
        (size_t)offset > size || size - (size_t)offset < sizeof(id) ||
        ivarType == NULL || !(ivarType[0] == '@' || ivarType[0] == '\0')) return NO;
    SEL text = sel_registerName("searchText"), clear = sel_registerName("searchTextAndClearHistoryView");
    Method textMethod = class_getInstanceMethod(target, text), clearMethod = class_getInstanceMethod(target, clear);
    if (!PCSearchSignature(textMethod, "v", @[]) || !PCSearchSignature(clearMethod, "v", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(target, sel_registerName("numberOfControllersInPagerController")), "q", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(pager, sel_registerName("dataSource")), "@", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(pager, sel_registerName("curIndex")), "q", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(pager, sel_registerName("countOfControllers")), "q", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(pager, sel_registerName("reloadData")), "v", @[]) ||
        !PCSearchSignature(class_getInstanceMethod(pager, sel_registerName("scrollToControllerAtIndex:animate:")), "v", @[@"q", @"B"])) return NO;
    PCSearchPagerClass = pager; PCSearchPagerIvar = ivar;
    PCSearchOriginalText = (void *)method_getImplementation(textMethod);
    PCSearchOriginalClear = (void *)method_getImplementation(clearMethod);
    class_replaceMethod(target, text, (IMP)PCSearchText, method_getTypeEncoding(textMethod));
    class_replaceMethod(target, clear, (IMP)PCSearchClear, method_getTypeEncoding(clearMethod));
    PCSearchInstalled = YES;
    os_log(OS_LOG_DEFAULT, "[PlayCover] Search pager compatibility ready");
    return YES;
}
@interface PCClapperSearchCompatibility : NSObject @end
@implementation PCClapperSearchCompatibility
+ (void)load {
#ifndef PC_SEARCH_COMPAT_TEST
    @autoreleasepool {
        if (!PCSearchScope()) return;
        PCSearchObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification])
            [PCSearchObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { PCSearchInstall(); }]];
        dispatch_async(dispatch_get_main_queue(), ^{ PCSearchInstall(); });
    }
#endif
}
@end
