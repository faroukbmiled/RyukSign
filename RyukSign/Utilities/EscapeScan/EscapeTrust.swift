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

enum EscapeTrust {
	private static let _bundled = Task.detached(priority: .userInitiated) { await _bundledFingerprints() }

	static func fingerprints() async -> Set<EscapeFingerprint> {
		await _bundled.value.union(EscapeAllowList.stored().flatMap(\.fingerprints))
	}

	private static func _bundledFingerprints() async -> Set<EscapeFingerprint> {
		var fingerprints = Set<EscapeFingerprint>()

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
