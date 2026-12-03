#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverLiveAuthDiagnosticsTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/LiveAuthDiagnosticsTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all \
    -framework Foundation -framework UIKit -lz \
    "$source_directory/ClapperAuthTicketInspector.m" "$source_directory/LiveAuthDiagnosticsTests.m" \
    -o "$app/Contents/MacOS/LiveAuthDiagnosticsTests"
for mode in enabled wrong-getter disabled wrong-app wrong-version wrong-build wrong-image; do
python3 - "$app/Contents/Info.plist" "$mode" <<'PY'
from pathlib import Path
import plistlib, sys
mode = sys.argv[2]
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': 'io.playcover.AuthUnrelated' if mode == 'wrong-app' else 'com.newsclapper.video',
    'CFBundleExecutable': 'LiveAuthDiagnosticsTests', 'CFBundleName': 'LiveAuthDiagnosticsTests', 'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': '0' if mode == 'wrong-version' else '14.6.1',
    'CFBundleVersion': '0' if mode == 'wrong-build' else '23404426', 'PlayCoverLiveAuthDiagnostics': mode != 'disabled',
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/LiveAuthDiagnosticsTests" "$mode"
done
