// SPDX-License-Identifier: GPL-3.0-or-later
// Observe already-rendered Tencent video and mixed playback PCM. Never install
// custom video rendering, start a channel, capture a microphone, or read URLs.
#import "ClapperLiveRecording.h"
#import "ClapperRecordingWriter.h"
#import "ClapperRecordingComposition.h"
#import "ClapperPrivacy.h"
#import <CoreVideo/CoreVideo.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <mach/mach_time.h>
#import <os/log.h>
#import <math.h>
#import <string.h>
#import <stdatomic.h>

@class PCTencentRecordingBackend;
static PCTencentRecordingBackend *PCTencentBackend;
static BOOL PCTencentInstalled;
static BOOL (*PCTencentOriginalDraw)(UIView *, SEL, CVPixelBufferRef, NSUInteger);
static void (*PCTencentOriginalAudioSetter)(id, SEL, id);
static id (*PCTencentOriginalInit)(id, SEL);
static id (*PCTencentOriginalMainInit)(id, SEL);
static id (*PCTencentOriginalSubInit)(id, SEL, id);
static void (*PCTencentOriginalRemote)(id, SEL, id, NSInteger, UIView *);
static void (*PCTencentOriginalRemoteLegacy)(id, SEL, id, UIView *);
static void (*PCTencentOriginalUpdate)(id, SEL, UIView *, NSInteger, id);
static void (*PCTencentOriginalStopAll)(id, SEL);
static void (*PCTencentOriginalExit)(id, SEL);
static char PCTencentCloudKey;
static Class PCTencentAudioFrameClass;
static NSLock *PCTencentCloudsLock;
static NSHashTable *PCTencentClouds;
static atomic_bool PCTencentPlaybackMasked;
static atomic_bool PCTencentMaskFailureReported;
static atomic_uint PCTencentMaskGeneration;
static BOOL PCTencentRefreshAudioProxy(id cloud, BOOL forceSetter);

static void PCTencentReportMaskFailure(void) {
    unsigned int generation = atomic_load(&PCTencentMaskGeneration);
    if (!atomic_load(&PCTencentPlaybackMasked) || atomic_exchange(&PCTencentMaskFailureReported, true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (atomic_load(&PCTencentPlaybackMasked) && atomic_load(&PCTencentMaskFailureReported) &&
            atomic_load(&PCTencentMaskGeneration) == generation)
            [NSNotificationCenter.defaultCenter postNotificationName:PCClapperPrivacyAudioStatusChanged object:nil];
    });
}

