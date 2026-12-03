#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverLiveAuthReflection.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/LiveAuthReflectionTests.app"
mkdir -p "$app/Contents/MacOS"
if [ "$#" -eq 0 ]; then set -- normal mangled cap over_cap custom; fi
for fixture in "$@"; do
    case "$fixture" in
        normal) fixture_define=PC_AUTH_FIXTURE_NORMAL ;;
        mangled) fixture_define=PC_AUTH_FIXTURE_MANGLED ;;
        cap) fixture_define=PC_AUTH_FIXTURE_CAP ;;
        over_cap) fixture_define=PC_AUTH_FIXTURE_OVER_CAP ;;
        custom) fixture_define=PC_AUTH_FIXTURE_CUSTOM ;;
        *) echo "Unknown fixture" >&2; exit 2 ;;
    esac
    /usr/bin/xcrun swiftc -target arm64-apple-ios15.0-macabi -sdk "$sdk_path" \
        -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
        -module-cache-path "$test_directory/modules" -module-name Clapper \
        -warnings-as-errors -D "$fixture_define" -framework Foundation \
        "$source_directory/ClapperLiveAuthReflection.swift" "$source_directory/LiveAuthReflectionTests.swift" \
        -o "$app/Contents/MacOS/LiveAuthReflectionTests"
    python3 - "$app/Contents/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': 'com.newsclapper.video', 'CFBundleExecutable': 'LiveAuthReflectionTests',
    'CFBundleName': 'LiveAuthReflectionTests', 'CFBundlePackageType': 'APPL'
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/LiveAuthReflectionTests"
done
