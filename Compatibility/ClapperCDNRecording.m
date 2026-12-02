// SPDX-License-Identifier: GPL-3.0-or-later
// Native recording of the Live player's already-received CDN stream. This
// adapter neither obtains playback URLs nor starts/subscribes to a stream.
#import "ClapperLiveRecording.h"
#import "ClapperPrivacy.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <math.h>
#import <string.h>
#import <stdatomic.h>
#import <stdbool.h>

typedef NS_ENUM(NSUInteger, PCCDNKind) { PCCDNLegacy, PCCDNV2 };
@class PCCDNRecordingBackend, PCCDNRecordProxy;
@interface PCCDNPlayerState : NSObject
@property(nonatomic, weak) id player;
@property(nonatomic, weak) UIView *view;
@property(nonatomic, weak) UIViewController *room;
@property(atomic, weak) id originalDelegate;
@property(nonatomic, strong) PCCDNRecordProxy *ownedProxy;
@property(nonatomic) PCCDNKind kind;
@property(atomic) BOOL delegateKnown;
@property(nonatomic) BOOL desiredMuted;
@property(atomic) BOOL externallyRecording;
@property(nonatomic) NSInteger desiredVolume;
@property(nonatomic) CGRect visibleRect;
@property(nonatomic) CGFloat area;
@end
@implementation PCCDNPlayerState
- (instancetype)init { if ((self = [super init])) _desiredVolume = 100; return self; }
@end

static NSMapTable<id, PCCDNPlayerState *> *PCCDNPlayers;
static NSRecursiveLock *PCCDNLock;
static PCCDNRecordingBackend *PCCDNBackend;
static BOOL PCCDNInstalled[2];
static atomic_bool PCCDNMasked;
static NSUInteger PCCDNDiagnostic = NSUIntegerMax;
static id (*PCCDNOriginalInit[2])(id, SEL);
static id (*PCCDNOriginalIdentifierInit)(id, SEL, id);
static void (*PCCDNOriginalLegacyView)(id, SEL, CGRect, UIView *, unsigned int);
static NSInteger (*PCCDNOriginalV2View)(id, SEL, UIView *);
static void (*PCCDNOriginalRemoveView)(id, SEL);
static int (*PCCDNOriginalLegacyPlay)(id, SEL, id, NSInteger);
static NSInteger (*PCCDNOriginalV2Play)(id, SEL, id);
static int (*PCCDNOriginalLegacyStopPlay)(id, SEL);
static NSInteger (*PCCDNOriginalV2StopPlay)(id, SEL);
static void (*PCCDNOriginalDelegate[2])(id, SEL, id);
static int (*PCCDNOriginalLegacyRecord)(id, SEL, NSInteger);
static NSInteger (*PCCDNOriginalV2Record)(id, SEL, id);
static int (*PCCDNOriginalLegacyStopRecord)(id, SEL);
static void (*PCCDNOriginalV2StopRecord)(id, SEL);
static void (*PCCDNOriginalMute)(id, SEL, BOOL);
static void (*PCCDNOriginalVolume)(id, SEL, int);
static NSInteger (*PCCDNOriginalV2Volume)(id, SEL, NSUInteger);

