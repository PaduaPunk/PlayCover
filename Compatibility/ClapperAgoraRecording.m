// SPDX-License-Identifier: GPL-3.0-or-later
// Agora 4.5.2 public remote media recording. Observe natural playback lifecycle;
// never join, subscribe, publish, capture UI/audio devices, or alter RTC delegates.
#import "ClapperLiveRecording.h"
#import "ClapperRecordingComposition.h"
#import "ClapperPrivacy.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <string.h>
#import <stdint.h>

@protocol PCAgoraCanvas <NSObject>
@property(nonatomic, readonly) NSUInteger uid;
@property(nonatomic, readonly) UIView *view;
@end
@protocol PCAgoraConnection <NSObject>
@property(nonatomic, readonly) NSString *channelId;
@end
@protocol PCAgoraRecordInfo <NSObject>
@property(nonatomic) NSUInteger uid;
@property(nonatomic, copy) NSString *channelId;
@property(nonatomic) NSInteger type;
@end
@protocol PCAgoraRecordConfig <NSObject>
@property(nonatomic, copy) NSString *storagePath;
@property(nonatomic) NSInteger containerFormat, streamType;
@property(nonatomic) NSUInteger maxDurationMs, recorderInfoUpdateInterval;
@end
@protocol PCAgoraRecorder <NSObject>
- (int)setMediaRecorderDelegate:(id)delegate;
- (int)enableMainQueueDispatch:(BOOL)enabled;
- (int)startRecording:(id)configuration;
- (int)stopRecording;
@end
@protocol PCAgoraEngine <NSObject>
- (id<PCAgoraRecorder>)createMediaRecorder:(id)info;
- (int)destroyMediaRecorder:(id)recorder;
@end

static BOOL PCAgoraScope(void) { return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]; }
static BOOL PCAgoraExact(id object, const char *name) {
    return object != nil && strcmp(class_getName(object_getClass(object)), name) == 0;
}
static BOOL PCAgoraSignature(Method method, const char *result, NSArray<NSString *> *arguments) {
    if (method == NULL || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char type[96] = {0}; method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    for (unsigned int index = 0; index < arguments.count + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        const char *expected = index == 0 ? "@" : index == 1 ? ":" : arguments[index - 2].UTF8String;
        if (strcmp(type, expected) != 0) return NO;
    }
    return YES;
}
static BOOL PCAgoraHas(id object, SEL selector, const char *result, NSArray<NSString *> *arguments) {
    return object != nil && PCAgoraSignature(class_getInstanceMethod(object_getClass(object), selector), result, arguments);
}
static BOOL PCAgoraRoom(id object) {
    // A native remote canvas can be hosted by either generation of Live UI.
    // Keep the actual SDK, channel, UID and view association checks unchanged.
    return PCAgoraExact(object, "Clapper.TRLiveRoomViewController") || PCAgoraExact(object, "_TtC7Clapper24TRLiveRoomViewController") ||
        PCAgoraExact(object, "Clapper.TRVideoLiveRoomController") || PCAgoraExact(object, "_TtC7Clapper25TRVideoLiveRoomController");
}
static CGFloat PCAgoraArea(UIView *view, BOOL continuing) {
    if (!NSThread.isMainThread || view == nil || view.window == nil) return 0;
    // A cover window or application deactivation does not change received media.
    // New recordings still require the active/key Live; continuity keeps every
    // source, hierarchy, bounds and actual visibility check below.
    if (!continuing && (!view.window.isKeyWindow ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive)) return 0;
    UIWindow *window = view.window;
    CGRect visible = CGRectIntersection([view convertRect:view.bounds toView:window], window.bounds);
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01) return 0;
        if (ancestor.clipsToBounds) visible = CGRectIntersection(visible, [ancestor convertRect:ancestor.bounds toView:window]);
    }
    UIViewController *room = nil;
    UIResponder *responder = view;
    for (NSUInteger depth = 0; responder != nil && depth < 64; depth++, responder = responder.nextResponder) {
        if (PCAgoraRoom(responder)) { room = (id)responder; break; }
    }
    if (room == nil || room.viewIfLoaded.window != window || room.isBeingDismissed || room.isMovingFromParentViewController ||
        ![view isDescendantOfView:room.viewIfLoaded] || CGRectIsEmpty(visible) || CGRectIsNull(visible)) return 0;
    for (UIViewController *ancestor = room; ancestor != nil; ancestor = ancestor.parentViewController) {
        if (ancestor.presentedViewController != nil) return 0;
    }
    return visible.size.width * visible.size.height;
}

@interface PCAgoraPlaybackState : NSObject
@property(nonatomic) NSInteger desiredPlayback, desiredMixing;
@property(nonatomic) BOOL playbackOwned, mixingOwned, lastMuteOK;
@end
@implementation PCAgoraPlaybackState
- (instancetype)init {
    if ((self = [super init])) { _desiredPlayback = 100; _desiredMixing = 100; _lastMuteOK = YES; }
    return self;
}
@end
static NSMapTable *PCAgoraPlaybackStates;
static NSRecursiveLock *PCAgoraPlaybackLock;
static BOOL PCAgoraPlaybackMasked, PCAgoraPlaybackInstalled;
static int (*PCAgoraOriginalPlaybackVolume)(id, SEL, NSInteger);
static int (*PCAgoraOriginalMixingVolume)(id, SEL, NSInteger);
static void PCAgoraObserveAudioEngine(id engine);

