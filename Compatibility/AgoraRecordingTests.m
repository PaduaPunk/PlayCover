// SPDX-License-Identifier: GPL-3.0-or-later
// Typed SDK fixtures exercise production lifecycle, native recorder ownership,
// close completion and multi-canvas composition. No RTC/network/UI capture.
#define PC_AGORA_RECORDING_TEST 1
#import "ClapperAgoraRecording.m"
#import <assert.h>

static BOOL PCAgoraFixturePrivacyMasked;
BOOL PCClapperPrivacyIsMasked(void) { return PCAgoraFixturePrivacyMasked; }
NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"FixturePrivacyAudioStatusChanged";
static NSMutableArray *PCRecordedBackends;
static NSUInteger PCSourceStops, PCCompositions;
static NSArray<NSValue *> *PCComposedRects;
static NSUInteger PCComposedParts;
void PCRegisterLiveRecordingBackend(id<PCLiveRecordingBackend> backend) { if (PCRecordedBackends == nil) PCRecordedBackends = [NSMutableArray new]; [PCRecordedBackends addObject:backend]; }
void PCStopLiveRecordingForSourceChange(id<PCLiveRecordingBackend> backend) { PCSourceStops++; [backend stop]; }
BOOL PCLiveRecordingIsActive(void) { return NO; }
NSError *PCLiveRecordingError(NSInteger code, NSString *message) { return [NSError errorWithDomain:@"PCRecordingFixture" code:code userInfo:@{NSLocalizedDescriptionKey:message}]; }
void PCComposeRecordedLiveClips(NSArray<NSURL *> *clips, NSArray<NSValue *> *rects, CGSize size, NSURL *destination, void (^completion)(NSError *)) {
    (void)destination; assert(NSThread.isMainThread && clips.count == rects.count && size.width > 0 && size.height > 0);
    for (NSURL *clip in clips) assert([NSFileManager.defaultManager fileExistsAtPath:clip.path]);
    PCCompositions++; PCComposedParts = clips.count; PCComposedRects = rects;
    dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
}

