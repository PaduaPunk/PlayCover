// SPDX-License-Identifier: GPL-3.0-or-later
// Synthetic playback objects only: no device output, sessions, capture or URLs.
#import <AVFoundation/AVFoundation.h>
#import <stdatomic.h>
#import <stdbool.h>

static atomic_bool PCFixtureMasked;
BOOL PCClapperPrivacyIsMasked(void) { return atomic_load(&PCFixtureMasked); }
NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"PCClapperPrivacyAudioStatusChanged";

@interface PCFixtureVideoPlayer : NSObject
@property(nonatomic, getter=isMuted) BOOL muted;
@property(nonatomic) float rate;
@property(nonatomic) NSUInteger starts, audibleStarts, pauses, stops;
@property(nonatomic) BOOL rejectMute;
@property(nonatomic) CMTime passedTime, passedHostTime;
@property(nonatomic, strong) id passedItem;
@property(nonatomic, strong) NSURL *passedURL;
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithPlayerItem:(AVPlayerItem *)item;
- (void)play;
- (void)playImmediatelyAtRate:(float)rate;
- (void)setRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime;
- (void)pause;
- (void)stop;
@end
@implementation PCFixtureVideoPlayer
- (instancetype)initWithURL:(NSURL *)url {
    if ((self = [self init])) _passedURL = url;
    return self;
}
- (instancetype)initWithPlayerItem:(AVPlayerItem *)item {
    if ((self = [self init])) _passedItem = item;
    return self;
}
- (void)setMuted:(BOOL)value { if (!(self.rejectMute && value)) _muted = value; }
- (void)countStart { self.starts++; if (!self.muted) self.audibleStarts++; }
- (void)play { [self countStart]; _rate = 1; }
- (void)playImmediatelyAtRate:(float)rate { [self countStart]; _rate = rate; }
- (void)setRate:(float)rate { if (rate != 0) [self countStart]; _rate = rate; }
- (void)setRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime {
    [self countStart]; _rate = rate; _passedTime = time; _passedHostTime = hostTime;
}
- (void)pause { self.pauses++; }
- (void)stop { self.stops++; }
@end

@interface PCFixtureQueuePlayer : PCFixtureVideoPlayer
@property(nonatomic, copy) NSArray *passedItems;
- (instancetype)initWithItems:(NSArray<AVPlayerItem *> *)items;
@end
@implementation PCFixtureQueuePlayer
- (instancetype)initWithItems:(NSArray<AVPlayerItem *> *)items {
    if ((self = [super init])) _passedItems = items;
    return self;
}
@end

@interface PCFixtureAudioPlayer : NSObject
@property(nonatomic) float volume;
@property(nonatomic) BOOL result, rejectSilence;
@property(nonatomic) NSUInteger starts, audibleStarts, pauses, stops;
@property(nonatomic) NSTimeInterval passedTime, passedFade;
@property(nonatomic, strong) NSData *inputData;
@property(nonatomic, strong) NSURL *passedURL;
@property(nonatomic, strong) NSString *passedHint;
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error;
- (instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)hint error:(NSError **)error;
- (instancetype)initWithData:(NSData *)data fileTypeHint:(NSString *)hint error:(NSError **)error;
- (void)setVolume:(float)volume fadeDuration:(NSTimeInterval)duration;
- (BOOL)play;
- (BOOL)playAtTime:(NSTimeInterval)time;
- (void)pause;
- (void)stop;
@end
@implementation PCFixtureAudioPlayer
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    return [self initWithContentsOfURL:url fileTypeHint:nil error:error];
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    return [self initWithData:data fileTypeHint:nil error:error];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)hint error:(NSError **)error {
    if ((self = [super init])) { _volume = 0.65f; _result = YES; _passedURL = url; _passedHint = hint; }
    (void)error;
    return self;
}
- (instancetype)initWithData:(NSData *)data fileTypeHint:(NSString *)hint error:(NSError **)error {
    if (data.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"fixture" code:23 userInfo:nil];
        return nil;
    }
    if ((self = [super init])) { _volume = 0.65f; _result = YES; _inputData = data; _passedHint = hint; }
    return self;
}
- (void)setVolume:(float)value { if (!(self.rejectSilence && value == 0)) _volume = value; }
- (void)setVolume:(float)value fadeDuration:(NSTimeInterval)duration {
    _passedFade = duration;
    self.volume = value; // Nested native setter must not overwrite the desired gain.
}
- (BOOL)play { self.starts++; if (self.volume != 0) self.audibleStarts++; return self.result; }
- (BOOL)playAtTime:(NSTimeInterval)time { self.passedTime = time; return [self play]; }
- (void)pause { self.pauses++; }
- (void)stop { self.stops++; }
@end

