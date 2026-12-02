// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperRecordingWriter.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <mach/mach_time.h>
#import <sys/stat.h>
#import <math.h>

NSErrorDomain const PCRecordingWriterErrorDomain = @"io.playcover.ClapperRecordingWriter";
static const NSUInteger PCMaximumVideoPackets = 4;
static const NSUInteger PCMaximumAudioPackets = 64;
static const NSUInteger PCMaximumAudioBytes = 1024 * 1024;

static NSError *PCWriterError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:PCRecordingWriterErrorDomain code:code
                          userInfo:@{NSLocalizedDescriptionKey: description}];
}

@interface PCWriterVideoPacket : NSObject
@property(nonatomic) CVPixelBufferRef buffer;
@property(nonatomic) uint64_t hostTime;
@property(nonatomic) NSInteger rotation;
@end
@implementation PCWriterVideoPacket
- (void)dealloc { if (_buffer != NULL) CVPixelBufferRelease(_buffer); }
@end

@interface PCWriterAudioPacket : NSObject
@property(nonatomic, strong) NSData *data;
@property(nonatomic) NSInteger sampleRate;
@property(nonatomic) NSInteger channels;
@property(nonatomic) uint64_t hostTime;
@end
@implementation PCWriterAudioPacket @end

static CVPixelBufferRef PCCopyRecordingPixels(CVPixelBufferRef source) {
    size_t width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source);
    OSType format = CVPixelBufferGetPixelFormatType(source);
    if (width < 2 || height < 2 || width > 4096 || height > 4096 || width % 2 || height % 2 ||
        (format != kCVPixelFormatType_32BGRA &&
         format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
         format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)) return NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
    CVPixelBufferRef copy = NULL;
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, format,
                           (__bridge CFDictionaryRef)attributes, &copy) != kCVReturnSuccess) return NULL;
    if (CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        CVPixelBufferRelease(copy);
        return NULL;
    }
    if (CVPixelBufferLockBaseAddress(copy, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(copy);
        return NULL;
    }
    BOOL valid = YES;
    size_t planes = CVPixelBufferGetPlaneCount(source);
    if (planes != CVPixelBufferGetPlaneCount(copy)) valid = NO;
    for (size_t plane = 0; valid && plane < MAX((size_t)1, planes); plane++) {
        void *from = planes ? CVPixelBufferGetBaseAddressOfPlane(source, plane) : CVPixelBufferGetBaseAddress(source);
        void *to = planes ? CVPixelBufferGetBaseAddressOfPlane(copy, plane) : CVPixelBufferGetBaseAddress(copy);
        size_t fromRow = planes ? CVPixelBufferGetBytesPerRowOfPlane(source, plane) : CVPixelBufferGetBytesPerRow(source);
        size_t toRow = planes ? CVPixelBufferGetBytesPerRowOfPlane(copy, plane) : CVPixelBufferGetBytesPerRow(copy);
        size_t rows = planes ? CVPixelBufferGetHeightOfPlane(source, plane) : height;
        if (from == NULL || to == NULL || fromRow == 0 || toRow == 0) { valid = NO; break; }
        for (size_t row = 0; row < rows; row++) {
            memcpy((uint8_t *)to + row * toRow, (const uint8_t *)from + row * fromRow, MIN(fromRow, toRow));
        }
    }
    CVPixelBufferUnlockBaseAddress(copy, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    if (!valid) { CVPixelBufferRelease(copy); return NULL; }
    CVBufferPropagateAttachments(source, copy);
    return copy;
}

@interface PCClapperRecordingWriter () {
    NSLock *_stateLock;
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    BOOL _accepting;
    NSUInteger _queuedVideo, _queuedAudio, _queuedAudioBytes;
    NSError *_storedError;
    void (^_failureHandler)(NSError *);
    BOOL _failureNotified;
    NSURL *_destination, *_stagingDirectory, *_temporary;
    BOOL _securityScope, _replaceExisting, _destinationExisted;
    struct stat _originalDestination;
    NSMutableArray<PCWriterVideoPacket *> *_videoPackets;
    NSMutableArray<PCWriterAudioPacket *> *_audioPackets;
    NSMutableArray<void (^)(NSError *)> *_completions;
    AVAssetWriter *_writer;
    AVAssetWriterInput *_videoInput, *_audioInput;
    AVAssetWriterInputPixelBufferAdaptor *_adaptor;
    CMAudioFormatDescriptionRef _audioDescription;
    size_t _width, _height;
    OSType _pixelFormat;
    NSInteger _rotation, _sampleRate, _channels;
    mach_timebase_info_data_t _timebase;
    uint64_t _epoch;
    CMTime _firstVideoPTS, _lastVideoPTS, _videoFrameDuration, _firstAudioPTS, _nextAudioPTS;
    uint64_t _writtenVideo, _writtenAudioFrames;
    BOOL _finishRequested, _closing, _terminal;
    double _finishDeadline;
}
@end

// These APIs support Catalyst 15. Their newer receiver replacements require a
// newer OS; keep the deployment-compatible path when building with a newer SDK.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@implementation PCClapperRecordingWriter

- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
    return [self initWithURL:url allowReplacingExistingFile:NO error:error];
}

