//
//  AppMetadataLookup.swift
//  RyukSign
//
//  Extra app-page facts AltStore source JSON doesn't carry (supported
//  languages, minimum iOS as a fallback) from the public iTunes lookup
//  API — the same endpoint AppStoreHelper uses for screenshots.
//  Session-cached per bundle ID; empty when the app isn't listed.
//

import Foundation

@MainActor
enum AppMetadataLookup {
	struct Metadata: Sendable {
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

	private static var _cache: [String: Metadata] = [:]

	static func metadata(for bundleID: String) async -> Metadata {
		if let cached = _cache[bundleID] { return cached }
		guard
			let encoded = bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)"),
			let (data, _) = try? await URLSession.shared.data(from: url),
			let response = try? JSONDecoder().decode(_Response.self, from: data),
			let first = response.results.first
		else {
			// Cache the miss too, so scrolling back to this app doesn't
			// refetch a bundle ID the App Store doesn't know.
			_cache[bundleID] = Metadata()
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
		_cache[bundleID] = metadata
		return metadata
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