#define PC_PRIVACY_PLAYERS_TEST 1
#define AVPlayer PCFixtureVideoPlayer
#define AVQueuePlayer PCFixtureQueuePlayer
#define AVAudioPlayer PCFixtureAudioPlayer
#import "ClapperPrivacyPlayers.m"
#undef AVPlayer
#undef AVQueuePlayer
#undef AVAudioPlayer

static void check(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static BOOL mask(BOOL value) {
    atomic_store(&PCFixtureMasked, value);
    return PCSetStandardLocalPlaybackMasked(value);
}
static void verifyNoTransportChange(PCFixtureVideoPlayer *video, PCFixtureAudioPlayer *audio) {
    check(video.pauses == 0 && video.stops == 0 && audio.pauses == 0 && audio.stops == 0,
          "privacy never pauses or stops playback");
}

int main(void) {
    @autoreleasepool {
        PCPlaybackInstall();
        NSData *media = [@"unaltered synthetic media" dataUsingEncoding:NSUTF8StringEncoding];
        PCFixtureVideoPlayer *video = [[PCFixtureVideoPlayer alloc] initWithPlayerItem:nil];
        NSError *error = nil;
        PCFixtureAudioPlayer *audio = [[PCFixtureAudioPlayer alloc] initWithData:media error:&error];
        check(audio != nil && error == nil, "initializer results and error parameter preserved");
        if (!PCPlaybackScope()) {
            check(mask(YES), "unrelated bundle reports no work required");
            video.muted = NO; audio.volume = 0.8f;
            [video playImmediatelyAtRate:1.25f];
            check([audio playAtTime:9.5] && video.rate == 1.25f && !video.muted && audio.volume == 0.8f,
                  "unrelated bundle playback untouched");
            [audio setVolume:0.6f fadeDuration:3];
            check(audio.volume == 0.6f && audio.passedFade == 3 && !PCPlaybackInstalled,
                  "no swizzling or fade changes outside Clapper");
            puts("PASS: unrelated app initialization, gain, fade and playback remain unchanged");
            return 0;
        }
        check(PCPlaybackInstalled && PCVideoPlayers.count == 1 && PCAudioPlayers.count == 1,
              "initializers register players before privacy is enabled");
        [video play]; check([audio play], "unmasked return preserved");
        NSUInteger videoStarts = video.starts, audioStarts = audio.starts;
        check(mask(YES) && video.muted && audio.volume == 0, "existing active players muted immediately");
        check(video.starts == videoStarts && audio.starts == audioStarts && video.rate == 1,
              "masking changes output only, without starting or stopping media");
        video.muted = NO; audio.volume = 0.4f;
        check(video.muted && audio.volume == 0, "app changes cannot reopen local output while masked");
        [audio setVolume:0.85f fadeDuration:2.5];
        check(audio.volume == 0 && audio.passedFade == 0, "masked fade cannot produce a future audible gain");
        check(mask(YES), "repeated masking succeeds without replacing remembered values");
        [video play]; [video playImmediatelyAtRate:1.75f]; video.rate = 0.75f;
        CMTime itemTime = CMTimeMake(23, 9), hostTime = CMTimeMake(17, 4);
        [video setRate:0.5f time:itemTime atHostTime:hostTime];
        check(video.audibleStarts == 1 && video.rate == 0.5f &&
              CMTimeCompare(video.passedTime, itemTime) == 0 && CMTimeCompare(video.passedHostTime, hostTime) == 0,
              "all video start paths muted before original call with original timing and rate");
        audio.result = NO;
        check(![audio play] && ![audio playAtTime:123.75] && audio.passedTime == 123.75 && audio.audibleStarts == 1,
              "audio starts are muted, with original BOOL result and scheduled time");
        check(mask(NO) && !video.muted && audio.volume == 0.85f,
              "reveal restores latest app-requested mute and fade target");
        check(mask(NO) && audio.volume == 0.85f, "repeated reveal is idempotent");
        video.muted = YES; audio.volume = 0;
        check(mask(YES) && mask(NO) && video.muted && audio.volume == 0,
              "preexisting application silence stays silent after reveal");
        [audio setVolume:0.7f fadeDuration:4.25];
        check(audio.volume == 0.7f && audio.passedFade == 4.25, "unmasked fades preserve every argument");

        check(mask(YES), "mask for new player tests");
        NSURL *syntheticURL = [NSURL fileURLWithPath:@"/private/tmp/nonexistent-synthetic-media"];
        PCFixtureVideoPlayer *fromURL = [[PCFixtureVideoPlayer alloc] initWithURL:syntheticURL];
        PCFixtureVideoPlayer *fromDefault = [PCFixtureVideoPlayer new];
        PCFixtureQueuePlayer *queue = [[PCFixtureQueuePlayer alloc] initWithItems:@[]];
        PCFixtureAudioPlayer *fromDataHint = [[PCFixtureAudioPlayer alloc] initWithData:media fileTypeHint:@"fixture-hint" error:&error];
        PCFixtureAudioPlayer *fromURLHint = [[PCFixtureAudioPlayer alloc] initWithContentsOfURL:syntheticURL fileTypeHint:@"fixture-hint" error:&error];
        PCFixtureAudioPlayer *fromAudioURL = [[PCFixtureAudioPlayer alloc] initWithContentsOfURL:syntheticURL error:&error];
        check(fromURL.muted && fromDefault.muted && queue.muted && fromDataHint.volume == 0 &&
              fromURLHint.volume == 0 && fromAudioURL.volume == 0, "every initializer silences newly created players");
        check(fromURL.passedURL == syntheticURL && fromURLHint.passedURL == syntheticURL &&
              [fromDataHint.passedHint isEqualToString:@"fixture-hint"] && fromDataHint.inputData == media,
              "initializers preserve URLs, input media, hints and error pointers without logging");
        check([[PCFixtureAudioPlayer alloc] initWithData:NSData.data error:&error] == nil &&
              [error.domain isEqualToString:@"fixture"] && error.code == 23,
              "failed initializer nil result and original error remain intact");
        [fromURL play]; [fromDefault play]; [queue play]; check([fromDataHint play], "new audio play succeeds");
        check(fromURL.audibleStarts == 0 && fromDefault.audibleStarts == 0 && queue.audibleStarts == 0 &&
              fromDataHint.audibleStarts == 0, "new objects are already muted before playback begins");
        check(mask(NO) && !fromURL.muted && !queue.muted && fromDataHint.volume == 0.65f,
              "new players recover their own original gain and mute state");

        check(mask(YES), "mask for concurrent setter test");
        dispatch_apply(200, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
            @autoreleasepool {
                video.muted = (index % 2) == 0;
                [audio setVolume:(float)(index % 10) / 10.0f fadeDuration:0.01];
            }
        });
        video.muted = NO; audio.volume = 0.35f;
        check(video.muted && audio.volume == 0 && mask(NO) && !video.muted && audio.volume == 0.35f,
              "worker setters serialize output and restore the final desired values");

        __weak PCFixtureVideoPlayer *weakVideo;
        __weak PCFixtureAudioPlayer *weakAudio;
        @autoreleasepool {
            PCFixtureVideoPlayer *temporaryVideo = [PCFixtureVideoPlayer new];
            PCFixtureAudioPlayer *temporaryAudio = [[PCFixtureAudioPlayer alloc] initWithData:media error:NULL];
            weakVideo = temporaryVideo; weakAudio = temporaryAudio;
            check(mask(YES) && mask(NO), "temporary players participate in transitions");
        }
        check(weakVideo == nil && weakAudio == nil, "registries do not retain playback objects or media");
        check([media isEqualToData:[@"unaltered synthetic media" dataUsingEncoding:NSUTF8StringEncoding]],
              "received/recordable media bytes remain unchanged");
        verifyNoTransportChange(video, audio);
        __block NSUInteger failures = 0;
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:PCClapperPrivacyAudioStatusChanged
            object:nil queue:nil usingBlock:^(__unused NSNotification *notification) {
                check(NSThread.isMainThread, "failure notification uses main queue"); failures++;
            }];
        video.rejectMute = YES; video.muted = NO;
        check(!mask(YES), "actual local mute failure is reported instead of claiming silence");
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
        while (failures == 0 && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        check(failures == 1, "new output failure notifies privacy UI once");
        video.rejectMute = NO; check(mask(YES) && mask(NO), "mute retry and subsequent reveal recover");
        audio.rejectSilence = YES; audio.volume = 0.45f;
        check(!mask(YES), "actual audio gain failure is reported");
        audio.rejectSilence = NO; check(mask(YES) && mask(NO), "audio gain recovery succeeds");
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        verifyNoTransportChange(video, audio);
        puts("PASS: existing/new players, all starts, original parameters/results, desired-state restoration,");
        puts("      worker setters, weak lifetimes, unchanged media, output-failure reporting and no transport changes");
    }
    return 0;
}
