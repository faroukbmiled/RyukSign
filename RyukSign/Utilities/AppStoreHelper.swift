//
//  AppStoreHelper.swift
//  RyukSign
//
//  Created by Ryuk on 11.10.2025.
//

import Foundation
import UIKit

struct AppStoreHelper {

	// MARK: - Response Models

	struct AppStoreResponse: Codable {
		let resultCount: Int
		let results: [AppStoreApp]
	}

	struct AppStoreApp: Codable {
		let trackName: String
		let trackViewUrl: String
		let bundleId: String
		let screenshotUrls: [String]?
		let ipadScreenshotUrls: [String]?
		let artworkUrl512: String?
		let artworkUrl100: String?
	}

	/// Original-resolution variants of an App Store
	/// (mzstatic) thumbnail URL, best first, original
	/// last as fallback. iTunes lookups hand back small
	/// thumbnails — 392x696 screenshots, 512x512 icons —
	/// which pixelate the moment a hero shows them at
	/// @3x; the same CDN path serves the original
	/// picture when the size token asks for it. The
	/// token is scaled up (x3, capped at the largest
	/// real App Store dimension) keeping its aspect;
	/// non-mzstatic URLs and already-large tokens pass
	/// through untouched as a single-element list.
	static func highResolutionVariants(_ url: URL) -> [URL] {
		guard let host = url.host, host.contains("mzstatic.com")
		else { return [url] }
		let name = url.lastPathComponent
		// "<w>x<h>bb.jpg" / "<w>x<h>.png" size token.
		let stem = (name as NSString).deletingPathExtension
		let ext = (name as NSString).pathExtension
		let core = stem.hasSuffix("bb") ? String(stem.dropLast(2)) : stem
		let parts = core.split(separator: "x")
		guard parts.count == 2,
			  let width = Int(parts[0]), let height = Int(parts[1]),
			  width > 0, height > 0, !ext.isEmpty
		else { return [url] }
		let longest = max(width, height)
		// 2796 = tallest iPhone screenshot; asking past
		// the original only makes the CDN upscale.
		let factor = min(3.0, 2796.0 / Double(longest))
		guard factor > 1.05 else { return [url] }
		let newWidth = Int((Double(width) * factor).rounded())
		let newHeight = Int((Double(height) * factor).rounded())
		let suffix = stem.hasSuffix("bb") ? "bb" : ""
		let upgraded = url.deletingLastPathComponent()
			.appendingPathComponent("\(newWidth)x\(newHeight)\(suffix).\(ext)")
		guard upgraded != url else { return [url] }
		return [upgraded, url]
	}

	/// Storefront for lookups, so non-US-only apps still resolve.
	private static var _country: String {
		Locale.current.region?.identifier ?? "US"
	}

	// MARK: - Public Methods

	static func openAppStore(for bundleId: String, completion: @escaping (Result<Void, AppStoreError>) -> Void) {
		fetchAppStoreURL(for: bundleId) { result in
			DispatchQueue.main.async {
				switch result {
				case .success(let urlString):
					guard let url = URL(string: urlString) else {
						completion(.failure(.invalidURL))
						return
					}

					UIApplication.shared.open(url) { success in
						if success {
							completion(.success(()))
						} else {
							completion(.failure(.failedToOpen))
						}
					}

				case .failure(let error):
					completion(.failure(error))
				}
			}
		}
	}

	// MARK: - Lookup cache (memory + disk, TTL'd)

	private struct _ScreenshotEntry: Codable, Sendable {
		var date: Date
		var urls: [String]
	}

	private static let _lock = NSLock()
	private static var _screenshotCache: [String: _ScreenshotEntry]?
	private static var _bannerCache: [String: URL] = [:]
	private static var _bannerRefreshing: Set<String> = []

