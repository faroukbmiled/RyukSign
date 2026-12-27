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
	}

	private struct _Response: Decodable {
		struct Result: Decodable {
			let languageCodesISO2A: [String]?
			let minimumOsVersion: String?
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
		let metadata = Metadata(
			languages: first.languageCodesISO2A ?? [],
			minimumOSVersion: first.minimumOsVersion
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
