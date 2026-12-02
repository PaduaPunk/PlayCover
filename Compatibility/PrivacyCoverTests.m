// SPDX-License-Identifier: GPL-3.0-or-later
#define PC_PRIVACY_TEST 1
#pragma clang diagnostic ignored "-Wunused-variable"
#pragma clang diagnostic ignored "-Wunused-function"
#import "ClapperPrivacy.m"
#import <stdlib.h>

static NSInteger muteCalls, unmuteCalls;
static BOOL canSilence = YES;
BOOL PCSetStandardLocalPlaybackMasked(BOOL value) { if (value) muteCalls++; else unmuteCalls++; return canSilence; }
BOOL PCSetTencentLocalPlaybackMasked(BOOL value) { if (value) muteCalls++; else unmuteCalls++; return canSilence; }
BOOL PCSetAgoraLocalPlaybackMasked(BOOL value) { if (value) muteCalls++; else unmuteCalls++; return canSilence; }
BOOL PCSetCDNLocalPlaybackMasked(BOOL value) { if (value) muteCalls++; else unmuteCalls++; return canSilence; }
static void check(BOOL value, const char *message) { if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); } }

// A plain UIKit viewport exercises the real cover without creating a native
// window/scene before UIApplicationMain in this isolated command-line fixture.
@interface PrivacyFixtureWindow : UIView
@property(nonatomic, strong) UIViewController *rootViewController;
@end
@implementation PrivacyFixtureWindow
- (BOOL)isHidden { return NO; }
- (BOOL)isKeyWindow { return NO; }
- (UIWindowScene *)windowScene { return nil; }
@end
@interface PrivacyFixtureController : PCPrivacyController
@property(nonatomic, strong) PrivacyFixtureWindow *fixtureWindow;
@property(nonatomic) BOOL fixtureActive;
@end
@implementation PrivacyFixtureController
- (BOOL)applicationIsActive { return self.fixtureActive; }
- (BOOL)isApplicationWindow:(UIWindow *)window { return (id)window == self.fixtureWindow; }
- (void)refreshWindows { [self refreshWindow:(UIWindow *)self.fixtureWindow]; }
@end

int main(void) {
    @autoreleasepool {
        NSString *suite = [@"io.playcover.PrivacyCoverTest." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        PrivacyFixtureController *controller = [[PrivacyFixtureController alloc] initWithDefaults:defaults];
        if (!PCPrivacyScope()) {
            [controller mask:nil]; [controller chooseAutomatic:nil];
            check(!PCClapperPrivacyIsMasked() && muteCalls == 0 && !controller.automatic, "unrelated app unchanged");
            puts("PASS: privacy controls leave unrelated app unchanged");
        } else {
            PrivacyFixtureWindow *window = [[PrivacyFixtureWindow alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
            controller.fixtureWindow = window;
            UIViewController *root = [UIViewController new];
            root.view = [[UIView alloc] initWithFrame:window.bounds];
            window.rootViewController = root;
            [window addSubview:root.view];
            UIView *video = [[UIView alloc] initWithFrame:root.view.bounds];
            [root.view addSubview:video];
            CGRect before = video.frame;
            [controller lostFocus]; check(!PCClapperPrivacyIsMasked(), "manual mode does not mask on focus loss");
            [controller mask:nil];
            PCPrivacyWindowState *state = [controller.windows objectForKey:(UIWindow *)window];
            check(state.cover != nil && state.cover.superview == window && window.subviews.lastObject == state.cover, "opaque front cover");
            check(state.cover.opaque && state.cover.alpha == 1 && !state.cover.hidden, "cover fully opaque");
            check(state.cover.imageView.image != nil && CGSizeEqualToSize(state.cover.imageView.image.size, CGSizeMake(480, 1053)), "exact supplied image bundled");
            check(CGRectEqualToRect(before, video.frame) && video.superview == root.view && !video.hidden && video.alpha == 1 &&
                root.view.userInteractionEnabled, "underlying live hierarchy and geometry remain intact");
            check(PCClapperPrivacyIsMasked() && muteCalls == 4 && state.cover.audioWarning.hidden, "all local output backends silenced");
            check([state.cover hitTest:CGPointMake(30, 30) withEvent:nil] == state.cover, "reveal click cannot target underlying controls");
            window.bounds = CGRectMake(0, 0, 585, 1266); [controller refreshWindows];
            check(CGRectEqualToRect(state.cover.frame, window.bounds), "cover follows proportional window resize");
            check([[state.cover actionsForTarget:controller forControlEvent:UIControlEventTouchUpInside] containsObject:@"showContent:"], "single tap is wired only to reveal action");
            // UIApplicationMain owns actual action dispatch; this CLI fixture
            // invokes the wired target after verifying hit testing and wiring.
            [controller showContent:state.cover];
            check(!PCClapperPrivacyIsMasked() && state.cover.superview == nil && unmuteCalls == 4, "one click restores view and local audio");
            controller.fixtureActive = YES; [controller chooseAutomatic:nil];
            check(controller.automatic && !PCClapperPrivacyIsMasked(), "automatic setting waits for focus loss");
            controller.fixtureActive = NO; [controller lostFocus];
            check(PCClapperPrivacyIsMasked(), "automatic cover on losing focus");
            [controller chooseManual:nil]; check(PCClapperPrivacyIsMasked() && !controller.automatic, "manual setting preserves current cover until click");
            [controller showContent:nil];
            canSilence = NO; [controller mask:nil];
            state = [controller.windows objectForKey:(UIWindow *)window];
            check(!state.cover.audioWarning.hidden && !controller.audioReady, "real output failure never claims silence");
            [controller showContent:nil];
            check(![defaults boolForKey:PCPrivacyStatePreference] && ![defaults boolForKey:PCPrivacyPreference], "settings and reveal state persist correctly");
            puts("PASS: exact cover, resize, click isolation, manual/automatic modes, audio state and unchanged live hierarchy");
        }
        [defaults removePersistentDomainForName:suite];
    }
    return 0;
}
