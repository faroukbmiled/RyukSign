//
//  HomeSectionsSnapshot.swift
//  RyukSign
//
//  Instant Home, whole page: the last built Home sections
//  (hero pool + every shelf, in order) are persisted as a
//  small trimmed DTO and restored synchronously at first
//  frame, so a cold launch paints the finished Home — hero
//  and all sections in their places — before any catalog
//  decodes. Catalog preload + stale refresh then run behind
//  it and the live rebuild replaces the snapshot only once
//  it covers as many sources (see HomeView._rebuildSections),
//  so sections never shrink, jump, or wait on the network.
//

import Foundation

struct HomeSnapshotRepo: Codable, Sendable {
	var id: String?
	var name: String?
	var subtitle: String?
	var description: String?
	var website: String?
	var iconURL: String?
	var headerURL: String?
	var featuredApps: [String]
}

struct HomeSnapshotApp: Codable, Sendable {
	var id: String?
	var name: String?
	var subtitle: String?
	var description: String?
	var developer: String?
	var version: String?
	/// Seconds since 1970; nil = no date.
	var date: Double?
	var downloadURL: String?
	var localizedDescription: String?
	var iconURL: String?
	var size: Int64?
	var category: String?
	var beta: Bool?
	var screenshots: [String]
	var downloadCount: Int64?
}

/// One Home entry: an app plus the identity Home derived
/// for it, referencing the shared repo table by index.
struct HomeSnapshotEntry: Codable, Sendable {
	var repo: Int
	var app: HomeSnapshotApp
	var sourceID: String?
	var isGitHub: Bool
	var id: String
	var sourceKey: String
	var appKey: String
	var hasScreenshots: Bool
	var isFeatured: Bool
	var name: String
	var subtitle: String
	var version: String?
	var downloads: Int64?
}

struct HomeSnapshotNews: Codable, Sendable {
	var repo: Int
	var sourceKey: String
	var id: String
	var title: String
	var caption: String
	var imageURL: String?
	var darkImageURL: String?
	var imageURLs: [String]
	var url: String?
	var appID: String?
	var date: Double?
	var notify: Bool
	var pinned: Bool
}

struct HomeSnapshotRow: Codable, Sendable {
	var sourceKey: String
	var repo: Int
	var apps: [Int]
}

struct HomeSectionsSnapshot: Codable, Sendable {
	var version: Int = 1
	var savedAt: Double
	/// Catalogs the saved sections were built from; a live
	/// rebuild must cover at least this many (or every
	/// stored source, if fewer) before it may replace them.
	var sourceCount: Int
	var totalCount: Int
	var repos: [HomeSnapshotRepo]
	var entries: [HomeSnapshotEntry]
	var hero: [Int]
	var suggested: [Int]
	var news: [HomeSnapshotNews]
	var gitHub: [Int]
	var recent: [Int]
	var topRows: [HomeSnapshotRow]
	var categories: [[String]] // [name, count]
	var gamesToTry: [Int]
	var topByCategory: [String: [Int]]
	var topAll: [Int]
	var top10: [Int]
}

enum HomeSectionsSnapshotStore {
	// Application Support, not Caches (iOS purges Caches and
	// the next launch silently lost its Home). Excluded from
	// backup: everything here re-derives from the catalogs.
	private static var directory: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("WasmSign", isDirectory: true)
			.appendingPathComponent("HomeSections", isDirectory: true)
	}
	private static var payloadURL: URL {
		directory.appendingPathComponent("sections.json")
	}

	private static var _loaded: HomeSectionsSnapshot??
	/// Synchronous restore for the first frame. The payload
	/// is shelf-sized (hundreds of entries, not catalogs),
	/// so this is a small JSON decode, not a catalog pass.
	static func load() -> HomeSectionsSnapshot? {
		if let cached = _loaded { return cached }
		let result = (try? Data(contentsOf: payloadURL))
			.flatMap { try? JSONDecoder().decode(HomeSectionsSnapshot.self, from: $0) }
			.flatMap { $0.version == 1 && !$0.entries.isEmpty ? $0 : nil }
		_loaded = result
		return result
	}

	private static let _saveLock = NSLock()
	private static var _lastSavedHash: Int?

	/// Persist behind the paint; identical sections (same
	/// entry ids in the same order) skip the write.
	static func save(_ snapshot: HomeSectionsSnapshot) {
		Task.detached(priority: .utility) {
			guard let data = try? JSONEncoder().encode(snapshot) else { return }
			_saveLock.lock()
			defer { _saveLock.unlock() }
			var hasher = Hasher()
			hasher.combine(data.count)
			hasher.combine(snapshot.entries.map(\.id))
			let hash = hasher.finalize()
			guard hash != _lastSavedHash else { return }
			_lastSavedHash = hash
			let fm = FileManager.default
			try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
			var values = URLResourceValues()
			values.isExcludedFromBackup = true
			var dir = directory
			try? dir.setResourceValues(values)
			try? data.write(to: payloadURL, options: .atomic)
		}
	}

	static func clear() {
		_loaded = .some(nil)
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: payloadURL)
		}
	}
}
