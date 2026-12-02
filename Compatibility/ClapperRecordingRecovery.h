// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Private, persistent staging directory. The caller creates recording.mp4 here
// and removes its own directory only after a successful user-directed export.
FOUNDATION_EXPORT NSURL *_Nullable PCCreatePendingRecordingDirectory(NSError *_Nullable *_Nullable error);

// Oldest nonempty pending MP4 in persistent staging or legacy temporary
// staging. Reads filesystem metadata only; never deletes or reads media data.
FOUNDATION_EXPORT NSURL *_Nullable PCFindPendingLiveRecording(void);

// Complete, oldest-first queue of owned, nonempty staging files. An active
// recorder's file can appear here; callers must exclude their active URL.
FOUNDATION_EXPORT NSArray<NSURL *> *PCFindPendingLiveRecordings(void);

NS_ASSUME_NONNULL_END
