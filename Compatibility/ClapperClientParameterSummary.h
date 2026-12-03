// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Pure, bounded inspection of the fixed X-FM-UA header. Expected version/build
// are the bundle's CFBundleShortVersionString/CFBundleVersion; no bundle lookup,
// body/stream access, mutation, logging or retained request/header data occurs.
// Fixed output: uaPresent BOOL; uaFormat absent|opaque|over_limit|pairs;
// osKnown BOOL, os iOS|mac|other; deviceKnown BOOL,
// device iPhone|iPad|Mac|arm64|other; appVersionKnown/appVersionMatches BOOL;
// foregroundKnown/foreground BOOL. Native fb:f means foreground, fb:b background.
// Unknown formats or duplicate allowed fields leave the header opaque. Other
// fields in the native pairs format are ignored.
FOUNDATION_EXPORT NSDictionary<NSString *, id> *PCClientParameterSummary(
    NSURLRequest * _Nullable request, NSString * _Nullable expectedVersion,
    NSString * _Nullable expectedBuild);
NS_ASSUME_NONNULL_END
