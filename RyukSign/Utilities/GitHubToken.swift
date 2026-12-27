//
//  GitHubToken.swift
//  RyukSign
//
//  Optional GitHub token for GitHub-repository sources and RyukSign
//  self-update checks. Concept adapted from PPSign
//  (https://github.com/LinkPass888/PPSign, GPL-3.0, same licence as
//  this project): a user-supplied token lifts the GitHub API limit
//  from 60 to 5,000 requests/hour and unlocks private repositories.
//  Stored in Keychain only, never sent anywhere except api.github.com.
//

import Foundation
import Security

enum GitHubTokenStore {
	private static let service = "RyukSign.GitHub"
	private static let account = "apiToken"

	static var token: String? {
		get {
			var query: [String: Any] = [
				kSecClass as String: kSecClassGenericPassword,
				kSecAttrService as String: service,
				kSecAttrAccount as String: account,
			]
			query[kSecReturnData as String] = true
			query[kSecMatchLimit as String] = kSecMatchLimitOne
			var out: CFTypeRef?
			guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
				  let data = out as? Data,
				  let value = String(data: data, encoding: .utf8),
				  !value.isEmpty
			else { return nil }
			return value
		}
		set {
			let query: [String: Any] = [
				kSecClass as String: kSecClassGenericPassword,
				kSecAttrService as String: service,
				kSecAttrAccount as String: account,
			]
			SecItemDelete(query as CFDictionary)
			guard let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines),
				  !value.isEmpty, let data = value.data(using: .utf8)
			else { return }
			var item = query
			item[kSecValueData as String] = data
			item[kSecAttrAccessible as String] =
				kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
			SecItemAdd(item as CFDictionary, nil)
		}
	}

	static var isConfigured: Bool { token != nil }

	/// Fine-grained token creation page (read-only Contents access is
	/// enough for sources and self-update).
	static let createTokenURL = URL(string:
		"https://github.com/settings/personal-access-tokens/new")!

	struct Verification {
		var login: String
		var rateRemaining: Int?
		var rateLimit: Int?
	}

	/// Checks the token against GET /user and GET /rate_limit.
	static func verify(_ candidate: String) async throws -> Verification {
		func get(_ path: String) async throws -> (Data, Int) {
			var request = URLRequest(
				url: URL(string: "https://api.github.com\(path)")!)
			request.setValue("application/vnd.github+json",
							 forHTTPHeaderField: "Accept")
			request.setValue("Bearer \(candidate)",
							 forHTTPHeaderField: "Authorization")
			request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
			let (data, response) = try await URLSession.shared.data(for: request)
			return (data, (response as? HTTPURLResponse)?.statusCode ?? -1)
		}
		let (userData, status) = try await get("/user")
		guard status == 200 else {
			throw NSError(domain: "GitHubToken", code: status, userInfo: [
				NSLocalizedDescriptionKey: status == 401
					? String.localized("GitHub rejected this token. Check it was copied fully and has not expired, then create a new one if needed.")
					: String.localized("GitHub returned error %lld while verifying the token.", arguments: status),
			])
		}
		let user = (try? JSONSerialization.jsonObject(with: userData))
			as? [String: Any]
		var verification = Verification(
			login: user?["login"] as? String ?? "GitHub")
		if let (rateData, rateStatus) = try? await get("/rate_limit"),
		   rateStatus == 200,
		   let json = (try? JSONSerialization.jsonObject(with: rateData))
				as? [String: Any],
		   let core = (json["resources"] as? [String: Any])?["core"]
				as? [String: Any] {
			verification.rateRemaining = core["remaining"] as? Int
			verification.rateLimit = core["limit"] as? Int
		}
		return verification
	}
}
