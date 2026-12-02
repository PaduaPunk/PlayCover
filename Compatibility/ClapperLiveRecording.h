// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PCLiveRecordingVideoMode) {
    PCLiveRecordingVideoModePrimary = 0,
    PCLiveRecordingVideoModeAllVisible = 1,
};

// Backends only use media already being played by the app. They never open a
// channel, publish, capture the microphone, or obtain another stream URL.
@protocol PCLiveRecordingBackend <NSObject>
@property(nonatomic) PCLiveRecordingVideoMode recordingVideoMode;
// Main-thread query. Zero means no supported video in the visible Live.
- (CGFloat)visibleVideoArea;
// Called on the main thread. completion is delivered once on the main thread,
// after stop/error and only after the destination file is closed.
- (BOOL)startToURL:(NSURL *)url completion:(void (^)(NSError *_Nullable error))completion
             error:(NSError *_Nullable *_Nullable)error;
- (void)stop;
@end

FOUNDATION_EXPORT void PCRegisterLiveRecordingBackend(id<PCLiveRecordingBackend> backend);
FOUNDATION_EXPORT void PCStopLiveRecordingForSourceChange(id<PCLiveRecordingBackend> backend);
FOUNDATION_EXPORT BOOL PCLiveRecordingIsActive(void);
FOUNDATION_EXPORT NSError *PCLiveRecordingError(NSInteger code, NSString *message);
// Main-thread, same-Live counts for rejecting an incomplete mixed-SDK layout.
FOUNDATION_EXPORT NSUInteger PCCountTencentLiveVideoSources(UIViewController *room);
FOUNDATION_EXPORT NSUInteger PCCountAgoraLiveVideoSources(UIViewController *room);

NS_ASSUME_NONNULL_END
