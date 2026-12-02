#!/bin/bash
set -euo pipefail

source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PlayCoverCompatibilityTest.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT

if [ "$#" -gt 1 ]; then
    echo "Usage: $0 [ClapperCompatibility.dylib]" >&2
    exit 2
elif [ "$#" -eq 1 ]; then
    library="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
else
    /bin/bash "$source_directory/build.sh" "$test_directory/library"
    library="$test_directory/library/ClapperCompatibility.dylib"
fi

sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/CompatibilityTests.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cp "$library" "$app/Contents/Frameworks/ClapperCompatibility.dylib"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -framework Foundation -framework UIKit \
    "$source_directory/CompatibilityTests.m" -o "$app/Contents/MacOS/CompatibilityTests"

for mode in patched unpatched; do
    if [ "$mode" = patched ]; then
        bundle_identifier="com.newsclapper.video"
    else
        bundle_identifier="io.playcover.CompatibilityUnrelatedApp"
    fi
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_identifier</string>
<key>CFBundleExecutable</key><string>CompatibilityTests</string>
<key>CFBundleName</key><string>CompatibilityTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
    /usr/bin/codesign --force --sign - "$app"
    "$app/Contents/MacOS/CompatibilityTests" \
        "$app/Contents/Frameworks/ClapperCompatibility.dylib" "$mode"
done

scale_app="$test_directory/ProportionalLayoutTests.app"
mkdir -p "$scale_app/Contents/MacOS"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios17.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -framework Foundation -framework UIKit \
    "$source_directory/ProportionalLayoutTests.m" -o "$scale_app/Contents/MacOS/ProportionalLayoutTests"
cat > "$scale_app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.playcover.ProportionalLayoutTests</string>
<key>CFBundleExecutable</key><string>ProportionalLayoutTests</string>
<key>CFBundleName</key><string>ProportionalLayoutTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$scale_app"
"$scale_app/Contents/MacOS/ProportionalLayoutTests"