@class PCAgoraRecordingBackend, PCAgoraRecordingGroup;
@interface PCAgoraChannelState : NSObject
@property(nonatomic, weak) id engine;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *channels;
@property(nonatomic, strong) NSMutableArray<PCAgoraRecordingBackend *> *backends;
@end
@implementation PCAgoraChannelState
- (instancetype)init { if ((self = [super init])) { _channels = [NSMutableDictionary new]; _backends = [NSMutableArray new]; } return self; }
@end
@interface PCAgoraOwnership : NSObject
@property(nonatomic, weak) id recorder;
@property(nonatomic, weak) PCAgoraRecordingBackend *owner;
@property(nonatomic) BOOL external;
@end
@implementation PCAgoraOwnership @end
static NSMapTable *PCAgoraStates, *PCAgoraOwners;
static NSRecursiveLock *PCAgoraOwnerLock;
static NSMutableArray *PCAgoraObservers;
static __thread void *PCAgoraCreatingOwner;
static BOOL PCAgoraInstalled, PCAgoraFactoryInstalled;
typedef void (^PCAgoraJoinSuccess)(NSString *, NSUInteger, NSInteger);
static int (*PCAgoraOriginalSDKJoin)(id, SEL, id, id, NSUInteger, id, PCAgoraJoinSuccess);
static int (*PCAgoraOriginalSDKJoinEx)(id, SEL, id, id, id, id, PCAgoraJoinSuccess);
static int (*PCAgoraOriginalSDKLeave)(id, SEL, id);
static int (*PCAgoraOriginalSDKLeaveEx)(id, SEL, id, id);
static int (*PCAgoraOriginalSetup)(id, SEL, id);
static int (*PCAgoraOriginalSetupEx)(id, SEL, id, id);
static id (*PCAgoraOriginalCreate)(id, SEL, id);
static int (*PCAgoraOriginalDestroy)(id, SEL, id);
static void (*PCAgoraOriginalJoin)(id, SEL, id, id, NSUInteger, NSInteger);
static void (*PCAgoraOriginalLeave)(id, SEL, id, id);
static void (*PCAgoraOriginalOffline)(id, SEL, id, NSUInteger, NSUInteger);

static void PCAgoraInitialize(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        PCAgoraStates = [NSMapTable weakToStrongObjectsMapTable];
        PCAgoraOwners = [NSMapTable weakToStrongObjectsMapTable];
        PCAgoraOwnerLock = [NSRecursiveLock new];
        PCAgoraPlaybackStates = [NSMapTable weakToStrongObjectsMapTable];
        PCAgoraPlaybackLock = [NSRecursiveLock new];
    });
}
static PCAgoraPlaybackState *PCAgoraPlayback(id engine) {
    PCAgoraPlaybackState *state = [PCAgoraPlaybackStates objectForKey:engine];
    if (state == nil) { state = [PCAgoraPlaybackState new]; [PCAgoraPlaybackStates setObject:state forKey:engine]; }
    return state;
}
static void PCAgoraReportMuteResult(PCAgoraPlaybackState *state, BOOL success) {
    if (!success && state.lastMuteOK) dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:PCClapperPrivacyAudioStatusChanged object:nil];
    });
    state.lastMuteOK = success;
}
static BOOL PCAgoraApplyMaskToEngine(id engine, BOOL masked) {
    if (!PCAgoraExact(engine, "AgoraRtcEngineKit") || !PCAgoraPlaybackInstalled) return NO;
    [PCAgoraPlaybackLock lock];
    PCAgoraPlaybackState *state = PCAgoraPlayback(engine);
    BOOL success = YES;
    if (masked) {
        // Playout-only gain. The recorder and received subscriptions are untouched.
        int playback = PCAgoraOriginalPlaybackVolume(engine, sel_registerName("adjustPlaybackSignalVolume:"), 0);
        if (playback == 0) state.playbackOwned = YES; else success = NO;
        int mixing = PCAgoraOriginalMixingVolume(engine, sel_registerName("adjustAudioMixingPlayoutVolume:"), 0);
        if (mixing == 0) state.mixingOwned = YES;
        else {
            // The mixing API can be unavailable when no local file is playing.
            SEL getter = sel_registerName("getAudioMixingPlayoutVolume");
            if (PCAgoraHas(engine, getter, "i", @[]) && ((int (*)(id, SEL))objc_msgSend)(engine, getter) >= 0) success = NO;
        }
        PCAgoraReportMuteResult(state, success);
    } else {
        if (state.playbackOwned) {
            int result = PCAgoraOriginalPlaybackVolume(engine, sel_registerName("adjustPlaybackSignalVolume:"), state.desiredPlayback);
            if (result == 0) state.playbackOwned = NO; else success = NO;
        }
        if (state.mixingOwned) {
            int result = PCAgoraOriginalMixingVolume(engine, sel_registerName("adjustAudioMixingPlayoutVolume:"), state.desiredMixing);
            if (result == 0) state.mixingOwned = NO; else success = NO;
        }
    }
    [PCAgoraPlaybackLock unlock];
    return success;
}
BOOL PCSetAgoraLocalPlaybackMasked(BOOL masked) {
    if (!PCAgoraScope() || !NSThread.isMainThread) return NO;
    PCAgoraInitialize();
    [PCAgoraPlaybackLock lock]; PCAgoraPlaybackMasked = masked;
    NSMutableSet *engines = [NSMutableSet setWithArray:PCAgoraPlaybackStates.keyEnumerator.allObjects];
    [engines addObjectsFromArray:PCAgoraStates.keyEnumerator.allObjects];
    [PCAgoraPlaybackLock unlock];
    BOOL success = YES;
    for (id engine in engines) if (!PCAgoraApplyMaskToEngine(engine, masked)) success = NO;
    return success;
}
static void PCAgoraObserveAudioEngine(id engine) {
    if (!PCAgoraExact(engine, "AgoraRtcEngineKit")) return;
    PCAgoraInitialize();
    [PCAgoraPlaybackLock lock]; PCAgoraPlayback(engine); BOOL masked = PCAgoraPlaybackMasked; [PCAgoraPlaybackLock unlock];
    if (masked) PCAgoraApplyMaskToEngine(engine, YES);
}
static int PCAgoraAppPlaybackVolume(id engine, SEL selector, NSInteger volume) {
    [PCAgoraPlaybackLock lock]; PCAgoraPlaybackState *state = PCAgoraPlayback(engine);
    BOOL override = PCAgoraPlaybackMasked && volume >= 0 && volume <= 400;
    int result = PCAgoraOriginalPlaybackVolume(engine, selector, override ? 0 : volume);
    if (result == 0 && volume >= 0 && volume <= 400) { state.desiredPlayback = volume; state.playbackOwned = override; }
    if (override) PCAgoraReportMuteResult(state, result == 0);
    [PCAgoraPlaybackLock unlock]; return result;
}
static int PCAgoraAppMixingVolume(id engine, SEL selector, NSInteger volume) {
    [PCAgoraPlaybackLock lock]; PCAgoraPlaybackState *state = PCAgoraPlayback(engine);
    BOOL override = PCAgoraPlaybackMasked && volume >= 0 && volume <= 100;
    int result = PCAgoraOriginalMixingVolume(engine, selector, override ? 0 : volume);
    if (result == 0 && volume >= 0 && volume <= 100) { state.desiredMixing = volume; state.mixingOwned = override; }
    if (override) PCAgoraReportMuteResult(state, result == 0);
    [PCAgoraPlaybackLock unlock]; return result;
}
static NSArray *PCAgoraKey(NSString *channel, NSUInteger uid) { return channel.length > 0 && uid > 0 ? @[channel, @(uid)] : nil; }
static NSArray *PCAgoraInfoKey(id info) {
    if (!PCAgoraExact(info, "AgoraRecorderStreamInfo") || !PCAgoraHas(info, @selector(uid), "Q", @[]) ||
        !PCAgoraHas(info, @selector(channelId), "@", @[])) return nil;
    NSString *channel = [(id<PCAgoraRecordInfo>)info channelId];
    return [channel isKindOfClass:NSString.class] ? PCAgoraKey(channel, [(id<PCAgoraRecordInfo>)info uid]) : nil;
}
static NSMutableDictionary *PCAgoraOwnerships(id engine, BOOL create) {
    NSMutableDictionary *dictionary = [PCAgoraOwners objectForKey:engine];
    if (dictionary == nil && create) { dictionary = [NSMutableDictionary new]; [PCAgoraOwners setObject:dictionary forKey:engine]; }
    return dictionary;
}
static BOOL PCAgoraOwns(id engine, NSArray *key, id recorder, PCAgoraRecordingBackend *owner) {
    [PCAgoraOwnerLock lock]; PCAgoraOwnership *binding = PCAgoraOwnerships(engine, NO)[key];
    BOOL matches = binding != nil && !binding.external && binding.owner == owner && binding.recorder == recorder;
    [PCAgoraOwnerLock unlock]; return matches;
}
static void PCAgoraForget(id engine, NSArray *key, id recorder) {
    if (engine == nil || key == nil) return;
    [PCAgoraOwnerLock lock]; NSMutableDictionary *dictionary = PCAgoraOwnerships(engine, NO);
    PCAgoraOwnership *binding = dictionary[key];
    if (binding.recorder == recorder) [dictionary removeObjectForKey:key];
    [PCAgoraOwnerLock unlock];
}

