// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in, read-only SDK call and rendering counters. Room entry identifiers are
// compared only in a bounded, five-second memory window, never logged. Never
// inspect buffers, media, tokens, URLs, or descriptions; preserve all arguments
// and native return values.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <os/lock.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <dlfcn.h>
#import <stdint.h>
#import <stdatomic.h>
#import <string.h>

typedef NS_ENUM(NSUInteger, PCSDKVideoEvent) {
    PCSDKVideoStart,
    PCSDKVideoUpdate,
    PCSDKVideoStopStream,
    PCSDKVideoStopUser,
    PCSDKVideoStopAll,
    PCSDKVideoMuteUser,
    PCSDKVideoMuteAll,
    PCSDKVideoExit,
    PCSDKVideoDraw,
    PCSDKVideoManagerExit,
    PCSDKVideoConnectionLost,
    PCSDKVideoTryReconnect,
    PCSDKVideoConnectionRecovery,
    PCSDKVideoUserAvailable,
    PCSDKVideoSubStreamAvailable,
    PCSDKVideoEnter,
    PCSDKVideoManagerError,
    PCSDKVideoManagerWarning,
    PCSDKVideoRemoteStatus,
    PCSDKVideoExperimental,
    PCSDKVideoPrivateEncryption,
    PCSDKVideoLocalRender,
    PCSDKVideoRemoteRender,
    PCSDKVideoCustomCommand,
    PCSDKVideoSnapshot,
    PCSDKVideoEventCount
};

static void PCSDKVideoStartRemote(id, SEL, id, NSInteger, UIView *);
static void PCSDKVideoUpdateRemote(id, SEL, UIView *, NSInteger, id);
static void PCSDKVideoStopRemoteStream(id, SEL, id, NSInteger);
static void PCSDKVideoStopRemoteUser(id, SEL, id);
static void PCSDKVideoStopAllRemote(id, SEL);
static void PCSDKVideoMuteRemoteUser(id, SEL, id, BOOL);
static void PCSDKVideoMuteAllRemote(id, SEL, BOOL);
static void PCSDKVideoExitRoom(id, SEL);
static BOOL PCSDKVideoDrawFrame(id, SEL, CVPixelBufferRef, NSUInteger);
static void PCSDKVideoManagerExitRoom(id, SEL, NSInteger);
static void PCSDKVideoManagerConnectionLost(id, SEL);
static void PCSDKVideoManagerTryReconnect(id, SEL);
static void PCSDKVideoManagerConnectionRecovery(id, SEL);
static void PCSDKVideoManagerUserAvailable(id, SEL, id, BOOL);
static void PCSDKVideoManagerSubStreamAvailable(id, SEL, id, BOOL);
static void PCSDKVideoEnterRoom(id, SEL, id, NSInteger);
static void PCSDKVideoManagerErrorCallback(id, SEL, int32_t, id, id);
static void PCSDKVideoManagerWarningCallback(id, SEL, int32_t, id, id);
static void PCSDKVideoManagerRemoteStatus(id, SEL, id, NSInteger, NSUInteger, NSUInteger, id);
static id PCSDKVideoExperimentalAPI(id, SEL, id);
static int32_t PCSDKVideoPayloadEncryption(id, SEL, BOOL, id);
static int32_t PCSDKVideoLocalRenderDelegate(id, SEL, id, NSInteger, NSInteger);
static int32_t PCSDKVideoRemoteRenderDelegate(id, SEL, id, id, NSInteger, NSInteger);
static BOOL PCSDKVideoCustomCmd(id, SEL, NSInteger, id, BOOL, BOOL);
static void PCSDKVideoSnapshotVideo(id, SEL, id, NSInteger, NSUInteger, id);

typedef struct {
    const char *className, *alternateClassName, *selectorName, *eventName, *returnType;
    unsigned int argumentCount;
    const char *argumentTypes[5];
    IMP replacement, original;
    Class target;
    BOOL installed;
} PCSDKVideoHook;

