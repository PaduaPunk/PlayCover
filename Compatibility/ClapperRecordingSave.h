// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

// Empty dictionary means absent; nil means its state could not be read.
FOUNDATION_EXPORT NSDictionary *_Nullable PCRecordingDestinationState(NSURL *url);
// Copies a closed recording using only the chosen file's sandbox grant.
// The source is never moved/deleted, including on failure. Existing files use
// the system's item-replacement directory, never an unselected sibling.
FOUNDATION_EXPORT BOOL PCSaveCompletedRecording(NSURL *source, NSURL *destination,
    NSDictionary *expectedState, NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
