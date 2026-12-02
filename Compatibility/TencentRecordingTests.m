// SPDX-License-Identifier: GPL-3.0-or-later
// Exercise the production hooks against SDK-shaped fixtures. No RTC, account,
// playback URL, microphone, or screen capture is used.
#define PC_TENCENT_RECORDING_TEST 1
#import "ClapperTencentRecording.m"
#import <assert.h>

static NSUInteger PCFixtureDraws, PCFixtureStops, PCFixtureRegistrations;
static id PCFixtureLastWriter;
static BOOL PCFixturePrivacyMasked;
NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"PCTencentFixtureAudioStatusChanged";
BOOL PCClapperPrivacyIsMasked(void) { return PCFixturePrivacyMasked; }
void PCRegisterLiveRecordingBackend(id<PCLiveRecordingBackend> backend) { assert(backend != nil); PCFixtureRegistrations++; }
void PCStopLiveRecordingForSourceChange(id<PCLiveRecordingBackend> backend) { PCFixtureStops++; [backend stop]; }
BOOL PCLiveRecordingIsActive(void) { return NO; }
NSError *PCLiveRecordingError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"PCTencentFixture" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}

@interface PCClapperRecordingWriter ()
@property(nonatomic) NSUInteger fixtureVideo, fixtureAudio;
@property(nonatomic) CGSize fixtureSize;
@property(nonatomic, strong) NSLock *fixtureLock;
@property(nonatomic, strong) NSData *fixturePCM;
@end
@implementation PCClapperRecordingWriter
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
    return [self initWithURL:url allowReplacingExistingFile:NO error:error];
}
- (instancetype)initWithURL:(NSURL *)url allowReplacingExistingFile:(BOOL)allow error:(NSError **)error {
    (void)error; assert(url.isFileURL && !allow);
    if ((self = [super init])) { self.fixtureLock = [NSLock new]; PCFixtureLastWriter = self; }
    return self;
}
- (NSError *)error { return nil; }
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer hostTime:(uint64_t)time {
    return [self appendPixelBuffer:buffer rotationDegrees:0 hostTime:time];
}
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer rotationDegrees:(NSInteger)rotation hostTime:(uint64_t)time {
    assert(time != 0 && PCFixtureDraws > 0 && (rotation == 0 || rotation == 90 || rotation == 180 || rotation == 270));
    [self.fixtureLock lock]; self.fixtureVideo++;
    self.fixtureSize = CGSizeMake(CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer));
    [self.fixtureLock unlock]; return YES;
}
- (BOOL)appendPCM16:(NSData *)data sampleRate:(NSInteger)rate channels:(NSInteger)channels hostTime:(uint64_t)time {
    assert(data.length > 0 && rate == 48000 && channels == 1 && time > 0);
    [self.fixtureLock lock]; self.fixtureAudio++; self.fixturePCM = [NSData dataWithBytes:data.bytes length:data.length];
    [self.fixtureLock unlock]; return YES;
}
- (void)finishWithCompletion:(void (^)(NSError *))completion { dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); }); }
- (void)cancel {}
@end

