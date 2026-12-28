//
//  SourceCache.swift
//  RyukSign
//
//  Offline source catalogs. They live in Application Support (not
//  Caches, which iOS may purge under storage pressure exactly when
//  the user is offline) and are excluded from backup because every
//  byte can be re-downloaded. HTTP validators are kept beside each
//  catalog so a stale refresh can ask "changed?" with
//  If-None-Match / If-Modified-Since and skip re-downloading a
//  multi-megabyte catalog that hasn't moved (304).
//

import Foundation
import CryptoKit
import NimbleExtensions

enum SourceCache {
	enum Refresh: Double, CaseIterable {
		case always = 0
		case halfHour = 1800
		case hourly = 3600
		case sixHours = 21600
		case daily = 86400
		case manual = -1

		var title: String {
			switch self {
			case .always: .localized("Every Launch")
			case .halfHour: .localized("Every 30 Minutes")
			case .hourly: .localized("Every Hour")
			case .sixHours: .localized("Every 6 Hours")
			case .daily: .localized("Every Day")
			case .manual: .localized("Only When Pulled")
			}
		}
	}

	/// HTTP validators for one cached catalog, used for conditional
	/// revalidation instead of a full re-download.
	struct Validators: Sendable {
		var etag: String?
		var lastModified: String?
	}

	private struct _Metadata: Codable {
		var etag: String?
		var lastModified: String?
		/// SHA-256 of the catalog body: lets store() tell
		/// "unchanged" without re-reading megabytes off disk.
		var contentHash: String?
	}

	static let enabledKey = "RyukSign.cacheSources"
	static let refreshKey = "RyukSign.sourceRefresh"

	/// Hard ceiling for all cached catalogs together; oldest
	/// (least recently refreshed) go first. One catalog larger
	/// than the ceiling is still kept — evicting the source the
	/// user just loaded would defeat the cache.
	private static let _sizeLimit: Int64 = 256 * 1024 * 1024
	private static let _pruneTarget: Int64 = 224 * 1024 * 1024

	private static let _lock = NSLock()
	private static var _prepared = false
	/// Running total of cached bytes (seeded by one scan in
	/// _prepareLocked, then maintained by store/remove) so
	/// store() no longer scans the whole directory — under the
	/// lock — on every single catalog refresh.
	private static var _approxTotal: Int64 = 0

