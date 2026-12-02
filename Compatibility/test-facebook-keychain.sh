#!/bin/bash
set -euo pipefail

source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverFacebookKeychainTest.XXXXXX)"
test_uuid="$(/usr/bin/uuidgen)"
echo "Test namespace: com.facebook.sdk.playcovertests.$test_uuid"
app="$test_directory/FacebookKeychainTests.app"
executable="$app/Contents/MacOS/FacebookKeychainTests"
cleanup() {
    if [ -x "$executable" ]; then "$executable" cleanup "$test_uuid" >/dev/null 2>&1 || true; fi
    rm -rf "$test_directory"
}
trap cleanup EXIT

sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -framework Foundation -framework Security \
    "$source_directory/FacebookKeychainTests.m" -o "$executable"

python3 - "$app/Contents/Info.plist" "$test_directory/entitlements.plist" <<'PY'
import plistlib,sys
from pathlib import Path
Path(sys.argv[1]).write_bytes(plistlib.dumps({'CFBundleIdentifier':'com.newsclapper.video',
    'CFBundleExecutable':'FacebookKeychainTests','CFBundleName':'FacebookKeychainTests','CFBundlePackageType':'APPL'}))
Path(sys.argv[2]).write_bytes(plistlib.dumps({'com.apple.security.app-sandbox':True,
    'com.apple.security.network.client':True}))
PY
/usr/bin/codesign --force --sign - --entitlements "$test_directory/entitlements.plist" "$app"
"$executable" produce "$test_uuid"
"$executable" consume "$test_uuid"
"$executable" functional "$test_uuid"

other_app="$test_directory/UnrelatedApp.app"
cp -R "$app" "$other_app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier io.playcover.FacebookKeychainUnrelatedApp' "$other_app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --entitlements "$test_directory/entitlements.plist" "$other_app"
"$other_app/Contents/MacOS/FacebookKeychainTests" unpatched "$test_uuid"

identity_app="$test_directory/DeclaredIdentity.app"
cp -R "$app" "$identity_app"
python3 - "$test_directory/entitlements.plist" "$test_directory/identity.entitlements.plist" <<'PY'
import plistlib,sys
from pathlib import Path
entitlements=plistlib.loads(Path(sys.argv[1]).read_bytes())
entitlements['com.apple.application-identifier']='com.newsclapper.video'
Path(sys.argv[2]).write_bytes(plistlib.dumps(entitlements))
PY
/usr/bin/codesign --force --sign - --entitlements "$test_directory/identity.entitlements.plist" "$identity_app"
"$identity_app/Contents/MacOS/FacebookKeychainTests" identity "$test_uuid"
