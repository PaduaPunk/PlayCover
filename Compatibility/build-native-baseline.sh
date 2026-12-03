#!/bin/bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ] ||
        [ -z "${1:-}" ] || [ "${1:-}" = "--mac-environment" ] ||
        [ "${2:---mac-environment}" != "--mac-environment" ]; then
    echo "Usage: $0 OUTPUT_DIRECTORY [--mac-environment]" >&2
    exit 2
fi

source_directory="$(cd "$(dirname "$0")" && pwd)"
output_directory="$1"
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
module_cache="${CLANG_MODULE_CACHE_PATH:-${TEMP_DIR:-${TMPDIR:-/tmp}}/ClapperCompatibilityModules}"
build_directory="$(mktemp -d "${TEMP_DIR:-${TMPDIR:-/tmp}}/ClapperNativeBaselineBuild.XXXXXX")"
trap 'rm -rf "$build_directory"' EXIT
mkdir -p "$output_directory"

# Keep the original baseline limited to the existing keychain adapters.
sources=("$source_directory/ClapperFacebookKeychain.m" "$source_directory/ClapperLiveKeychain.m")
if [ "$#" -eq 2 ]; then
    sources+=("$source_directory/ClapperMacEnvironment.m")
fi
# UIKit, capture, layout, media, privacy and diagnostic modules stay absent.
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$module_cache" \
    -Wall -Wextra -Werror -O2 -dynamiclib \
    -framework Foundation -framework Security \
    -Wl,-install_name,@executable_path/Frameworks/ClapperCompatibility.dylib \
    "${sources[@]}" \
    -o "$build_directory/ClapperCompatibility.dylib"

/usr/bin/codesign --force --sign - "$build_directory/ClapperCompatibility.dylib"
/usr/bin/codesign --verify --strict "$build_directory/ClapperCompatibility.dylib"
/bin/mv "$build_directory/ClapperCompatibility.dylib" "$output_directory/ClapperCompatibility.dylib"
