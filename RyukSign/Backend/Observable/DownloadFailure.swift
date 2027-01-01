//
//  DownloadFailure.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

enum DownloadFailure: LocalizedError {
	case premiumInactive
	case refused(String)
	case missing
	case unavailable
	case limited(String, retryAfter: TimeInterval?)
	case takenDown
	case busy(retryAfter: TimeInterval?)
	case notAnApp(String)
	case unreachable(String)
	case outdatedResume
	case other(Int)

	init?(_ response: URLResponse?, file: URL, for url: URL) {
		guard let response = response as? HTTPURLResponse else { return nil }
		let isPremium = RyukSignAPI.isPremiumSource(response.url ?? url)
		let host = Self.host(of: RyukSignAPI.isPremiumSource(url) ? response.url ?? url : url)
		let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)

		switch response.statusCode {
		case 200, 206:
			guard !Self._isArchive(file) else { return nil }
			self = .notAnApp(host)
		case 401 where isPremium: self = .premiumInactive
		case 401, 403: self = .refused(host)
		case 404: self = .missing
		case 410: self = .unavailable
		case 416: self = .outdatedResume
		case 429: self = .limited(host, retryAfter: retryAfter)
		case 451: self = .takenDown
		case 500, 502, 503, 504: self = .busy(retryAfter: retryAfter)
		default: self = .other(response.statusCode)
		}
	}

	init?(_ error: NSError, for url: URL) {
		guard error.domain == NSURLErrorDomain, [NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed].contains(error.code) else { return nil }
		self = .unreachable(Self.host(of: url))
	}

	var errorDescription: String? {
		switch self {
		case .premiumInactive: .localized("Premium isn't active on this device.")
		case .refused(let host): .localized("%@ refused the download.", arguments: host)
		case .missing: .localized("This file no longer exists.")
		case .unavailable: .localized("This app is no longer available.")
		case .limited(let host, _): .localized("Download limit reached on %@. Try again later.", arguments: host)
		case .takenDown: .localized("Removed for legal reasons.")
		case .busy: .localized("The server is busy. Try again later.")
		case .notAnApp(let host): .localized("%@ sent a web page instead of an app.", arguments: host)
		case .unreachable(let host): .localized("%@ can't be reached.", arguments: host)
		case .outdatedResume: .localized("The server answered %lld, %@", arguments: 416, HTTPURLResponse.localizedString(forStatusCode: 416))
		case .other(let status): .localized("The server answered %lld, %@", arguments: status, HTTPURLResponse.localizedString(forStatusCode: status))
		}
	}

	var note: String {
		switch self {
		case .busy, .limited: .localized("Server is busy, trying again…")
		default: .localized("Trying again…")
		}
	}

	func delay(after retries: Int) -> TimeInterval? {
		switch self {
		case .busy(let retryAfter):
			let delays: [TimeInterval] = [2, 5, 15]
			return delays.indices.contains(retries) ? min(max(delays[retries], retryAfter ?? 0), 60) : nil
		case .limited(_, let retryAfter?) where retryAfter <= 60: return retries == 0 ? retryAfter : nil
		case .unreachable: return retries == 0 ? 2 : nil
		case .outdatedResume: return retries == 0 ? 0 : nil
		default: return nil
		}
	}

	static func host(of url: URL) -> String {
		url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? url.absoluteString
	}

	private static func _isArchive(_ file: URL) -> Bool {
		guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
		defer { try? handle.close() }
		return (try? handle.read(upToCount: 2)) == Data("PK".utf8)
	}
}
