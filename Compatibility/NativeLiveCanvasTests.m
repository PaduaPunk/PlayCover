// SPDX-License-Identifier: GPL-3.0-or-later
// Real UIKit coverage for independent native-canvas and secure-field A/B modes.
#import "ClapperLiveInput.m"
#import <dlfcn.h>
#import <stdlib.h>

static void PCNativeRequire(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static NSUInteger PCNativePolicyCalls, PCNativePolicyGeneration, PCNativePolicyObservedGeneration;
static __weak UIView *PCNativePolicyWrapper;
// Export a synthetic optional bridge. A generation change represents a newly
// joined model while the native secure BOOL remains unchanged.
__attribute__((visibility("default")))
void PCCaptureObserveNativeLivePolicy(UIView *wrapper) {
    PCNativePolicyCalls++;
    PCNativePolicyWrapper = wrapper;
    PCNativePolicyObservedGeneration = PCNativePolicyGeneration;
}

__attribute__((objc_runtime_name("mars_ios_base.HeeeNoScreenShotView")))
@interface PCNativeHost : UIView <UITextFieldDelegate> {
@public
    UITextField *textField;
    UIView *clearView;
}
@property(nonatomic, strong) UIView *nativeCanvas;
@end
@implementation PCNativeHost
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        textField = [[UITextField alloc] initWithFrame:self.bounds];
        textField.secureTextEntry = YES;
        textField.delegate = self;
        [super addSubview:textField];
        _nativeCanvas = textField.subviews.firstObject;
        PCNativeRequire(_nativeCanvas != nil, "UIKit must supply the original text canvas");
        _nativeCanvas.userInteractionEnabled = YES;
        clearView = [[UIView alloc] initWithFrame:self.bounds];
        [_nativeCanvas addSubview:clearView];
    }
    return self;
}
- (void)addSubview:(UIView *)view {
    [super addSubview:view];
    if (view != textField) [clearView addSubview:view];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    textField.frame = self.bounds;
    clearView.frame = self.bounds;
}
- (BOOL)textFieldShouldBeginEditing:(UITextField *)field { (void)field; return NO; }
@end

__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCNativeLive : UIViewController @end
@implementation PCNativeLive @end

