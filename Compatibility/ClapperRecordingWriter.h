// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const PCRecordingWriterErrorDomain;

// SDK-independent MP4 muxer. Inputs are copied before append returns. hostTime
// is mach_absolute_time() at capture, using the same clock for both streams.
// No microphone, screen/UI capture, network, or SDK calls are made here.
@interface PCClapperRecordingWriter : NSObject

// Defaults to refusing an existing destination. The overload may replace only
// a regular file explicitly approved by the user's NSSavePanel selection.
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError *_Nullable *_Nullable)error;
- (nullable instancetype)initWithURL:(NSURL *)url
         allowReplacingExistingFile:(BOOL)allowReplacement
                              error:(NSError *_Nullable *_Nullable)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Optional early failure notification (main queue). The owner should stop its
// observers and call finishWithCompletion:. Completion also reports the error.
@property(nonatomic, copy, nullable) void (^failureHandler)(NSError *error);
@property(nonatomic, readonly, nullable) NSError *error;

// NO means stopped/failed or a video frame dropped by bounded backpressure.
// Video supports BGRA and 8-bit bi-planar NV12. Rotation must stay constant.
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer hostTime:(uint64_t)hostTime;
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer
         rotationDegrees:(NSInteger)rotation hostTime:(uint64_t)hostTime;

// Interleaved signed native-endian PCM16, one or two channels. Audio overflow,
// format changes, or a clock discontinuity fail instead of silently dropping.
- (BOOL)appendPCM16:(NSData *)data sampleRate:(NSInteger)sampleRate
          channels:(NSInteger)channels hostTime:(uint64_t)hostTime;

// Stops accepting inputs, closes the MP4, then publishes it at the destination.
// Missing audio/video or incomplete encoding removes the temporary file. All
// completion callbacks run on the main queue, after closing/cleanup finishes.
- (void)finishWithCompletion:(void (^)(NSError *_Nullable error))completion;
- (void)cancel;

@end

NS_ASSUME_NONNULL_END