static PCSDKVideoHook PCSDKVideoHooks[PCSDKVideoEventCount] = {
    { .className = "IRTCCloud", .selectorName = "startRemoteView:streamType:view:", .eventName = "START_REMOTE",
      .returnType = "v", .argumentCount = 3, .argumentTypes = {"@", "q", "@"}, .replacement = (IMP)PCSDKVideoStartRemote },
    { .className = "IRTCCloud", .selectorName = "updateRemoteView:streamType:forUser:", .eventName = "UPDATE_REMOTE",
      .returnType = "v", .argumentCount = 3, .argumentTypes = {"@", "q", "@"}, .replacement = (IMP)PCSDKVideoUpdateRemote },
    { .className = "IRTCCloud", .selectorName = "stopRemoteView:streamType:", .eventName = "STOP_REMOTE_STREAM",
      .returnType = "v", .argumentCount = 2, .argumentTypes = {"@", "q"}, .replacement = (IMP)PCSDKVideoStopRemoteStream },
    { .className = "IRTCCloud", .selectorName = "stopRemoteView:", .eventName = "STOP_REMOTE_USER",
      .returnType = "v", .argumentCount = 1, .argumentTypes = {"@"}, .replacement = (IMP)PCSDKVideoStopRemoteUser },
    { .className = "IRTCCloud", .selectorName = "stopAllRemoteView", .eventName = "STOP_ALL_REMOTE",
      .returnType = "v", .argumentCount = 0, .replacement = (IMP)PCSDKVideoStopAllRemote },
    { .className = "IRTCCloud", .selectorName = "muteRemoteVideoStream:mute:", .eventName = "MUTE_REMOTE_USER",
      .returnType = "v", .argumentCount = 2, .argumentTypes = {"@", "B"}, .replacement = (IMP)PCSDKVideoMuteRemoteUser },
    { .className = "IRTCCloud", .selectorName = "muteAllRemoteVideoStreams:", .eventName = "MUTE_ALL_REMOTE",
      .returnType = "v", .argumentCount = 1, .argumentTypes = {"B"}, .replacement = (IMP)PCSDKVideoMuteAllRemote },
    { .className = "IRTCCloud", .selectorName = "exitRoom", .eventName = "EXIT_ROOM",
      .returnType = "v", .argumentCount = 0, .replacement = (IMP)PCSDKVideoExitRoom },
    { .className = "IXCDisplayLayerView", .selectorName = "drawFrame:rotation:", .eventName = "DRAW_FRAME",
      .returnType = "B", .argumentCount = 2, .argumentTypes = {@encode(CVPixelBufferRef), "Q"}, .replacement = (IMP)PCSDKVideoDrawFrame },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onExitRoom:", .eventName = "MANAGER_EXIT_ROOM", .returnType = "v", .argumentCount = 1,
      .argumentTypes = {"q"}, .replacement = (IMP)PCSDKVideoManagerExitRoom },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onConnectionLost", .eventName = "CONNECTION_LOST", .returnType = "v", .argumentCount = 0,
      .replacement = (IMP)PCSDKVideoManagerConnectionLost },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onTryToReconnect", .eventName = "TRY_RECONNECT", .returnType = "v", .argumentCount = 0,
      .replacement = (IMP)PCSDKVideoManagerTryReconnect },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onConnectionRecovery", .eventName = "CONNECTION_RECOVERY", .returnType = "v", .argumentCount = 0,
      .replacement = (IMP)PCSDKVideoManagerConnectionRecovery },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onUserVideoAvailable:available:", .eventName = "USER_VIDEO_AVAILABLE", .returnType = "v", .argumentCount = 2,
      .argumentTypes = {"@", "B"}, .replacement = (IMP)PCSDKVideoManagerUserAvailable },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onUserSubStreamAvailable:available:", .eventName = "USER_SUBSTREAM_AVAILABLE", .returnType = "v", .argumentCount = 2,
      .argumentTypes = {"@", "B"}, .replacement = (IMP)PCSDKVideoManagerSubStreamAvailable },
    { .className = "IRTCCloud", .selectorName = "enterRoom:appScene:", .eventName = "ENTER_ROOM",
      .returnType = "v", .argumentCount = 2, .argumentTypes = {"@", "q"}, .replacement = (IMP)PCSDKVideoEnterRoom },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onError:errMsg:extInfo:", .eventName = "MANAGER_ERROR", .returnType = "v", .argumentCount = 3,
      .argumentTypes = {"i", "@", "@"}, .replacement = (IMP)PCSDKVideoManagerErrorCallback },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onWarning:warningMsg:extInfo:", .eventName = "MANAGER_WARNING", .returnType = "v", .argumentCount = 3,
      .argumentTypes = {"i", "@", "@"}, .replacement = (IMP)PCSDKVideoManagerWarningCallback },
    { .className = "Clapper.TRTCRtcManager", .alternateClassName = "_TtC7Clapper14TRTCRtcManager",
      .selectorName = "onRemoteVideoStatusUpdated:streamType:streamStatus:reason:extrainfo:", .eventName = "REMOTE_VIDEO_STATUS",
      .returnType = "v", .argumentCount = 5, .argumentTypes = {"@", "q", "Q", "Q", "@"}, .replacement = (IMP)PCSDKVideoManagerRemoteStatus },
    { .className = "IRTCCloud", .selectorName = "callExperimentalAPI:", .eventName = "EXPERIMENTAL_API",
      .returnType = "@", .argumentCount = 1, .argumentTypes = {"@"}, .replacement = (IMP)PCSDKVideoExperimentalAPI },
    { .className = "IRTCCloud", .selectorName = "enablePayloadPrivateEncryption:params:", .eventName = "PAYLOAD_ENCRYPTION",
      .returnType = "i", .argumentCount = 2, .argumentTypes = {"B", "@"}, .replacement = (IMP)PCSDKVideoPayloadEncryption },
    { .className = "IRTCCloud", .selectorName = "setLocalVideoRenderDelegate:pixelFormat:bufferType:", .eventName = "LOCAL_RENDER_DELEGATE",
      .returnType = "i", .argumentCount = 3, .argumentTypes = {"@", "q", "q"}, .replacement = (IMP)PCSDKVideoLocalRenderDelegate },
    { .className = "IRTCCloud", .selectorName = "setRemoteVideoRenderDelegate:delegate:pixelFormat:bufferType:", .eventName = "REMOTE_RENDER_DELEGATE",
      .returnType = "i", .argumentCount = 4, .argumentTypes = {"@", "@", "q", "q"}, .replacement = (IMP)PCSDKVideoRemoteRenderDelegate },
    { .className = "IRTCCloud", .selectorName = "sendCustomCmdMsg:data:reliable:ordered:", .eventName = "CUSTOM_COMMAND",
      .returnType = "B", .argumentCount = 4, .argumentTypes = {"q", "@", "B", "B"}, .replacement = (IMP)PCSDKVideoCustomCmd },
    { .className = "IRTCCloud", .selectorName = "snapshotVideo:type:sourceType:completionBlock:", .eventName = "SNAPSHOT_VIDEO",
      .returnType = "v", .argumentCount = 4, .argumentTypes = {"@", "q", "Q", "@?"}, .replacement = (IMP)PCSDKVideoSnapshotVideo }
};

