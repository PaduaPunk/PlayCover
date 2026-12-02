#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/ClapperRecordingWriterTests.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/RecordingWriterTests.app"
media_directory="${PC_RECORDING_TEST_MEDIA_DIRECTORY:-$test_directory/media}"
mkdir -p "$app/Contents/MacOS" "$media_directory"
/usr/bin/xcrun --sdk macosx clang \
    -target arm64-apple-ios15.0-macabi -isysroot "$sdk_path" \
    -iframework "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -F "$sdk_path/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" \
    -Wall -Wextra -Werror -O1 \
    -framework Foundation -framework AVFoundation -framework CoreMedia \
    -framework CoreVideo -framework AudioToolbox \
    "$source_directory/ClapperRecordingWriter.m" "$source_directory/RecordingWriterTests.m" \
    -o "$app/Contents/MacOS/RecordingWriterTests"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.playcover.RecordingWriterTests</string>
<key>CFBundleExecutable</key><string>RecordingWriterTests</string>
<key>CFBundleName</key><string>RecordingWriterTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$app"
"$app/Contents/MacOS/RecordingWriterTests" "$media_directory"
decoder="$(command -v ffmpeg)"
for rotation in 0 90; do
    "$decoder" -nostdin -v error -n -i "$media_directory/success-$rotation.mp4" \
        -map 0:a:0 -acodec pcm_s16le -f s16le "$media_directory/decoded-$rotation.pcm"
done
python3 - "$media_directory" <<'PY'
from pathlib import Path
import array, math, sys
for rotation in (0, 90):
    samples = array.array('h', (Path(sys.argv[1]) / f'decoded-{rotation}.pcm').read_bytes())
    assert len(samples) > 48000, 'AAC must contain a full audio track'
    rms = math.sqrt(sum(value * value for value in samples) / len(samples))
    assert rms > 1000, 'PCM must be copied before the caller zeroes its SDK memory'
    print(f'PASS: independent AAC decode, copied PCM amplitude and sample count (rotation {rotation})')
PY