// SDK buffers may be reused immediately after the renderer callback. A bounded
// cache owns independent pixel storage; no view snapshot enters this path.
static CVPixelBufferRef PCTencentCopyPixels(CVPixelBufferRef source) {
    OSType format = CVPixelBufferGetPixelFormatType(source);
    size_t width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source);
    if (width < 2 || height < 2 || width > 4096 || height > 4096 ||
        (format != kCVPixelFormatType_32BGRA && format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange &&
         format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)) return NULL;
    CVPixelBufferRef copy = NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, format,
        (__bridge CFDictionaryRef)attributes, &copy) != kCVReturnSuccess) return NULL;
    if (CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        CVPixelBufferRelease(copy); return NULL;
    }
    if (CVPixelBufferLockBaseAddress(copy, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(copy); return NULL;
    }
    BOOL valid = YES;
    size_t planes = CVPixelBufferGetPlaneCount(source);
    if (planes != CVPixelBufferGetPlaneCount(copy)) valid = NO;
    for (size_t plane = 0; valid && plane < MAX(planes, (size_t)1); plane++) {
        void *input = planes ? CVPixelBufferGetBaseAddressOfPlane(source, plane) : CVPixelBufferGetBaseAddress(source);
        void *output = planes ? CVPixelBufferGetBaseAddressOfPlane(copy, plane) : CVPixelBufferGetBaseAddress(copy);
        size_t inputRow = planes ? CVPixelBufferGetBytesPerRowOfPlane(source, plane) : CVPixelBufferGetBytesPerRow(source);
        size_t outputRow = planes ? CVPixelBufferGetBytesPerRowOfPlane(copy, plane) : CVPixelBufferGetBytesPerRow(copy);
        size_t rows = planes ? CVPixelBufferGetHeightOfPlane(source, plane) : height;
        size_t bytes = planes ? CVPixelBufferGetWidthOfPlane(source, plane) * (plane == 1 ? 2 : 1) : width * 4;
        if (input == NULL || output == NULL || inputRow < bytes || outputRow < bytes) { valid = NO; break; }
        for (size_t row = 0; row < rows; row++) {
            memcpy((unsigned char *)output + row * outputRow, (unsigned char *)input + row * inputRow, bytes);
        }
    }
    CVPixelBufferUnlockBaseAddress(copy, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    if (!valid) { CVPixelBufferRelease(copy); return NULL; }
    return copy;
}

static BOOL PCTencentScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static BOOL PCTencentRoom(UIResponder *responder) {
    const char *name = responder != nil ? class_getName(object_getClass(responder)) : "";
    // Both native Live containers can own an already-bound RTC renderer. The
    // room name alone never supplies a source: binding, geometry and recent
    // decoder output are still required by areaForState:now: below.
    return strcmp(name, "Clapper.TRLiveRoomViewController") == 0 ||
        strcmp(name, "_TtC7Clapper24TRLiveRoomViewController") == 0 ||
        strcmp(name, "Clapper.TRVideoLiveRoomController") == 0 ||
        strcmp(name, "_TtC7Clapper25TRVideoLiveRoomController") == 0;
}
static double PCTencentSeconds(uint64_t ticks) {
    static mach_timebase_info_data_t scale;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mach_timebase_info(&scale); });
    return (double)ticks * scale.numer / scale.denom / 1e9;
}
static void PCTencentOnMain(dispatch_block_t action) {
    if (NSThread.isMainThread) action(); else dispatch_async(dispatch_get_main_queue(), action);
}
static BOOL PCTencentMethod(Method method, const char *result, NSArray<NSString *> *arguments) {
    if (method == NULL || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char type[128] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    method_getArgumentType(method, 0, type, sizeof(type));
    if (strcmp(type, "@") != 0) return NO;
    method_getArgumentType(method, 1, type, sizeof(type));
    if (strcmp(type, ":") != 0) return NO;
    for (NSUInteger index = 0; index < arguments.count; index++) {
        method_getArgumentType(method, (unsigned int)index + 2, type, sizeof(type));
        if (strcmp(type, arguments[index].UTF8String) != 0) return NO;
    }
    return YES;
}

@interface PCTencentAudioProxy : NSObject
@property(nonatomic, weak) id original;
@property(nonatomic, weak) id cloud;
- (void)onMixedPlayAudioFrame:(id)frame;
@end
@interface PCTencentCloudState : NSObject
@property(nonatomic) BOOL delegateKnown;
@property(nonatomic, weak) id originalDelegate;
@property(nonatomic, strong) PCTencentAudioProxy *proxy;
@end
@implementation PCTencentCloudState @end

static PCTencentCloudState *PCTencentState(id cloud, BOOL create) {
    if (cloud == nil) return nil;
    @synchronized(cloud) {
        PCTencentCloudState *state = objc_getAssociatedObject(cloud, &PCTencentCloudKey);
        if (state == nil && create) {
            state = [PCTencentCloudState new];
            objc_setAssociatedObject(cloud, &PCTencentCloudKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [PCTencentCloudsLock lock]; [PCTencentClouds addObject:cloud]; [PCTencentCloudsLock unlock];
        }
        return state;
    }
}

@interface PCTencentVideoState : NSObject
@property(nonatomic, weak) UIView *view;
@property(nonatomic, weak) UIView *remoteContainer;
@property(nonatomic, weak) id cloud;
@property(nonatomic, weak) UIViewController *room;
@property(nonatomic) uint64_t lastFrame;
@property(nonatomic) CGFloat area;
@property(nonatomic) BOOL permitted;
@property(nonatomic) uint64_t visibilityTime;
@property(nonatomic) CGRect visibleRect;
@property(nonatomic) CGRect normalizedRect;
@property(nonatomic) CVPixelBufferRef cachedPixels;
@property(nonatomic) NSInteger rotationDegrees;
@end
@implementation PCTencentVideoState
- (void)setCachedPixels:(CVPixelBufferRef)pixels {
    if (_cachedPixels == pixels) return;
    if (pixels != NULL) CVPixelBufferRetain(pixels);
    if (_cachedPixels != NULL) CVPixelBufferRelease(_cachedPixels);
    _cachedPixels = pixels;
}
- (void)dealloc { if (_cachedPixels != NULL) CVPixelBufferRelease(_cachedPixels); }
@end

@interface PCTencentRecordingBackend : NSObject <PCLiveRecordingBackend>
@property(nonatomic) PCLiveRecordingVideoMode recordingVideoMode;
@property(nonatomic, strong) NSLock *lock;
@property(nonatomic, strong) NSMapTable<UIView *, PCTencentVideoState *> *videos;
@property(nonatomic, strong) NSMapTable<UIView *, id> *remoteClouds;
@property(nonatomic, strong) PCClapperRecordingWriter *writer;
@property(nonatomic, strong) PCTencentVideoState *source;
@property(nonatomic, weak) id activeCloud;
@property(nonatomic, copy) void (^completion)(NSError *);
@property(nonatomic, strong) NSError *pendingError;
@property(nonatomic, strong) NSTimer *watchdog;
@property(nonatomic) uint64_t startedAt;
@property(nonatomic) uint64_t lastAudio;
@property(nonatomic) BOOL finishing;
@property(nonatomic, strong) dispatch_queue_t compositionQueue;
@property(nonatomic) BOOL compositionBusy;
@property(nonatomic) CGSize compositionSize;
@property(nonatomic) CGFloat compositionAspectRatio;
@property(nonatomic) PCLiveRecordingVideoMode activeVideoMode;
@property(nonatomic) NSUInteger diagnosticSignature;
@property(nonatomic, weak) UIViewController *maskedRoom;
- (void)sawVideo:(UIView *)view buffer:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation hostTime:(uint64_t)time;
- (void)sawAudio:(id)frame cloud:(id)cloud;
- (void)bindView:(UIView *)view cloud:(id)cloud;
- (void)cloudStopped:(id)cloud;
- (CGFloat)areaForState:(PCTencentVideoState *)state now:(uint64_t)now allowingInactive:(BOOL)allowInactive;
@end

static BOOL PCTencentAllowsInactiveRoom(PCTencentRecordingBackend *backend, UIViewController *room) {
    if (room == nil) return NO;
    [backend.lock lock];
    BOOL continuity = (backend.writer != nil && backend.source.room == room) ||
        (PCClapperPrivacyIsMasked() && backend.maskedRoom == room);
    [backend.lock unlock];
    return continuity;
}

@implementation PCTencentAudioProxy
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.original respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector {
    id original = self.original;
    return [original respondsToSelector:selector] ? original : [super forwardingTargetForSelector:selector];
}
- (void)onMixedPlayAudioFrame:(id)frame {
    // The SDK wraps its writable native PCM with dataWithBytesNoCopy:. Keep
    // that ORIGINAL wrapper: assigning frame.data later is not copied back by
    // this SDK's bridge and therefore cannot mute the real playback buffer.
    NSData *output = nil;
    if (object_getClass(frame) == PCTencentAudioFrameClass) {
        id data = ((id (*)(id, SEL))objc_msgSend)(frame, sel_registerName("data"));
        NSInteger rate = ((NSInteger (*)(id, SEL))objc_msgSend)(frame, sel_registerName("sampleRate"));
        int channels = ((int (*)(id, SEL))objc_msgSend)(frame, sel_registerName("channels"));
        if ([data isKindOfClass:NSData.class] && [data length] > 0 && channels >= 1 && channels <= 2 &&
            rate >= 8000 && rate <= 48000 && [data length] % ((NSUInteger)channels * 2) == 0) output = data;
    }
    id original = self.original;
    if ([original respondsToSelector:_cmd]) ((void (*)(id, SEL, id))objc_msgSend)(original, _cmd, frame);
    [PCTencentBackend sawAudio:frame cloud:self.cloud];
    if (atomic_load(&PCTencentPlaybackMasked)) {
        if (output.bytes != NULL && output.length > 0) {
            // Tencent explicitly permits modifying mixed-play PCM before it
            // reaches the system. The writer already copied its own bytes.
            memset((void *)output.bytes, 0, output.length);
        } else {
            PCTencentReportMaskFailure();
        }
    }
}
// All other optional callbacks are exposed only when the original observer
// implements them, and forwardingTargetForSelector preserves their ABI.
@end

@implementation PCTencentRecordingBackend
- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _videos = [NSMapTable weakToStrongObjectsMapTable];
        _remoteClouds = [NSMapTable weakToWeakObjectsMapTable];
        _compositionQueue = dispatch_queue_create("io.playcover.clapper.tencent.frames", DISPATCH_QUEUE_SERIAL);
        _diagnosticSignature = NSUIntegerMax;
    }
    return self;
}
- (void)bindView:(UIView *)view cloud:(id)cloud {
    if (!NSThread.isMainThread || ![view isKindOfClass:UIView.class] || cloud == nil) return;
    [self.lock lock];
    BOOL changed = self.writer != nil && self.source.remoteContainer == view;
    [self.remoteClouds setObject:cloud forKey:view];
    [self.lock unlock];
    PCTencentState(cloud, YES);
    if (atomic_load(&PCTencentPlaybackMasked)) PCTencentRefreshAudioProxy(cloud, NO);
    if (changed) PCStopLiveRecordingForSourceChange(self);
}
- (void)cloudStopped:(id)cloud {
    if (!NSThread.isMainThread) return;
    [self.lock lock];
    BOOL current = self.writer != nil && self.activeCloud == cloud;
    [self.lock unlock];
    if (current) PCStopLiveRecordingForSourceChange(self);
}
- (CGFloat)areaForState:(PCTencentVideoState *)state now:(uint64_t)now {
    return [self areaForState:state now:now allowingInactive:NO];
}
- (CGFloat)areaForState:(PCTencentVideoState *)state now:(uint64_t)now allowingInactive:(BOOL)allowInactive {
    UIView *view = state.view;
    UIWindow *window = view.window;
    [self.lock lock];
    uint64_t lastFrame = state.lastFrame;
    [self.lock unlock];
    if (view == nil || window == nil || window.hidden ||
        lastFrame == 0 || PCTencentSeconds(now - lastFrame) > 1.0) return 0;
    UIViewController *room = nil;
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        if (PCTencentRoom(responder)) {
            room = (UIViewController *)responder;
            break;
        }
    }
    if (room == nil || room.presentedViewController != nil || room.viewIfLoaded.window != window ||
        room.isBeingDismissed || room.isMovingFromParentViewController ||
        ![view isDescendantOfView:room.viewIfLoaded]) return 0;
    if (!allowInactive && !PCTencentAllowsInactiveRoom(self, room) && (!window.isKeyWindow ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        window.windowScene.activationState != UISceneActivationStateForegroundActive)) return 0;
    CGRect rect = [view convertRect:view.bounds toView:window];
    UIView *container = nil;
    id cloud = nil;
    for (UIView *ancestor = view; ancestor != nil; ancestor = ancestor.superview) {
        if (ancestor.hidden || ancestor.alpha <= 0.01) return 0;
        if (ancestor.clipsToBounds || ancestor == window) {
            rect = CGRectIntersection(rect, [ancestor convertRect:ancestor.bounds toView:window]);
        }
        if (container == nil) {
            [self.lock lock];
            id bound = [self.remoteClouds objectForKey:ancestor];
            [self.lock unlock];
            if (bound != nil) { container = ancestor; cloud = bound; }
        }
    }
    if (container == nil || cloud == nil || CGRectIsEmpty(rect) || CGRectIsNull(rect) ||
        !isfinite(rect.size.width) || !isfinite(rect.size.height)) return 0;
    [self.lock lock];
    state.remoteContainer = container;
    state.cloud = cloud;
    state.room = room;
    state.visibleRect = rect;
    [self.lock unlock];
    return rect.size.width * rect.size.height;
}
- (CGFloat)visibleVideoArea {
    if (!NSThread.isMainThread || !PCTencentScope()) return 0;
    uint64_t now = mach_absolute_time();
    [self.lock lock];
    NSArray<PCTencentVideoState *> *states = self.videos.objectEnumerator.allObjects;
    [self.lock unlock];
    CGFloat largest = 0;
    for (PCTencentVideoState *state in states) {
        CGFloat area = [self areaForState:state now:now];
        [self.lock lock];
        state.area = area;
        state.permitted = area > 0;
        state.visibilityTime = now;
        if (area <= 0) state.cachedPixels = NULL;
        [self.lock unlock];
        largest = MAX(largest, area);
    }
    [self.lock lock];
    // Rectangles are sampled on main, expressed in the current visible video
    // canvas, and consumed as immutable numbers on SDK/encoding queues.
    CGRect canvas = CGRectNull;
    for (PCTencentVideoState *state in states) {
        if (state.permitted && state.cloud == self.activeCloud && state.room == self.source.room)
            canvas = CGRectUnion(canvas, state.visibleRect);
    }
    if (!CGRectIsNull(canvas) && !CGRectIsEmpty(canvas)) {
        self.compositionAspectRatio = canvas.size.width / canvas.size.height;
        for (PCTencentVideoState *state in states) {
            if (state.permitted && state.cloud == self.activeCloud && state.room == self.source.room) {
                CGRect rect = state.visibleRect;
                state.normalizedRect = CGRectMake((rect.origin.x - canvas.origin.x) / canvas.size.width,
                    (rect.origin.y - canvas.origin.y) / canvas.size.height,
                    rect.size.width / canvas.size.width, rect.size.height / canvas.size.height);
            }
        }
    }
    [self.lock unlock];
    NSUInteger visibleCount = 0, boundCount = 0, audioKnownCount = 0;
    for (PCTencentVideoState *state in states) {
        if (state.permitted) visibleCount++;
        if (state.cloud != nil) boundCount++;
        PCTencentCloudState *cloud = PCTencentState(state.cloud, NO);
        @synchronized(cloud) { if (cloud.delegateKnown) audioKnownCount++; }
    }
    NSUInteger signature = MIN(states.count, 255UL) | (MIN(visibleCount, 255UL) << 8) |
        (MIN(boundCount, 255UL) << 16) | (MIN(audioKnownCount, 255UL) << 24);
    if (signature != self.diagnosticSignature) {
        self.diagnosticSignature = signature;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Tencent recording sources received=%{public}lu visible=%{public}lu bound=%{public}lu audioKnown=%{public}lu",
            (unsigned long)states.count, (unsigned long)visibleCount, (unsigned long)boundCount, (unsigned long)audioKnownCount);
    }
    return largest;
}
- (void)sawVideo:(UIView *)view buffer:(CVPixelBufferRef)buffer rotation:(NSUInteger)rotation hostTime:(uint64_t)time {
    if (buffer == NULL || CVPixelBufferGetWidth(buffer) == 0 || CVPixelBufferGetHeight(buffer) == 0) return;
    [self.lock lock];
    PCTencentVideoState *state = [self.videos objectForKey:view];
    if (state == nil) {
        state = [PCTencentVideoState new];
        state.view = view;
        [self.videos setObject:state forKey:view];
    }
    state.lastFrame = time;
    BOOL permitted = state.permitted && state.cloud == self.activeCloud && state.room == self.source.room &&
        PCTencentSeconds(time - state.visibilityTime) < 0.75;
    BOOL all = self.activeVideoMode == PCLiveRecordingVideoModeAllVisible;
    PCClapperRecordingWriter *writer = permitted && (all || self.source == state) ? self.writer : nil;
    [self.lock unlock];
    if (writer == nil) return;
    NSInteger degrees = rotation <= 3 ? (NSInteger)rotation * 90 : (NSInteger)rotation;
    if (!all) { [writer appendPixelBuffer:buffer rotationDegrees:degrees hostTime:time]; return; }
    CVPixelBufferRef copy = PCTencentCopyPixels(buffer);
    if (copy == NULL) return;
    [self.lock lock];
    if (self.writer != writer || !state.permitted || state.cloud != self.activeCloud) {
        [self.lock unlock]; CVPixelBufferRelease(copy); return;
    }
    state.cachedPixels = copy;
    state.rotationDegrees = degrees;
    CVPixelBufferRelease(copy);
    NSMutableArray<PCRecordingVideoLayer *> *layers = [NSMutableArray new];
    if (state == self.source && !self.compositionBusy) {
        NSArray<PCTencentVideoState *> *ordered = [self.videos.objectEnumerator.allObjects
            sortedArrayUsingComparator:^NSComparisonResult(PCTencentVideoState *left, PCTencentVideoState *right) {
                return left.area > right.area ? NSOrderedAscending : left.area < right.area ? NSOrderedDescending : NSOrderedSame;
            }];
        for (PCTencentVideoState *candidate in ordered) {
            if (candidate.permitted && candidate.cloud == self.activeCloud && candidate.room == self.source.room &&
                candidate.cachedPixels != NULL && PCTencentSeconds(time - candidate.lastFrame) < 1) {
                [layers addObject:[[PCRecordingVideoLayer alloc] initWithPixelBuffer:candidate.cachedPixels
                    normalizedRect:candidate.normalizedRect rotationDegrees:candidate.rotationDegrees]];
            }
        }
    }
    if (layers.count == 0 || layers.count > 16) { [self.lock unlock]; return; }
    if (CGSizeEqualToSize(self.compositionSize, CGSizeZero)) {
        CGFloat width = (CGFloat)CVPixelBufferGetWidth(buffer), height = (CGFloat)CVPixelBufferGetHeight(buffer);
        CGFloat longest = MIN(1920, MAX(width, height));
        CGFloat ratio = self.compositionAspectRatio;
        if (!isfinite(ratio) || ratio <= 0) { [self.lock unlock]; return; }
        width = ratio >= 1 ? longest : longest * ratio;
        height = ratio >= 1 ? longest / ratio : longest;
        self.compositionSize = CGSizeMake(MAX(2, floor(width / 2) * 2), MAX(2, floor(height / 2) * 2));
    }
    CGSize size = self.compositionSize;
    self.compositionBusy = YES;
    [self.lock unlock];
    dispatch_async(self.compositionQueue, ^{
        CVPixelBufferRef output = PCCreateLiveVideoComposite(layers, size);
        if (output != NULL) { [writer appendPixelBuffer:output hostTime:time]; CVPixelBufferRelease(output); }
        [self.lock lock]; self.compositionBusy = NO; [self.lock unlock];
    });
}
- (void)sawAudio:(id)frame cloud:(id)cloud {
    if (object_getClass(frame) != PCTencentAudioFrameClass) return;
    uint64_t time = mach_absolute_time();
    [self.lock lock];
    PCClapperRecordingWriter *writer = self.activeCloud == cloud ? self.writer : nil;
    [self.lock unlock];
    if (writer == nil) return;
    id data = ((id (*)(id, SEL))objc_msgSend)(frame, sel_registerName("data"));
    NSInteger rate = ((NSInteger (*)(id, SEL))objc_msgSend)(frame, sel_registerName("sampleRate"));
    int channels = ((int (*)(id, SEL))objc_msgSend)(frame, sel_registerName("channels"));
    if (![data isKindOfClass:NSData.class] || [data length] == 0 || channels < 1 || channels > 2 ||
        rate < 8000 || rate > 48000 || [data length] % ((NSUInteger)channels * 2) != 0) return;
    if ([writer appendPCM16:data sampleRate:rate channels:channels hostTime:time]) {
        [self.lock lock]; if (self.writer == writer) self.lastAudio = time; [self.lock unlock];
    }
}
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *))completion error:(NSError **)error {
    if (!NSThread.isMainThread || !PCTencentScope()) return NO;
    [self visibleVideoArea];
    [self.lock lock];
    if (self.writer != nil || self.finishing) {
        [self.lock unlock];
        if (error != NULL) *error = PCLiveRecordingError(201, @"Ya hay una grabación en curso.");
        return NO;
    }
    PCTencentVideoState *chosen = nil;
    for (PCTencentVideoState *state in self.videos.objectEnumerator) {
        if (state.permitted && (chosen == nil || state.area > chosen.area)) chosen = state;
    }
    id cloud = chosen.cloud;
    [self.lock unlock];
    if (chosen == nil || cloud == nil) {
        if (error != NULL) *error = PCLiveRecordingError(202, @"Todavía no hay vídeo Tencent compatible en este live.");
        return NO;
    }
    if (self.recordingVideoMode != PCLiveRecordingVideoModePrimary &&
        self.recordingVideoMode != PCLiveRecordingVideoModeAllVisible) return NO;
    [self.lock lock];
    NSUInteger visible = 0;
    BOOL compatible = YES;
    for (PCTencentVideoState *video in self.videos.objectEnumerator) {
        if (video.permitted && video.room == chosen.room) {
            visible++;
            if (video.cloud != cloud) compatible = NO;
        }
    }
    [self.lock unlock];
    if (self.recordingVideoMode == PCLiveRecordingVideoModeAllVisible && (!compatible || visible > 16)) {
        if (error != NULL) *error = PCLiveRecordingError(203, @"Los participantes visibles no comparten una fuente de audio compatible.");
        return NO;
    }
    PCTencentCloudState *state = PCTencentState(cloud, NO);
    @synchronized(state) {
        if (!state.delegateKnown) {
            if (error != NULL) *error = PCLiveRecordingError(204, @"No se pudo observar el audio sin modificar su reproducción.");
            return NO;
        }
    }
    PCClapperRecordingWriter *writer = [[PCClapperRecordingWriter alloc] initWithURL:url error:error];
    if (writer == nil) return NO;
    [self.lock lock];
    self.source = chosen;
    self.activeCloud = cloud;
    self.writer = writer;
    self.completion = completion;
    self.pendingError = nil;
    self.activeVideoMode = self.recordingVideoMode;
    self.compositionSize = CGSizeZero;
    self.compositionBusy = NO;
    self.startedAt = mach_absolute_time();
    self.lastAudio = 0;
    [self.lock unlock];
    [self visibleVideoArea];
    __weak PCTencentRecordingBackend *weakSelf = self;
    writer.failureHandler = ^(NSError *failure) {
        PCTencentRecordingBackend *backend = weakSelf;
        backend.pendingError = failure;
        [backend stop];
    };
    PCTencentRefreshAudioProxy(cloud, NO);
    self.watchdog = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *timer) {
        PCTencentRecordingBackend *backend = weakSelf;
        if (backend == nil) return;
        [backend visibleVideoArea];
        [backend.lock lock];
        BOOL valid = backend.source.permitted && backend.source.cloud == backend.activeCloud;
        NSUInteger count = 0;
        if (backend.activeVideoMode == PCLiveRecordingVideoModeAllVisible) {
            for (PCTencentVideoState *video in backend.videos.objectEnumerator) {
                if (video.permitted && video.room == backend.source.room) {
                    count++;
                    if (video.cloud != backend.activeCloud) valid = NO;
                }
            }
            if (count > 16) valid = NO;
        }
        BOOL noAudio = backend.lastAudio == 0 && PCTencentSeconds(mach_absolute_time() - backend.startedAt) > 3;
        [backend.lock unlock];
        if (noAudio) {
            backend.pendingError = PCLiveRecordingError(205, @"No se recibió audio del live para completar la grabación.");
            [backend stop];
        } else if (!valid) {
            PCStopLiveRecordingForSourceChange(backend);
        }
    }];
    return YES;
}
- (void)stop {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self stop]; }); return; }
    [self.lock lock];
    PCClapperRecordingWriter *writer = self.writer;
    id cloud = self.activeCloud;
    if (writer == nil || self.finishing) { [self.lock unlock]; return; }
    self.finishing = YES;
    self.writer = nil;
    for (PCTencentVideoState *video in self.videos.objectEnumerator) video.cachedPixels = NULL;
    [self.lock unlock];
    [self.watchdog invalidate];
    self.watchdog = nil;
    PCTencentRefreshAudioProxy(cloud, NO);
    dispatch_async(self.compositionQueue, ^{ [writer finishWithCompletion:^(NSError *failure) {
        [self.lock lock];
        void (^completion)(NSError *) = self.completion;
        NSError *result = self.pendingError ?: failure;
        self.completion = nil;
        self.source = nil;
        self.activeCloud = nil;
        self.pendingError = nil;
        self.finishing = NO;
        self.compositionSize = CGSizeZero;
        [self.lock unlock];
        if (completion != nil) completion(result);
    }]; });
}
@end