	static var isEnabled: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}

	static var refresh: Refresh {
		(UserDefaults.standard.object(forKey: refreshKey) as? Double).flatMap(Refresh.init) ?? .halfHour
	}

	static let directory = URL.applicationSupportDirectory
		.appendingPathComponent("WasmSign", isDirectory: true)
		.appendingPathComponent("SourceCatalogs", isDirectory: true)

	private static let _legacyDirectory = URL.cachesDirectory
		.appendingPathComponent("Sources", isDirectory: true)

	static func data(for url: URL) -> (data: Data, date: Date)? {
		_lock.lock()
		_prepareLocked()
		_lock.unlock()
		// Read outside the lock: holding it across a multi-MB
		// disk read serialized every parallel catalog decode
		// behind whichever source happened to read first.
		// Mapped-if-safe lets the decoder page the file in
		// instead of copying it whole into memory first.
		let file = _file(for: url)
		guard
			let data = try? Data(contentsOf: file, options: .mappedIfSafe),
			!data.isEmpty,
			let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
		else {
			return nil
		}
		return (data, date)
	}

	/// Freshness only, no body read: for sources whose catalog
	/// is already decoded in memory, staleness is all the
	/// refresh decision needs.
	static func date(for url: URL) -> Date? {
		_lock.lock()
		_prepareLocked()
		_lock.unlock()
		return try? _file(for: url)
			.resourceValues(forKeys: [.contentModificationDateKey])
			.contentModificationDate
	}

	/// Validators for conditional revalidation; nil when there is
	/// no cached catalog to revalidate (a 304 with nothing on disk
	/// would leave the source empty).
	static func validators(for url: URL) -> Validators? {
		_lock.lock()
		defer { _lock.unlock() }
		_prepareLocked()
		guard FileManager.default.fileExists(atPath: _file(for: url).path),
			  let metadata = _metadataLocked(for: url),
			  metadata.etag != nil || metadata.lastModified != nil
		else { return nil }
		return Validators(etag: metadata.etag, lastModified: metadata.lastModified)
	}

	static func isStale(_ date: Date) -> Bool {
		switch refresh {
		case .always: true
		case .manual: false
		default: Date().timeIntervalSince(date) > refresh.rawValue
		}
	}

	static func store(_ data: Data, for url: URL, etag: String? = nil, lastModified: String? = nil) {
		guard !data.isEmpty else { return }
		// Hash before taking the lock (hardware SHA-256, off the
		// critical section): comparing against the stored hash
		// replaces re-reading the whole cached catalog from disk
		// on every refresh just to learn it didn't change.
		let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
		_lock.lock()
		defer { _lock.unlock() }
		_prepareLocked()
		let file = _file(for: url)
		let oldSize = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
		// Unchanged catalog: refresh the timestamp/validators only.
		// Rewriting identical megabytes on every refresh is disk
		// churn (and a new mtime the health screen would read as a
		// fresh download that never happened).
		if oldSize == Int64(data.count), _metadataLocked(for: url)?.contentHash == hash {
			_touchLocked(file)
		} else {
			try? data.write(to: file, options: .atomic)
			_approxTotal += Int64(data.count) - oldSize
		}
		_storeMetadataLocked(etag: etag, lastModified: lastModified, contentHash: hash, for: url)
		if _approxTotal > _sizeLimit {
			_pruneLocked(keeping: file)
		}
	}

	/// The server answered 304: the cached copy is current, so
	/// only its freshness (and any new validators) move.
	static func touch(for url: URL, etag: String? = nil, lastModified: String? = nil) {
		_lock.lock()
		defer { _lock.unlock() }
		_prepareLocked()
		let file = _file(for: url)
		guard FileManager.default.fileExists(atPath: file.path) else { return }
		_touchLocked(file)
		_storeMetadataLocked(etag: etag, lastModified: lastModified, for: url)
	}

	static func size() -> Int64 {
		_lock.lock()
		defer { _lock.unlock() }
		_prepareLocked()
		return FileManager.default.allocatedSize(at: directory)
	}

	static func remove(for url: URL) {
		_lock.lock()
		defer { _lock.unlock() }
		_prepareLocked()
		let file = _file(for: url)
		_approxTotal -= Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
		try? FileManager.default.removeItem(at: file)
		try? FileManager.default.removeItem(at: _metadataFile(for: url))
	}

	static func clear() {
		_lock.lock()
		defer { _lock.unlock() }
		try? FileManager.default.removeItem(at: directory)
		try? FileManager.default.removeItem(at: _legacyDirectory)
		_prepared = false
		_approxTotal = 0
	}

	// MARK: - Internals (call with _lock held)

	private static func _prepareLocked() {
		guard !_prepared else { return }
		_prepared = true
		let fm = FileManager.default
		try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		var dir = directory
		try? dir.setResourceValues(values)

		// One-time migration from the old Caches location: keep
		// every catalog the user already has instead of making
		// the first launch on this version re-download them all.
		guard let legacy = try? fm.contentsOfDirectory(
			at: _legacyDirectory, includingPropertiesForKeys: nil
		) else { _seedApproxTotalLocked(); return }
		for file in legacy where file.pathExtension == "json" {
			let destination = directory.appendingPathComponent(file.lastPathComponent)
			if fm.fileExists(atPath: destination.path) {
				try? fm.removeItem(at: file)
			} else {
				try? fm.moveItem(at: file, to: destination)
			}
		}
		try? fm.removeItem(at: _legacyDirectory)
		_seedApproxTotalLocked()
	}

	/// One directory scan per launch to seed _approxTotal;
	/// after that store/remove maintain it incrementally.
	private static func _seedApproxTotalLocked() {
		let fm = FileManager.default
		guard let files = try? fm.contentsOfDirectory(
			at: directory, includingPropertiesForKeys: [.fileSizeKey]
		) else { _approxTotal = 0; return }
		_approxTotal = files.reduce(Int64(0)) { total, file in
			guard file.pathExtension == "json",
				  !file.lastPathComponent.hasSuffix(".meta.json")
			else { return total }
			return total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
		}
	}

	private static func _touchLocked(_ file: URL) {
		try? FileManager.default.setAttributes(
			[.modificationDate: Date()], ofItemAtPath: file.path
		)
	}

	private static func _metadataLocked(for url: URL) -> _Metadata? {
		guard let data = try? Data(contentsOf: _metadataFile(for: url)) else { return nil }
		return try? JSONDecoder().decode(_Metadata.self, from: data)
	}

	private static func _storeMetadataLocked(etag: String?, lastModified: String?, contentHash: String? = nil, for url: URL) {
		// A response without validators must not erase the ones
		// already known — they are what makes the next refresh cheap.
		let old = _metadataLocked(for: url)
		let metadata = _Metadata(
			etag: etag ?? old?.etag,
			lastModified: lastModified ?? old?.lastModified,
			contentHash: contentHash ?? old?.contentHash
		)
		guard metadata.etag != nil || metadata.lastModified != nil || metadata.contentHash != nil else { return }
		if let data = try? JSONEncoder().encode(metadata) {
			try? data.write(to: _metadataFile(for: url), options: .atomic)
		}
	}

	private static func _pruneLocked(keeping kept: URL) {
		let fm = FileManager.default
		guard let files = try? fm.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
		) else { return }

		var catalogs: [(url: URL, size: Int64, date: Date)] = []
		var total: Int64 = 0
		for file in files where file.pathExtension == "json"
			&& !file.lastPathComponent.hasSuffix(".meta.json") {
			let values = try? file.resourceValues(
				forKeys: [.fileSizeKey, .contentModificationDateKey]
			)
			let size = Int64(values?.fileSize ?? 0)
			catalogs.append((file, size, values?.contentModificationDate ?? .distantPast))
			total += size
		}
		guard total > _sizeLimit else { return }

		for catalog in catalogs.sorted(by: { $0.date < $1.date }) {
			guard total > _pruneTarget else { break }
			guard catalog.url != kept else { continue }
			try? fm.removeItem(at: catalog.url)
			try? fm.removeItem(at: _metadataFile(forCatalog: catalog.url))
			total -= catalog.size
		}
		_approxTotal = total
	}

	private static func _hash(for url: URL) -> String {
		SHA256.hash(data: Data(url.absoluteString.utf8))
			.map { String(format: "%02x", $0) }.joined()
	}

	private static func _file(for url: URL) -> URL {
		directory.appendingPathComponent(_hash(for: url) + ".json")
	}

	private static func _metadataFile(for url: URL) -> URL {
		directory.appendingPathComponent(_hash(for: url) + ".meta.json")
	}

	private static func _metadataFile(forCatalog file: URL) -> URL {
		directory.appendingPathComponent(
			file.deletingPathExtension().lastPathComponent + ".meta.json"
		)
	}
}