static atomic_uint_fast64_t PCSDKVideoCallCounts[PCSDKVideoEventCount];
static atomic_uint_fast64_t PCSDKVideoDrawAttempts, PCSDKVideoDrawSuccesses;
static NSMutableArray *PCSDKVideoObservers;
static NSTimer *PCSDKVideoTimer;
static const struct mach_header_64 *PCSDKVideoVerifiedImage;

@interface PCSDKVideoCloudIdentity : NSObject
@property(nonatomic, weak) id cloud;
@property(nonatomic) NSUInteger ordinal;
@end
@implementation PCSDKVideoCloudIdentity @end

@interface PCSDKVideoRoomObservation : NSObject
@property(nonatomic, weak) id cloud;
@property(nonatomic) NSUInteger ordinal;
@property(nonatomic) NSTimeInterval timestamp;
@property(nonatomic) BOOL parsed;
@property(nonatomic) uint32_t sdkAppId, roomId;
@property(nonatomic, copy) NSString *stringRoom, *user;
@end
@implementation PCSDKVideoRoomObservation @end

typedef struct {
    NSUInteger cloudOrdinal, recentEntries;
    BOOL parsed, duplicateTupleRecent, roomEquals, userEquals;
    BOOL sameCloudDuplicate, otherCloudDuplicate;
} PCSDKVideoEntrySummary;

static os_unfair_lock PCSDKVideoRoomLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<PCSDKVideoRoomObservation *> *PCSDKVideoRoomObservations;
static NSUInteger PCSDKVideoNextCloudOrdinal;
static NSMutableArray<PCSDKVideoCloudIdentity *> *PCSDKVideoCloudIdentities;

static NSUInteger PCSDKVideoCloudOrdinalLocked(id cloud) {
    for (NSUInteger index = PCSDKVideoCloudIdentities.count; index > 0; index--) {
        PCSDKVideoCloudIdentity *entry = PCSDKVideoCloudIdentities[index - 1];
        id observed = entry.cloud;
        if (observed == nil) [PCSDKVideoCloudIdentities removeObjectAtIndex:index - 1];
        else if (observed == cloud) return entry.ordinal;
    }
    PCSDKVideoCloudIdentity *entry = [PCSDKVideoCloudIdentity new];
    entry.cloud = cloud; entry.ordinal = ++PCSDKVideoNextCloudOrdinal;
    if (PCSDKVideoCloudIdentities == nil) PCSDKVideoCloudIdentities = [NSMutableArray new];
    while (PCSDKVideoCloudIdentities.count >= 64) [PCSDKVideoCloudIdentities removeObjectAtIndex:0];
    [PCSDKVideoCloudIdentities addObject:entry];
    return entry.ordinal;
}

static NSUInteger PCSDKVideoCloudOrdinal(id cloud) {
    os_unfair_lock_lock(&PCSDKVideoRoomLock);
    NSUInteger ordinal = PCSDKVideoCloudOrdinalLocked(cloud);
    os_unfair_lock_unlock(&PCSDKVideoRoomLock);
    return ordinal;
}

static void PCSDKVideoExpireRoomsLocked(NSTimeInterval now) {
    for (NSUInteger index = PCSDKVideoRoomObservations.count; index > 0; index--) {
        PCSDKVideoRoomObservation *entry = PCSDKVideoRoomObservations[index - 1];
        if (entry.cloud == nil || now < entry.timestamp || now - entry.timestamp >= 5)
            [PCSDKVideoRoomObservations removeObjectAtIndex:index - 1];
    }
}

static void PCSDKVideoExpireRooms(NSTimeInterval now) {
    os_unfair_lock_lock(&PCSDKVideoRoomLock);
    PCSDKVideoExpireRoomsLocked(now);
    os_unfair_lock_unlock(&PCSDKVideoRoomLock);
}

static BOOL PCSDKVideoScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureDiagnostics"];
    id apiEnabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        (([enabled isKindOfClass:NSNumber.class] && [enabled boolValue]) ||
         ([apiEnabled isKindOfClass:NSNumber.class] && [apiEnabled boolValue]));
}

static BOOL PCSDKVideoKnownImage(const struct mach_header_64 *header) {
    static const uint8_t uuid[16] = {0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    if (header == NULL || header->magic != MH_MAGIC_64 || header->filetype != MH_EXECUTE ||
        header->cputype != CPU_TYPE_ARM64 || header->ncmds == 0 || header->ncmds > 1024 || header->sizeofcmds > 1024*1024) return NO;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    BOOL matchedUUID = NO, catalyst = NO;
    for (uint32_t index = 0; index < header->ncmds; index++) {
        if (offset > header->sizeofcmds || header->sizeofcmds-offset < sizeof(struct load_command)) return NO;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize % 8 != 0 || command->cmdsize > header->sizeofcmds-offset) return NO;
        if (command->cmd == LC_UUID) {
            if (command->cmdsize < sizeof(struct uuid_command) ||
                memcmp(((const struct uuid_command *)command)->uuid, uuid, sizeof(uuid)) != 0) return NO;
            matchedUUID = YES;
        }
        if (command->cmd == LC_BUILD_VERSION) {
            if (command->cmdsize < sizeof(struct build_version_command) ||
                ((const struct build_version_command *)command)->platform != PLATFORM_MACCATALYST) return NO;
            catalyst = YES;
        }
        offset += command->cmdsize;
    }
    return matchedUUID && catalyst && offset == header->sizeofcmds;
}

