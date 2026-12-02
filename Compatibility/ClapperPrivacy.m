// SPDX-License-Identifier: GPL-3.0-or-later
// A front cover only: underlying controllers, media views and recorders stay
// attached, visible to their SDKs, and receive their normal lifecycle events.
#import "ClapperPrivacy.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <dlfcn.h>

NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"PCClapperPrivacyAudioStatusChanged";
static atomic_bool PCPrivacyMasked;
static NSString *const PCPrivacyPreference = @"io.playcover.clapper.privacy-auto-mask";
static NSString *const PCPrivacyStatePreference = @"io.playcover.clapper.privacy-mask-active";
static NSString *const PCPrivacyMenuID = @"io.playcover.clapper.privacy-menu";
static void (*PCPrivacyOriginalWindowLayout)(UIWindow *, SEL);
static NSMutableArray *PCPrivacyObservers;

static BOOL PCPrivacyScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
BOOL PCClapperPrivacyIsMasked(void) {
    return PCPrivacyScope() && atomic_load_explicit(&PCPrivacyMasked, memory_order_acquire);
}

@interface PCPrivacyCover : UIControl
@property(nonatomic, strong) UIImageView *imageView;
@property(nonatomic, strong) UILabel *audioWarning;
@end
@implementation PCPrivacyCover
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event { (void)presses; (void)event; }
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event { (void)presses; (void)event; }
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event { (void)presses; (void)event; }
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.95 green:0.96 blue:0.97 alpha:1];
        self.opaque = YES;
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.accessibilityViewIsModal = YES;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"WMS Flow";
        self.accessibilityHint = @"Pulsa para mostrar el contenido.";
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.layer.zPosition = 1000000;
        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _imageView.contentMode = UIViewContentModeScaleAspectFit;
        _imageView.userInteractionEnabled = NO;
        [self addSubview:_imageView];
        _audioWarning = [[UILabel alloc] initWithFrame:CGRectZero];
        _audioWarning.numberOfLines = 0;
        _audioWarning.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _audioWarning.textAlignment = NSTextAlignmentCenter;
        _audioWarning.backgroundColor = UIColor.systemYellowColor;
        _audioWarning.textColor = UIColor.blackColor;
        _audioWarning.text = @"No se pudo asegurar el silencio. Revisa Privacidad.";
        _audioWarning.hidden = YES;
        _audioWarning.userInteractionEnabled = NO;
        [self addSubview:_audioWarning];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.imageView.frame = self.bounds;
    self.audioWarning.frame = CGRectMake(0, MAX(0, self.bounds.size.height - 56), self.bounds.size.width, 56);
}
@end

@interface PCPrivacyWindowState : NSObject
@property(nonatomic, weak) UIWindow *window;
@property(nonatomic, strong) PCPrivacyCover *cover;
@end
@implementation PCPrivacyWindowState @end

@protocol PCPrivacyMenuItem;
@protocol PCPrivacyMenu <NSObject>
- (instancetype)initWithTitle:(NSString *)title;
@property(nonatomic, readonly) NSArray<id<PCPrivacyMenuItem>> *itemArray;
- (void)addItem:(id<PCPrivacyMenuItem>)item;
@end
@protocol PCPrivacyMenuItem <NSObject>
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) id target;
@property(nonatomic) SEL action;
@property(nonatomic) NSInteger state;
@property(nonatomic) NSUInteger keyEquivalentModifierMask;
@property(nonatomic, strong) id<PCPrivacyMenu> submenu;
@end

@interface PCPrivacyController : NSObject
@property(nonatomic, strong) NSMapTable<UIWindow *, PCPrivacyWindowState *> *windows;
@property(nonatomic, strong) NSMapTable<UIWindowScene *, id> *sceneTitles;
@property(nonatomic, strong) NSUserDefaults *defaults;
@property(nonatomic, strong) UIImage *coverImage;
@property(nonatomic, strong) id nativeIcon;
@property(nonatomic) BOOL automatic;
@property(nonatomic) BOOL refreshing;
@property(nonatomic) BOOL losingFocus;
@property(nonatomic) BOOL audioReady;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) id<PCPrivacyMenuItem> statusItem, manualItem, automaticItem;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (void)mask:(id)sender;
- (void)showContent:(id)sender;
- (void)chooseManual:(id)sender;
- (void)chooseAutomatic:(id)sender;
- (void)lostFocus;
- (void)audioFailed;
- (void)refreshWindows;
- (void)refreshWindow:(UIWindow *)window;
- (void)installMenu;
- (void)updateMenu;
@end
static PCPrivacyController *PCPrivacy;