static BOOL PCCDNScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static BOOL PCCDNExact(id object, const char *name) {
    return object != nil && strcmp(class_getName(object_getClass(object)), name) == 0;
}
static PCCDNKind PCCDNKindForPlayer(id object) {
    for (Class kind = object_getClass(object); kind != Nil; kind = class_getSuperclass(kind))
        if (strcmp(class_getName(kind), "IXLivePlayer") == 0) return PCCDNLegacy;
    return PCCDNV2;
}
static BOOL PCCDNMethod(Method method, const char *result, NSArray<NSString *> *arguments) {
    if (method == NULL || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char type[128] = {0};
    method_getReturnType(method, type, sizeof(type)); if (strcmp(type, result) != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type)); if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type)); if (strcmp(type, ":") != 0) return NO;
    for (NSUInteger index = 0; index < arguments.count; index++) {
        method_getArgumentType(method, (unsigned int)index + 2, type, sizeof(type));
        if (strcmp(type, arguments[index].UTF8String) != 0) return NO;
    }
    return YES;
}
static BOOL PCCDNHas(id object, SEL selector, const char *result, NSArray<NSString *> *arguments) {
    return object != nil && PCCDNMethod(class_getInstanceMethod(object_getClass(object), selector), result, arguments);
}
static BOOL PCCDNRoom(id object) {
    return PCCDNExact(object, "Clapper.TRLiveRoomViewController") || PCCDNExact(object, "_TtC7Clapper24TRLiveRoomViewController") ||
        PCCDNExact(object, "Clapper.TRVideoLiveRoomController") || PCCDNExact(object, "_TtC7Clapper25TRVideoLiveRoomController");
}
static void PCCDNPrepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ PCCDNPlayers = [NSMapTable weakToStrongObjectsMapTable]; PCCDNLock = [NSRecursiveLock new]; });
}
static PCCDNPlayerState *PCCDNState(id player, PCCDNKind kind, BOOL create) {
    if (player == nil) return nil;
    PCCDNPrepare(); [PCCDNLock lock];
    PCCDNPlayerState *state = [PCCDNPlayers objectForKey:player];
    if (state == nil && create) {
        state = [PCCDNPlayerState new]; state.player = player; state.kind = kind;
        [PCCDNPlayers setObject:state forKey:player];
    }
    [PCCDNLock unlock]; return state;
}
static NSArray<PCCDNPlayerState *> *PCCDNStates(void) {
    PCCDNPrepare(); [PCCDNLock lock]; NSArray *states = PCCDNPlayers.objectEnumerator.allObjects; [PCCDNLock unlock]; return states;
}
static void PCCDNOnMain(dispatch_block_t action) {
    if (NSThread.isMainThread) action(); else dispatch_async(dispatch_get_main_queue(), action);
}
static void PCCDNMuteFailure(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (PCCDNMasked && PCClapperPrivacyIsMasked())
            [NSNotificationCenter.defaultCenter postNotificationName:PCClapperPrivacyAudioStatusChanged object:nil];
    });
}
static BOOL PCCDNApplyMute(PCCDNPlayerState *state, BOOL masked) {
    id player = state.player;
    if (player == nil) return YES;
    BOOL okay = YES;
    @try {
        if (state.kind == PCCDNLegacy) {
            PCCDNOriginalMute(player, sel_registerName("setMute:"), masked ? YES : state.desiredMuted);
            PCCDNOriginalVolume(player, sel_registerName("setVolume:"), masked ? 0 : (int)state.desiredVolume);
        } else {
            okay = PCCDNOriginalV2Volume(player, sel_registerName("setPlayoutVolume:"), masked ? 0 : (NSUInteger)state.desiredVolume) == 0;
        }
    } @catch (__unused NSException *exception) { okay = NO; }
    if (!okay && masked) PCCDNMuteFailure();
    return okay;
}
BOOL PCSetCDNLocalPlaybackMasked(BOOL masked) {
    if (!PCCDNScope()) return YES;
    if (!NSThread.isMainThread) return NO;
    PCCDNPrepare(); [PCCDNLock lock]; PCCDNMasked = masked;
    BOOL okay = YES;
    for (PCCDNPlayerState *state in PCCDNPlayers.objectEnumerator) okay = PCCDNApplyMute(state, masked) && okay;
    [PCCDNLock unlock]; return okay;
}

@interface PCCDNRecordProxy : NSObject
@property(nonatomic, weak) PCCDNRecordingBackend *backend;
@property(nonatomic, weak) PCCDNPlayerState *state;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL quarantined;
@property(nonatomic, strong) NSURL *destination;
- (void)onRecordComplete:(id)result;
- (void)onRecordProgress:(NSInteger)milliseconds;
- (void)onLocalRecordBegin:(id)player errCode:(NSInteger)error storagePath:(NSString *)path;
- (void)onLocalRecording:(id)player durationMs:(NSInteger)milliseconds storagePath:(NSString *)path;
- (void)onLocalRecordComplete:(id)player errCode:(NSInteger)error storagePath:(NSString *)path;
@end
@interface PCCDNRecordingBackend : NSObject <PCLiveRecordingBackend>
@property(nonatomic) PCLiveRecordingVideoMode recordingVideoMode;
@property(nonatomic, strong) PCCDNPlayerState *source;
@property(nonatomic, weak) UIViewController *activeRoom;
@property(nonatomic, strong) PCCDNRecordProxy *proxy;
@property(nonatomic, strong) NSURL *destination;
@property(nonatomic, strong) NSTimer *watchdog;
@property(nonatomic, copy) void (^completion)(NSError *);
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL recording, finishing, closeConfirmed;
@property(nonatomic) PCLiveRecordingVideoMode activeMode;
- (CGFloat)areaForState:(PCCDNPlayerState *)state continuing:(BOOL)continuing;
- (void)sourceChanged:(PCCDNPlayerState *)state;
- (void)externalRecordingReplaced:(PCCDNPlayerState *)state;
- (void)legacyComplete:(id)result proxy:(PCCDNRecordProxy *)proxy;
- (void)v2Began:(id)player code:(NSInteger)code path:(NSString *)path proxy:(PCCDNRecordProxy *)proxy;
- (void)v2Complete:(id)player code:(NSInteger)code path:(NSString *)path proxy:(PCCDNRecordProxy *)proxy;
@end

