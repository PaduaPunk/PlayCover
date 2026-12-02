#!/bin/bash
set -euo pipefail
icon_directory="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$icon_directory/WMS.iconset"
/usr/bin/xcrun swift -module-cache-path "${TMPDIR:-/tmp}/PlayCoverIconModules" \
    "$icon_directory/render.swift" "$icon_directory" WMS PCWMS
/usr/bin/iconutil -c icns "$icon_directory/WMS.iconset" -o "$icon_directory/PCWMS.icns"
/usr/bin/sips -g pixelWidth -g pixelHeight "$icon_directory/WMS-preview.png"
