//
//  CleanupRules.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit

struct CleanupRules: Decodable, Sendable {
	struct File: Decodable, Sendable {
		let contains: [String]
		let without: [String]
		let replace: [String: String]?
	}

	struct Listing: Decodable, Sendable {
		let developer: String
		let contains: [String]
		let without: [String]

		func matches(_ app: ASRepository.App) -> Bool {
			guard app.developer?.contains(ignoringCase: developer) == true, let text = app.localizedDescription else { return false }
			return contains.contains(where: text.contains(ignoringCase:)) && !without.contains(where: text.contains(ignoringCase:))
		}
	}

	let files: [File]
	let listings: [Listing]
	let leftovers: [String]

	/// Builds can bring their own rules in CleanupRules.local.json
	static let shared: CleanupRules? = ["CleanupRules.local", "CleanupRules"]
		.compactMap { Bundle.main.url(forResource: $0, withExtension: "json") }
		.first
		.flatMap { try? JSONDecoder().decode(CleanupRules.self, from: Data(contentsOf: $0)) }

	static var isAvailable: Bool { shared != nil && RyukSignAPI.isPremium }
	static var hidesListings: Bool { isAvailable && shared?.listings.isEmpty == false }
}