- (instancetype)initWithURL:(NSURL *)url allowReplacingExistingFile:(BOOL)allowReplacement
                      error:(NSError **)error {
    self = [super init];
    if (self == nil) return nil;
    if (!url.isFileURL || ![url.pathExtension.lowercaseString isEqualToString:@"mp4"]) {
        if (error) *error = PCWriterError(1, @"Choose an MP4 file for the recording.");
        return nil;
    }
    _destination = [url copy];
    _securityScope = [url startAccessingSecurityScopedResource];
    _destinationExisted = lstat(url.fileSystemRepresentation, &_originalDestination) == 0;
    if (_destinationExisted && (!allowReplacement || !S_ISREG(_originalDestination.st_mode))) {
        if (error) *error = PCWriterError(2, @"The recording destination already exists.");
        if (_securityScope) [url stopAccessingSecurityScopedResource];
        _securityScope = NO;
        return nil;
    }
    _replaceExisting = allowReplacement;
    NSError *directoryError = nil;
    _stagingDirectory = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory
        inDomain:NSUserDomainMask appropriateForURL:url create:YES error:&directoryError];
    if (_stagingDirectory == nil) {
        if (error) *error = directoryError ?: PCWriterError(3, @"Cannot create a temporary recording file.");
        if (_securityScope) [url stopAccessingSecurityScopedResource];
        _securityScope = NO;
        return nil;
    }
    _temporary = [_stagingDirectory URLByAppendingPathComponent:@"recording.mp4"];
    _stateLock = [NSLock new];
    _queue = dispatch_queue_create("io.playcover.ClapperRecordingWriter", DISPATCH_QUEUE_SERIAL);
    _videoPackets = [NSMutableArray new];
    _audioPackets = [NSMutableArray new];
    _completions = [NSMutableArray new];
    _accepting = YES;
    _firstVideoPTS = _lastVideoPTS = _firstAudioPTS = _nextAudioPTS = kCMTimeInvalid;
    _videoFrameDuration = CMTimeMake(1, 30);
    mach_timebase_info(&_timebase);
    __weak typeof(self) weakSelf = self;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), 10 * NSEC_PER_MSEC, 2 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf pump]; });
    dispatch_resume(_timer);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), _queue, ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf != nil && !strongSelf->_terminal && strongSelf->_writer == nil) {
            [strongSelf fail:PCWriterError(4, @"The Live did not provide both audio and video.")];
        }
    });
    return self;
}

- (void)dealloc {
    if (_timer != nil) dispatch_source_cancel(_timer);
    if (_audioDescription != NULL) CFRelease(_audioDescription);
    if (_securityScope) [_destination stopAccessingSecurityScopedResource];
    if (_stagingDirectory != nil) [NSFileManager.defaultManager removeItemAtURL:_stagingDirectory error:NULL];
}

- (NSError *)error {
    [_stateLock lock];
    NSError *error = _storedError;
    [_stateLock unlock];
    return error;
}

- (void (^)(NSError *))failureHandler {
    [_stateLock lock];
    void (^handler)(NSError *) = _failureHandler;
    [_stateLock unlock];
    return handler;
}

- (void)setFailureHandler:(void (^)(NSError *))handler {
    [_stateLock lock];
    _failureHandler = [handler copy];
    NSError *error = _storedError;
    BOOL notify = error != nil && handler != nil && !_failureNotified;
    if (notify) _failureNotified = YES;
    [_stateLock unlock];
    if (notify) dispatch_async(dispatch_get_main_queue(), ^{ handler(error); });
}

- (void)releaseVideoPacket {
    [_stateLock lock];
    if (_queuedVideo > 0) _queuedVideo--;
    [_stateLock unlock];
}

