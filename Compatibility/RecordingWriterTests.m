// SPDX-License-Identifier: GPL-3.0-or-later
// Synthetic media only. This executable never opens Live, UI, microphone or SDKs.
#import "ClapperRecordingWriter.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <mach/mach_time.h>
#import <math.h>
#import <unistd.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static void PCRequire(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}

static uint64_t PCTime(uint64_t base, double seconds) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    return base + (uint64_t)(seconds * 1e9L * info.denom / info.numer);
}

static BOOL PCBluePalette;

static CVPixelBufferRef PCFrame(void) {
    CVPixelBufferRef value = NULL;
    PCRequire(CVPixelBufferCreate(kCFAllocatorDefault, 160, 96, kCVPixelFormatType_32BGRA,
        (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}}, &value) == kCVReturnSuccess,
        @"create synthetic frame");
    return value;
}

static void PCPaint(CVPixelBufferRef value, BOOL content) {
    CVPixelBufferLockBaseAddress(value, 0);
    uint8_t *bytes = CVPixelBufferGetBaseAddress(value);
    size_t stride = CVPixelBufferGetBytesPerRow(value);
    for (size_t y = 0; y < 96; y++) for (size_t x = 0; x < 160; x++) {
        uint8_t *pixel = bytes + y * stride + x * 4;
        pixel[0] = content ? (PCBluePalette ? 220 : 20) : 0;
        pixel[1] = content ? (PCBluePalette ? 70 : 80) : 0;
        pixel[2] = content ? (PCBluePalette ? 20 : 200) : 0; pixel[3] = 255;
    }
    CVPixelBufferUnlockBaseAddress(value, 0);
}

static NSMutableData *PCAudio(NSUInteger firstFrame, NSUInteger count, NSInteger channels) {
    NSMutableData *data = [NSMutableData dataWithLength:count * (NSUInteger)channels * 2];
    int16_t *values = data.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
        int16_t value = (int16_t)(12000 * sin(2 * M_PI * 440 * (firstFrame + i) / 48000));
        for (NSInteger channel = 0; channel < channels; channel++) values[i * (NSUInteger)channels + (NSUInteger)channel] = value;
    }
    return data;
}