static NSError *PCCDNPreserveLegacyResult(id result, NSURL *destination) {
    if (!PCCDNExact(result, "IXRecordResult") || !PCCDNHas(result, sel_registerName("retCode"), "q", @[]) ||
        !PCCDNHas(result, sel_registerName("videoPath"), "@", @[]))
        return PCLiveRecordingError(519, @"El reproductor no pudo finalizar la grabación de audio y vídeo.");
    NSError *failure = ((NSInteger (*)(id, SEL))objc_msgSend)(result, sel_registerName("retCode")) == 0 ? nil :
        PCLiveRecordingError(519, @"El reproductor terminó la grabación con un error; se conservó el archivo recibido.");
    id path = ((id (*)(id, SEL))objc_msgSend)(result, sel_registerName("videoPath"));
    NSURL *source = [path isKindOfClass:NSString.class] && [path isAbsolutePath] ? [NSURL fileURLWithPath:path] : nil;
    NSNumber *regular = nil, *symlink = nil; [source getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL];
    [source getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:NULL];
    NSURL *temporary = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES].URLByResolvingSymlinksInPath.URLByStandardizingPath;
    BOOL ownTemporaryFile = source != nil && [source.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.URLByStandardizingPath.path isEqualToString:temporary.path] &&
        [source.pathExtension.lowercaseString isEqualToString:@"mp4"] && regular.boolValue && !symlink.boolValue;
    if (!ownTemporaryFile || destination == nil) return failure ?: PCLiveRecordingError(520, @"No se pudo conservar el archivo entregado por el reproductor.");
    // The menu may have cleaned an empty staging directory after a timeout.
    // Restore only its exact generated folder so a late native clip remains
    // discoverable by the normal pending-recording recovery scan.
    NSURL *parent = destination.URLByDeletingLastPathComponent;
    NSString *folder = parent.lastPathComponent;
    NSString *prefix = @"PCLiveRecording-";
    if (![NSFileManager.defaultManager fileExistsAtPath:parent.path] && [destination.lastPathComponent isEqualToString:@"recording.mp4"] &&
        [folder hasPrefix:prefix] && [[NSUUID alloc] initWithUUIDString:[folder substringFromIndex:prefix.length]] != nil)
        [NSFileManager.defaultManager createDirectoryAtURL:parent withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:NULL];
    NSError *copyFailure = nil;
    if (![NSFileManager.defaultManager copyItemAtURL:source toURL:destination error:&copyFailure]) {
        // A full disk may prevent another copy while a same-volume move to
        // persistent app storage still succeeds. A failed move keeps the SDK
        // file and never replaces an existing destination.
        NSError *moveFailure = nil;
        if ([NSFileManager.defaultManager fileExistsAtPath:destination.path] ||
            ![NSFileManager.defaultManager moveItemAtURL:source toURL:destination error:&moveFailure])
            return copyFailure ?: moveFailure ?: PCLiveRecordingError(520, @"No se pudo conservar el archivo entregado por el reproductor.");
    }
    return failure;
}
static void PCCDNReleaseQuarantine(PCCDNRecordProxy *proxy) {
    PCCDNPlayerState *state = proxy.state;
    [PCCDNLock lock];
    if (state.ownedProxy == proxy) {
        if (state.player != nil) PCCDNOriginalDelegate[state.kind](state.player,
            state.kind == PCCDNLegacy ? sel_registerName("setRecordDelegate:") : sel_registerName("setObserver:"), state.originalDelegate);
        state.ownedProxy = nil;
    }
    [PCCDNLock unlock];
}

@implementation PCCDNRecordProxy
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.state.originalDelegate respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector {
    id original = self.state.originalDelegate;
    return [original respondsToSelector:selector] ? original : [super forwardingTargetForSelector:selector];
}
// Only callbacks for this adapter's native recorder are handled here. Sending
// them to the application's recorder delegate could trigger an unwanted export.
- (void)onRecordComplete:(id)result {
    PCCDNOnMain(^{
        if (self.quarantined) { PCCDNPreserveLegacyResult(result, self.destination); PCCDNReleaseQuarantine(self); }
        else [self.backend legacyComplete:result proxy:self];
    });
}
- (void)onRecordProgress:(NSInteger)milliseconds { (void)milliseconds; }
- (void)onLocalRecordBegin:(id)player errCode:(NSInteger)code storagePath:(NSString *)path {
    PCCDNOnMain(^{ [self.backend v2Began:player code:code path:path proxy:self]; });
}
- (void)onLocalRecording:(id)player durationMs:(NSInteger)milliseconds storagePath:(NSString *)path {
    (void)player; (void)milliseconds; (void)path;
}
- (void)onLocalRecordComplete:(id)player errCode:(NSInteger)code storagePath:(NSString *)path {
    PCCDNOnMain(^{
        if (self.quarantined) {
            if (player == self.state.player && (([path isKindOfClass:NSString.class] &&
                [[NSURL fileURLWithPath:path].URLByStandardizingPath.path isEqualToString:self.destination.URLByStandardizingPath.path]) ||
                (code != 0 && (path == nil || ([path isKindOfClass:NSString.class] && path.length == 0)))))
                PCCDNReleaseQuarantine(self);
        } else [self.backend v2Complete:player code:code path:path proxy:self];
    });
}
@end

