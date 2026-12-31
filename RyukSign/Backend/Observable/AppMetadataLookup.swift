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
		/// App Store track ID, needed for the customer
		/// reviews feed. Optional so entries cached before
		/// this field existed still decode.
		var trackId: Int?
	}

	/// One real App Store customer review, verbatim from
	/// Apple's customer-reviews feed — never invented,
	/// summarised, or reworded.
	struct Review: Codable, Identifiable, Sendable {
		var id: String
		var author: String
		var title: String
		var body: String
		var rating: Int
		var version: String?
		var date: Date?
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
			let trackId: Int?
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
			// Entries cached before trackId existed would
			// block the reviews feed for a week; refetch
			// those once so the field lands.
			if entry.metadata.trackName == nil || entry.metadata.trackId != nil {
				return entry.metadata
			}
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
			artworkURL: first.artworkUrl512.flatMap(URL.init(string:)),
			trackId: first.trackId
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

	// MARK: - Real App Store reviews

	private struct _ReviewEntry: Codable, Sendable {
		var date: Date
		var reviews: [Review]
	}

	private static var _reviewCache: [String: _ReviewEntry]?
	private static var _reviewsInFlight: [String: Task<[Review], Never>] = [:]

	private static var _reviewFileURL: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("WasmSign", isDirectory: true)
			.appendingPathComponent("AppStoreReviews.json")
	}

	private static func _loadReviewCache() -> [String: _ReviewEntry] {
		if let cache = _reviewCache { return cache }
		let loaded = (try? Data(contentsOf: _reviewFileURL))
			.flatMap { try? JSONDecoder().decode([String: _ReviewEntry].self, from: $0) } ?? [:]
		_reviewCache = loaded
		return loaded
	}

	private static func _saveReviewCache() {
		guard var cache = _reviewCache else { return }
		if cache.count > 300 {
			let excess = cache.sorted { $0.value.date < $1.value.date }
				.prefix(cache.count - 300)
			for (key, _) in excess { cache.removeValue(forKey: key) }
			_reviewCache = cache
		}
		let snapshot = cache
		let fileURL = _reviewFileURL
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

	/// Up to 3 most recent real App Store reviews for the
	/// app page's review cards. Cached on disk for a day
	/// (reviews move faster than listing facts); empty when
	/// the app isn't listed or has no written reviews.
	/// The user's storefront first, US as fallback when it
	/// has none — either way the text is Apple's, verbatim.
	static func reviews(for bundleID: String) async -> [Review] {
		if let entry = _loadReviewCache()[bundleID],
		   Date().timeIntervalSince(entry.date) < 86_400 {
			return entry.reviews
		}
		if let running = _reviewsInFlight[bundleID] {
			return await running.value
		}
		let task = Task { await _fetchReviews(bundleID) }
		_reviewsInFlight[bundleID] = task
		let result = await task.value
		_reviewsInFlight[bundleID] = nil
		return result
	}

	private static func _fetchReviews(_ bundleID: String) async -> [Review] {
		// No track ID = not listed (or lookup failed):
		// no reviews exist to show, and nothing is cached
		// here — the metadata cache already governs retry.
		guard let trackId = await metadata(for: bundleID).trackId else {
			return []
		}
		let storefront = (Locale.current.region?.identifier ?? "US").lowercased()
		var fetched = await _reviewsFeed(trackId: trackId, storefront: storefront)
		if fetched?.isEmpty == true, storefront != "us" {
			fetched = await _reviewsFeed(trackId: trackId, storefront: "us")
		}
		guard let reviews = fetched else {
			// Network/parse failure is not "no reviews":
			// stale cards beat blanking the section.
			return _loadReviewCache()[bundleID]?.reviews ?? []
		}
		var cache = _loadReviewCache()
		cache[bundleID] = _ReviewEntry(date: Date(), reviews: reviews)
		_reviewCache = cache
		_saveReviewCache()
		return reviews
	}

	/// One customer-reviews feed round-trip. `nil` means
	/// the request failed; `[]` means Apple answered and
	/// there are no written reviews in this storefront.
	private static func _reviewsFeed(trackId: Int, storefront: String) async -> [Review]? {
		guard
			let url = URL(string: "https://itunes.apple.com/\(storefront)/rss/customerreviews/page=1/id=\(trackId)/sortby=mostrecent/json"),
			let (data, _) = try? await URLSession.shared.data(from: url),
			let feed = try? JSONDecoder().decode(_ReviewsFeed.self, from: data)
		else { return nil }
		let iso = ISO8601DateFormatter()
		var seen = Set<String>()
		return feed.entries.compactMap { entry -> Review? in
			let body = entry.content.label.trimmingCharacters(in: .whitespacesAndNewlines)
			guard let rating = Int(entry.rating.label),
				  (1...5).contains(rating),
				  !body.isEmpty,
				  seen.insert(entry.id.label).inserted
			else { return nil }
			return Review(
				id: entry.id.label,
				author: entry.author.name.label,
				title: entry.title.label.trimmingCharacters(in: .whitespacesAndNewlines),
				body: body,
				rating: rating,
				version: entry.version?.label,
				date: entry.updated.flatMap { iso.date(from: $0.label) }
			)
		}
		.prefix(3)
		.map { $0 }
	}

	/// Apple's RSS-as-JSON shape: every value is wrapped
	/// in a `label`, and a single review arrives as one
	/// object instead of a one-element array.
	private struct _ReviewsFeed: Decodable {
		struct Label: Decodable { let label: String }
		struct Author: Decodable { let name: Label }
		struct Entry: Decodable {
			let id: Label
			let title: Label
			let content: Label
			let author: Author
			let rating: Label
			let version: Label?
			let updated: Label?

			enum CodingKeys: String, CodingKey {
				case id, title, content, author, updated
				case rating = "im:rating"
				case version = "im:version"
			}
		}
		let entries: [Entry]

		private enum _Keys: String, CodingKey { case feed }
		private enum _FeedKeys: String, CodingKey { case entry }

		init(from decoder: Decoder) throws {
			let root = try decoder.container(keyedBy: _Keys.self)
			let feed = try root.nestedContainer(keyedBy: _FeedKeys.self, forKey: .feed)
			if let many = try? feed.decode([Entry].self, forKey: .entry) {
				entries = many
			} else if let one = try? feed.decode(Entry.self, forKey: .entry) {
				entries = [one]
			} else {
				entries = []
			}
		}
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
