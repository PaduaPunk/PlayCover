// SPDX-License-Identifier: GPL-3.0-or-later
// Typed native-player fixtures. No stream URLs, account, network, microphone,
// screen capture, codec services or real application windows are used here.
#define PC_CDN_RECORDING_TEST 1
#import "ClapperCDNRecording.m"
#import <stdlib.h>

static BOOL fixtureMasked;
static NSUInteger sourceStops, registeredBackends, agoraSources, tencentSources;
BOOL PCClapperPrivacyIsMasked(void) { return fixtureMasked; }
NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"FixtureCDNPrivacyAudioStatusChanged";
void PCRegisterLiveRecordingBackend(id<PCLiveRecordingBackend> backend) { (void)backend; registeredBackends++; }
void PCStopLiveRecordingForSourceChange(id<PCLiveRecordingBackend> backend) { sourceStops++; [backend stop]; }
BOOL PCLiveRecordingIsActive(void) { return PCCDNBackend.recording || PCCDNBackend.finishing; }
NSUInteger PCCountAgoraLiveVideoSources(UIViewController *room) { (void)room; return agoraSources; }
NSUInteger PCCountTencentLiveVideoSources(UIViewController *room) { (void)room; return tencentSources; }
NSError *PCLiveRecordingError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"FixtureCDNRecording" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void check(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static void pump(void) {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!done && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    check(done, "main queue callbacks complete");
}
static NSData *samplePCM(void) {
    const int16_t samples[] = {1200, -1800, 2400, -3000, 1100, -900, 800, -700};
    return [NSData dataWithBytes:samples length:sizeof(samples)];
}

__attribute__((objc_runtime_name("IXRecordResult")))
@interface FixtureIXResult : NSObject
@property(nonatomic) NSInteger retCode;
@property(nonatomic, copy) NSString *videoPath;
@end
@implementation FixtureIXResult @end
__attribute__((objc_runtime_name("V2IXLiveLocalRecordingParams")))
@interface FixtureV2Params : NSObject
@property(nonatomic, copy) NSString *filePath;
@property(nonatomic) NSUInteger recordMode;
@property(nonatomic) int interval;
@end
@implementation FixtureV2Params
- (instancetype)init { if ((self = [super init])) { _recordMode = 0; _interval = -1; } return self; }
@end

__attribute__((objc_runtime_name("IXLivePlayer")))
@interface FixtureIXPlayer : NSObject
@property(nonatomic, weak) id recordDelegate;
@property(nonatomic) BOOL playing, muted, playSawSilent, nativeRecording;
@property(nonatomic) int volume, nextPlayResult, nextRecordResult, nextStopRecordResult;
@property(nonatomic) NSUInteger plays, stopPlays, records, stopRecords, views, removes;
@property(nonatomic) NSInteger lastType, lastRecordType;
@property(nonatomic, strong) id lastOpaque, lastIdentifier;
@property(nonatomic, strong) UIView *lastView;
@property(nonatomic, strong) NSData *nativeRecordedPCM;
- (instancetype)initByIdentifier:(id)identifier;
- (void)setupVideoWidget:(CGRect)frame containView:(UIView *)view insertIndex:(unsigned int)index;
- (void)removeVideoWidget;
- (int)startLivePlay:(id)opaque type:(NSInteger)type;
- (int)stopPlay;
- (BOOL)isPlaying;
- (int)startRecord:(NSInteger)type;
- (int)stopRecord;
- (void)setMute:(BOOL)muted;
- (void)setVolume:(int)volume;
@end
@implementation FixtureIXPlayer
- (instancetype)init { if ((self = [super init])) _volume = 100; return self; }
- (instancetype)initByIdentifier:(id)identifier { if ((self = [super init])) { _volume = 100; _lastIdentifier = identifier; } return self; }
- (void)setupVideoWidget:(CGRect)frame containView:(UIView *)view insertIndex:(unsigned int)index {
    (void)frame; (void)index; self.views++; self.lastView = view;
}
- (void)removeVideoWidget { self.removes++; self.lastView = nil; }
- (int)startLivePlay:(id)opaque type:(NSInteger)type {
    self.plays++; self.lastOpaque = opaque; self.lastType = type;
    self.playSawSilent = self.muted && self.volume == 0;
    if (self.nextPlayResult == 0) self.playing = YES; return self.nextPlayResult;
}
- (int)stopPlay { self.stopPlays++; self.playing = NO; return 0; }
- (BOOL)isPlaying { return self.playing; }
- (int)startRecord:(NSInteger)type {
    self.records++; self.lastRecordType = type;
    if (self.nextRecordResult == 0) { self.nativeRecording = YES; self.nativeRecordedPCM = [samplePCM() copy]; }
    return self.nextRecordResult;
}
- (int)stopRecord { self.stopRecords++; if (self.nextStopRecordResult == 0) self.nativeRecording = NO; return self.nextStopRecordResult; }
- (void)setMute:(BOOL)muted { self.muted = muted; }
- (void)setVolume:(int)volume { if (volume >= 0 && volume <= 100) _volume = volume; }
@end
__attribute__((objc_runtime_name("V2IXLivePlayer")))
@interface FixtureV2Player : NSObject
@property(nonatomic, weak) id observer;
@property(nonatomic) BOOL playing, playSawSilent, nativeRecording;
@property(nonatomic) NSUInteger volume, plays, stopPlays, records, stopRecords, views;
@property(nonatomic) NSInteger nextPlayResult, nextRecordResult, nextVolumeResult, nextViewResult;
@property(nonatomic, strong) id lastOpaque;
@property(nonatomic, strong) UIView *lastView;
@property(nonatomic, strong) FixtureV2Params *lastParams;
@property(nonatomic, strong) NSData *nativeRecordedPCM;
- (void)setObserver:(id)observer;
- (NSInteger)setRenderView:(UIView *)view;
- (NSInteger)startLivePlay:(id)opaque;
- (NSInteger)stopPlay;
- (int)isPlaying;
- (NSInteger)startLocalRecording:(FixtureV2Params *)params;
- (void)stopLocalRecording;
- (NSInteger)setPlayoutVolume:(NSUInteger)volume;
@end
@implementation FixtureV2Player
- (instancetype)init { if ((self = [super init])) _volume = 100; return self; }
- (void)setObserver:(id)observer { _observer = observer; }
- (NSInteger)setRenderView:(UIView *)view { self.views++; if (self.nextViewResult == 0) self.lastView = view; return self.nextViewResult; }
- (NSInteger)startLivePlay:(id)opaque {
    self.plays++; self.lastOpaque = opaque; self.playSawSilent = self.volume == 0;
    if (self.nextPlayResult == 0) self.playing = YES; return self.nextPlayResult;
}
- (NSInteger)stopPlay { self.stopPlays++; self.playing = NO; return 0; }
- (int)isPlaying { return self.playing ? 1 : 0; }
- (NSInteger)startLocalRecording:(FixtureV2Params *)params {
    self.records++; self.lastParams = params;
    if (self.nextRecordResult == 0) { self.nativeRecording = YES; self.nativeRecordedPCM = [samplePCM() copy]; }
    return self.nextRecordResult;
}
- (void)stopLocalRecording { self.stopRecords++; self.nativeRecording = NO; }
- (NSInteger)setPlayoutVolume:(NSUInteger)volume {
    if (volume > 100) return -2;
    if (self.nextVolumeResult == 0) self.volume = volume; return self.nextVolumeResult;
}
@end
@interface FixtureAppDelegate : NSObject
@property(nonatomic) NSUInteger completes, progress, begins, statistics;
- (void)onRecordComplete:(id)result;
- (void)onRecordProgress:(NSInteger)milliseconds;
- (void)onLocalRecordBegin:(id)player errCode:(NSInteger)code storagePath:(NSString *)path;
- (void)onLocalRecording:(id)player durationMs:(NSInteger)duration storagePath:(NSString *)path;
- (void)onLocalRecordComplete:(id)player errCode:(NSInteger)code storagePath:(NSString *)path;
- (void)onStatisticsUpdate:(id)player statistics:(id)statistics;
@end
@implementation FixtureAppDelegate
- (void)onRecordComplete:(id)result { (void)result; self.completes++; }
- (void)onRecordProgress:(NSInteger)milliseconds { (void)milliseconds; self.progress++; }
- (void)onLocalRecordBegin:(id)player errCode:(NSInteger)code storagePath:(NSString *)path { (void)player; (void)code; (void)path; self.begins++; }
- (void)onLocalRecording:(id)player durationMs:(NSInteger)duration storagePath:(NSString *)path { (void)player; (void)duration; (void)path; self.progress++; }
- (void)onLocalRecordComplete:(id)player errCode:(NSInteger)code storagePath:(NSString *)path { (void)player; (void)code; (void)path; self.completes++; }
- (void)onStatisticsUpdate:(id)player statistics:(id)statistics { (void)player; (void)statistics; self.statistics++; }
@end

@interface FixtureCDNScene : NSObject
@property(nonatomic) UISceneActivationState activationState;
@end
@implementation FixtureCDNScene @end
@interface FixtureCDNWindow : UIView
@property(nonatomic) BOOL fixtureKey;
@property(nonatomic, strong) FixtureCDNScene *fixtureScene;
@end
@implementation FixtureCDNWindow
- (BOOL)isKeyWindow { return self.fixtureKey; }
- (UIWindowScene *)windowScene { return (id)self.fixtureScene; }
@end
@interface FixtureCDNView : UIView
@property(nonatomic, weak) FixtureCDNWindow *fixtureWindow;
@property(nonatomic, weak) UIResponder *fixtureResponder;
@end
@implementation FixtureCDNView
- (UIWindow *)window { return (id)self.fixtureWindow; }
- (UIResponder *)nextResponder { return self.fixtureResponder ?: [super nextResponder]; }
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)target {
    CGPoint origin = CGPointZero;
    for (UIView *view = self; view != nil && view != target; view = view.superview) {
        origin.x += view.frame.origin.x - view.bounds.origin.x;
        origin.y += view.frame.origin.y - view.bounds.origin.y;
    }
    return CGRectOffset(rect, origin.x, origin.y);
}
@end
__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface FixtureCDNRoom : UIViewController
@property(nonatomic, strong) FixtureCDNWindow *fixtureWindow;
@property(nonatomic, strong) NSArray<FixtureCDNView *> *fixtureVideos;
@property(nonatomic, strong) UIViewController *fixturePresented;
@end
@implementation FixtureCDNRoom
- (UIViewController *)presentedViewController { return self.fixturePresented; }
- (void)dealloc {
    ((FixtureCDNView *)self.viewIfLoaded).fixtureWindow = nil;
    for (FixtureCDNView *view in self.fixtureVideos) view.fixtureWindow = nil;
}
@end
__attribute__((objc_runtime_name("Clapper.TRVideoLiveRoomController")))
@interface FixtureCDNNewRoom : FixtureCDNRoom @end
@implementation FixtureCDNNewRoom @end
@interface FixtureCDNUnrelatedRoom : FixtureCDNRoom @end
@implementation FixtureCDNUnrelatedRoom @end
static FixtureCDNRoom *makeRoom(Class kind, NSUInteger count) {
    FixtureCDNRoom *room = [kind new];
    FixtureCDNWindow *window = [[FixtureCDNWindow alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
    window.fixtureKey = YES; window.fixtureScene = [FixtureCDNScene new]; window.fixtureScene.activationState = UISceneActivationStateForegroundActive;
    FixtureCDNView *root = [[FixtureCDNView alloc] initWithFrame:window.bounds];
    NSMutableArray *videos = [NSMutableArray new];
    for (NSUInteger index = 0; index < count; index++) {
        FixtureCDNView *video = [[FixtureCDNView alloc] initWithFrame:index == 0 ? CGRectMake(0, 0, 300, 600) : CGRectMake(300, 0, 80, 150)];
        [root addSubview:video]; [videos addObject:video]; video.fixtureResponder = room;
    }
    [window addSubview:root]; room.view = root; room.fixtureWindow = window; room.fixtureVideos = videos;
    root.fixtureWindow = window;
    for (FixtureCDNView *video in videos) video.fixtureWindow = window;
    return room;
}
static NSURL *outputURL(void) {
    NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[@"CDNFixture-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    check([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL], "fixture output directory");
    return [directory URLByAppendingPathComponent:@"recording.mp4"];
}
static FixtureIXResult *legacyResult(void) {
    FixtureIXResult *result = [FixtureIXResult new]; result.retCode = 0;
    NSURL *source = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[[@"IXUGC-Fixture-" stringByAppendingString:NSUUID.UUID.UUIDString] stringByAppendingPathExtension:@"mp4"]];
    check([samplePCM() writeToURL:source atomically:NO], "fixture native file created"); result.videoPath = source.path; return result;
}
static void resetBackend(void) {
    if (PCCDNBackend.recording || PCCDNBackend.finishing) [PCCDNBackend finish:PCLiveRecordingError(1, @"Fixture reset")];
    [PCCDNBackend.watchdog invalidate]; PCCDNBackend = [PCCDNRecordingBackend new];
    [PCCDNPlayers removeAllObjects]; sourceStops = 0; agoraSources = 0; tencentSources = 0;
    fixtureMasked = NO; PCSetCDNLocalPlaybackMasked(NO); pump();
}
static FixtureIXPlayer *legacyPlayer(FixtureCDNRoom *room, NSUInteger index) {
    FixtureIXPlayer *player = [FixtureIXPlayer new];
    [player setupVideoWidget:CGRectZero containView:room.fixtureVideos[index] insertIndex:0];
    [player startLivePlay:[NSObject new] type:1]; return player;
}
static FixtureV2Player *v2Player(FixtureCDNRoom *room, NSUInteger index, id observer) {
    FixtureV2Player *player = [FixtureV2Player new];
    [player setObserver:observer]; [player setRenderView:room.fixtureVideos[index]];
    [player startLivePlay:[NSObject new]]; return player;
}
static void completeLegacy(FixtureIXPlayer *player, FixtureIXResult *result) {
    id delegate = player.recordDelegate;
    ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(onRecordComplete:), result); pump();
}

int main(void) {
    @autoreleasepool {
        PCCDNInstall();
        if (!PCCDNScope()) {
            FixtureIXPlayer *player = [FixtureIXPlayer new]; [player setVolume:67];
            [player startLivePlay:[NSObject new] type:1];
            check(registeredBackends == 0 && !PCCDNInstalled[0] && !PCCDNInstalled[1], "unrelated app is not hooked");
            check(PCSetCDNLocalPlaybackMasked(YES) && player.volume == 67 && !player.muted, "unrelated local playback unchanged");
            puts("PASS: unrelated app CDN playback and recording unchanged"); return 0;
        }
        check(PCCDNInstalled[0] && PCCDNInstalled[1] && registeredBackends == 1, "both verified native SDK variants installed once");
        PCCDNInstall(); check(registeredBackends == 1, "installation idempotent");
        check(!PCCDNMethod(class_getInstanceMethod(FixtureIXPlayer.class, @selector(setVolume:)), "v", @[@"Q"]), "native scalar contracts checked");

        fixtureMasked = YES; check(PCSetCDNLocalPlaybackMasked(YES), "mask before player creation");
        NSObject *opaque = [NSObject new]; FixtureIXPlayer *silent = [[FixtureIXPlayer alloc] initByIdentifier:opaque];
        check(silent.lastIdentifier == opaque && silent.muted && silent.volume == 0, "identified legacy init preserves original argument and masks early");
        [silent startLivePlay:opaque type:5];
        check(silent.playSawSilent && silent.lastOpaque == opaque && silent.lastType == 5, "legacy native playback starts silent with untouched opaque input");
        [silent setVolume:61]; [silent setMute:NO];
        check(silent.volume == 0 && silent.muted, "app volume/mute changes cannot reveal masked audio");
        check(PCSetCDNLocalPlaybackMasked(NO) && silent.volume == 61 && !silent.muted && silent.stopPlays == 0, "latest desired legacy audio restored without stopping playback");
        fixtureMasked = NO;
        fixtureMasked = YES; PCSetCDNLocalPlaybackMasked(YES);
        FixtureV2Player *silentV2 = [FixtureV2Player new];
        [silentV2 startLivePlay:opaque]; [silentV2 setPlayoutVolume:72];
        check(silentV2.playSawSilent && silentV2.volume == 0, "new V2 playback and later gain remain silent");
        silentV2.nextVolumeResult = -7; [silentV2 setPlayoutVolume:33]; silentV2.nextVolumeResult = 0;
        fixtureMasked = NO; check(PCSetCDNLocalPlaybackMasked(NO) && silentV2.volume == 72, "failed gain request does not overwrite latest successful V2 volume");

        resetBackend();
        FixtureCDNRoom *room = makeRoom(FixtureCDNRoom.class, 1);
        FixtureIXPlayer *legacy = legacyPlayer(room, 0);
        FixtureAppDelegate *originalDelegate = [FixtureAppDelegate new], *latestDelegate = [FixtureAppDelegate new];
        [legacy setRecordDelegate:originalDelegate];
        check([PCCDNBackend visibleVideoArea] > 0, "classic Live room geometry is eligible");
        NSURL *destination = outputURL(); __block NSUInteger completes = 0; __block NSError *lastError;
        fixtureMasked = YES; PCSetCDNLocalPlaybackMasked(YES);
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "native legacy stream recording starts");
        PCCDNRecordProxy *oldProxy = PCCDNBackend.proxy;
        check(legacy.records == 1 && legacy.lastRecordType == 0 && !PCCDNState(legacy, PCCDNLegacy, NO).externallyRecording,
            "adapter recorder is distinguished from application recording");
        check(legacy.muted && legacy.volume == 0 && [legacy.nativeRecordedPCM isEqualToData:samplePCM()], "adapter only alters local output; native fixture input bytes unchanged");
        [oldProxy onRecordProgress:100];
        ((void (*)(id, SEL, id, id))objc_msgSend)(oldProxy, @selector(onStatisticsUpdate:statistics:), legacy, [NSObject new]);
        check(originalDelegate.progress == 0 && originalDelegate.statistics == 1, "own recorder callbacks withheld while normal SDK callbacks forwarded");
        [legacy setRecordDelegate:latestDelegate]; check(legacy.recordDelegate == oldProxy, "delegate replacement preserves active proxy");
        room.fixtureWindow.fixtureKey = NO; room.fixtureWindow.fixtureScene.activationState = UISceneActivationStateForegroundInactive;
        check([PCCDNBackend areaForState:PCCDNBackend.source continuing:YES] > 0, "same active recorder continues after focus loss");
        [PCCDNBackend stop]; check(legacy.stopRecords == 1 && completes == 0 && PCCDNBackend.finishing, "stop waits for native close callback");
        FixtureIXResult *result = legacyResult(); completeLegacy(legacy, result);
        check(completes == 1 && lastError == nil && [[NSData dataWithContentsOfURL:destination] isEqualToData:samplePCM()], "legacy native file copied before successful completion");
        check([NSFileManager.defaultManager fileExistsAtPath:result.videoPath] && legacy.recordDelegate == latestDelegate &&
            latestDelegate.completes == 0 && originalDelegate.completes == 0, "original SDK file retained and latest app delegate restored without publishing callbacks");
        [oldProxy onRecordComplete:result]; pump(); check(completes == 1, "stale legacy callback cannot complete twice");

        resetBackend();
        room = makeRoom(FixtureCDNNewRoom.class, 1); legacy = legacyPlayer(room, 0);
        check([PCCDNBackend visibleVideoArea] > 0, "new Live room class is eligible");
        [legacy setRecordDelegate:originalDelegate];
        [legacy startRecord:0]; check(PCCDNState(legacy, PCCDNLegacy, NO).externallyRecording, "application recording takes native ownership");
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL] && legacy.recordDelegate == originalDelegate,
            "adapter never takes an application-owned recorder");
        [legacy stopRecord];
        destination = outputURL(); [samplePCM() writeToURL:destination atomically:NO];
        completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "copy-failure fixture recording starts");
        [PCCDNBackend stop]; result = legacyResult(); completeLegacy(legacy, result);
        check(completes == 1 && lastError != nil && [NSFileManager.defaultManager fileExistsAtPath:result.videoPath], "failed destination never consumes native source");

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 2); legacy = legacyPlayer(room, 0);
        FixtureV2Player *secondary = v2Player(room, 1, originalDelegate);
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible;
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL] && secondary.records == 0 && legacy.records == 0,
            "All-visible mode refuses an incomplete multiple-player capture");
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModePrimary;
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL] && legacy.records == 1 && secondary.records == 0, "primary mode selects the largest visible native player");
        [PCCDNBackend stop]; completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        agoraSources = 1; PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible;
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "All-visible mode refuses to omit an Agora participant");
        agoraSources = 0; tencentSources = 1;
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "All-visible mode refuses to omit a Tencent participant");
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModePrimary;
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "primary selection remains available in a mixed-engine layout");
        [PCCDNBackend stop]; completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNNewRoom.class, 1);
        FixtureV2Player *v2 = v2Player(room, 0, originalDelegate);
        destination = outputURL(); completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "V2 native recording starts");
        PCCDNRecordProxy *v2Proxy = PCCDNBackend.proxy;
        check([v2.lastParams.filePath isEqualToString:destination.path] && v2.lastParams.recordMode == 0 && v2.lastParams.interval == -1,
            "V2 receives exact private file path, Both mode and disabled progress interval");
        [v2Proxy onLocalRecordBegin:v2 errCode:0 storagePath:destination.path];
        [v2Proxy onLocalRecording:v2 durationMs:100 storagePath:destination.path];
        check(completes == 0 && originalDelegate.begins == 0 && originalDelegate.progress == 0, "owned V2 recording events never reach application's publishing delegate");
        [v2 setObserver:latestDelegate]; check(v2.observer == v2Proxy, "latest observer held behind active V2 proxy");
        [v2Proxy onLocalRecordComplete:v2 errCode:0 storagePath:outputURL().path];
        check(PCCDNBackend.recording && completes == 0, "mismatched native completion cannot close current recording");
        [PCCDNBackend stop]; check(v2.stopRecords == 1 && PCCDNBackend.finishing, "V2 stop waits for close callback");
        [v2Proxy onLocalRecordComplete:v2 errCode:0 storagePath:destination.path]; pump();
        check(completes == 1 && lastError == nil && v2.observer == latestDelegate && latestDelegate.completes == 0,
            "V2 close restores latest app observer and completes once");
        [v2Proxy onLocalRecordComplete:v2 errCode:0 storagePath:destination.path]; pump(); check(completes == 1, "stale V2 generation discarded");
        v2.nextRecordResult = -2;
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL] && v2.observer == latestDelegate && !PCCDNBackend.recording,
            "native start refusal restores observer without claiming a recording");

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        [legacy setRecordDelegate:originalDelegate]; destination = outputURL(); completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "legacy close-failure fixture starts");
        oldProxy = PCCDNBackend.proxy; legacy.nextStopRecordResult = -2; [PCCDNBackend stop]; pump();
        check(completes == 1 && lastError != nil && legacy.recordDelegate == oldProxy && oldProxy.quarantined,
            "unconfirmed native close quarantines late callbacks instead of exposing app export delegate");
        [legacy setRecordDelegate:latestDelegate];
        check(legacy.recordDelegate == oldProxy && ![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL],
            "quarantined player cannot be reused before actual native close");
        result = legacyResult(); completeLegacy(legacy, result);
        check(completes == 1 && legacy.recordDelegate == latestDelegate && latestDelegate.completes == 0 &&
            [[NSData dataWithContentsOfURL:destination] isEqualToData:samplePCM()],
            "late native legacy file is preserved, original callbacks consumed and latest delegate restored");

        resetBackend();
        room = makeRoom(FixtureCDNNewRoom.class, 1); v2 = v2Player(room, 0, originalDelegate);
        destination = outputURL(); completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "V2 close-timeout fixture starts");
        v2Proxy = PCCDNBackend.proxy; [PCCDNBackend stop];
        // Invoke the actual timeout terminal branch without sleeping ten seconds.
        [PCCDNBackend finish:PCLiveRecordingError(517, @"Fixture native timeout")]; pump();
        check(completes == 1 && lastError != nil && v2.observer == v2Proxy && v2Proxy.quarantined,
            "V2 timeout keeps owned callback isolation until SDK close");
        [v2 setObserver:latestDelegate];
        [v2Proxy onLocalRecordComplete:v2 errCode:0 storagePath:outputURL().path];
        check(v2.observer == v2Proxy, "unrelated late V2 path cannot release a quarantined observer");
        [v2Proxy onLocalRecordComplete:v2 errCode:0 storagePath:destination.path]; pump();
        check(completes == 1 && v2.observer == latestDelegate && latestDelegate.completes == 0,
            "matching late V2 close releases quarantine without application publishing callback");

        resetBackend();
        room = makeRoom(FixtureCDNNewRoom.class, 1); v2 = v2Player(room, 0, originalDelegate);
        destination = outputURL(); completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "V2 asynchronous refusal fixture starts");
        v2Proxy = PCCDNBackend.proxy; [v2Proxy onLocalRecordBegin:v2 errCode:-2 storagePath:destination.path]; pump();
        check(completes == 1 && lastError != nil && v2.stopRecords == 1 && v2Proxy.quarantined,
            "asynchronous native begin failure closes only owned recorder and reports failure");
        [v2Proxy onLocalRecordComplete:v2 errCode:-2 storagePath:destination.path];
        check(v2.observer == originalDelegate && originalDelegate.completes == 0, "failed native begin drains its terminal callback privately");

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        [legacy setRecordDelegate:originalDelegate]; destination = outputURL(); completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:destination completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "legacy partial-error fixture starts");
        [PCCDNBackend stop]; result = legacyResult(); result.retCode = -1; completeLegacy(legacy, result);
        check(completes == 1 && lastError != nil && [[NSData dataWithContentsOfURL:destination] isEqualToData:samplePCM()],
            "native error still preserves delivered partial media for recovery");

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        [legacy setRecordDelegate:originalDelegate]; completes = 0; lastError = nil;
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { completes++; lastError = error; } error:NULL], "application takeover fixture starts");
        [legacy setRecordDelegate:latestDelegate]; [legacy startRecord:0]; pump();
        check(completes == 1 && lastError != nil && legacy.stopRecords == 0 && legacy.recordDelegate == latestDelegate &&
            PCCDNState(legacy, PCCDNLegacy, NO).externallyRecording, "successful application takeover is not stopped or commandeered");

        resetBackend();
        room = makeRoom(FixtureCDNNewRoom.class, 1);
        // Simulate an already-existing player whose observer was set before
        // interception. V2 has no public observer getter, so do not guess it.
        v2 = PCCDNOriginalInit[PCCDNV2]([FixtureV2Player alloc], @selector(init));
        PCCDNOriginalDelegate[PCCDNV2](v2, @selector(setObserver:), originalDelegate);
        [v2 setRenderView:room.fixtureVideos[0]]; [v2 startLivePlay:[NSObject new]];
        check(![PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL] && v2.observer == originalDelegate,
            "unknown preexisting V2 observer is never displaced");

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        [legacy setRecordDelegate:originalDelegate];
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "source-change fixture starts");
        [legacy removeVideoWidget]; check(sourceStops == 1 && legacy.stopRecords == 1 && legacy.stopPlays == 0,
            "renderer removal stops only the owned recorder");
        completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 2); legacy = legacyPlayer(room, 0);
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible;
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "single-player All-visible recording starts");
        // Once started, the selected mode remains the contract even if a menu
        // preference changes while an asynchronous native recorder is active.
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModePrimary;
        room.fixtureWindow.fixtureKey = NO;
        secondary = v2Player(room, 1, originalDelegate);
        [PCCDNBackend.watchdog fire];
        check(sourceStops == 1 && legacy.stopRecords == 1 && secondary.records == 0,
            "All-visible watchdog detects a new participant while inactive and preserves original mode contract");
        completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        PCCDNBackend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible;
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "dynamic RTC-participant fixture starts");
        tencentSources = 1; [PCCDNBackend.watchdog fire];
        check(sourceStops == 1 && legacy.stopRecords == 1, "All-visible watchdog refuses an added RTC source instead of silently omitting it");
        completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNRoom.class, 1); legacy = legacyPlayer(room, 0);
        check([PCCDNBackend startToURL:outputURL() completion:^(NSError *error) { (void)error; } error:NULL], "reused renderer fixture starts");
        FixtureCDNRoom *otherRoom = makeRoom(FixtureCDNNewRoom.class, 0);
        FixtureCDNView *movedView = room.fixtureVideos[0];
        movedView.fixtureWindow = nil; ((FixtureCDNView *)room.view).fixtureWindow = nil;
        ((FixtureCDNView *)otherRoom.view).fixtureWindow = nil;
        [movedView removeFromSuperview]; [otherRoom.view addSubview:movedView];
        movedView.fixtureResponder = otherRoom; movedView.fixtureWindow = otherRoom.fixtureWindow;
        ((FixtureCDNView *)room.view).fixtureWindow = room.fixtureWindow;
        ((FixtureCDNView *)otherRoom.view).fixtureWindow = otherRoom.fixtureWindow;
        otherRoom.fixtureVideos = @[movedView];
        [PCCDNBackend.watchdog fire];
        check(sourceStops == 1 && legacy.stopRecords == 1, "same renderer cannot carry an active recording across a different Live room");
        completeLegacy(legacy, legacyResult());

        resetBackend();
        room = makeRoom(FixtureCDNUnrelatedRoom.class, 1); legacy = legacyPlayer(room, 0);
        check([PCCDNBackend visibleVideoArea] == 0, "unrelated room is never recorded");
        puts("PASS: native IX/V2 contracts, ownership, private destinations, callback isolation,");
        puts("      source changes, mixed-layout rejection, focus continuity, silence and latest-volume restoration");
    }
    return 0;
}