static void PCNativeClick(PCNativeHost *host, UIButton *button) {
    CGPoint center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
    CGPoint location = [button convertPoint:center toView:host];
    UIView *hit = [host hitTest:location withEvent:nil];
    PCNativeRequire(hit == button, "the native canvas must route the physical hit to the existing button");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCNativeRequire(argc == 2, "mode missing");
        BOOL nativeCanvas = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverKeepNativeLiveCanvas"] boolValue];
        BOOL preserveSecure = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverPreserveNativeLiveSecureField"] boolValue];
        BOOL clapper = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        BOOL lifted = clapper && !nativeCanvas;
        BOOL nativeSecure = !clapper || preserveSecure;
        PCNativePolicyGeneration = 1;
        IMP baseLayout = class_getMethodImplementation(UIView.class, @selector(layoutSubviews));
        IMP secureSetter = class_getMethodImplementation(UITextField.class, @selector(setSecureTextEntry:));
        PCNativeRequire(PCInstallLiveInput(PCNativeHost.class) == clapper, "installation must remain scoped to Clapper");
        if (!clapper) {
            Dl_info setterImage = {0}, testImage = {0};
            PCNativeRequire(dladdr((const void *)secureSetter, &setterImage) != 0 &&
                dladdr((const void *)PCLivePrepareDecorativeInput, &testImage) != 0 &&
                setterImage.dli_fbase != testImage.dli_fbase, "an unrelated app must retain UIKit's secure setter");
        }
        PCNativeHost *host = [[PCNativeHost alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        UIView *group = host->clearView, *canvas = host.nativeCanvas;
        UITextField *field = host->textField;
        NSArray<UIView *> *wrapperChildren = host.subviews.copy;
        PCNativeRequire(field.secureTextEntry && group.superview == canvas, "an unattached host must retain its original policy and parent");
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = CGRectMake(20, 30, 100, 44);
        [host addSubview:button];
        UITextField *password = [[UITextField alloc] initWithFrame:CGRectMake(20, 110, 120, 40)];
        password.delegate = host;
        password.secureTextEntry = YES;
        [host addSubview:password];
        UITapGestureRecognizer *hostGesture = [UITapGestureRecognizer new]; [field addGestureRecognizer:hostGesture];
        UITapGestureRecognizer *buttonGesture = [UITapGestureRecognizer new]; [button addGestureRecognizer:buttonGesture];
        PCNativeLive *live = [PCNativeLive new]; live.view = host;
        [host layoutSubviews]; [field setNeedsLayout]; [field layoutIfNeeded];
        PCNativeRequire(host->clearView == group && group.superview == (lifted ? (UIView *)host : canvas) &&
            [group isDescendantOfView:field] == !lifted &&
            (lifted ? host.subviews.count == wrapperChildren.count + 1 && host.subviews.lastObject == group :
                [host.subviews isEqualToArray:wrapperChildren]), "canvas mode must preserve group identity and its selected parent");
        PCNativeRequire(field.secureTextEntry == nativeSecure && password.secureTextEntry,
            "secure-field mode must remain independent from canvas mode and child password policy");
        PCNativeRequire(hostGesture.enabled == !clapper && buttonGesture.enabled,
            "decorative gestures must yield while child controls keep their gestures");
        PCNativeClick(host, button);
        NSUInteger preparedPolicyCalls = PCNativePolicyCalls;
        [host layoutSubviews]; PCLivePrepareDecorativeInput(host);
        PCNativeRequire(PCNativePolicyCalls == preparedPolicyCalls && (clapper ? preparedPolicyCalls > 0 : preparedPolicyCalls == 0),
            "unchanged layouts must not poll the optional policy bridge");

        field.secureTextEntry = NO;
        PCNativeRequire(!field.secureTextEntry, "a delayed native NO must be applied immediately in every mode");
        if (clapper) {
            PCLiveInputCaptureState *state = objc_getAssociatedObject(field, &PCLiveInputCaptureKey);
            PCNativeRequire(state != nil && !state.requestedSecure, "the last native NO request must remain remembered");
            NSUInteger beforeRepeatedSetter = PCNativePolicyCalls;
            PCNativePolicyGeneration++;
            field.secureTextEntry = NO;
            PCNativeRequire(PCNativePolicyCalls == beforeRepeatedSetter + 1 && PCNativePolicyWrapper == host &&
                PCNativePolicyObservedGeneration == PCNativePolicyGeneration && !state.requestedSecure && !field.secureTextEntry,
                "an unchanged native setter must observe the newly joined policy exactly once");
            [host layoutSubviews]; PCLivePrepareDecorativeInput(host);
            PCNativeRequire(PCNativePolicyCalls == beforeRepeatedSetter + 1,
                "preparing after an unchanged native setter must not repeat its policy observation");
            PCLiveInputOriginalSecure(field, @selector(setSecureTextEntry:), YES);
            PCLivePrepareDecorativeInput(host);
            PCNativeRequire(!field.secureTextEntry && !state.requestedSecure,
                "prepare must restore the last native NO without changing the remembered request");
        }
        field.secureTextEntry = YES;
        PCNativeRequire(field.secureTextEntry == nativeSecure, "a delayed native YES must follow the secure-field mode without layout");
        if (clapper) {
            PCLiveInputCaptureState *state = objc_getAssociatedObject(field, &PCLiveInputCaptureKey);
            PCNativeRequire(state != nil && state.requestedSecure, "the last native YES request must remain remembered");
            PCLiveInputOriginalSecure(field, @selector(setSecureTextEntry:), !nativeSecure);
            PCLivePrepareDecorativeInput(host);
            PCNativeRequire(field.secureTextEntry == nativeSecure && state.requestedSecure,
                "prepare must restore the selected actual policy while preserving the native YES request");
        }
        [field setNeedsLayout]; [field layoutIfNeeded]; [host layoutSubviews];
        PCNativeRequire(host->clearView == group && group.superview == (lifted ? (UIView *)host : canvas) &&
            password.secureTextEntry && button.superview == group,
            "the delayed policy must preserve media and child ownership");
        PCNativeClick(host, button);

        if (clapper) {
            field.delegate = nil;
            PCLiveInputOriginalSecure(field, @selector(setSecureTextEntry:), NO);
            [host layoutSubviews];
            PCNativeRequire(field.secureTextEntry && group.superview == canvas &&
                objc_getAssociatedObject(field, &PCLiveInputCaptureKey) == nil && password.secureTextEntry,
                "losing decorative identity must restore the latest native YES and original parent");
            field.delegate = host;
            [host layoutSubviews];
            PCNativeRequire(field.secureTextEntry == nativeSecure && group.superview == (lifted ? (UIView *)host : canvas),
                "restoring decorative identity must preserve independent experiment modes");
            PCNativeClick(host, button);
        }

        live.view = [UIView new];
        UIViewController *profile = [UIViewController new]; profile.view = host;
        [host layoutSubviews];
        PCNativeRequire(field.secureTextEntry && password.secureTextEntry && group.superview == canvas,
            "leaving Live must restore the latest native YES policy and original parent");
        profile.view = [UIView new]; live.view = host;
        [host layoutSubviews];
        field.secureTextEntry = NO;
        live.view = [UIView new]; profile.view = host;
        [host layoutSubviews];
        PCNativeRequire(!field.secureTextEntry && group.superview == canvas && password.secureTextEntry,
            "reusing the group after a last native NO must restore NO outside Live");
        field.secureTextEntry = NO;
        PCNativeRequire(!field.secureTextEntry, "native setters must pass through outside Live");
        field.secureTextEntry = YES;
        PCNativeRequire(field.secureTextEntry, "outside-Live policy must remain independent");
        PCNativeRequire(class_getMethodImplementation(UIView.class, @selector(layoutSubviews)) == baseLayout &&
            class_getMethodImplementation(UITextField.class, @selector(setSecureTextEntry:)) == secureSetter,
            "idempotent setup must not replace additional global methods");
        PCNativeRequire(clapper || PCNativePolicyCalls == 0, "an unrelated app must not call the optional policy bridge");
        printf("PASS: Live canvas/secure modes %s; identity, late policy, clicks, passwords and restoration\n", argv[1]);
    }
    return 0;
}
