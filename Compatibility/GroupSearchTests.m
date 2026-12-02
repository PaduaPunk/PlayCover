// SPDX-License-Identifier: GPL-3.0-or-later
// Production menu actions against typed native-router fixtures. No app user
// data, real navigation, joining, network requests, or browser opening.
#define PC_GROUP_SEARCH_TEST 1
#import "ClapperGroupSearch.m"
#import <assert.h>

static NSUInteger PCGroupTestSearchCalls, PCGroupTestListCalls;
static NSString *PCGroupTestRoutedID, *PCGroupTestRoutedName, *PCGroupTestRoutedSource;
__attribute__((objc_runtime_name("TRRouterManager")))
@interface PCGroupTestSearchRouter : NSObject
+ (void)pushSearchController;
@end
@implementation PCGroupTestSearchRouter
+ (void)pushSearchController { PCGroupTestSearchCalls++; }
@end
__attribute__((objc_runtime_name("Clapper.DMGroupChatRouter")))
@interface PCGroupTestListRouter : NSObject
+ (void)turnToListGroupVCWithUserId:(NSString *)identifier targetName:(NSString *)name source:(NSString *)source;
@end
@implementation PCGroupTestListRouter
+ (void)turnToListGroupVCWithUserId:(NSString *)identifier targetName:(NSString *)name source:(NSString *)source {
    PCGroupTestListCalls++; PCGroupTestRoutedID = identifier; PCGroupTestRoutedName = name; PCGroupTestRoutedSource = source;
}
@end
__attribute__((objc_runtime_name("Clapper.TRProfileVC")))
@interface PCGroupTestProfile : UIViewController
@property(nonatomic, strong) id fixtureID, fixtureName;
@property(nonatomic) NSUInteger idReads, nameReads;
- (NSString *)userId;
- (NSString *)userName;
@end
@implementation PCGroupTestProfile
- (NSString *)userId { self.idReads++; return self.fixtureID; }
- (NSString *)userName { self.nameReads++; return self.fixtureName; }
@end
__attribute__((objc_runtime_name("_TtC7Clapper11TRProfileVC")))
@interface PCGroupTestBadProfile : UIViewController
- (NSInteger)userId;
- (NSString *)userName;
@end
@implementation PCGroupTestBadProfile
- (NSInteger)userId { assert(0); return 0; } // signature must reject without invocation
- (NSString *)userName { assert(0); return nil; }
@end
@interface PCGroupTestProfileSubclass : PCGroupTestProfile @end
@implementation PCGroupTestProfileSubclass @end
@interface PCGroupTestItem : NSObject
@property(nonatomic) SEL action;
@end
@implementation PCGroupTestItem @end
@interface PCGroupTestController : PCGroupSearchController
@property(nonatomic) BOOL allowed;
@property(nonatomic, strong) PCGroupContext *fixtureContext;
@property(nonatomic, strong) UIViewController *fixtureProfile;
@property(nonatomic, copy) NSString *lastTitle, *lastMessage, *lastContinue;
@property(nonatomic, copy) void (^pendingAction)(void);
@property(nonatomic) NSUInteger presentations;
@end
@implementation PCGroupTestController
- (PCGroupContext *)currentContext { return self.allowed ? self.fixtureContext : nil; }
- (UIViewController *)profileInContext:(PCGroupContext *)context { return context != nil ? self.fixtureProfile : nil; }
- (void)presentTitle:(NSString *)title message:(NSString *)message continueTitle:(NSString *)continueTitle action:(void (^)(void))action {
    self.presentations++; self.lastTitle = title; self.lastMessage = message; self.lastContinue = continueTitle; self.pendingAction = action;
}
@end
@interface PCGroupTestViewport : UIView
@property(nonatomic, weak) UIWindow *fixtureWindow;
@property(nonatomic) BOOL fixtureHidden;
@end
@implementation PCGroupTestViewport
- (UIWindow *)window { return self.fixtureWindow; }
- (BOOL)isHidden { return self.fixtureHidden || [super isHidden]; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveGiftView")))
@interface PCGroupTestGift : UIView @end
@implementation PCGroupTestGift @end
@interface PCGroupTestEditingField : UITextField @end
@implementation PCGroupTestEditingField
- (BOOL)isFirstResponder { return YES; }
@end
static PCGroupTestController *PCGroupMake(void) {
    NSString *suite = [@"io.playcover.GroupSearchTests." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults removePersistentDomainForName:suite];
    PCGroupTestController *controller = [[PCGroupTestController alloc] initWithDefaults:defaults];
    controller.allowed = YES; controller.fixtureContext = [PCGroupContext new]; return controller;
}
int main(void) {
    @autoreleasepool {
        (void)PCGroupRetry; (void)PCGroupObservers;
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        assert(PCGroupScope() == scoped);
        PCGroupTestController *controller = PCGroupMake();
        PCGroupTestProfile *profile = [PCGroupTestProfile new]; profile.fixtureID = @"fixture-creator"; profile.fixtureName = @"Fixture creator";
        controller.fixtureProfile = profile;
        __block NSUInteger notifications = 0;
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:PCGroupBrowseNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) { notifications++; }];
        if (!scoped) {
            [controller searchByCreator:nil]; [controller groupsForProfile:nil]; [controller showFAMInformation:nil];
            NSString *identifier = nil;
            assert(!PCGroupReadProfile(profile, &identifier, NULL));
            assert(PCGroupTestSearchCalls == 0 && PCGroupTestListCalls == 0 && controller.presentations == 0 && notifications == 0);
            [NSNotificationCenter.defaultCenter removeObserver:observer];
            puts("Group browsing unrelated scope PASS"); return 0;
        }
        assert(PCGroupSearchRouter() == PCGroupTestSearchRouter.class);
        assert(PCGroupListRouter() == PCGroupTestListRouter.class);
        assert(!PCGroupSignature(class_getInstanceMethod(PCGroupTestBadProfile.class, @selector(userId)), "@", 2));
        assert(!PCGroupSignature(class_getClassMethod(PCGroupTestListRouter.class, @selector(turnToListGroupVCWithUserId:targetName:source:)), "v", 4));
        assert(!PCGroupReadProfile([PCGroupTestBadProfile new], NULL, NULL));
        assert(!PCGroupReadProfile([PCGroupTestProfileSubclass new], NULL, NULL));

        [controller searchByCreator:nil];
        assert(controller.presentations == 1 && controller.pendingAction != nil && PCGroupTestSearchCalls == 0);
        assert(![controller.defaults boolForKey:PCGroupGuidePreference]);
        controller.pendingAction = nil; // Cancelling the guide performs no route and preserves first-time guide.
        [controller searchByCreator:nil];
        void (^continueAction)(void) = controller.pendingAction; controller.pendingAction = nil; continueAction();
        assert(PCGroupTestSearchCalls == 1 && [controller.defaults boolForKey:PCGroupGuidePreference]);
        NSUInteger presentations = controller.presentations;
        [controller searchByCreator:nil];
        assert(PCGroupTestSearchCalls == 2 && controller.presentations == presentations && notifications == 4);
        controller.allowed = NO; [controller searchByCreator:nil]; [controller groupsForProfile:nil]; [controller showFAMInformation:nil];
        assert(PCGroupTestSearchCalls == 2 && PCGroupTestListCalls == 0 && controller.presentations == presentations);
        controller.allowed = YES;
        // The menu can inspect visible profile class without reading its user fields.
        PCGroupTestItem *item = [PCGroupTestItem new]; item.action = @selector(groupsForProfile:);
        assert(((BOOL (*)(id, SEL, id))objc_msgSend)(controller, sel_registerName("validateMenuItem:"), item) && profile.idReads == 0 && profile.nameReads == 0);
        [controller groupsForProfile:nil];
        assert(PCGroupTestListCalls == 1 && profile.idReads == 1 && profile.nameReads == 1);
        assert([PCGroupTestRoutedID isEqualToString:@"fixture-creator"] && [PCGroupTestRoutedName isEqualToString:@"Fixture creator"]);
        assert([PCGroupTestRoutedSource isEqualToString:@"group_list_from_me"]);
        profile.fixtureName = @7; [controller groupsForProfile:nil]; assert(PCGroupTestListCalls == 2 && [PCGroupTestRoutedName isEqualToString:@"Perfil"]);
        profile.fixtureID = @" \n"; [controller groupsForProfile:nil]; assert(PCGroupTestListCalls == 2);
        profile.fixtureID = @7; [controller groupsForProfile:nil]; assert(PCGroupTestListCalls == 2);
        controller.fixtureProfile = nil; [controller groupsForProfile:nil]; assert(PCGroupTestListCalls == 2 && !((BOOL (*)(id, SEL, id))objc_msgSend)(controller, sel_registerName("validateMenuItem:"), item));
        [controller showFAMInformation:nil];
        assert([controller.lastMessage containsString:@"niveles FAM"] && [controller.lastMessage containsString:@"21 de octubre de 2026"]);
        assert([controller.lastContinue isEqualToString:@"Ver anuncio de Clapper"] && controller.pendingAction != nil);
        NSURL *announcement = [NSURL URLWithString:PCGroupFAMAnnouncement];
        assert([announcement.scheme isEqualToString:@"https"] && [announcement.host isEqualToString:@"blog.clapperapp.com"]);
        controller.pendingAction = nil; // Never open a browser in this test.
        [NSNotificationCenter.defaultCenter removeObserver:observer];

        // Real UIView geometry rejects hidden/ambiguous profile surfaces and overlays.
        PCGroupSearchController *lookup = [[PCGroupSearchController alloc] initWithDefaults:controller.defaults];
        UIViewController *container = [UIViewController new];
        PCGroupTestViewport *root = [[PCGroupTestViewport alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; container.view = root;
        PCGroupTestViewport *profileView = [[PCGroupTestViewport alloc] initWithFrame:root.bounds]; profile.view = profileView;
        [container addChildViewController:profile]; [root addSubview:profileView];
        PCGroupContext *context = [PCGroupContext new]; context.controller = container; context.window = (id)root;
        root.fixtureWindow = (id)root; profileView.fixtureWindow = (id)root;
        assert([lookup profileInContext:context] == profile);
        profileView.fixtureHidden = YES; assert([lookup profileInContext:context] == nil); profileView.fixtureHidden = NO;
        root.fixtureWindow = nil; profileView.fixtureWindow = nil;
        PCGroupTestProfile *second = [PCGroupTestProfile new];
        PCGroupTestViewport *secondView = [[PCGroupTestViewport alloc] initWithFrame:root.bounds]; second.view = secondView;
        [container addChildViewController:second]; [root addSubview:secondView];
        root.fixtureWindow = (id)root; profileView.fixtureWindow = (id)root; secondView.fixtureWindow = (id)root;
        assert([lookup profileInContext:context] == nil); // ambiguous visible profiles cannot select a creator
        secondView.fixtureHidden = YES; assert([lookup profileInContext:context] == profile);
        root.fixtureWindow = nil; profileView.fixtureWindow = nil; secondView.fixtureWindow = nil;
        assert(!PCGroupBlockingContent(root));
        PCGroupTestGift *gift = [[PCGroupTestGift alloc] initWithFrame:CGRectMake(0, 500, 390, 344)];
        root.fixtureWindow = nil; profileView.fixtureWindow = nil; [root addSubview:gift];
        assert(PCGroupBlockingContent(root));
        root.clipsToBounds = YES; gift.frame = CGRectMake(0, 900, 390, 344); assert(!PCGroupBlockingContent(root));
        gift.frame = CGRectMake(0, 0, 80, 60); assert(!PCGroupBlockingContent(root));
        PCGroupTestEditingField *editor = [[PCGroupTestEditingField alloc] initWithFrame:CGRectMake(0, 0, 100, 40)]; [root addSubview:editor];
        assert(PCGroupBlockingContent(root)); editor.hidden = YES; assert(!PCGroupBlockingContent(root));
        puts("Group browsing native routes, profile validation, guide and guards PASS");
    }
    return 0;
}
