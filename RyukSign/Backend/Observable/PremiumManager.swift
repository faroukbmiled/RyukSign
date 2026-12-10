//
//  PremiumManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit
import OSLog

@MainActor
final class PremiumManager: ObservableObject {
	static let shared = PremiumManager()

	enum PremiumError: LocalizedError {
		case noDeviceID
		case notActivated
		case unavailable
		case empty
		case invalidKey
		case access(String)
		case message(String)

		/// The key itself is the problem, so the dashboard or shop can fix it.
		var isKeyIssue: Bool {
			switch self {
			case .notActivated, .invalidKey, .access: return true
			default: return false
			}
		}

		var errorDescription: String? {
			switch self {
			case .noDeviceID: return .localized("Unable to retrieve device identifier. Please try again.")
			case .notActivated: return .localized("No premium access is registered for this device ID.")
			case .unavailable: return .localized("Device recovery isn't available on the server yet.")
			case .empty: return .localized("Failed to fetch repository data from the provided URLs.")
			case .invalidKey: return .localized("Invalid key format. Keys should be in format: RYK-XXXX-XXXX-XXXX")
			case .access(let message), .message(let message): return message
			}
		}
	}

	@Published private(set) var isWorking = false
	@Published private(set) var isActive = false
	@Published private(set) var sourceCount = 0
	@Published private(set) var expiresAt: Int?

	var endDate: Date? {
		guard let expiresAt, expiresAt > 0 else { return nil }
		return Date(timeIntervalSince1970: TimeInterval(expiresAt))
	}

	var daysLeft: Int? {
		endDate.map { max(0, Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0) }
	}

	var isEndingSoon: Bool {
		isActive && (daysLeft ?? .max) <= 14
	}

	var termText: String? {
		guard isActive else { return nil }
		if expiresAt == 0 { return .localized("Premium · never ends") }
		return endDate.map { .localized("Premium until %@", arguments: $0.formatted(date: .abbreviated, time: .omitted)) }
	}

	private init() {
		refresh()
	}

	func refresh() {
		isActive = RyukSignAPI.isPremium && !RyukSignAPI.premiumSourceHosts.isEmpty
		expiresAt = RyukSignAPI.premiumExpiresAt
		sourceCount = Storage.shared.getSources().filter { source in
			source.sourceURL.map { RyukSignAPI.isPremiumSource($0) } ?? false
		}.count
	}

	func redeem(key: String) async throws -> Int {
		guard let endpoint = URL(string: RyukSignAPI.apiValidateEndpoint) else {
			throw PremiumError.message(.localized("Internal error: Invalid API URL configuration."))
		}

		guard let deviceUUID = RyukSignAPI.deviceUUID else { throw PremiumError.noDeviceID }

		guard let body = try? JSONSerialization.data(withJSONObject: ["device_uuid": deviceUUID]) else {
			throw PremiumError.message(.localized("Internal error: Failed to prepare request."))
		}

		var request = URLRequest(url: endpoint)
		request.httpMethod = "POST"
		request.setValue(key, forHTTPHeaderField: "X-API-Key")
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = body

		isWorking = true
		defer { isWorking = false }

		let response = try await _requestURLs(request, missingAccess: .localized("Invalid API key. The key does not exist or has already been used."))
		return try await _activate(with: response.urls, expiresAt: response.expiresAt)
	}

	func restore() async throws -> Int {
		isWorking = true
		defer { isWorking = false }

		guard let urls = RyukSignAPI.getSavedPremiumURLs() else {
			return try await _recover()
		}

		return try await _activate(with: urls)
	}

	func recoverFromServer() async throws -> Int {
		isWorking = true
		defer { isWorking = false }

		return try await _recover()
	}

	func reset() {
		let hosts = RyukSignAPI.premiumSourceHosts

		for source in Storage.shared.getSources() {
			guard
				let url = source.sourceURL,
				let host = url.host?.lowercased(),
				hosts.contains(host)
			else {
				continue
			}

			Storage.shared.deleteSource(for: source)
		}

		RyukSignAPI.premiumSourceHosts = []
		RyukSignAPI.clearPremiumIdentity()
		refresh()
	}

