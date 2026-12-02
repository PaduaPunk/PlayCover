#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverLiveKeychainTest.XXXXXX)"
test_uuid="$(uuidgen)"
tag="io.playcover.LiveKeychainTests.$test_uuid.rsa"
service="io.playcover.ClapperCompatibility.LiveRSA.Tests.$test_uuid"
echo "Test namespace: $service"
app="$test_directory/LiveKeychainTests.app"
executable="$app/Contents/MacOS/LiveKeychainTests"
cleanup() {
    if [ -x "$executable" ]; then "$executable" cleanup >/dev/null 2>&1 || true; fi
    rm -rf "$test_directory"
}
trap cleanup EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
flags=(-target arm64-apple-ios15.0-macabi -isysroot "$sdk_path"
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks"
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks"
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules"
    -Wall -Wextra -Werror -framework Foundation -framework Security
    -DPC_LIVE_KEYCHAIN_TEST=1 "-DPC_LIVE_KEYCHAIN_TEST_TAG=\"$tag\""
    "-DPC_LIVE_KEYCHAIN_TEST_SERVICE=\"$service\"")
xcrun --sdk macosx clang "${flags[@]}" -dynamiclib "$source_directory/ClapperLiveKeychain.m" \
    -Wl,-install_name,@rpath/ClapperLiveKeychain.dylib -o "$app/Contents/Frameworks/ClapperLiveKeychain.dylib"
xcrun --sdk macosx clang "${flags[@]}" "$source_directory/LiveKeychainTests.m" \
    "$app/Contents/Frameworks/ClapperLiveKeychain.dylib" \
    -Wl,-rpath,@executable_path/../Frameworks -o "$executable"
python3 - "$app/Contents/Info.plist" "$test_directory/entitlements.plist" <<'PY'
from pathlib import Path
import plistlib,sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({'CFBundleIdentifier':'com.newsclapper.video',
    'CFBundleExecutable':'LiveKeychainTests','CFBundleName':'LiveKeychainTests','CFBundlePackageType':'APPL'}))
Path(sys.argv[2]).write_bytes(plistlib.dumps({'com.apple.security.app-sandbox':True,'com.apple.security.network.client':True}))
PY
codesign --force --sign - "$app/Contents/Frameworks/ClapperLiveKeychain.dylib"
codesign --force --sign - --entitlements "$test_directory/entitlements.plist" "$app"
"$executable" produce
"$executable" consume
other="$test_directory/Unrelated.app"
cp -R "$app" "$other"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier io.playcover.LiveKeychainTests.Unrelated' "$other/Contents/Info.plist"
codesign --force --sign - --entitlements "$test_directory/entitlements.plist" "$other"
"$other/Contents/MacOS/LiveKeychainTests" foreign
