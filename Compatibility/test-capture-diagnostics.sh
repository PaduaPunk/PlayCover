#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/ClapperCaptureDiagnosticsTests.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/CaptureDiagnosticsTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=undefined \
    -framework Foundation -framework UIKit "$source_directory/CaptureDiagnosticsTests.m" \
    -o "$app/Contents/MacOS/CaptureDiagnosticsTests"
for mode in known shifted rebase drift narrow wrong-base version build unrelated hooks disabled hooks-version hooks-build hooks-unrelated api-only api-only-version api-only-build api-only-unrelated; do
    python3 - "$app/Contents/Info.plist" "$mode" <<'PY'
from pathlib import Path
import plistlib, sys
mode = sys.argv[2]
info = {
    'CFBundleIdentifier': 'io.playcover.UnrelatedCaptureDiagnosticsTest' if mode.endswith('unrelated') else 'com.newsclapper.video',
    'CFBundleExecutable': 'CaptureDiagnosticsTests', 'CFBundleName': 'CaptureDiagnosticsTests',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': '14.6.2' if mode.endswith('version') else '14.6.1',
    'CFBundleVersion': '23404427' if mode.endswith('build') else '23404426',
}
if mode.startswith('hooks') or mode == 'disabled':
    info['PlayCoverCaptureDiagnostics'] = mode != 'disabled'
if mode.startswith('api-only'):
    info['PlayCoverCaptureDiagnostics'] = False
    info['PlayCoverCaptureAPIDiagnostics'] = True
Path(sys.argv[1]).write_bytes(plistlib.dumps(info))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/CaptureDiagnosticsTests" "$mode"
done