// All transitions, including the actual SDK setter, share this recursive
// monitor. A racing app setter cannot reinstall a stale proxy after unmask.
NSUInteger PCCountTencentLiveVideoSources(UIViewController *room) {
    if (!NSThread.isMainThread || !PCTencentScope() || !PCTencentRoom(room) || PCTencentBackend == nil) return 0;
    [PCTencentBackend.lock lock];
    NSArray<PCTencentVideoState *> *states = PCTencentBackend.videos.objectEnumerator.allObjects;
    [PCTencentBackend.lock unlock];
    NSUInteger count = 0; uint64_t now = mach_absolute_time();
    // This is a read-only layout count, not permission to start a backend.
    // An active CDN recording must still notice another visible RTC source
    // when its already-validated room loses application focus.
    for (PCTencentVideoState *state in states)
        if ([PCTencentBackend areaForState:state now:now allowingInactive:YES] > 0 && state.room == room) count++;
    return count;
}

static BOOL PCTencentRefreshAudioProxy(id cloud, BOOL forceSetter) {
    PCTencentCloudState *state = PCTencentState(cloud, NO);
    if (state == nil) { PCTencentReportMaskFailure(); return NO; }
    @synchronized(state) {
        [PCTencentBackend.lock lock];
        BOOL recording = PCTencentBackend.writer != nil && PCTencentBackend.activeCloud == cloud;
        [PCTencentBackend.lock unlock];
        BOOL wantsProxy = atomic_load(&PCTencentPlaybackMasked) || recording;
        if (!state.delegateKnown) { if (wantsProxy) PCTencentReportMaskFailure(); return NO; }
        BOOL changed = NO;
        if (wantsProxy && state.proxy == nil) {
            PCTencentAudioProxy *proxy = [PCTencentAudioProxy new];
            proxy.cloud = cloud; proxy.original = state.originalDelegate;
            state.proxy = proxy; changed = YES;
        } else if (!wantsProxy && state.proxy != nil) {
            state.proxy = nil; changed = YES;
        }
        if (forceSetter || changed) {
            id delegate = state.proxy ?: state.originalDelegate;
            PCTencentOriginalAudioSetter(cloud, sel_registerName("setAudioFrameDelegate:"), delegate);
        }
    }
    return YES;
}

