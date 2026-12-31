#!/usr/bin/env python3
"""Fail the build unless both bundled dylibs ship, byte-identical,
in the bundle root AND Frameworks/, are structurally sound arm64
MH_DYLIBs with the exact expected install name and original-tweak
marker strings, and the base64 fallbacks embedded in
BundledDylib.swift match the shipped dylibs byte-for-byte.

Identical garbage in both places used to pass (root == Frameworks
was the whole check for FilePickerFix). Now garbage, truncated,
wrong-arch, wrong-dylib, and stale-embedded copies all fail.

Usage: verify-bundled-dylibs.py <path-to-.app>
"""
import base64
import hashlib
import pathlib
import re
import struct
import sys

PAIRS = [
    ("_filePickerFixBase64", "FilePickerFix.dylib"),
    ("_sandboxEscapeBlockBase64", "SandboxEscapeBlock.dylib"),
]
MARKERS = {
    "FilePickerFix.dylib": [
        b"[FilePickerFix]",
        b"documentPicker:didPickDocumentsAtURLs:",
        b"documentPicker:didPickDocumentAtURL:",
    ],
    "SandboxEscapeBlock.dylib": [b"[SandboxEscapeBlock]"],
}


def fail(message):
    print(f"error: {message}", file=sys.stderr)
    return 1


def valid_thin(data, offset, length, name):
    if length < 32 or offset + length > len(data):
        return False
    magic, cpu, _sub, filetype, ncmds, sizeofcmds = struct.unpack_from(
        "<IIIIII", data, offset
    )
    if magic != 0xFEEDFACF or cpu != 0x0100000C or filetype != 6:
        return False
    if not (1 <= ncmds <= 256) or sizeofcmds < ncmds * 8:
        return False
    if 32 + sizeofcmds > length:
        return False
    expected = f"@executable_path/Frameworks/{name}".encode()
    install_names = []
    has_text = False
    cursor = offset + 32
    commands_end = cursor + sizeofcmds
    for _ in range(ncmds):
        if cursor + 8 > commands_end:
            return False
        command, command_size = struct.unpack_from("<II", data, cursor)
        if command_size < 8 or command_size % 8 or cursor + command_size > commands_end:
            return False
        if command == 0x0D:  # LC_ID_DYLIB
            if command_size < 24:
                return False
            (name_offset,) = struct.unpack_from("<I", data, cursor + 8)
            if not (24 <= name_offset < command_size):
                return False
            raw = data[cursor + name_offset : cursor + command_size]
            if b"\0" not in raw:
                return False
            install_names.append(raw.split(b"\0", 1)[0])
        elif command == 0x19:  # LC_SEGMENT_64
            if command_size < 72:
                return False
            segment = data[cursor + 8 : cursor + 24].split(b"\0", 1)[0]
            file_offset, file_size = struct.unpack_from("<QQ", data, cursor + 40)
            if file_offset > length or file_size > length - file_offset:
                return False
            if segment == b"__TEXT" and file_size > 0:
                has_text = True
        elif command == 0x1D:  # LC_CODE_SIGNATURE
            if command_size < 16:
                return False
            data_offset, data_size = struct.unpack_from("<II", data, cursor + 8)
            if data_offset > length or data_size > length - data_offset:
                return False
        cursor += command_size
    if cursor != commands_end or not has_text or install_names != [expected]:
        return False
    slice_bytes = data[offset : offset + length]
    return all(marker in slice_bytes for marker in MARKERS[name])


def valid_bundled_dylib(data, name):
    if len(data) < 32:
        return False
    (magic_le,) = struct.unpack_from("<I", data, 0)
    if magic_le in (0xBEBAFECA, 0xBFBAFECA):  # fat, big-endian header
        is64 = magic_le == 0xBFBAFECA
        (count,) = struct.unpack_from(">I", data, 4)
        entry_size = 32 if is64 else 20
        if not (1 <= count <= 16) or 8 + count * entry_size > len(data):
            return False
        found = False
        for index in range(count):
            entry = 8 + index * entry_size
            if is64:
                offset, size = struct.unpack_from(">QQ", data, entry + 8)
            else:
                offset, size = struct.unpack_from(">II", data, entry + 8)
            if offset > len(data) or size > len(data) - offset or size < 32:
                return False
            if valid_thin(data, offset, size, name):
                found = True
        return found
    return valid_thin(data, 0, len(data), name)


def embedded_bytes(source, variable):
    if len(re.findall(r"private static let " + variable + r"\b", source)) != 1:
        return None
    match = re.search(
        r"private static let " + variable + r"\s*=\s*(.*?)(?=\n\tprivate static let|\n\})",
        source,
        re.S,
    )
    if not match:
        return None
    try:
        return base64.b64decode(
            "".join(re.findall(r'"([A-Za-z0-9+/=]+)"', match.group(1))),
            validate=True,
        )
    except Exception:
        return None


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: verify-bundled-dylibs.py <path-to-.app>", file=sys.stderr)
        return 2
    app = pathlib.Path(sys.argv[1])
    repo = pathlib.Path(__file__).resolve().parents[1]
    source_path = repo / "RyukSign/Utilities/Handlers/BundledDylib.swift"
    if not source_path.is_file():
        return fail(f"{source_path} not found")
    source = source_path.read_text()

    shipped_hashes = {}
    for _variable, name in PAIRS:
        copies = {}
        for directory in (app, app / "Frameworks"):
            path = directory / name
            if not path.is_file():
                return fail(f"{name} missing from {directory}")
            copies[path] = path.read_bytes()
            if not valid_bundled_dylib(copies[path], name):
                return fail(
                    f"{path} is not a valid {name} (arm64 dylib, exact "
                    "install name, original markers, sound load commands)"
                )
        values = list(copies.values())
        if values[0] != values[1]:
            return fail(f"{name} root and Frameworks/ copies differ")
        shipped_hashes[name] = hashlib.sha256(values[0]).hexdigest()

    if len(set(shipped_hashes.values())) != len(shipped_hashes):
        return fail("bundled dylibs are identical to each other")

    for variable, name in PAIRS:
        embedded = embedded_bytes(source, variable)
        if embedded is None:
            return fail(f"{variable} missing or undecodable in BundledDylib.swift")
        if not valid_bundled_dylib(embedded, name):
            return fail(f"embedded {name} in BundledDylib.swift is not valid")
        for directory in (app, app / "Frameworks"):
            shipped = directory / name
            if shipped.read_bytes() != embedded:
                return fail(
                    f"embedded {name} in BundledDylib.swift does not match "
                    f"{shipped}; regenerate the base64 fallback from the "
                    "shipped dylib (compiled from the original source)"
                )
    print("Bundled dylibs valid, identical in root + Frameworks/, embedded fallbacks match")
    return 0


if __name__ == "__main__":
    sys.exit(main())