	/// Picks up the end date for activations made before the server sent one, or after a renewal.
	func refreshTerm() async {
		guard isActive, !isWorking, let request = _urlsRequest() else { return }
		guard let expiresAt = try? await _requestURLs(request, missingAccess: "").expiresAt else { return }
		RyukSignAPI.premiumExpiresAt = expiresAt
		refresh()
	}

	private func _urlsRequest() -> URLRequest? {
		guard let uuid = RyukSignAPI.deviceUUID, let endpoint = URL(string: RyukSignAPI.apiURLsEndpoint) else { return nil }
		var request = URLRequest(url: endpoint)
		request.setValue(uuid, forHTTPHeaderField: "ryukSignUUID")
		return request
	}

	private func _recover() async throws -> Int {
		guard RyukSignAPI.deviceUUID != nil else { throw PremiumError.noDeviceID }
		guard let request = _urlsRequest() else { throw PremiumError.unavailable }

		let response = try await _requestURLs(request, missingAccess: PremiumError.notActivated.localizedDescription)
		return try await _activate(with: response.urls, expiresAt: response.expiresAt)
	}

	private func _requestURLs(_ request: URLRequest, missingAccess: String) async throws -> (urls: [URL], expiresAt: Int?) {
		var request = request
		request.timeoutInterval = 30

		let data: Data
		let response: URLResponse

		do {
			(data, response) = try await URLSession.shared.data(for: request)
		} catch let error as URLError {
			Logger.misc.error("Premium API network error: \(error.localizedDescription, privacy: .public)")

			switch error.code {
			case .notConnectedToInternet:
				throw PremiumError.message(.localized("No internet connection. Please check your network and try again."))
			case .timedOut:
				throw PremiumError.message(.localized("Request timed out. Please check your connection and try again."))
			case .cannotFindHost, .cannotConnectToHost:
				throw PremiumError.message(.localized("Cannot connect to RyukSign server. Please try again later."))
			default:
				throw PremiumError.message(.localized("Network error: %@", arguments: error.localizedDescription))
			}
		}

		guard let http = response as? HTTPURLResponse else {
			throw PremiumError.message(.localized("Unexpected response from server. Please try again."))
		}

		let detail = try? JSONDecoder().decode(RyukSignAPI.ErrorResponse.self, from: data).detail

		switch http.statusCode {
		case 200:
			break
		case 401:
			throw PremiumError.access(detail ?? missingAccess)
		case 403:
			throw PremiumError.access(detail ?? .localized("This API key has been disabled."))
		case 404, 405, 501:
			throw PremiumError.unavailable
		case 422:
			throw PremiumError.message(detail ?? .localized("Request validation failed."))
		case 500...599:
			throw PremiumError.message(.localized("RyukSign server is currently unavailable (Error %lld). Please try again later.", arguments: http.statusCode))
		default:
			throw PremiumError.message(.localized("Unexpected error (HTTP %lld).", arguments: http.statusCode))
		}

		let decoded = try? JSONDecoder().decode(RyukSignAPI.URLsResponse.self, from: data)
		let urls = (decoded?.urls ?? []).compactMap { URL(string: $0.url) }
		guard !urls.isEmpty else { throw PremiumError.message(.localized("Key validated but no repositories were returned.")) }

		return (urls, decoded?.expiresAt)
	}

	private func _activate(with urls: [URL], expiresAt: Int? = nil) async throws -> Int {
		RyukSignAPI.registerPremiumSources(urls)

		let repositories = await FR.fetchRepositories(from: urls)
		guard !repositories.isEmpty else { throw PremiumError.empty }

		RyukSignAPI.isPremium = true
		RyukSignAPI.savePremiumURLs(urls)
		if let expiresAt {
			RyukSignAPI.premiumExpiresAt = expiresAt
		}

		let repos = Dictionary(repositories.map { ($0.url, $0.data) }, uniquingKeysWith: { first, _ in first })

		await withCheckedContinuation { continuation in
			Storage.shared.addSources(repos: repos) { _ in
				continuation.resume()
			}
		}

		refresh()
		return repos.count
	}
}
