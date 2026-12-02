// SPDX-License-Identifier: GPL-3.0-or-later
// Public native playback objects, with no playback, devices or network opened.
#import <AVFoundation/AVFoundation.h>
#import <stdatomic.h>
#import <stdbool.h>
#define PC_PRIVACY_PLAYERS_TEST 1
#import "ClapperPrivacyPlayers.m"

static atomic_bool nativeMasked;
BOOL PCClapperPrivacyIsMasked(void) { return atomic_load(&nativeMasked); }
NSNotificationName const PCClapperPrivacyAudioStatusChanged = @"PCClapperPrivacyAudioStatusChanged";
static void check(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static BOOL mask(BOOL value) {
    atomic_store(&nativeMasked, value);
    return PCSetStandardLocalPlaybackMasked(value);
}
static NSData *silentWave(void) {
    // 100 silent PCM16 frames, mono at 8 kHz; not sent to a playback device.
    uint8_t header[44] = {'R','I','F','F',236,0,0,0,'W','A','V','E','f','m','t',' ',
        16,0,0,0,1,0,1,0,0x40,0x1f,0,0,0x80,0x3e,0,0,2,0,16,0,'d','a','t','a',200,0,0,0};
    NSMutableData *wave = [NSMutableData dataWithBytes:header length:sizeof(header)];
    [wave increaseLengthBy:200];
    return wave;
}
int main(void) {
    @autoreleasepool {
        PCPlaybackInstall();
        check(PCPlaybackInstalled, "all native hook selectors exist");
        AVPlayer *video = [AVPlayer new];
        AVQueuePlayer *queue = [[AVQueuePlayer alloc] initWithItems:@[]];
        NSData *wave = silentWave(), *original = wave.copy;
        NSError *error = nil;
        AVAudioPlayer *audio = [[AVAudioPlayer alloc] initWithData:wave error:&error];
        check(audio != nil && error == nil, "native synthetic WAV initializer");
        audio.volume = 0.4f;
        check(mask(YES) && video.muted && queue.muted && audio.volume == 0,
              "native existing players mute through public local-output controls");
        video.muted = NO; queue.muted = YES;
        [audio setVolume:0.8f fadeDuration:2];
        check(video.muted && audio.volume == 0, "native setters cannot escape mask");
        AVPlayer *newVideo = [[AVPlayer alloc] initWithPlayerItem:nil];
        AVAudioPlayer *newAudio = [[AVAudioPlayer alloc] initWithData:wave fileTypeHint:AVFileTypeWAVE error:&error];
        check(newVideo.muted && newAudio.volume == 0, "native players created during mask already muted");
        check(mask(NO) && !video.muted && queue.muted && !newVideo.muted &&
              audio.volume == 0.8f && newAudio.volume == 1,
              "native original and latest application values restored");
        check(video.rate == 0 && queue.rate == 0 && !audio.playing && !newAudio.playing &&
              [wave isEqualToData:original], "native transport and input media remain unchanged");
        puts("PASS: native AVPlayer/AVQueuePlayer/AVAudioPlayer init, gain, fade, restoration and unchanged media");
    }
    return 0;
}
