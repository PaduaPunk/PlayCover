// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Rectangles use top-left coordinates in a unit canvas. Buffers must remain
// stable during composition; this object retains but does not copy them.
@interface PCRecordingVideoLayer : NSObject
@property(nonatomic, readonly) CVPixelBufferRef pixelBuffer;
@property(nonatomic, readonly) CGRect normalizedRect;
@property(nonatomic, readonly) NSInteger rotationDegrees;
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)buffer normalizedRect:(CGRect)rect rotationDegrees:(NSInteger)rotation;
@end

// Received video only: no UIView drawing, screenshots, text or decorations.
FOUNDATION_EXPORT CVPixelBufferRef _Nullable PCCreateLiveVideoComposite(
    NSArray<PCRecordingVideoLayer *> *layers, CGSize outputSize) CF_RETURNS_RETAINED;

// Offline equivalent for SDKs that record each remote participant separately.
// Audio tracks are mixed at equal gain. No clip URLs reach logs or networking.
FOUNDATION_EXPORT void PCComposeRecordedLiveClips(NSArray<NSURL *> *clips,
    NSArray<NSValue *> *normalizedRects, CGSize outputSize, NSURL *destination,
    void (^completion)(NSError *_Nullable error));

NS_ASSUME_NONNULL_END
