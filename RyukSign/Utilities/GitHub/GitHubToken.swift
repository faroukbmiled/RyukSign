//
//  GitHubToken.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct GitHubToken: Codable, Identifiable, Hashable {
	enum Failure: LocalizedError {
		case rejected, unreachable

		var errorDescription: String? {
			switch self {
			case .rejected: .localized("GitHub doesn't accept this token. It may be expired.")
			case .unreachable: .localized("Couldn't reach GitHub. Try again later.")
			}
		}
	}

	struct Account {
		let name: String
		let expiration: Date?
	}

	static let host = "api.github.com"

	static let createURL = URL(string: "https://github.com/settings/personal-access-tokens/new?name=RyukSign&description=Private+repositories+and+nightly+builds&expires_in=365&contents=read&actions=read")!

	var id = UUID()
	var name: String
	let value: String

	func account() async throws -> Account {
		struct User: Decodable { let login: String }

		var request = URLRequest(url: URL(string: "https://\(Self.host)/user")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
		authorize(&request)
		let (data, response) = try await Self.send(request)
		switch response.statusCode {
		case 200:
			let expiration = response.value(forHTTPHeaderField: "github-authentication-token-expiration")
				.flatMap { try? Date($0.prefix(10), strategy: .iso8601.year().month().day()) }
			return Account(name: try JSONDecoder().decode(User.self, from: data).login, expiration: expiration)
		case 401: throw Failure.rejected
		default: throw Failure.unreachable
		}
	}

	// MARK: Requests

	/// The shared session would write tokens to its cache on disk
	private static let _session = URLSession(configuration: .ephemeral, delegate: _Redirects(), delegateQueue: nil)

	static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
		let (data, response) = try await _session.data(for: request)
		guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
		return (data, response)
	}

	static func covers(_ url: URL?) -> Bool {
		url?.scheme == "https" && url?.host == host
	}

	func authorize(_ request: inout URLRequest) {
		guard Self.covers(request.url) else { return }
		request.setValue("Bearer \(value)", forHTTPHeaderField: "Authorization")
	}

	static func authorize(_ request: inout URLRequest) {
		guard covers(request.url), let path = request.url?.path.split(separator: "/"), path.count > 2, path[0] == "repos" else { return }
		GitHubTokens.token(for: GitHubSource.id(owner: String(path[1]), repo: String(path[2])))?.authorize(&request)
		if path.contains("assets") {
			request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
		}
	}
}

/// Renamed repositories redirect, and the token gets lost on the way
private final class _Redirects: NSObject, URLSessionTaskDelegate {
	func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
		guard GitHubToken.covers(newRequest.url), let token = task.originalRequest?.value(forHTTPHeaderField: "Authorization") else { return newRequest }
		var request = newRequest
		request.setValue(token, forHTTPHeaderField: "Authorization")
		return request
	}
}