static NSError *PCFinish(PCClapperRecordingWriter *writer) {
    __block BOOL done = NO;
    __block NSError *result = nil;
    [writer finishWithCompletion:^(NSError *error) {
        PCRequire(NSThread.isMainThread, @"finish delivered on main queue");
        result = error; done = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    PCRequire(done, @"finish callback completed within deadline");
    return result;
}

static PCClapperRecordingWriter *PCWriter(NSURL *url) {
    NSError *error = nil;
    PCClapperRecordingWriter *writer = [[PCClapperRecordingWriter alloc] initWithURL:url error:&error];
    PCRequire(writer != nil && error == nil, [NSString stringWithFormat:@"writer initialization %@", error]);
    return writer;
}

static void PCFeed(PCClapperRecordingWriter *writer, NSInteger rotation) {
    CVPixelBufferRef frame = PCFrame();
    uint64_t base = mach_absolute_time();
    for (NSUInteger tick = 0; tick < 50; tick++) {
        @autoreleasepool {
            double seconds = tick * 0.02;
            if (tick % 2 == 0) {
                PCPaint(frame, YES);
                [writer appendPixelBuffer:frame rotationDegrees:rotation hostTime:PCTime(base, seconds)];
                PCPaint(frame, NO); // Caller immediately reuses the SDK buffer.
            }
            NSMutableData *audio = PCAudio(tick * 960, 960, 2);
            PCRequire([writer appendPCM16:audio sampleRate:48000 channels:2 hostTime:PCTime(base, seconds)],
                      @"synthetic audio admitted");
            memset(audio.mutableBytes, 0, audio.length); // SDK memory is reused too.
            usleep(10000);
        }
    }
    CVPixelBufferRelease(frame);
}

static void PCInspect(NSURL *url, NSInteger rotation) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    NSArray<AVAssetTrack *> *video = [asset tracksWithMediaType:AVMediaTypeVideo];
    NSArray<AVAssetTrack *> *audio = [asset tracksWithMediaType:AVMediaTypeAudio];
    PCRequire(video.count == 1 && audio.count == 1, @"one actual video track and one actual audio track");
    PCRequire(CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)video[0].formatDescriptions[0]) == kCMVideoCodecType_H264,
              @"actual H.264 video codec");
    PCRequire(CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)audio[0].formatDescriptions[0]) == kAudioFormatMPEG4AAC,
              @"actual AAC audio codec");
    double videoStart = CMTimeGetSeconds(video[0].timeRange.start), audioStart = CMTimeGetSeconds(audio[0].timeRange.start);
    double videoDuration = CMTimeGetSeconds(video[0].timeRange.duration), audioDuration = CMTimeGetSeconds(audio[0].timeRange.duration);
    PCRequire(fabs(videoStart - audioStart) < 0.1 && fabs(videoDuration - audioDuration) < 0.12 && videoDuration > 0.8,
              @"audio/video start and durations synchronized");
    if (rotation == 90) {
        CGRect displayed = CGRectApplyAffineTransform((CGRect){CGPointZero, video[0].naturalSize}, video[0].preferredTransform);
        PCRequire(fabs(fabs(displayed.size.width) - 96) < 1 && fabs(fabs(displayed.size.height) - 160) < 1,
                  @"rotation stored in track transform");
    }
    NSError *error = nil;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *pixels = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:video[0]
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)}];
    [reader addOutput:pixels];
    PCRequire([reader startReading], @"decode recorded video");
    CMSampleBufferRef sample = [pixels copyNextSampleBuffer];
    PCRequire(sample != NULL, @"first recorded video frame exists");
    CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
    CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    const uint8_t *pixel = CVPixelBufferGetBaseAddress(buffer);
    PCRequire((rotation == 90 ? pixel[0] > 100 : pixel[2] > 100) && pixel[1] > 30,
              @"video is an independent copy, not reused black SDK memory");
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    CFRelease(sample);
    [reader cancelReading];
    // The shell harness decodes AAC with a native offline decoder. A synthetic
    // Catalyst CLI has no application lifecycle, and AudioToolbox's PCM reader
    // can wait indefinitely on its client-preferences XPC service on macOS 27.
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCRequire(argc == 2, @"test directory argument");
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSFileManager *files = NSFileManager.defaultManager;
        for (NSNumber *rotationValue in @[@0, @90]) {
            NSInteger rotation = rotationValue.integerValue;
            PCBluePalette = rotation == 90;
            NSURL *url = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"success-%ld.mp4", (long)rotation]];
            PCClapperRecordingWriter *writer = PCWriter(url);
            PCFeed(writer, rotation);
            PCRequire(![files fileExistsAtPath:url.path], @"destination remains absent until final close");
            NSError *error = PCFinish(writer);
            PCRequire(error == nil, [NSString stringWithFormat:@"finish valid MP4 %@", error]);
            PCInspect(url, rotation);
        }
        fprintf(stdout, "PASS: H.264/AAC tracks, synchronized timing, rotation and independent input copies\n");
        NSData *sentinel = [@"untouched user file" dataUsingEncoding:NSUTF8StringEncoding];
        NSURL *existing = [directory URLByAppendingPathComponent:@"existing.mp4"];
        PCRequire([sentinel writeToURL:existing atomically:YES], @"write sentinel");
        NSError *error = nil;
        PCRequire([[PCClapperRecordingWriter alloc] initWithURL:existing error:&error] == nil && error != nil,
                  @"existing destination refused");
        PCRequire([[NSData dataWithContentsOfURL:existing] isEqualToData:sentinel], @"existing file unchanged");
        for (NSString *mode in @[@"missing-audio", @"missing-video", @"cancel", @"format-change", @"no-overlap", @"clock-jump", @"destination-race", @"overflow"]) {
            NSURL *url = [directory URLByAppendingPathComponent:[mode stringByAppendingPathExtension:@"mp4"]];
            PCClapperRecordingWriter *writer = PCWriter(url);
            uint64_t base = mach_absolute_time();
            CVPixelBufferRef frame = PCFrame(); PCPaint(frame, YES);
            if (![mode isEqualToString:@"missing-video"] && ![mode isEqualToString:@"overflow"])
                [writer appendPixelBuffer:frame hostTime:base];
            if (![mode isEqualToString:@"missing-audio"] && ![mode isEqualToString:@"overflow"])
                [writer appendPCM16:PCAudio(0, 960, 2) sampleRate:48000 channels:2
                    hostTime:PCTime(base, [mode isEqualToString:@"no-overlap"] ? 2 : 0)];
            if ([mode isEqualToString:@"cancel"]) [writer cancel];
            if ([mode isEqualToString:@"format-change"])
                [writer appendPCM16:PCAudio(960, 960, 2) sampleRate:44100 channels:2 hostTime:PCTime(base, 0.02)];
            if ([mode isEqualToString:@"clock-jump"])
                [writer appendPCM16:PCAudio(960, 960, 2) sampleRate:48000 channels:2 hostTime:PCTime(base, 1)];
            if ([mode isEqualToString:@"destination-race"])
                PCRequire([sentinel writeToURL:url atomically:YES], @"create destination during recording");
            if ([mode isEqualToString:@"overflow"]) {
                NSData *large = [NSMutableData dataWithLength:600000];
                [writer appendPCM16:large sampleRate:48000 channels:2 hostTime:base];
                PCRequire(![writer appendPCM16:large sampleRate:48000 channels:2 hostTime:PCTime(base, 0.02)],
                          @"bounded audio queue rejects overflow");
            }
            CVPixelBufferRelease(frame);
            error = PCFinish(writer);
            PCRequire(error != nil, [mode stringByAppendingString:@" fails explicitly"]);
            if ([mode isEqualToString:@"destination-race"])
                PCRequire([[NSData dataWithContentsOfURL:url] isEqualToData:sentinel], @"racing destination unchanged");
            else PCRequire(![files fileExistsAtPath:url.path], [mode stringByAppendingString:@" leaves no partial destination"]);
            fprintf(stdout, "PASS: %s\n", mode.UTF8String);
        }
        NSURL *watchdogURL = [directory URLByAppendingPathComponent:@"watchdog.mp4"];
        PCClapperRecordingWriter *watchdog = PCWriter(watchdogURL);
        __block NSUInteger notifications = 0;
        watchdog.failureHandler = ^(NSError *failure) {
            PCRequire(NSThread.isMainThread && failure != nil, @"failure on main queue"); notifications++;
        };
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
        while (notifications == 0 && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        PCRequire(notifications == 1 && PCFinish(watchdog) != nil && ![files fileExistsAtPath:watchdogURL.path],
                  @"missing media watchdog and late finish callback");
        fprintf(stdout, "PASS: missing media watchdog; completion delivered once per finish\n");
    }
    return 0;
}
#pragma clang diagnostic pop
