// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

// Pure inspection only: no signature verification, signing, logging, network,
// globals or retained ticket/identity data. Returned keys are fixed; values are
// booleans, fixed enums, or relative seconds clamped to +/- 365 days.
// Always present:
//   format: unknown|tls2; parseStatus: empty|unknown|malformed|over_limit|parsed;
//   signatureCheck: not_performed; privateMapRequested: BOOL;
//   role: anchor|audience|other; scene: video_call|live|audio_call|voice_chat|other;
//   identityKnown, sdkAppIdMatch, userMatch: BOOL;
//   timeKnown, expired, futureIssued, remainingClamped: BOOL; remainingSeconds;
//   privateMapStatus: not_requested|absent|unknown|malformed|over_limit|parsed;
//   privateIdentityKnown, privateSdkAppIdMatch, privateUserMatch: BOOL;
//   roomInputMode: numeric|string|ambiguous|missing;
//   roomClaimMode: numeric|string|unknown; roomMatchKnown, roomMatch: BOOL;
//   privateTimeKnown, privateExpired, privateRemainingClamped: BOOL;
//   privateRemainingSeconds; privilegesKnown, canEnter, canReceiveAudio,
//   canReceiveVideo, canSendAudio, canSendVideo: BOOL.
// An unknown/opaque ticket never implies an invalid signature. Known booleans
// distinguish unavailable claims from a demonstrated mismatch or expiry.
FOUNDATION_EXPORT NSDictionary<NSString *, id> *PCAuthTicketSummary(
    NSString * _Nullable ticket, uint32_t sdkAppId, NSString * _Nullable user,
    uint32_t numericRoom, NSString * _Nullable stringRoom, NSInteger role,
    NSInteger scene, NSTimeInterval now, BOOL privateMap);

NS_ASSUME_NONNULL_END
