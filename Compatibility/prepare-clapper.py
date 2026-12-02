#!/usr/bin/env python3
"""Prepare an independent Clapper IPA copy for an Apple Silicon Mac smoke test.

Requires Xcode command line tools. The original IPA and any existing output are
never changed. This does not decrypt binaries or install/launch the resulting app.
"""

import argparse
import os
from pathlib import Path, PurePosixPath
import plistlib
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile


BUNDLE_ID = "com.newsclapper.video"
SWIFT_UIKIT = "/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib"
LIBRARY_PATH = "@executable_path/Frameworks/ClapperCompatibility.dylib"
MACHO_ARM64 = b"\xcf\xfa\xed\xfe"
OTHER_MACHO = {b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca",
               b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca"}


def run(*args):
    result = subprocess.run([str(arg) for arg in args], capture_output=True, text=True)
    if result.returncode:
        raise ValueError("Command failed: " + " ".join(str(arg) for arg in args) +
                         "\n" + (result.stdout + result.stderr)[-8000:])
    return result.stdout


def commands(data):
    """Validate and iterate the load commands of a thin arm64 Mach-O."""
    if len(data) < 32 or data[:4] != MACHO_ARM64:
        raise ValueError("Expected a thin, little-endian 64-bit Mach-O")
    if struct.unpack_from("<I", data, 4)[0] != 0x0100000C:
        raise ValueError("Expected arm64 architecture")
    count, size = struct.unpack_from("<II", data, 16)
    end = 32 + size
    if end > len(data) or count > size // 8:
        raise ValueError("Invalid Mach-O load command table")
    offset = 32
    result = []
    for _ in range(count):
        if offset + 8 > end:
            raise ValueError("Truncated Mach-O load command")
        command, length = struct.unpack_from("<II", data, offset)
        if length < 8 or length % 8 or offset + length > end:
            raise ValueError("Invalid Mach-O load command length")
        result.append((command, offset, length))
        offset += length
    if offset != end:
        raise ValueError("Mach-O load command size mismatch")
    return result


def dependencies(data):
    result = []
    for command, offset, length in commands(data):
        if command not in (0xC, 0x80000018, 0x8000001F, 0x80000023):
            continue
        if length < 24:
            raise ValueError("Invalid Mach-O dylib command")
        name_offset = struct.unpack_from("<I", data, offset + 8)[0]
        if not 24 <= name_offset < length:
            raise ValueError("Invalid Mach-O dylib name offset")
        name_data = data[offset + name_offset:offset + length]
        if b"\0" not in name_data:
            raise ValueError("Unterminated Mach-O dylib name")
        result.append(name_data.split(b"\0", 1)[0].decode("utf-8"))
    return result


def validate_unencrypted(data):
    for command, offset, length in commands(data):
        if command in (0x21, 0x2C):
            if length < 20 or struct.unpack_from("<I", data, offset + 16)[0]:
                raise ValueError("Encrypted binary: supply an already unencrypted IPA")


def inject_library(executable):
    """Append a load command only within verified, unused header padding."""
    data = bytearray(executable.read_bytes())
    table = commands(data)
    if LIBRARY_PATH in dependencies(data):
        return
    count, size = struct.unpack_from("<II", data, 16)
    start = 32 + size
    name = LIBRARY_PATH.encode("utf-8") + b"\0"
    length = (24 + len(name) + 7) & ~7
    end = start + length
    first_content = len(data)
    for command, offset, command_size in table:
        if command != 0x19:  # LC_SEGMENT_64
            continue
        if command_size < 72:
            raise ValueError("Truncated Mach-O segment")
        file_offset, file_size = struct.unpack_from("<QQ", data, offset + 40)
        if file_offset and file_size:
            first_content = min(first_content, file_offset)
        section_count = struct.unpack_from("<I", data, offset + 64)[0]
        if 72 + section_count * 80 > command_size:
            raise ValueError("Truncated Mach-O sections")
        for section_index in range(section_count):
            section = offset + 72 + section_index * 80
            section_size = struct.unpack_from("<Q", data, section + 40)[0]
            section_offset = struct.unpack_from("<I", data, section + 48)[0]
            if section_offset and section_size:
                first_content = min(first_content, section_offset)
    if end > first_content or end > len(data) or any(data[start:end]):
        raise ValueError("Insufficient unused Mach-O header padding for compatibility library")
    entry = struct.pack("<IIIIII", 0xC, length, 24, 0, 0x10000, 0x10000) + name
    data[start:end] = entry.ljust(length, b"\0")
    struct.pack_into("<II", data, 16, count + 1, size + length)
    commands(data)
    executable.write_bytes(data)


def extract_archive(ipa, destination):
    with zipfile.ZipFile(ipa) as archive:
        seen = set()
        entries = archive.infolist()
        if len(entries) > 50000 or sum(item.file_size for item in entries) > 4 * 1024**3:
            raise ValueError("IPA exceeds the preparation size limit")
        for item in entries:
            name = PurePosixPath(item.filename)
            mode = item.external_attr >> 16
            if (name.is_absolute() or ".." in name.parts or "\\" in item.filename or
                    "\0" in item.filename or not name.parts or name in seen or
                    stat.S_ISLNK(mode) or (mode and stat.S_IFMT(mode) not in
                                         (0, stat.S_IFREG, stat.S_IFDIR))):
                raise ValueError("Unsupported or unsafe ZIP entry: " + item.filename)
            seen.add(name)
        for item in entries:
            target = destination.joinpath(*PurePosixPath(item.filename).parts)
            if item.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(item) as source, target.open("xb") as output:
                shutil.copyfileobj(source, output)
            target.chmod((item.external_attr >> 16) & 0o777 or 0o644)


def prepare(ipa, output, library):
    if output.suffix != ".app":
        raise ValueError("--output must end in .app")
    if os.path.lexists(output):
        raise ValueError("Output already exists; choose a new --output path")
    if library:
        data = library.read_bytes()
        validate_unencrypted(data)
        if struct.unpack_from("<I", data, 12)[0] != 6:
            raise ValueError("--library must be a Mach-O dynamic library")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".clapper-prepare-", dir=output.parent) as temp:
        stage = Path(temp)
        extract_archive(ipa, stage)
        apps = list((stage / "Payload").glob("*.app"))
        if len(apps) != 1:
            raise ValueError("Expected exactly one app in Payload")
        app = apps[0]
        info_path = app / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        if info.get("CFBundleIdentifier") != BUNDLE_ID:
            raise ValueError("This preparation script only supports " + BUNDLE_ID)
        executable_name = info.get("CFBundleExecutable", "")
        if not executable_name or Path(executable_name).name != executable_name:
            raise ValueError("Unsafe or missing CFBundleExecutable")
        executable = app / executable_name
        validate_unencrypted(executable.read_bytes())
        if library:
            target = app / "Frameworks" / "ClapperCompatibility.dylib"
            if target.exists():
                raise ValueError("IPA already includes ClapperCompatibility.dylib")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(library, target)
            cover = library.parent / "WMS-Cover.png"
            if not cover.is_file():
                raise ValueError("Privacy cover is missing; rebuild the compatibility library")
            shutil.copy2(cover, app / "WMS-Cover.png")
        binaries = []
        for path in app.rglob("*"):
            if not path.is_file():
                continue
            with path.open("rb") as stream:
                magic = stream.read(4)
            if magic in OTHER_MACHO:
                raise ValueError("Unsupported Mach-O architecture or fat binary: " + str(path))
            if magic != MACHO_ARM64:
                continue
            data = path.read_bytes()
            validate_unencrypted(data)
            binaries.append(path)
        print("Converting", len(binaries), "unencrypted arm64 binaries", flush=True)
        for path in binaries:
            imports = dependencies(path.read_bytes())
            run("/usr/bin/xcrun", "vtool", "-set-build-version", "maccatalyst", "11.0", "14.0",
                "-replace", "-output", path, path)
            for original in ("@rpath/libswiftUIKit.dylib", "/usr/lib/swift/libswiftUIKit.dylib"):
                if original in imports:
                    run("/usr/bin/install_name_tool", "-change", original, SWIFT_UIKIT, path)
            path.chmod(0o755)
        if library:
            inject_library(executable)
        info["MinimumOSVersion"] = "11.0"
        info["UIRequiresFullScreen"] = False
        info_path.write_bytes(plistlib.dumps(info))
        for path in list(app.rglob("embedded.mobileprovision")):
            path.unlink()
        for path in sorted(app.rglob("_CodeSignature"), key=lambda p: len(p.parts), reverse=True):
            if path.is_dir():
                shutil.rmtree(path)
        entitlements = stage / "smoke-test.entitlements"
        entitlements.write_bytes(plistlib.dumps({
            "com.apple.security.app-sandbox": True,
            "com.apple.security.network.client": True,
            "com.apple.security.network.server": True,
            "com.apple.security.device.camera": True,
            "com.apple.security.device.audio-input": True,
            "com.apple.security.assets.pictures.read-write": True,
            "com.apple.security.assets.movies.read-write": True,
            "com.apple.security.files.user-selected.read-write": True,
        }))
        for path in binaries:
            run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", path)
        bundles = [path for path in app.rglob("*") if path.is_dir() and
                   path.suffix in (".framework", ".appex", ".bundle", ".app")]
        for bundle in sorted(bundles, key=lambda p: len(p.parts), reverse=True):
            # Resource-only bundles are sealed by their containing bundle.
            if (bundle / "Info.plist").exists():
                metadata = plistlib.loads((bundle / "Info.plist").read_bytes())
                if metadata.get("CFBundleExecutable"):
                    run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", bundle)
        run("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none",
            "--entitlements", entitlements, app)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
        for path in binaries:
            data = path.read_bytes()
            platforms = [struct.unpack_from("<I", data, offset + 8)[0]
                         for command, offset, _ in commands(data) if command == 0x32]
            if platforms != [6]:
                raise ValueError("Binary did not convert to Mac Catalyst: " + str(path))
            if any(name in dependencies(data) for name in
                   ("@rpath/libswiftUIKit.dylib", "/usr/lib/swift/libswiftUIKit.dylib")):
                raise ValueError("Unconverted Swift UIKit dependency: " + str(path))
        if library and LIBRARY_PATH not in dependencies(executable.read_bytes()):
            raise ValueError("Compatibility library load command was not installed")
        # Check again immediately before publishing the completed, verified copy.
        if os.path.lexists(output):
            raise ValueError("Output appeared during preparation; refusing to overwrite")
        app.rename(output)
    print("Prepared and verified:", output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--library", type=Path, help="Optional thin arm64 compatibility dylib")
    args = parser.parse_args()
    try:
        prepare(args.ipa.expanduser().absolute(), args.output.expanduser().absolute(),
                args.library.expanduser().absolute() if args.library else None)
    except (OSError, ValueError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        print("Preparation failed:", error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