static void PCSDKVideoVerifyCallsiteImage(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    PCSDKVideoVerifiedImage = NULL;
    if (![@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] ||
        ![@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]]) return;
    const struct mach_header_64 *header = (const void *)_dyld_get_image_header(0);
    if (PCSDKVideoKnownImage(header)) PCSDKVideoVerifiedImage = header;
}

static const char *PCSDKVideoExperimentalNames[] = {"unknown", "updatePrivateMapKey", "setNetEnv", "exitRoomWhenTerminate",
    "setPrivateConfig", "setViewBackgroundColor", "keepCapturingAfterExiting", "enableHevcEncode", "setVideoEncodeParamEx"};
static const uintptr_t PCSDKVideoExperimentalCallers[] = {0, 0x85758c, 0x85c7ac, 0x85ca14, 0x85ce28,
    0x85d038, 0x85d380, 0x85d5e0, 0x859b34};

static NSUInteger PCSDKVideoExperimentalKind(const void *base, const char *imageName, uintptr_t caller) {
    if (PCSDKVideoVerifiedImage == NULL || base != PCSDKVideoVerifiedImage || imageName == NULL || caller < (uintptr_t)base) return 0;
    const char *slash = strrchr(imageName, '/');
    if (strcmp(slash != NULL ? slash+1 : imageName, "Clapper") != 0) return 0;
    uintptr_t offset = caller-(uintptr_t)base;
    for (NSUInteger index = 1; index < sizeof(PCSDKVideoExperimentalCallers)/sizeof(*PCSDKVideoExperimentalCallers); index++)
        if (offset == PCSDKVideoExperimentalCallers[index]) return index;
    return 0;
}

static BOOL PCSDKVideoSignature(Method method, PCSDKVideoHook *hook) {
    if (method == NULL || method_getNumberOfArguments(method) != hook->argumentCount + 2) return NO;
    char type[128] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, hook->returnType) != 0) return NO;
    for (unsigned int index = 0; index < hook->argumentCount + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : index == 1 ? ":" : hook->argumentTypes[index - 2];
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}

static BOOL PCSDKVideoStringObject(id value) {
    for (Class cls = object_getClass(value); cls != Nil; cls = class_getSuperclass(cls))
        if (cls == NSString.class) return YES;
    return NO;
}

static BOOL PCSDKVideoReadRoomParams(id params, PCSDKVideoRoomObservation *entry) {
    Class paramsClass = objc_getClass("IRTCParams");
    if (paramsClass == Nil || object_getClass(params) != paramsClass) return NO;
    const char *names[] = {"sdkAppId", "roomId", "strRoomId", "userId"};
    const char *returns[] = {"I", "I", "@", "@"};
    Method getters[4] = {0};
    SEL selectors[4] = {0};
    for (NSUInteger index = 0; index < 4; index++) {
        selectors[index] = sel_registerName(names[index]);
        getters[index] = class_getInstanceMethod(paramsClass, selectors[index]);
        PCSDKVideoHook expected = {.returnType = returns[index], .argumentCount = 0};
        if (!PCSDKVideoSignature(getters[index], &expected)) return NO;
    }
    // Only these four verified getters are invoked. userSig, privateMapKey and
    // other SDK parameter fields are never queried, retained or serialized.
    uint32_t sdkAppId = ((uint32_t (*)(id, SEL))method_getImplementation(getters[0]))(params, selectors[0]);
    uint32_t roomId = ((uint32_t (*)(id, SEL))method_getImplementation(getters[1]))(params, selectors[1]);
    id stringRoom = ((id (*)(id, SEL))method_getImplementation(getters[2]))(params, selectors[2]);
    id user = ((id (*)(id, SEL))method_getImplementation(getters[3]))(params, selectors[3]);
    if (sdkAppId == 0 || !PCSDKVideoStringObject(user) ||
        (stringRoom != nil && !PCSDKVideoStringObject(stringRoom))) return NO;
    NSString *userString = user;
    NSString *roomString = stringRoom ?: @"";
    if (userString.length == 0 || userString.length > 4096 || roomString.length > 4096 ||
        (roomId == 0 && roomString.length == 0)) return NO;
    entry.sdkAppId = sdkAppId; entry.roomId = roomId;
    entry.stringRoom = roomString; entry.user = userString;
    return YES;
}

static PCSDKVideoEntrySummary PCSDKVideoObserveEntry(id cloud, id params, NSTimeInterval now) {
    PCSDKVideoRoomObservation *entry = [PCSDKVideoRoomObservation new];
    entry.cloud = cloud; entry.timestamp = now;
    entry.parsed = PCSDKVideoReadRoomParams(params, entry);
    PCSDKVideoEntrySummary summary = {.parsed = entry.parsed};
    os_unfair_lock_lock(&PCSDKVideoRoomLock);
    PCSDKVideoExpireRoomsLocked(now);
    entry.ordinal = PCSDKVideoCloudOrdinalLocked(cloud);
    for (PCSDKVideoRoomObservation *previous in PCSDKVideoRoomObservations) {
        id previousCloud = previous.cloud;
        if (previousCloud == nil) continue;
        BOOL sameCloud = previousCloud == cloud;
        if (!entry.parsed || !previous.parsed || previous.sdkAppId != entry.sdkAppId) continue;
        // Compare the observed numeric/string pair without inferring which
        // room addressing mode the SDK chooses when both are populated.
        BOOL roomEquals = previous.roomId == entry.roomId && [previous.stringRoom isEqualToString:entry.stringRoom];
        BOOL userEquals = [previous.user isEqualToString:entry.user];
        summary.roomEquals |= roomEquals; summary.userEquals |= userEquals;
        if (roomEquals && userEquals) {
            summary.duplicateTupleRecent = YES;
            summary.sameCloudDuplicate |= sameCloud;
            summary.otherCloudDuplicate |= !sameCloud;
        }
    }
    summary.cloudOrdinal = entry.ordinal;
    summary.recentEntries = PCSDKVideoRoomObservations.count;
    if (PCSDKVideoRoomObservations == nil) PCSDKVideoRoomObservations = [NSMutableArray new];
    while (PCSDKVideoRoomObservations.count >= 64) [PCSDKVideoRoomObservations removeObjectAtIndex:0];
    [PCSDKVideoRoomObservations addObject:entry];
    os_unfair_lock_unlock(&PCSDKVideoRoomLock);
    return summary;
}

