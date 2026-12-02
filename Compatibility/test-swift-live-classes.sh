#!/bin/bash
set -euo pipefail

source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverSwiftLiveClasses.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/SwiftLiveClassTests.app"
frameworks="$app/Contents/Frameworks"
mkdir -p "$app/Contents/MacOS" "$frameworks"

/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -Wall -Wextra -Werror -c \
    "$source_directory/SwiftLiveClassBridge.m" -o "$test_directory/bridge.o"

/usr/bin/xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk "$sdk_path" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -module-cache-path "$test_directory/modules" -module-name mars_ios_base \
    -emit-library -emit-module -emit-module-path "$test_directory/mars_ios_base.swiftmodule" \
    -Xlinker -install_name -Xlinker @rpath/libmars_ios_base.dylib \
    "$source_directory/SwiftLiveCryptoManagerFixture.swift" -o "$frameworks/libmars_ios_base.dylib"

/usr/bin/xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk "$sdk_path" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -module-cache-path "$test_directory/modules" -module-name Clapper \
    -I "$test_directory" -L "$frameworks" -lmars_ios_base \
    -import-objc-header "$source_directory/SwiftLiveClassBridge.h" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -framework Foundation -framework UIKit \
    "$source_directory/SwiftLiveClassTests.swift" "$test_directory/bridge.o" \
    -o "$app/Contents/MacOS/SwiftLiveClassTests"

/usr/bin/codesign --force --sign - "$frameworks/libmars_ios_base.dylib"
for bundle_identifier in com.newsclapper.video io.playcover.UnrelatedSwiftLiveTest; do
    python3 - "$app/Contents/Info.plist" "$bundle_identifier" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({
    'CFBundleIdentifier': sys.argv[2], 'CFBundleExecutable': 'SwiftLiveClassTests',
    'CFBundleName': 'SwiftLiveClassTests', 'CFBundlePackageType': 'APPL'
}))
PY
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/SwiftLiveClassTests"
done
