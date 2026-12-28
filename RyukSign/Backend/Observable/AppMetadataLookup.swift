//
//  AppMetadataLookup.swift
//  RyukSign
//
//  Extra app-page facts AltStore source JSON doesn't carry (supported
//  languages, minimum iOS as a fallback) from the public iTunes lookup
//  API — the same endpoint AppStoreHelper uses for screenshots.
//  Cached per bundle ID in memory and on disk (7 days, misses
//  1 day) so reopening an app page — or relaunching — doesn't
//  refetch facts that barely change; empty when not listed.
//

import Foundation

@MainActor
enum AppMetadataLookup {
	struct Metadata: Codable, Sendable {
		var languages: [String] = []
		var minimumOSVersion: String?
		// App Store listing facts for the App Store-style detail
		// page. All optional: shown only when the listing really
		// carries them, never invented.
		var rating: Double?
		var ratingCount: Int?
		var ageRating: String?
		var genre: String?
		var developer: String?
		var fileSizeBytes: Int64?
		var version: String?
		var releaseNotes: String?
		var appDescription: String?
		var releaseDate: Date?
		var sellerName: String?
		var trackName: String?
		var artworkURL: URL?
	}

	private struct _Response: Decodable {
		struct Result: Decodable {
			let languageCodesISO2A: [String]?
			let minimumOsVersion: String?
			let averageUserRating: Double?
			let userRatingCount: Int?
			let contentAdvisoryRating: String?
			let primaryGenreName: String?
			let artistName: String?
			let fileSizeBytes: String?
			let version: String?
			let releaseNotes: String?
			let description: String?
			let currentVersionReleaseDate: String?
			let sellerName: String?
			let trackName: String?
			let artworkUrl512: String?
		}
		let results: [Result]
	}

	private struct _Entry: Codable, Sendable {
		var date: Date
		var metadata: Metadata
	}

	private static var _cache: [String: _Entry]?
	private static var _inFlight: [String: Task<Metadata, Never>] = [:]

	private static var _fileURL: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("WasmSign", isDirectory: true)
			.appendingPathComponent("AppStoreMetadata.json")
	}

	private static func _loadCache() -> [String: _Entry] {
		if let cache = _cache { return cache }
		let loaded = (try? Data(contentsOf: _fileURL))
			.flatMap { try? JSONDecoder().decode([String: _Entry].self, from: $0) } ?? [:]
		_cache = loaded
		return loaded
	}

	private static func _saveCache() {
		guard var cache = _cache else { return }
		// Cap growth: descriptions/release notes make entries
		// chunky, and 300 recent apps is plenty of warm pages.
		if cache.count > 300 {
			let excess = cache.sorted { $0.value.date < $1.value.date }
				.prefix(cache.count - 300)
			for (key, _) in excess { cache.removeValue(forKey: key) }
			_cache = cache
		}
		let snapshot = cache
		let fileURL = _fileURL
		Task.detached(priority: .utility) {
			try? FileManager.default.createDirectory(
				at: fileURL.deletingLastPathComponent(),
				withIntermediateDirectories: true
			)
			if let data = try? JSONEncoder().encode(snapshot) {
				try? data.write(to: fileURL, options: .atomic)
			}
		}
	}

	private static func _isFresh(_ entry: _Entry) -> Bool {
		// A miss (not on the App Store) expires sooner: the app
		// may get listed, and a day of empty facts is enough.
		let ttl: TimeInterval = entry.metadata.trackName == nil ? 86_400 : 7 * 86_400
		return Date().timeIntervalSince(entry.date) < ttl
	}

	static func metadata(for bundleID: String) async -> Metadata {
		if let entry = _loadCache()[bundleID], _isFresh(entry) {
			return entry.metadata
		}
		// Coalesce concurrent lookups for the same app (detail
		// page + Top 10 artwork ask at the same time).
		if let running = _inFlight[bundleID] {
			return await running.value
		}
		let task = Task { await _fetch(bundleID) }
		_inFlight[bundleID] = task
		let result = await task.value
		_inFlight[bundleID] = nil
		return result
	}

	private static func _fetch(_ bundleID: String) async -> Metadata {
		guard
			let encoded = bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)"),
			let (data, _) = try? await URLSession.shared.data(from: url),
			let response = try? JSONDecoder().decode(_Response.self, from: data)
		else {
			// Network/parse failure is not a miss — don't cache
			// it, or one offline moment empties the page for a day.
			return _loadCache()[bundleID]?.metadata ?? Metadata()
		}
		guard let first = response.results.first else {
			// Cache the miss too, so scrolling back to this app
			// doesn't refetch a bundle ID the App Store doesn't know.
			_store(Metadata(), for: bundleID)
			return Metadata()
		}
		let iso = ISO8601DateFormatter()
		let metadata = Metadata(
			languages: first.languageCodesISO2A ?? [],
			minimumOSVersion: first.minimumOsVersion,
			rating: first.averageUserRating,
			ratingCount: first.userRatingCount,
			ageRating: first.contentAdvisoryRating,
			genre: first.primaryGenreName,
			developer: first.artistName,
			fileSizeBytes: first.fileSizeBytes.flatMap { Int64($0) },
			version: first.version,
			releaseNotes: first.releaseNotes,
			appDescription: first.description,
			releaseDate: first.currentVersionReleaseDate.flatMap { iso.date(from: $0) },
			sellerName: first.sellerName,
			trackName: first.trackName,
			artworkURL: first.artworkUrl512.flatMap(URL.init(string:))
		)
		_store(metadata, for: bundleID)
		return metadata
	}

	private static func _store(_ metadata: Metadata, for bundleID: String) {
		var cache = _loadCache()
		cache[bundleID] = _Entry(date: Date(), metadata: metadata)
		_cache = cache
		_saveCache()
	}

	/// "EN, AR, FR" -> localized language names in the user's locale,
	/// de-duplicated and sorted, e.g. ["Arabic", "English", "French"].
	static func languageNames(for codes: [String]) -> [String] {
		var seen = Set<String>()
		return codes
			.compactMap { code -> String? in
				let normalized = code.lowercased()
				guard seen.insert(normalized).inserted else { return nil }
				return Locale.current.localizedString(forLanguageCode: normalized)
					?? code.uppercased()
			}
			.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
	}
}