- (void)releaseAudioPacket:(NSUInteger)bytes {
    [_stateLock lock];
    if (_queuedAudio > 0) _queuedAudio--;
    _queuedAudioBytes -= MIN(bytes, _queuedAudioBytes);
    [_stateLock unlock];
}

- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer hostTime:(uint64_t)hostTime {
    return [self appendPixelBuffer:buffer rotationDegrees:0 hostTime:hostTime];
}

- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer rotationDegrees:(NSInteger)rotation
                hostTime:(uint64_t)hostTime {
    if (buffer == NULL || hostTime == 0 || (rotation != 0 && rotation != 90 && rotation != 180 && rotation != 270)) {
        dispatch_async(_queue, ^{ [self fail:PCWriterError(5, @"Unsupported video frame or rotation.")]; });
        return NO;
    }
    [_stateLock lock];
    BOOL accept = _accepting && _queuedVideo < PCMaximumVideoPackets;
    if (accept) _queuedVideo++;
    [_stateLock unlock];
    if (!accept) return NO;
    CVPixelBufferRef copy = PCCopyRecordingPixels(buffer);
    if (copy == NULL) {
        [self releaseVideoPacket];
        dispatch_async(_queue, ^{ [self fail:PCWriterError(6, @"Cannot copy this Live video format.")]; });
        return NO;
    }
    PCWriterVideoPacket *packet = [PCWriterVideoPacket new];
    packet.buffer = copy;
    packet.hostTime = hostTime;
    packet.rotation = rotation;
    dispatch_async(_queue, ^{
        if (self->_terminal) { [self releaseVideoPacket]; return; }
        [self->_videoPackets addObject:packet];
        [self pump];
    });
    return YES;
}

- (BOOL)appendPCM16:(NSData *)data sampleRate:(NSInteger)sampleRate channels:(NSInteger)channels
          hostTime:(uint64_t)hostTime {
    if (hostTime == 0 || sampleRate < 8000 || sampleRate > 96000 || (channels != 1 && channels != 2) ||
        data.length == 0 || data.length > PCMaximumAudioBytes || data.length % ((NSUInteger)channels * 2) != 0) {
        dispatch_async(_queue, ^{ [self fail:PCWriterError(7, @"Unsupported Live PCM audio format.")]; });
        return NO;
    }
    [_stateLock lock];
    BOOL active = _accepting;
    BOOL accept = active && _queuedAudio < PCMaximumAudioPackets &&
        data.length <= PCMaximumAudioBytes - _queuedAudioBytes;
    if (accept) { _queuedAudio++; _queuedAudioBytes += data.length; }
    [_stateLock unlock];
    if (!accept) {
        if (active) dispatch_async(_queue, ^{ [self fail:PCWriterError(8, @"The encoder cannot keep up with Live audio.")]; });
        return NO;
    }
    PCWriterAudioPacket *packet = [PCWriterAudioPacket new];
    // NSData may wrap SDK-owned memory. An unconditional byte copy is required.
    packet.data = [[NSData alloc] initWithBytes:data.bytes length:data.length];
    packet.sampleRate = sampleRate;
    packet.channels = channels;
    packet.hostTime = hostTime;
    dispatch_async(_queue, ^{
        if (self->_terminal) { [self releaseAudioPacket:packet.data.length]; return; }
        [self->_audioPackets addObject:packet];
        [self pump];
    });
    return YES;
}

- (CMTime)timeForHostTime:(uint64_t)hostTime {
    if (hostTime < _epoch) return kCMTimeInvalid;
    long double nanos = (long double)(hostTime - _epoch) * _timebase.numer / _timebase.denom;
    return CMTimeMakeWithSeconds((double)(nanos / 1000000000.0L), 1000000000);
}