static void PCSDKVideoObserve(PCSDKVideoEvent event, NSInteger stream, BOOL mute, NSUInteger views, uintptr_t caller) {
    uint_fast64_t count = atomic_fetch_add_explicit(&PCSDKVideoCallCounts[event], 1, memory_order_relaxed) + 1;
    Dl_info info = {0};
    const char *imageName = "unknown";
    uintptr_t offset = 0;
    if (dladdr((const void *)caller, &info) != 0 && info.dli_fname != NULL) {
        const char *separator = strrchr(info.dli_fname, '/');
        imageName = separator != NULL ? separator + 1 : info.dli_fname;
        if (info.dli_fbase != NULL && caller >= (uintptr_t)info.dli_fbase) offset = caller - (uintptr_t)info.dli_fbase;
    }
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK video event=%{public}s stream=%{public}ld mute=%{public}d views=%{public}lu count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
        PCSDKVideoHooks[event].eventName, (long)stream, mute, (unsigned long)views, (unsigned long long)count,
        imageName, (unsigned long long)offset);
}

typedef struct {
    NSUInteger cloud;
    NSUInteger unsigned0;
    NSInteger number0, number1;
    BOOL flag0, flag1;
    int32_t result;
} PCSDKVideoAPIValues;

static void PCSDKVideoObserveAPI(PCSDKVideoEvent event, uintptr_t caller, PCSDKVideoAPIValues values) {
    uint_fast64_t count = atomic_fetch_add_explicit(&PCSDKVideoCallCounts[event], 1, memory_order_relaxed) + 1;
    Dl_info info = {0};
    const char *imageName = "unknown";
    uintptr_t offset = 0;
    NSUInteger kind = 0;
    if (dladdr((const void *)caller, &info) != 0 && info.dli_fname != NULL) {
        const char *slash = strrchr(info.dli_fname, '/');
        imageName = slash != NULL ? slash+1 : info.dli_fname;
        if (info.dli_fbase != NULL && caller >= (uintptr_t)info.dli_fbase) offset = caller-(uintptr_t)info.dli_fbase;
        if (event == PCSDKVideoExperimental) kind = PCSDKVideoExperimentalKind(info.dli_fbase, info.dli_fname, caller);
    }
    if (event == PCSDKVideoExperimental) {
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK API event=EXPERIMENTAL_API api=%{public}s cloud=%{public}lu count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
            PCSDKVideoExperimentalNames[kind], (unsigned long)values.cloud, (unsigned long long)count, imageName, (unsigned long long)offset);
    } else if (event == PCSDKVideoPrivateEncryption) {
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK API event=PAYLOAD_ENCRYPTION cloud=%{public}lu enabled=%{public}d result=%{public}d count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
            (unsigned long)values.cloud, values.flag0, values.result, (unsigned long long)count, imageName, (unsigned long long)offset);
    } else if (event == PCSDKVideoLocalRender || event == PCSDKVideoRemoteRender) {
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK API event=%{public}s cloud=%{public}lu delegatePresent=%{public}d pixelFormat=%{public}ld bufferType=%{public}ld result=%{public}d count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
            PCSDKVideoHooks[event].eventName, (unsigned long)values.cloud, values.flag0, (long)values.number0, (long)values.number1,
            values.result, (unsigned long long)count, imageName, (unsigned long long)offset);
    } else if (event == PCSDKVideoSnapshot) {
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK API event=SNAPSHOT_VIDEO cloud=%{public}lu type=%{public}ld source=%{public}lu count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
            (unsigned long)values.cloud, (long)values.number0, (unsigned long)values.unsigned0,
            (unsigned long long)count, imageName, (unsigned long long)offset);
    } else {
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK API event=CUSTOM_COMMAND cloud=%{public}lu command=%{public}ld reliable=%{public}d ordered=%{public}d accepted=%{public}d count=%{public}llu callerImage=%{public}s callerOffset=0x%{public}llx",
            (unsigned long)values.cloud, (long)values.number0, values.flag0, values.flag1, values.result != 0,
            (unsigned long long)count, imageName, (unsigned long long)offset);
    }
}

#define PC_SDK_CALLER ((uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0)))

