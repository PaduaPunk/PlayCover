// SPDX-License-Identifier: GPL-3.0-or-later
// These are per-player speaker controls. They never alter media sources,
// subscriptions, audio sessions, microphone capture, or recording inputs.
#import "ClapperPrivacy.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

@interface PCPrivacyPlaybackState : NSObject
@property(nonatomic) BOOL desiredMuted;
@property(nonatomic) float desiredVolume;
@property(nonatomic) BOOL suppressed;
@property(nonatomic) BOOL failed;
@property(nonatomic) NSUInteger forwarding;
@end
@implementation PCPrivacyPlaybackState @end

static NSRecursiveLock *PCPlaybackLock;
static NSMapTable<AVPlayer *, PCPrivacyPlaybackState *> *PCVideoPlayers;
static NSMapTable<AVAudioPlayer *, PCPrivacyPlaybackState *> *PCAudioPlayers;
static void (*PCPlaybackOriginalMuted)(AVPlayer *, SEL, BOOL);
static void (*PCPlaybackOriginalVolume)(AVAudioPlayer *, SEL, float);
static void (*PCPlaybackOriginalFade)(AVAudioPlayer *, SEL, float, NSTimeInterval);

static BOOL PCPlaybackScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static void PCPlaybackPrepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        PCPlaybackLock = [NSRecursiveLock new];
        PCVideoPlayers = [NSMapTable weakToStrongObjectsMapTable];
        PCAudioPlayers = [NSMapTable weakToStrongObjectsMapTable];
    });
}
static void PCPlaybackResult(PCPrivacyPlaybackState *state, BOOL success) {
    if (!success && !state.failed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (PCClapperPrivacyIsMasked())
                [NSNotificationCenter.defaultCenter postNotificationName:PCClapperPrivacyAudioStatusChanged object:nil];
        });
    }
    state.failed = !success;
}
// Callers hold the recursive lock. Direct original setters avoid mistaking our
// temporary output gain for a new volume/mute requested by the application.
static BOOL PCPlaybackApplyVideo(AVPlayer *player, PCPrivacyPlaybackState *state, BOOL masked) {
    if (!masked && !state.suppressed) return YES;
    BOOL success = NO;
    state.forwarding++;
    @try {
        PCPlaybackOriginalMuted(player, @selector(setMuted:), masked ? YES : state.desiredMuted);
        success = player.muted == (masked ? YES : state.desiredMuted);
        if (success) state.suppressed = masked;
    } @catch (__unused NSException *exception) {
        // A failed local-output operation must never stop the media pipeline.
    } @finally { state.forwarding--; }
    PCPlaybackResult(state, success);
    return success;
}
static BOOL PCPlaybackApplyAudio(AVAudioPlayer *player, PCPrivacyPlaybackState *state, BOOL masked) {
    if (!masked && !state.suppressed) return YES;
    BOOL success = NO;
    state.forwarding++;
    @try {
        // An immediate fade also cancels any previously scheduled audible fade.
        if (masked) PCPlaybackOriginalFade(player, @selector(setVolume:fadeDuration:), 0, 0);
        else PCPlaybackOriginalVolume(player, @selector(setVolume:), state.desiredVolume);
        success = player.volume == (masked ? 0 : state.desiredVolume);
        if (success) state.suppressed = masked;
    } @catch (__unused NSException *exception) {
    } @finally { state.forwarding--; }
    PCPlaybackResult(state, success);
    return success;
}
static PCPrivacyPlaybackState *PCPlaybackVideoState(AVPlayer *player) {
    PCPrivacyPlaybackState *state = [PCVideoPlayers objectForKey:player];
    if (state == nil) {
        state = [PCPrivacyPlaybackState new];
        state.desiredMuted = player.muted;
        [PCVideoPlayers setObject:state forKey:player];
    }
    return state;
}
static PCPrivacyPlaybackState *PCPlaybackAudioState(AVAudioPlayer *player) {
    PCPrivacyPlaybackState *state = [PCAudioPlayers objectForKey:player];
    if (state == nil) {
        state = [PCPrivacyPlaybackState new];
        state.desiredVolume = player.volume;
        [PCAudioPlayers setObject:state forKey:player];
    }
    return state;
}
static void PCPlaybackTrackVideo(AVPlayer *player) {
    if (player == nil || !PCPlaybackScope()) return;
    PCPlaybackPrepare();
    [PCPlaybackLock lock];
    @try { PCPlaybackApplyVideo(player, PCPlaybackVideoState(player), PCClapperPrivacyIsMasked()); }
    @finally { [PCPlaybackLock unlock]; }
}
static void PCPlaybackTrackAudio(AVAudioPlayer *player) {
    if (player == nil || !PCPlaybackScope()) return;
    PCPlaybackPrepare();
    [PCPlaybackLock lock];
    @try { PCPlaybackApplyAudio(player, PCPlaybackAudioState(player), PCClapperPrivacyIsMasked()); }
    @finally { [PCPlaybackLock unlock]; }
}