@implementation PCPrivacyController
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _windows = [NSMapTable weakToStrongObjectsMapTable];
        _sceneTitles = [NSMapTable weakToStrongObjectsMapTable];
        _defaults = defaults;
        _automatic = [defaults boolForKey:PCPrivacyPreference];
        _audioReady = YES;
    }
    return self;
}
- (UIImage *)loadCover {
    if (self.coverImage == nil) {
        NSString *path = [NSBundle.mainBundle pathForResource:@"WMS-Cover" ofType:@"png"];
        if (path != nil) self.coverImage = [UIImage imageWithContentsOfFile:path];
    }
    return self.coverImage;
}
- (BOOL)isApplicationWindow:(UIWindow *)window {
    if (window == nil || window.hidden || window.rootViewController == nil || window.windowScene == nil ||
        window.bounds.size.width <= 0 || window.bounds.size.height <= 0) return NO;
    NSString *role = window.windowScene.session.role;
    if (role != nil && ![role isEqualToString:UIWindowSceneSessionRoleApplication]) return NO;
    NSString *className = NSStringFromClass(window.class);
    return ![className containsString:@"Keyboard"] && ![className containsString:@"TextEffects"];
}
- (void)refreshWindow:(UIWindow *)window {
    if (!PCPrivacyScope() || !NSThread.isMainThread || !PCClapperPrivacyIsMasked() ||
        self.refreshing || ![self isApplicationWindow:window]) return;
    self.refreshing = YES;
    PCPrivacyWindowState *state = [self.windows objectForKey:window];
    if (state == nil) {
        state = [PCPrivacyWindowState new];
        state.window = window;
        if (window.windowScene != nil && [self.sceneTitles objectForKey:window.windowScene] == nil)
            [self.sceneTitles setObject:window.windowScene.title ?: NSNull.null forKey:window.windowScene];
        state.cover = [[PCPrivacyCover alloc] initWithFrame:window.bounds];
        state.cover.imageView.image = [self loadCover];
        [state.cover addTarget:self action:@selector(showContent:) forControlEvents:UIControlEventTouchUpInside];
        [self.windows setObject:state forKey:window];
    }
    if (state.cover.superview != window) [window addSubview:state.cover];
    if (!CGRectEqualToRect(state.cover.frame, window.bounds)) state.cover.frame = window.bounds;
    state.cover.audioWarning.hidden = self.audioReady;
    if (window.subviews.lastObject != state.cover) [window bringSubviewToFront:state.cover];
    if (![window.windowScene.title isEqualToString:@"WMS Flow"]) window.windowScene.title = @"WMS Flow";
    if (!self.losingFocus && window.isKeyWindow && [self applicationIsActive] && !state.cover.isFirstResponder)
        [state.cover becomeFirstResponder];
    self.refreshing = NO;
}
- (void)refreshWindows {
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) [self refreshWindow:window];
    }
}
- (void)mask:(id)sender {
    (void)sender;
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    atomic_store_explicit(&PCPrivacyMasked, true, memory_order_release);
    [self.defaults setBool:YES forKey:PCPrivacyStatePreference];
    // Muting concerns local output only. Media sources remain subscribed and
    // recording backends copy their audio before the speaker-only silence.
    BOOL standard = PCSetStandardLocalPlaybackMasked(YES);
    BOOL tencent = PCSetTencentLocalPlaybackMasked(YES);
    BOOL agora = PCSetAgoraLocalPlaybackMasked(YES);
    BOOL cdn = PCSetCDNLocalPlaybackMasked(YES);
    self.audioReady = standard && tencent && agora && cdn;
    [NSNotificationCenter.defaultCenter postNotificationName:@"PCClapperPrivacyWillMask" object:nil];
    [self refreshWindows];
    if (self.timer == nil) {
        __weak PCPrivacyController *weakSelf = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(__unused NSTimer *timer) {
            [weakSelf refreshWindows];
        }];
    }
    [self updateMenu];
}
- (void)showContent:(id)sender {
    (void)sender;
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    // The revealing click is handled by the cover itself and cannot reach
    // gifts, comments, navigation, or any other underlying control.
    atomic_store_explicit(&PCPrivacyMasked, false, memory_order_release);
    [self.defaults setBool:NO forKey:PCPrivacyStatePreference];
    [self.timer invalidate]; self.timer = nil;
    for (PCPrivacyWindowState *state in self.windows.objectEnumerator) {
        [state.cover removeFromSuperview];
    }
    for (UIWindowScene *scene in self.sceneTitles.keyEnumerator) {
        id title = [self.sceneTitles objectForKey:scene];
        if ([scene.title isEqualToString:@"WMS Flow"]) scene.title = title == NSNull.null ? nil : title;
    }
    [self.sceneTitles removeAllObjects];
    [self.windows removeAllObjects];
    PCSetStandardLocalPlaybackMasked(NO);
    PCSetTencentLocalPlaybackMasked(NO);
    PCSetAgoraLocalPlaybackMasked(NO);
    PCSetCDNLocalPlaybackMasked(NO);
    self.audioReady = YES;
    [self updateMenu];
}
- (void)chooseManual:(id)sender {
    (void)sender;
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    self.automatic = NO;
    [self.defaults setBool:NO forKey:PCPrivacyPreference];
    [self updateMenu];
}
- (BOOL)applicationIsActive {
    Class kind = NSClassFromString(@"NSApplication");
    SEL shared = NSSelectorFromString(@"sharedApplication"), active = NSSelectorFromString(@"isActive");
    id application = [kind respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(kind, shared) : nil;
    if ([application respondsToSelector:active]) return ((BOOL (*)(id, SEL))objc_msgSend)(application, active);
    return UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}
- (void)chooseAutomatic:(id)sender {
    (void)sender;
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    self.automatic = YES;
    [self.defaults setBool:YES forKey:PCPrivacyPreference];
    if (![self applicationIsActive]) [self mask:nil];
    [self updateMenu];
}
- (void)lostFocus {
    if (self.automatic) {
        self.losingFocus = YES;
        [self mask:nil];
        self.losingFocus = NO;
    }
}
- (void)audioFailed {
    if (!PCClapperPrivacyIsMasked()) return;
    self.audioReady = NO;
    [self refreshWindows];
    [self updateMenu];
}
- (void)updateMenu {
    self.manualItem.state = self.automatic ? 0 : 1;
    self.automaticItem.state = self.automatic ? 1 : 0;
    self.statusItem.title = PCClapperPrivacyIsMasked() ? (self.audioReady ? @"Cubierta activa · salida silenciada" : @"Cubierta activa · revisar audio") : @"Contenido visible";
}
- (BOOL)validateMenuItem:(id<PCPrivacyMenuItem>)item {
    if (!PCPrivacyScope() || !NSThread.isMainThread) return NO;
    if (item.action == @selector(mask:)) return !PCClapperPrivacyIsMasked();
    if (item.action == @selector(showContent:)) return PCClapperPrivacyIsMasked();
    return item.action == @selector(chooseManual:) || item.action == @selector(chooseAutomatic:);
}
- (void)installMenu {
    if (!PCPrivacyScope() || !NSThread.isMainThread) return;
    id __unsafe_unretained *slot = (id __unsafe_unretained *)dlsym(RTLD_DEFAULT, "NSApp");
    id application = slot != NULL ? *slot : nil;
    // Refresh the running Dock icon as well as the bundle's Finder icon.
    // NSImage stays behind public AppKit selectors for this Catalyst library.
    SEL setIcon = NSSelectorFromString(@"setApplicationIconImage:");
    if (application != nil && [application respondsToSelector:setIcon]) {
        if (self.nativeIcon == nil) {
            NSString *path = [NSBundle.mainBundle pathForResource:@"PCWMS" ofType:@"icns"];
            Class imageClass = NSClassFromString(@"NSImage");
            if (path != nil && imageClass != Nil)
                self.nativeIcon = ((id (*)(id, SEL, id))objc_msgSend)([imageClass alloc], NSSelectorFromString(@"initWithContentsOfFile:"), path);
        }
        if (self.nativeIcon != nil) ((void (*)(id, SEL, id))objc_msgSend)(application, setIcon, self.nativeIcon);
    }
    id<PCPrivacyMenu> main = application != nil ? ((id (*)(id, SEL))objc_msgSend)(application, NSSelectorFromString(@"mainMenu")) : nil;
    if (main == nil) return;
    for (id<PCPrivacyMenuItem> item in main.itemArray) if ([item.identifier isEqualToString:PCPrivacyMenuID]) return;
    Class menuClass = NSClassFromString(@"NSMenu"), itemClass = NSClassFromString(@"NSMenuItem");
    id<PCPrivacyMenu> menu = [(id<PCPrivacyMenu>)[menuClass alloc] initWithTitle:@"Privacidad"];
    NSArray *titles = @[@"Contenido visible", @"Enmascarar ahora", @"Mostrar contenido", @"Modo manual", @"Automático al perder el foco"];
    SEL actions[] = {NULL, @selector(mask:), @selector(showContent:), @selector(chooseManual:), @selector(chooseAutomatic:)};
    for (NSUInteger index = 0; index < titles.count; index++) {
        id<PCPrivacyMenuItem> item = [(id<PCPrivacyMenuItem>)[itemClass alloc] initWithTitle:titles[index] action:actions[index] keyEquivalent:index == 1 ? @"h" : @""];
        item.target = self;
        if (index == 1) item.keyEquivalentModifierMask = (1U << 20) | (1U << 17); // Command + Shift + H
        [menu addItem:item];
        if (index == 0) self.statusItem = item;
        if (index == 3) self.manualItem = item;
        if (index == 4) self.automaticItem = item;
    }
    id<PCPrivacyMenuItem> top = [(id<PCPrivacyMenuItem>)[itemClass alloc] initWithTitle:@"Privacidad" action:NULL keyEquivalent:@""];
    top.identifier = PCPrivacyMenuID; top.submenu = menu; [main addItem:top];
    [self updateMenu];
}
@end

static void PCPrivacyWindowLayout(UIWindow *window, SEL selector) {
    PCPrivacyOriginalWindowLayout(window, selector);
    [PCPrivacy refreshWindow:window];
}
@interface PCClapperPrivacy : NSObject @end
@implementation PCClapperPrivacy
+ (void)load {
#if !defined(PC_PRIVACY_TEST)
    @autoreleasepool {
        if (!PCPrivacyScope()) return;
        PCPrivacy = [[PCPrivacyController alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
        PCPrivacyObservers = [NSMutableArray new];
        Method layout = class_getInstanceMethod(UIWindow.class, @selector(layoutSubviews));
        PCPrivacyOriginalWindowLayout = (void *)method_getImplementation(layout);
        class_replaceMethod(UIWindow.class, @selector(layoutSubviews), (IMP)PCPrivacyWindowLayout, method_getTypeEncoding(layout));
        for (NSString *name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification,
                UISceneDidActivateNotification, @"NSApplicationDidFinishLaunchingNotification", @"NSApplicationDidBecomeActiveNotification"]) {
            [PCPrivacyObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { [PCPrivacy installMenu]; [PCPrivacy refreshWindows]; }]];
        }
        for (NSString *name in @[UIApplicationWillResignActiveNotification, @"NSApplicationWillResignActiveNotification",
                @"NSApplicationDidResignActiveNotification"]) {
            [PCPrivacyObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { [PCPrivacy lostFocus]; }]];
        }
        for (NSString *name in @[UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeKeyNotification]) {
            [PCPrivacyObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { [PCPrivacy refreshWindows]; }]];
        }
        [PCPrivacyObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:PCClapperPrivacyAudioStatusChanged object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) { [PCPrivacy audioFailed]; }]];
        dispatch_async(dispatch_get_main_queue(), ^{
            [PCPrivacy installMenu];
            if (PCPrivacy.automatic || [PCPrivacy.defaults boolForKey:PCPrivacyStatePreference]) [PCPrivacy mask:nil];
        });
    }
#endif
}
@end
