#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverNativeLiveCanvasTests.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/NativeLiveCanvasTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all \
    -framework Foundation -framework UIKit -Wl,-export_dynamic \
    "$source_directory/NativeLiveCanvasTests.m" -o "$app/Contents/MacOS/NativeLiveCanvasTests"
for mode in default nativecanvas native-secure nativecanvas+native-secure unrelated; do
    python3 - "$app/Contents/Info.plist" "$mode" <<'PY'
from pathlib import Path
import plistlib, sys
mode = sys.argv[2]
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': 'io.playcover.UnrelatedNativeLiveCanvasTest' if mode == 'unrelated' else 'com.newsclapper.video',
    'CFBundleExecutable': 'NativeLiveCanvasTests',
    'CFBundleName': 'NativeLiveCanvasTests', 'CFBundlePackageType': 'APPL',
    'PlayCoverKeepNativeLiveCanvas': mode in ('nativecanvas', 'nativecanvas+native-secure', 'unrelated'),
    'PlayCoverPreserveNativeLiveSecureField': mode in ('native-secure', 'nativecanvas+native-secure', 'unrelated'),
    'PlayCoverCaptureAPIDiagnostics': True,
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/NativeLiveCanvasTests" "$mode"
done