@implementation PCCDNRecordingBackend
- (CGFloat)areaForState:(PCCDNPlayerState *)state continuing:(BOOL)continuing {
    if (!NSThread.isMainThread || !PCCDNScope() || !PCCDNInstalled[state.kind]) return 0;
    id player = state.player; UIView *view = state.view; UIWindow *window = view.window;
    if (!PCCDNExact(player, state.kind == PCCDNLegacy ? "IXLivePlayer" : "V2IXLivePlayer") ||
        view == nil || window == nil || window.hidden ||
        !(state.kind == PCCDNLegacy ? ((BOOL (*)(id, SEL))objc_msgSend)(player, sel_registerName("isPlaying")) :
          ((int (*)(id, SEL))objc_msgSend)(player, sel_registerName("isPlaying")) > 0)) return 0;
    UIViewController *room = nil;
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder)
        if (PCCDNRoom(responder)) { room = (id)responder; break; }
    if (room == nil || room.viewIfLoaded.window != window || room.isBeingDismissed || room.isMovingFromParentViewController ||
        ![view isDescendantOfView:room.viewIfLoaded]) return 0;
    if ((self.recording || self.finishing) && self.source == state && room != self.activeRoom) return 0;
    BOOL preserve = continuing && self.activeRoom == room;
    if (!preserve && (!window.isKeyWindow || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        window.windowScene.activationState != UISceneActivationStateForegroundActive)) return 0;
    for (UIViewController *parent = room; parent != nil; parent = parent.parentViewController)
        if (parent.presentedViewController != nil) return 0;
    CGRect rect = CGRectIntersection([view convertRect:view.bounds toView:window], window.bounds);
    for (UIView *parent = view; parent != nil; parent = parent.superview) {
        if (parent.hidden || parent.alpha <= 0.01) return 0;
        if (parent.clipsToBounds) rect = CGRectIntersection(rect, [parent convertRect:parent.bounds toView:window]);
    }
    if (CGRectIsEmpty(rect) || CGRectIsNull(rect) || !isfinite(rect.size.width) || !isfinite(rect.size.height)) return 0;
    state.room = room; state.visibleRect = rect;
    return rect.size.width * rect.size.height;
}
- (CGFloat)visibleVideoArea {
    if (!NSThread.isMainThread || !PCCDNScope()) return 0;
    NSArray *states = PCCDNStates();
    CGFloat largest = 0; NSUInteger bound = 0, playing = 0, visible = 0, external = 0;
    for (PCCDNPlayerState *state in states) {
        if (state.view != nil) bound++;
        id player = state.player;
        if (player != nil && (state.kind == PCCDNLegacy ? ((BOOL (*)(id, SEL))objc_msgSend)(player, sel_registerName("isPlaying")) :
                ((int (*)(id, SEL))objc_msgSend)(player, sel_registerName("isPlaying")) > 0)) playing++;
        state.area = [self areaForState:state continuing:self.recording || self.finishing];
        if (state.area > 0) visible++;
        if (state.externallyRecording) external++;
        else if (state.ownedProxy == nil || state.ownedProxy == self.proxy) largest = MAX(largest, state.area);
    }
    NSUInteger signature = MIN(states.count, 255UL) | (MIN(bound, 255UL) << 8) | (MIN(playing, 255UL) << 16) |
        (MIN(visible, 255UL) << 24) | (MIN(external, 255UL) << 32);
    if (signature != PCCDNDiagnostic) {
        PCCDNDiagnostic = signature;
        os_log(OS_LOG_DEFAULT, "[PlayCover] CDN recording sources players=%{public}lu bound=%{public}lu playing=%{public}lu visible=%{public}lu external=%{public}lu",
            (unsigned long)states.count, (unsigned long)bound, (unsigned long)playing, (unsigned long)visible, (unsigned long)external);
    }
    return largest;
}
- (BOOL)ownsProxy:(PCCDNRecordProxy *)proxy {
    return proxy != nil && self.proxy == proxy && proxy.generation == self.generation && self.source == proxy.state;
}
- (void)restoreDelegate {
    PCCDNPlayerState *state = self.source;
    [PCCDNLock lock];
    if (state.player != nil && self.proxy != nil)
        PCCDNOriginalDelegate[state.kind](state.player, state.kind == PCCDNLegacy ? sel_registerName("setRecordDelegate:") : sel_registerName("setObserver:"), state.originalDelegate);
    state.ownedProxy = nil;
    [PCCDNLock unlock];
}
- (void)finish:(NSError *)error {
    if (!self.recording && !self.finishing) return;
    [self.watchdog invalidate]; self.watchdog = nil;
    if (self.finishing && !self.closeConfirmed && self.source.player != nil && !self.source.externallyRecording) {
        // Keep a forwarding observer until native close really arrives. A late
        // callback for our clip must not reach the application's album/export
        // delegate or be mistaken for a later recording.
        self.proxy.quarantined = YES; self.proxy.destination = self.destination; self.proxy.backend = nil;
    } else [self restoreDelegate];
    void (^completion)(NSError *) = self.completion;
    self.completion = nil; self.proxy = nil; self.source = nil; self.activeRoom = nil; self.destination = nil;
    self.recording = NO; self.finishing = NO; self.generation++;
    if (completion != nil) dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
}
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    if (!NSThread.isMainThread || !PCCDNScope() || self.recording || self.finishing || !url.isFileURL ||
        ![url.pathExtension.lowercaseString isEqualToString:@"mp4"]) return NO;
    [self visibleVideoArea];
    PCCDNPlayerState *chosen = nil;
    NSArray<PCCDNPlayerState *> *states = PCCDNStates();
    for (PCCDNPlayerState *candidate in states)
        if (!candidate.externallyRecording && candidate.ownedProxy == nil && candidate.area > 0 &&
            (chosen == nil || candidate.area > chosen.area)) chosen = candidate;
    if (chosen == nil) { if (error != NULL) *error = PCLiveRecordingError(510, @"Todavía no hay una transmisión CDN grabable en el live visible."); return NO; }
    if (self.recordingVideoMode != PCLiveRecordingVideoModePrimary && self.recordingVideoMode != PCLiveRecordingVideoModeAllVisible) return NO;
    NSUInteger visible = 0;
    for (PCCDNPlayerState *candidate in states)
        if (candidate.area > 0 && candidate.room == chosen.room) visible++;
    if (self.recordingVideoMode == PCLiveRecordingVideoModeAllVisible &&
        (visible > 1 || PCCountTencentLiveVideoSources(chosen.room) > 0 || PCCountAgoraLiveVideoSources(chosen.room) > 0)) {
        if (error != NULL) *error = PCLiveRecordingError(511, @"Este live combina varias fuentes de vídeo. Selecciona Vídeo principal para grabar su transmisión con audio."); return NO;
    }
    if (chosen.kind == PCCDNLegacy) {
        [PCCDNLock lock];
        chosen.originalDelegate = ((id (*)(id, SEL))objc_msgSend)(chosen.player, sel_registerName("recordDelegate")); chosen.delegateKnown = YES;
        [PCCDNLock unlock];
    }
    if (!chosen.delegateKnown) { if (error != NULL) *error = PCLiveRecordingError(512, @"No se pudo preservar el observador original de este reproductor."); return NO; }
    id config = nil;
    if (chosen.kind == PCCDNV2) {
        config = [NSClassFromString(@"V2IXLiveLocalRecordingParams") new];
        if (!PCCDNExact(config, "V2IXLiveLocalRecordingParams") || !PCCDNHas(config, sel_registerName("setFilePath:"), "v", @[@"@"]) ||
            !PCCDNHas(config, sel_registerName("setRecordMode:"), "v", @[@"Q"]) || !PCCDNHas(config, sel_registerName("setInterval:"), "v", @[@"i"])) {
            if (error != NULL) *error = PCLiveRecordingError(513, @"Este reproductor no ofrece una configuración de grabación compatible."); return NO;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(config, sel_registerName("setFilePath:"), url.path);
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(config, sel_registerName("setRecordMode:"), 0); // Both audio and video.
        ((void (*)(id, SEL, int))objc_msgSend)(config, sel_registerName("setInterval:"), -1);
    }
    self.source = chosen; self.activeRoom = chosen.room; self.activeMode = self.recordingVideoMode;
    self.destination = url; self.completion = completion;
    self.recording = YES; self.finishing = NO; self.closeConfirmed = NO; NSUInteger generation = ++self.generation;
    PCCDNRecordProxy *proxy = [PCCDNRecordProxy new]; proxy.backend = self; proxy.state = chosen; proxy.generation = generation; self.proxy = proxy;
    [PCCDNLock lock]; chosen.ownedProxy = proxy; [PCCDNLock unlock];
    PCCDNOriginalDelegate[chosen.kind](chosen.player, chosen.kind == PCCDNLegacy ? sel_registerName("setRecordDelegate:") : sel_registerName("setObserver:"), proxy);
    NSInteger result = chosen.kind == PCCDNLegacy ? PCCDNOriginalLegacyRecord(chosen.player, sel_registerName("startRecord:"), 0) :
        PCCDNOriginalV2Record(chosen.player, sel_registerName("startLocalRecording:"), config);
    if (result != 0) {
        [self restoreDelegate]; self.source = nil; self.activeRoom = nil; self.proxy = nil; self.destination = nil; self.completion = nil; self.recording = NO; self.generation++;
        if (error != NULL) *error = PCLiveRecordingError(514, [NSString stringWithFormat:@"El reproductor rechazó la grabación recibida (%ld).", (long)result]); return NO;
    }
    if (!self.recording || self.generation != generation) return YES;
    __weak PCCDNRecordingBackend *weakSelf = self;
    self.watchdog = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *timer) {
        PCCDNRecordingBackend *backend = weakSelf;
        if (!backend.recording) return;
        BOOL valid = [backend areaForState:backend.source continuing:YES] > 0;
        if (backend.activeMode == PCLiveRecordingVideoModeAllVisible) {
            NSUInteger count = 0;
            for (PCCDNPlayerState *candidate in PCCDNStates())
                if ([backend areaForState:candidate continuing:YES] > 0 && candidate.room == backend.activeRoom) count++;
            if (count != 1 || PCCountTencentLiveVideoSources(backend.activeRoom) > 0 || PCCountAgoraLiveVideoSources(backend.activeRoom) > 0) valid = NO;
        }
        if (!valid) PCStopLiveRecordingForSourceChange(backend);
    }];
    return YES;
}
- (void)stop {
    if (!NSThread.isMainThread) { PCCDNOnMain(^{ [self stop]; }); return; }
    if (!self.recording || self.finishing) return;
    self.recording = NO; self.finishing = YES; [self.watchdog invalidate]; self.watchdog = nil;
    PCCDNPlayerState *state = self.source; NSUInteger generation = self.generation;
    if (state.player == nil || state.externallyRecording) { [self finish:PCLiveRecordingError(515, @"La fuente cambió antes de cerrar la grabación.")]; return; }
    if (state.kind == PCCDNLegacy) {
        int result = PCCDNOriginalLegacyStopRecord(state.player, sel_registerName("stopRecord"));
        if (result != 0) [self finish:PCLiveRecordingError(516, @"El reproductor no confirmó el cierre de la grabación.")];
    } else PCCDNOriginalV2StopRecord(state.player, sel_registerName("stopLocalRecording"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.finishing && self.generation == generation) [self finish:PCLiveRecordingError(517, @"El reproductor no entregó el archivo de la grabación.")];
    });
}
- (void)sourceChanged:(PCCDNPlayerState *)state {
    if (self.source == state && self.recording) PCStopLiveRecordingForSourceChange(self);
}
- (void)externalRecordingReplaced:(PCCDNPlayerState *)state {
    if (self.source == state && (self.recording || self.finishing))
        [self finish:PCLiveRecordingError(518, @"La aplicación tomó el grabador nativo de esta transmisión.")];
}
- (void)legacyComplete:(id)result proxy:(PCCDNRecordProxy *)proxy {
    if (![self ownsProxy:proxy]) return;
    self.closeConfirmed = YES;
    [self finish:PCCDNPreserveLegacyResult(result, self.destination)];
}
- (BOOL)v2PathMatches:(NSString *)path player:(id)player {
    return player == self.source.player && [path isKindOfClass:NSString.class] && path.isAbsolutePath &&
        [[NSURL fileURLWithPath:path].URLByStandardizingPath.path isEqualToString:self.destination.URLByStandardizingPath.path];
}
- (void)v2Began:(id)player code:(NSInteger)code path:(NSString *)path proxy:(PCCDNRecordProxy *)proxy {
    BOOL noErrorPath = path == nil || ([path isKindOfClass:NSString.class] && path.length == 0);
    if ([self ownsProxy:proxy] && player == self.source.player && ([self v2PathMatches:path player:player] || noErrorPath) && code != 0) {
        if (self.recording) {
            self.recording = NO; self.finishing = YES;
            PCCDNOriginalV2StopRecord(self.source.player, sel_registerName("stopLocalRecording"));
        }
        [self finish:PCLiveRecordingError(521, @"El reproductor no pudo iniciar el archivo de audio y vídeo.")];
    }
}
- (void)v2Complete:(id)player code:(NSInteger)code path:(NSString *)path proxy:(PCCDNRecordProxy *)proxy {
    BOOL failedWithoutPath = code != 0 && player == self.source.player &&
        (path == nil || ([path isKindOfClass:NSString.class] && path.length == 0));
    if ([self ownsProxy:proxy] && ([self v2PathMatches:path player:player] || failedWithoutPath)) {
        self.closeConfirmed = YES;
        [self finish:code == 0 ? nil : PCLiveRecordingError(522, @"El reproductor no pudo entregar la grabación de audio y vídeo.")];
    }
}
@end