__attribute__((objc_runtime_name("IXCDisplayLayerView")))
@interface PCTencentFixtureView : UIView
- (BOOL)drawFrame:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation;
@end
@implementation PCTencentFixtureView
- (BOOL)drawFrame:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation {
    (void)buffer; (void)rotation; PCFixtureDraws++; return YES;
}
@end
__attribute__((objc_runtime_name("IRTCAudioFrame")))
@interface PCTencentFixtureAudio : NSObject
@property(nonatomic, strong) NSData *data;
@property(nonatomic) NSInteger sampleRate;
@property(nonatomic) int channels;
@end
@implementation PCTencentFixtureAudio @end
__attribute__((objc_runtime_name("IRTCCloud")))
@interface PCTencentFixtureCloud : NSObject
@property(nonatomic, weak) id fixtureDelegate;
@property(nonatomic) NSUInteger remoteCalls, stopCalls;
- (id)initMainCloud;
- (id)initSubCloudWithMainCloud:(id)cloud;
- (void)setAudioFrameDelegate:(id)delegate;
- (void)startRemoteView:(id)user streamType:(NSInteger)stream view:(UIView *)view;
- (void)startRemoteView:(id)user view:(UIView *)view;
- (void)updateRemoteView:(UIView *)view streamType:(NSInteger)stream forUser:(id)user;
- (void)stopAllRemoteView;
- (void)exitRoom;
@end
@implementation PCTencentFixtureCloud
- (instancetype)init { return [super init]; }
- (id)initMainCloud { return [self init]; }
- (id)initSubCloudWithMainCloud:(id)cloud { (void)cloud; return [self init]; }
- (void)setAudioFrameDelegate:(id)delegate { self.fixtureDelegate = delegate; }
- (void)startRemoteView:(id)user streamType:(NSInteger)stream view:(UIView *)view { (void)user; (void)stream; (void)view; self.remoteCalls++; }
- (void)startRemoteView:(id)user view:(UIView *)view { (void)user; (void)view; self.remoteCalls++; }
- (void)updateRemoteView:(UIView *)view streamType:(NSInteger)stream forUser:(id)user { (void)view; (void)stream; (void)user; self.remoteCalls++; }
- (void)stopAllRemoteView { self.stopCalls++; }
- (void)exitRoom { self.stopCalls++; }
@end
@interface PCTencentFixtureObserver : NSObject
@property(nonatomic) NSUInteger mixed, optional;
@property(nonatomic, strong) NSData *replaceData;
- (void)onMixedPlayAudioFrame:(id)frame;
- (void)optionalFixture:(id)frame;
@end
@implementation PCTencentFixtureObserver
- (void)onMixedPlayAudioFrame:(id)frame {
    assert(frame != nil); self.mixed++;
    if (self.replaceData != nil) ((void (*)(id, SEL, id))objc_msgSend)(frame, sel_registerName("setData:"), self.replaceData);
}
- (void)optionalFixture:(id)frame { assert(frame != nil); self.optional++; }
@end

// Visibility/rect sampling is deterministic and remains on main in this
// fixture. Rendering, buffer copying, and composition use production code.
@interface PCTencentFixtureBackend : PCTencentRecordingBackend
@property(nonatomic, strong) UIViewController *fixtureRoom;
@end
@implementation PCTencentFixtureBackend
- (CGFloat)areaForState:(PCTencentVideoState *)state now:(uint64_t)time {
    (void)time; assert(NSThread.isMainThread);
    UIView *view = state.view;
    if (view == nil || view.hidden) return 0;
    UIView *container = view;
    id cloud = nil;
    while (container != nil && cloud == nil) {
        cloud = [self.remoteClouds objectForKey:container];
        if (cloud == nil) container = container.superview;
    }
    state.remoteContainer = container; state.cloud = cloud; state.room = self.fixtureRoom;
    state.visibleRect = view.frame;
    return cloud == nil ? 0 : view.frame.size.width * view.frame.size.height;
}
@end