__attribute__((objc_runtime_name("AgoraRecorderStreamInfo")))
@interface PCAgoraTestInfo : NSObject <PCAgoraRecordInfo>
@property(nonatomic) NSUInteger uid;
@property(nonatomic, copy) NSString *channelId;
@property(nonatomic) NSInteger type;
@end
@implementation PCAgoraTestInfo @end
__attribute__((objc_runtime_name("AgoraMediaRecorderConfiguration")))
@interface PCAgoraTestConfig : NSObject <PCAgoraRecordConfig>
@property(nonatomic, copy) NSString *storagePath;
@property(nonatomic) NSInteger containerFormat, streamType;
@property(nonatomic) NSUInteger maxDurationMs, recorderInfoUpdateInterval;
@end
@implementation PCAgoraTestConfig @end
__attribute__((objc_runtime_name("AgoraRtcVideoCanvas")))
@interface PCAgoraTestCanvas : NSObject <PCAgoraCanvas>
@property(nonatomic) NSUInteger uid;
@property(nonatomic, strong) UIView *view;
@end
@implementation PCAgoraTestCanvas @end
__attribute__((objc_runtime_name("AgoraRtcConnection")))
@interface PCAgoraTestConnection : NSObject
@property(nonatomic, copy) NSString *channelId;
@end
@implementation PCAgoraTestConnection @end
__attribute__((objc_runtime_name("AgoraMediaRecorder")))
@interface PCAgoraTestRecorder : NSObject <PCAgoraRecorder>
@property(nonatomic, weak) id fixtureDelegate;
@property(nonatomic, strong) PCAgoraTestInfo *fixtureInfo;
@property(nonatomic, strong) PCAgoraTestConfig *fixtureConfig;
@property(nonatomic) int startResult;
@property(nonatomic) NSUInteger starts, stops;
@property(nonatomic) BOOL closed;
@end
@implementation PCAgoraTestRecorder
- (int)setMediaRecorderDelegate:(id)delegate { self.fixtureDelegate = delegate; return 0; }
- (int)enableMainQueueDispatch:(BOOL)enabled { assert(enabled); return 0; }
- (int)startRecording:(PCAgoraTestConfig *)configuration {
    self.starts++; self.fixtureConfig = configuration;
    if (self.startResult == 0) {
        [@"native-recorder-fixture" writeToFile:configuration.storagePath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self.fixtureDelegate mediaRecorder:self stateDidChanged:self.fixtureInfo.channelId uid:self.fixtureInfo.uid state:2 reason:0];
    }
    return self.startResult;
}
- (int)stopRecording {
    self.stops++;
    [self.fixtureDelegate mediaRecorder:self stateDidChanged:self.fixtureInfo.channelId uid:self.fixtureInfo.uid state:3 reason:0]; return 0;
}
@end
__attribute__((objc_runtime_name("AgoraRtcEngineKit")))
@interface PCAgoraTestEngine : NSObject <PCAgoraEngine>
@property(nonatomic) int setupResult, nextStartResult;
@property(nonatomic) NSUInteger setups, creates, destroys, sdkJoins, sdkLeaves, playbackCalls, mixingCalls;
@property(nonatomic) NSInteger playbackVolume, mixingVolume;
@property(nonatomic) int playbackResult, mixingResult;
@property(nonatomic) BOOL mixingAvailable;
- (int)adjustPlaybackSignalVolume:(NSInteger)volume;
- (int)adjustAudioMixingPlayoutVolume:(NSInteger)volume;
- (int)getAudioMixingPlayoutVolume;
@property(nonatomic, strong) id lastToken, lastOptions;
@property(nonatomic) BOOL lastSuccessWasNil, joinSawSilent;
- (int)joinChannelByToken:(id)token channelId:(NSString *)channel uid:(NSUInteger)uid mediaOptions:(id)options joinSuccess:(PCAgoraJoinSuccess)success;
- (int)joinChannelExByToken:(id)token connection:(id)connection delegate:(id)delegate mediaOptions:(id)options joinSuccess:(PCAgoraJoinSuccess)success;
- (int)leaveChannel:(void (^)(id))callback;
- (int)leaveChannelEx:(id)connection leaveChannelBlock:(void (^)(id))callback;
@property(nonatomic, strong) NSMutableDictionary *nativeRecorders;
@property(nonatomic, strong) id lastCanvas, lastInfo;
@end
@implementation PCAgoraTestEngine
- (instancetype)init { if ((self = [super init])) { self.nativeRecorders = [NSMutableDictionary new]; self.playbackVolume = 100; self.mixingVolume = 100; self.mixingAvailable = YES; } return self; }
- (int)adjustPlaybackSignalVolume:(NSInteger)volume {
    self.playbackCalls++; if (volume < 0 || volume > 400) return -2;
    if (self.playbackResult == 0) self.playbackVolume = volume; return self.playbackResult;
}
- (int)adjustAudioMixingPlayoutVolume:(NSInteger)volume {
    self.mixingCalls++; if (volume < 0 || volume > 100) return -2;
    if (!self.mixingAvailable) return -3;
    if (self.mixingResult == 0) self.mixingVolume = volume; return self.mixingResult;
}
- (int)getAudioMixingPlayoutVolume { return self.mixingAvailable ? (int)self.mixingVolume : -3; }
- (int)joinChannelByToken:(id)token channelId:(NSString *)channel uid:(NSUInteger)uid mediaOptions:(id)options joinSuccess:(PCAgoraJoinSuccess)success {
    self.joinSawSilent = self.playbackVolume == 0 && self.mixingVolume == 0;
    self.sdkJoins++; self.lastToken = token; self.lastOptions = options; self.lastSuccessWasNil = success == nil;
    if (success != nil) success(channel, uid, 5); return 0;
}
- (int)joinChannelExByToken:(id)token connection:(PCAgoraTestConnection *)connection delegate:(id)delegate mediaOptions:(id)options joinSuccess:(PCAgoraJoinSuccess)success {
    self.joinSawSilent = self.playbackVolume == 0 && self.mixingVolume == 0;
    (void)delegate; self.sdkJoins++; self.lastToken = token; self.lastOptions = options; self.lastSuccessWasNil = success == nil;
    if (success != nil) success(connection.channelId, 1000, 5); return 0;
}
- (int)leaveChannel:(void (^)(id))callback { self.sdkLeaves++; if (callback != nil) callback(nil); return 0; }
- (int)leaveChannelEx:(id)connection leaveChannelBlock:(void (^)(id))callback { (void)connection; self.sdkLeaves++; if (callback != nil) callback(nil); return 0; }
- (int)setupRemoteVideo:(id)canvas { self.setups++; self.lastCanvas = canvas; return self.setupResult; }
- (int)setupRemoteVideoEx:(id)canvas connection:(id)connection { (void)connection; self.setups++; self.lastCanvas = canvas; return self.setupResult; }
- (id<PCAgoraRecorder>)createMediaRecorder:(PCAgoraTestInfo *)info {
    self.creates++; self.lastInfo = info;
    PCAgoraTestRecorder *recorder = [PCAgoraTestRecorder new]; recorder.fixtureInfo = info; recorder.startResult = self.nextStartResult;
    self.nativeRecorders[PCAgoraKey(info.channelId, info.uid)] = recorder; return recorder;
}
- (int)destroyMediaRecorder:(PCAgoraTestRecorder *)recorder {
    recorder.closed = YES; self.destroys++;
    [self.nativeRecorders removeObjectForKey:PCAgoraKey(recorder.fixtureInfo.channelId, recorder.fixtureInfo.uid)]; return 0;
}
@end
__attribute__((objc_runtime_name("Clapper.TRAgoraRtcManager")))
@interface PCAgoraTestManager : NSObject
@property(nonatomic) NSUInteger joins, leaves, offlines;
- (void)rtcEngine:(id)engine didJoinChannel:(NSString *)channel withUid:(NSUInteger)uid elapsed:(NSInteger)elapsed;
- (void)rtcEngine:(id)engine didLeaveChannelWithStats:(id)stats;
- (void)rtcEngine:(id)engine didOfflineOfUid:(NSUInteger)uid reason:(NSUInteger)reason;
@end
@implementation PCAgoraTestManager
- (void)rtcEngine:(id)engine didJoinChannel:(NSString *)channel withUid:(NSUInteger)uid elapsed:(NSInteger)elapsed { (void)engine; (void)channel; (void)uid; (void)elapsed; self.joins++; }
- (void)rtcEngine:(id)engine didLeaveChannelWithStats:(id)stats { (void)engine; (void)stats; self.leaves++; }
- (void)rtcEngine:(id)engine didOfflineOfUid:(NSUInteger)uid reason:(NSUInteger)reason { (void)engine; (void)uid; (void)reason; self.offlines++; }
@end
@interface PCAgoraTestView : UIView
@property(nonatomic, weak) UIWindow *fixtureWindow;
@property(nonatomic) BOOL fixtureKeyWindow, fixtureHidden;
@end
@implementation PCAgoraTestView
- (UIWindow *)window { return self.fixtureWindow; }
- (BOOL)isKeyWindow { return self.fixtureKeyWindow; }
- (BOOL)isHidden { return self.fixtureHidden || [super isHidden]; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCAgoraTestRoom : UIViewController
@property(nonatomic, strong) UIViewController *fixturePresented;
@end
@implementation PCAgoraTestRoom
- (UIViewController *)presentedViewController { return self.fixturePresented; }
@end
__attribute__((objc_runtime_name("Clapper.TRVideoLiveRoomController")))
@interface PCAgoraTestVideoRoom : PCAgoraTestRoom @end
@implementation PCAgoraTestVideoRoom @end
@interface PCAgoraTestUnrelatedVideoRoom : PCAgoraTestVideoRoom @end
@implementation PCAgoraTestUnrelatedVideoRoom @end
@interface PCAgoraTestBackend : PCAgoraRecordingBackend @end
@implementation PCAgoraTestBackend
- (CGFloat)sourceVideoAreaAllowingInactive:(BOOL)continuing {
    (void)continuing;
    return self.bound && self.canvas.uid == self.uid && self.canvas.view == self.videoView && self.channelState.channels[self.channel] != nil ? self.videoView.bounds.size.width * self.videoView.bounds.size.height : 0;
}
@end
static void PCAgoraPump(BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    assert(condition());
}
static void PCAgoraFlush(void) {
    __block BOOL done = NO; dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); PCAgoraPump(^BOOL{ return done; });
}
static PCAgoraTestBackend *PCAgoraMakeBackend(PCAgoraTestEngine *engine, PCAgoraTestCanvas *canvas, NSString *channel) {
    PCAgoraChannelState *state = PCAgoraState(engine, YES); state.channels[channel] = @1000;
    PCAgoraTestBackend *backend = [PCAgoraTestBackend new]; backend.engine = engine; backend.canvas = canvas; backend.videoView = canvas.view;
    backend.channel = channel; backend.uid = canvas.uid; backend.channelState = state; backend.bound = YES; backend.explicitChannel = YES;
    [state.backends addObject:backend]; return backend;
}
static NSURL *PCAgoraDestination(void) { return [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]]; }
static int (*PCAgoraOuterSetupOriginal)(id, SEL, id);
static int PCAgoraOuterSetup(id object, SEL selector, id canvas) { return PCAgoraOuterSetupOriginal(object, selector, canvas); }

