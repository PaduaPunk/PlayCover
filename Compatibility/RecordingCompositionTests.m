// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import "ClapperRecordingComposition.h"
#import "ClapperLiveRecording.h"
#import <stdlib.h>

NSError *PCLiveRecordingError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"test" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static CVPixelBufferRef solid(uint8_t red, uint8_t green, uint8_t blue, size_t width, size_t height) {
    CVPixelBufferRef buffer = NULL;
    check(CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, NULL, &buffer) == kCVReturnSuccess, @"create input");
    CVPixelBufferLockBaseAddress(buffer, 0);
    uint8_t *bytes = CVPixelBufferGetBaseAddress(buffer);
    size_t stride = CVPixelBufferGetBytesPerRow(buffer);
    for (size_t y = 0; y < height; y++) for (size_t x = 0; x < width; x++) {
        uint8_t *p = bytes + y * stride + x * 4;
        p[0] = blue; p[1] = green; p[2] = red; p[3] = 255;
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}
static void color(CVPixelBufferRef buffer, size_t x, size_t y, NSInteger red, NSInteger green, NSInteger blue) {
    CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    const uint8_t *p = (const uint8_t *)CVPixelBufferGetBaseAddress(buffer) + y * CVPixelBufferGetBytesPerRow(buffer) + x * 4;
    BOOL matches = labs((long)p[2] - red) < 8 && labs((long)p[1] - green) < 8 && labs((long)p[0] - blue) < 8;
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    check(matches, @"composited pixel color and position");
}
int main(void) {
    @autoreleasepool {
        CVPixelBufferRef red = solid(255, 0, 0, 160, 120), blue = solid(0, 0, 255, 120, 160);
        PCRecordingVideoLayer *left = [[PCRecordingVideoLayer alloc] initWithPixelBuffer:red normalizedRect:CGRectMake(0, 0, 0.5, 1) rotationDegrees:0];
        PCRecordingVideoLayer *right = [[PCRecordingVideoLayer alloc] initWithPixelBuffer:blue normalizedRect:CGRectMake(0.5, 0, 0.5, 1) rotationDegrees:0];
        CVPixelBufferRef result = PCCreateLiveVideoComposite(@[left, right], CGSizeMake(200, 100));
        check(result != NULL, @"compose two participants");
        color(result, 50, 50, 255, 0, 0);
        color(result, 150, 50, 0, 0, 255);
        color(result, 10, 1, 0, 0, 0);
        CVPixelBufferRelease(result);
        PCRecordingVideoLayer *top = [[PCRecordingVideoLayer alloc] initWithPixelBuffer:red normalizedRect:CGRectMake(0, 0, 1, 0.5) rotationDegrees:0];
        PCRecordingVideoLayer *bottom = [[PCRecordingVideoLayer alloc] initWithPixelBuffer:blue normalizedRect:CGRectMake(0, 0.5, 1, 0.5) rotationDegrees:0];
        result = PCCreateLiveVideoComposite(@[top, bottom], CGSizeMake(100, 200));
        check(result != NULL, @"compose vertical layout");
        color(result, 50, 50, 255, 0, 0);
        color(result, 50, 150, 0, 0, 255);
        CVPixelBufferRelease(result);
        PCRecordingVideoLayer *invalid = [[PCRecordingVideoLayer alloc] initWithPixelBuffer:red normalizedRect:CGRectMake(-0.5, 0, 1, 1) rotationDegrees:0];
        check(PCCreateLiveVideoComposite(@[invalid], CGSizeMake(100, 100)) == NULL, @"reject invalid layout");
        check(PCCreateLiveVideoComposite(@[left], CGSizeMake(9000, 100)) == NULL, @"bound memory dimensions");
        CVPixelBufferRelease(red); CVPixelBufferRelease(blue);
        puts("PASS: received-video composition positions, aspect ratio, letterboxing and bounds");
    }
    return 0;
}
