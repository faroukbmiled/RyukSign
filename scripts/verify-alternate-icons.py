#!/usr/bin/env python3
"""Fail the build unless EVERY alternate icon is really in the bundle.

Checks, for the staged .app (or final .ipa) passed as argv[1]:
  * Info.plist CFBundleIcons and CFBundleIcons~ipad declare exactly
    EXPECTED alternates (no missing, no surprise extra), each dict
    naming itself, with any CFBundleIconFiles resolving to real
    files in the bundle (no dangling entries),
  * the primary icon in both sections is AppIcon with a non-empty
    file list that resolves, iPhone 60pt and iPad 76pt included,
    and 120px + 180px primary renditions present,
  * every alternate (plus primary preview WasmTeal) has loose
    @2x.png (120x120) and @3x.png (180x180) at the bundle root
    (Settings preview loads them; LaunchServices refuses
    name-only icons after self-signing) — real PNG dimensions,
    not just non-empty files,
  * Assets.car contains each alternate's name (compiled rendition),
  * EXPECTED still matches every source list that must agree with
    it: the pbxproj ASSETCATALOG alternate names, the AppIconView
    rows, and SigningHandler's known alternates.

Adding an icon means adding its name here too — that is the point:
the build must not ship an icon nobody verified. All problems are
reported, not just the first.
"""
import os
import plistlib
import re
import struct
import sys
import zipfile

EXPECTED = {
    "WasmDark", "WasmPeach", "WasmPastel", "WasmMint", "WasmAurora",
    "WasmSunset", "WasmOcean", "WasmRose", "WasmBubble",
    "WasmAquaLight", "WasmAquaDark", "WasmGlowDark", "WasmGlassLight",
    "WasmWaveLight", "WasmVioletLight", "WasmMintLight",
    "RyukSign", "RyukSignWhite", "RyukSignBlack", "RyukSignV2",
    "RyukSignClassic", "RyukSignOG", "Feather", "Wing",
    "Donor", "V0", "V1", "V1Mac", "V2Mac",
}

ERRORS = []


def error(msg):
    ERRORS.append(msg)


class Bundle:
    """Read bundle-root files from a .app directory or an .ipa."""

    def __init__(self, path):
        self.zip = None
        self.prefix = ""
        self.root = path
        if os.path.isfile(path):
            self.zip = zipfile.ZipFile(path)
            apps = {
                name.split("/")[1]
                for name in self.zip.namelist()
                if name.startswith("Payload/") and len(name.split("/")) >= 3
                and name.split("/")[1].endswith(".app")
            }
            if len(apps) != 1:
                error(f"IPA must contain exactly one Payload app, found {sorted(apps)}")
                apps = apps or {"<none>.app"}
            self.prefix = f"Payload/{sorted(apps)[0]}/"

    def read(self, name):
        if self.zip is not None:
            try:
                return self.zip.read(self.prefix + name)
            except KeyError:
                return None
        path = os.path.join(self.root, name)
        if not os.path.isfile(path):
            return None
        with open(path, "rb") as fh:
            return fh.read()


def png_dimensions(data, label):
    """(width, height) from IHDR, tolerating Apple's CgBI chunk."""
    if not data or data[:8] != b"\x89PNG\r\n\x1a\n":
        error(f"{label} is not a PNG")
        return None
    offset = 8
    dimensions = None
    while offset + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[offset:offset + 8])
        if offset + 12 + length > len(data):
            error(f"{label} has a truncated {kind.decode(errors='replace')} chunk")
            return None
        if kind == b"IHDR" and length >= 8:
            dimensions = struct.unpack(">II", data[offset + 8:offset + 16])
        if kind == b"IEND":
            if dimensions is None:
                error(f"{label} has no IHDR chunk")
            return dimensions
        offset += 12 + length
    error(f"{label} has no IEND chunk (truncated PNG)")
    return None


def check_png(bundle, name, expected_side=None):
    data = bundle.read(name)
    if not data:
        error(f"{name} missing/empty at bundle root")
        return False
    dimensions = png_dimensions(data, name)
    if dimensions is None:
        return False
    if expected_side is not None and dimensions != (expected_side, expected_side):
        error(f"{name} is {dimensions[0]}x{dimensions[1]}, expected "
              f"{expected_side}x{expected_side}")
        return False
    if dimensions[0] != dimensions[1]:
        error(f"{name} is not square: {dimensions[0]}x{dimensions[1]}")
        return False
    return True


VARIANT_SUFFIXES = ("@3x.png", "@2x.png", "@3x~ipad.png", "@2x~ipad.png",
                    "~ipad.png", ".png")


def declared_file_resolves(bundle, base, label):
    """A CFBundleIconFiles base must resolve to a real PNG variant."""
    if not isinstance(base, str) or not base or "/" in base:
        error(f"{label} declares invalid icon file {base!r}")
        return
    variants = [base] if base.endswith(".png") else [base + s for s in VARIANT_SUFFIXES]
    present = [v for v in variants if bundle.read(v)]
    if not present:
        error(f"{label} declares {base!r} but none of {variants} is in the bundle")
        return
    for variant in present:
        check_png(bundle, variant)


def check_icon_dict(bundle, section, name, value):
    label = f"{section} alternate {name}"
    if not isinstance(value, dict):
        error(f"{label} is not a dict: {value!r}")
        return
    unexpected = set(value) - {"CFBundleIconName", "CFBundleIconFiles"}
    if unexpected:
        error(f"{label} has unexpected keys {sorted(unexpected)}: {value!r}")
    if value.get("CFBundleIconName") != name:
        error(f"{label} CFBundleIconName is {value.get('CFBundleIconName')!r}")
    if "CFBundleIconFiles" in value:
        files = value["CFBundleIconFiles"]
        if not isinstance(files, list) or not files:
            error(f"{label} CFBundleIconFiles is not a non-empty list: {files!r}")
        else:
            if len(set(files)) != len(files):
                error(f"{label} CFBundleIconFiles has duplicates: {files!r}")
            for base in files:
                declared_file_resolves(bundle, base, label)