BOOL PCSetTencentLocalPlaybackMasked(BOOL masked) {
    if (!NSThread.isMainThread || !PCTencentScope() || !PCTencentInstalled) return NO;
    [PCTencentBackend visibleVideoArea];
    [PCTencentBackend.lock lock];
    if (masked) {
        PCTencentVideoState *largest = nil;
        for (PCTencentVideoState *video in PCTencentBackend.videos.objectEnumerator)
            if (video.permitted && (largest == nil || video.area > largest.area)) largest = video;
        PCTencentBackend.maskedRoom = PCTencentBackend.source.room ?: largest.room;
    } else {
        PCTencentBackend.maskedRoom = nil;
    }
    [PCTencentBackend.lock unlock];
    if (atomic_load(&PCTencentPlaybackMasked) != masked) {
        atomic_fetch_add(&PCTencentMaskGeneration, 1);
        atomic_store(&PCTencentMaskFailureReported, false);
    }
    atomic_store(&PCTencentPlaybackMasked, masked);
    [PCTencentCloudsLock lock]; NSArray *clouds = PCTencentClouds.allObjects; [PCTencentCloudsLock unlock];
    BOOL success = YES;
    for (id cloud in clouds) if (!PCTencentRefreshAudioProxy(cloud, NO)) success = NO;
    return success;
}