__attribute__((noinline))
static void PCSDKVideoStartRemote(id cloud, SEL selector, id user, NSInteger stream, UIView *view) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, id, NSInteger, UIView *))PCSDKVideoHooks[PCSDKVideoStart].original)(cloud, selector, user, stream, view);
    PCSDKVideoObserve(PCSDKVideoStart, stream, NO, view != nil ? 1 : 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoUpdateRemote(id cloud, SEL selector, UIView *view, NSInteger stream, id user) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, UIView *, NSInteger, id))PCSDKVideoHooks[PCSDKVideoUpdate].original)(cloud, selector, view, stream, user);
    PCSDKVideoObserve(PCSDKVideoUpdate, stream, NO, view != nil ? 1 : 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoStopRemoteStream(id cloud, SEL selector, id user, NSInteger stream) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, id, NSInteger))PCSDKVideoHooks[PCSDKVideoStopStream].original)(cloud, selector, user, stream);
    PCSDKVideoObserve(PCSDKVideoStopStream, stream, NO, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoStopRemoteUser(id cloud, SEL selector, id user) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, id))PCSDKVideoHooks[PCSDKVideoStopUser].original)(cloud, selector, user);
    PCSDKVideoObserve(PCSDKVideoStopUser, 0, NO, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoStopAllRemote(id cloud, SEL selector) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL))PCSDKVideoHooks[PCSDKVideoStopAll].original)(cloud, selector);
    PCSDKVideoObserve(PCSDKVideoStopAll, 0, NO, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoMuteRemoteUser(id cloud, SEL selector, id user, BOOL mute) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, id, BOOL))PCSDKVideoHooks[PCSDKVideoMuteUser].original)(cloud, selector, user, mute);
    PCSDKVideoObserve(PCSDKVideoMuteUser, 0, mute, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoMuteAllRemote(id cloud, SEL selector, BOOL mute) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL, BOOL))PCSDKVideoHooks[PCSDKVideoMuteAll].original)(cloud, selector, mute);
    PCSDKVideoObserve(PCSDKVideoMuteAll, 0, mute, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoExitRoom(id cloud, SEL selector) {
    uintptr_t caller = PC_SDK_CALLER;
    ((void (*)(id, SEL))PCSDKVideoHooks[PCSDKVideoExit].original)(cloud, selector);
    PCSDKVideoObserve(PCSDKVideoExit, 0, NO, 0, caller);
}

__attribute__((noinline))
static void PCSDKVideoEnterRoom(id cloud, SEL selector, id params, NSInteger scene) {
    uintptr_t caller = PC_SDK_CALLER;
    PCSDKVideoEntrySummary entry = PCSDKVideoObserveEntry(cloud, params, NSProcessInfo.processInfo.systemUptime);
    ((void (*)(id, SEL, id, NSInteger))PCSDKVideoHooks[PCSDKVideoEnter].original)(cloud, selector, params, scene);
    PCSDKVideoObserve(PCSDKVideoEnter, scene, NO, 0, caller);
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK room entry cloud=%{public}lu paramsParsed=%{public}d duplicateTupleRecent=%{public}d roomEquals=%{public}d userEquals=%{public}d sameCloudDuplicate=%{public}d otherCloudDuplicate=%{public}d recentEntries=%{public}lu",
        (unsigned long)entry.cloudOrdinal, entry.parsed, entry.duplicateTupleRecent, entry.roomEquals, entry.userEquals,
        entry.sameCloudDuplicate, entry.otherCloudDuplicate, (unsigned long)entry.recentEntries);
}

__attribute__((noinline))
static id PCSDKVideoExperimentalAPI(id cloud, SEL selector, id argument) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    id result = ((id (*)(id, SEL, id))PCSDKVideoHooks[PCSDKVideoExperimental].original)(cloud, selector, argument);
    // Neither the input JSON nor the native opaque response is inspected.
    PCSDKVideoObserveAPI(PCSDKVideoExperimental, caller, (PCSDKVideoAPIValues){.cloud=ordinal});
    return result;
}

__attribute__((noinline))
static int32_t PCSDKVideoPayloadEncryption(id cloud, SEL selector, BOOL enabled, id params) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    int32_t result = ((int32_t (*)(id, SEL, BOOL, id))PCSDKVideoHooks[PCSDKVideoPrivateEncryption].original)(cloud, selector, enabled, params);
    PCSDKVideoObserveAPI(PCSDKVideoPrivateEncryption, caller, (PCSDKVideoAPIValues){.cloud=ordinal,.flag0=enabled,.result=result});
    return result;
}

__attribute__((noinline))
static int32_t PCSDKVideoLocalRenderDelegate(id cloud, SEL selector, id delegate, NSInteger format, NSInteger type) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    int32_t result = ((int32_t (*)(id, SEL, id, NSInteger, NSInteger))PCSDKVideoHooks[PCSDKVideoLocalRender].original)(cloud, selector, delegate, format, type);
    PCSDKVideoObserveAPI(PCSDKVideoLocalRender, caller, (PCSDKVideoAPIValues){.cloud=ordinal,.number0=format,.number1=type,.flag0=delegate!=nil,.result=result});
    return result;
}

__attribute__((noinline))
static int32_t PCSDKVideoRemoteRenderDelegate(id cloud, SEL selector, id user, id delegate, NSInteger format, NSInteger type) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    int32_t result = ((int32_t (*)(id, SEL, id, id, NSInteger, NSInteger))PCSDKVideoHooks[PCSDKVideoRemoteRender].original)(cloud, selector, user, delegate, format, type);
    PCSDKVideoObserveAPI(PCSDKVideoRemoteRender, caller, (PCSDKVideoAPIValues){.cloud=ordinal,.number0=format,.number1=type,.flag0=delegate!=nil,.result=result});
    return result;
}

