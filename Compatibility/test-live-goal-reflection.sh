#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverLiveGoalReflection.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/LiveGoalReflectionTests.app"
mkdir -p "$app/Contents/MacOS"
if [ "$#" -eq 0 ]; then set -- normal missing missing_type uikit uikit_swift; fi
for fixture in "$@"; do
    fixture_define=PC_GOAL_FIXTURE_NORMAL
    model_define=PC_GOAL_FIXTURE_NSOBJECT_MODEL
    if [ "$fixture" = missing ]; then fixture_define=PC_GOAL_FIXTURE_MISSING; fi
    if [ "$fixture" = missing_type ]; then fixture_define=PC_GOAL_FIXTURE_MISSING_TYPE; fi
    if [ "$fixture" = uikit ] || [ "$fixture" = uikit_swift ]; then fixture_define=PC_GOAL_FIXTURE_UIKIT; fi
    if [ "$fixture" = uikit_swift ]; then model_define=PC_GOAL_FIXTURE_SWIFT_ROOT; fi
    case "$fixture" in normal|missing|missing_type|uikit|uikit_swift) ;; *) echo "Unknown fixture" >&2; exit 2;; esac
    /usr/bin/xcrun swiftc -target arm64-apple-ios15.0-macabi -sdk "$sdk_path" \
        -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
        -module-cache-path "$test_directory/modules" -module-name Clapper \
        -warnings-as-errors -D PC_GOAL_REFLECTION_TEST -D "$fixture_define" -D "$model_define" -framework Foundation \
        "$source_directory/ClapperLiveGoalReflection.swift" "$source_directory/LiveGoalReflectionTests.swift" \
        -o "$app/Contents/MacOS/LiveGoalReflectionTests"
    for bundle_identifier in com.newsclapper.video io.playcover.UnrelatedLiveGoalReaderTest; do
        python3 - "$app/Contents/Info.plist" "$bundle_identifier" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': sys.argv[2], 'CFBundleExecutable': 'LiveGoalReflectionTests',
    'CFBundleName': 'LiveGoalReflectionTests', 'CFBundlePackageType': 'APPL'
}))
PY
        /usr/bin/codesign --force --sign - "$app"
        "$app/Contents/MacOS/LiveGoalReflectionTests"
    done
done