static void PCTencentMarkInitialized(id cloud) {
    PCTencentCloudState *state = PCTencentState(cloud, YES);
    @synchronized(state) { if (!state.delegateKnown) state.delegateKnown = YES; }
    if (atomic_load(&PCTencentPlaybackMasked)) PCTencentRefreshAudioProxy(cloud, YES);
}
static id PCTencentInit(id cloud, SEL selector) {
    id result = PCTencentOriginalInit(cloud, selector);
    PCTencentMarkInitialized(result);
    return result;
}
static id PCTencentMainInit(id cloud, SEL selector) {
    id result = PCTencentOriginalMainInit(cloud, selector);
    PCTencentMarkInitialized(result);
    return result;
}
static id PCTencentSubInit(id cloud, SEL selector, id main) {
    id result = PCTencentOriginalSubInit(cloud, selector, main);
    PCTencentMarkInitialized(result);
    return result;
}
static void PCTencentAudioSetter(id cloud, SEL selector, id delegate) {
    PCTencentCloudState *state = PCTencentState(cloud, YES);
    @synchronized(state) {
        if (delegate == state.proxy && delegate != nil) { PCTencentOriginalAudioSetter(cloud, selector, delegate); return; }
        state.delegateKnown = YES;
        state.originalDelegate = delegate;
        if (state.proxy != nil) state.proxy.original = delegate;
        PCTencentRefreshAudioProxy(cloud, YES);
    }
}
static BOOL PCTencentDraw(UIView *view, SEL selector, CVPixelBufferRef buffer, NSUInteger rotation) {
    BOOL result = PCTencentOriginalDraw(view, selector, buffer, rotation);
    if (result) [PCTencentBackend sawVideo:view buffer:buffer rotation:rotation hostTime:mach_absolute_time()];
    return result;
}
static void PCTencentRemote(id cloud, SEL selector, id user, NSInteger stream, UIView *view) {
    PCTencentOriginalRemote(cloud, selector, user, stream, view);
    PCTencentOnMain(^{ [PCTencentBackend bindView:view cloud:cloud]; });
}
static void PCTencentRemoteLegacy(id cloud, SEL selector, id user, UIView *view) {
    PCTencentOriginalRemoteLegacy(cloud, selector, user, view);
    PCTencentOnMain(^{ [PCTencentBackend bindView:view cloud:cloud]; });
}
static void PCTencentUpdate(id cloud, SEL selector, UIView *view, NSInteger stream, id user) {
    PCTencentOriginalUpdate(cloud, selector, view, stream, user);
    PCTencentOnMain(^{ [PCTencentBackend bindView:view cloud:cloud]; });
}
static void PCTencentStopAll(id cloud, SEL selector) {
    PCTencentOriginalStopAll(cloud, selector);
    PCTencentOnMain(^{ [PCTencentBackend cloudStopped:cloud]; });
}
static void PCTencentExit(id cloud, SEL selector) {
    PCTencentOriginalExit(cloud, selector);
    PCTencentOnMain(^{ [PCTencentBackend cloudStopped:cloud]; });
}

