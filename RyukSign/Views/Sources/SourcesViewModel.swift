//
//  SourcesViewModel.swift
//  RyukSign
//
//  Created by samara on 30.04.2025.
//

import Foundation
import AltSourceKit
import SwiftUI
import NimbleJSON
import OSLog

// MARK: - Class
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()

	typealias RepositoryDataHandler = Result<ASRepository, Error>

	private let _dataService = NBFetchService()

	/// `true` when no load is in progress (idle).
	@Published var isFinished = true
	@Published var sources: [AltSource: ASRepository] = [:]

	/// The single in-flight load. All loads are serialized through this.
	private var currentFetchTask: Task<Void, Never>?
	/// Source URLs of the last completed load; skips re-fetching an identical set.
	private var lastLoadedKey: Set<String>?
	private var backgroundTaskManager: BackgroundTaskManager?

	private func key(for sources: [AltSource]) -> Set<String> {
		Set(sources.compactMap { $0.sourceURL?.absoluteString })
	}

	@MainActor
	func sourceID(for repository: ASRepository) -> String? {
		// Lists with hidden or favorite apps pass on filtered copies
		sources.first { $0.value.id == repository.id && $0.value.name == repository.name }?.key.identifier
	}

	/// Instant Home: publish the on-disk cached catalogs right
	/// away (parallel decode, no network) so Home paints on the
	/// first frame; the normal stale-refresh then updates behind
	/// it. No-op when something is already loaded.
	@MainActor
	func preloadCachedSources(_ sourcesArray: [AltSource]) async {
		guard sources.isEmpty, SourceCache.isEnabled else { return }
		let items: [(AltSource, URL)] = sourcesArray.compactMap { source in
			source.sourceURL.map { (source, RyukSignAPI.catalogURL(for: $0)) }
		}
		guard !items.isEmpty else { return }
		// Decode a few catalogs at a time and publish each batch:
		// decoding every (multi-megabyte) catalog at once spikes
		// memory on iPhone 12, and waiting for the largest one
		// before painting anything defeats Instant Home. Only
		// missing keys are merged, so a network refresh that
		// lands meanwhile is never overwritten by the cache.
		for start in stride(from: 0, to: items.count, by: 3) {
			let chunk = Array(items[start..<min(start + 3, items.count)])
			// Indices cross task boundaries, never the
			// NSManagedObject itself (not thread-safe).
			let decoded: [(Int, ASRepository)] = await withTaskGroup(
				of: (Int, ASRepository)?.self
			) { group in
				for (offset, item) in chunk.enumerated() {
					let url = item.1
					group.addTask(priority: .userInitiated) {
						guard let hit = SourceCache.data(for: url),
							  let repo = try? JSONDecoder().decode(ASRepository.self, from: hit.data)
						else { return nil }
						return (offset, repo)
					}
				}
				var out: [(Int, ASRepository)] = []
				for await hit in group { if let hit { out.append(hit) } }
				return out
			}
			guard !decoded.isEmpty else { continue }
			var working = sources
			for (offset, repo) in decoded where working[chunk[offset].0] == nil {
				working[chunk[offset].0] = repo
			}
			sources = working
		}
	}

	@MainActor
	func reload(_ changed: [AltSource]) async {
		for url in changed.compactMap(\.sourceURL) {
			SourceCache.remove(for: RyukSignAPI.catalogURL(for: url))
		}
		await refreshStale(Storage.shared.getSources())
	}

	@MainActor
	func refreshStale(_ sources: [AltSource]) async {
		if currentFetchTask == nil {
			lastLoadedKey = nil
		}
		await fetchSources(sources)
	}

	/// Loads every source's repository. Concurrent calls are serialized and coalesced.
	@MainActor
	func fetchSources(_ sources: FetchedResults<AltSource>, refresh: Bool = false, batchSize: Int = 4) async {
		await fetchSources(Array(sources), refresh: refresh, batchSize: batchSize)
	}

	@MainActor
	func fetchSources(_ sourcesArray: [AltSource], refresh: Bool = false, batchSize: Int = 4) async {
		let newKey = key(for: sourcesArray)

		// Coalesce: wait out any in-flight load. The task self-clears in its own
		// defer so awaiters exit instead of busy-spinning the main actor (0x8BADF00D).
		while let running = currentFetchTask {
			await running.value
		}

		// Same source set already loaded — skip (pull-to-refresh bypasses this).
		if !refresh, newKey == lastLoadedKey {
			return
		}

		let task = Task {
			defer { self.currentFetchTask = nil }
			await self._performFetch(sourcesArray, key: newKey, force: refresh, batchSize: batchSize)
		}
		currentFetchTask = task
		await task.value
	}

	@MainActor
	private func _performFetch(_ sourcesArray: [AltSource], key: Set<String>, force: Bool, batchSize: Int) async {
		isFinished = false

		if backgroundTaskManager == nil, UIApplication.shared.applicationState != .background {
			backgroundTaskManager = BackgroundTaskManager(
				taskName: "SourcesViewModel",
				expirationTitle: .localized("Loading repositories"),
				expirationBody: .localized("Repository loading will continue when you reopen the app")
			)
			backgroundTaskManager?.start()
		}

		defer {
			lastLoadedKey = key
			isFinished = true
			backgroundTaskManager?.stop()
			backgroundTaskManager = nil
		}

		// Read CoreData (AltSource) fields on the main actor — it's not thread-safe.
		struct FetchItem {
			let source: AltSource
			let url: URL
			let headers: [String: String]
			let isPremium: Bool
			var cachedAt: Date?
		}

		var items: [FetchItem] = sourcesArray.compactMap { source in
			guard let url = source.sourceURL else {
				Logger.misc.error("Source has no URL: \(source.name ?? "Unknown", privacy: .public)")
				return nil
			}
			return FetchItem(
				source: source,
				url: RyukSignAPI.catalogURL(for: url),
				headers: RyukSignAPI.authHeaders(for: url).merging(UserAgentSettings.headers(forSource: source.identifier)) { $1 },
				isPremium: RyukSignAPI.isPremiumSource(url)
			)
		}

		Logger.misc.info("fetchSources START: \(items.count, privacy: .public) sources")

		let service = _dataService
		// Publish into a working copy cumulatively so `sources` is never blanked mid-load.
		var working: [AltSource: ASRepository] = [:]

		let cacheEnabled = SourceCache.isEnabled

		for item in items {
			working[item.source] = sources[item.source]
		}

		if cacheEnabled {
			// Bounded parallel decode, published per batch (see
			// preloadCachedSources): small sources shouldn't wait
			// on huge catalogs, and all-at-once decoding spikes
			// memory on iPhone 12.
			for start in stride(from: 0, to: items.count, by: 3) {
				let end = min(start + 3, items.count)
				await withTaskGroup(of: (index: Int, date: Date, repo: ASRepository)?.self) { group in
					for index in start..<end {
						let url = items[index].url
						group.addTask(priority: .userInitiated) {
							guard
								let hit = SourceCache.data(for: url),
								let repo = try? JSONDecoder().decode(ASRepository.self, from: hit.data)
							else {
								return nil
							}
							return (index, hit.date, repo)
						}
					}
					for await hit in group {
						guard let hit else { continue }
						let source = items[hit.index].source
						items[hit.index].cachedAt = hit.date
						if working[source] == nil {
							working[source] = hit.repo
							sources = working
						}
					}
				}
			}
		}
		sources = working

		if cacheEnabled {
			items = items.filter { item in
				force || item.cachedAt.map(SourceCache.isStale) ?? true
			}
		}

		for startIndex in stride(from: 0, to: items.count, by: batchSize) {
			let endIndex = min(startIndex + batchSize, items.count)
			let batch = Array(items[startIndex..<endIndex])

			// Child tasks touch only Sendable values, never the NSManagedObject.
			let fetched: [(Int, ASRepository?)] = await withTaskGroup(of: (Int, ASRepository?).self) { group in
				for (offset, item) in batch.enumerated() {
					let globalIndex = startIndex + offset
					let url = item.url
					let headers = item.headers
					let isPremium = item.isPremium
					let cacheURL = cacheEnabled ? url : nil

					group.addTask {
						// GitHub repo sources are built from the Releases API,
						// not fetched as AltStore JSON from the repo web page.
						if let ref = GitHubSource.parse(url) {
							do {
								let fetched = try await GitHubSource.fetchWithData(ref, token: GitHubTokenStore.token)
								// Cache like every other source: without this,
								// each launch/refresh burned GitHub API quota
								// (60/hour unauthenticated) until GitHub
								// sources silently loaded empty. The cache
								// also serves as the fallback when a later
								// fetch fails or is rate-limited.
								if let cacheURL {
									SourceCache.store(fetched.data, for: cacheURL)
								}
								return (globalIndex, fetched.repository)
							} catch {
								Logger.misc.error("GitHub source fetch FAILED \(url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
								return (globalIndex, nil)
							}
						}
						// Conditional revalidation: an unchanged
						// catalog answers 304 and the cached copy
						// (already published above) stays, instead
						// of re-downloading megabytes every refresh.
						let validators = cacheURL.flatMap { SourceCache.validators(for: $0) }
						let repo: ASRepository? = await withCheckedContinuation { continuation in
							service.fetch(
								from: url,
								headers: headers,
								etag: validators?.etag,
								lastModified: validators?.lastModified,
								onResponseData: { data, etag, lastModified in
									if let cacheURL {
										SourceCache.store(data, for: cacheURL, etag: etag, lastModified: lastModified)
									}
								},
								onNotModified: { etag, lastModified in
									if let cacheURL {
										SourceCache.touch(for: cacheURL, etag: etag, lastModified: lastModified)
									}
								}
							) { (result: RepositoryDataHandler) in
								switch result {
								case .success(let repo):
									continuation.resume(returning: repo)
								case .failure(let error):
									if let fetchError = error as? NBFetchService.NBFetchServiceError,
									   case .notModified = fetchError {
										// Cached copy is current; keep it.
									} else {
										Logger.misc.error("Source fetch FAILED\(isPremium ? " [PREMIUM]" : "", privacy: .public) \(url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
									}
									continuation.resume(returning: nil)
								}
							}
						}
						return (globalIndex, repo)
					}
				}

				var collected: [(Int, ASRepository?)] = []
				for await pair in group {
					collected.append(pair)
				}
				return collected
			}

			for (idx, repo) in fetched {
				if let repo {
					working[items[idx].source] = repo
				}
			}

			self.sources = working
		}

		Logger.misc.info("fetchSources DONE: \(working.count, privacy: .public)/\(items.count, privacy: .public) loaded")
	}
}