@interface AVPlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyPlayer;
- (instancetype)initPCPrivacyWithURL:(NSURL *)url;
- (instancetype)initPCPrivacyWithPlayerItem:(AVPlayerItem *)item;
- (void)pcPrivacySetMuted:(BOOL)muted;
- (void)pcPrivacyPlay;
- (void)pcPrivacyPlayImmediatelyAtRate:(float)rate;
- (void)pcPrivacySetRate:(float)rate;
- (void)pcPrivacySetRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime;
@end
@implementation AVPlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyPlayer {
    self = [self initPCPrivacyPlayer]; PCPlaybackTrackVideo(self); return self;
}
- (instancetype)initPCPrivacyWithURL:(NSURL *)url {
    self = [self initPCPrivacyWithURL:url]; PCPlaybackTrackVideo(self); return self;
}
- (instancetype)initPCPrivacyWithPlayerItem:(AVPlayerItem *)item {
    self = [self initPCPrivacyWithPlayerItem:item]; PCPlaybackTrackVideo(self); return self;
}
- (void)pcPrivacySetMuted:(BOOL)muted {
    if (!PCPlaybackScope()) { [self pcPrivacySetMuted:muted]; return; }
    [PCPlaybackLock lock];
    @try {
        PCPrivacyPlaybackState *state = PCPlaybackVideoState(self);
        if (state.forwarding) { [self pcPrivacySetMuted:muted]; return; }
        state.desiredMuted = muted;
        BOOL masked = PCClapperPrivacyIsMasked();
        state.forwarding++;
        @try { [self pcPrivacySetMuted:masked ? YES : muted]; }
        @finally { state.forwarding--; }
        state.suppressed = masked;
        if (masked) PCPlaybackResult(state, self.muted);
    } @finally { [PCPlaybackLock unlock]; }
}
- (void)pcPrivacyPlay { PCPlaybackTrackVideo(self); [self pcPrivacyPlay]; }
- (void)pcPrivacyPlayImmediatelyAtRate:(float)rate {
    PCPlaybackTrackVideo(self); [self pcPrivacyPlayImmediatelyAtRate:rate];
}
- (void)pcPrivacySetRate:(float)rate { PCPlaybackTrackVideo(self); [self pcPrivacySetRate:rate]; }
- (void)pcPrivacySetRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime {
    PCPlaybackTrackVideo(self); [self pcPrivacySetRate:rate time:time atHostTime:hostTime];
}
@end

@interface AVQueuePlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyWithItems:(NSArray<AVPlayerItem *> *)items;
@end
@implementation AVQueuePlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyWithItems:(NSArray<AVPlayerItem *> *)items {
    self = [self initPCPrivacyWithItems:items]; PCPlaybackTrackVideo(self); return self;
}
@end

