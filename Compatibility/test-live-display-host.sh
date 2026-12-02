#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverLiveDisplayHostTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/LiveDisplayHostTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -framework Foundation -framework UIKit \
    "$source_directory/LiveDisplayHostTests.m" -o "$app/Contents/MacOS/LiveDisplayHostTests"
for bundle_identifier in com.newsclapper.video io.playcover.UnrelatedLiveDisplayHostTest; do
    python3 - "$app/Contents/Info.plist" "$bundle_identifier" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': sys.argv[2], 'CFBundleExecutable': 'LiveDisplayHostTests',
    'CFBundleName': 'LiveDisplayHostTests', 'CFBundlePackageType': 'APPL'
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/LiveDisplayHostTests"
done
