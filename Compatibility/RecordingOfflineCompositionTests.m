// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperRecordingComposition.h"
#import "ClapperLiveRecording.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>

NSError *PCLiveRecordingError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"io.playcover.SyntheticCompositionTests" code:code
                          userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void PCRequire(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static void PCColor(CVPixelBufferRef image, size_t x, size_t y, int red, int green, int blue) {
    CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    const uint8_t *pixel = (const uint8_t *)CVPixelBufferGetBaseAddress(image) +
        y * CVPixelBufferGetBytesPerRow(image) + x * 4;
    BOOL matches = abs((int)pixel[2] - red) < 35 && abs((int)pixel[1] - green) < 35 && abs((int)pixel[0] - blue) < 35;
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    PCRequire(matches, [NSString stringWithFormat:@"participant/letterbox color at %zu,%zu", x, y]);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void PCInspect(NSURL *url, BOOL vertical) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    NSArray<AVAssetTrack *> *videos = [asset tracksWithMediaType:AVMediaTypeVideo];
    NSArray<AVAssetTrack *> *audios = [asset tracksWithMediaType:AVMediaTypeAudio];
    PCRequire(videos.count == 1 && audios.count == 1, @"composite contains a video and mixed audio track");
    double videoDuration = CMTimeGetSeconds(videos[0].timeRange.duration);
    double audioDuration = CMTimeGetSeconds(audios[0].timeRange.duration);
    PCRequire(videoDuration > 0.8 && videoDuration < 1.3 && fabs(videoDuration - audioDuration) < 0.15,
              @"composite audio and video duration remains synchronized");
    NSError *error = nil;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:videos[0]
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)}];
    [reader addOutput:output];
    PCRequire([reader startReading], @"decode actual exported composite");
    CMSampleBufferRef sample = [output copyNextSampleBuffer];
    PCRequire(sample != NULL, @"composite includes a decodable video frame");
    CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
    PCRequire(CVPixelBufferGetWidth(image) == (vertical ? 240 : 400) &&
              CVPixelBufferGetHeight(image) == (vertical ? 400 : 240), @"requested canvas size encoded");
    if (vertical) {
        PCColor(image, 120, 100, 200, 80, 20);
        PCColor(image, 120, 300, 20, 70, 220);
        PCColor(image, 120, 10, 0, 0, 0);
        PCColor(image, 10, 300, 0, 0, 0);
    } else {
        PCColor(image, 100, 120, 200, 80, 20);
        PCColor(image, 300, 120, 20, 70, 220);
        PCColor(image, 100, 20, 0, 0, 0);
        PCColor(image, 210, 120, 0, 0, 0);
    }
    CFRelease(sample);
    [reader cancelReading];
}
#pragma clang diagnostic pop

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCRequire(argc == 2, @"synthetic media directory argument");
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSArray<NSURL *> *clips = @[[directory URLByAppendingPathComponent:@"success-0.mp4"],
            [directory URLByAppendingPathComponent:@"success-90.mp4"]];
        for (NSNumber *orientation in @[@NO, @YES]) {
            BOOL vertical = orientation.boolValue;
            NSArray<NSValue *> *rects = vertical ? @[
                [NSValue valueWithCGRect:CGRectMake(0, 0, 1, 0.5)],
                [NSValue valueWithCGRect:CGRectMake(0, 0.5, 1, 0.5)]] : @[
                [NSValue valueWithCGRect:CGRectMake(0, 0, 0.5, 1)],
                [NSValue valueWithCGRect:CGRectMake(0.5, 0, 0.5, 1)]];
            NSURL *destination = [directory URLByAppendingPathComponent:vertical ? @"composite-vertical.mp4" : @"composite-horizontal.mp4"];
            __block BOOL done = NO;
            __block NSError *result = nil;
            PCComposeRecordedLiveClips(clips, rects, vertical ? CGSizeMake(240, 400) : CGSizeMake(400, 240), destination,
                ^(NSError *error) { PCRequire(NSThread.isMainThread, @"composition completion on main"); result = error; done = YES; });
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
            while (!done && deadline.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
            PCRequire(done && result == nil, [NSString stringWithFormat:@"offline composition completed %@", result]);
            PCInspect(destination, vertical);
            fprintf(stdout, "PASS: actual MP4 %s composition, participant colors/positions, aspect fit, audio/video and duration\n",
                    vertical ? "vertical" : "horizontal");
            fflush(stdout);
        }
    }
    return 0;
}
