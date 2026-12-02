#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/ClapperOfflineCompositionTests.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
media_directory="$test_directory/media"
PC_RECORDING_TEST_MEDIA_DIRECTORY="$media_directory" bash "$source_directory/test-recording-writer.sh"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
app="$test_directory/OfflineCompositionTests.app"
mkdir -p "$app/Contents/MacOS"
xcrun clang -target arm64-apple-macosx13.0 -isysroot "$sdk_path" \
    -I "$source_directory/RecordingOfflineTestSupport" \
    -fobjc-arc -fmodules -fmodules-cache-path="$test_directory/modules" -Wall -Wextra -Werror \
    -framework Foundation -framework CoreImage -framework CoreVideo -framework AVFoundation -framework CoreMedia \
    "$source_directory/RecordingOfflineCompositionTests.m" "$source_directory/ClapperRecordingComposition.m" \
    "$source_directory/RecordingOfflineTestSupport/NativeGeometry.m" \
    -o "$app/Contents/MacOS/OfflineCompositionTests"
python3 - "$app/Contents/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
Path(sys.argv[1]).write_bytes(plistlib.dumps({'CFBundleIdentifier':'io.playcover.OfflineCompositionTests',
'CFBundleExecutable':'OfflineCompositionTests','CFBundleName':'OfflineCompositionTests','CFBundlePackageType':'APPL'}))
PY
codesign --force --sign - "$app"
"$app/Contents/MacOS/OfflineCompositionTests" "$media_directory"
decoder="$(command -v ffmpeg)"
for orientation in horizontal vertical; do
    "$decoder" -nostdin -v error -n -i "$media_directory/composite-$orientation.mp4" \
        -map 0:a:0 -acodec pcm_s16le -f s16le "$media_directory/mixed-$orientation.pcm"
done
python3 - "$media_directory" <<'PY'
from pathlib import Path
import array, math, sys
for orientation in ('horizontal', 'vertical'):
    pcm = array.array('h', (Path(sys.argv[1]) / f'mixed-{orientation}.pcm').read_bytes())
    assert len(pcm) > 48000 and math.sqrt(sum(x*x for x in pcm) / len(pcm)) > 1000
    print(f'PASS: composed {orientation} AAC track decodes to audible mixed synthetic PCM')
PY