static id PCCDNInit(id player, SEL selector) {
    PCCDNKind kind = PCCDNKindForPlayer(player);
    id result = PCCDNOriginalInit[kind](player, selector);
    PCCDNPlayerState *state = PCCDNState(result, kind, YES);
    [PCCDNLock lock]; if (!state.delegateKnown) state.delegateKnown = YES;
    if (PCCDNMasked) PCCDNApplyMute(state, YES); [PCCDNLock unlock]; return result;
}
static id PCCDNIdentifierInit(id player, SEL selector, id identifier) {
    id result = PCCDNOriginalIdentifierInit(player, selector, identifier);
    PCCDNPlayerState *state = PCCDNState(result, PCCDNLegacy, YES);
    [PCCDNLock lock]; state.delegateKnown = YES; if (PCCDNMasked) PCCDNApplyMute(state, YES); [PCCDNLock unlock]; return result;
}
static void PCCDNBind(id player, PCCDNKind kind, UIView *view) {
    PCCDNPlayerState *state = PCCDNState(player, kind, YES);
    PCCDNOnMain(^{
        UIView *container = [view isKindOfClass:UIView.class] ? view : nil;
        if (state.view != container) { [PCCDNBackend sourceChanged:state]; state.view = container; state.room = nil; }
    });
}
static void PCCDNLegacyView(id player, SEL selector, CGRect frame, UIView *view, unsigned int index) {
    PCCDNOriginalLegacyView(player, selector, frame, view, index); PCCDNBind(player, PCCDNLegacy, view);
}
static NSInteger PCCDNV2View(id player, SEL selector, UIView *view) {
    NSInteger result = PCCDNOriginalV2View(player, selector, view); if (result == 0) PCCDNBind(player, PCCDNV2, view); return result;
}
static void PCCDNRemoveView(id player, SEL selector) { PCCDNBind(player, PCCDNLegacy, nil); PCCDNOriginalRemoveView(player, selector); }
static void PCCDNWillPlay(id player, PCCDNKind kind) {
    PCCDNPlayerState *state = PCCDNState(player, kind, YES);
    PCCDNOnMain(^{ [PCCDNBackend sourceChanged:state]; });
    [PCCDNLock lock]; if (PCCDNMasked) PCCDNApplyMute(state, YES); [PCCDNLock unlock];
}
static int PCCDNLegacyPlay(id player, SEL selector, id opaque, NSInteger type) {
    PCCDNWillPlay(player, PCCDNLegacy); int result = PCCDNOriginalLegacyPlay(player, selector, opaque, type);
    os_log(OS_LOG_DEFAULT, "[PlayCover] CDN playback start kind=0 code=%{public}d", result);
    [PCCDNLock lock]; if (PCCDNMasked) PCCDNApplyMute(PCCDNState(player, PCCDNLegacy, YES), YES); [PCCDNLock unlock]; return result;
}
static NSInteger PCCDNV2Play(id player, SEL selector, id opaque) {
    PCCDNWillPlay(player, PCCDNV2); NSInteger result = PCCDNOriginalV2Play(player, selector, opaque);
    os_log(OS_LOG_DEFAULT, "[PlayCover] CDN playback start kind=1 code=%{public}ld", (long)result);
    [PCCDNLock lock]; if (PCCDNMasked) PCCDNApplyMute(PCCDNState(player, PCCDNV2, YES), YES); [PCCDNLock unlock]; return result;
}
static int PCCDNLegacyStopPlay(id player, SEL selector) {
    PCCDNOnMain(^{ [PCCDNBackend sourceChanged:PCCDNState(player, PCCDNLegacy, NO)]; }); return PCCDNOriginalLegacyStopPlay(player, selector);
}
static NSInteger PCCDNV2StopPlay(id player, SEL selector) {
    PCCDNOnMain(^{ [PCCDNBackend sourceChanged:PCCDNState(player, PCCDNV2, NO)]; }); return PCCDNOriginalV2StopPlay(player, selector);
}
static void PCCDNDelegate(id player, SEL selector, id delegate) {
    PCCDNKind kind = PCCDNKindForPlayer(player);
    PCCDNPlayerState *state = PCCDNState(player, kind, YES);
    [PCCDNLock lock];
    if (delegate != state.ownedProxy || delegate == nil) { state.originalDelegate = delegate; state.delegateKnown = YES; }
    id effective = state.ownedProxy ?: delegate;
    PCCDNOriginalDelegate[kind](player, selector, effective); [PCCDNLock unlock];
}
static int PCCDNLegacyRecord(id player, SEL selector, NSInteger type) {
    int result = PCCDNOriginalLegacyRecord(player, selector, type);
    if (result == 0) { PCCDNPlayerState *state = PCCDNState(player, PCCDNLegacy, YES); state.externallyRecording = YES;
        PCCDNOnMain(^{ if (state.ownedProxy.quarantined) PCCDNReleaseQuarantine(state.ownedProxy); [PCCDNBackend externalRecordingReplaced:state]; }); }
    return result;
}
static NSInteger PCCDNV2Record(id player, SEL selector, id config) {
    NSInteger result = PCCDNOriginalV2Record(player, selector, config);
    if (result == 0) { PCCDNPlayerState *state = PCCDNState(player, PCCDNV2, YES); state.externallyRecording = YES;
        PCCDNOnMain(^{ if (state.ownedProxy.quarantined) PCCDNReleaseQuarantine(state.ownedProxy); [PCCDNBackend externalRecordingReplaced:state]; }); }
    return result;
}
static int PCCDNLegacyStopRecord(id player, SEL selector) {
    int result = PCCDNOriginalLegacyStopRecord(player, selector);
    if (result == 0) PCCDNState(player, PCCDNLegacy, YES).externallyRecording = NO;
    return result;
}
static void PCCDNV2StopRecord(id player, SEL selector) {
    PCCDNOriginalV2StopRecord(player, selector); PCCDNState(player, PCCDNV2, YES).externallyRecording = NO;
}
static void PCCDNMute(id player, SEL selector, BOOL mute) {
    PCCDNPlayerState *state = PCCDNState(player, PCCDNLegacy, YES);
    [PCCDNLock lock]; state.desiredMuted = mute; PCCDNOriginalMute(player, selector, PCCDNMasked ? YES : mute); [PCCDNLock unlock];
}
static void PCCDNVolume(id player, SEL selector, int volume) {
    PCCDNPlayerState *state = PCCDNState(player, PCCDNLegacy, YES);
    [PCCDNLock lock]; if (volume >= 0 && volume <= 100) state.desiredVolume = volume;
    PCCDNOriginalVolume(player, selector, PCCDNMasked && volume >= 0 && volume <= 100 ? 0 : volume); [PCCDNLock unlock];
}
static NSInteger PCCDNV2Volume(id player, SEL selector, NSUInteger volume) {
    PCCDNPlayerState *state = PCCDNState(player, PCCDNV2, YES);
    [PCCDNLock lock]; NSInteger result = PCCDNOriginalV2Volume(player, selector, PCCDNMasked && volume <= 100 ? 0 : volume);
    if (result == 0 && volume <= 100) state.desiredVolume = (NSInteger)volume;
    if (result != 0 && PCCDNMasked && volume <= 100) PCCDNMuteFailure(); [PCCDNLock unlock]; return result;
}