@interface PCAgoraRecordingBackend : NSObject <PCLiveRecordingBackend>
@property(nonatomic) PCLiveRecordingVideoMode recordingVideoMode;
@property(nonatomic, weak) id<PCAgoraEngine> engine;
@property(nonatomic, weak) id<PCAgoraCanvas> canvas;
@property(nonatomic, weak) UIView *videoView;
@property(nonatomic, weak) PCAgoraChannelState *channelState;
@property(nonatomic, copy) NSString *channel;
@property(nonatomic) NSUInteger uid;
@property(nonatomic) BOOL explicitChannel, bound, active, starting, started, stopping;
@property(nonatomic) NSInteger pendingState, pendingReason;
@property(nonatomic) NSUInteger generation;
@property(nonatomic, strong) id<PCAgoraRecorder> recorder;
@property(nonatomic, strong) PCAgoraRecordingGroup *group;
@property(nonatomic, copy) void (^completion)(NSError *error);
- (void)invalidateSource;
- (void)externalFactoryWillReplace;
- (void)finish:(NSError *)error;
- (BOOL)startSingleToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error;
- (void)stopIndividual;
- (CGFloat)sourceVideoAreaAllowingInactive:(BOOL)continuing;
@end
@interface PCAgoraRecordingGroup : NSObject
@property(nonatomic, weak) PCAgoraRecordingBackend *owner;
@property(nonatomic, strong) NSArray<PCAgoraRecordingBackend *> *members;
@property(nonatomic, strong) NSArray<NSValue *> *windowRects, *unitRects;
@property(nonatomic, strong) NSMutableArray<NSURL *> *clips;
@property(nonatomic, strong) NSMutableIndexSet *startedIndices, *completedIndices;
@property(nonatomic, strong) NSURL *directory, *destination;
@property(nonatomic) CGSize outputSize;
@property(nonatomic) BOOL stopping, finished, assembling;
@property(nonatomic) NSUInteger generation;
@property(nonatomic, strong) NSError *failure;
@property(nonatomic, copy) void (^completion)(NSError *);
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error;
- (void)stop;
- (void)sourceChanged;
@end
static NSArray<PCAgoraRecordingBackend *> *PCAgoraVisibleBackends(BOOL continuing);

