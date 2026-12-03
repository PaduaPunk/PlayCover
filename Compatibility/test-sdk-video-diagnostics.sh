#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverSDKVideoDiagnosticsTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/SDKVideoDiagnosticsTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all \
    -framework Foundation -framework UIKit -framework CoreVideo \
    "$source_directory/SDKVideoDiagnosticsTests.m" -o "$app/Contents/MacOS/SDKVideoDiagnosticsTests"
for mode in enabled api-only disabled unrelated; do
    python3 - "$app/Contents/Info.plist" "$mode" <<'PY'
from pathlib import Path
import plistlib, sys
mode = sys.argv[2]
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': 'io.playcover.UnrelatedSDKVideoDiagnosticsTest' if mode == 'unrelated' else 'com.newsclapper.video',
    'CFBundleExecutable': 'SDKVideoDiagnosticsTests',
    'CFBundleName': 'SDKVideoDiagnosticsTests',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': '14.6.1',
    'CFBundleVersion': '23404426',
    'PlayCoverCaptureDiagnostics': mode == 'enabled',
    'PlayCoverCaptureAPIDiagnostics': mode in ('api-only', 'unrelated'),
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/SDKVideoDiagnosticsTests" "$mode"
done
