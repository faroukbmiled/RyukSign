#!/usr/bin/env python3
"""Fail the build if the dylibs embedded as base64 in BundledDylib.swift
(the last-resort fallback when an old self-signed copy stripped its
bundled copies) no longer match the dylibs this build actually ships.

Usage: verify-bundled-dylibs.py <path-to-.app>
"""
import base64
import pathlib
import re
import sys

PAIRS = [
    ("_filePickerFixBase64", "FilePickerFix.dylib"),
    ("_sandboxEscapeBlockBase64", "SandboxEscapeBlock.dylib"),
]


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: verify-bundled-dylibs.py <path-to-.app>", file=sys.stderr)
        return 2
    app = pathlib.Path(sys.argv[1])
    source = pathlib.Path("RyukSign/Utilities/Handlers/BundledDylib.swift").read_text()
    for variable, name in PAIRS:
        match = re.search(
            variable + r"\s*=\s*(.*?)(?=\n\tprivate static let|\n\})", source, re.S
        )
        if not match:
            print(f"error: {variable} not found in BundledDylib.swift", file=sys.stderr)
            return 1
        embedded = base64.b64decode(
            "".join(re.findall(r'"([A-Za-z0-9+/=]+)"', match.group(1))), validate=True
        )
        for directory in (app, app / "Frameworks"):
            shipped = directory / name
            if not shipped.is_file() or shipped.read_bytes() != embedded:
                print(
                    f"error: embedded {name} in BundledDylib.swift does not match "
                    f"{shipped}; regenerate the base64 fallback",
                    file=sys.stderr,
                )
                return 1
    print("Embedded bundled-dylib fallbacks match the shipped dylibs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
