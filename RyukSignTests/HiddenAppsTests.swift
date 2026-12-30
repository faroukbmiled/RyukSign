//
//  HiddenAppsTests.swift
//  RyukSignTests
//

import XCTest
import AltSourceKit
@testable import RyukSign

final class HiddenAppsTests: XCTestCase {
	func testFieldsOnlyMatchTheirOwnText() throws {
		let repository = try _repository()
		let hits: (Set<SourceFilter.Field>, String...) -> [String?] = { fields, keywords in
			repository.apps.filter { SourceFilter(keywords: keywords, fields: fields).matches($0, in: repository) }.map(\.id)
		}

		XCTAssertEqual(hits([], "BLOAT"), ["com.a.one", "com.b.two"])
		XCTAssertEqual(hits([.description], "bloat"), ["com.a.one"])
		XCTAssertEqual(hits([.developer], "bloat"), ["com.b.two"])
		XCTAssertEqual(hits([.identifier], "com.a"), ["com.a.one", "com.a.three"])
		XCTAssertEqual(hits([.downloadURL], "cdn.example"), ["com.a.three"])
		XCTAssertEqual(hits([], "cdn.example"), [])
		XCTAssertEqual(hits([]), [])
		XCTAssertEqual(hits([.description, .developer], "bloat"), ["com.a.one", "com.b.two"])
		XCTAssertEqual(hits([.name], "one", "THREE"), ["com.a.one", "com.a.three"])
		XCTAssertEqual(hits([.description], "взлом"), ["com.a.three"])
		XCTAssertEqual(hits([.description], "CAF"), ["com.a.three"])
	}

	func testExactMatchAndSource() throws {
		let repository = try _repository()
		let app = repository.apps[1]

		XCTAssertFalse(SourceFilter(keywords: ["Bloat"], fields: [.developer], isExact: true).matches(app, in: repository))
		XCTAssertTrue(SourceFilter(keywords: ["bloat team"], fields: [.developer], isExact: true).matches(app, in: repository))
		XCTAssertTrue(SourceFilter(keywords: ["bloat"], sources: ["repo", "other"]).matches(app, in: repository))
		XCTAssertFalse(SourceFilter(keywords: ["bloat"], sources: ["other"]).matches(app, in: repository))
	}

	func testVisibleDropsKeysAndFilters() throws {
		let repository = try _repository()
		let hidden = HiddenApps(keys: ["com.a.three"], filters: [SourceFilter(keywords: ["Bloat Team"], fields: [.developer])])

		XCTAssertEqual(SourceCollections.visible([repository], hidden: hidden, favorites: nil).first?.apps.map(\.id), ["com.a.one"])
		XCTAssertEqual(SourceCollections.visible([repository], hidden: HiddenApps(), favorites: nil).first?.apps.count, 3)
	}

	private func _repository() throws -> ASRepository {
		let json: [String: Any] = [
			"name": "Repo",
			"identifier": "repo",
			"apps": [
				["name": "One", "bundleIdentifier": "com.a.one", "developerName": "Ann", "localizedDescription": "Has bloat", "downloadURL": "https://example.com/1.ipa", "iconURL": "https://example.com/icon.png"],
				["name": "Two", "bundleIdentifier": "com.b.two", "developerName": "Bloat Team ", "localizedDescription": "Fine", "downloadURL": "https://example.com/2.ipa", "iconURL": "https://example.com/icon.png"],
				["name": "Three", "bundleIdentifier": "com.a.three", "developerName": "Ann", "localizedDescription": "Взломы 🦇 café", "downloadURL": "https://cdn.example.com/3.ipa", "iconURL": "https://example.com/icon.png"]
			]
		]
		return try JSONDecoder().decode(ASRepository.self, from: JSONSerialization.data(withJSONObject: json))
	}
}
