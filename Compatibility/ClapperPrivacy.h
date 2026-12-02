// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Lock-free query for media callback threads. UI is still main-thread only.
FOUNDATION_EXPORT BOOL PCClapperPrivacyIsMasked(void);
FOUNDATION_EXPORT BOOL PCSetTencentLocalPlaybackMasked(BOOL masked);
FOUNDATION_EXPORT BOOL PCSetAgoraLocalPlaybackMasked(BOOL masked);
FOUNDATION_EXPORT BOOL PCSetStandardLocalPlaybackMasked(BOOL masked);
FOUNDATION_EXPORT BOOL PCSetCDNLocalPlaybackMasked(BOOL masked);
// Posted on the main queue if a new/changed output cannot be muted safely.
FOUNDATION_EXPORT NSNotificationName const PCClapperPrivacyAudioStatusChanged;
NS_ASSUME_NONNULL_END