@implementation PCAgoraRecordingBackend
- (CGFloat)visibleVideoArea {
    return [self sourceVideoAreaAllowingInactive:self.active || self.group != nil || PCClapperPrivacyIsMasked()];
}
- (CGFloat)sourceVideoAreaAllowingInactive:(BOOL)continuing {
    if (!PCAgoraScope() || !NSThread.isMainThread || !self.bound || self.engine == nil || self.canvas == nil ||
        self.channel.length == 0 || self.uid == 0 || self.uid > UINT32_MAX ||
        self.channelState.channels[self.channel] == nil || self.channelState.channels[self.channel].unsignedIntegerValue == self.uid ||
        (!self.explicitChannel && self.channelState.channels.count != 1) ||
        self.canvas.uid != self.uid || self.canvas.view != self.videoView) return 0;
    return PCAgoraArea(self.videoView, continuing);
}
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    if (self.recordingVideoMode == PCLiveRecordingVideoModeAllVisible) {
        if (!NSThread.isMainThread || !PCAgoraScope() || self.group != nil || self.active) return NO;
        PCAgoraRecordingGroup *group = [PCAgoraRecordingGroup new]; group.owner = self;
        return [group startToURL:url completion:completion error:error];
    }
    return [self startSingleToURL:url completion:completion error:error];
}
- (BOOL)startSingleToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    @synchronized(self) {
        if (!NSThread.isMainThread || !PCAgoraScope() || self.active || self.starting || !PCAgoraFactoryInstalled ||
            [self visibleVideoArea] <= 0 || !url.isFileURL || ![url.pathExtension.lowercaseString isEqualToString:@"mp4"]) {
            if (error != NULL) *error = PCLiveRecordingError(410, @"No hay un vídeo Agora compatible en el live visible."); return NO;
        }
        Class infoClass = NSClassFromString(@"AgoraRecorderStreamInfo"), configClass = NSClassFromString(@"AgoraMediaRecorderConfiguration");
        id<PCAgoraRecordInfo> info = [infoClass new]; id<PCAgoraRecordConfig> config = [configClass new];
        if (!PCAgoraExact(info, "AgoraRecorderStreamInfo") || !PCAgoraExact(config, "AgoraMediaRecorderConfiguration") ||
            !PCAgoraHas(info, @selector(setUid:), "v", @[@"Q"]) || !PCAgoraHas(info, @selector(setChannelId:), "v", @[@"@"]) ||
            !PCAgoraHas(info, @selector(setType:), "v", @[@"q"]) || !PCAgoraHas(config, @selector(setStoragePath:), "v", @[@"@"]) ||
            !PCAgoraHas(config, @selector(setContainerFormat:), "v", @[@"q"]) || !PCAgoraHas(config, @selector(setStreamType:), "v", @[@"q"]) ||
            !PCAgoraHas(config, @selector(setMaxDurationMs:), "v", @[@"Q"]) ||
            !PCAgoraHas(config, @selector(setRecorderInfoUpdateInterval:), "v", @[@"Q"])) {
            if (error != NULL) *error = PCLiveRecordingError(411, @"Esta versión de Agora no permite iniciar la grabación nativa."); return NO;
        }
        NSArray *key = PCAgoraKey(self.channel, self.uid);
        [PCAgoraOwnerLock lock]; PCAgoraOwnership *prior = PCAgoraOwnerships(self.engine, NO)[key];
        BOOL occupied = prior != nil && (prior.recorder != nil || prior.owner != nil);
        [PCAgoraOwnerLock unlock];
        if (occupied) { if (error != NULL) *error = PCLiveRecordingError(412, @"La app ya está usando el grabador de este live."); return NO; }
        info.uid = self.uid; info.channelId = self.channel; info.type = 0; // public RTC stream type
        config.storagePath = url.path; config.containerFormat = 1; config.streamType = 3; // MP4, audio + video
        config.maxDurationMs = 24 * 60 * 60 * 1000; config.recorderInfoUpdateInterval = 1000;
        self.starting = YES; self.started = NO; self.stopping = NO; self.pendingState = 0; self.pendingReason = 0;
        void *previous = PCAgoraCreatingOwner; PCAgoraCreatingOwner = (__bridge void *)self;
        id<PCAgoraRecorder> recorder = [self.engine createMediaRecorder:info];
        PCAgoraCreatingOwner = previous;
        if (!PCAgoraExact(recorder, "AgoraMediaRecorder") || !PCAgoraOwns(self.engine, key, recorder, self) ||
            !PCAgoraHas(recorder, @selector(setMediaRecorderDelegate:), "i", @[@"@"]) ||
            !PCAgoraHas(recorder, @selector(enableMainQueueDispatch:), "i", @[@"B"]) ||
            !PCAgoraHas(recorder, @selector(startRecording:), "i", @[@"@"]) || !PCAgoraHas(recorder, @selector(stopRecording), "i", @[])) {
            self.starting = NO;
            if (recorder != nil && PCAgoraOwns(self.engine, key, recorder, self)) [self.engine destroyMediaRecorder:recorder];
            if (error != NULL) *error = PCLiveRecordingError(413, @"Agora no pudo crear un grabador independiente para este live."); return NO;
        }
        self.recorder = recorder;
        int delegateResult = [recorder setMediaRecorderDelegate:self];
        int queueResult = delegateResult == 0 ? [recorder enableMainQueueDispatch:YES] : delegateResult;
        int result = queueResult == 0 ? [recorder startRecording:config] : queueResult;
        self.starting = NO;
        if (result != 0) {
            [recorder stopRecording]; [recorder setMediaRecorderDelegate:nil]; [self.engine destroyMediaRecorder:recorder];
            self.recorder = nil;
            if (error != NULL) *error = PCLiveRecordingError(414, [NSString stringWithFormat:@"Agora rechazó la grabación del vídeo recibido (%d).", result]);
            return NO;
        }
        self.active = YES; self.completion = completion; NSUInteger generation = ++self.generation;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @synchronized(self) {
                if (self.active && self.generation == generation && !self.started) {
                    [self.recorder stopRecording];
                    [self finish:PCLiveRecordingError(415, @"Agora no confirmó una transmisión grabable de audio y vídeo.")];
                }
            }
        });
        return YES;
    }
}
- (void)finish:(NSError *)error {
    @synchronized(self) {
        if (!self.active) return;
        self.active = NO; self.starting = NO; self.generation++;
        id<PCAgoraRecorder> recorder = self.recorder; self.recorder = nil;
        NSArray *key = PCAgoraKey(self.channel, self.uid);
        if (recorder != nil && PCAgoraOwns(self.engine, key, recorder, self)) {
            [recorder setMediaRecorderDelegate:nil];
            int released = [self.engine destroyMediaRecorder:recorder];
            if (released != 0 && error == nil) error = PCLiveRecordingError(416, @"Agora no confirmó el cierre del archivo grabado.");
            PCAgoraForget(self.engine, key, recorder);
        }
        void (^completion)(NSError *) = self.completion; self.completion = nil;
        if (completion != nil) dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    }
}
- (void)stop {
    if (self.group != nil) { [self.group stop]; return; }
    [self stopIndividual];
}
- (void)stopIndividual {
    @synchronized(self) {
        if (!self.active || self.stopping) return;
        self.stopping = YES; NSUInteger generation = self.generation;
        int result = [self.recorder stopRecording];
        if (result != 0) { [self finish:PCLiveRecordingError(417, [NSString stringWithFormat:@"Agora no pudo detener la grabación (%d).", result])]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @synchronized(self) {
                if (self.active && self.generation == generation) [self finish:PCLiveRecordingError(418, @"Agora no confirmó el cierre normal de la grabación.")];
            }
        });
    }
}
- (void)invalidateSource {
    self.bound = NO;
    if (self.group != nil) [self.group sourceChanged];
    else if (self.active) PCStopLiveRecordingForSourceChange(self);
}
- (void)externalFactoryWillReplace {
    // Exceptional ownership cleanup precedes an app factory call for the SAME
    // pair. Never destroy after that call has installed a new app-owned recorder.
    @synchronized(self) {
        if (!self.active || !PCAgoraOwns(self.engine, PCAgoraKey(self.channel, self.uid), self.recorder, self)) return;
        [self.recorder stopRecording];
        [self finish:PCLiveRecordingError(419, @"La app empezó a usar el grabador de este live. Se cerró esta grabación.")];
    }
}
- (void)mediaRecorder:(id)recorder stateDidChanged:(NSString *)channel uid:(NSUInteger)uid state:(NSInteger)state reason:(NSInteger)reason {
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized(self) {
            if (recorder != self.recorder || uid != self.uid || ![channel isEqualToString:self.channel]) return;
            if (state == 2) self.started = YES;
            if (!self.active) return;
            if (state == -1 || reason != 0) {
                [self.recorder stopRecording];
                [self finish:PCLiveRecordingError(420, [NSString stringWithFormat:@"Agora terminó la grabación (estado %ld, motivo %ld).", (long)state, (long)reason])];
            } else if (state == 3) {
                [self finish:self.started ? nil : PCLiveRecordingError(421, @"No se recibió un vídeo con audio para grabar.")];
            }
        }
    });
}
- (void)mediaRecorder:(id)recorder informationDidUpdated:(NSString *)channel uid:(NSUInteger)uid info:(id)info {
    (void)recorder; (void)channel; (void)uid; (void)info; // no filenames or metadata logged
}
@end

