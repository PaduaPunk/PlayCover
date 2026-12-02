// SPDX-License-Identifier: GPL-3.0-or-later
// Open Clapper's existing search and creator-group list. Joining remains in the
// app's normal interface; this module does not discover or call service APIs.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <os/log.h>
#import <string.h>

static NSString *const PCGroupMenuIdentifier = @"io.playcover.clapper.groups-menu";
static NSString *const PCGroupGuidePreference = @"io.playcover.clapper.creator-groups-guide-seen";
static NSString *const PCGroupProfileSource = @"group_list_from_me";
static NSString *const PCGroupBrowseNotification = @"PCClapperBrowseGroupsRequested";
static NSString *const PCGroupFAMAnnouncement = @"https://blog.clapperapp.com/2026/09/30/3-features-leaving-clapper-in-october/";
static NSMutableArray *PCGroupObservers;

static BOOL PCGroupScope(void) {
    return NSThread.isMainThread && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static BOOL PCGroupSignature(Method method, const char *result, unsigned int count) {
    if (method == NULL || method_getNumberOfArguments(method) != count) return NO;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    for (unsigned int index = 0; index < count; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        if (strcmp(type, index == 1 ? ":" : "@") != 0) return NO;
    }
    return YES;
}
static BOOL PCGroupExactProfile(id object) {
    const char *name = object != nil ? class_getName(object_getClass(object)) : "";
    return strcmp(name, "Clapper.TRProfileVC") == 0 || strcmp(name, "_TtC7Clapper11TRProfileVC") == 0;
}
static BOOL PCGroupVisible(UIView *view, UIWindow *window) {
    if (view == nil || view.window != window || view.bounds.size.width <= 0 || view.bounds.size.height <= 0) return NO;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01) return NO;
        if (ancestor != view && (ancestor.clipsToBounds || ancestor.superview == nil) &&
            !CGRectIntersectsRect([view convertRect:view.bounds toView:ancestor], ancestor.bounds)) return NO;
    }
    return YES;
}
static BOOL PCGroupBlockingContent(UIView *view) {
    if (view.hidden || view.alpha <= 0.01) return NO;
    if (([view isKindOfClass:UITextField.class] || [view isKindOfClass:UITextView.class]) && view.isFirstResponder) return YES;
    const char *name = class_getName(object_getClass(view));
    BOOL gift = strcmp(name, "Clapper.TRLiveGiftView") == 0 || strcmp(name, "_TtC7Clapper14TRLiveGiftView") == 0 ||
        strcmp(name, "Clapper.TRLiveDNDChooseGiftView") == 0 || strcmp(name, "_TtC7Clapper23TRLiveDNDChooseGiftView") == 0 ||
        strcmp(name, "Clapper.TRLiveSendGiftAlertView") == 0 || strcmp(name, "_TtC7Clapper23TRLiveSendGiftAlertView") == 0;
    if (gift && view.bounds.size.width >= 200 && view.bounds.size.height >= 180) {
        BOOL intersects = YES;
        for (UIView *ancestor = view.superview; ancestor != nil; ancestor = ancestor.superview) {
            if ((ancestor.clipsToBounds || ancestor.superview == nil) &&
                !CGRectIntersectsRect([view convertRect:view.bounds toView:ancestor], ancestor.bounds)) { intersects = NO; break; }
        }
        if (intersects) return YES;
    }
    for (UIView *child in view.subviews) if (PCGroupBlockingContent(child)) return YES;
    return NO;
}
static UIViewController *PCGroupFrontController(UIViewController *root) {
    UIViewController *current = root;
    for (NSUInteger depth = 0; current != nil && depth < 32; depth++) {
        UIViewController *next = current.presentedViewController;
        if (next == nil && [current isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)current).visibleViewController;
        if (next == nil && [current isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)current).selectedViewController;
        if (next == nil || next == current) return current;
        current = next;
    }
    return nil;
}
static void PCGroupCollectProfiles(UIViewController *controller, UIWindow *window, NSMutableSet *profiles) {
    if (controller == nil || !PCGroupVisible(controller.viewIfLoaded, window)) return;
    if (PCGroupExactProfile(controller)) [profiles addObject:controller];
    if ([controller isKindOfClass:UINavigationController.class]) {
        PCGroupCollectProfiles(((UINavigationController *)controller).visibleViewController, window, profiles);
    } else if ([controller isKindOfClass:UITabBarController.class]) {
        PCGroupCollectProfiles(((UITabBarController *)controller).selectedViewController, window, profiles);
    } else {
        for (UIViewController *child in controller.childViewControllers) PCGroupCollectProfiles(child, window, profiles);
    }
}
static BOOL PCGroupReadProfile(id profile, NSString **userID, NSString **userName) {
    if (!PCGroupScope() || !PCGroupExactProfile(profile) ||
        !PCGroupSignature(class_getInstanceMethod(object_getClass(profile), sel_registerName("userId")), "@", 2) ||
        !PCGroupSignature(class_getInstanceMethod(object_getClass(profile), sel_registerName("userName")), "@", 2)) return NO;
    id identifier = ((id (*)(id, SEL))objc_msgSend)(profile, sel_registerName("userId"));
    id name = ((id (*)(id, SEL))objc_msgSend)(profile, sel_registerName("userName"));
    if (![identifier isKindOfClass:NSString.class] || [[identifier stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] == 0) return NO;
    if (userID != NULL) *userID = identifier;
    if (userName != NULL) *userName = [name isKindOfClass:NSString.class] && [name length] > 0 ? name : @"Perfil";
    return YES;
}
static Class PCGroupSearchRouter(void) {
    Class router = NSClassFromString(@"TRRouterManager");
    return router != Nil && strcmp(class_getName(router), "TRRouterManager") == 0 &&
        PCGroupSignature(class_getClassMethod(router, sel_registerName("pushSearchController")), "v", 2) ? router : Nil;
}
static Class PCGroupListRouter(void) {
    Class router = NSClassFromString(@"Clapper.DMGroupChatRouter");
    if (router == Nil) router = objc_getClass("_TtC7Clapper17DMGroupChatRouter");
    if (router == Nil) return Nil;
    const char *name = class_getName(router);
    return (strcmp(name, "Clapper.DMGroupChatRouter") == 0 || strcmp(name, "_TtC7Clapper17DMGroupChatRouter") == 0) &&
        PCGroupSignature(class_getClassMethod(router, sel_registerName("turnToListGroupVCWithUserId:targetName:source:")), "v", 5) ? router : Nil;
}

@interface PCGroupContext : NSObject
@property(nonatomic, weak) UIWindow *window;
@property(nonatomic, weak) UIViewController *controller;
@end
@implementation PCGroupContext @end

@protocol PCGroupNativeMenuItem;
@protocol PCGroupNativeMenu <NSObject>
- (instancetype)initWithTitle:(NSString *)title;
@property(nonatomic, readonly) NSArray<id<PCGroupNativeMenuItem>> *itemArray;
- (void)addItem:(id<PCGroupNativeMenuItem>)item;
@end
@protocol PCGroupNativeMenuItem <NSObject>
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) id target;
@property(nonatomic) SEL action;
@property(nonatomic, strong) id<PCGroupNativeMenu> submenu;
@end