@interface AVAudioPlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (instancetype)initPCPrivacyWithData:(NSData *)data error:(NSError **)error;
- (instancetype)initPCPrivacyWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)hint error:(NSError **)error;
- (instancetype)initPCPrivacyWithData:(NSData *)data fileTypeHint:(NSString *)hint error:(NSError **)error;
- (void)pcPrivacySetVolume:(float)volume;
- (void)pcPrivacySetVolume:(float)volume fadeDuration:(NSTimeInterval)duration;
- (BOOL)pcPrivacyPlay;
- (BOOL)pcPrivacyPlayAtTime:(NSTimeInterval)time;
@end
@implementation AVAudioPlayer (PCPrivacyPlayback)
- (instancetype)initPCPrivacyWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    self = [self initPCPrivacyWithContentsOfURL:url error:error]; PCPlaybackTrackAudio(self); return self;
}
- (instancetype)initPCPrivacyWithData:(NSData *)data error:(NSError **)error {
    self = [self initPCPrivacyWithData:data error:error]; PCPlaybackTrackAudio(self); return self;
}
- (instancetype)initPCPrivacyWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)hint error:(NSError **)error {
    self = [self initPCPrivacyWithContentsOfURL:url fileTypeHint:hint error:error]; PCPlaybackTrackAudio(self); return self;
}
- (instancetype)initPCPrivacyWithData:(NSData *)data fileTypeHint:(NSString *)hint error:(NSError **)error {
    self = [self initPCPrivacyWithData:data fileTypeHint:hint error:error]; PCPlaybackTrackAudio(self); return self;
}
- (void)pcPrivacySetVolume:(float)volume {
    if (!PCPlaybackScope()) { [self pcPrivacySetVolume:volume]; return; }
    [PCPlaybackLock lock];
    @try {
        PCPrivacyPlaybackState *state = PCPlaybackAudioState(self);
        if (state.forwarding) { [self pcPrivacySetVolume:volume]; return; }
        state.desiredVolume = volume;
        BOOL masked = PCClapperPrivacyIsMasked();
        state.forwarding++;
        @try { [self pcPrivacySetVolume:masked ? 0 : volume]; }
        @finally { state.forwarding--; }
        state.suppressed = masked;
        if (masked) PCPlaybackResult(state, self.volume == 0);
    } @finally { [PCPlaybackLock unlock]; }
}
- (void)pcPrivacySetVolume:(float)volume fadeDuration:(NSTimeInterval)duration {
    if (!PCPlaybackScope()) { [self pcPrivacySetVolume:volume fadeDuration:duration]; return; }
    [PCPlaybackLock lock];
    @try {
        PCPrivacyPlaybackState *state = PCPlaybackAudioState(self);
        if (state.forwarding) { [self pcPrivacySetVolume:volume fadeDuration:duration]; return; }
        state.desiredVolume = volume;
        BOOL masked = PCClapperPrivacyIsMasked();
        state.forwarding++;
        @try { [self pcPrivacySetVolume:masked ? 0 : volume fadeDuration:masked ? 0 : duration]; }
        @finally { state.forwarding--; }
        state.suppressed = masked;
        if (masked) PCPlaybackResult(state, self.volume == 0);
    } @finally { [PCPlaybackLock unlock]; }
}
- (BOOL)pcPrivacyPlay { PCPlaybackTrackAudio(self); return [self pcPrivacyPlay]; }
- (BOOL)pcPrivacyPlayAtTime:(NSTimeInterval)time {
    PCPlaybackTrackAudio(self); return [self pcPrivacyPlayAtTime:time];
}
@end