static BOOL PCCDNInstallKind(PCCDNKind kind) {
    if (!PCCDNScope()) return NO;
    if (PCCDNInstalled[kind]) return YES;
    Class target = NSClassFromString(kind == PCCDNLegacy ? @"IXLivePlayer" : @"V2IXLivePlayer");
    if (target == Nil) return NO;
    NSArray<NSString *> *names = kind == PCCDNLegacy ? @[@"init", @"setupVideoWidget:containView:insertIndex:", @"removeVideoWidget", @"startLivePlay:type:", @"stopPlay", @"setRecordDelegate:", @"startRecord:", @"stopRecord", @"setMute:", @"setVolume:"] :
        @[@"init", @"setRenderView:", @"startLivePlay:", @"stopPlay", @"setObserver:", @"startLocalRecording:", @"stopLocalRecording", @"setPlayoutVolume:"];
    NSArray<NSArray<NSString *> *> *arguments = kind == PCCDNLegacy ? @[@[], @[@(@encode(CGRect)), @"@", @"I"], @[], @[@"@", @"q"], @[], @[@"@"], @[@"q"], @[], @[@"B"], @[@"i"]] :
        @[@[], @[@"@"], @[@"@"], @[], @[@"@"], @[@"@"], @[], @[@"Q"]];
    const char *legacyResults[] = {"@", "v", "v", "i", "i", "v", "i", "i", "v", "v"};
    const char *v2Results[] = {"@", "q", "q", "q", "v", "q", "v", "q"};
    IMP legacyHooks[] = {(IMP)PCCDNInit, (IMP)PCCDNLegacyView, (IMP)PCCDNRemoveView, (IMP)PCCDNLegacyPlay, (IMP)PCCDNLegacyStopPlay,
        (IMP)PCCDNDelegate, (IMP)PCCDNLegacyRecord, (IMP)PCCDNLegacyStopRecord, (IMP)PCCDNMute, (IMP)PCCDNVolume};
    IMP v2Hooks[] = {(IMP)PCCDNInit, (IMP)PCCDNV2View, (IMP)PCCDNV2Play, (IMP)PCCDNV2StopPlay, (IMP)PCCDNDelegate,
        (IMP)PCCDNV2Record, (IMP)PCCDNV2StopRecord, (IMP)PCCDNV2Volume};
    Method methods[10] = {0};
    for (NSUInteger index = 0; index < names.count; index++) {
        methods[index] = class_getInstanceMethod(target, NSSelectorFromString(names[index]));
        if (!PCCDNMethod(methods[index], kind == PCCDNLegacy ? legacyResults[index] : v2Results[index], arguments[index])) return NO;
    }
    if (!PCCDNMethod(class_getInstanceMethod(target, sel_registerName("isPlaying")), kind == PCCDNLegacy ? "B" : "i", @[]) ||
        (kind == PCCDNLegacy && !PCCDNMethod(class_getInstanceMethod(target, sel_registerName("recordDelegate")), "@", @[]))) return NO;
    PCCDNOriginalInit[kind] = (void *)method_getImplementation(methods[0]);
    if (kind == PCCDNLegacy) {
        PCCDNOriginalLegacyView = (void *)method_getImplementation(methods[1]); PCCDNOriginalRemoveView = (void *)method_getImplementation(methods[2]);
        PCCDNOriginalLegacyPlay = (void *)method_getImplementation(methods[3]); PCCDNOriginalLegacyStopPlay = (void *)method_getImplementation(methods[4]);
        PCCDNOriginalDelegate[kind] = (void *)method_getImplementation(methods[5]); PCCDNOriginalLegacyRecord = (void *)method_getImplementation(methods[6]);
        PCCDNOriginalLegacyStopRecord = (void *)method_getImplementation(methods[7]); PCCDNOriginalMute = (void *)method_getImplementation(methods[8]); PCCDNOriginalVolume = (void *)method_getImplementation(methods[9]);
    } else {
        PCCDNOriginalV2View = (void *)method_getImplementation(methods[1]); PCCDNOriginalV2Play = (void *)method_getImplementation(methods[2]);
        PCCDNOriginalV2StopPlay = (void *)method_getImplementation(methods[3]); PCCDNOriginalDelegate[kind] = (void *)method_getImplementation(methods[4]);
        PCCDNOriginalV2Record = (void *)method_getImplementation(methods[5]); PCCDNOriginalV2StopRecord = (void *)method_getImplementation(methods[6]); PCCDNOriginalV2Volume = (void *)method_getImplementation(methods[7]);
    }
    for (NSUInteger index = 0; index < names.count; index++)
        class_replaceMethod(target, NSSelectorFromString(names[index]), kind == PCCDNLegacy ? legacyHooks[index] : v2Hooks[index], method_getTypeEncoding(methods[index]));
    if (kind == PCCDNLegacy) {
        Method identifier = class_getInstanceMethod(target, sel_registerName("initByIdentifier:"));
        if (PCCDNMethod(identifier, "@", @[@"@"])) {
            PCCDNOriginalIdentifierInit = (void *)method_getImplementation(identifier);
            class_replaceMethod(target, sel_registerName("initByIdentifier:"), (IMP)PCCDNIdentifierInit, method_getTypeEncoding(identifier));
        }
    }
    PCCDNInstalled[kind] = YES; return YES;
}
static void PCCDNInstall(void) {
    if (!PCCDNScope()) return;
    PCCDNPrepare(); BOOL legacy = PCCDNInstallKind(PCCDNLegacy), v2 = PCCDNInstallKind(PCCDNV2);
    if ((legacy || v2) && PCCDNBackend == nil) { PCCDNBackend = [PCCDNRecordingBackend new]; PCRegisterLiveRecordingBackend(PCCDNBackend); }
}
@interface PCClapperCDNRecording : NSObject @end
@implementation PCClapperCDNRecording
+ (void)load {
#if !defined(PC_CDN_RECORDING_TEST)
    @autoreleasepool { PCCDNInstall(); }
#endif
}
@end