- (BOOL)configureWriter {
    PCWriterVideoPacket *video = _videoPackets.firstObject;
    PCWriterAudioPacket *audio = _audioPackets.firstObject;
    if (video == nil || audio == nil) return NO;
    _width = CVPixelBufferGetWidth(video.buffer);
    _height = CVPixelBufferGetHeight(video.buffer);
    _pixelFormat = CVPixelBufferGetPixelFormatType(video.buffer);
    _rotation = video.rotation;
    _sampleRate = audio.sampleRate;
    _channels = audio.channels;
    _epoch = MIN(video.hostTime, audio.hostTime);
    NSError *error = nil;
    _writer = [[AVAssetWriter alloc] initWithURL:_temporary fileType:AVFileTypeMPEG4 error:&error];
    if (_writer == nil) { [self fail:error ?: PCWriterError(9, @"Cannot create the MP4 encoder.")]; return NO; }
    NSDictionary *videoSettings = @{AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(_width), AVVideoHeightKey: @(_height),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(MAX((size_t)800000, MIN((size_t)20000000, _width * _height * 4))),
            AVVideoExpectedSourceFrameRateKey: @30, AVVideoMaxKeyFrameIntervalKey: @60,
            AVVideoAllowFrameReorderingKey: @NO}};
    NSDictionary *audioSettings = @{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @(_sampleRate),
        AVNumberOfChannelsKey: @(_channels), AVEncoderBitRateKey: @(_channels == 1 ? 64000 : 128000)};
    if (![_writer canApplyOutputSettings:videoSettings forMediaType:AVMediaTypeVideo] ||
        ![_writer canApplyOutputSettings:audioSettings forMediaType:AVMediaTypeAudio]) {
        [self fail:PCWriterError(10, @"H.264 and AAC encoding are unavailable for this Live.")]; return NO;
    }
    _videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
    _audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:audioSettings];
    _videoInput.expectsMediaDataInRealTime = YES;
    _audioInput.expectsMediaDataInRealTime = YES;
    switch (_rotation) {
        case 90: _videoInput.transform = CGAffineTransformMake(0, 1, -1, 0, _height, 0); break;
        case 180: _videoInput.transform = CGAffineTransformMake(-1, 0, 0, -1, _width, _height); break;
        case 270: _videoInput.transform = CGAffineTransformMake(0, -1, 1, 0, 0, _width); break;
        default: break;
    }
    if (![_writer canAddInput:_videoInput] || ![_writer canAddInput:_audioInput]) {
        [self fail:PCWriterError(11, @"Cannot attach both audio and video to the recording.")]; return NO;
    }
    [_writer addInput:_videoInput];
    [_writer addInput:_audioInput];
    _adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:_videoInput
        sourcePixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey: @(_pixelFormat),
            (id)kCVPixelBufferWidthKey: @(_width), (id)kCVPixelBufferHeightKey: @(_height)}];
    AudioStreamBasicDescription description = {0};
    description.mSampleRate = _sampleRate;
    description.mFormatID = kAudioFormatLinearPCM;
    description.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    description.mBytesPerPacket = description.mBytesPerFrame = (UInt32)_channels * 2;
    description.mFramesPerPacket = 1;
    description.mChannelsPerFrame = (UInt32)_channels;
    description.mBitsPerChannel = 16;
    if (CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &description, 0, NULL, 0, NULL, NULL,
                                     &_audioDescription) != noErr || ![_writer startWriting]) {
        [self fail:_writer.error ?: PCWriterError(12, @"The audio/video encoder could not start.")]; return NO;
    }
    [_writer startSessionAtSourceTime:kCMTimeZero];
    return YES;
}

- (BOOL)writeVideoPacket:(PCWriterVideoPacket *)packet {
    if (CVPixelBufferGetWidth(packet.buffer) != _width || CVPixelBufferGetHeight(packet.buffer) != _height ||
        CVPixelBufferGetPixelFormatType(packet.buffer) != _pixelFormat || packet.rotation != _rotation) {
        [self fail:PCWriterError(13, @"The Live video format changed during recording.")]; return NO;
    }
    CMTime time = [self timeForHostTime:packet.hostTime];
    if (!CMTIME_IS_VALID(time) || (CMTIME_IS_VALID(_lastVideoPTS) && CMTimeCompare(time, _lastVideoPTS) <= 0)) return YES;
    if (![_adaptor appendPixelBuffer:packet.buffer withPresentationTime:time]) {
        [self fail:_writer.error ?: PCWriterError(14, @"A Live video frame could not be encoded.")]; return NO;
    }
    if (!CMTIME_IS_VALID(_firstVideoPTS)) _firstVideoPTS = time;
    if (CMTIME_IS_VALID(_lastVideoPTS)) {
        CMTime delta = CMTimeSubtract(time, _lastVideoPTS);
        double seconds = CMTimeGetSeconds(delta);
        if (seconds >= 1.0 / 120.0 && seconds <= 0.2) _videoFrameDuration = delta;
    }
    _lastVideoPTS = time;
    _writtenVideo++;
    return YES;
}