__attribute__((noinline))
static BOOL PCSDKVideoCustomCmd(id cloud, SEL selector, NSInteger command, id data, BOOL reliable, BOOL ordered) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    BOOL result = ((BOOL (*)(id, SEL, NSInteger, id, BOOL, BOOL))PCSDKVideoHooks[PCSDKVideoCustomCommand].original)(cloud, selector, command, data, reliable, ordered);
    PCSDKVideoObserveAPI(PCSDKVideoCustomCommand, caller, (PCSDKVideoAPIValues){.cloud=ordinal,.number0=command,.flag0=reliable,.flag1=ordered,.result=result});
    return result;
}

__attribute__((noinline))
static void PCSDKVideoSnapshotVideo(id cloud, SEL selector, id user, NSInteger type, NSUInteger source, id completion) {
    uintptr_t caller = PC_SDK_CALLER;
    NSUInteger ordinal = PCSDKVideoCloudOrdinal(cloud);
    // Record invocation before forwarding: the native completion may run
    // synchronously. The completion object remains completely opaque.
    PCSDKVideoObserveAPI(PCSDKVideoSnapshot, caller, (PCSDKVideoAPIValues){.cloud=ordinal,.number0=type,.unsigned0=source});
    ((void (*)(id, SEL, id, NSInteger, NSUInteger, id))PCSDKVideoHooks[PCSDKVideoSnapshot].original)
        (cloud, selector, user, type, source, completion);
}

#undef PC_SDK_CALLER

static void PCSDKVideoObserveCallback(PCSDKVideoEvent event, NSInteger reason, BOOL available) {
    uint_fast64_t count = atomic_fetch_add_explicit(&PCSDKVideoCallCounts[event], 1, memory_order_relaxed) + 1;
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK video callback=%{public}s reason=%{public}ld available=%{public}d count=%{public}llu",
        PCSDKVideoHooks[event].eventName, (long)reason, available, (unsigned long long)count);
}

static void PCSDKVideoManagerExitRoom(id manager, SEL selector, NSInteger reason) {
    ((void (*)(id, SEL, NSInteger))PCSDKVideoHooks[PCSDKVideoManagerExit].original)(manager, selector, reason);
    PCSDKVideoObserveCallback(PCSDKVideoManagerExit, reason, NO);
}

static void PCSDKVideoManagerConnectionLost(id manager, SEL selector) {
    ((void (*)(id, SEL))PCSDKVideoHooks[PCSDKVideoConnectionLost].original)(manager, selector);
    PCSDKVideoObserveCallback(PCSDKVideoConnectionLost, 0, NO);
}

static void PCSDKVideoManagerTryReconnect(id manager, SEL selector) {
    ((void (*)(id, SEL))PCSDKVideoHooks[PCSDKVideoTryReconnect].original)(manager, selector);
    PCSDKVideoObserveCallback(PCSDKVideoTryReconnect, 0, NO);
}

static void PCSDKVideoManagerConnectionRecovery(id manager, SEL selector) {
    ((void (*)(id, SEL))PCSDKVideoHooks[PCSDKVideoConnectionRecovery].original)(manager, selector);
    PCSDKVideoObserveCallback(PCSDKVideoConnectionRecovery, 0, NO);
}

static void PCSDKVideoManagerUserAvailable(id manager, SEL selector, id user, BOOL available) {
    ((void (*)(id, SEL, id, BOOL))PCSDKVideoHooks[PCSDKVideoUserAvailable].original)(manager, selector, user, available);
    PCSDKVideoObserveCallback(PCSDKVideoUserAvailable, 0, available);
}

static void PCSDKVideoManagerSubStreamAvailable(id manager, SEL selector, id user, BOOL available) {
    ((void (*)(id, SEL, id, BOOL))PCSDKVideoHooks[PCSDKVideoSubStreamAvailable].original)(manager, selector, user, available);
    PCSDKVideoObserveCallback(PCSDKVideoSubStreamAvailable, 0, available);
}

static void PCSDKVideoObserveDiagnostic(PCSDKVideoEvent event, int32_t code, NSInteger stream, NSUInteger status, NSUInteger reason) {
    uint_fast64_t count = atomic_fetch_add_explicit(&PCSDKVideoCallCounts[event], 1, memory_order_relaxed) + 1;
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK video callback=%{public}s code=%{public}d stream=%{public}ld status=%{public}lu reason=%{public}lu count=%{public}llu",
        PCSDKVideoHooks[event].eventName, code, (long)stream, (unsigned long)status, (unsigned long)reason, (unsigned long long)count);
}

static void PCSDKVideoManagerErrorCallback(id manager, SEL selector, int32_t code, id message, id info) {
    ((void (*)(id, SEL, int32_t, id, id))PCSDKVideoHooks[PCSDKVideoManagerError].original)(manager, selector, code, message, info);
    PCSDKVideoObserveDiagnostic(PCSDKVideoManagerError, code, 0, 0, 0);
}

static void PCSDKVideoManagerWarningCallback(id manager, SEL selector, int32_t code, id message, id info) {
    ((void (*)(id, SEL, int32_t, id, id))PCSDKVideoHooks[PCSDKVideoManagerWarning].original)(manager, selector, code, message, info);
    PCSDKVideoObserveDiagnostic(PCSDKVideoManagerWarning, code, 0, 0, 0);
}

static void PCSDKVideoManagerRemoteStatus(id manager, SEL selector, id user, NSInteger stream, NSUInteger status, NSUInteger reason, id info) {
    ((void (*)(id, SEL, id, NSInteger, NSUInteger, NSUInteger, id))PCSDKVideoHooks[PCSDKVideoRemoteStatus].original)
        (manager, selector, user, stream, status, reason, info);
    PCSDKVideoObserveDiagnostic(PCSDKVideoRemoteStatus, 0, stream, status, reason);
}