static NSArray<PCAgoraRecordingBackend *> *PCAgoraVisibleBackends(BOOL continuing) {
    NSMutableArray *result = [NSMutableArray new];
    for (PCAgoraChannelState *state in PCAgoraStates.objectEnumerator) {
        for (PCAgoraRecordingBackend *backend in state.backends) if ([backend sourceVideoAreaAllowingInactive:continuing || PCClapperPrivacyIsMasked()] > 0) [result addObject:backend];
    }
    return result;
}
NSUInteger PCCountAgoraLiveVideoSources(UIViewController *room) {
    if (!NSThread.isMainThread || !PCAgoraScope() || !PCAgoraRoom(room) || room.viewIfLoaded.window == nil) return 0;
    NSUInteger count = 0;
    for (PCAgoraRecordingBackend *backend in PCAgoraVisibleBackends(YES))
        if (backend.videoView.window == room.viewIfLoaded.window && [backend.videoView isDescendantOfView:room.viewIfLoaded]) count++;
    return count;
}
static CGRect PCAgoraWindowRect(UIView *view) {
    UIWindow *window = view.window;
    if (window == nil) return CGRectNull;
    CGRect rect = CGRectIntersection([view convertRect:view.bounds toView:window], window.bounds);
    for (UIView *ancestor = view.superview; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.clipsToBounds) rect = CGRectIntersection(rect, [ancestor convertRect:ancestor.bounds toView:window]);
    }
    return rect;
}
@implementation PCAgoraRecordingGroup
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    NSArray<PCAgoraRecordingBackend *> *members = PCAgoraVisibleBackends(NO);
    if (!NSThread.isMainThread || !PCAgoraScope() || !url.isFileURL || ![url.pathExtension.lowercaseString isEqualToString:@"mp4"] ||
        members.count < 1 || members.count > 16 || ![members containsObject:self.owner]) {
        if (error != NULL) *error = PCLiveRecordingError(422, @"No se pudo confirmar el conjunto de vídeos Agora visibles."); return NO;
    }
    NSMutableArray *rects = [NSMutableArray new]; CGRect unionRect = CGRectNull;
    for (PCAgoraRecordingBackend *member in members) {
        CGRect rect = PCAgoraWindowRect(member.videoView);
        if (member.active || member.group != nil || member.videoView.window != self.owner.videoView.window || CGRectIsNull(rect) || CGRectIsEmpty(rect)) {
            if (error != NULL) *error = PCLiveRecordingError(423, @"Los vídeos visibles cambiaron o ya se están grabando."); return NO;
        }
        for (PCAgoraRecordingBackend *other in members) {
            if (member != other && member.engine == other.engine && member.uid == other.uid && [member.channel isEqualToString:other.channel]) {
                if (error != NULL) *error = PCLiveRecordingError(424, @"Hay vistas duplicadas del mismo participante. Elige Vídeo principal."); return NO;
            }
        }
        [rects addObject:[NSValue valueWithCGRect:rect]]; unionRect = CGRectIsNull(unionRect) ? rect : CGRectUnion(unionRect, rect);
    }
    NSMutableArray *units = [NSMutableArray new];
    for (NSValue *value in rects) {
        CGRect rect = value.CGRectValue;
        [units addObject:[NSValue valueWithCGRect:CGRectMake((rect.origin.x - unionRect.origin.x) / unionRect.size.width,
            (rect.origin.y - unionRect.origin.y) / unionRect.size.height, rect.size.width / unionRect.size.width, rect.size.height / unionRect.size.height)]];
    }
    CGFloat scale = MIN(2, 1920 / MAX(unionRect.size.width, unionRect.size.height));
    self.outputSize = CGSizeMake(MAX(2, floor(unionRect.size.width * scale / 2) * 2), MAX(2, floor(unionRect.size.height * scale / 2) * 2));
    self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[@"PlayCoverLiveRecording-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&directoryError]) {
        if (error != NULL) *error = PCLiveRecordingError(425, @"No se pudo preparar el almacenamiento temporal de los vídeos."); return NO;
    }
    self.members = members; self.windowRects = rects; self.unitRects = units; self.destination = url; self.completion = completion;
    self.clips = [NSMutableArray new]; self.startedIndices = [NSMutableIndexSet new]; self.completedIndices = [NSMutableIndexSet new];
    for (PCAgoraRecordingBackend *member in members) member.group = self;
    for (NSUInteger index = 0; index < members.count; index++) {
        NSURL *part = [self.directory URLByAppendingPathComponent:[NSString stringWithFormat:@"part-%lu.mp4", (unsigned long)index]];
        [self.clips addObject:part]; NSError *partError = nil;
        BOOL started = [members[index] startSingleToURL:part completion:^(NSError *failure) { [self partFinished:index error:failure]; } error:&partError];
        if (!started) {
            self.failure = partError ?: PCLiveRecordingError(426, @"Agora no pudo grabar uno de los participantes visibles.");
            if (self.startedIndices.count == 0) {
                for (PCAgoraRecordingBackend *member in members) member.group = nil;
                [NSFileManager.defaultManager removeItemAtURL:self.directory error:NULL]; self.completion = nil; self.finished = YES;
                if (error != NULL) *error = self.failure; return NO;
            }
            [self stop]; return YES; // already-started files must close before final completion
        }
        [self.startedIndices addIndex:index];
    }
    [self monitor:++self.generation]; return YES;
}
- (void)monitor:(NSUInteger)generation {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.finished || self.stopping || self.generation != generation) return;
        NSArray *visible = PCAgoraVisibleBackends(YES);
        BOOL unchanged = visible.count == self.members.count;
        for (NSUInteger index = 0; unchanged && index < self.members.count; index++) {
            PCAgoraRecordingBackend *member = self.members[index];
            CGRect before = self.windowRects[index].CGRectValue, now = PCAgoraWindowRect(member.videoView);
            unchanged = [visible containsObject:member] && !CGRectIsNull(now) &&
                fabs(before.origin.x - now.origin.x) <= 1 && fabs(before.origin.y - now.origin.y) <= 1 &&
                fabs(before.size.width - now.size.width) <= 1 && fabs(before.size.height - now.size.height) <= 1;
        }
        if (!unchanged) [self sourceChanged]; else [self monitor:generation];
    });
}
- (void)sourceChanged {
    if (self.stopping || self.finished) return;
    PCStopLiveRecordingForSourceChange(self.owner);
}
- (void)stop {
    if (self.stopping || self.finished) return;
    self.stopping = YES; self.generation++;
    [self.startedIndices enumerateIndexesUsingBlock:^(NSUInteger index, __unused BOOL *stop) {
        if (![self.completedIndices containsIndex:index]) [self.members[index] stopIndividual];
    }];
}
- (void)partFinished:(NSUInteger)index error:(NSError *)error {
    if (self.finished || [self.completedIndices containsIndex:index] || ![self.startedIndices containsIndex:index]) return;
    [self.completedIndices addIndex:index];
    if (error != nil && self.failure == nil) self.failure = error;
    if (!self.stopping) [self stop];
    if (self.completedIndices.count != self.startedIndices.count || self.assembling) return;
    self.assembling = YES;
    if (self.failure != nil) { [self finishGroup:self.failure]; return; }
    PCComposeRecordedLiveClips(self.clips, self.unitRects, self.outputSize, self.destination, ^(NSError *failure) { [self finishGroup:failure]; });
}
- (void)finishGroup:(NSError *)error {
    if (self.finished) return;
    self.finished = YES; self.generation++;
    for (PCAgoraRecordingBackend *member in self.members) if (member.group == self) member.group = nil;
    [NSFileManager.defaultManager removeItemAtURL:self.directory error:NULL];
    void (^completion)(NSError *) = self.completion; self.completion = nil;
    if (completion != nil) completion(error); // native part completions and composer completion are on main
}
@end

