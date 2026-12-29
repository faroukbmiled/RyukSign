//
//  SourceHealth.swift
//  RyukSign
//
//  Per-source health for Settings > Sources > Source Health: whether the
//  catalog is loaded (working), loaded but old (stale), or failed to load
//  with no cached copy to fall back on (broken), plus when it was last
//  fetched successfully.
//
//  "Last fetched" is the mtime of the source's SourceCache file — it is
//  only written after a successful fetch, so it doubles as the success
//  signal: after a force refresh (which deletes the cache file first),
//  a missing file means the refresh failed even though the in-memory
//  catalog is still being shown.
//
//  NOTE: SourceCache's file naming is private, so _cachedDate replicates
//  it (SHA-256 of the catalog URL + ".json" under SourceCache.directory)
//  to stat the file without reading a potentially huge catalog into
//  memory via SourceCache.data(for:). If SourceCache ever changes its
//  naming, add a public SourceCache.cachedDate(for:) and delete the
//  replication below.
//

import Foundation
import CryptoKit
import AltSourceKit
import NimbleExtensions

struct SourceHealthItem: Identifiable {
	enum Status {
		case working
		case stale
		case broken
		case checking

		var title: String {
			switch self {
			case .working: .localized("Working")
			case .stale: .localized("Stale")
			case .broken: .localized("Broken")
			case .checking: .localized("Checking…")
			}
		}
	}

	let source: AltSource
	let name: String
	let url: URL?
	let iconURL: URL?
	let status: Status
	let appCount: Int?
	/// Last successful fetch (cache file mtime). nil when caching is off
	/// or the source has never been fetched successfully.
	let lastFetched: Date?
	/// Newest app release date inside the catalog, when loaded.
	let newestAppDate: Date?
	let isGitHub: Bool

	var id: String { source.identifier ?? url?.absoluteString ?? name }
}

@MainActor
enum SourceHealth {
	/// A catalog older than this reads as stale on the health page even
	/// when the user's refresh setting (e.g. "Only When Pulled") would
	/// never refetch it on its own.
	private static let _staleAge: TimeInterval = 7 * 24 * 3600

	static func items(
		sources: [AltSource],
		loaded: [AltSource: ASRepository],
		isLoading: Bool
	) -> [SourceHealthItem] {
		sources.map { alt in
			let repo = loaded[alt]
			let url = alt.sourceURL
			let lastFetched = (SourceCache.isEnabled ? url : nil)
				.flatMap { _cachedDate(for: RyukSignAPI.catalogURL(for: $0)) }

			let status: SourceHealthItem.Status
			if repo == nil {
				// No catalog and (since a cache hit would have populated
				// one) no usable cached copy either.
				status = isLoading ? .checking : .broken
			} else if SourceCache.isEnabled {
				if let lastFetched {
					let old = SourceCache.isStale(lastFetched)
						|| Date().timeIntervalSince(lastFetched) > _staleAge
					status = old ? .stale : .working
				} else {
					// Showing an in-memory catalog with no fresh copy on
					// disk — typically a force refresh that just failed.
					status = isLoading ? .checking : .stale
				}
			} else {
				status = .working
			}

			return SourceHealthItem(
				source: alt,
				name: alt.name ?? repo?.name ?? String.localized("Unknown"),
				url: url,
				iconURL: repo?.currentIconURL ?? alt.iconURL,
				status: status,
				appCount: repo?.apps.count,
				lastFetched: lastFetched,
				newestAppDate: repo?.apps.compactMap { $0.currentDate?.date }.max(),
				isGitHub: url.flatMap { GitHubSource.parse($0) } != nil
			)
		}
		.sorted {
			// Broken first, then stale, checking, working; name inside each.
			let rank: (SourceHealthItem.Status) -> Int = {
				switch $0 {
				case .broken: 0
				case .stale: 1
				case .checking: 2
				case .working: 3
				}
			}
			let (a, b) = (rank($0.status), rank($1.status))
			if a != b { return a < b }
			return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
		}
	}

	/// Stat-only cache lookup; see the file header for why this replicates
	/// SourceCache's private file naming instead of reading the catalog.
	private static func _cachedDate(for url: URL) -> Date? {
		let hash = SHA256.hash(data: Data(url.absoluteString.utf8))
			.map { String(format: "%02x", $0) }.joined()
		let file = SourceCache.directory.appendingPathComponent(hash + ".json")
		return try? file.resourceValues(forKeys: [.contentModificationDateKey])
			.contentModificationDate
	}
}