int main(void) {
    @autoreleasepool {
        (void)PCAgoraRetry; (void)PCAgoraObservers;
        BOOL scoped = PCAgoraScope();
        assert(!PCAgoraInstall(NSObject.class, PCAgoraTestManager.class));
        assert(PCAgoraInstall(PCAgoraTestEngine.class, PCAgoraTestManager.class) == scoped);
        assert(PCAgoraInstall(PCAgoraTestEngine.class, PCAgoraTestManager.class) == scoped);
        PCAgoraTestEngine *engine = [PCAgoraTestEngine new]; PCAgoraTestManager *manager = [PCAgoraTestManager new];
        PCAgoraTestCanvas *canvas = [PCAgoraTestCanvas new]; canvas.uid = 42; canvas.view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        [engine setupRemoteVideo:canvas]; [manager rtcEngine:engine didJoinChannel:@"fixture-channel" withUid:1000 elapsed:5];
        assert(engine.setups == 1 && manager.joins == 1 && engine.lastCanvas == canvas);
        if (!scoped) {
            PCAgoraFlush(); assert(PCRecordedBackends.count == 0);
            assert(!PCSetAgoraLocalPlaybackMasked(YES) && engine.playbackCalls == 0 && engine.mixingCalls == 0);
            puts("Agora recording unrelated scope PASS"); return 0;
        }
        assert(PCAgoraPlaybackInstalled);
        NSObject *opaqueToken = [NSObject new], *opaqueOptions = [NSObject new]; __block NSUInteger sdkCompletions = 0;
        [engine joinChannelByToken:opaqueToken channelId:@"fixture-channel" uid:1000 mediaOptions:opaqueOptions joinSuccess:^(NSString *channel, NSUInteger uid, NSInteger elapsed) {
            assert([channel isEqualToString:@"fixture-channel"] && uid == 1000 && elapsed == 5); sdkCompletions++;
        }];
        assert(sdkCompletions == 1 && engine.lastToken == opaqueToken && engine.lastOptions == opaqueOptions && !engine.lastSuccessWasNil);
        [engine joinChannelByToken:opaqueToken channelId:@"fixture-channel" uid:1000 mediaOptions:opaqueOptions joinSuccess:nil];
        assert(engine.lastSuccessWasNil); // never insert a completion that suppresses the app's delegate
        PCAgoraFlush(); assert(PCRecordedBackends.count == 1);
        PCAgoraRecordingBackend *observed = PCRecordedBackends.firstObject;
        assert([observed.channel isEqualToString:@"fixture-channel"] && observed.uid == 42 && observed.canvas == canvas);
        PCAgoraOuterSetupOriginal = (void *)class_getMethodImplementation(PCAgoraTestEngine.class, sel_registerName("setupRemoteVideo:"));
        class_replaceMethod(PCAgoraTestEngine.class, sel_registerName("setupRemoteVideo:"), (IMP)PCAgoraOuterSetup, "i@:@");
        assert(PCAgoraInstall(PCAgoraTestEngine.class, PCAgoraTestManager.class));
        [engine setupRemoteVideo:canvas]; PCAgoraFlush(); assert(engine.setups == 2 && PCRecordedBackends.count == 1);
        assert([observed visibleVideoArea] == 0); // no real visible Live ancestry in a fixture

        PCAgoraTestBackend *backend = PCAgoraMakeBackend(engine, canvas, @"fixture-channel");
        __block NSUInteger completions = 0; __block NSError *completionError = nil; NSError *error = nil;
        NSURL *destination = PCAgoraDestination();
        assert([backend startToURL:destination completion:^(NSError *failure) { assert(NSThread.isMainThread); completions++; completionError = failure; } error:&error]);
        PCAgoraTestRecorder *recorder = (id)backend.recorder; PCAgoraFlush();
        assert(recorder.fixtureInfo.uid == 42 && [recorder.fixtureInfo.channelId isEqualToString:@"fixture-channel"] && recorder.fixtureInfo.type == 0);
        assert(recorder.fixtureConfig.streamType == 3 && recorder.fixtureConfig.containerFormat == 1 && recorder.fixtureConfig.maxDurationMs == 86400000);
        assert(recorder.fixtureDelegate == backend && backend.started && completions == 0);
        [backend mediaRecorder:recorder stateDidChanged:@"other-fixture-channel" uid:42 state:3 reason:0]; PCAgoraFlush(); assert(completions == 0);
        // Local mute never starts/stops or changes a recorder/subscription.
        assert([engine adjustPlaybackSignalVolume:75] == 0 && [engine adjustAudioMixingPlayoutVolume:40] == 0);
        PCAgoraFixturePrivacyMasked = YES; assert(PCSetAgoraLocalPlaybackMasked(YES));
        assert(engine.playbackVolume == 0 && engine.mixingVolume == 0 && recorder.starts == 1 && recorder.stops == 0 && backend.active);
        assert([engine adjustPlaybackSignalVolume:122] == 0 && [engine adjustAudioMixingPlayoutVolume:65] == 0);
        assert(engine.playbackVolume == 0 && engine.mixingVolume == 0);
        assert([engine adjustPlaybackSignalVolume:999] == -2); // invalid app calls preserve their errors
        engine.playbackResult = -7; assert([engine adjustPlaybackSignalVolume:200] == -7); engine.playbackResult = 0;
        PCAgoraFixturePrivacyMasked = NO; assert(PCSetAgoraLocalPlaybackMasked(NO));
        assert(engine.playbackVolume == 122 && engine.mixingVolume == 65 && recorder.stops == 0 && backend.active);
        [backend stop]; PCAgoraPump(^BOOL{ return completions == 1; });
        assert(recorder.closed && recorder.stops == 1 && recorder.fixtureDelegate == nil && completionError == nil && !backend.active);
        [backend stop]; PCAgoraFlush(); assert(completions == 1);
        [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];

        // Refuse a pair already owned by the app, before creating or changing its delegate.
        PCAgoraTestInfo *appInfo = [PCAgoraTestInfo new]; appInfo.uid = 42; appInfo.channelId = @"fixture-channel";
        PCAgoraTestRecorder *appRecorder = (id)[engine createMediaRecorder:appInfo]; NSObject *appDelegate = [NSObject new]; appRecorder.fixtureDelegate = appDelegate;
        NSUInteger creates = engine.creates;
        assert(![backend startToURL:PCAgoraDestination() completion:^(__unused NSError *failure) { assert(0); } error:&error]);
        assert(error.code == 412 && engine.creates == creates && appRecorder.fixtureDelegate == appDelegate && !appRecorder.closed);
        [engine destroyMediaRecorder:appRecorder];

        // A natural app factory for our active pair closes ours BEFORE its original call.
        completions = 0; completionError = nil; destination = PCAgoraDestination();
        assert([backend startToURL:destination completion:^(NSError *failure) { completions++; completionError = failure; } error:&error]);
        recorder = (id)backend.recorder; PCAgoraFlush();
        PCAgoraTestRecorder *replacement = (id)[engine createMediaRecorder:appInfo];
        assert(recorder.closed && recorder.fixtureDelegate == nil && !replacement.closed && replacement != recorder);
        PCAgoraPump(^BOOL{ return completions == 1; }); assert(completionError.code == 419);
        assert(engine.nativeRecorders[PCAgoraKey(@"fixture-channel", 42)] == replacement);
        [engine destroyMediaRecorder:replacement]; [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];

        engine.nextStartResult = -4; completions = 0;
        assert(![backend startToURL:PCAgoraDestination() completion:^(__unused NSError *failure) { completions++; } error:&error]);
        PCAgoraFlush(); assert(error.code == 414 && completions == 0 && !backend.active && backend.recorder == nil);
        engine.nextStartResult = 0;
        // Engines joining while masked are muted before media starts, then regain
        // the latest successful app volume, not an unconditional original 100.
        PCAgoraFixturePrivacyMasked = YES; assert(PCSetAgoraLocalPlaybackMasked(YES));
        PCAgoraTestEngine *lateEngine = [PCAgoraTestEngine new];
        [lateEngine joinChannelByToken:nil channelId:@"fixture-late" uid:1000 mediaOptions:nil joinSuccess:nil];
        assert(lateEngine.joinSawSilent && lateEngine.playbackVolume == 0 && lateEngine.mixingVolume == 0);
        assert([lateEngine adjustPlaybackSignalVolume:44] == 0 && lateEngine.playbackVolume == 0);
        PCAgoraTestEngine *lateExEngine = [PCAgoraTestEngine new];
        PCAgoraTestConnection *lateConnection = [PCAgoraTestConnection new]; lateConnection.channelId = @"fixture-late-ex";
        __block NSUInteger lateExCompletions = 0;
        [lateExEngine joinChannelExByToken:opaqueToken connection:lateConnection delegate:manager mediaOptions:opaqueOptions joinSuccess:^(NSString *channel, NSUInteger uid, NSInteger elapsed) {
            assert([channel isEqualToString:@"fixture-late-ex"] && uid == 1000 && elapsed == 5); lateExCompletions++;
        }];
        assert(lateExEngine.joinSawSilent && lateExCompletions == 1 && lateExEngine.lastToken == opaqueToken && lateExEngine.lastOptions == opaqueOptions);
        PCAgoraFixturePrivacyMasked = NO; assert(PCSetAgoraLocalPlaybackMasked(NO));
        assert(lateEngine.playbackVolume == 44 && lateEngine.mixingVolume == 100);
        // No local mixed file is not a failed silence operation.
        lateEngine.mixingAvailable = NO;
        PCAgoraFixturePrivacyMasked = YES; assert(PCSetAgoraLocalPlaybackMasked(YES));
        PCAgoraFixturePrivacyMasked = NO; assert(PCSetAgoraLocalPlaybackMasked(NO));

        // Two received canvases use independent native recorders, then the offline compositor.
        PCAgoraTestEngine *multiEngine = [PCAgoraTestEngine new];
        PCAgoraTestView *root = [[PCAgoraTestView alloc] initWithFrame:CGRectMake(0, 0, 800, 600)];
        PCAgoraTestView *left = [[PCAgoraTestView alloc] initWithFrame:CGRectMake(0, 0, 400, 600)];
        PCAgoraTestView *right = [[PCAgoraTestView alloc] initWithFrame:CGRectMake(400, 0, 400, 600)]; [root addSubview:left]; [root addSubview:right];
        PCAgoraTestCanvas *leftCanvas = [PCAgoraTestCanvas new], *rightCanvas = [PCAgoraTestCanvas new]; leftCanvas.uid = 51; leftCanvas.view = left; rightCanvas.uid = 52; rightCanvas.view = right;
        PCAgoraTestBackend *leftBackend = PCAgoraMakeBackend(multiEngine, leftCanvas, @"fixture-multi");
        PCAgoraTestBackend *rightBackend = PCAgoraMakeBackend(multiEngine, rightCanvas, @"fixture-multi");
        // Hide the earlier windowless test backend from the all-visible fixture.
        backend.bound = NO; observed.bound = NO;
        root.fixtureWindow = (id)root; left.fixtureWindow = (id)root; right.fixtureWindow = (id)root;
        leftBackend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible; completions = 0;
        assert([leftBackend startToURL:PCAgoraDestination() completion:^(NSError *failure) { assert(failure == nil); completions++; } error:&error]);
        PCAgoraFlush(); assert(leftBackend.group != nil && rightBackend.group == leftBackend.group && multiEngine.creates == 2);
        PCAgoraTestRecorder *leftRecorder = (id)leftBackend.recorder, *rightRecorder = (id)rightBackend.recorder;
        [leftBackend stop]; PCAgoraPump(^BOOL{ return completions == 1; });
        assert(leftRecorder.closed && rightRecorder.closed && PCCompositions == 1 && PCComposedParts == 2);
        assert(leftBackend.group == nil && rightBackend.group == nil);
        CGRect first = PCComposedRects.firstObject.CGRectValue, last = PCComposedRects.lastObject.CGRectValue;
        assert(fabs(first.size.width - 0.5) < 0.001 && fabs(last.size.width - 0.5) < 0.001 && fabs(first.origin.x + last.origin.x - 0.5) < 0.001);
        // A participant/source change stops all current members and never starts a replacement.
        completions = 0; NSUInteger createsBefore = multiEngine.creates;
        assert([leftBackend startToURL:PCAgoraDestination() completion:^(NSError *failure) { assert(failure == nil); completions++; } error:&error]);
        PCAgoraFlush(); [rightBackend invalidateSource]; PCAgoraPump(^BOOL{ return completions == 1; });
        assert(PCSourceStops > 0 && multiEngine.creates == createsBefore + 2 && leftBackend.group == nil);
        root.fixtureWindow = nil; left.fixtureWindow = nil; right.fixtureWindow = nil;
        [manager rtcEngine:engine didLeaveChannelWithStats:nil]; PCAgoraFlush(); assert(manager.leaves == 1 && !observed.bound);
        // Production geometry: losing key status blocks a NEW start, but not
        // continuity. Source identity, hidden views and actual modal UI still gate.
        PCAgoraTestEngine *geometryEngine = [PCAgoraTestEngine new];
        PCAgoraTestRoom *room = [PCAgoraTestRoom new];
        PCAgoraTestView *roomView = [[PCAgoraTestView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; room.view = roomView;
        PCAgoraTestView *mediaView = [[PCAgoraTestView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; [roomView addSubview:mediaView];
        PCAgoraTestCanvas *geometryCanvas = [PCAgoraTestCanvas new]; geometryCanvas.uid = 71; geometryCanvas.view = mediaView;
        PCAgoraRecordingBackend *realGeometry = [PCAgoraRecordingBackend new];
        realGeometry.engine = geometryEngine; realGeometry.canvas = geometryCanvas; realGeometry.videoView = mediaView;
        realGeometry.channel = @"fixture-geometry"; realGeometry.uid = 71; realGeometry.bound = YES;
        PCAgoraChannelState *geometryState = PCAgoraState(geometryEngine, YES); geometryState.channels[realGeometry.channel] = @1000;
        realGeometry.channelState = geometryState; [geometryState.backends addObject:realGeometry];
        roomView.fixtureWindow = (id)roomView; mediaView.fixtureWindow = (id)roomView;
        assert([realGeometry visibleVideoArea] == 0); // non-key window: no new recording
        PCAgoraFixturePrivacyMasked = YES; assert([realGeometry visibleVideoArea] > 0);
        PCAgoraFixturePrivacyMasked = NO; assert([realGeometry visibleVideoArea] == 0);
        realGeometry.active = YES; assert([realGeometry visibleVideoArea] > 0);
        assert([PCAgoraVisibleBackends(YES) containsObject:realGeometry]);
        mediaView.fixtureHidden = YES; assert([realGeometry visibleVideoArea] == 0); mediaView.fixtureHidden = NO;
        geometryCanvas.uid = 72; assert([realGeometry visibleVideoArea] == 0); geometryCanvas.uid = 71;
        room.fixturePresented = [UIViewController new]; assert([realGeometry visibleVideoArea] == 0); room.fixturePresented = nil;
        [geometryState.channels removeAllObjects]; assert([realGeometry visibleVideoArea] == 0);
        // The newer Live container also hosts native remote RTC canvases. It
        // must qualify before a recording starts, using the same binding and
        // window checks as the classic container, rather than a name prefix.
        geometryState.channels[realGeometry.channel] = @1000;
        realGeometry.active = NO; roomView.fixtureKeyWindow = YES;
        assert([realGeometry visibleVideoArea] > 0);
        PCAgoraTestVideoRoom *videoRoom = [PCAgoraTestVideoRoom new];
        roomView.fixtureWindow = nil; mediaView.fixtureWindow = nil;
        room.view = nil; videoRoom.view = roomView;
        roomView.fixtureWindow = (id)roomView; mediaView.fixtureWindow = (id)roomView;
        assert(PCAgoraRoom(videoRoom) && [realGeometry visibleVideoArea] > 0);
        assert(PCCountAgoraLiveVideoSources(videoRoom) == 1 && PCCountAgoraLiveVideoSources(room) == 0);
        __block NSUInteger backgroundSources = 1;
        dispatch_semaphore_t counted = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ backgroundSources = PCCountAgoraLiveVideoSources(videoRoom); dispatch_semaphore_signal(counted); });
        assert(dispatch_semaphore_wait(counted, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
        assert(backgroundSources == 0);
        roomView.fixtureKeyWindow = NO;
        assert([realGeometry visibleVideoArea] == 0 && PCCountAgoraLiveVideoSources(videoRoom) == 1);
        roomView.fixtureKeyWindow = YES;
        mediaView.fixtureHidden = YES; assert([realGeometry visibleVideoArea] == 0 && PCCountAgoraLiveVideoSources(videoRoom) == 0); mediaView.fixtureHidden = NO;
        videoRoom.fixturePresented = [UIViewController new]; assert([realGeometry visibleVideoArea] == 0); videoRoom.fixturePresented = nil;
        geometryCanvas.uid = 72; assert([realGeometry visibleVideoArea] == 0); geometryCanvas.uid = 71;
        PCAgoraTestUnrelatedVideoRoom *unrelatedRoom = [PCAgoraTestUnrelatedVideoRoom new];
        roomView.fixtureWindow = nil; mediaView.fixtureWindow = nil;
        videoRoom.view = nil; unrelatedRoom.view = roomView;
        roomView.fixtureWindow = (id)roomView; mediaView.fixtureWindow = (id)roomView;
        assert(!PCAgoraRoom(unrelatedRoom) && [realGeometry visibleVideoArea] == 0);
        realGeometry.active = NO; roomView.fixtureWindow = nil; mediaView.fixtureWindow = nil;
        puts("Agora native recording ownership, lifecycle, close, multi-canvas, classic/new Live containers and inactive continuity PASS");
    }
    return 0;
}
