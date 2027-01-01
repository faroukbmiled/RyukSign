//
//  RyukSignAPI.swift
//  RyukSign
//

import Foundation
import Security

enum RyukSignAPI {
	// MARK: - Links

	static let shopURL = URL(string: "https://ryuksign.com")!
	static let findKeyURL = URL(string: "https://dashboard.ryuksign.com/key")!
	static let manageURL = URL(string: "https://dashboard.ryuksign.com/premium")!

	static func normalizedKey(_ raw: String) -> String? {
		let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
		return key.range(of: #"^RYK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$"#, options: .regularExpression) != nil ? key : nil
	}

	// MARK: - API

	static let apiBaseURL = "https://ryuksign.com/api"
	static let apiValidateEndpoint = "\(apiBaseURL)/validate"
	static let apiURLsEndpoint = "\(apiBaseURL)/urls"
	static let apiHealthEndpoint = "\(apiBaseURL)/health"

	// MARK: - API Models

	struct URLsResponse: Decodable {
		struct Item: Decodable {
			let url: String
		}

		let urls: [Item]?
		let expiresAt: Int?

		enum CodingKeys: String, CodingKey {
			case urls
			case expiresAt = "expires_at"
		}
	}

	struct ErrorResponse: Decodable {
		private struct Problem: Decodable { let msg: String }

		let detail: String

		enum CodingKeys: CodingKey { case detail }

		init(from decoder: Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			detail = try (try? container.decode(String.self, forKey: .detail))
				?? container.decode([Problem].self, forKey: .detail).map(\.msg).joined(separator: "\n")
		}
	}

	// MARK: - Repos

	static let reposListURL = URL(string: "https://raw.githubusercontent.com/faroukbmiled/RyukSign/refs/heads/main/repos.json")!

	// MARK: - Device Identity

	static var deviceUUID: String? {
		if let existing = IdentityVault.read(.deviceUUID) {
			return existing
		}

		let uuid = UUID().uuidString
		IdentityVault.write(.deviceUUID, uuid)
		return uuid
	}

	// MARK: - Premium State

	static var isPremium: Bool {
		get { IdentityVault.read(.premiumActive) == "true" }
		set {
			if newValue {
				IdentityVault.write(.premiumActive, "true")
			} else {
				IdentityVault.delete(.premiumActive)
			}
		}
	}

	static var premiumExpiresAt: Int? {
		get { IdentityVault.read(.premiumExpiresAt).flatMap(Int.init) }
		set {
			if let newValue {
				IdentityVault.write(.premiumExpiresAt, String(newValue))
			} else {
				IdentityVault.delete(.premiumExpiresAt)
			}
		}
	}

	static func savePremiumURLs(_ urls: [URL]) {
		let strings = urls.map { $0.absoluteString }
		guard
			let data = try? JSONEncoder().encode(strings),
			let encoded = String(data: data, encoding: .utf8)
		else {
			return
		}

		IdentityVault.write(.premiumURLs, encoded)
	}

	static func getSavedPremiumURLs() -> [URL]? {
		guard
			let encoded = IdentityVault.read(.premiumURLs),
			let data = encoded.data(using: .utf8),
			let strings = try? JSONDecoder().decode([String].self, from: data)
		else {
			return nil
		}

		let urls = strings.compactMap { URL(string: $0) }
		return urls.isEmpty ? nil : urls
	}

	static func clearPremiumIdentity() {
		IdentityVault.delete(.premiumActive)
		IdentityVault.delete(.premiumURLs)
		IdentityVault.delete(.premiumExpiresAt)
	}

	static var hasStoredPremiumButNotLocal: Bool {
		isPremium && premiumSourceHosts.isEmpty
	}

	// MARK: - Migration

	static func migrateIfNeeded() {
		let hosts = premiumSourceHosts
		guard !hosts.isEmpty else { return }

		if !isPremium {
			isPremium = true
		}

		guard getSavedPremiumURLs() == nil else { return }

		let premiumURLs = Storage.shared.getSources().compactMap { $0.sourceURL }.filter { url in
			guard let host = url.host?.lowercased() else { return false }
			return hosts.contains(host)
		}

		if !premiumURLs.isEmpty {
			savePremiumURLs(premiumURLs)
		}
	}

	// MARK: - Premium Sources Storage (UserDefaults)

	private static let premiumSourcesKey = "RyukSign.premiumSourceHosts"

	static var premiumSourceHosts: Set<String> {
		get {
			let array = UserDefaults.standard.stringArray(forKey: premiumSourcesKey) ?? []
			return Set(array)
		}
		set {
			UserDefaults.standard.set(Array(newValue), forKey: premiumSourcesKey)
		}
	}

	static func registerPremiumSource(_ url: URL) {
		guard let host = url.host?.lowercased() else { return }
		var hosts = premiumSourceHosts
		hosts.insert(host)
		premiumSourceHosts = hosts
	}

	static func registerPremiumSources(_ urls: [URL]) {
		var hosts = premiumSourceHosts
		for url in urls {
			if let host = url.host?.lowercased() {
				hosts.insert(host)
			}
		}
		premiumSourceHosts = hosts
	}

	static func isPremiumSource(_ url: URL) -> Bool {
		guard let host = url.host?.lowercased() else { return false }
		return premiumSourceHosts.contains(host)
	}

	static func unregisterPremiumSourceIfNeeded(_ url: URL, remainingSourceURLs: [URL]) {
		guard let host = url.host?.lowercased() else { return }
		guard premiumSourceHosts.contains(host) else { return }

		let otherSourcesWithSameHost = remainingSourceURLs.filter { sourceURL in
			guard let sourceHost = sourceURL.host?.lowercased() else { return false }
			return sourceHost == host
		}

		if otherSourcesWithSameHost.isEmpty {
			var hosts = premiumSourceHosts
			hosts.remove(host)
			premiumSourceHosts = hosts
		}
	}

	static let authHeader = "ryukSignUUID"

	static func authHeaders(for url: URL) -> [String: String] {
		guard isPremiumSource(url), let uuid = deviceUUID else {
			return [:]
		}
		return [authHeader: uuid]
	}

	@MainActor
	static func catalogURL(for url: URL) -> URL {
		guard isPremiumSource(url) else { return url }

		let items = PremiumFilterPreferences.shared.queryItems
		guard
			!items.isEmpty,
			var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
		else {
			return url
		}

		components.queryItems = (components.queryItems ?? []) + items
		return components.url ?? url
	}

	static func applyAuthHeaders(to request: inout URLRequest) {
		guard let url = request.url, isPremiumSource(url), let uuid = deviceUUID else {
			return
		}
		request.setValue(uuid, forHTTPHeaderField: authHeader)
	}

	static func removingForeignAuth(from request: URLRequest) -> URLRequest {
		guard let url = request.url, !isPremiumSource(url) else { return request }
		var request = request
		request.setValue(nil, forHTTPHeaderField: authHeader)
		return request
	}

	// MARK: - Excluded Sources

	private static let excludedSourcesKey = "RyukSign.excludedSourceIdentifiers"

	static var excludedSourceIdentifiers: Set<String> {
		get {
			let array = UserDefaults.standard.stringArray(forKey: excludedSourcesKey) ?? []
			return Set(array)
		}
		set {
			UserDefaults.standard.set(Array(newValue), forKey: excludedSourcesKey)
		}
	}

	static func isSourceExcluded(_ identifier: String) -> Bool {
		excludedSourceIdentifiers.contains(identifier)
	}

	static func setSourceExcluded(_ identifier: String, excluded: Bool) {
		var ids = excludedSourceIdentifiers
		if excluded {
			ids.insert(identifier)
		} else {
			ids.remove(identifier)
		}
		excludedSourceIdentifiers = ids
	}
}
