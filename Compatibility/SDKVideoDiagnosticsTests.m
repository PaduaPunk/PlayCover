// SPDX-License-Identifier: GPL-3.0-or-later
// SDK-shaped fixtures only. No SDK, window, decoder, GPU, or pixel buffer is
// created; opaque arguments must reach each native fixture untouched.
#define PC_SDK_VIDEO_DIAGNOSTICS_TEST 1
#import "ClapperSDKVideoDiagnostics.m"
#import <stdio.h>
#import <stdlib.h>

static void PCSDKTestRequire(BOOL condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    abort();
}

@interface PCSDKTestOpaque : NSObject @end
@implementation PCSDKTestOpaque
- (NSString *)description { PCSDKTestRequire(NO, "opaque description was inspected"); return nil; }
- (NSString *)debugDescription { PCSDKTestRequire(NO, "opaque debug description was inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)kind { (void)kind; PCSDKTestRequire(NO, "opaque class was inspected"); return NO; }
@end

typedef struct {
    __unsafe_unretained id receiver;
    SEL selector;
    __unsafe_unretained id user;
    __unsafe_unretained id view;
    NSInteger number;
    BOOL flag;
    NSUInteger calls;
} PCSDKTestCall;
static PCSDKTestCall PCSDKTestCalls[PCSDKVideoEventCount];
static CVPixelBufferRef PCSDKTestBuffer;
static NSUInteger PCSDKTestRotation;
static BOOL PCSDKTestDrawResult;
static NSUInteger PCSDKTestStatus, PCSDKTestReason;
static id PCSDKTestExperimentalResult;
static int32_t PCSDKTestAPIResult;
static NSInteger PCSDKTestFormat, PCSDKTestType;
static BOOL PCSDKTestOrdered, PCSDKTestCommandResult;
static NSUInteger PCSDKTestSnapshotSource, PCSDKTestSnapshotCallbackCalls;

static void PCSDKTestRecord(PCSDKVideoEvent event, id receiver, SEL selector, id user, id view, NSInteger number, BOOL flag) {
    PCSDKTestCall *call = &PCSDKTestCalls[event];
    call->receiver = receiver; call->selector = selector; call->user = user; call->view = view;
    call->number = number; call->flag = flag; call->calls++;
}

@interface IRTCCloud : PCSDKTestOpaque
- (void)startRemoteView:(id)user streamType:(NSInteger)stream view:(UIView *)view;
- (void)updateRemoteView:(UIView *)view streamType:(NSInteger)stream forUser:(id)user;
- (void)stopRemoteView:(id)user streamType:(NSInteger)stream;
- (void)stopRemoteView:(id)user;
- (void)stopAllRemoteView;
- (void)muteRemoteVideoStream:(id)user mute:(BOOL)mute;
- (void)muteAllRemoteVideoStreams:(BOOL)mute;
- (void)exitRoom;
- (void)enterRoom:(id)params appScene:(NSInteger)scene;
- (id)callExperimentalAPI:(id)argument;
- (int32_t)enablePayloadPrivateEncryption:(BOOL)enabled params:(id)params;
- (int32_t)setLocalVideoRenderDelegate:(id)delegate pixelFormat:(NSInteger)format bufferType:(NSInteger)type;
- (int32_t)setRemoteVideoRenderDelegate:(id)user delegate:(id)delegate pixelFormat:(NSInteger)format bufferType:(NSInteger)type;
- (BOOL)sendCustomCmdMsg:(NSInteger)command data:(id)data reliable:(BOOL)reliable ordered:(BOOL)ordered;
- (void)snapshotVideo:(id)user type:(NSInteger)type sourceType:(NSUInteger)source completionBlock:(void (^)(id))completion;
@end
@implementation IRTCCloud
- (void)startRemoteView:(id)user streamType:(NSInteger)stream view:(UIView *)view {
    PCSDKTestRecord(PCSDKVideoStart, self, _cmd, user, view, stream, NO);
}
- (void)updateRemoteView:(UIView *)view streamType:(NSInteger)stream forUser:(id)user {
    PCSDKTestRecord(PCSDKVideoUpdate, self, _cmd, user, view, stream, NO);
}
- (void)stopRemoteView:(id)user streamType:(NSInteger)stream {
    PCSDKTestRecord(PCSDKVideoStopStream, self, _cmd, user, nil, stream, NO);
}
- (void)stopRemoteView:(id)user { PCSDKTestRecord(PCSDKVideoStopUser, self, _cmd, user, nil, 0, NO); }
- (void)stopAllRemoteView { PCSDKTestRecord(PCSDKVideoStopAll, self, _cmd, nil, nil, 0, NO); }
- (void)muteRemoteVideoStream:(id)user mute:(BOOL)mute {
    PCSDKTestRecord(PCSDKVideoMuteUser, self, _cmd, user, nil, 0, mute);
}
- (void)muteAllRemoteVideoStreams:(BOOL)mute { PCSDKTestRecord(PCSDKVideoMuteAll, self, _cmd, nil, nil, 0, mute); }
- (void)exitRoom { PCSDKTestRecord(PCSDKVideoExit, self, _cmd, nil, nil, 0, NO); }
- (void)enterRoom:(id)params appScene:(NSInteger)scene { PCSDKTestRecord(PCSDKVideoEnter, self, _cmd, params, nil, scene, NO); }
- (id)callExperimentalAPI:(id)argument {
    PCSDKTestRecord(PCSDKVideoExperimental, self, _cmd, argument, nil, 0, NO);
    return PCSDKTestExperimentalResult;
}
- (int32_t)enablePayloadPrivateEncryption:(BOOL)enabled params:(id)params {
    PCSDKTestRecord(PCSDKVideoPrivateEncryption, self, _cmd, params, nil, 0, enabled);
    return PCSDKTestAPIResult;
}
- (int32_t)setLocalVideoRenderDelegate:(id)delegate pixelFormat:(NSInteger)format bufferType:(NSInteger)type {
    PCSDKTestRecord(PCSDKVideoLocalRender, self, _cmd, delegate, nil, format, NO);
    PCSDKTestFormat = format; PCSDKTestType = type;
    return PCSDKTestAPIResult;
}
- (int32_t)setRemoteVideoRenderDelegate:(id)user delegate:(id)delegate pixelFormat:(NSInteger)format bufferType:(NSInteger)type {
    PCSDKTestRecord(PCSDKVideoRemoteRender, self, _cmd, user, delegate, format, NO);
    PCSDKTestFormat = format; PCSDKTestType = type;
    return PCSDKTestAPIResult;
}
- (BOOL)sendCustomCmdMsg:(NSInteger)command data:(id)data reliable:(BOOL)reliable ordered:(BOOL)ordered {
    PCSDKTestRecord(PCSDKVideoCustomCommand, self, _cmd, data, nil, command, reliable);
    PCSDKTestOrdered = ordered;
    return PCSDKTestCommandResult;
}
- (void)snapshotVideo:(id)user type:(NSInteger)type sourceType:(NSUInteger)source completionBlock:(void (^)(id))completion {
    PCSDKTestRecord(PCSDKVideoSnapshot, self, _cmd, user, completion, type, NO);
    PCSDKTestSnapshotSource = source;
}
@end

@interface IRTCParams : PCSDKTestOpaque
@property(nonatomic) uint32_t sdkAppId, roomId;
@property(nonatomic, copy) NSString *strRoomId, *userId;
- (id)userSig;
@end
@implementation IRTCParams
- (id)userSig { PCSDKTestRequire(NO, "credential getter was queried"); return nil; }
@end

@interface PCSDKTestParamsSubclass : IRTCParams @end
@implementation PCSDKTestParamsSubclass
- (uint32_t)sdkAppId { PCSDKTestRequire(NO, "unknown parameter subclass was queried"); return 0; }
@end

@interface IXCDisplayLayerView : PCSDKTestOpaque
- (BOOL)drawFrame:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation;
@end
@implementation IXCDisplayLayerView
- (BOOL)drawFrame:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation {
    PCSDKTestRecord(PCSDKVideoDraw, self, _cmd, nil, nil, 0, NO);
    PCSDKTestBuffer = buffer; PCSDKTestRotation = rotation;
    return PCSDKTestDrawResult;
}
@end

__attribute__((objc_runtime_name("Clapper.TRTCRtcManager")))
@interface PCSDKTestManager : PCSDKTestOpaque
- (void)onExitRoom:(NSInteger)reason;
- (void)onConnectionLost;
- (void)onTryToReconnect;
- (void)onConnectionRecovery;
- (void)onUserVideoAvailable:(id)user available:(BOOL)available;
- (void)onUserSubStreamAvailable:(id)user available:(BOOL)available;
- (void)onError:(int32_t)code errMsg:(id)message extInfo:(id)info;
- (void)onWarning:(int32_t)code warningMsg:(id)message extInfo:(id)info;
- (void)onRemoteVideoStatusUpdated:(id)user streamType:(NSInteger)stream streamStatus:(NSUInteger)status reason:(NSUInteger)reason extrainfo:(id)info;
@end
@implementation PCSDKTestManager
- (void)onExitRoom:(NSInteger)reason { PCSDKTestRecord(PCSDKVideoManagerExit, self, _cmd, nil, nil, reason, NO); }
- (void)onConnectionLost { PCSDKTestRecord(PCSDKVideoConnectionLost, self, _cmd, nil, nil, 0, NO); }
- (void)onTryToReconnect { PCSDKTestRecord(PCSDKVideoTryReconnect, self, _cmd, nil, nil, 0, NO); }
- (void)onConnectionRecovery { PCSDKTestRecord(PCSDKVideoConnectionRecovery, self, _cmd, nil, nil, 0, NO); }
- (void)onUserVideoAvailable:(id)user available:(BOOL)available {
    PCSDKTestRecord(PCSDKVideoUserAvailable, self, _cmd, user, nil, 0, available);
}
- (void)onUserSubStreamAvailable:(id)user available:(BOOL)available {
    PCSDKTestRecord(PCSDKVideoSubStreamAvailable, self, _cmd, user, nil, 0, available);
}
- (void)onError:(int32_t)code errMsg:(id)message extInfo:(id)info {
    PCSDKTestRecord(PCSDKVideoManagerError, self, _cmd, message, info, code, NO);
}
- (void)onWarning:(int32_t)code warningMsg:(id)message extInfo:(id)info {
    PCSDKTestRecord(PCSDKVideoManagerWarning, self, _cmd, message, info, code, NO);
}
- (void)onRemoteVideoStatusUpdated:(id)user streamType:(NSInteger)stream streamStatus:(NSUInteger)status reason:(NSUInteger)reason extrainfo:(id)info {
    PCSDKTestRecord(PCSDKVideoRemoteStatus, self, _cmd, user, info, stream, NO);
    PCSDKTestStatus = status; PCSDKTestReason = reason;
}
@end

@interface PCSDKTestWrongABI : NSObject
- (void)onExitRoom:(int)reason;
- (uint64_t)sdkAppId;
@end
@implementation PCSDKTestWrongABI
- (void)onExitRoom:(int)reason { (void)reason; }
- (uint64_t)sdkAppId { PCSDKTestRequire(NO, "mismatched getter ABI was invoked"); return 0; }
@end

static Class PCSDKTestTarget(PCSDKVideoEvent event) {
    if (event < PCSDKVideoDraw || event == PCSDKVideoEnter || event >= PCSDKVideoExperimental) return IRTCCloud.class;
    return event == PCSDKVideoDraw ? IXCDisplayLayerView.class : PCSDKTestManager.class;
}
static void PCSDKTestArguments(PCSDKVideoEvent event, id receiver, id user, id view, NSInteger number, BOOL flag, NSUInteger calls) {
    PCSDKTestCall *call = &PCSDKTestCalls[event];
    PCSDKTestRequire(call->receiver == receiver && call->user == user && call->view == view &&
        call->number == number && call->flag == flag && call->calls == calls &&
        sel_isEqual(call->selector, sel_registerName(PCSDKVideoHooks[event].selectorName)), "native arguments or call count changed");
}

static void (*PCSDKTestOuterOriginal)(id, SEL, id, NSInteger, UIView *);
static NSUInteger PCSDKTestOuterCalls;
static void PCSDKTestOuterStart(id cloud, SEL selector, id user, NSInteger stream, UIView *view) {
    PCSDKTestOuterCalls++;
    PCSDKTestOuterOriginal(cloud, selector, user, stream, view);
}

static void PCSDKTestEntryComparisons(void) {
    IRTCCloud *firstCloud = [IRTCCloud new], *secondCloud = [IRTCCloud new];
    IRTCParams *params = [IRTCParams new];
    params.sdkAppId = 77; params.roomId = 12; params.userId = @"synthetic-one";
    PCSDKVideoEntrySummary first = PCSDKVideoObserveEntry(firstCloud, params, 100);
    PCSDKTestRequire(first.parsed && first.cloudOrdinal != 0 && !first.duplicateTupleRecent, "first tuple was not parsed independently");
    PCSDKVideoEntrySummary same = PCSDKVideoObserveEntry(firstCloud, params, 101);
    PCSDKTestRequire(same.parsed && same.cloudOrdinal == first.cloudOrdinal && same.duplicateTupleRecent && same.roomEquals && same.userEquals &&
        same.sameCloudDuplicate && !same.otherCloudDuplicate, "same-cloud duplicate not classified");
    PCSDKVideoEntrySummary other = PCSDKVideoObserveEntry(secondCloud, params, 102);
    PCSDKTestRequire(other.cloudOrdinal != first.cloudOrdinal && other.duplicateTupleRecent && other.otherCloudDuplicate && !other.sameCloudDuplicate,
        "other-cloud duplicate not classified");
    params.userId = @"synthetic-two";
    PCSDKVideoEntrySummary userChanged = PCSDKVideoObserveEntry(secondCloud, params, 102.5);
    PCSDKTestRequire(userChanged.parsed && userChanged.roomEquals && !userChanged.userEquals && !userChanged.duplicateTupleRecent,
        "different participant conflated with matching room");
    params.roomId = 13; params.userId = @"synthetic-one";
    PCSDKVideoEntrySummary roomChanged = PCSDKVideoObserveEntry(secondCloud, params, 103);
    PCSDKTestRequire(roomChanged.parsed && !roomChanged.roomEquals && roomChanged.userEquals && !roomChanged.duplicateTupleRecent,
        "different room conflated with matching participant");
    params.sdkAppId = 78;
    PCSDKVideoEntrySummary sdkChanged = PCSDKVideoObserveEntry(secondCloud, params, 103.5);
    PCSDKTestRequire(sdkChanged.parsed && !sdkChanged.roomEquals && !sdkChanged.userEquals && !sdkChanged.duplicateTupleRecent,
        "different SDK application conflated with prior tuple");
    params.roomId = 0; params.strRoomId = @"synthetic-room";
    PCSDKVideoEntrySummary stringFirst = PCSDKVideoObserveEntry(firstCloud, params, 104);
    params.strRoomId = [NSMutableString stringWithString:@"synthetic-room"];
    PCSDKVideoEntrySummary stringSame = PCSDKVideoObserveEntry(secondCloud, params, 104.5);
    PCSDKTestRequire(stringFirst.parsed && stringSame.parsed && stringSame.otherCloudDuplicate, "string room value equality was lost");
    PCSDKVideoEntrySummary subclass = PCSDKVideoObserveEntry(firstCloud, [PCSDKTestParamsSubclass new], 104.6);
    PCSDKTestRequire(!subclass.parsed, "unknown parameter subclass accepted");
    PCSDKVideoHook getterExpected = {.returnType = "I", .argumentCount = 0};
    PCSDKTestRequire(!PCSDKVideoSignature(class_getInstanceMethod(PCSDKTestWrongABI.class, @selector(sdkAppId)), &getterExpected),
        "incorrect getter ABI accepted");
    PCSDKVideoExpireRooms(110);
    PCSDKTestRequire(PCSDKVideoRoomObservations.count == 0, "five-second expiry retained identifiers while idle");
    for (NSUInteger index = 0; index < 100; index++) (void)PCSDKVideoObserveEntry(firstCloud, params, 200 + index / 100.0);
    PCSDKTestRequire(PCSDKVideoRoomObservations.count == 64, "room observation history is not capped");
    PCSDKVideoExpireRooms(210);
    @autoreleasepool {
        IRTCCloud *temporaryCloud = [IRTCCloud new];
        (void)PCSDKVideoObserveEntry(temporaryCloud, params, 220);
    }
    PCSDKVideoExpireRooms(220.1);
    PCSDKTestRequire(PCSDKVideoRoomObservations.count == 0, "observations retained their cloud");
}

static void PCSDKTestExperimentalCallsites(void) {
    struct {
        struct mach_header_64 header;
        struct uuid_command uuid;
        struct build_version_command version;
    } image = {0};
    image.header.magic = MH_MAGIC_64; image.header.filetype = MH_EXECUTE;
    image.header.cputype = CPU_TYPE_ARM64; image.header.ncmds = 2;
    image.header.sizeofcmds = sizeof(image.uuid)+sizeof(image.version);
    image.uuid.cmd = LC_UUID; image.uuid.cmdsize = sizeof(image.uuid);
    const uint8_t uuid[] = {0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    memcpy(image.uuid.uuid, uuid, sizeof(uuid));
    image.version.cmd = LC_BUILD_VERSION; image.version.cmdsize = sizeof(image.version);
    image.version.platform = PLATFORM_MACCATALYST;
    PCSDKTestRequire(PCSDKVideoKnownImage(&image.header), "known callsite image rejected");
    image.uuid.uuid[0] ^= 1;
    PCSDKTestRequire(!PCSDKVideoKnownImage(&image.header), "wrong callsite UUID accepted");
    image.uuid.uuid[0] ^= 1;
    image.version.platform = PLATFORM_MACOS;
    PCSDKTestRequire(!PCSDKVideoKnownImage(&image.header), "wrong callsite platform accepted");
    image.version.platform = PLATFORM_MACCATALYST;
    const struct mach_header_64 *saved = PCSDKVideoVerifiedImage;
    PCSDKVideoVerifiedImage = &image.header;
    for (NSUInteger index = 1; index < 9; index++) {
        uintptr_t caller = (uintptr_t)&image.header+PCSDKVideoExperimentalCallers[index];
        PCSDKTestRequire(PCSDKVideoExperimentalKind(&image.header, "/synthetic/Clapper.app/Clapper", caller) == index,
            "verified callsite classification changed");
        PCSDKTestRequire(PCSDKVideoExperimentalKind(&image.header, "ClapperSDK", caller) == 0 &&
            PCSDKVideoExperimentalKind((const void *)((uintptr_t)&image.header+8), "Clapper", caller) == 0 &&
            PCSDKVideoExperimentalKind(&image.header, "Clapper", caller+4) == 0, "unverified callsite classified");
    }
    PCSDKVideoVerifiedImage = NULL;
    PCSDKTestRequire(PCSDKVideoExperimentalKind(&image.header, "Clapper", (uintptr_t)&image.header+0x85758c) == 0,
        "unverified image classified");
    PCSDKVideoVerifiedImage = saved;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCSDKTestRequire(argc == 2, "expected enabled/disabled/unrelated mode");
        BOOL enabled = strcmp(argv[1], "enabled") == 0 || strcmp(argv[1], "api-only") == 0;
        PCSDKTestRequire(PCSDKVideoScope() == enabled, "bundle/opt-in scope differs from fixture mode");
        PCSDKTestRequire(PCSDKVideoTimer == nil && PCSDKVideoObservers == nil, "test import must not schedule production lifecycle work");
        IMP before[PCSDKVideoEventCount] = {0};
        for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
            SEL selector = sel_registerName(PCSDKVideoHooks[index].selectorName);
            before[index] = class_getMethodImplementation(PCSDKTestTarget(index), selector);
        }
        PCSDKTestRequire(!PCSDKVideoSignature(NULL, &PCSDKVideoHooks[PCSDKVideoManagerExit]), "missing method must fail signature validation");
        PCSDKTestRequire(!PCSDKVideoSignature(class_getInstanceMethod(PCSDKTestWrongABI.class, @selector(onExitRoom:)),
            &PCSDKVideoHooks[PCSDKVideoManagerExit]), "narrow integer callback must fail ABI validation");
        PCSDKVideoInstall();
        IMP installed[PCSDKVideoEventCount] = {0};
        for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
            SEL selector = sel_registerName(PCSDKVideoHooks[index].selectorName);
            installed[index] = class_getMethodImplementation(PCSDKTestTarget(index), selector);
            PCSDKTestRequire(PCSDKVideoHooks[index].installed == enabled, "unexpected hook installation");
            PCSDKTestRequire(installed[index] == (enabled ? PCSDKVideoHooks[index].replacement : before[index]), "wrong implementation installed");
            if (enabled) PCSDKTestRequire(PCSDKVideoHooks[index].original == before[index], "saved original must precede every mutation");
        }
        PCSDKVideoInstall();
        for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++)
            PCSDKTestRequire(class_getMethodImplementation(PCSDKTestTarget(index), sel_registerName(PCSDKVideoHooks[index].selectorName)) == installed[index],
                "reinstallation changed a method");

        IRTCCloud *cloud = [IRTCCloud new];
        IXCDisplayLayerView *renderer = [IXCDisplayLayerView new];
        PCSDKTestManager *manager = [PCSDKTestManager new];
        id user = [PCSDKTestOpaque new];
        id otherUser = [PCSDKTestOpaque new];
        UIView *opaqueView = (UIView *)[PCSDKTestOpaque new];
        NSInteger wideStream = (NSInteger)UINT32_MAX + 19;
        PCSDKTestExperimentalCallsites();

        [cloud startRemoteView:user streamType:wideStream view:opaqueView];
        PCSDKTestArguments(PCSDKVideoStart, cloud, user, opaqueView, wideStream, NO, 1);
        [cloud updateRemoteView:nil streamType:-7 forUser:otherUser];
        PCSDKTestArguments(PCSDKVideoUpdate, cloud, otherUser, nil, -7, NO, 1);
        [cloud stopRemoteView:user streamType:wideStream];
        PCSDKTestArguments(PCSDKVideoStopStream, cloud, user, nil, wideStream, NO, 1);
        [cloud stopRemoteView:otherUser];
        PCSDKTestArguments(PCSDKVideoStopUser, cloud, otherUser, nil, 0, NO, 1);
        [cloud stopAllRemoteView]; PCSDKTestArguments(PCSDKVideoStopAll, cloud, nil, nil, 0, NO, 1);
        [cloud muteRemoteVideoStream:user mute:YES]; PCSDKTestArguments(PCSDKVideoMuteUser, cloud, user, nil, 0, YES, 1);
        [cloud muteAllRemoteVideoStreams:NO]; PCSDKTestArguments(PCSDKVideoMuteAll, cloud, nil, nil, 0, NO, 1);
        [cloud exitRoom]; PCSDKTestArguments(PCSDKVideoExit, cloud, nil, nil, 0, NO, 1);
        [cloud enterRoom:user appScene:-wideStream]; PCSDKTestArguments(PCSDKVideoEnter, cloud, user, nil, -wideStream, NO, 1);
        id response = [PCSDKTestOpaque new];
        PCSDKTestExperimentalResult = response;
        PCSDKTestRequire([cloud callExperimentalAPI:user] == response, "opaque native response identity changed");
        PCSDKTestArguments(PCSDKVideoExperimental, cloud, user, nil, 0, NO, 1);
        PCSDKTestExperimentalResult = nil;
        PCSDKTestRequire([cloud callExperimentalAPI:nil] == nil, "nil native response changed");
        PCSDKTestArguments(PCSDKVideoExperimental, cloud, nil, nil, 0, NO, 2);
        PCSDKTestAPIResult = INT32_MIN;
        PCSDKTestRequire([cloud enablePayloadPrivateEncryption:YES params:otherUser] == INT32_MIN, "signed encryption result changed");
        PCSDKTestArguments(PCSDKVideoPrivateEncryption, cloud, otherUser, nil, 0, YES, 1);
        PCSDKTestAPIResult = INT32_MAX;
        PCSDKTestRequire([cloud enablePayloadPrivateEncryption:NO params:nil] == INT32_MAX, "disabled encryption result changed");
        PCSDKTestArguments(PCSDKVideoPrivateEncryption, cloud, nil, nil, 0, NO, 2);
        PCSDKTestRequire([cloud setLocalVideoRenderDelegate:user pixelFormat:wideStream bufferType:-wideStream] == INT32_MAX &&
            PCSDKTestFormat == wideStream && PCSDKTestType == -wideStream, "local render ABI changed");
        PCSDKTestArguments(PCSDKVideoLocalRender, cloud, user, nil, wideStream, NO, 1);
        PCSDKTestAPIResult = INT32_MIN;
        PCSDKTestRequire([cloud setRemoteVideoRenderDelegate:user delegate:otherUser pixelFormat:-wideStream bufferType:wideStream] == INT32_MIN &&
            PCSDKTestFormat == -wideStream && PCSDKTestType == wideStream, "remote render ABI changed");
        PCSDKTestArguments(PCSDKVideoRemoteRender, cloud, user, otherUser, -wideStream, NO, 1);
        PCSDKTestRequire([cloud setLocalVideoRenderDelegate:nil pixelFormat:0 bufferType:0] == INT32_MIN, "nil local delegate changed");
        PCSDKTestRequire([cloud setRemoteVideoRenderDelegate:nil delegate:nil pixelFormat:0 bufferType:0] == INT32_MIN, "nil remote delegate changed");
        PCSDKTestCommandResult = YES;
        PCSDKTestRequire([cloud sendCustomCmdMsg:wideStream data:user reliable:NO ordered:YES] && PCSDKTestOrdered, "accepted command changed");
        PCSDKTestArguments(PCSDKVideoCustomCommand, cloud, user, nil, wideStream, NO, 1);
        PCSDKTestCommandResult = NO;
        PCSDKTestRequire(![cloud sendCustomCmdMsg:-wideStream data:nil reliable:YES ordered:NO] && !PCSDKTestOrdered, "rejected command changed");
        PCSDKTestArguments(PCSDKVideoCustomCommand, cloud, nil, nil, -wideStream, YES, 2);
        void (^completion)(id) = ^(__unused id ignored) { PCSDKTestSnapshotCallbackCalls++; };
        [cloud snapshotVideo:user type:-wideStream sourceType:NSUIntegerMax completionBlock:completion];
        PCSDKTestArguments(PCSDKVideoSnapshot, cloud, user, completion, -wideStream, NO, 1);
        PCSDKTestRequire(PCSDKTestSnapshotSource == NSUIntegerMax && PCSDKTestSnapshotCallbackCalls == 0,
            "snapshot source or opaque completion changed");
        [cloud snapshotVideo:nil type:1 sourceType:1 completionBlock:nil];
        PCSDKTestArguments(PCSDKVideoSnapshot, cloud, nil, nil, 1, NO, 2);
        PCSDKTestRequire(PCSDKTestSnapshotSource == 1 && PCSDKTestSnapshotCallbackCalls == 0, "nil snapshot completion changed");
        [manager onExitRoom:-12345678901LL]; PCSDKTestArguments(PCSDKVideoManagerExit, manager, nil, nil, -12345678901LL, NO, 1);
        [manager onConnectionLost]; PCSDKTestArguments(PCSDKVideoConnectionLost, manager, nil, nil, 0, NO, 1);
        [manager onTryToReconnect]; PCSDKTestArguments(PCSDKVideoTryReconnect, manager, nil, nil, 0, NO, 1);
        [manager onConnectionRecovery]; PCSDKTestArguments(PCSDKVideoConnectionRecovery, manager, nil, nil, 0, NO, 1);
        [manager onUserVideoAvailable:user available:NO]; PCSDKTestArguments(PCSDKVideoUserAvailable, manager, user, nil, 0, NO, 1);
        [manager onUserSubStreamAvailable:otherUser available:YES]; PCSDKTestArguments(PCSDKVideoSubStreamAvailable, manager, otherUser, nil, 0, YES, 1);
        [manager onError:INT32_MIN errMsg:user extInfo:otherUser];
        PCSDKTestArguments(PCSDKVideoManagerError, manager, user, otherUser, INT32_MIN, NO, 1);
        [manager onWarning:INT32_MAX warningMsg:otherUser extInfo:user];
        PCSDKTestArguments(PCSDKVideoManagerWarning, manager, otherUser, user, INT32_MAX, NO, 1);
        [manager onRemoteVideoStatusUpdated:user streamType:-wideStream streamStatus:NSUIntegerMax reason:(NSUInteger)wideStream extrainfo:otherUser];
        PCSDKTestArguments(PCSDKVideoRemoteStatus, manager, user, otherUser, -wideStream, NO, 1);
        PCSDKTestRequire(PCSDKTestStatus == NSUIntegerMax && PCSDKTestReason == (NSUInteger)wideStream,
            "wide stream status or reason changed");

        [cloud muteRemoteVideoStream:otherUser mute:NO]; PCSDKTestArguments(PCSDKVideoMuteUser, cloud, otherUser, nil, 0, NO, 2);
        [cloud muteAllRemoteVideoStreams:YES]; PCSDKTestArguments(PCSDKVideoMuteAll, cloud, nil, nil, 0, YES, 2);
        [manager onUserVideoAvailable:otherUser available:YES]; PCSDKTestArguments(PCSDKVideoUserAvailable, manager, otherUser, nil, 0, YES, 2);
        [manager onUserSubStreamAvailable:user available:NO]; PCSDKTestArguments(PCSDKVideoSubStreamAvailable, manager, user, nil, 0, NO, 2);

        // These deliberately invalid buffer addresses may only be forwarded.
        CVPixelBufferRef firstBuffer = (CVPixelBufferRef)(uintptr_t)0x11111110;
        CVPixelBufferRef secondBuffer = (CVPixelBufferRef)(uintptr_t)0x22222220;
        PCSDKTestDrawResult = YES;
        PCSDKTestRequire([renderer drawFrame:firstBuffer rotation:NSUIntegerMax], "native YES return changed");
        PCSDKTestRequire(PCSDKTestBuffer == firstBuffer && PCSDKTestRotation == NSUIntegerMax, "first opaque buffer or rotation changed");
        PCSDKTestDrawResult = NO;
        PCSDKTestRequire(![renderer drawFrame:secondBuffer rotation:(NSUInteger)wideStream], "native NO return changed");
        PCSDKTestRequire(PCSDKTestBuffer == secondBuffer && PCSDKTestRotation == (NSUInteger)wideStream, "second opaque buffer or rotation changed");
        PCSDKTestArguments(PCSDKVideoDraw, renderer, nil, nil, 0, NO, 2);
        PCSDKTestRequire(atomic_load(&PCSDKVideoDrawAttempts) == (enabled ? 2 : 0) &&
            atomic_load(&PCSDKVideoDrawSuccesses) == (enabled ? 1 : 0), "draw counters differ from native results");
        PCSDKVideoReportDraws();
        PCSDKTestRequire(atomic_load(&PCSDKVideoDrawAttempts) == 0 && atomic_load(&PCSDKVideoDrawSuccesses) == 0, "sampling did not reset counters");
        PCSDKVideoReportDraws(); // An idle interval must also be reportable.
        PCSDKTestRequire(PCSDKTestCalls[PCSDKVideoDraw].calls == 2, "idle sample touched the renderer");

        for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
            if (index == PCSDKVideoDraw) continue;
            PCSDKTestRequire(atomic_load(&PCSDKVideoCallCounts[index]) == (enabled ? PCSDKTestCalls[index].calls : 0),
                "control/callback counter differs from original forwarding");
        }
        if (enabled) {
            PCSDKTestEntryComparisons();
            SEL start = @selector(startRemoteView:streamType:view:);
            PCSDKTestOuterOriginal = (void *)class_getMethodImplementation(IRTCCloud.class, start);
            Method method = class_getInstanceMethod(IRTCCloud.class, start);
            class_replaceMethod(IRTCCloud.class, start, (IMP)PCSDKTestOuterStart, method_getTypeEncoding(method));
            PCSDKVideoInstall(); PCSDKVideoInstall();
            PCSDKTestRequire(class_getMethodImplementation(IRTCCloud.class, start) == (IMP)PCSDKTestOuterStart,
                "reinstall recaptured a later wrapper");
            [cloud startRemoteView:otherUser streamType:-2 view:nil];
            PCSDKTestArguments(PCSDKVideoStart, cloud, otherUser, nil, -2, NO, 2);
            PCSDKTestRequire(PCSDKTestOuterCalls == 1 && atomic_load(&PCSDKVideoCallCounts[PCSDKVideoStart]) == 2 &&
                PCSDKVideoHooks[PCSDKVideoStart].original == before[PCSDKVideoStart], "outer/diagnostic/native chain did not forward once");
        }
        printf("PASS: SDK video diagnostics %s; opaque forwarding, draw results, counters, reinstall and bounded room comparisons\n", argv[1]);
    }
    return 0;
}