static PCAgoraChannelState *PCAgoraState(id engine, BOOL create) {
    PCAgoraChannelState *state = [PCAgoraStates objectForKey:engine];
    if (state == nil && create) { state = [PCAgoraChannelState new]; state.engine = engine; [PCAgoraStates setObject:state forKey:engine]; }
    return state;
}
static void PCAgoraObserveJoin(id engine, NSString *channel, NSUInteger localUID) {
    if (!PCAgoraExact(engine, "AgoraRtcEngineKit") || ![channel isKindOfClass:NSString.class] ||
        channel.length == 0 || [channel lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >= 64) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        PCAgoraObserveAudioEngine(engine);
        PCAgoraChannelState *state = PCAgoraState(engine, YES);
        state.channels[channel] = @(localUID);
        if (state.channels.count > 1) {
            for (PCAgoraRecordingBackend *backend in state.backends) if (!backend.explicitChannel && backend.active) PCStopLiveRecordingForSourceChange(backend);
        }
        if (state.channels.count == 1) {
            for (PCAgoraRecordingBackend *backend in state.backends) if (!backend.explicitChannel && backend.bound && backend.channel.length == 0) backend.channel = channel;
        }
    });
}
static void PCAgoraObserveCanvas(id engine, id canvas, NSString *explicitChannel) {
    if (!PCAgoraExact(engine, "AgoraRtcEngineKit") || !PCAgoraExact(canvas, "AgoraRtcVideoCanvas") ||
        !PCAgoraHas(canvas, @selector(uid), "Q", @[]) || !PCAgoraHas(canvas, @selector(view), "@", @[])) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        PCAgoraObserveAudioEngine(engine);
        PCAgoraChannelState *state = PCAgoraState(engine, YES);
        NSUInteger uid = [(id<PCAgoraCanvas>)canvas uid]; UIView *view = [(id<PCAgoraCanvas>)canvas view];
        if (view != nil && ![view isKindOfClass:UIView.class]) return;
        NSString *channel = explicitChannel.length > 0 ? explicitChannel : state.channels.count == 1 ? state.channels.allKeys.firstObject : nil;
        for (PCAgoraRecordingBackend *backend in state.backends) {
            if (backend.canvas == canvas || (backend.videoView != nil && backend.videoView == view)) {
                if (backend.uid == uid && backend.videoView == view && (backend.channel == channel || [backend.channel isEqualToString:channel]) && view != nil) {
                    backend.canvas = canvas; backend.bound = YES; return;
                }
                [backend invalidateSource];
            }
        }
        if (uid == 0 || uid > UINT32_MAX || view == nil) return;
        PCAgoraRecordingBackend *backend = [PCAgoraRecordingBackend new];
        backend.engine = engine; backend.canvas = canvas; backend.videoView = view; backend.channelState = state;
        backend.uid = uid; backend.channel = channel; backend.explicitChannel = explicitChannel.length > 0; backend.bound = YES;
        [state.backends addObject:backend]; PCRegisterLiveRecordingBackend(backend);
    });
}
static void PCAgoraObserveLeave(id engine) {
    dispatch_async(dispatch_get_main_queue(), ^{
        PCAgoraChannelState *state = PCAgoraState(engine, NO);
        [state.channels removeAllObjects];
        for (PCAgoraRecordingBackend *backend in state.backends) [backend invalidateSource];
    });
}
static int PCAgoraSDKJoin(id engine, SEL selector, id token, id channel, NSUInteger uid, id options, PCAgoraJoinSuccess success) {
    // A newly created engine must already be silent when its join starts.
    // Public playout gain is valid before joining; no subscription is changed.
    PCAgoraObserveAudioEngine(engine);
    if (success == nil) {
        int result = PCAgoraOriginalSDKJoin(engine, selector, token, channel, uid, options, nil);
        if (result == 0) PCAgoraObserveAudioEngine(engine); return result;
    }
    __weak id weakEngine = engine;
    PCAgoraJoinSuccess observed = ^(NSString *joinedChannel, NSUInteger joinedUID, NSInteger elapsed) {
        success(joinedChannel, joinedUID, elapsed); // preserve the app's completion before observation
        PCAgoraObserveJoin(weakEngine, joinedChannel, joinedUID);
    };
    int result = PCAgoraOriginalSDKJoin(engine, selector, token, channel, uid, options, observed);
    if (result == 0) PCAgoraObserveAudioEngine(engine); return result;
}
static int PCAgoraSDKJoinEx(id engine, SEL selector, id token, id connection, id delegate, id options, PCAgoraJoinSuccess success) {
    PCAgoraObserveAudioEngine(engine);
    if (success == nil) {
        int result = PCAgoraOriginalSDKJoinEx(engine, selector, token, connection, delegate, options, nil);
        if (result == 0) PCAgoraObserveAudioEngine(engine); return result;
    }
    __weak id weakEngine = engine;
    PCAgoraJoinSuccess observed = ^(NSString *joinedChannel, NSUInteger joinedUID, NSInteger elapsed) {
        success(joinedChannel, joinedUID, elapsed);
        PCAgoraObserveJoin(weakEngine, joinedChannel, joinedUID);
    };
    int result = PCAgoraOriginalSDKJoinEx(engine, selector, token, connection, delegate, options, observed);
    if (result == 0) PCAgoraObserveAudioEngine(engine); return result;
}
static int PCAgoraSDKLeave(id engine, SEL selector, id callback) {
    int result = PCAgoraOriginalSDKLeave(engine, selector, callback);
    if (result == 0) PCAgoraObserveLeave(engine); return result;
}
static int PCAgoraSDKLeaveEx(id engine, SEL selector, id connection, id callback) {
    int result = PCAgoraOriginalSDKLeaveEx(engine, selector, connection, callback);
    if (result == 0) PCAgoraObserveLeave(engine); return result;
}
static int PCAgoraSetup(id engine, SEL selector, id canvas) {
    int result = PCAgoraOriginalSetup(engine, selector, canvas);
    if (result == 0) PCAgoraObserveCanvas(engine, canvas, nil); return result;
}
static int PCAgoraSetupEx(id engine, SEL selector, id canvas, id connection) {
    int result = PCAgoraOriginalSetupEx(engine, selector, canvas, connection);
    if (result == 0 && PCAgoraExact(connection, "AgoraRtcConnection") && PCAgoraHas(connection, @selector(channelId), "@", @[])) {
        NSString *channel = [(id<PCAgoraConnection>)connection channelId];
        if ([channel isKindOfClass:NSString.class]) PCAgoraObserveCanvas(engine, canvas, channel);
    }
    return result;
}
static void PCAgoraJoin(id manager, SEL selector, id engine, NSString *channel, NSUInteger uid, NSInteger elapsed) {
    PCAgoraOriginalJoin(manager, selector, engine, channel, uid, elapsed); PCAgoraObserveJoin(engine, channel, uid);
}
static void PCAgoraLeave(id manager, SEL selector, id engine, id statistics) {
    PCAgoraOriginalLeave(manager, selector, engine, statistics); PCAgoraObserveLeave(engine);
}
static void PCAgoraOffline(id manager, SEL selector, id engine, NSUInteger uid, NSUInteger reason) {
    PCAgoraOriginalOffline(manager, selector, engine, uid, reason);
    dispatch_async(dispatch_get_main_queue(), ^{
        for (PCAgoraRecordingBackend *backend in PCAgoraState(engine, NO).backends) if (backend.uid == uid) [backend invalidateSource];
    });
}
static id PCAgoraCreate(id engine, SEL selector, id info) {
    NSArray *key = PCAgoraInfoKey(info);
    PCAgoraRecordingBackend *owner = (__bridge id)PCAgoraCreatingOwner;
    if (owner == nil && key != nil) {
        [PCAgoraOwnerLock lock]; PCAgoraRecordingBackend *priorOwner = ((PCAgoraOwnership *)PCAgoraOwnerships(engine, NO)[key]).owner; [PCAgoraOwnerLock unlock];
        [priorOwner externalFactoryWillReplace];
    }
    id recorder = PCAgoraOriginalCreate(engine, selector, info);
    if (key != nil && recorder != nil) {
        [PCAgoraOwnerLock lock]; PCAgoraOwnership *binding = [PCAgoraOwnership new];
        binding.recorder = recorder; binding.owner = owner; binding.external = owner == nil;
        PCAgoraOwnerships(engine, YES)[key] = binding; [PCAgoraOwnerLock unlock];
    }
    return recorder;
}
static int PCAgoraDestroy(id engine, SEL selector, id recorder) {
    int result = PCAgoraOriginalDestroy(engine, selector, recorder);
    if (result == 0) {
        [PCAgoraOwnerLock lock]; NSMutableDictionary *dictionary = PCAgoraOwnerships(engine, NO);
        for (NSArray *key in dictionary.allKeys) if (((PCAgoraOwnership *)dictionary[key]).recorder == recorder) [dictionary removeObjectForKey:key];
        [PCAgoraOwnerLock unlock];
    }
    return result;
}
static BOOL PCAgoraInstall(Class engine, Class manager) {
    if (!PCAgoraScope() || engine == Nil || manager == Nil || strcmp(class_getName(engine), "AgoraRtcEngineKit") != 0 ||
        (strcmp(class_getName(manager), "Clapper.TRAgoraRtcManager") != 0 && strcmp(class_getName(manager), "_TtC7Clapper17TRAgoraRtcManager") != 0)) return NO;
    @synchronized(engine) {
        if (PCAgoraInstalled) return YES;
        PCAgoraInitialize();
        if (!PCAgoraPlaybackInstalled) {
            SEL playback = sel_registerName("adjustPlaybackSignalVolume:"), mixing = sel_registerName("adjustAudioMixingPlayoutVolume:");
            Method playbackMethod = class_getInstanceMethod(engine, playback), mixingMethod = class_getInstanceMethod(engine, mixing);
            if (PCAgoraSignature(playbackMethod, "i", @[@"q"]) && PCAgoraSignature(mixingMethod, "i", @[@"q"])) {
                PCAgoraOriginalPlaybackVolume = (void *)method_getImplementation(playbackMethod);
                PCAgoraOriginalMixingVolume = (void *)method_getImplementation(mixingMethod);
                class_replaceMethod(engine, playback, (IMP)PCAgoraAppPlaybackVolume, method_getTypeEncoding(playbackMethod));
                class_replaceMethod(engine, mixing, (IMP)PCAgoraAppMixingVolume, method_getTypeEncoding(mixingMethod));
                PCAgoraPlaybackInstalled = YES;
            }
        }
        SEL sdkJoinSelector = sel_registerName("joinChannelByToken:channelId:uid:mediaOptions:joinSuccess:");
        SEL sdkJoinExSelector = sel_registerName("joinChannelExByToken:connection:delegate:mediaOptions:joinSuccess:");
        SEL sdkLeaveSelector = sel_registerName("leaveChannel:"), sdkLeaveExSelector = sel_registerName("leaveChannelEx:leaveChannelBlock:");
        Method sdkJoin = class_getInstanceMethod(engine, sdkJoinSelector), sdkJoinEx = class_getInstanceMethod(engine, sdkJoinExSelector);
        Method sdkLeave = class_getInstanceMethod(engine, sdkLeaveSelector), sdkLeaveEx = class_getInstanceMethod(engine, sdkLeaveExSelector);
        Method setup = class_getInstanceMethod(engine, sel_registerName("setupRemoteVideo:"));
        Method setupEx = class_getInstanceMethod(engine, sel_registerName("setupRemoteVideoEx:connection:"));
        Method create = class_getInstanceMethod(engine, @selector(createMediaRecorder:)), destroy = class_getInstanceMethod(engine, @selector(destroyMediaRecorder:));
        Method join = class_getInstanceMethod(manager, sel_registerName("rtcEngine:didJoinChannel:withUid:elapsed:"));
        Method leave = class_getInstanceMethod(manager, sel_registerName("rtcEngine:didLeaveChannelWithStats:"));
        Method offline = class_getInstanceMethod(manager, sel_registerName("rtcEngine:didOfflineOfUid:reason:"));
        if (!PCAgoraSignature(sdkJoin, "i", @[@"@", @"@", @"Q", @"@", @"@?"]) ||
            !PCAgoraSignature(sdkJoinEx, "i", @[@"@", @"@", @"@", @"@", @"@?"]) ||
            !PCAgoraSignature(sdkLeave, "i", @[@"@?"]) || !PCAgoraSignature(sdkLeaveEx, "i", @[@"@", @"@?"]) ||
            !PCAgoraSignature(setup, "i", @[@"@"]) || !PCAgoraSignature(setupEx, "i", @[@"@", @"@"]) ||
            !PCAgoraSignature(create, "@", @[@"@"]) || !PCAgoraSignature(destroy, "i", @[@"@"]) ||
            !PCAgoraSignature(join, "v", @[@"@", @"@", @"Q", @"q"]) || !PCAgoraSignature(leave, "v", @[@"@", @"@"]) ||
            !PCAgoraSignature(offline, "v", @[@"@", @"Q", @"Q"])) return NO;
        PCAgoraOriginalSDKJoin = (void *)method_getImplementation(sdkJoin); PCAgoraOriginalSDKJoinEx = (void *)method_getImplementation(sdkJoinEx);
        PCAgoraOriginalSDKLeave = (void *)method_getImplementation(sdkLeave); PCAgoraOriginalSDKLeaveEx = (void *)method_getImplementation(sdkLeaveEx);
        class_replaceMethod(engine, sdkJoinSelector, (IMP)PCAgoraSDKJoin, method_getTypeEncoding(sdkJoin));
        class_replaceMethod(engine, sdkJoinExSelector, (IMP)PCAgoraSDKJoinEx, method_getTypeEncoding(sdkJoinEx));
        class_replaceMethod(engine, sdkLeaveSelector, (IMP)PCAgoraSDKLeave, method_getTypeEncoding(sdkLeave));
        class_replaceMethod(engine, sdkLeaveExSelector, (IMP)PCAgoraSDKLeaveEx, method_getTypeEncoding(sdkLeaveEx));
        PCAgoraOriginalSetup = (void *)method_getImplementation(setup); PCAgoraOriginalSetupEx = (void *)method_getImplementation(setupEx);
        PCAgoraOriginalCreate = (void *)method_getImplementation(create); PCAgoraOriginalDestroy = (void *)method_getImplementation(destroy);
        PCAgoraOriginalJoin = (void *)method_getImplementation(join); PCAgoraOriginalLeave = (void *)method_getImplementation(leave); PCAgoraOriginalOffline = (void *)method_getImplementation(offline);
        class_replaceMethod(engine, sel_registerName("setupRemoteVideo:"), (IMP)PCAgoraSetup, method_getTypeEncoding(setup));
        class_replaceMethod(engine, sel_registerName("setupRemoteVideoEx:connection:"), (IMP)PCAgoraSetupEx, method_getTypeEncoding(setupEx));
        class_replaceMethod(engine, @selector(createMediaRecorder:), (IMP)PCAgoraCreate, method_getTypeEncoding(create));
        class_replaceMethod(engine, @selector(destroyMediaRecorder:), (IMP)PCAgoraDestroy, method_getTypeEncoding(destroy));
        class_replaceMethod(manager, sel_registerName("rtcEngine:didJoinChannel:withUid:elapsed:"), (IMP)PCAgoraJoin, method_getTypeEncoding(join));
        class_replaceMethod(manager, sel_registerName("rtcEngine:didLeaveChannelWithStats:"), (IMP)PCAgoraLeave, method_getTypeEncoding(leave));
        class_replaceMethod(manager, sel_registerName("rtcEngine:didOfflineOfUid:reason:"), (IMP)PCAgoraOffline, method_getTypeEncoding(offline));
        PCAgoraInstalled = YES; PCAgoraFactoryInstalled = YES;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Agora native recording compatibility loaded"); return YES;
    }
}
static void PCAgoraRetry(void) {
    Class manager = NSClassFromString(@"Clapper.TRAgoraRtcManager");
    if (manager == Nil) manager = objc_getClass("_TtC7Clapper17TRAgoraRtcManager");
    PCAgoraInstall(NSClassFromString(@"AgoraRtcEngineKit"), manager);
}
@interface PCClapperAgoraRecording : NSObject @end
@implementation PCClapperAgoraRecording
+ (void)load {
#if !defined(PC_AGORA_RECORDING_TEST)
    @autoreleasepool {
        if (!PCAgoraScope()) return;
        PCAgoraInitialize(); PCAgoraObservers = [NSMutableArray new];
        for (NSString *name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification]) {
            [PCAgoraObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { PCAgoraRetry(); }]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ PCAgoraRetry(); });
    }
#endif
}
@end
