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

	private static var _screenshotCache: [String: [URL]] = [:]

	/// App Store screenshots for a bundle ID, used when a source provides
	/// none of its own. Cached for the session; empty when not listed.
	static func screenshots(for bundleId: String) async -> [URL] {
		if let cached = _screenshotCache[bundleId] { return cached }
		guard
			let encoded = bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)&country=\(Self._country)")
		else { return [] }
		guard
			let (data, _) = try? await URLSession.shared.data(from: url),
			let response = try? JSONDecoder().decode(AppStoreResponse.self, from: data),
			let app = response.results.first
		else { return [] }
		// iPhone shots for the portrait carousel; iPad shots only
		// when the listing has no iPhone ones (they crop badly).
		let shots = (app.screenshotUrls?.isEmpty == false)
			? app.screenshotUrls ?? [] : app.ipadScreenshotUrls ?? []
		let urls = shots.compactMap { URL(string: $0) }
		_screenshotCache[bundleId] = urls
		return urls
	}

	private static var _bannerCache: [String: URL] = [:]

	/// Original App Store artwork for the app-page banner: the listing's
	/// own screenshot (iPad first — closest to a landscape banner), then
	/// its 512pt artwork. Cached in memory and UserDefaults so the
	/// banner is instant on later visits; nil when not listed.
	static func bannerURL(for bundleId: String) async -> URL? {
		if let cached = _bannerCache[bundleId] { return cached }
		let defaultsKey = "appStoreBannerURL.\(bundleId)"
		if let stored = UserDefaults.standard.string(forKey: defaultsKey),
		   let url = URL(string: stored) {
			_bannerCache[bundleId] = url
			return url
		}
		guard
			let encoded = bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)&country=\(Self._country)"),
			let (data, _) = try? await URLSession.shared.data(from: url),
			let response = try? JSONDecoder().decode(AppStoreResponse.self, from: data),
			let app = response.results.first
		else { return nil }
		let candidate = app.ipadScreenshotUrls?.first
			?? app.screenshotUrls?.first
			?? app.artworkUrl512
			?? app.artworkUrl100
		guard let candidate, let banner = URL(string: candidate) else { return nil }
		_bannerCache[bundleId] = banner
		UserDefaults.standard.set(candidate, forKey: defaultsKey)
		return banner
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
