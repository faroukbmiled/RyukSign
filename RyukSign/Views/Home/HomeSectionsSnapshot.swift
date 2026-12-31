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
	/// Banner artwork; nil in payloads saved before it
	/// was persisted (restored hero/Today then simply
	/// had no banner until the live rebuild landed).
	var bannerURL: String? = nil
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
	/// Original source keys for Arcade Games aggregate
	/// entries; nil in older payloads / ordinary entries.
	var originSourceKeys: [String]? = nil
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

/// Browse Categories tile, persisted ready-made (v2):
/// re-deriving these on restore meant text-splitting every
/// snapshot entry on the main thread before first paint.
struct HomeSnapshotBrowseCategory: Codable, Sendable {
	var name: String
	var count: Int
	var entries: [Int]
	var colorA: UInt
	var colorB: UInt
}

struct HomeSectionsSnapshot: Codable, Sendable {
	var version: Int = 2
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
	/// Added later; nil in older payloads.
	var top10Games: [Int]? = nil
	/// v2; nil in v1 payloads (derived on restore then).
	var browseCategories: [HomeSnapshotBrowseCategory]? = nil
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

	private static let _lock = NSLock()
	private static var _prepared = false
	private static var _loaded: HomeSectionsSnapshot??
	private static var _generation = 0
	private static var _lastFingerprint: UInt64?

	/// Synchronous restore for the first frame. The payload
	/// is shelf-sized and trimmed (see _persistSectionsSnapshot),
	/// memory-mapped, and decoded once per launch.
	static func load() -> HomeSectionsSnapshot? {
		_lock.lock()
		if let cached = _loaded {
			_lock.unlock()
			return cached
		}
		_lock.unlock()
		let result = _loadFromDisk()
		_lock.lock()
		_loaded = result
		_lock.unlock()
		return result
	}

	private static func _loadFromDisk() -> HomeSectionsSnapshot? {
		guard let data = try? Data(contentsOf: payloadURL, options: .mappedIfSafe),
			  !data.isEmpty
		else { return nil }
		guard let snapshot = try? JSONDecoder().decode(HomeSectionsSnapshot.self, from: data),
			  (1...2).contains(snapshot.version),
			  !snapshot.entries.isEmpty
		else {
			// Corrupt / future payload: drop it instead of
			// failing the same decode on every launch.
			try? FileManager.default.removeItem(at: payloadURL)
			return nil
		}
		return snapshot
	}

	/// Persist behind the paint. Debounced (rebuilds land in
	/// bursts while catalogs trickle in; only the latest
	/// writes) and fingerprint-checked BEFORE encoding —
	/// identical sections used to pay a full JSON encode of
	/// hundreds of entries just to learn nothing changed.
	static func save(_ snapshot: HomeSectionsSnapshot) {
		_lock.lock()
		_generation += 1
		let generation = _generation
		_lock.unlock()
		Task.detached(priority: .utility) {
			try? await Task.sleep(nanoseconds: 350_000_000)
			let fingerprint = _fingerprint(snapshot)
			_lock.lock()
			let current = generation == _generation
			let unchanged = fingerprint == _lastFingerprint
			if current, !unchanged { _lastFingerprint = fingerprint }
			_lock.unlock()
			guard current, !unchanged,
				  let data = try? JSONEncoder().encode(snapshot)
			else { return }
			_lock.lock()
			let prepared = _prepared
			_prepared = true
			_lock.unlock()
			if !prepared {
				let fm = FileManager.default
				try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
				var values = URLResourceValues()
				values.isExcludedFromBackup = true
				var dir = directory
				try? dir.setResourceValues(values)
			}
			try? data.write(to: payloadURL, options: .atomic)
		}
	}

	/// Stable FNV-1a over what the first frame shows: entry
	/// identity + version + downloads, shelf order, counts.
	/// savedAt is deliberately excluded.
	private static func _fingerprint(_ snapshot: HomeSectionsSnapshot) -> UInt64 {
		var hash: UInt64 = 1469598103934665603
		func mix(_ text: String) {
			for byte in text.utf8 {
				hash ^= UInt64(byte)
				hash &*= 1099511628211
			}
			hash ^= 0xff
			hash &*= 1099511628211
		}
		func mixInts(_ values: [Int]) {
			for value in values { mix(String(value)) }
			mix("|")
		}
		mix(String(snapshot.sourceCount))
		mix(String(snapshot.totalCount))
		for entry in snapshot.entries {
			mix(entry.id)
			mix(entry.version ?? "")
			mix(String(entry.downloads ?? -1))
			// Artwork identity: same listing with newly
			// merged Arcade banner/screenshots/icon must
			// rewrite the snapshot — without this the
			// icon-only copy was "unchanged" forever.
			mix(entry.app.iconURL ?? "")
			mix(entry.app.bannerURL ?? "")
			for shot in entry.app.screenshots { mix(shot) }
			for key in entry.originSourceKeys ?? [] { mix(key) }
		}
		mixInts(snapshot.hero)
		mixInts(snapshot.suggested)
		mixInts(snapshot.gitHub)
		mixInts(snapshot.recent)
		// Today news identity/order (was missing: a
		// news-only change never rewrote the snapshot,
		// so restored Today kept yesterday's cards).
		for item in snapshot.news {
			mix(item.id)
			mix(item.title)
			mix(item.imageURL ?? "")
			mix(String(item.date ?? -1))
		}
		mixInts(snapshot.gamesToTry)
		mixInts(snapshot.topAll)
		mixInts(snapshot.top10)
		mixInts(snapshot.top10Games ?? [])
		for row in snapshot.topRows { mixInts(row.apps) }
		for category in snapshot.browseCategories ?? [] {
			mix(category.name)
			mixInts(category.entries)
		}
		return hash
	}

	static func clear() {
		_lock.lock()
		_loaded = .some(nil)
		_generation += 1
		_lastFingerprint = nil
		_lock.unlock()
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: payloadURL)
		}
	}
}
