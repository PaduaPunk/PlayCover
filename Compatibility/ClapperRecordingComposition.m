// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperRecordingComposition.h"
#import "ClapperLiveRecording.h"
#import <CoreImage/CoreImage.h>
#import <AVFoundation/AVFoundation.h>
#import <math.h>

@implementation PCRecordingVideoLayer {
    CVPixelBufferRef _pixelBuffer;
}
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)buffer normalizedRect:(CGRect)rect rotationDegrees:(NSInteger)rotation {
    if (buffer == NULL) return nil;
    if ((self = [super init])) {
        _pixelBuffer = CVPixelBufferRetain(buffer);
        _normalizedRect = rect;
        _rotationDegrees = rotation;
    }
    return self;
}
- (CVPixelBufferRef)pixelBuffer { return _pixelBuffer; }
- (void)dealloc { CVPixelBufferRelease(_pixelBuffer); }
@end

static BOOL PCCompositeSizeValid(CGSize size) {
    return isfinite(size.width) && isfinite(size.height) && size.width >= 2 && size.height >= 2 &&
        size.width <= 4096 && size.height <= 4096;
}
static BOOL PCCompositeRectValid(CGRect rect) {
    return !CGRectIsNull(rect) && !CGRectIsInfinite(rect) && isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
        isfinite(rect.size.width) && isfinite(rect.size.height) && rect.size.width > 0 && rect.size.height > 0 &&
        rect.origin.x >= -0.001 && rect.origin.y >= -0.001 && CGRectGetMaxX(rect) <= 1.001 && CGRectGetMaxY(rect) <= 1.001;
}
CVPixelBufferRef PCCreateLiveVideoComposite(NSArray<PCRecordingVideoLayer *> *layers, CGSize outputSize) {
    if (layers.count < 1 || layers.count > 16 || !PCCompositeSizeValid(outputSize)) return NULL;
    outputSize = CGSizeMake(floor(outputSize.width / 2) * 2, floor(outputSize.height / 2) * 2);
    CGRect canvas = (CGRect){CGPointZero, outputSize};
    CIImage *result = [[CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:0 alpha:1]] imageByCroppingToRect:canvas];
    for (PCRecordingVideoLayer *layer in layers) {
        if (!PCCompositeRectValid(layer.normalizedRect)) return NULL;
        CIImage *image = [CIImage imageWithCVPixelBuffer:layer.pixelBuffer];
        NSInteger degrees = ((layer.rotationDegrees % 360) + 360) % 360;
        if (degrees != 0 && degrees != 90 && degrees != 180 && degrees != 270) return NULL;
        if (degrees != 0) image = [image imageByApplyingTransform:CGAffineTransformMakeRotation(-(CGFloat)degrees * (CGFloat)M_PI / 180)];
        CGRect extent = image.extent;
        if (extent.size.width <= 0 || extent.size.height <= 0) return NULL;
        image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(-extent.origin.x, -extent.origin.y)];
        CGRect unit = layer.normalizedRect;
        CGRect target = CGRectMake(unit.origin.x * outputSize.width, (1 - CGRectGetMaxY(unit)) * outputSize.height,
            unit.size.width * outputSize.width, unit.size.height * outputSize.height);
        CGFloat scale = MIN(target.size.width / extent.size.width, target.size.height / extent.size.height);
        image = [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(target.origin.x + (target.size.width - extent.size.width * scale) / 2,
            target.origin.y + (target.size.height - extent.size.height * scale) / 2)];
        result = [[image imageByCroppingToRect:target] imageByCompositingOverImage:result];
    }
    CVPixelBufferRef output = NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}, (id)kCVPixelBufferCGImageCompatibilityKey:@YES};
    if (CVPixelBufferCreate(kCFAllocatorDefault, (size_t)outputSize.width, (size_t)outputSize.height,
        kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes, &output) != kCVReturnSuccess) return NULL;
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}]; });
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    [context render:result toCVPixelBuffer:output bounds:canvas colorSpace:space];
    CGColorSpaceRelease(space);
    return output;
}

