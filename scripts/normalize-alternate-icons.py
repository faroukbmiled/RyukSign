#!/usr/bin/env python3
"""Make the staged .app's icon declarations self-sufficient.

actool emits alternate-icon dicts with only CFBundleIconName,
backed by single-size 1024 appiconsets in Assets.car, and the
primary AppIcon60x60@3x / AppIcon83.5x83.5 files never reach
the bundle. After self-signing, LaunchServices on current iOS
refuses name-only alternates ("The icon did not change"), and
an older installed copy signing an update used to strip new
icons entirely. So the unsigned IPA itself must declare, for
every alternate in both sections, CFBundleIconFiles pointing
at the loose @2x/@3x PNGs that ship at the bundle root, and
the primary renditions must really exist. SigningHandler
re-applies the same normalization at sign time; this script
fixes the artifact so any signer preserves working icons.

Usage: normalize-alternate-icons.py <path-to-.app>
"""
import os
import plistlib
import shutil
import sys


def main():
    if len(sys.argv) != 2:
        print("usage: normalize-alternate-icons.py <path-to-.app>",
              file=sys.stderr)
        return 1
    app = sys.argv[1]
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    source_icons = os.path.join(
        repo, "RyukSign", "Resources", "Icons", "Main")

    def bundle_file(name):
        return os.path.join(app, name)

    # Primary renditions, always from source: actool/resource-copy
    # drops some (AppIcon60x60@3x, 83.5 iPad), and copying all four
    # guarantees the shipped primary is exactly the source artwork
    # at every declared size, never a stale compiled rendition.
    for name in ("AppIcon60x60@2x.png",
                 "AppIcon60x60@3x.png",
                 "AppIcon76x76@2x~ipad.png",
                 "AppIcon83.5x83.5@2x~ipad.png"):
        source = os.path.join(source_icons, name)
        if not os.path.isfile(source):
            print(f"error: {name} missing from {source}",
                  file=sys.stderr)
            return 1
        shutil.copyfile(source, bundle_file(name))

    info_path = bundle_file("Info.plist")
    with open(info_path, "rb") as fh:
        info = plistlib.load(fh)

    for section in ("CFBundleIcons", "CFBundleIcons~ipad"):
        icons = info.get(section)
        if not isinstance(icons, dict):
            print(f"error: {section} missing/not a dict",
                  file=sys.stderr)
            return 1
        alternates = icons.get("CFBundleAlternateIcons")
        if not isinstance(alternates, dict) or not alternates:
            print(f"error: {section} CFBundleAlternateIcons "
                  "missing/empty", file=sys.stderr)
            return 1
        for name, value in alternates.items():
            dict_value = dict(value) if isinstance(value, dict) else {}
            dict_value["CFBundleIconName"] = name
            for suffix in ("@2x.png", "@3x.png"):
                if not os.path.isfile(bundle_file(name + suffix)):
                    print(f"error: {name}{suffix} missing at "
                          "bundle root", file=sys.stderr)
                    return 1
            dict_value["CFBundleIconFiles"] = [name]
            alternates[name] = dict_value
        primary_files = (["AppIcon60x60", "AppIcon76x76",
                          "AppIcon83.5x83.5"]
                         if section == "CFBundleIcons~ipad"
                         else ["AppIcon60x60"])
        icons["CFBundlePrimaryIcon"] = {
            "CFBundleIconFiles": primary_files,
            "CFBundleIconName": "AppIcon",
        }
        info[section] = icons

    with open(info_path, "wb") as fh:
        plistlib.dump(info, fh, fmt=plistlib.FMT_BINARY)
    print(f"Alternate icons normalized in {app} "
          "(CFBundleIconFiles x2 sections, primary renditions)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