def check_primary(bundle, section, icons):
    label = f"{section} primary"
    primary = icons.get("CFBundlePrimaryIcon")
    if not isinstance(primary, dict):
        error(f"{label} is not a dict: {primary!r}")
        return
    if primary.get("CFBundleIconName") != "AppIcon":
        error(f"{label} icon name is not AppIcon: {primary!r}")
    files = primary.get("CFBundleIconFiles")
    if not isinstance(files, list) or not files:
        error(f"{label} CFBundleIconFiles is not a non-empty list: {files!r}")
        return
    if "AppIcon60x60" not in files:
        error(f"{label} does not declare AppIcon60x60: {files!r}")
    if section == "CFBundleIcons~ipad" and "AppIcon76x76" not in files:
        error(f"{label} does not declare AppIcon76x76: {files!r}")
    for base in files:
        declared_file_resolves(bundle, base, label)


def check_source_lists():
    """EXPECTED vs pbxproj / AppIconView / SigningHandler lists."""
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    def read_source(relative):
        path = os.path.join(repo, relative)
        if not os.path.isfile(path):
            error(f"source list check: {relative} not found")
            return ""
        with open(path, encoding="utf-8") as fh:
            return fh.read()

    def compare(label, names):
        if set(names) != EXPECTED:
            error(f"{label} list mismatch: "
                  f"missing={sorted(EXPECTED - set(names))} "
                  f"extra={sorted(set(names) - EXPECTED)}")

    pbxproj = read_source("RyukSign.xcodeproj/project.pbxproj")
    lists = re.findall(
        r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "([^"]*)";', pbxproj)
    if not lists:
        error("source list check: no ASSETCATALOG alternate names in pbxproj")
    for names in lists:
        compare("pbxproj ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES",
                names.split())

    icon_view = read_source("RyukSign/Views/Settings/App Icon/AppIconView.swift")
    compare("AppIconView rows", re.findall(r'key: "([^"]+)"', icon_view))

    handler = read_source("RyukSign/Utilities/Handlers/SigningHandler.swift")
    match = re.search(r"let alternateNames = \[(.*?)\]", handler, re.S)
    if not match:
        error("source list check: SigningHandler alternateNames not found")
    else:
        compare("SigningHandler alternateNames",
                re.findall(r'"([^"]+)"', match.group(1)))


def main():
    if len(sys.argv) != 2:
        print("usage: verify-alternate-icons.py <path-to-.app-or-.ipa>",
              file=sys.stderr)
        return 1
    bundle = Bundle(sys.argv[1])

    raw_info = bundle.read("Info.plist")
    if not raw_info:
        error("Info.plist missing/empty")
        info = {}
    else:
        try:
            info = plistlib.loads(raw_info)
        except Exception as exc:  # noqa: BLE001 - report, don't crash
            error(f"Info.plist does not parse: {exc}")
            info = {}

    for section in ("CFBundleIcons", "CFBundleIcons~ipad"):
        icons = info.get(section)
        if not isinstance(icons, dict):
            error(f"{section} missing/not a dict: {icons!r}")
            continue
        alternates = icons.get("CFBundleAlternateIcons")
        if not isinstance(alternates, dict):
            error(f"{section} CFBundleAlternateIcons missing/not a dict")
            alternates = {}
        declared = set(alternates)
        if declared != EXPECTED:
            error(f"{section} alternates mismatch: "
                  f"missing={sorted(EXPECTED - declared)} "
                  f"extra={sorted(declared - EXPECTED)}")
        for name in sorted(declared & EXPECTED):
            check_icon_dict(bundle, section, name, alternates[name])
        check_primary(bundle, section, icons)

    for name in sorted(EXPECTED | {"WasmTeal"}):
        check_png(bundle, name + "@2x.png", 120)
        check_png(bundle, name + "@3x.png", 180)

    # Primary renditions at both phone scales, whichever base
    # name actool emitted them under, with exact dimensions.
    for candidates, side in ((("AppIcon60x60@2x.png", "AppIcon@2x.png"), 120),
                             (("AppIcon60x60@3x.png", "AppIcon@3x.png"), 180)):
        present = [c for c in candidates if bundle.read(c)]
        if not present:
            error(f"no {side}px primary icon file ({' or '.join(candidates)})")
        for candidate in present:
            check_png(bundle, candidate, side)
    check_png(bundle, "AppIcon76x76@2x~ipad.png", 152)
    if bundle.read("AppIcon83.5x83.5@2x~ipad.png"):
        check_png(bundle, "AppIcon83.5x83.5@2x~ipad.png", 167)

    car = bundle.read("Assets.car")
    if not car:
        error("Assets.car missing/empty")
    else:
        for name in sorted(EXPECTED | {"AppIcon"}):
            if name.encode() not in car:
                error(f"{name} not found in Assets.car")

    check_source_lists()

    if ERRORS:
        for message in ERRORS:
            print(f"error: {message}", file=sys.stderr)
        print(f"{len(ERRORS)} alternate-icon problem(s) in {sys.argv[1]}",
              file=sys.stderr)
        return 1
    print(f"All {len(EXPECTED)} alternate icons verified in {sys.argv[1]} "
          "(Info.plist dicts x2, primary, loose @2x/@3x PNG dimensions, "
          "Assets.car, source lists)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