@interface PCGroupSearchController : NSObject
@property(nonatomic, strong) NSUserDefaults *defaults;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (PCGroupContext *)currentContext;
- (UIViewController *)profileInContext:(PCGroupContext *)context;
- (void)presentTitle:(NSString *)title message:(NSString *)message continueTitle:(NSString *)continueTitle action:(void (^)(void))action;
- (void)searchByCreator:(id)sender;
- (void)groupsForProfile:(id)sender;
- (void)showFAMInformation:(id)sender;
- (BOOL)openNativeSearch;
- (void)installMenu;
@end
static PCGroupSearchController *PCGroupSearch;

@implementation PCGroupSearchController
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) self.defaults = defaults;
    return self;
}
- (PCGroupContext *)currentContext {
    if (!PCGroupScope() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return nil;
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (!candidate.isKeyWindow || candidate.hidden || candidate.alpha <= 0.01) continue;
            if (window != nil && window != candidate) return nil;
            window = candidate;
        }
    }
    UIViewController *controller = PCGroupFrontController(window.rootViewController);
    if (window == nil || !PCGroupVisible(controller.viewIfLoaded, window) || [controller isKindOfClass:UIAlertController.class] ||
        controller.isBeingPresented || controller.isBeingDismissed || controller.isMovingFromParentViewController ||
        controller.transitionCoordinator != nil || controller.navigationController.transitionCoordinator != nil ||
        PCGroupBlockingContent(window)) return nil;
    PCGroupContext *context = [PCGroupContext new]; context.window = window; context.controller = controller;
    return context;
}
- (UIViewController *)profileInContext:(PCGroupContext *)context {
    if (context == nil) return nil;
    NSMutableSet *profiles = [NSMutableSet new];
    PCGroupCollectProfiles(context.controller, context.window, profiles);
    return profiles.count == 1 ? profiles.anyObject : nil;
}
- (void)presentTitle:(NSString *)title message:(NSString *)message continueTitle:(NSString *)continueTitle action:(void (^)(void))action {
    PCGroupContext *context = [self currentContext];
    if (context == nil) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    if (continueTitle != nil && action != nil) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIViewController *presenter = context.controller;
        [alert addAction:[UIAlertAction actionWithTitle:continueTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *button) {
            [presenter dismissViewControllerAnimated:YES completion:^{ if ([self currentContext] != nil) action(); }];
        }]];
    } else {
        [alert addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
    }
    [context.controller presentViewController:alert animated:YES completion:nil];
}
- (BOOL)openNativeSearch {
    if (!PCGroupScope() || [self currentContext] == nil) return NO;
    Class router = PCGroupSearchRouter();
    if (router == Nil) {
        [self presentTitle:@"Buscar grupos" message:@"No se pudo abrir el buscador de Clapper en esta pantalla. Vuelve al inicio e inténtalo otra vez." continueTitle:nil action:nil];
        return NO;
    }
    [NSNotificationCenter.defaultCenter postNotificationName:PCGroupBrowseNotification object:nil];
    ((void (*)(id, SEL))objc_msgSend)(router, sel_registerName("pushSearchController"));
    return YES;
}
- (void)searchByCreator:(id)sender {
    (void)sender;
    if (!PCGroupScope() || [self currentContext] == nil) return;
    if ([self.defaults boolForKey:PCGroupGuidePreference]) { [self openNativeSearch]; return; }
    [NSNotificationCenter.defaultCenter postNotificationName:PCGroupBrowseNotification object:nil];
    [self presentTitle:@"Buscar grupos por creador" message:@"Busca el nombre o @usuario del creador en Usuarios. Abre su perfil y elige Grupos, o usa Grupos → Ver grupos del perfil abierto. Clapper mostrará los grupos disponibles y sus condiciones para unirte." continueTitle:@"Buscar creadores" action:^{
        if ([self openNativeSearch]) [self.defaults setBool:YES forKey:PCGroupGuidePreference];
    }];
}
- (void)groupsForProfile:(id)sender {
    (void)sender;
    if (!PCGroupScope()) return;
    PCGroupContext *context = [self currentContext];
    if (context == nil) return;
    UIViewController *profile = [self profileInContext:context];
    NSString *userID = nil, *userName = nil;
    Class router = PCGroupListRouter();
    if (!PCGroupReadProfile(profile, &userID, &userName) || router == Nil) {
        [self presentTitle:@"Ver grupos del perfil" message:@"Abre primero el perfil del creador. Después vuelve a este menú para ver sus grupos disponibles." continueTitle:nil action:nil];
        return;
    }
    // Getters and the routing action are the app's own public ObjC contracts.
    // No stored Swift model, group membership, payment or join action is changed.
    [NSNotificationCenter.defaultCenter postNotificationName:PCGroupBrowseNotification object:nil];
    ((void (*)(id, SEL, NSString *, NSString *, NSString *))objc_msgSend)(router,
        sel_registerName("turnToListGroupVCWithUserId:targetName:source:"), userID, userName, PCGroupProfileSource);
}
- (void)showFAMInformation:(id)sender {
    (void)sender;
    if (!PCGroupScope() || [self currentContext] == nil) return;
    [NSNotificationCenter.defaultCenter postNotificationName:PCGroupBrowseNotification object:nil];
    [self presentTitle:@"Comunidades FAM" message:@"Clapper anunció la retirada de los niveles FAM y de Clubs el 21 de octubre de 2026. Puedes buscar grupos de chat activos por creador. Este acceso no reactiva funciones retiradas por Clapper." continueTitle:@"Ver anuncio de Clapper" action:^{
        if (PCGroupScope() && [self currentContext] != nil) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:PCGroupFAMAnnouncement] options:@{} completionHandler:nil];
        }
    }];
}
- (BOOL)validateMenuItem:(id<PCGroupNativeMenuItem>)item {
    PCGroupContext *context = [self currentContext];
    if (context == nil) return NO;
    if (item.action == @selector(groupsForProfile:)) return [self profileInContext:context] != nil && PCGroupListRouter() != Nil;
    return item.action != @selector(searchByCreator:) || PCGroupSearchRouter() != Nil;
}
- (void)installMenu {
    if (!PCGroupScope()) return;
    id __unsafe_unretained *slot = (id __unsafe_unretained *)dlsym(RTLD_DEFAULT, "NSApp");
    id application = slot != NULL ? *slot : nil;
    id<PCGroupNativeMenu> mainMenu = application != nil ? ((id (*)(id, SEL))objc_msgSend)(application, sel_registerName("mainMenu")) : nil;
    if (mainMenu == nil) return;
    for (id<PCGroupNativeMenuItem> item in mainMenu.itemArray) if ([item.identifier isEqualToString:PCGroupMenuIdentifier]) return;
    Class menuClass = NSClassFromString(@"NSMenu"), itemClass = NSClassFromString(@"NSMenuItem");
    id<PCGroupNativeMenu> menu = [(id<PCGroupNativeMenu>)[menuClass alloc] initWithTitle:@"Grupos"];
    NSArray<NSString *> *titles = @[@"Buscar grupos por creador…", @"Ver grupos del perfil abierto", @"Sobre comunidades FAM…"];
    SEL actions[] = {@selector(searchByCreator:), @selector(groupsForProfile:), @selector(showFAMInformation:)};
    for (NSUInteger index = 0; index < titles.count; index++) {
        id<PCGroupNativeMenuItem> item = [(id<PCGroupNativeMenuItem>)[itemClass alloc] initWithTitle:titles[index] action:actions[index] keyEquivalent:@""];
        item.target = self; [menu addItem:item];
    }
    id<PCGroupNativeMenuItem> top = [(id<PCGroupNativeMenuItem>)[itemClass alloc] initWithTitle:@"Grupos" action:NULL keyEquivalent:@""];
    top.identifier = PCGroupMenuIdentifier; top.submenu = menu; [mainMenu addItem:top];
    os_log(OS_LOG_DEFAULT, "[PlayCover] Group browsing menu loaded");
}
@end

static void PCGroupRetry(void) { [PCGroupSearch installMenu]; }
@interface PCClapperGroupSearch : NSObject @end
@implementation PCClapperGroupSearch
+ (void)load {
#if !defined(PC_GROUP_SEARCH_TEST)
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCGroupSearch = [[PCGroupSearchController alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
        PCGroupObservers = [NSMutableArray new];
        for (NSString *name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification,
                UISceneDidActivateNotification, @"NSApplicationDidFinishLaunchingNotification", @"NSApplicationDidBecomeActiveNotification"]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { PCGroupRetry(); }];
            [PCGroupObservers addObject:observer];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ PCGroupRetry(); });
    }
#endif
}
@end
