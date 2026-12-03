#!/bin/bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 OUTPUT_DIRECTORY" >&2
    exit 2
fi

source_directory="$(cd "$(dirname "$0")" && pwd)"
output_directory="$1"
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
module_cache="${CLANG_MODULE_CACHE_PATH:-${TEMP_DIR:-${TMPDIR:-/tmp}}/ClapperCompatibilityModules}"
mkdir -p "$output_directory"

build_directory="$(mktemp -d "${TEMP_DIR:-${TMPDIR:-/tmp}}/ClapperCompatibilityBuild.XXXXXX")"
trap 'rm -rf "$build_directory"' EXIT

objc_sources=(
    "ClapperCompatibility.m"
    "ClapperLayout.m"
    "ClapperZoomMenu.m"
    "ClapperFacebookKeychain.m"
    "ClapperLiveLayout.m"
    "ClapperLiveDiagnostics.m"
    "ClapperClientParameterSummary.m"
    "ClapperLiveCryptoDiagnostics.m"
    "ClapperPlaybackDiagnostics.m"
    "ClapperCaptureDiagnostics.m"
    "ClapperLiveCheckDiagnostics.m"
    "ClapperSDKVideoDiagnostics.m"
    "ClapperAuthTicketInspector.m"
    "ClapperLiveAuthDiagnostics.m"
    "ClapperSDKLogDiagnostics.m"
    "ClapperEnvironmentDiagnostics.m"
    "ClapperCaptureSignals.m"
    "ClapperMacEnvironment.m"
    "ClapperLiveKeychain.m"
    "ClapperLiveInput.m"
    "ClapperLiveScroll.m"
    "ClapperLiveComments.m"
    "ClapperLiveGoalFilter.m"
    "ClapperGroupSearch.m"
    "ClapperSearchCompatibility.m"
    "ClapperLiveRecording.m"
    "ClapperRecordingSave.m"
    "ClapperRecordingRecovery.m"
    "ClapperRecordingComposition.m"
    "ClapperRecordingWriter.m"
    "ClapperTencentRecording.m"
    "ClapperAgoraRecording.m"
    "ClapperCDNRecording.m"
    "ClapperPrivacyPlayers.m"
    "ClapperPrivacy.m"
)
objects=()
for source in "${objc_sources[@]}"; do
    object="$build_directory/${source%.m}.o"
    /usr/bin/xcrun --sdk macosx clang \
        -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
        -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
        -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
        -fobjc-arc -fmodules -fmodules-cache-path="$module_cache" \
        -Wall -Wextra -Werror -O2 -c "$source_directory/$source" -o "$object"
    objects+=("$object")
done

/usr/bin/xcrun swiftc \
    -target arm64-apple-ios15.0-macabi -sdk "$sdk_path" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -module-cache-path "$module_cache" -module-name ClapperCompatibility \
    -parse-as-library -O -warnings-as-errors -emit-library \
    -framework Foundation -framework UIKit -framework Security \
    -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -framework CoreImage -framework AudioToolbox -lz \
    -Xlinker -install_name -Xlinker @executable_path/Frameworks/ClapperCompatibility.dylib \
    "$source_directory/ClapperLiveGoalReflection.swift" \
    "$source_directory/ClapperLiveAuthReflection.swift" "${objects[@]}" \
    -o "$output_directory/ClapperCompatibility.dylib"

/usr/bin/codesign --force --sign - "$output_directory/ClapperCompatibility.dylib"
/usr/bin/codesign --verify --strict "$output_directory/ClapperCompatibility.dylib"
/bin/cp "$source_directory/PrivacyAssets/WMS-Cover.png" "$output_directory/WMS-Cover.png"
