// SPDX-License-Identifier: GPL-3.0-or-later
// Native zoom commands for Clapper's proportional phone canvas.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>

extern void PCSetClapperZoom(CGFloat factor);

@protocol PCClapperNativeMenuItem;
@protocol PCClapperNativeMenu <NSObject>
- (instancetype)initWithTitle:(NSString *)title;
- (NSArray<id<PCClapperNativeMenuItem>> *)itemArray;
- (void)addItem:(id<PCClapperNativeMenuItem>)item;
@end

@protocol PCClapperNativeMenuItem <NSObject>
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@property (copy) NSString *identifier;
@property (strong) id target;
@property NSUInteger keyEquivalentModifierMask;
@property (strong) id<PCClapperNativeMenu> submenu;
@end

static NSString * const PCZoomMenuIdentifier = @"io.playcover.clapper.proportional-zoom";
static NSMutableArray *PCZoomMenuObservers;

static id PCZoomObject(id object, NSString *selector) {
    return ((id (*)(id, SEL))objc_msgSend)(object, NSSelectorFromString(selector));
}

@interface PCClapperZoomMenu : NSObject
- (void)install;
@end

static PCClapperZoomMenu *PCZoomMenuController;

@implementation PCClapperZoomMenu
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) {
            return;
        }
        PCZoomMenuController = [self new];
        PCZoomMenuObservers = [NSMutableArray new];
        for (NSString *name in @[@"NSApplicationDidFinishLaunchingNotification",
                                 @"NSApplicationDidBecomeActiveNotification",
                                 @"UIApplicationDidFinishLaunchingNotification",
                                 @"UIApplicationDidBecomeActiveNotification"]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
                    (void)notification;
                    dispatch_async(dispatch_get_main_queue(), ^{ [PCZoomMenuController install]; });
                }];
            [PCZoomMenuObservers addObject:observer];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [PCZoomMenuController install]; });
    }
}

- (id<PCClapperNativeMenuItem>)itemWithTitle:(NSString *)title action:(SEL)action key:(NSString *)key {
    id<PCClapperNativeMenuItem> item = [(id<PCClapperNativeMenuItem>)[NSClassFromString(@"NSMenuItem") alloc]
        initWithTitle:title action:action keyEquivalent:key];
    item.target = self;
    item.keyEquivalentModifierMask = 1U << 20; // NSEventModifierFlagCommand
    return item;
}

- (void)install {
    id application = PCZoomObject(NSClassFromString(@"NSApplication"), @"sharedApplication");
    id<PCClapperNativeMenu> mainMenu = PCZoomObject(application, @"mainMenu");
    if (mainMenu == nil) {
        return;
    }
    for (id<PCClapperNativeMenuItem> item in mainMenu.itemArray) {
        if ([item.identifier isEqualToString:PCZoomMenuIdentifier]) {
            return;
        }
    }
    id<PCClapperNativeMenu> menu = [(id<PCClapperNativeMenu>)[NSClassFromString(@"NSMenu") alloc]
        initWithTitle:@"Tamaño"];
    [menu addItem:[self itemWithTitle:@"Aumentar tamaño" action:@selector(increase:) key:@"+"]];
    [menu addItem:[self itemWithTitle:@"Reducir tamaño" action:@selector(decrease:) key:@"-"]];
    [menu addItem:[self itemWithTitle:@"Tamaño original" action:@selector(reset:) key:@"0"]];
    id<PCClapperNativeMenuItem> item = [self itemWithTitle:@"Tamaño" action:NULL key:@""];
    item.identifier = PCZoomMenuIdentifier;
    item.submenu = menu;
    [mainMenu addItem:item];
}

- (void)increase:(id)sender {
    (void)sender;
    PCSetClapperZoom(1.15);
}

- (void)decrease:(id)sender {
    (void)sender;
    PCSetClapperZoom(1.0 / 1.15);
}

- (void)reset:(id)sender {
    (void)sender;
    PCSetClapperZoom(0);
}
@end