// Use the production ancestry and geometry gate as well as the SDK-shaped
// renderer fixture, without creating a native UIWindow before UIApplicationMain.
@interface PCTencentGeometryView : UIView
@property(nonatomic, weak) UIWindow *fixtureWindow;
@property(nonatomic) BOOL fixtureHidden;
@property(nonatomic) BOOL fixtureNonKey;
@end
@implementation PCTencentGeometryView
- (UIWindow *)window { return self.fixtureWindow; }
- (BOOL)isKeyWindow { return !self.fixtureNonKey; }
- (BOOL)isHidden { return self.fixtureHidden || [super isHidden]; }
- (UIWindowScene *)windowScene { return nil; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveRoomViewController")))
@interface PCTencentGeometryRoom : UIViewController
@property(nonatomic, strong) UIViewController *fixturePresented;
@property(nonatomic) BOOL fixtureDismissing;
@end
@implementation PCTencentGeometryRoom
- (UIViewController *)presentedViewController { return self.fixturePresented; }
- (BOOL)isBeingDismissed { return self.fixtureDismissing; }
@end
__attribute__((objc_runtime_name("_TtC7Clapper25TRVideoLiveRoomController")))
@interface PCTencentGeometryVideoRoom : PCTencentGeometryRoom @end
@implementation PCTencentGeometryVideoRoom @end
@interface PCTencentGeometryUnrelatedRoom : PCTencentGeometryVideoRoom @end
@implementation PCTencentGeometryUnrelatedRoom @end

static void PCFixturePump(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done() && limit.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    assert(done());
}
static CVPixelBufferRef PCFixturePixels(void) {
    CVPixelBufferRef buffer = NULL;
    assert(CVPixelBufferCreate(kCFAllocatorDefault, 8, 8, kCVPixelFormatType_32BGRA,
        (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}}, &buffer) == kCVReturnSuccess);
    assert(CVPixelBufferLockBaseAddress(buffer, 0) == kCVReturnSuccess);
    memset(CVPixelBufferGetBaseAddress(buffer), 91, CVPixelBufferGetBytesPerRow(buffer) * 8);
    CVPixelBufferUnlockBaseAddress(buffer, 0); return buffer;
}
int main(void) {
    @autoreleasepool {
        PCTencentFixtureCloud *preexisting = [PCTencentFixtureCloud new];
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        assert(PCTencentInstall() == scoped); assert(PCTencentInstall() == scoped);
        if (!scoped) { assert(PCFixtureRegistrations == 0); puts("Tencent recording unrelated scope PASS"); return 0; }
        assert(PCFixtureRegistrations == 1 && PCTencentState(preexisting, NO) == nil);
        PCTencentFixtureBackend *backend = [PCTencentFixtureBackend new];
        backend.fixtureRoom = [UIViewController new]; PCTencentBackend = backend;
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 16, 8)];
        PCTencentFixtureView *left = [[PCTencentFixtureView alloc] initWithFrame:CGRectMake(0, 0, 8, 8)];
        PCTencentFixtureView *right = [[PCTencentFixtureView alloc] initWithFrame:CGRectMake(8, 0, 8, 8)];
        [container addSubview:left]; [container addSubview:right];
        left.userInteractionEnabled = NO;
        CVPixelBufferRef pixels = PCFixturePixels();
        [preexisting startRemoteView:nil view:container]; [left drawFrame:pixels rotation:0];
        NSError *error = nil;
        NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        assert(![backend startToURL:url completion:^(NSError *failure) { (void)failure; assert(NO); } error:&error] && error != nil);
        PCTencentFixtureCloud *cloud = [PCTencentFixtureCloud new];
        PCTencentFixtureObserver *first = [PCTencentFixtureObserver new], *second = [PCTencentFixtureObserver new];
        [cloud setAudioFrameDelegate:first]; [cloud startRemoteView:nil streamType:0 view:container];
        [left drawFrame:pixels rotation:0]; [right drawFrame:pixels rotation:0];
        assert(cloud.remoteCalls == 1 && [backend visibleVideoArea] == 64);
        __block BOOL completed = NO;
        backend.recordingVideoMode = PCLiveRecordingVideoModePrimary;
        assert([backend startToURL:url completion:^(NSError *failure) { assert(failure == nil); completed = YES; } error:&error]);
        assert(cloud.fixtureDelegate != first && [cloud.fixtureDelegate respondsToSelector:@selector(optionalFixture:)]);
        [cloud.fixtureDelegate optionalFixture:cloud]; assert(first.optional == 1);
        assert(![cloud.fixtureDelegate respondsToSelector:sel_registerName("onCapturedAudioFrame:")]);
        [cloud setAudioFrameDelegate:second]; assert(cloud.fixtureDelegate != second);
        PCTencentFixtureAudio *audio = [PCTencentFixtureAudio new]; audio.data = [NSMutableData dataWithLength:1920]; audio.sampleRate = 48000; audio.channels = 1;
        [cloud.fixtureDelegate onMixedPlayAudioFrame:audio]; assert(second.mixed == 1);
        PCClapperRecordingWriter *writer = PCFixtureLastWriter;
        [(PCTencentFixtureView *)backend.source.view drawFrame:pixels rotation:1];
        assert(writer.fixtureVideo == 1 && writer.fixtureAudio == 1);
        [backend stop]; PCFixturePump(^BOOL{ return completed; }); assert(cloud.fixtureDelegate == second);
        backend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible; completed = NO;
        assert([backend startToURL:url completion:^(NSError *failure) { assert(failure == nil); completed = YES; } error:&error]);
        writer = PCFixtureLastWriter;
        dispatch_queue_t worker = dispatch_queue_create("io.playcover.tencent.fixture", DISPATCH_QUEUE_SERIAL);
        dispatch_sync(worker, ^{ [left drawFrame:pixels rotation:0]; [right drawFrame:pixels rotation:0]; [(PCTencentFixtureView *)backend.source.view drawFrame:pixels rotation:0]; [cloud.fixtureDelegate onMixedPlayAudioFrame:audio]; });
        PCFixturePump(^BOOL{ return writer.fixtureVideo > 0; });
        assert(writer.fixtureSize.width == 8 && writer.fixtureSize.height == 4 && writer.fixtureAudio == 1);
        // Cached input owns independent storage, including a later SDK reuse.
        for (PCTencentVideoState *state in backend.videos.objectEnumerator) if (state.cachedPixels != NULL) assert(state.cachedPixels != pixels);
        [cloud exitRoom]; PCFixturePump(^BOOL{ return completed; });
        assert(cloud.stopCalls == 1 && PCFixtureStops == 1 && cloud.fixtureDelegate == second);
        // The mask alone owns a proxy, and starting/stopping a writer must not
        // release that proxy until the mask ends. Native bytes remain writable
        // through the immutable NSData wrapper used by the real SDK bridge.
        [preexisting setAudioFrameDelegate:nil]; preexisting = nil;
        [backend.remoteClouds removeAllObjects];
        [cloud startRemoteView:nil streamType:0 view:container];
        [left drawFrame:pixels rotation:0]; [right drawFrame:pixels rotation:0];
        PCFixturePrivacyMasked = YES; assert(PCSetTencentLocalPlaybackMasked(YES));
        assert(PCTencentAllowsInactiveRoom(backend, backend.fixtureRoom));
        assert(!PCTencentAllowsInactiveRoom(backend, [UIViewController new]));
        assert(cloud.fixtureDelegate != second);
        NSMutableData *backing = [NSMutableData dataWithLength:1920]; memset(backing.mutableBytes, 37, backing.length);
        audio.data = [NSData dataWithBytesNoCopy:backing.mutableBytes length:backing.length freeWhenDone:NO];
        [cloud.fixtureDelegate onMixedPlayAudioFrame:audio];
        assert(((const unsigned char *)backing.bytes)[0] == 0);
        PCTencentFixtureCloud *createdMasked = [PCTencentFixtureCloud new];
        assert(createdMasked.fixtureDelegate != nil);
        [createdMasked setAudioFrameDelegate:first]; assert(createdMasked.fixtureDelegate != first);
        backend.recordingVideoMode = PCLiveRecordingVideoModePrimary; completed = NO;
        assert([backend startToURL:url completion:^(NSError *failure) { assert(failure == nil); completed = YES; } error:&error]);
        writer = PCFixtureLastWriter;
        PCFixturePrivacyMasked = NO;
        assert(PCTencentAllowsInactiveRoom(backend, backend.fixtureRoom));
        assert(!PCTencentAllowsInactiveRoom(backend, [UIViewController new]));
        PCFixturePrivacyMasked = YES;
        memset(backing.mutableBytes, 53, backing.length);
        audio.data = [NSData dataWithBytesNoCopy:backing.mutableBytes length:backing.length freeWhenDone:NO];
        [cloud.fixtureDelegate onMixedPlayAudioFrame:audio];
        assert(((const unsigned char *)backing.bytes)[0] == 0);
        assert(((const unsigned char *)writer.fixturePCM.bytes)[0] == 53);
        [(PCTencentFixtureView *)backend.source.view drawFrame:pixels rotation:0];
        [backend stop]; PCFixturePump(^BOOL{ return completed; }); assert(cloud.fixtureDelegate != second);
        // A delegate may replace frame.data; SDK playback still points at the
        // original wrapper. Zero the original backing, preserve delegate data.
        second.replaceData = [NSMutableData dataWithLength:1920];
        memset((void *)second.replaceData.bytes, 71, second.replaceData.length);
        memset(backing.mutableBytes, 89, backing.length);
        audio.data = [NSData dataWithBytesNoCopy:backing.mutableBytes length:backing.length freeWhenDone:NO];
        [cloud.fixtureDelegate onMixedPlayAudioFrame:audio];
        assert(((const unsigned char *)backing.bytes)[0] == 0 && ((const unsigned char *)second.replaceData.bytes)[0] == 71);
        second.replaceData = nil;
        PCFixturePrivacyMasked = NO; assert(PCSetTencentLocalPlaybackMasked(NO));
        assert(cloud.fixtureDelegate == second && createdMasked.fixtureDelegate == first);
        assert(!PCTencentAllowsInactiveRoom(backend, backend.fixtureRoom));
        // Turning the mask off while recording retains observation, and the
        // final stop restores the latest app delegate (including nil).
        completed = NO; assert([backend startToURL:url completion:^(NSError *failure) { assert(failure == nil); completed = YES; } error:&error]);
        PCFixturePrivacyMasked = YES; assert(PCSetTencentLocalPlaybackMasked(YES));
        [cloud setAudioFrameDelegate:nil]; assert(cloud.fixtureDelegate != nil);
        PCFixturePrivacyMasked = NO; assert(PCSetTencentLocalPlaybackMasked(NO)); assert(cloud.fixtureDelegate != nil);
        memset(backing.mutableBytes, 97, backing.length);
        audio.data = [NSData dataWithBytesNoCopy:backing.mutableBytes length:backing.length freeWhenDone:NO];
        [cloud.fixtureDelegate onMixedPlayAudioFrame:audio];
        assert(((const unsigned char *)backing.bytes)[0] == 97);
        [backend stop]; PCFixturePump(^BOOL{ return completed; }); assert(cloud.fixtureDelegate == nil);
        [cloud setAudioFrameDelegate:second];
        // Unknown pre-hook delegates fail closed and notify once without any
        // metadata, credentials, frame bytes, or filenames in the notification.
        __block NSUInteger failures = 0;
        id failureObserver = [NSNotificationCenter.defaultCenter addObserverForName:PCClapperPrivacyAudioStatusChanged
            object:nil queue:nil usingBlock:^(NSNotification *notification) {
                assert(NSThread.isMainThread && notification.object == nil && notification.userInfo == nil); failures++;
            }];
        PCTencentFixtureCloud *unknown = [PCTencentFixtureCloud new];
        PCTencentState(unknown, NO).delegateKnown = NO;
        PCFixturePrivacyMasked = YES; assert(!PCSetTencentLocalPlaybackMasked(YES));
        PCFixturePump(^BOOL{ return failures == 1; });
        assert(unknown.fixtureDelegate == nil);
        PCFixturePrivacyMasked = NO; assert(!PCSetTencentLocalPlaybackMasked(NO));
        // A queued failure from an earlier mask generation must not leak into
        // a successful OFF→ON transition before the main queue drains.
        PCFixturePrivacyMasked = YES; assert(!PCSetTencentLocalPlaybackMasked(YES));
        PCFixturePrivacyMasked = NO; assert(!PCSetTencentLocalPlaybackMasked(NO));
        [unknown setAudioFrameDelegate:nil];
        PCFixturePrivacyMasked = YES; assert(PCSetTencentLocalPlaybackMasked(YES));
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        assert(failures == 1);
        PCFixturePrivacyMasked = NO; assert(PCSetTencentLocalPlaybackMasked(NO));
        [NSNotificationCenter.defaultCenter removeObserver:failureObserver];
        PCTencentFixtureCloud *other = [PCTencentFixtureCloud new]; [other startRemoteView:nil view:right];
        [left drawFrame:pixels rotation:0]; [right drawFrame:pixels rotation:0]; error = nil;
        backend.recordingVideoMode = PCLiveRecordingVideoModeAllVisible;
        assert(![backend startToURL:url completion:^(NSError *failure) { (void)failure; assert(NO); } error:&error] && error != nil);
        PCTencentRecordingBackend *geometry = [PCTencentRecordingBackend new];
        PCTencentGeometryRoom *classicRoom = [PCTencentGeometryRoom new];
        PCTencentGeometryView *root = [[PCTencentGeometryView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        PCTencentGeometryView *remote = [[PCTencentGeometryView alloc] initWithFrame:CGRectMake(0, 0, 8, 8)];
        classicRoom.view = root; [root addSubview:remote];
        root.fixtureWindow = (id)root; remote.fixtureWindow = (id)root;
        [geometry.remoteClouds setObject:cloud forKey:remote];
        PCTencentVideoState *video = [PCTencentVideoState new]; video.view = remote;
        uint64_t now = mach_absolute_time(); video.lastFrame = now;
        assert([geometry areaForState:video now:now] == 64 && video.room == classicRoom);
        PCTencentGeometryVideoRoom *videoRoom = [PCTencentGeometryVideoRoom new];
        root.fixtureWindow = nil; remote.fixtureWindow = nil;
        classicRoom.view = nil; videoRoom.view = root;
        root.fixtureWindow = (id)root; remote.fixtureWindow = (id)root;
        assert(PCTencentRoom(videoRoom) && [geometry areaForState:video now:now] == 64 && video.room == videoRoom);
        [geometry.videos setObject:video forKey:remote];
        PCTencentBackend = geometry;
        assert(PCCountTencentLiveVideoSources(videoRoom) == 1 && PCCountTencentLiveVideoSources(classicRoom) == 0);
        __block NSUInteger backgroundSources = 1;
        dispatch_semaphore_t counted = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ backgroundSources = PCCountTencentLiveVideoSources(videoRoom); dispatch_semaphore_signal(counted); });
        assert(dispatch_semaphore_wait(counted, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
        assert(backgroundSources == 0);
        root.fixtureNonKey = YES;
        assert([geometry areaForState:video now:now] == 0 && PCCountTencentLiveVideoSources(videoRoom) == 1);
        root.fixtureNonKey = NO;
        remote.fixtureHidden = YES; assert([geometry areaForState:video now:now] == 0 && PCCountTencentLiveVideoSources(videoRoom) == 0); remote.fixtureHidden = NO;
        videoRoom.fixturePresented = [UIViewController new]; assert([geometry areaForState:video now:now] == 0); videoRoom.fixturePresented = nil;
        videoRoom.fixtureDismissing = YES; assert([geometry areaForState:video now:now] == 0); videoRoom.fixtureDismissing = NO;
        video.lastFrame = 1; assert([geometry areaForState:video now:now] == 0); video.lastFrame = now;
        [geometry.remoteClouds removeAllObjects]; assert([geometry areaForState:video now:now] == 0);
        [geometry.remoteClouds setObject:cloud forKey:remote];
        PCTencentGeometryUnrelatedRoom *unrelatedRoom = [PCTencentGeometryUnrelatedRoom new];
        root.fixtureWindow = nil; remote.fixtureWindow = nil;
        videoRoom.view = nil; unrelatedRoom.view = root;
        root.fixtureWindow = (id)root; remote.fixtureWindow = (id)root;
        assert(!PCTencentRoom(unrelatedRoom) && [geometry areaForState:video now:now] == 0);
        root.fixtureWindow = nil; remote.fixtureWindow = nil;
        PCTencentBackend = backend;
        CVPixelBufferRelease(pixels);
        puts("Tencent recording primary/composition/audio ownership and classic/new Live containers PASS");
    }
    return 0;
}
