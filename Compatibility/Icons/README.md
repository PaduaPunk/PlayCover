# Application icons

`WMS.svg` is the blue warehouse source, based on the header symbol in the exact
current reference `Compatibility/PrivacyAssets/WMS-Cover.png`. The screenshot
itself is preserved unchanged. Generate the macOS/Retina icon and Catalyst PNGs
with `bash Compatibility/Icons/generate-wms.sh`; preview is `WMS-preview.png`.

`python3 Compatibility/Icons/apply-icon.py --design wms` displays a dry-run.
Add `--apply` only after reviewing the preview. WMS is the current default.

## Earlier leaf design

`Leaf.svg` is the original vector source. The green and cream leaf contains no
video, camera, recording, live or text symbols.

Run `bash Compatibility/Icons/generate.sh` to rasterize the SVG with AppKit and
assemble `PCLeaf.icns` with `iconutil`. The icon contains the ten standard macOS
representations through 512 points at 2×. The same source also produces five
PNG sizes for the flat Catalyst bundle's iPhone/iPad icon metadata.

Preview: `Leaf-preview.png`.

`python3 Compatibility/Icons/apply-icon.py --design leaf` displays a dry-run. Add `--apply`
after reviewing the preview to update only `output/Clapper.app` and
`output/Live Test.app`, or select one with `--app 'Live Test.app'`.

The script stages complete app copies, sets `CFBundleIconFile` and the primary
iPhone/iPad icon arrays, removes primary asset-catalog icon names, preserves
alternate icon metadata, and re-signs only the changed outer bundle. It verifies
all nested signatures and preserves names, executable, bundle identifier and
entitlements. Prior bundles remain in `output/backups`. It does not change
`/Applications`, PlayCover's icon, user preferences, containers or sessions.
