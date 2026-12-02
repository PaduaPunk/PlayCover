#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/ClapperRecordingMenu.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/RecordingMenuTests.app"
mkdir -p "$app/Contents/MacOS"
xcrun clang -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" -Wall -Wextra -Werror \
    -framework Foundation -framework UIKit -framework AVFoundation \
    "$source_directory/LiveRecordingMenuTests.m" "$source_directory/ClapperRecordingSave.m" \
    -o "$app/Contents/MacOS/RecordingMenuTests"
for bundle_identifier in com.newsclapper.video io.playcover.UnrelatedRecordingTest; do
    python3 - "$app/Contents/Info.plist" "$bundle_identifier" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({'CFBundleIdentifier':sys.argv[2],
'CFBundleExecutable':'RecordingMenuTests','CFBundleName':'RecordingMenuTests','CFBundlePackageType':'APPL'}))
PY
    codesign --force --sign - "$app"
    "$app/Contents/MacOS/RecordingMenuTests"
done