- (BOOL)writeAudioPacket:(PCWriterAudioPacket *)packet {
    if (packet.sampleRate != _sampleRate || packet.channels != _channels) {
        [self fail:PCWriterError(15, @"The Live audio format changed during recording.")]; return NO;
    }
    CMTime host = [self timeForHostTime:packet.hostTime];
    CMTime time = CMTIME_IS_VALID(_nextAudioPTS) ? _nextAudioPTS : host;
    if (!CMTIME_IS_VALID(host) || fabs(CMTimeGetSeconds(CMTimeSubtract(host, time))) > 0.25) {
        [self fail:PCWriterError(16, @"The Live audio clock became discontinuous.")]; return NO;
    }
    CMItemCount frames = (CMItemCount)(packet.data.length / ((NSUInteger)_channels * 2));
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef sample = NULL;
    OSStatus status = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, packet.data.length,
        kCFAllocatorDefault, NULL, 0, packet.data.length, 0, &block);
    if (status == noErr) status = CMBlockBufferReplaceDataBytes(packet.data.bytes, block, 0, packet.data.length);
    CMSampleTimingInfo timing = {CMTimeMake(1, (int32_t)_sampleRate), time, kCMTimeInvalid};
    size_t sampleSize = (size_t)_channels * 2;
    if (status == noErr) status = CMSampleBufferCreateReady(kCFAllocatorDefault, block, _audioDescription,
        frames, 1, &timing, 1, &sampleSize, &sample);
    BOOL appended = status == noErr && [_audioInput appendSampleBuffer:sample];
    if (sample != NULL) CFRelease(sample);
    if (block != NULL) CFRelease(block);
    if (!appended) {
        [self fail:_writer.error ?: PCWriterError(17, @"Live audio could not be encoded.")]; return NO;
    }
    if (!CMTIME_IS_VALID(_firstAudioPTS)) _firstAudioPTS = time;
    _nextAudioPTS = CMTimeAdd(time, CMTimeMake(frames, (int32_t)_sampleRate));
    _writtenAudioFrames += (uint64_t)frames;
    return YES;
}

- (void)pump {
    if (_terminal || _closing) return;
    if (_writer == nil && _videoPackets.count && _audioPackets.count && ![self configureWriter]) return;
    if (_writer.status == AVAssetWriterStatusFailed || _writer.status == AVAssetWriterStatusCancelled) {
        [self fail:_writer.error ?: PCWriterError(18, @"The recording encoder stopped unexpectedly.")]; return;
    }
    while (_writer != nil && _videoPackets.count && _videoInput.readyForMoreMediaData) {
        PCWriterVideoPacket *packet = _videoPackets.firstObject;
        [_videoPackets removeObjectAtIndex:0];
        BOOL success = [self writeVideoPacket:packet];
        [self releaseVideoPacket];
        if (!success) return;
    }
    while (_writer != nil && _audioPackets.count && _audioInput.readyForMoreMediaData) {
        PCWriterAudioPacket *packet = _audioPackets.firstObject;
        [_audioPackets removeObjectAtIndex:0];
        BOOL success = [self writeAudioPacket:packet];
        [self releaseAudioPacket:packet.data.length];
        if (!success) return;
    }
    if (!_finishRequested) return;
    [_stateLock lock];
    NSUInteger video = _queuedVideo, audio = _queuedAudio;
    [_stateLock unlock];
    if (_writer == nil && video == _videoPackets.count && audio == _audioPackets.count) {
        [self fail:PCWriterError(19, @"The recording requires both Live audio and video.")]; return;
    }
    if (video != 0 || audio != 0) {
        if (NSProcessInfo.processInfo.systemUptime > _finishDeadline)
            [self fail:PCWriterError(20, @"Timed out while closing the audio/video recording.")];
        return;
    }
    if (_writtenVideo == 0 || _writtenAudioFrames == 0) {
        [self fail:PCWriterError(21, @"The recording did not contain both audio and video.")]; return;
    }
    CMTime videoEnd = CMTimeAdd(_lastVideoPTS, _videoFrameDuration);
    CMTime overlapStart = CMTimeMaximum(_firstVideoPTS, _firstAudioPTS);
    CMTime overlapEnd = CMTimeMinimum(videoEnd, _nextAudioPTS);
    if (CMTimeCompare(overlapEnd, overlapStart) <= 0) {
        [self fail:PCWriterError(22, @"The Live audio and video did not overlap in time.")]; return;
    }
    _closing = YES;
    [_writer endSessionAtSourceTime:CMTimeMaximum(videoEnd, _nextAudioPTS)];
    [_videoInput markAsFinished];
    [_audioInput markAsFinished];
    [_writer finishWritingWithCompletionHandler:^{
        dispatch_async(self->_queue, ^{
            if (self->_terminal) return;
            if (self->_writer.status != AVAssetWriterStatusCompleted) {
                [self fail:self->_writer.error ?: PCWriterError(23, @"The MP4 file could not be completed.")]; return;
            }
            NSError *error = nil;
            if (![self publish:&error]) { [self fail:error]; return; }
            [self complete:nil];
        });
    }];
}