	private static var _screenshotFileURL: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("WasmSign", isDirectory: true)
			.appendingPathComponent("AppStoreScreenshots.json")
	}

	/// Call with `_lock` held.
	private static func _loadScreenshotCacheLocked() -> [String: _ScreenshotEntry] {
		if let cache = _screenshotCache { return cache }
		let loaded = (try? Data(contentsOf: _screenshotFileURL))
			.flatMap { try? JSONDecoder().decode([String: _ScreenshotEntry].self, from: $0) } ?? [:]
		_screenshotCache = loaded
		return loaded
	}

	private static func _storeScreenshots(_ urls: [URL], for bundleId: String) {
		_lock.lock()
		var cache = _loadScreenshotCacheLocked()
		cache[bundleId] = _ScreenshotEntry(date: Date(), urls: urls.map(\.absoluteString))
		if cache.count > 300 {
			for (key, _) in cache.sorted(by: { $0.value.date < $1.value.date })
				.prefix(cache.count - 300) {
				cache.removeValue(forKey: key)
			}
		}
		_screenshotCache = cache
		_lock.unlock()

		let snapshot = cache
		let fileURL = _screenshotFileURL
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

	/// One lookup round-trip. `responded` distinguishes a real
	/// "not listed" (cacheable miss) from a network failure
	/// (never cached — one offline moment must not blank the
	/// page for a day).
	private static func _lookup(_ bundleId: String) async -> (app: AppStoreApp?, responded: Bool) {
		guard
			let encoded = bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)&country=\(Self._country)"),
			let (data, _) = try? await URLSession.shared.data(from: url),
			let response = try? JSONDecoder().decode(AppStoreResponse.self, from: data)
		else { return (nil, false) }
		return (response.results.first, true)
	}

	/// App Store screenshots for a bundle ID, used when a source
	/// provides none of its own. Cached on disk for 7 days
	/// (misses 1 day); empty when not listed.
	static func screenshots(for bundleId: String) async -> [URL] {
		_lock.lock()
		let cached = _loadScreenshotCacheLocked()[bundleId]
		_lock.unlock()
		if let cached {
			let ttl: TimeInterval = cached.urls.isEmpty ? 86_400 : 7 * 86_400
			if Date().timeIntervalSince(cached.date) < ttl {
				return cached.urls.compactMap { URL(string: $0) }
			}
		}
		let (app, responded) = await _lookup(bundleId)
		guard responded else {
			// Offline: stale screenshots beat an empty carousel.
			return cached?.urls.compactMap { URL(string: $0) } ?? []
		}
		// iPhone shots for the portrait carousel; iPad shots only
		// when the listing has no iPhone ones (they crop badly).
		let shots = (app?.screenshotUrls?.isEmpty == false)
			? app?.screenshotUrls ?? [] : app?.ipadScreenshotUrls ?? []
		let urls = shots.compactMap { URL(string: $0) }
		_storeScreenshots(urls, for: bundleId)
		return urls
	}

	/// Original App Store artwork for the app-page banner: the
	/// listing's own screenshot (iPad first — closest to a
	/// landscape banner), then its 512pt artwork. Cached in
	/// memory and UserDefaults so the banner is instant on
	/// later visits; refreshed in the background after 30 days
	/// (stale-while-revalidate) instead of being kept forever;
	/// nil when not listed (miss cached for a day).
	/// Synchronous cached banner (memory or defaults),
	/// nil when never resolved — hero uses it to put the
	/// banner first without waiting on a lookup.
	static func cachedBannerURL(for bundleId: String) -> URL? {
		_lock.lock()
		let memory = _bannerCache[bundleId]
		_lock.unlock()
		if let memory { return memory }
		if let stored = UserDefaults.standard
			.string(forKey: "appStoreBannerURL.\(bundleId)"),
		   !stored.isEmpty, let url = URL(string: stored) {
			return url
		}
		return nil
	}

	static func bannerURL(for bundleId: String) async -> URL? {
		_lock.lock()
		let memory = _bannerCache[bundleId]
		_lock.unlock()
		if let memory { return memory }

		let defaults = UserDefaults.standard
		let defaultsKey = "appStoreBannerURL.\(bundleId)"
		let dateKey = "appStoreBannerDate.\(bundleId)"
		if let stored = defaults.string(forKey: defaultsKey) {
			let age = Date().timeIntervalSince1970 - defaults.double(forKey: dateKey)
			if stored.isEmpty {
				// Cached miss.
				if age < 86_400 { return nil }
			} else if let url = URL(string: stored) {
				_lock.lock()
				_bannerCache[bundleId] = url
				_lock.unlock()
				if age >= 30 * 86_400 {
					_refreshBannerInBackground(for: bundleId)
				}
				return url
			}
		}

		let (app, responded) = await _lookup(bundleId)
		guard responded else { return nil }
		let candidate = app?.ipadScreenshotUrls?.first
			?? app?.screenshotUrls?.first
			?? app?.artworkUrl512
			?? app?.artworkUrl100
		defaults.set(candidate ?? "", forKey: defaultsKey)
		defaults.set(Date().timeIntervalSince1970, forKey: dateKey)
		guard let candidate, let banner = URL(string: candidate) else { return nil }
		_lock.lock()
		_bannerCache[bundleId] = banner
		_lock.unlock()
		return banner
	}

	private static func _refreshBannerInBackground(for bundleId: String) {
		_lock.lock()
		guard _bannerRefreshing.insert(bundleId).inserted else {
			_lock.unlock()
			return
		}
		_lock.unlock()
		Task.detached(priority: .utility) {
			let (app, responded) = await _lookup(bundleId)
			if responded {
				let candidate = app?.ipadScreenshotUrls?.first
					?? app?.screenshotUrls?.first
					?? app?.artworkUrl512
					?? app?.artworkUrl100
				let defaults = UserDefaults.standard
				defaults.set(candidate ?? "", forKey: "appStoreBannerURL.\(bundleId)")
				defaults.set(
					Date().timeIntervalSince1970,
					forKey: "appStoreBannerDate.\(bundleId)"
				)
				_lock.lock()
				if let candidate, let url = URL(string: candidate) {
					_bannerCache[bundleId] = url
				} else {
					_bannerCache.removeValue(forKey: bundleId)
				}
				_lock.unlock()
			}
			_lock.lock()
			_bannerRefreshing.remove(bundleId)
			_lock.unlock()
		}
	}

	// MARK: - Private Methods

	private static func fetchAppStoreURL(for bundleId: String, completion: @escaping (Result<String, AppStoreError>) -> Void) {
		let encoded = bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? bundleId
		let urlString = "https://itunes.apple.com/lookup?bundleId=\(encoded)&country=\(Self._country)"

		guard let url = URL(string: urlString) else {
			completion(.failure(.invalidBundleId))
			return
		}

		let task = URLSession.shared.dataTask(with: url) { data, response, error in
			if let error = error {
				completion(.failure(.networkError(error.localizedDescription)))
				return
			}

			guard let data = data else {
				completion(.failure(.noData))
				return
			}

			do {
				let decoder = JSONDecoder()
				let appStoreResponse = try decoder.decode(AppStoreResponse.self, from: data)

				if appStoreResponse.resultCount == 0 {
					completion(.failure(.notFoundOnAppStore))
					return
				}

				guard let firstResult = appStoreResponse.results.first else {
					completion(.failure(.unexpectedResponse))
					return
				}

				completion(.success(firstResult.trackViewUrl))

			} catch {
				completion(.failure(.decodingError(error.localizedDescription)))
			}
		}

		task.resume()
	}

	// MARK: - Error Types

	enum AppStoreError: LocalizedError {
		case invalidBundleId
		case networkError(String)
		case noData
		case notFoundOnAppStore
		case unexpectedResponse
		case decodingError(String)
		case invalidURL
		case failedToOpen

		var errorDescription: String? {
			switch self {
			case .invalidBundleId:
				return .localized("Invalid bundle identifier")
			case .networkError(let message):
				return .localized("Network error: %@", arguments: message)
			case .noData:
				return .localized("No data received from App Store")
			case .notFoundOnAppStore:
				return .localized("App not found on App Store")
			case .unexpectedResponse:
				return .localized("Unexpected response from App Store")
			case .decodingError(let message):
				return .localized("Failed to decode response: %@", arguments: message)
			case .invalidURL:
				return .localized("Invalid App Store URL")
			case .failedToOpen:
				return .localized("Failed to open App Store")
			}
		}
	}
}