static BOOL PCSDKVideoDrawFrame(id view, SEL selector, CVPixelBufferRef buffer, NSUInteger rotation) {
    atomic_fetch_add_explicit(&PCSDKVideoDrawAttempts, 1, memory_order_relaxed);
    BOOL result = ((BOOL (*)(id, SEL, CVPixelBufferRef, NSUInteger))PCSDKVideoHooks[PCSDKVideoDraw].original)(view, selector, buffer, rotation);
    if (result) atomic_fetch_add_explicit(&PCSDKVideoDrawSuccesses, 1, memory_order_relaxed);
    return result;
}

static void PCSDKVideoReportDraws(void) {
    PCSDKVideoExpireRooms(NSProcessInfo.processInfo.systemUptime);
    uint_fast64_t attempts = atomic_exchange_explicit(&PCSDKVideoDrawAttempts, 0, memory_order_relaxed);
    uint_fast64_t successes = atomic_exchange_explicit(&PCSDKVideoDrawSuccesses, 0, memory_order_relaxed);
    // A completion at the sampling boundary may belong to a call that started
    // in the previous interval. No buffer or renderer state is sampled here.
    os_log(OS_LOG_DEFAULT, "[PlayCover] SDK video draw attempts=%{public}llu successes=%{public}llu",
        (unsigned long long)attempts, (unsigned long long)successes);
}

static void PCSDKVideoInstall(void) {
    if (!NSThread.isMainThread || !PCSDKVideoScope()) return;
    static dispatch_once_t imageOnce;
    dispatch_once(&imageOnce, ^{ PCSDKVideoVerifyCallsiteImage(); });
    Method methods[PCSDKVideoEventCount] = {0};
    IMP originals[PCSDKVideoEventCount] = {0};
    Class targets[PCSDKVideoEventCount] = {Nil};

    // Gather every original before any replacement, including wrappers already
    // installed by the recording compatibility layer during +load.
    for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
        PCSDKVideoHook *hook = &PCSDKVideoHooks[index];
        if (hook->installed) continue;
        Class target = objc_getClass(hook->className);
        if (target == Nil && hook->alternateClassName != NULL) target = objc_getClass(hook->alternateClassName);
        if (target == Nil) continue;
        Method method = class_getInstanceMethod(target, sel_registerName(hook->selectorName));
        if (!PCSDKVideoSignature(method, hook)) continue;
        IMP original = method_getImplementation(method);
        BOOL ours = NO;
        for (NSUInteger other = 0; other < PCSDKVideoEventCount; other++)
            if (original == PCSDKVideoHooks[other].replacement) { ours = YES; break; }
        if (original == NULL || ours) continue;
        targets[index] = target; methods[index] = method; originals[index] = original;
    }
    for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
        if (originals[index] == NULL) continue;
        PCSDKVideoHooks[index].target = targets[index];
        PCSDKVideoHooks[index].original = originals[index];
    }
    for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
        if (originals[index] == NULL) continue;
        PCSDKVideoHook *hook = &PCSDKVideoHooks[index];
        SEL selector = sel_registerName(hook->selectorName);
        class_replaceMethod(hook->target, selector, hook->replacement, method_getTypeEncoding(methods[index]));
        hook->installed = class_getMethodImplementation(hook->target, selector) == hook->replacement;
    }
    NSUInteger installed = 0, managerInstalled = 0;
    for (NSUInteger index = 0; index < PCSDKVideoEventCount; index++) {
        if (!PCSDKVideoHooks[index].installed) continue;
        if (strcmp(PCSDKVideoHooks[index].className, "IRTCCloud") == 0) installed++;
        if (strcmp(PCSDKVideoHooks[index].className, "Clapper.TRTCRtcManager") == 0) managerInstalled++;
    }
    BOOL draw = PCSDKVideoHooks[PCSDKVideoDraw].installed;
    static NSUInteger lastInstalled = NSNotFound;
    static NSUInteger lastManagerInstalled = NSNotFound;
    static BOOL lastDraw;
    if (lastInstalled != installed || lastManagerInstalled != managerInstalled || lastDraw != draw) {
        lastInstalled = installed; lastManagerInstalled = managerInstalled; lastDraw = draw;
        os_log(OS_LOG_DEFAULT, "[PlayCover] SDK video diagnostics cloudHooks=%{public}lu drawHook=%{public}d managerHooks=%{public}lu",
            (unsigned long)installed, draw, (unsigned long)managerInstalled);
    }
}

@interface PCClapperSDKVideoDiagnostics : NSObject @end
@implementation PCClapperSDKVideoDiagnostics
+ (void)load {
#if !defined(PC_SDK_VIDEO_DIAGNOSTICS_TEST)
    @autoreleasepool {
        if (!PCSDKVideoScope()) return;
        // All synchronous +load hooks, including Tencent's recording adapter,
        // finish before this main-queue block can install the outer observers.
        dispatch_async(dispatch_get_main_queue(), ^{
            PCSDKVideoObservers = [NSMutableArray new];
            for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                    UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
                id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                    queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                        PCSDKVideoInstall();
                    }];
                [PCSDKVideoObservers addObject:observer];
            }
            PCSDKVideoInstall();
            PCSDKVideoTimer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *timer) {
                PCSDKVideoReportDraws();
            }];
            [NSRunLoop.mainRunLoop addTimer:PCSDKVideoTimer forMode:NSRunLoopCommonModes];
        });
    }
#endif
}
@end
