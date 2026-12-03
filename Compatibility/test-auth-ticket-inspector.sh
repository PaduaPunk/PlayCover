#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverAuthTicketInspectorTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/AuthTicketInspectorTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all \
    -framework Foundation -lz \
    "$source_directory/ClapperAuthTicketInspector.m" \
    "$source_directory/AuthTicketInspectorTests.m" -o "$app/Contents/MacOS/AuthTicketInspectorTests"
python3 - "$app/Contents/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': 'io.playcover.AuthTicketInspectorTests',
    'CFBundleExecutable': 'AuthTicketInspectorTests',
    'CFBundleName': 'AuthTicketInspectorTests',
    'CFBundlePackageType': 'APPL',
}))
PY
/usr/bin/codesign --force --sign - "$app"
"$app/Contents/MacOS/AuthTicketInspectorTests"
