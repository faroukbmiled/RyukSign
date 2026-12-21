//
//  EscapeRule.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct EscapeRule: Identifiable, Hashable {
	let id: String
	let title: String
	let exploits: String
	let needles: [String]

	// Joined at runtime so RyukSign never matches its own rules
	private static func _join(_ parts: String...) -> String { parts.joined(separator: "_") }
	private static func _path(_ parts: String...) -> String { parts.joined(separator: "/") }

	static let rawSyscalls = EscapeRule(
		id: "syscall",
		title: .localized("Raw Syscalls"),
		exploits: .localized("Can bypass the injected guard"),
		needles: []
	)

	static let all: [EscapeRule] = [
		EscapeRule(
			id: "token",
			title: .localized("Redeems Sandbox Tokens"),
			exploits: "bad_query, worse_query, hotd0g",
			needles: [
				_join("sandbox", "extension", "consume"),
				_join("sandbox", "consume", "extension"),
				_join("sandbox", "consume", "fs", "extension"),
				_join("sandbox", "consume", "mach", "extension")
			]
		),
		EscapeRule(
			id: "sandboxcall",
			title: .localized("Calls the Sandbox Directly"),
			exploits: .localized("Token redemption"),
			needles: [_join("", "", "mac", "syscall"), _join("", "", "sandbox", "ms")]
		),
		EscapeRule(
			id: "container",
			title: .localized("Forges Container Queries"),
			exploits: "bad_query, worse_query",
			needles: [
				_join("container", "query", "operation", "set", "part", "domain"),
				_join("container", "copy", "sandbox", "token"),
				_path("", "usr", "lib", "system", _join("libsystem", "containermanager"))
			]
		),
		EscapeRule(
			id: "shortcuts",
			title: .localized("Talks to the Shortcuts Daemon"),
			exploits: "hotd0g",
			needles: [
				["com.apple.siri", "VoiceShortcuts.xpc"].joined(separator: "."),
				["VCVoiceShortcut", "ManagerXPCInterface"].joined(),
				["resolveBookmarkData", "completion", ""].joined(separator: ":"),
				["FPSandboxing", "URLWrapper"].joined(),
				["Photos", "FileProvider"].joined()
			]
		),
		EscapeRule(
			id: "inode",
			title: .localized("Looks Up Files by Inode"),
			exploits: "pathleak, bad_query",
			needles: [["fs", "getpath"].joined(), _join("openbyid", "np")]
		),
		EscapeRule(
			id: "paths",
			title: .localized("Targets Other Apps' Data"),
			exploits: .localized("Hardcoded paths"),
			needles: [
				_path("", "var", "mobile", "Containers", "Data", "Application"),
				_path("", "var", "mobile", "Containers", "Shared", "AppGroup"),
				_path("", "var", "mobile", "Library", "SMS")
			]
		)
	]
}

struct EscapeFinding: Hashable {
	let rule: EscapeRule
	let details: [String]
}

/// Survives re-signing, changes with any code or data edit
struct EscapeFingerprint: Hashable, Codable {
	let size: Int
	let digest: String
}

struct EscapeBinaryReport: Identifiable {
	enum Kind {
		case app, appExtension, framework, library, helper, disguised
	}

	var id: String { path }
	let path: String
	let kind: Kind
	let findings: [EscapeFinding]
	let encrypted: Bool
	/// Empty when it can't be pinned by contents
	let fingerprints: [EscapeFingerprint]

	var name: String { (path as NSString).lastPathComponent }
	var looksLikeGuard: Bool { name.hasPrefix("SandboxEscapeBlock") && name.hasSuffix(".dylib") }
}

struct EscapeReport {
	let scanned: Int
	private(set) var allowed: Int
	private(set) var binaries: [EscapeBinaryReport]

	init(scanned: Int, allowed: Int, binaries: [EscapeBinaryReport]) {
		self.scanned = scanned
		self.allowed = allowed
		self.binaries = binaries
	}

	var flagged: [EscapeBinaryReport] { binaries.filter { !$0.findings.isEmpty } }
	var encrypted: [EscapeBinaryReport] { binaries.filter(\.encrypted) }
	var isClean: Bool { flagged.isEmpty }

	mutating func markAllowed(_ binary: EscapeBinaryReport) {
		binaries.removeAll { $0.id == binary.id }
		allowed += 1
	}

	var text: String {
		var lines = [String.localized("Scanned %lld binaries", arguments: scanned)]
		for binary in flagged {
			lines.append("")
			lines.append(binary.path)
			for finding in binary.findings {
				lines.append("  \(finding.rule.title) (\(finding.rule.exploits))")
				lines.append(contentsOf: finding.details.map { "    \($0)" })
			}
		}
		return lines.joined(separator: "\n")
	}
}