static BOOL PCTencentInstall(void) {
    if (!PCTencentScope()) return NO;
    if (PCTencentInstalled) return YES;
    Class view = NSClassFromString(@"IXCDisplayLayerView");
    Class cloud = NSClassFromString(@"IRTCCloud");
    Class frame = NSClassFromString(@"IRTCAudioFrame");
    if (view == Nil || cloud == Nil || frame == Nil || class_getSuperclass(view) != UIView.class) return NO;
    SEL selectors[] = {@selector(drawFrame:rotation:), sel_registerName("setAudioFrameDelegate:"),
        @selector(init), sel_registerName("initMainCloud"), sel_registerName("initSubCloudWithMainCloud:"),
        sel_registerName("startRemoteView:streamType:view:"), sel_registerName("startRemoteView:view:"),
        sel_registerName("updateRemoteView:streamType:forUser:"), sel_registerName("stopAllRemoteView"), sel_registerName("exitRoom")};
    NSArray<NSArray<NSString *> *> *arguments = @[@[@(@encode(CVPixelBufferRef)), @"Q"], @[@"@"], @[], @[], @[@"@"],
        @[@"@", @"q", @"@"], @[@"@", @"@"], @[@"@", @"q", @"@"], @[], @[]];
    const char *results[] = {"B", "v", "@", "@", "@", "v", "v", "v", "v", "v"};
    Method methods[10] = {0};
    for (NSUInteger index = 0; index < 10; index++) {
        methods[index] = class_getInstanceMethod(index == 0 ? view : cloud, selectors[index]);
        if (!PCTencentMethod(methods[index], results[index], arguments[index])) return NO;
    }
    if (!PCTencentMethod(class_getInstanceMethod(frame, sel_registerName("data")), "@", @[]) ||
        !PCTencentMethod(class_getInstanceMethod(frame, sel_registerName("sampleRate")), "q", @[]) ||
        !PCTencentMethod(class_getInstanceMethod(frame, sel_registerName("channels")), "i", @[])) return NO;
    PCTencentAudioFrameClass = frame;
    PCTencentCloudsLock = [NSLock new];
    PCTencentClouds = [NSHashTable weakObjectsHashTable];
    PCTencentOriginalDraw = (void *)method_getImplementation(methods[0]);
    PCTencentOriginalAudioSetter = (void *)method_getImplementation(methods[1]);
    PCTencentOriginalInit = (void *)method_getImplementation(methods[2]);
    PCTencentOriginalMainInit = (void *)method_getImplementation(methods[3]);
    PCTencentOriginalSubInit = (void *)method_getImplementation(methods[4]);
    PCTencentOriginalRemote = (void *)method_getImplementation(methods[5]);
    PCTencentOriginalRemoteLegacy = (void *)method_getImplementation(methods[6]);
    PCTencentOriginalUpdate = (void *)method_getImplementation(methods[7]);
    PCTencentOriginalStopAll = (void *)method_getImplementation(methods[8]);
    PCTencentOriginalExit = (void *)method_getImplementation(methods[9]);
    IMP hooks[] = {(IMP)PCTencentDraw, (IMP)PCTencentAudioSetter, (IMP)PCTencentInit, (IMP)PCTencentMainInit,
        (IMP)PCTencentSubInit, (IMP)PCTencentRemote, (IMP)PCTencentRemoteLegacy, (IMP)PCTencentUpdate,
        (IMP)PCTencentStopAll, (IMP)PCTencentExit};
    for (NSUInteger index = 0; index < 10; index++) {
        class_replaceMethod(index == 0 ? view : cloud, selectors[index], hooks[index], method_getTypeEncoding(methods[index]));
    }
    PCTencentInstalled = YES;
    PCTencentBackend = [PCTencentRecordingBackend new];
    PCRegisterLiveRecordingBackend(PCTencentBackend);
    os_log(OS_LOG_DEFAULT, "[PlayCover] Tencent received media recording backend ready");
    return YES;
}

@interface PCClapperTencentRecording : NSObject @end
@implementation PCClapperTencentRecording
+ (void)load {
#if !defined(PC_TENCENT_RECORDING_TEST)
    @autoreleasepool {
        PCTencentInstall();
    }
#endif
}
@end
