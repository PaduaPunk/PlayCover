// SPDX-License-Identifier: GPL-3.0-or-later
#define PC_PLAYBACK_DIAGNOSTICS_TEST 1
#pragma clang diagnostic ignored "-Wunused-variable"
#import "ClapperPlaybackDiagnostics.m"
#import <stdlib.h>

static NSMutableArray<NSArray<NSNumber *> *> *packets;
static NSMutableArray<NSNumber *> *blurPackets;
static NSUInteger originalCalls[PCPlaybackEventCount];
static void check(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static void PCPlaybackTestEmit(PCPlaybackDiagnosticEvent event, int64_t first, int64_t second, int64_t third, NSUInteger suppressed) {
    @synchronized(packets) { [packets addObject:@[@(event), @(first), @(second), @(third), @(suppressed)]]; }
}
static void PCPlaybackTestEmitBlur(BOOL visible) { [blurPackets addObject:@(visible)]; }
@interface PCPlaybackOpaqueArgument : NSObject @end
@implementation PCPlaybackOpaqueArgument
- (NSString *)description { check(NO, "object descriptions must never be read"); return nil; }
- (BOOL)isKindOfClass:(Class)kind { (void)kind; check(NO, "object argument types must never be inspected"); return NO; }
- (id)objectForKeyedSubscript:(id)key { (void)key; check(NO, "callback dictionaries must never be read"); return nil; }
@end

__attribute__((objc_runtime_name("Clapper.TRTCRtcManager")))
@interface PCPlaybackFixtureTRTC : NSObject
@property(nonatomic, strong) id firstObject, secondObject;
@property(nonatomic) NSInteger result, stream;
@property(nonatomic) int code, width, height;
- (void)onError:(int)code errMsg:(id)message extInfo:(id)info;
- (void)onWarning:(int)code warningMsg:(id)message extInfo:(id)info;
- (void)onEnterRoom:(NSInteger)result;
- (void)onFirstVideoFrame:(id)user streamType:(NSInteger)stream width:(int)width height:(int)height;
@end
@implementation PCPlaybackFixtureTRTC
- (void)onError:(int)code errMsg:(id)message extInfo:(id)info {
    @synchronized(self) { originalCalls[PCPlaybackTRTCError]++; self.code = code; self.firstObject = message; self.secondObject = info; }
}
- (void)onWarning:(int)code warningMsg:(id)message extInfo:(id)info {
    originalCalls[PCPlaybackTRTCWarning]++; self.code = code; self.firstObject = message; self.secondObject = info;
}
- (void)onEnterRoom:(NSInteger)result { originalCalls[PCPlaybackTRTCEnterRoom]++; self.result = result; }
- (void)onFirstVideoFrame:(id)user streamType:(NSInteger)stream width:(int)width height:(int)height {
    originalCalls[PCPlaybackTRTCFirstVideoFrame]++; self.firstObject = user; self.stream = stream; self.width = width; self.height = height;
}
@end
@interface PCPlaybackFixtureSubclass : PCPlaybackFixtureTRTC @end
@implementation PCPlaybackFixtureSubclass @end

__attribute__((objc_runtime_name("Clapper.TRAgoraRtcManager")))
@interface PCPlaybackFixtureAgora : NSObject
@property(nonatomic, strong) id engine;
@property(nonatomic) NSInteger code, connection, connectionReason, elapsed;
@property(nonatomic) NSUInteger user, state, reason;
- (void)rtcEngine:(id)engine didOccurError:(NSInteger)code;
- (void)rtcEngine:(id)engine connectionChangedToState:(NSInteger)state reason:(NSInteger)reason;
- (void)rtcEngine:(id)engine remoteVideoStateChangedOfUid:(NSUInteger)user state:(NSUInteger)state reason:(NSUInteger)reason elapsed:(NSInteger)elapsed;
@end
@implementation PCPlaybackFixtureAgora
- (void)rtcEngine:(id)engine didOccurError:(NSInteger)code { originalCalls[PCPlaybackAgoraError]++; self.engine = engine; self.code = code; }
- (void)rtcEngine:(id)engine connectionChangedToState:(NSInteger)state reason:(NSInteger)reason {
    originalCalls[PCPlaybackAgoraConnection]++; self.engine = engine; self.connection = state; self.connectionReason = reason;
}
- (void)rtcEngine:(id)engine remoteVideoStateChangedOfUid:(NSUInteger)user state:(NSUInteger)state reason:(NSUInteger)reason elapsed:(NSInteger)elapsed {
    originalCalls[PCPlaybackAgoraRemoteVideoState]++; self.engine = engine; self.user = user; self.state = state; self.reason = reason; self.elapsed = elapsed;
}
@end
__attribute__((objc_runtime_name("_TtC7Clapper14TRTCRtcManager")))
@interface PCPlaybackBadTRTC : NSObject
- (void)onError:(NSInteger)code errMsg:(id)message extInfo:(id)info;
@end
@implementation PCPlaybackBadTRTC
- (void)onError:(NSInteger)code errMsg:(id)message extInfo:(id)info { (void)code; (void)message; (void)info; }
@end
__attribute__((objc_runtime_name("_TtC7Clapper17TRAgoraRtcManager")))
@interface PCPlaybackBadAgora : NSObject
- (void)rtcEngine:(id)engine didOccurError:(int)code;
@end
@implementation PCPlaybackBadAgora
- (void)rtcEngine:(id)engine didOccurError:(int)code { (void)engine; (void)code; }
@end
__attribute__((objc_runtime_name("Clapper.TRLiveCanvasBlurView")))
@interface PCPlaybackBlurFixture : UIView
@property(nonatomic, weak) UIView *fixtureWindow;
@property(nonatomic) NSUInteger layouts, moves, hiddenCalls;
@property(nonatomic) BOOL fixtureHidden;
@end
@implementation PCPlaybackBlurFixture
- (UIWindow *)window { return (UIWindow *)self.fixtureWindow; }
- (void)layoutSubviews { self.layouts++; }
- (void)didMoveToWindow { self.moves++; }
- (BOOL)isHidden { return self.fixtureHidden; }
- (void)setHidden:(BOOL)hidden { self.hiddenCalls++; self.fixtureHidden = hidden; }
@end
@interface PCPlaybackOtherBlurFixture : PCPlaybackBlurFixture @end
@implementation PCPlaybackOtherBlurFixture @end
static PCPlaybackBlurFixture *blurFixture(UIView *host, BOOL hidden) {
    PCPlaybackBlurFixture *view = [[PCPlaybackBlurFixture alloc] initWithFrame:CGRectMake(0, 0, 200, 300)];
    [host addSubview:view]; view.fixtureWindow = host; view.hidden = hidden;
    return view;
}
static void (*outerErrorOriginal)(id, SEL, int, id, id);
static void outerError(id object, SEL selector, int code, id message, id info) {
    outerErrorOriginal(object, selector, code, message, info);
}
static BOOL lastPacket(PCPlaybackDiagnosticEvent event, int64_t first, int64_t second, int64_t third) {
    NSArray<NSNumber *> *packet = packets.lastObject;
    return packet.count == 5 && packet[0].unsignedIntegerValue == event && packet[1].longLongValue == first &&
        packet[2].longLongValue == second && packet[3].longLongValue == third;
}
int main(void) {
    @autoreleasepool {
        packets = [NSMutableArray new]; blurPackets = [NSMutableArray new]; PCPlaybackFixtureTime = 100;
        PCPlaybackFixtureTRTC *trtc = [PCPlaybackFixtureTRTC new];
        PCPlaybackFixtureAgora *agora = [PCPlaybackFixtureAgora new];
        id opaque = [PCPlaybackOpaqueArgument new], otherOpaque = [PCPlaybackOpaqueArgument new];
        IMP bad = class_getMethodImplementation(PCPlaybackBadTRTC.class, @selector(onError:errMsg:extInfo:));
        check(PCPlaybackDiagnosticInstallClass(PCPlaybackBadTRTC.class) == 0 && PCPlaybackDiagnosticInstallClass(PCPlaybackBadAgora.class) == 0,
            "incompatible ABI never hooked");
        check(class_getMethodImplementation(PCPlaybackBadTRTC.class, @selector(onError:errMsg:extInfo:)) == bad, "rejected ABI remains unchanged");
        check(PCPlaybackDiagnosticInstallClass(NSObject.class) == 0, "unrelated classes never hooked");
        if (!PCPlaybackDiagnosticScope()) {
            PCPlaybackDiagnosticInstall();
            check(!PCPlaybackDiagnosticInstallBlurClass(PCPlaybackBlurFixture.class), "unrelated app blur view is not hooked");
            [trtc onError:-100 errMsg:opaque extInfo:otherOpaque]; [agora rtcEngine:opaque didOccurError:9];
            check(packets.count == 0 && originalCalls[PCPlaybackTRTCError] == 1 && originalCalls[PCPlaybackAgoraError] == 1,
                "unrelated bundle keeps native callbacks with no diagnostics");
            puts("PASS: unrelated bundle playback callbacks unchanged"); return 0;
        }
        PCPlaybackDiagnosticInstall(); PCPlaybackDiagnosticInstall();
        for (NSUInteger event = 0; event < PCPlaybackEventCount; event++) check(PCPlaybackHooks[event].original != NULL, "all verified callback contracts installed");
        [trtc onError:-3301 errMsg:opaque extInfo:otherOpaque];
        check(originalCalls[PCPlaybackTRTCError] == 1 && trtc.code == -3301 && trtc.firstObject == opaque && trtc.secondObject == otherOpaque &&
            lastPacket(PCPlaybackTRTCError, -3301, 0, 0), "TRTC error preserves every argument and emits only its code");
        [trtc onWarning:2105 warningMsg:opaque extInfo:otherOpaque];
        check(originalCalls[PCPlaybackTRTCWarning] == 1 && trtc.code == 2105 && lastPacket(PCPlaybackTRTCWarning, 2105, 0, 0), "TRTC warning forwarded once");
        [trtc onEnterRoom:-3320];
        check(originalCalls[PCPlaybackTRTCEnterRoom] == 1 && trtc.result == -3320 && lastPacket(PCPlaybackTRTCEnterRoom, -3320, 0, 0), "TRTC native join result retained");
        [trtc onFirstVideoFrame:opaque streamType:1 width:720 height:1280];
        check(originalCalls[PCPlaybackTRTCFirstVideoFrame] == 1 && trtc.firstObject == opaque && trtc.stream == 1 && trtc.width == 720 && trtc.height == 1280 &&
            lastPacket(PCPlaybackTRTCFirstVideoFrame, 1, 720, 1280), "first frame emits receipt metadata without reading participant");
        [agora rtcEngine:opaque didOccurError:109];
        check(originalCalls[PCPlaybackAgoraError] == 1 && agora.engine == opaque && agora.code == 109 && lastPacket(PCPlaybackAgoraError, 109, 0, 0), "Agora error retains original engine only for native callback");
        [agora rtcEngine:opaque connectionChangedToState:3 reason:8];
        check(originalCalls[PCPlaybackAgoraConnection] == 1 && agora.connection == 3 && agora.connectionReason == 8 &&
            lastPacket(PCPlaybackAgoraConnection, 3, 8, 0), "Agora connection transition forwarded once");
        NSUInteger privateFixtureUID = 0xDEADBEEF;
        [agora rtcEngine:opaque remoteVideoStateChangedOfUid:privateFixtureUID state:2 reason:3 elapsed:77123];
        check(originalCalls[PCPlaybackAgoraRemoteVideoState] == 1 && agora.user == privateFixtureUID && agora.state == 2 && agora.reason == 3 && agora.elapsed == 77123 &&
            lastPacket(PCPlaybackAgoraRemoteVideoState, 2, 3, 0), "remote state omits UID and elapsed from diagnostic packet");
        check(packets.count == PCPlaybackEventCount, "one packet per initial callback");

        NSUInteger before = packets.count;
        dispatch_apply(100, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
            (void)index; [trtc onError:-3301 errMsg:opaque extInfo:otherOpaque];
        });
        check(originalCalls[PCPlaybackTRTCError] == 101 && packets.count == before, "concurrent identical callbacks all forwarded and diagnostic spam deduplicated");
        PCPlaybackFixtureTime += 5; [trtc onError:-3301 errMsg:opaque extInfo:otherOpaque];
        check(packets.count == before + 1 && packets.lastObject[4].unsignedIntegerValue == 100, "dedupe expires with a numeric suppression count");
        before = packets.count;
        for (int code = 1; code <= 20; code++) [trtc onWarning:code warningMsg:opaque extInfo:otherOpaque];
        check(packets.count == before + 7 && originalCalls[PCPlaybackTRTCWarning] == 21, "changed-code burst capped per hook while all original callbacks run");
        PCPlaybackFixtureTime += 10; [trtc onWarning:99 warningMsg:opaque extInfo:otherOpaque];
        check(lastPacket(PCPlaybackTRTCWarning, 99, 0, 0) && packets.lastObject[4].unsignedIntegerValue == 13, "burst window recovers without any model identity");

        before = packets.count;
        PCPlaybackFixtureSubclass *subclass = [PCPlaybackFixtureSubclass new];
        [subclass onError:8675309 errMsg:opaque extInfo:otherOpaque];
        check(subclass.code == 8675309 && packets.count == before, "inherited callback forwards but exact-class observer excludes subclass");
        Method error = class_getInstanceMethod(PCPlaybackFixtureTRTC.class, @selector(onError:errMsg:extInfo:));
        outerErrorOriginal = (void *)method_setImplementation(error, (IMP)outerError);
        PCPlaybackDiagnosticInstall();
        check(method_getImplementation(error) == (IMP)outerError, "reinstall preserves a later outer wrapper without recapturing it");
        NSUInteger calls = originalCalls[PCPlaybackTRTCError];
        [trtc onError:777 errMsg:opaque extInfo:otherOpaque];
        check(originalCalls[PCPlaybackTRTCError] == calls + 1 && lastPacket(PCPlaybackTRTCError, 777, 0, 0), "wrapper chain still forwards exactly once without recursion");

        IMP baseLayout = class_getMethodImplementation(UIView.class, @selector(layoutSubviews));
        IMP baseMove = class_getMethodImplementation(UIView.class, @selector(didMoveToWindow));
        IMP baseHidden = class_getMethodImplementation(UIView.class, @selector(setHidden:));
        check(!PCPlaybackDiagnosticInstallBlurClass(UIView.class) && !PCPlaybackDiagnosticInstallBlurClass(PCPlaybackOtherBlurFixture.class), "only exact moderation view class is accepted");
        check(PCPlaybackDiagnosticInstallBlurClass(PCPlaybackBlurFixture.class), "exact moderation observer installed idempotently");
        check(class_getMethodImplementation(UIView.class, @selector(layoutSubviews)) == baseLayout &&
            class_getMethodImplementation(UIView.class, @selector(didMoveToWindow)) == baseMove &&
            class_getMethodImplementation(UIView.class, @selector(setHidden:)) == baseHidden, "global UIView behavior unchanged");
        UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)]; host.clipsToBounds = YES;
        PCPlaybackBlurFixture *blur = blurFixture(host, YES);
        [blurPackets removeAllObjects]; PCPlaybackBlurLastVisible = -1;
        NSUInteger layouts = blur.layouts; [blur layoutSubviews];
        check(blur.layouts == layouts + 1 && blurPackets.count == 1 && !blurPackets.lastObject.boolValue, "hidden moderation view forwards layout once and records invisible");
        NSUInteger hiddenCalls = blur.hiddenCalls; blur.hidden = NO;
        check(blur.hiddenCalls == hiddenCalls + 1 && blurPackets.count == 2 && blurPackets.lastObject.boolValue, "showing native moderation view forwards argument and records visible");
        [blur layoutSubviews]; [blur layoutSubviews]; [blur didMoveToWindow];
        check(blurPackets.count == 2, "unchanged moderation visibility deduplicated");
        host.hidden = YES; [blur layoutSubviews];
        check(!blurPackets.lastObject.boolValue, "hidden window or ancestor is not visible");
        host.hidden = NO; blur.frame = CGRectMake(0, 900, 200, 300); [blur layoutSubviews];
        check(!blurPackets.lastObject.boolValue, "clipped offscreen moderation view is not visible");
        blur.frame = CGRectMake(0, 0, 200, 300); [blur layoutSubviews];
        check(blurPackets.lastObject.boolValue, "real visible bounds return visible state");
        PCPlaybackBlurFixture *secondBlur = blurFixture(host, NO);
        before = blurPackets.count; blur.hidden = YES;
        check(blurPackets.count == before && blurPackets.lastObject.boolValue, "another visible participant keeps aggregate moderation flag true");
        NSUInteger moves = secondBlur.moves; secondBlur.fixtureWindow = nil; [secondBlur didMoveToWindow];
        check(secondBlur.moves == moves + 1 && !blurPackets.lastObject.boolValue, "native window removal forwards once and clears aggregate flag");
        PCPlaybackOtherBlurFixture *otherBlur = [[PCPlaybackOtherBlurFixture alloc] initWithFrame:host.bounds];
        otherBlur.fixtureWindow = host; before = blurPackets.count; [otherBlur layoutSubviews];
        check(otherBlur.layouts == 1 && blurPackets.count == before, "subclass layout forwards but does not contribute moderation state");
        __weak PCPlaybackBlurFixture *weakBlur;
        @autoreleasepool {
            PCPlaybackBlurFixture *temporary = [[PCPlaybackBlurFixture alloc] initWithFrame:CGRectZero];
            PCPlaybackBlurObserve(temporary); weakBlur = temporary;
        }
        check(weakBlur == nil, "observer retains no view lifetime");
        puts("PASS: exact callback ABI, original arguments and once-only forwarding, opaque object safety,");
        puts("      numeric-only packets, thread-safe dedupe, burst limits, subclass exclusion and idempotent hook chaining");
        puts("PASS: class-local moderation visibility, hidden/offscreen/ancestor gates, multiple views and weak lifetime");
    }
    return 0;
}