static BOOL PCPlaybackExchange(Class cls, SEL originalSelector, SEL hookSelector) {
    Method original = class_getInstanceMethod(cls, originalSelector);
    Method hook = class_getInstanceMethod(cls, hookSelector);
    if (original == NULL || hook == NULL) return NO;
    // Do not replace an implementation inherited from NSObject or another SDK.
    if (class_addMethod(cls, originalSelector, method_getImplementation(hook), method_getTypeEncoding(hook)))
        class_replaceMethod(cls, hookSelector, method_getImplementation(original), method_getTypeEncoding(original));
    else method_exchangeImplementations(original, hook);
    return YES;
}
static BOOL PCPlaybackInstalled;
static void PCPlaybackInstall(void) {
    if (!PCPlaybackScope() || PCPlaybackInstalled) return;
    PCPlaybackPrepare();
    PCPlaybackOriginalMuted = (void *)class_getMethodImplementation(AVPlayer.class, @selector(setMuted:));
    PCPlaybackOriginalVolume = (void *)class_getMethodImplementation(AVAudioPlayer.class, @selector(setVolume:));
    PCPlaybackOriginalFade = (void *)class_getMethodImplementation(AVAudioPlayer.class, @selector(setVolume:fadeDuration:));
    BOOL okay = YES;
#define PC_EXCHANGE(cls, original, hook) okay = PCPlaybackExchange(cls.class, @selector(original), @selector(hook)) && okay
    PC_EXCHANGE(AVPlayer, init, initPCPrivacyPlayer);
    PC_EXCHANGE(AVPlayer, initWithURL:, initPCPrivacyWithURL:);
    PC_EXCHANGE(AVPlayer, initWithPlayerItem:, initPCPrivacyWithPlayerItem:);
    PC_EXCHANGE(AVPlayer, setMuted:, pcPrivacySetMuted:);
    PC_EXCHANGE(AVPlayer, play, pcPrivacyPlay);
    PC_EXCHANGE(AVPlayer, playImmediatelyAtRate:, pcPrivacyPlayImmediatelyAtRate:);
    PC_EXCHANGE(AVPlayer, setRate:, pcPrivacySetRate:);
    PC_EXCHANGE(AVPlayer, setRate:time:atHostTime:, pcPrivacySetRate:time:atHostTime:);
    PC_EXCHANGE(AVQueuePlayer, initWithItems:, initPCPrivacyWithItems:);
    PC_EXCHANGE(AVAudioPlayer, initWithContentsOfURL:error:, initPCPrivacyWithContentsOfURL:error:);
    PC_EXCHANGE(AVAudioPlayer, initWithData:error:, initPCPrivacyWithData:error:);
    PC_EXCHANGE(AVAudioPlayer, initWithContentsOfURL:fileTypeHint:error:, initPCPrivacyWithContentsOfURL:fileTypeHint:error:);
    PC_EXCHANGE(AVAudioPlayer, initWithData:fileTypeHint:error:, initPCPrivacyWithData:fileTypeHint:error:);
    PC_EXCHANGE(AVAudioPlayer, setVolume:, pcPrivacySetVolume:);
    PC_EXCHANGE(AVAudioPlayer, setVolume:fadeDuration:, pcPrivacySetVolume:fadeDuration:);
    PC_EXCHANGE(AVAudioPlayer, play, pcPrivacyPlay);
    PC_EXCHANGE(AVAudioPlayer, playAtTime:, pcPrivacyPlayAtTime:);
#undef PC_EXCHANGE
    PCPlaybackInstalled = okay;
}

BOOL PCSetStandardLocalPlaybackMasked(BOOL masked) {
    if (!PCPlaybackScope()) return YES;
    if (!PCPlaybackInstalled) return NO;
    BOOL okay = YES;
    [PCPlaybackLock lock];
    @try {
        // Snapshotting the weak registries keeps each object alive only for this
        // operation, and does not extend a player's media lifetime afterward.
        for (AVPlayer *player in PCVideoPlayers.keyEnumerator.allObjects)
            okay = PCPlaybackApplyVideo(player, [PCVideoPlayers objectForKey:player], masked) && okay;
        for (AVAudioPlayer *player in PCAudioPlayers.keyEnumerator.allObjects)
            okay = PCPlaybackApplyAudio(player, [PCAudioPlayers objectForKey:player], masked) && okay;
    } @finally { [PCPlaybackLock unlock]; }
    return okay;
}

#ifndef PC_PRIVACY_PLAYERS_TEST
__attribute__((constructor)) static void PCPlaybackStart(void) {
    @autoreleasepool { PCPlaybackInstall(); }
}
#endif
