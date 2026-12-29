//
//  EscapeTrust.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// Matched by contents so a same-named fake is still scanned
final class EscapeAllowList: ObservableObject {
	struct Entry: Codable, Identifiable, Hashable {
		var id: String { fingerprints.map(\.digest).joined() }
		let name: String
		let fingerprints: [EscapeFingerprint]
	}

	static let shared = EscapeAllowList()
	private static let _key = "Feather.escapeScanAllowed"

	@Published private(set) var entries: [Entry]

	private init() {
		entries = Self.stored()
	}

	static func stored() -> [Entry] {
		UserDefaults.standard.data(forKey: _key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
	}

	func allow(_ binary: EscapeBinaryReport) {
		let entry = Entry(name: binary.name, fingerprints: binary.fingerprints)
		guard !entry.fingerprints.isEmpty, !entries.contains(entry) else { return }
		entries.append(entry)
		_save()
	}

	func remove(atOffsets offsets: IndexSet) {
		entries.remove(atOffsets: offsets)
		_save()
	}

	private func _save() {
		UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self._key)
	}
}

/// Apps the user chose to trust: future signs/installs of the same
/// original bundle ID skip the escape-scan warning entirely.
final class EscapeTrustedApps: ObservableObject {
	struct Entry: Codable, Identifiable, Hashable {
		var id: String { bundleIdentifier }
		let name: String
		let bundleIdentifier: String
	}

	static let shared = EscapeTrustedApps()
	private static let _key = "Feather.escapeScanTrustedApps"

	@Published private(set) var entries: [Entry]

	private init() { entries = Self.stored() }

	static func stored() -> [Entry] {
		UserDefaults.standard.data(forKey: _key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
	}

	static func isTrusted(bundleIdentifier: String?) -> Bool {
		guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
		return stored().contains { $0.bundleIdentifier == bundleIdentifier }
	}

	func trust(name: String, bundleIdentifier: String) {
		guard !bundleIdentifier.isEmpty else { return }
		entries.removeAll { $0.bundleIdentifier == bundleIdentifier }
		entries.append(Entry(name: name, bundleIdentifier: bundleIdentifier))
		entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
		_save()
	}

	func remove(atOffsets offsets: IndexSet) {
		entries.remove(atOffsets: offsets)
		_save()
	}

	private func _save() {
		UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self._key)
	}
}

enum EscapeTrust {
	/// Guards from earlier releases, still inside apps signed back then: 4.0 to 4.4, then 4.5
	static let pastGuards: Set<EscapeFingerprint> = [
		.init(
			size: 65536,
			digest: "d719a16e0e768f2f684c22b7b9818356ffe14df88ff5e1e48dfc260e5bf91046",
			links: "fcf87ad50671fed876bd2ec457d430cb1b2d79de1ce45e88c853b10891fd7ee3"
		),
		.init(
			size: 65536,
			digest: "7f5e2ada337911991c540a45846da9f5597c6c96aa8281594abb32ab4b1a14a9",
			links: "dc798f39e023ed11d4eee3c7024607056a0b382967eca8812bf6108964732ba2"
		)
	]

	private static let _bundled = Task.detached(priority: .userInitiated) { await _bundledFingerprints() }

	static func fingerprints() async -> Set<EscapeFingerprint> {
		await _bundled.value.union(EscapeAllowList.stored().flatMap(\.fingerprints))
	}

	private static func _bundledFingerprints() async -> Set<EscapeFingerprint> {
		var fingerprints = pastGuards

		if let guardURL = Bundle.main.url(forResource: "SandboxEscapeBlock", withExtension: "dylib") {
			fingerprints.formUnion(EscapeScanner.fingerprints(of: guardURL))
		}

		if let ellekit = Bundle.main.url(forResource: "ellekit", withExtension: "deb") {
			let directory = FileManager.default.uniqueTemporaryDirectory("EscapeTrust")
			defer { try? FileManager.default.removeItem(at: directory) }

			for root in (try? await DebArchive.extractData(from: ellekit, into: directory)) ?? [] {
				let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
				for file in files {
					fingerprints.formUnion(EscapeScanner.fingerprints(of: file))
				}
			}
		}

		return fingerprints
	}
}