- (BOOL)publish:(NSError **)error {
    NSNumber *size = nil;
    [_temporary getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    if (size.unsignedLongLongValue == 0) {
        if (error) *error = PCWriterError(24, @"The completed recording is empty."); return NO;
    }
    if (_destinationExisted && _replaceExisting) {
        struct stat current;
        if (lstat(_destination.fileSystemRepresentation, &current) != 0 || !S_ISREG(current.st_mode) ||
            current.st_dev != _originalDestination.st_dev || current.st_ino != _originalDestination.st_ino ||
            current.st_size != _originalDestination.st_size ||
            current.st_mtimespec.tv_sec != _originalDestination.st_mtimespec.tv_sec ||
            current.st_mtimespec.tv_nsec != _originalDestination.st_mtimespec.tv_nsec) {
            if (error) *error = PCWriterError(25, @"The destination changed while recording; it was not overwritten.");
            return NO;
        }
        return [NSFileManager.defaultManager replaceItemAtURL:_destination withItemAtURL:_temporary
            backupItemName:nil options:0 resultingItemURL:NULL error:error];
    }
    // moveItem refuses an existing destination, including one created mid-recording.
    return [NSFileManager.defaultManager moveItemAtURL:_temporary toURL:_destination error:error];
}

- (void)fail:(NSError *)error {
    if (_terminal) return;
    if (_writer.status == AVAssetWriterStatusWriting) [_writer cancelWriting];
    [self complete:error ?: PCWriterError(26, @"The recording failed.")];
}

- (void)complete:(NSError *)error {
    if (_terminal) return;
    _terminal = YES;
    if (_timer != nil) { dispatch_source_cancel(_timer); _timer = nil; }
    for (__unused PCWriterVideoPacket *packet in _videoPackets) [self releaseVideoPacket];
    for (PCWriterAudioPacket *packet in _audioPackets) [self releaseAudioPacket:packet.data.length];
    [_videoPackets removeAllObjects];
    [_audioPackets removeAllObjects];
    _adaptor = nil;
    _videoInput = nil;
    _audioInput = nil;
    _writer = nil;
    [NSFileManager.defaultManager removeItemAtURL:_stagingDirectory error:NULL];
    _stagingDirectory = nil;
    if (_securityScope) { [_destination stopAccessingSecurityScopedResource]; _securityScope = NO; }
    [_stateLock lock];
    _accepting = NO;
    _storedError = error;
    void (^failure)(NSError *) = error != nil && !_failureNotified ? _failureHandler : nil;
    if (failure != nil) _failureNotified = YES;
    _failureHandler = nil;
    [_stateLock unlock];
    NSArray<void (^)(NSError *)> *callbacks = [_completions copy];
    [_completions removeAllObjects];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (failure != nil) failure(error);
        for (void (^callback)(NSError *) in callbacks) callback(error);
    });
}

- (void)finishWithCompletion:(void (^)(NSError *))completion {
    if (completion == nil) return;
    [_stateLock lock];
    _accepting = NO;
    [_stateLock unlock];
    dispatch_async(_queue, ^{
        if (self->_terminal) {
            NSError *error = self.error;
            dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
            return;
        }
        [self->_completions addObject:[completion copy]];
        if (!self->_finishRequested) {
            self->_finishRequested = YES;
            self->_finishDeadline = NSProcessInfo.processInfo.systemUptime + 5;
        }
        [self pump];
    });
}

- (void)cancel {
    [_stateLock lock];
    _accepting = NO;
    [_stateLock unlock];
    dispatch_async(_queue, ^{ [self fail:PCWriterError(27, @"Recording cancelled.")]; });
}
@end
#pragma clang diagnostic pop
