#!/bin/bash
# Prints the EscapeTrust.pastGuards entry for the guard inside a released IPA
# Run it on the previous release whenever Tweaks/SandboxEscapeBlock changes
#   scripts/guard-fingerprint.sh RyukSign.ipa
set -euo pipefail

SCAN="$(cd "$(dirname "$0")/.." && pwd)/RyukSign/Utilities/EscapeScan"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

unzip -qoj "$1" '*/SandboxEscapeBlock.dylib' -d "$WORK"
cat > "$WORK/main.swift" <<'SWIFT'
import Foundation

protocol LocalizedDescribable { var localizedDescription: String { get } }
extension String {
	static func localized(_ key: String) -> String { key }
	static func localized(_ key: String, arguments: CVarArg...) -> String { key }
}

for print in EscapeScanner.fingerprints(of: URL(fileURLWithPath: CommandLine.arguments[1])) {
	Swift.print(".init(size: \(print.size), digest: \"\(print.digest)\", links: \"\(print.links ?? "")\")")
}
SWIFT
swiftc "$WORK/main.swift" "$SCAN"/{EscapeRule,EscapeScanner,MachOImage,SyscallTracer}.swift -o "$WORK/fingerprint"
"$WORK/fingerprint" "$WORK/SandboxEscapeBlock.dylib"
