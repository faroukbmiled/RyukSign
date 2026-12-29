//
//  AppStoreTopCharts.swift
//  RyukSign
//
//  Real-world popularity for Home when sources carry no
//  download counts: Apple's public top-free charts (apps +
//  games interleaved for Top 10, games alone for Games to
//  Try, user's storefront, Egypt by default), resolved to
//  bundle IDs via the iTunes lookup API so they can be
//  matched against the source catalog. Cached 12h; empty on
//  any failure (sections then keep their source-signal
//  order, nothing invented).
//

import Foundation

enum AppStoreTopCharts {
	struct ChartApp: Codable, Sendable {
		var bundleID: String
		var name: String
	}

	private static let _cacheKey = "wasm.topCharts.v1"
	private static let _cacheDateKey = "wasm.topCharts.v1.date"
	private static let _gamesCacheKey = "wasm.topGames.v1"
	private static let _gamesCacheDateKey = "wasm.topGames.v1.date"

	private struct _Feed: Decodable {
		struct Body: Decodable {
			struct Result: Decodable { let id: String; let name: String }
			let results: [Result]
		}
		let feed: Body
	}
	private struct _Lookup: Decodable {
		struct Result: Decodable {
			let trackId: Int64?
			let bundleId: String?
			let trackName: String?
		}
		let results: [Result]
	}

	/// Ranked chart apps (best first), apps and games interleaved
	/// by rank. Cache-first; network only when stale/absent.
	static func ranked() async -> [ChartApp] {
		if let cached = _freshCache(key: _cacheKey, dateKey: _cacheDateKey) {
			return cached
		}
		let country = (Locale.current.region?.identifier ?? "EG").lowercased()
		async let apps = _chart(country: country, kind: "apps")
		async let games = _chart(country: country, kind: "games")
		let (appChart, gameChart) = await (apps, games)
		// Interleave by rank so neither chart monopolises Top 10.
		var ids: [(id: String, name: String)] = []
		for i in 0..<max(appChart.count, gameChart.count) {
			if i < appChart.count { ids.append(appChart[i]) }
			if i < gameChart.count { ids.append(gameChart[i]) }
		}
		guard !ids.isEmpty else { return _staleCache(key: _cacheKey) }
		let bundles = await _bundleIDs(for: ids.map(\.id))
		var seen = Set<String>()
		let ranked: [ChartApp] = ids.compactMap { item in
			guard let bundle = bundles[item.id]?.lowercased(),
				  seen.insert(bundle).inserted else { return nil }
			return ChartApp(bundleID: bundle, name: item.name)
		}
		guard !ranked.isEmpty else { return _staleCache(key: _cacheKey) }
		_store(ranked, key: _cacheKey, dateKey: _cacheDateKey)
		return ranked
	}

	/// Ranked top-free GAMES only (best first): the most
	/// important games right now, for Games to Try. Same
	/// cache-first behaviour as ranked().
	static func rankedGames() async -> [ChartApp] {
		if let cached = _freshCache(key: _gamesCacheKey,
				dateKey: _gamesCacheDateKey) {
			return cached
		}
		let country = (Locale.current.region?.identifier ?? "EG").lowercased()
		let ids = await _chart(country: country, kind: "games")
		guard !ids.isEmpty else { return _staleCache(key: _gamesCacheKey) }
		let bundles = await _bundleIDs(for: ids.map(\.id))
		var seen = Set<String>()
		let ranked: [ChartApp] = ids.compactMap { item in
			guard let bundle = bundles[item.id]?.lowercased(),
				  seen.insert(bundle).inserted else { return nil }
			return ChartApp(bundleID: bundle, name: item.name)
		}
		guard !ranked.isEmpty else { return _staleCache(key: _gamesCacheKey) }
		_store(ranked, key: _gamesCacheKey, dateKey: _gamesCacheDateKey)
		return ranked
	}

	private static func _freshCache(key: String, dateKey: String) -> [ChartApp]? {
		let defaults = UserDefaults.standard
		guard let data = defaults.data(forKey: key),
			  let cached = try? JSONDecoder().decode([ChartApp].self, from: data),
			  !cached.isEmpty,
			  Date.now.timeIntervalSince(
				Date(timeIntervalSince1970: defaults.double(forKey: dateKey))) < 12 * 3600
		else { return nil }
		return cached
	}

	private static func _store(_ ranked: [ChartApp], key: String, dateKey: String) {
		guard let data = try? JSONEncoder().encode(ranked) else { return }
		let defaults = UserDefaults.standard
		defaults.set(data, forKey: key)
		defaults.set(Date.now.timeIntervalSince1970, forKey: dateKey)
	}

	private static func _staleCache(key: String) -> [ChartApp] {
		guard let data = UserDefaults.standard.data(forKey: key),
			  let cached = try? JSONDecoder().decode([ChartApp].self, from: data)
		else { return [] }
		return cached
	}

	private static func _chart(country: String, kind: String) async -> [(id: String, name: String)] {
		for storefront in [country, "eg", "us"] {
			guard let url = URL(string:
				"https://rss.marketingtools.apple.com/api/v2/\(storefront)/\(kind)/top-free/50/\(kind).json"),
				  let (data, response) = try? await URLSession.shared.data(from: url),
				  (response as? HTTPURLResponse)?.statusCode == 200,
				  let feed = try? JSONDecoder().decode(_Feed.self, from: data),
				  !feed.feed.results.isEmpty
			else { continue }
			return feed.feed.results.map { ($0.id, $0.name) }
		}
		return []
	}

	/// trackId -> bundleId, one batched lookup for the whole chart.
	private static func _bundleIDs(for trackIDs: [String]) async -> [String: String] {
		var out: [String: String] = [:]
		for chunk in stride(from: 0, to: trackIDs.count, by: 100) {
			let slice = Array(trackIDs[chunk..<min(chunk + 100, trackIDs.count)])
			guard let url = URL(string:
				"https://itunes.apple.com/lookup?id=\(slice.joined(separator: ","))"),
				  let (data, _) = try? await URLSession.shared.data(from: url),
				  let lookup = try? JSONDecoder().decode(_Lookup.self, from: data)
			else { continue }
			for result in lookup.results {
				if let track = result.trackId, let bundle = result.bundleId {
					out[String(track)] = bundle
				}
			}
		}
		return out
	}
}
