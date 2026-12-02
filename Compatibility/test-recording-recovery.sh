#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverRecordingRecoveryTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/RecordingRecoveryTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -framework Foundation \
    "$source_directory/RecordingRecoveryTests.m" -o "$app/Contents/MacOS/RecordingRecoveryTests"
for identifier in com.newsclapper.video io.playcover.UnrelatedRecordingRecoveryTest; do
    fixture_root="$test_directory/$identifier"
    mkdir -p "$fixture_root"
    python3 - "$app/Contents/Info.plist" "$identifier" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': sys.argv[2], 'CFBundleExecutable': 'RecordingRecoveryTests',
    'CFBundleName': 'RecordingRecoveryTests', 'CFBundlePackageType': 'APPL'
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/RecordingRecoveryTests" "$fixture_root"
done