void PCComposeRecordedLiveClips(NSArray<NSURL *> *clips, NSArray<NSValue *> *normalizedRects,
        CGSize outputSize, NSURL *destination, void (^completion)(NSError *)) {
    void (^finish)(NSError *) = ^(NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ completion(error); }); };
    if (clips.count < 1 || clips.count > 16 || clips.count != normalizedRects.count ||
        !PCCompositeSizeValid(outputSize) || !destination.isFileURL ||
        [NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
        finish(PCLiveRecordingError(50, @"No se pudo preparar la composición de los participantes."));
        return;
    }
    for (NSValue *value in normalizedRects) {
        if (!PCCompositeRectValid(value.CGRectValue)) { finish(PCLiveRecordingError(51, @"La distribución de los vídeos cambió.")); return; }
    }
    dispatch_queue_t queue = dispatch_queue_create("io.playcover.clapper.compose", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    NSMutableArray<AVURLAsset *> *assets = [NSMutableArray new];
    NSMutableArray<NSArray<AVAssetTrack *> *> *videos = [NSMutableArray new], *audios = [NSMutableArray new];
    __block NSError *loadError = nil;
    for (NSUInteger index = 0; index < clips.count; index++) { [videos addObject:@[]]; [audios addObject:@[]]; }
    for (NSUInteger index = 0; index < clips.count; index++) {
        NSURL *url = clips[index];
        if (!url.isFileURL) { finish(PCLiveRecordingError(52, @"Un vídeo no está disponible.")); return; }
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        [assets addObject:asset];
        dispatch_group_enter(group);
        [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
            dispatch_async(queue, ^{ videos[index] = tracks ?: @[]; if (error != nil) loadError = error; dispatch_group_leave(group); });
        }];
        dispatch_group_enter(group);
        [asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
            dispatch_async(queue, ^{ audios[index] = tracks ?: @[]; if (error != nil) loadError = error; dispatch_group_leave(group); });
        }];
    }
    dispatch_group_notify(group, queue, ^{
        if (loadError != nil) { finish(PCLiveRecordingError(53, @"No se pudieron leer los vídeos grabados.")); return; }
        AVMutableComposition *composition = [AVMutableComposition composition];
        NSMutableArray<AVMutableVideoCompositionLayerInstruction *> *layers = [NSMutableArray new];
        NSMutableArray<AVAudioMixInputParameters *> *mixInputs = [NSMutableArray new];
        CMTime duration = kCMTimeZero;
        for (NSUInteger index = 0; index < assets.count; index++) {
            AVAssetTrack *video = videos[index].firstObject;
            AVAssetTrack *audio = audios[index].firstObject;
            if (video == nil || audio == nil) { finish(PCLiveRecordingError(54, @"Falta el audio o vídeo de un participante.")); return; }
            // Public track geometry/timeRange remain available for synchronous
            // access once tracks are loaded (deployment target is iOS 15).
            CMTimeRange range = video.timeRange;
            if (!CMTIMERANGE_IS_VALID(range) || !CMTIME_IS_NUMERIC(range.duration) || CMTimeCompare(range.duration, kCMTimeZero) <= 0) {
                finish(PCLiveRecordingError(55, @"Un vídeo grabado está vacío.")); return;
            }
            NSError *error = nil;
            AVMutableCompositionTrack *outVideo = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
            AVMutableCompositionTrack *outAudio = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
            CMTimeRange audioRange = audio.timeRange;
            CMTime origin = CMTimeMinimum(range.start, audioRange.start);
            CMTime videoOffset = CMTimeSubtract(range.start, origin);
            CMTime audioOffset = CMTimeSubtract(audioRange.start, origin);
            if (![outVideo insertTimeRange:range ofTrack:video atTime:videoOffset error:&error]) {
                finish(PCLiveRecordingError(56, @"No se pudo montar uno de los vídeos.")); return;
            }
            if (![outAudio insertTimeRange:audioRange ofTrack:audio atTime:audioOffset error:&error]) {
                finish(PCLiveRecordingError(57, @"No se pudo montar una pista de audio.")); return;
            }
            AVMutableAudioMixInputParameters *mix = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:outAudio];
            [mix setVolume:1.0f / (float)assets.count atTime:kCMTimeZero];
            [mixInputs addObject:mix];
            CGAffineTransform transform = video.preferredTransform;
            CGRect oriented = CGRectApplyAffineTransform((CGRect){CGPointZero, video.naturalSize}, transform);
            CGRect unit = normalizedRects[index].CGRectValue;
            CGRect target = CGRectMake(unit.origin.x * outputSize.width, unit.origin.y * outputSize.height,
                unit.size.width * outputSize.width, unit.size.height * outputSize.height);
            if (oriented.size.width <= 0 || oriented.size.height <= 0) { finish(PCLiveRecordingError(58, @"El tamaño de un vídeo no es válido.")); return; }
            CGFloat scale = MIN(target.size.width / oriented.size.width, target.size.height / oriented.size.height);
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(-oriented.origin.x, -oriented.origin.y));
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(scale, scale));
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(target.origin.x + (target.size.width - oriented.size.width * scale) / 2,
                target.origin.y + (target.size.height - oriented.size.height * scale) / 2));
            AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:outVideo];
            [layer setTransform:transform atTime:kCMTimeZero];
            [layer setOpacity:0 atTime:CMTimeAdd(videoOffset, range.duration)];
            [layers addObject:layer];
            duration = CMTimeMaximum(duration, CMTimeMaximum(CMTimeAdd(videoOffset, range.duration), CMTimeAdd(audioOffset, audioRange.duration)));
        }
        AVMutableVideoCompositionInstruction *instruction = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
        instruction.timeRange = CMTimeRangeMake(kCMTimeZero, duration);
        instruction.layerInstructions = layers;
        instruction.backgroundColor = UIColor.blackColor.CGColor;
        AVMutableVideoComposition *videoComposition = [AVMutableVideoComposition videoComposition];
        videoComposition.renderSize = CGSizeMake(floor(outputSize.width / 2) * 2, floor(outputSize.height / 2) * 2);
        videoComposition.frameDuration = CMTimeMake(1, 30);
        videoComposition.instructions = @[instruction];
        AVMutableAudioMix *mix = [AVMutableAudioMix audioMix]; mix.inputParameters = mixInputs;
        AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetHighestQuality];
        export.outputURL = destination;
        export.outputFileType = AVFileTypeMPEG4;
        export.videoComposition = videoComposition;
        export.audioMix = mix;
        export.shouldOptimizeForNetworkUse = NO;
        [export exportAsynchronouslyWithCompletionHandler:^{
            if (export.status == AVAssetExportSessionStatusCompleted) finish(nil);
            else {
                [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];
                finish(PCLiveRecordingError(59, @"No se pudo finalizar la composición de los participantes."));
            }
        }];
    });
}
