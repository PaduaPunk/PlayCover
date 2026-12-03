// SPDX-License-Identifier: GPL-3.0-or-later
// Empty-encoding Swift fixtures exercise versioned raw-memory boundaries.
#import "ClapperCaptureDiagnostics.m"
#import "ClapperLiveCheckDiagnostics.m"
#import <CoreFoundation/CoreFoundation.h>
#import <stdlib.h>

static void PCRequire(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static void PCAddStorage(Class kind, const char *name, size_t size, uint8_t alignment, const char *encoding) {
    PCRequire(class_addIvar(kind, name, size, alignment, encoding), "fixture storage must be registered");
}
static void PCAddPadding(Class kind, const char *name, size_t size) {
    char encoding[64];
    snprintf(encoding, sizeof(encoding), "[%zuC]", size);
    PCAddStorage(kind, name, size, 0, encoding);
}
static Class PCModelClass(const char *name, BOOL shifted) {
    Class kind = objc_allocateClassPair(NSObject.class, name, 0);
    PCRequire(kind != Nil, "model fixture class must be unique");
    PCRequire(class_getInstanceSize(NSObject.class) == 8, "fixture requires the tested arm64 NSObject layout");
    PCAddPadding(kind, "padding", shifted ? 216 : 208);
    PCAddStorage(kind, "is_forbidden", 8, 3, "");
    objc_registerClassPair(kind);
    PCRequire(ivar_getOffset(class_getInstanceVariable(kind, "is_forbidden")) == (shifted ? 224 : 216),
        "fixture model offset must be explicit");
    return kind;
}
static Class PCOldControllerClass(BOOL rebased, BOOL drift, BOOL narrow, BOOL wrongBase) {
    Class base = rebased && !wrongBase ? UIViewController.class : NSObject.class;
    NSUInteger baseSize = class_getInstanceSize(base);
    NSUInteger shift = rebased ? (wrongBase ? 64 : baseSize) : 0;
    Class kind = objc_allocateClassPair(base, "Clapper.TRLiveRoomViewController", 0);
    PCRequire(kind != Nil, "old controller fixture class must be unique");
    PCAddPadding(kind, "padding0", 96 + shift - baseSize);
    PCAddStorage(kind, "inLiveRoom", 1, 0, "");
    PCAddPadding(kind, "padding1", 767 + (drift ? 8 : 0));
    PCAddStorage(kind, "joinErrorCode", narrow ? 1 : 8, narrow ? 0 : 3, "");
    if (narrow) PCAddPadding(kind, "fieldIntrusion", 7);
    PCAddStorage(kind, "showVideo", 1, 0, "");
    PCAddPadding(kind, "padding2", 31);
    PCAddStorage(kind, "livePauseState", 8, 3, "");
    PCAddPadding(kind, "padding3", 272);
    PCAddStorage(kind, "joiningRoom", 1, 0, "");
    PCAddStorage(kind, "joiningRoomErr", 1, 0, "");
    objc_registerClassPair(kind);
    ptrdiff_t delta = (ptrdiff_t)shift, laterDelta = delta + (drift ? 8 : 0);
    PCRequire(ivar_getOffset(class_getInstanceVariable(kind, "inLiveRoom")) == 96 + delta &&
        ivar_getOffset(class_getInstanceVariable(kind, "joinErrorCode")) == 864 + laterDelta &&
        ivar_getOffset(class_getInstanceVariable(kind, "showVideo")) == 872 + laterDelta &&
        ivar_getOffset(class_getInstanceVariable(kind, "livePauseState")) == 904 + laterDelta &&
        ivar_getOffset(class_getInstanceVariable(kind, "joiningRoom")) == 1184 + laterDelta &&
        ivar_getOffset(class_getInstanceVariable(kind, "joiningRoomErr")) == 1185 + laterDelta, "old controller fixture offsets must be explicit");
    return kind;
}
static Class PCContainerClass(BOOL rebased, BOOL drift, BOOL wrongBase) {
    Class base = rebased && !wrongBase ? UICollectionViewCell.class : NSObject.class;
    NSUInteger baseSize = class_getInstanceSize(base);
    NSUInteger shift = rebased ? (wrongBase ? 64 : baseSize) : 0;
    Class kind = objc_allocateClassPair(base, "Clapper.TRLiveCanvasVideoContainerView", 0);
    PCRequire(kind != Nil, "container fixture class must be unique");
    PCAddPadding(kind, "padding0", 32 + shift - baseSize);
    PCAddStorage(kind, "canvasBlurView", 8, 3, "");
    PCAddPadding(kind, "padding1", 56);
    for (NSString *name in @[@"zoomScrollView", @"containerView", @"waitView", @"videoView", @"pauseView", @"noVideoView"]) {
        if (drift && [name isEqualToString:@"videoView"]) PCAddPadding(kind, "shiftedVideoField", 8);
        PCAddStorage(kind, name.UTF8String, 8, 3, "");
    }
    objc_registerClassPair(kind);
    return kind;
}
static void PCWriteFixture(id object, const char *name, const void *value, size_t size) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    PCRequire(ivar != NULL && PCCaptureIvarFits(object, ivar, size), "fixture write must fit its declared class allocation");
    unsigned char *storage = (__bridge void *)object;
    memcpy(storage + ivar_getOffset(ivar), value, size);
}
static Class PCPolicyControllerClass(void) {
    Class base = UIViewController.class;
    Class kind = objc_allocateClassPair(base, "_TtC7Clapper24TRLiveRoomViewController", 0);
    PCRequire(kind != Nil, "policy controller fixture must be unique");
    PCAddPadding(kind, "padding0", 96);
    PCAddStorage(kind, "inLiveRoom", 1, 0, "");
    PCAddPadding(kind, "padding1", 767);
    PCAddStorage(kind, "joinErrorCode", 8, 3, "");
    PCAddStorage(kind, "showVideo", 1, 0, "");
    PCAddPadding(kind, "padding2", 31);
    PCAddStorage(kind, "livePauseState", 8, 3, "");
    PCAddPadding(kind, "padding3", 32);
    PCAddStorage(kind, "liveDetailModel", 8, 3, "");
    PCAddPadding(kind, "padding4", 232);
    PCAddStorage(kind, "joiningRoom", 1, 0, "");
    PCAddStorage(kind, "joiningRoomErr", 1, 0, "");
    objc_registerClassPair(kind);
    PCRequire(ivar_getOffset(class_getInstanceVariable(kind, "liveDetailModel")) == 944 + (ptrdiff_t)class_getInstanceSize(base),
        "policy fixture must use a uniform UIKit rebase");
    return kind;
}
static Class PCPolicyModelClass(const char *name, NSUInteger shift) {
    Class kind = objc_allocateClassPair(NSObject.class, name, 0);
    PCRequire(kind != Nil, "policy model fixture must be unique");
    PCAddPadding(kind, "padding0", 312 + shift);
    PCAddStorage(kind, "role", 1, 0, "");
    PCAddPadding(kind, "padding1", 23);
    PCAddStorage(kind, "private_info", 8, 3, "");
    PCAddPadding(kind, "padding2", 408);
    PCAddStorage(kind, "live_platform", 8, 3, "");
    PCAddPadding(kind, "padding3", 128);
    PCAddStorage(kind, "exclusive_info", 8, 3, "");
    PCAddStorage(kind, "screen_recording_state", 8, 3, "");
    PCAddStorage(kind, "nextField", 8, 3, "");
    objc_registerClassPair(kind);
    PCRequire(ivar_getOffset(class_getInstanceVariable(kind, "screen_recording_state")) == 904 + (ptrdiff_t)shift,
        "policy model fixture offsets must be explicit");
    return kind;
}
static void PCNativePolicyGuards(id oldFixture, BOOL enabled) {
    struct {
        struct mach_header_64 header;
        struct uuid_command uuid;
        struct build_version_command build;
    } image = {0};
    image.header.magic = MH_MAGIC_64; image.header.cputype = CPU_TYPE_ARM64;
    image.header.filetype = MH_EXECUTE; image.header.ncmds = 2;
    image.header.sizeofcmds = sizeof(image.uuid) + sizeof(image.build);
    image.uuid.cmd = LC_UUID; image.uuid.cmdsize = sizeof(image.uuid);
    const uint8_t uuid[16] = {0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    memcpy(image.uuid.uuid, uuid, sizeof(uuid));
    image.build.cmd = LC_BUILD_VERSION; image.build.cmdsize = sizeof(image.build);
    image.build.platform = PLATFORM_MACCATALYST;
    PCRequire(PCCapturePolicyKnownImage(&image.header) && !PCCapturePolicyKnownImage(NULL), "policy image guard must validate UUID and platform");
    PCRequire(PCCapturePolicyScope() == enabled, "native policy reads require exact API opt-in scope");
    id controller = [PCPolicyControllerClass() new];
    id model = [PCPolicyModelClass("Clapper.TRLiveDetailModel", 0) new];
    uintptr_t pointer = (uintptr_t)(__bridge void *)model;
    PCWriteFixture(controller, "liveDetailModel", &pointer, sizeof(pointer));
    int64_t state = 1, platform = 1;
    uint8_t role = 2;
    uintptr_t poisonPresence = 1;
    PCWriteFixture(model, "screen_recording_state", &state, sizeof(state));
    PCWriteFixture(model, "role", &role, sizeof(role));
    PCWriteFixture(model, "live_platform", &platform, sizeof(platform));
    PCWriteFixture(model, "private_info", &poisonPresence, sizeof(poisonPresence));
    PCWriteFixture(model, "exclusive_info", &poisonPresence, sizeof(poisonPresence));
    PCCapturePolicySummary result = PCCaptureReadNativePolicy(controller, &image.header);
    PCRequire(result.controllerReadable == enabled && result.modelReadable == enabled &&
        (enabled ? result.modelPresent && result.modelExact && result.controllerDelta == (ptrdiff_t)class_getInstanceSize(UIViewController.class) &&
            result.stateReadable && result.state == 1 && result.roleReadable && result.role == 2 && result.platformReadable && result.platform == 1 &&
            result.privatePresent && result.exclusivePresent : result.state == -1 && result.role == -1 && result.platform == -1),
        "native policy reader must preserve exact enums and pointer-presence only");
    for (int64_t value = 0; value <= 2; value++) {
        PCWriteFixture(model, "screen_recording_state", &value, sizeof(value));
        result = PCCaptureReadNativePolicy(controller, &image.header);
        PCRequire(!enabled || (result.stateReadable && result.state == value), "every policy enum must remain distinct");
    }
    for (int64_t value = 0; value <= 3; value++) {
        PCWriteFixture(model, "live_platform", &value, sizeof(value));
        result = PCCaptureReadNativePolicy(controller, &image.header);
        PCRequire(!enabled || (result.platformReadable && result.platform == value), "platform raw values must be bounded without inferring route semantics");
    }
    state = 3; platform = 4; role = 255;
    PCWriteFixture(model, "screen_recording_state", &state, sizeof(state));
    PCWriteFixture(model, "live_platform", &platform, sizeof(platform));
    PCWriteFixture(model, "role", &role, sizeof(role));
    result = PCCaptureReadNativePolicy(controller, &image.header);
    PCRequire(!result.stateReadable && !result.roleReadable && !result.platformReadable && result.state == -1 && result.role == -1 && result.platform == -1,
        "out-of-domain native bytes must be unknown without BOOL undefined behavior");
    image.uuid.uuid[0] ^= 1;
    PCRequire(!PCCaptureReadNativePolicy(controller, &image.header).controllerReadable, "wrong executable UUID must reject reads");
    image.uuid.uuid[0] ^= 1; image.build.platform = PLATFORM_MACOS;
    PCRequire(!PCCaptureReadNativePolicy(controller, &image.header).controllerReadable, "wrong executable platform must reject reads");
    image.build.platform = PLATFORM_MACCATALYST;
    PCRequire(!PCCaptureReadNativePolicy(oldFixture, &image.header).controllerReadable,
        "old six-anchor fixtures must remain valid for snapshots but reject the separate policy profile");
    id shifted = [PCPolicyModelClass("_TtC7Clapper17TRLiveDetailModel", 8) new];
    pointer = (uintptr_t)(__bridge void *)shifted;
    PCWriteFixture(controller, "liveDetailModel", &pointer, sizeof(pointer));
    result = PCCaptureReadNativePolicy(controller, &image.header);
    PCRequire(!result.modelReadable && result.state == -1 && result.role == -1, "model offsets must never accept a UIKit-style rebase");
    id other = [PCPolicyModelClass("OtherModule.TRLiveDetailModel", 0) new];
    pointer = (uintptr_t)(__bridge void *)other;
    PCWriteFixture(controller, "liveDetailModel", &pointer, sizeof(pointer));
    result = PCCaptureReadNativePolicy(controller, &image.header);
    PCRequire(!result.modelExact && !result.modelReadable, "a different model module must reject reads");
    pointer = 0; PCWriteFixture(controller, "liveDetailModel", &pointer, sizeof(pointer));
    result = PCCaptureReadNativePolicy(controller, &image.header);
    PCRequire(!result.modelPresent && !result.modelReadable, "nil model presence must remain separate from raw state zero");
}
static void PCScalarResult(id object, NSString *name, BOOL boolean, BOOL readable, long long expected) {
    NSString *result = PCCaptureScalarIvar(object, name, boolean);
    PCRequire([result containsString:[NSString stringWithFormat:@"%@.readable=%d", name, readable]],
        "scalar read must honor the layout boundary");
    PCRequire([result hasSuffix:[NSString stringWithFormat:@"%@.value=%lld", name, expected]],
        "rejected scalar must not expose the stored fixture value");
}
static void PCTreeBudgets(void) {
    UIView *root = [UIView new], *tail = root;
    for (NSUInteger index = 0; index < 80; index++) {
        UIView *child = [UIView new]; [tail addSubview:child]; tail = child;
    }
    PCCaptureSnapshot *deep = [PCCaptureSnapshot new];
    PCCaptureWalk(deep, root, @"deep", 0);
    PCRequire(deep.truncated && deep.scanned <= 65, "deep hierarchy must stop before traversing every descendant");
    UIView *wide = [UIView new];
    for (NSUInteger index = 0; index < 1600; index++) [wide addSubview:[UIView new]];
    PCCaptureSnapshot *large = [PCCaptureSnapshot new];
    PCCaptureWalk(large, wide, @"wide", 0);
    PCRequire(large.truncated && large.scanned == 1500, "wide hierarchy must stop at the global view budget");
}
static void PCErrorCodePassthrough(void) {
    NSError *positive = [NSError errorWithDomain:@"PlayCoverCaptureTests" code:6002 userInfo:nil];
    NSError *negative = [NSError errorWithDomain:@"PlayCoverCaptureTests" code:-42 userInfo:nil];
    NSError *cfError = CFBridgingRelease(CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainCocoa, 6003, NULL));
    PCRequire(positive.code == 6002 && negative.code == -42 && cfError.code == 6003 &&
        CFErrorGetCode((__bridge CFErrorRef)cfError) == 6003, "real NSError and CFError baseline codes must match");
    SEL code = @selector(code);
    Class cfKind = object_getClass(cfError);
    IMP baseBefore = class_getMethodImplementation(NSError.class, code);
    IMP cfBefore = class_getMethodImplementation(cfKind, code);
    BOOL enabled = PCLiveCheckDiagnosticScope();
    PCLiveCheckInstall();
    if (enabled) {
        PCRequire(PCLiveCheckHooks[0].installed && PCLiveCheckHooks[0].original != NULL,
            "enabled NSError wrapper must publish its original before installation");
        for (NSUInteger index = 0; index < 2; index++)
            PCRequire(!PCLiveCheckHooks[index].installed || PCLiveCheckHooks[index].original != NULL,
                "every installed error wrapper must retain a non-null original");
    } else {
        PCRequire(!PCLiveCheckHooks[0].installed && !PCLiveCheckHooks[1].installed &&
            class_getMethodImplementation(NSError.class, code) == baseBefore &&
            class_getMethodImplementation(cfKind, code) == cfBefore,
            "disabled, unrelated or changed-version app must preserve native error methods");
    }
    PCRequire(positive.code == 6002 && negative.code == -42 && cfError.code == 6003 &&
        CFErrorGetCode((__bridge CFErrorRef)cfError) == 6003, "installed wrappers must preserve signed NSError and CFError codes");
    IMP baseAfter = class_getMethodImplementation(NSError.class, code);
    IMP cfAfter = class_getMethodImplementation(cfKind, code);
    PCLiveCheckCodeIMP originals[2] = {PCLiveCheckHooks[0].original, PCLiveCheckHooks[1].original};
    PCLiveCheckInstall();
    PCRequire(class_getMethodImplementation(NSError.class, code) == baseAfter &&
        class_getMethodImplementation(cfKind, code) == cfAfter &&
        PCLiveCheckHooks[0].original == originals[0] && PCLiveCheckHooks[1].original == originals[1],
        "reinstallation must preserve method and original identities without recapturing a wrapper");
    PCRequire(positive.code == 6002 && negative.code == -42 && cfError.code == 6003,
        "reinstalled wrappers must still forward each real error code");
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCRequire(argc == 2, "expected fixture mode");
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        BOOL shifted = [mode isEqualToString:@"shifted"];
        BOOL rebased = [mode isEqualToString:@"rebase"] || [mode isEqualToString:@"drift"] || [mode isEqualToString:@"wrong-base"];
        BOOL drift = [mode isEqualToString:@"drift"];
        BOOL narrow = [mode isEqualToString:@"narrow"];
        BOOL wrongBase = [mode isEqualToString:@"wrong-base"];
        NSBundle *bundle = NSBundle.mainBundle;
        BOOL environmentMatches = [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
            [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
            [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]];
        BOOL modelMatches = environmentMatches && !shifted;
        id optIn = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureDiagnostics"];
        BOOL apiOnly = [mode hasPrefix:@"api-only"];
        BOOL expectedErrorHooks = [mode isEqualToString:@"hooks"] || [mode isEqualToString:@"api-only"];
        PCRequire(PCLiveCheckDiagnosticScope() == expectedErrorHooks,
            "error hook scope must preserve exact app/version/build for either opt-in flag");
        if (apiOnly) {
            id apiOptIn = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
            PCRequire(![optIn boolValue] && [apiOptIn boolValue], "API-only fixture must keep UI scan opt-in disabled");
        }
        if (optIn == nil || ![optIn boolValue]) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
            PCRequire(PCCaptureDiagnosticTimer == nil, "API-only, absent or disabled UI opt-in must not install the scan timer");
        }
        // Enabled fixtures exercise the installer directly without starting a
        // UIKit application session or running the unrelated scan timer.
        PCErrorCodePassthrough();

        Class modelKind = PCModelClass("Clapper.TRVideoLiveModel", shifted);
        id model = [modelKind new];
        Ivar modelIvar = class_getInstanceVariable(modelKind, "is_forbidden");
        PCRequire(strcmp(ivar_getTypeEncoding(modelIvar), "") == 0, "fixture must exercise the empty-encoding branch");
        long long value = 6002;
        PCWriteFixture(model, "is_forbidden", &value, sizeof(value));
        PCRequire(PCCaptureVerifiedLayout(model, modelIvar, @"TRVideoLiveModel", 216, 8) == modelMatches,
            "model fallback must require exact app, version, build and byte offset");
        PCScalarResult(model, @"is_forbidden", NO, modelMatches, modelMatches ? value : 0);
        PCRequire(!PCCaptureVerifiedLayout(model, modelIvar, @"TRVideoLiveModel", 208, 8),
            "a stale expected offset must be rejected");
        PCRequire(!PCCaptureVerifiedLayout(model, modelIvar, @"TRVideoLiveModel", ivar_getOffset(modelIvar), 16),
            "a read crossing the instance allocation must be rejected");

        Class otherKind = PCModelClass("OtroModulo.TRVideoLiveModel", NO);
        id other = [otherKind new]; PCWriteFixture(other, "is_forbidden", &value, sizeof(value));
        PCScalarResult(other, @"is_forbidden", NO, NO, 0);
        Class childKind = objc_allocateClassPair(modelKind, "Clapper.TRVideoLiveModelSubclass", 0);
        PCRequire(childKind != Nil, "subclass fixture must be unique"); objc_registerClassPair(childKind);
        id subclass = [childKind new]; PCWriteFixture(subclass, "is_forbidden", &value, sizeof(value));
        PCScalarResult(subclass, @"is_forbidden", NO, NO, 0);

        BOOL oldMatches = environmentMatches && !drift && !narrow && !wrongBase;
        Class oldKind = PCOldControllerClass(rebased, drift, narrow, wrongBase); id old = [oldKind new];
        PCWriteFixture(old, "joinErrorCode", &value, sizeof(value));
        PCScalarResult(old, @"joinErrorCode", NO, oldMatches, oldMatches ? value : 0);
        uint8_t byte = 0xFF; PCWriteFixture(old, "showVideo", &byte, sizeof(byte));
        PCScalarResult(old, @"showVideo", YES, oldMatches, oldMatches ? 1 : 0);
        byte = 0; PCWriteFixture(old, "showVideo", &byte, sizeof(byte));
        PCScalarResult(old, @"showVideo", YES, oldMatches, 0);
        PCScalarResult(old, @"missingField", NO, NO, 0);
        PCNativePolicyGuards(old, [mode isEqualToString:@"api-only"]);
        PCRequire(!PCCaptureIvarFits(model, modelIvar, NSUIntegerMax), "size overflow must never make an out-of-bounds read fit");
        Class containerKind = PCContainerClass(rebased, drift, wrongBase);
        id container = rebased && !wrongBase ? [[containerKind alloc] initWithFrame:CGRectZero] : [containerKind new];
        Ivar videoIvar = class_getInstanceVariable(containerKind, "videoView");
        PCRequire(PCCaptureVerifiedLayout(container, videoIvar, @"TRLiveCanvasVideoContainerView", 120, 8) ==
            (environmentMatches && !drift && !wrongBase), "container reader must accept only a coherent UIKit rebase");

        // An authoritative integer type encoding uses its declared size and
        // instance boundary, independently of the version-specific fallback.
        Class typedKind = objc_allocateClassPair(NSObject.class, "PCDeclaredIntegerFixture", 0);
        PCRequire(typedKind != Nil, "typed fixture must be unique");
        PCAddStorage(typedKind, "is_forbidden", 8, 3, @encode(long long)); objc_registerClassPair(typedKind);
        id typed = [typedKind new]; PCWriteFixture(typed, "is_forbidden", &value, sizeof(value));
        PCScalarResult(typed, @"is_forbidden", NO, YES, value);
        if ([mode isEqualToString:@"known"]) PCTreeBudgets();
        printf("PASS: capture diagnostic raw memory guards (%s), module/subclass/offset/allocation rejection, byte normalization and opt-in isolation\n", argv[1]);
    }
    return 0;
}
