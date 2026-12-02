#!/usr/bin/env python3
"""Apply a reviewed icon only to the two generated output app bundles.

Dry-run is the default. --apply stages, signs and verifies copies before swapping
them into output, retaining the prior bundles in output/backups. No user data,
names, bundle identifiers, executables or entitlements are reset.
"""
from __future__ import annotations

import argparse
import datetime
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ICONS = Path(__file__).resolve().parent
OUTPUT = ICONS.parents[1] / "output"
NAMES = ("Clapper.app", "Live Test.app")
DESIGNS = {"leaf": ("PCLeaf", "abstract leaf"), "wms": ("PCWMS", "blue warehouse")}
IDENTITY_KEYS = ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleName", "CFBundleDisplayName")


def resource_names(prefix: str) -> tuple:
    return (prefix + ".icns", prefix + "60x60@2x.png", prefix + "60x60@3x.png",
            prefix + "76x76.png", prefix + "76x76@2x.png", prefix + "83.5x83.5@2x.png")


def run(*arguments: str) -> bytes:
    return subprocess.run(arguments, check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE).stdout


def metadata(app: Path) -> dict:
    info = app / "Info.plist"
    if app.is_symlink() or info.is_symlink() or not info.is_file() or (app / "Contents").exists():
        raise ValueError(f"Expected a regular, flat Catalyst bundle: {app}")
    data = plistlib.loads(info.read_bytes())
    if data.get("CFBundleIdentifier") != "com.newsclapper.video":
        raise ValueError(f"Unexpected bundle identifier: {app}")
    executable = data.get("CFBundleExecutable")
    if not isinstance(executable, str) or Path(executable).name != executable or not (app / executable).is_file():
        raise ValueError(f"Missing or unsafe bundle executable: {app}")
    return data


def entitlements(app: Path) -> dict:
    value = run("/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", str(app))
    return plistlib.loads(value)


def write_plist(path: Path, value: dict) -> None:
    fmt = plistlib.FMT_BINARY if path.read_bytes().startswith(b"bplist") else plistlib.FMT_XML
    path.write_bytes(plistlib.dumps(value, fmt=fmt, sort_keys=False))


def icon_metadata(data: dict, prefix: str) -> None:
    data["CFBundleIconFile"] = prefix + ".icns"
    data.pop("CFBundleIconName", None)
    data["CFBundleIconFiles"] = [prefix + "60x60", prefix + "76x76", prefix + "83.5x83.5"]
    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        icons = dict(data.get(key, {}))
        primary = dict(icons.get("CFBundlePrimaryIcon", {}))
        primary.pop("CFBundleIconName", None)
        primary["CFBundleIconFiles"] = ([prefix + "60x60"] if key == "CFBundleIcons" else
                                       [prefix + "60x60", prefix + "76x76", prefix + "83.5x83.5"])
        icons["CFBundlePrimaryIcon"] = primary
        data[key] = icons


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", action="append", choices=NAMES,
                        help="Generated output bundle to update; default is both.")
    parser.add_argument("--design", choices=DESIGNS, default="wms",
                        help="Reviewed icon design; default is the WMS warehouse.")
    parser.add_argument("--apply", action="store_true", help="Apply after preview review; default is dry-run.")
    args = parser.parse_args()
    if OUTPUT.is_symlink():
        raise ValueError("The output directory must not be a symbolic link")
    output = OUTPUT.resolve(strict=True)
    names = list(dict.fromkeys(args.app or NAMES))
    prefix, description = DESIGNS[args.design]
    resources = resource_names(prefix)
    apps = [output / name for name in names]
    for resource in resources:
        if not (ICONS / resource).is_file():
            raise ValueError("Missing icon assets; run the matching generator first")
    originals = {}
    for app in apps:
        if app.resolve(strict=True).parent != output:
            raise ValueError("Only direct output app bundles are supported")
        originals[app.name] = metadata(app)
        print(f"{'APPLY' if args.apply else 'DRY-RUN'} {app}: {description}; names, identifier and executable preserved")
    if not args.apply:
        return

    staged = []
    with tempfile.TemporaryDirectory(prefix=".app-icon-stage-", dir=output) as temporary:
        stage_root = Path(temporary)
        for app in apps:
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
            original_entitlements = entitlements(app)
            stage = stage_root / app.name
            run("/usr/bin/ditto", str(app), str(stage))
            data = metadata(stage)
            icon_metadata(data, prefix)
            write_plist(stage / "Info.plist", data)
            for resource in resources:
                target = stage / resource
                if target.is_symlink():
                    raise ValueError("An icon resource must not be a symbolic link")
                shutil.copy2(ICONS / resource, target)
            entitlement_file = stage_root / (app.stem + "-entitlements.plist")
            entitlement_file.write_bytes(plistlib.dumps(original_entitlements))
            # Only the outer bundle changed. Preserve all nested signatures.
            run("/usr/bin/codesign", "--force", "--sign", "-", "--entitlements",
                str(entitlement_file), str(stage))
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(stage))
            if entitlements(stage) != original_entitlements:
                raise ValueError("Signing changed the app entitlements")
            current = metadata(stage)
            if any(current.get(key) != originals[app.name].get(key) for key in IDENTITY_KEYS):
                raise ValueError("Icon application changed bundle identity or names")
            staged.append((app, stage))
        backup_root = output / "backups"
        backup_root.mkdir(exist_ok=True)
        stamp = datetime.datetime.now().strftime("icon-%Y%m%d-%H%M%S-")
        backup = Path(tempfile.mkdtemp(prefix=stamp, dir=backup_root))
        committed = []
        try:
            for app, stage in staged:
                previous = backup / app.name
                os.rename(app, previous)
                committed.append((app, previous))
                os.rename(stage, app)
        except BaseException:
            for app, previous in reversed(committed):
                if app.exists():
                    shutil.rmtree(app)
                os.rename(previous, app)
            raise
        print(f"Applied and verified. Previous app bundles retained at {backup}")


if __name__ == "__main__":
    main()
