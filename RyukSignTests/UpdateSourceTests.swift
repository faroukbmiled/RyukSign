//
//  UpdateSourceTests.swift
//  RyukSignTests
//

import XCTest
import AltSourceKit
@testable import RyukSign

final class UpdateSourceTests: XCTestCase {
	private let _key = "com.example.app"

	func testListsEveryVersionFromEverySource() throws {
		let output = try _compute([
			_source("mods", [("Example Mod", "32.4"), ("Example Mod", "32.5")]),
			_source("plus", [("Example Plus", "32.5.20007"), ("Example Plus Lite", "32.3")])
		])

		XCTAssertEqual(_rows(output), [
			["plus", "Example Plus", "32.5.20007"],
			["mods", "Example Mod", "32.5", "32.4"],
			["plus", "Example Plus Lite", "32.3"]
		])
	}

	func testListsAppsFoundByTheirSourceBundleID() throws {
		let output = try _compute(
			[_source("mods", [("Example Mod", "32.5")])],
			identifier: "com.example.renamed",
			origins: ["library": AppOrigin(source: "mods", appID: _key, name: "Example Mod", version: nil)]
		)

		XCTAssertEqual(output.listings["com.example.renamed"]?.map(\.newest.sourceID), ["mods"])
	}

	func testLeavesOutHiddenApps() throws {
		let mods = try _source("mods", [("Example Mod", "32.5")])
		let plus = try _source("plus", [("Example Plus", "32.5.20007")])
		let hiddenEntry = SourceCollections.appKey(plus.repository.apps[0], in: plus.repository)

		let oneHidden = try _compute([mods, plus], hidden: [hiddenEntry])
		XCTAssertEqual(_rows(oneHidden), [["mods", "Example Mod", "32.5"]])
		XCTAssertTrue(oneHidden.updates.isEmpty)

		let allHidden = try _compute([mods, plus], hidden: [_key])
		XCTAssertNil(allHidden.listings[_key])
	}

	func testPinToCurrentSourceHidesOtherSourcesUntilAutomatic() throws {
		let sources = [
			try _source("mods", [("Example Mod", "32.5")]),
			try _source("plus", [("Example Plus", "32.5.20007")])
		]

		let pinned = try _compute(sources, pins: [_key: _pin("mods", "Example Mod")])
		XCTAssertTrue(pinned.updates.isEmpty)
		XCTAssertEqual(pinned.listings[_key]?.count, 2)

		let automatic = try _compute(sources)
		XCTAssertEqual(automatic.updates.first?.best.sourceID, "plus")
	}

	func testStalePinChecksAllSources() throws {
		let sources = [try _source("plus", [("Example Plus", "32.5.20007")])]

		for pin in [_pin("gone", "Example Mod"), _pin("plus", "Renamed")] {
			let output = try _compute(sources, pins: [_key: pin])

			XCTAssertEqual(output.updates.first?.best.sourceID, "plus")
			XCTAssertEqual(output.updates.first?.isPinned, false)
			XCTAssertFalse(output.listings[_key]!.contains { $0.newest.matches(pin) })
		}
	}

	func testListsSourcesOfIgnoredApps() throws {
		let output = try _compute(
			[_source("plus", [("Example Plus", "32.5.20007")])],
			ignored: [_key]
		)

		XCTAssertTrue(output.updates.isEmpty)
		XCTAssertEqual(output.listings[_key]?.count, 1)
	}

	// MARK: Helpers

	private func _compute(
		_ sources: [AppUpdateChecker.SourceSnapshot],
		identifier: String = "com.example.app",
		origins: [String: AppOrigin] = [:],
		ignored: Set<String> = [],
		hidden: Set<String> = [],
		pins: [String: AppOrigin] = [:]
	) throws -> AppUpdateChecker.Output {
		let app = LibraryApp(identifier: identifier)
		let entry = try XCTUnwrap(AppUpdateChecker.LibraryEntry(app, origins: origins))

		return AppUpdateChecker._compute(.init(
			sources: sources,
			library: [entry],
			ignored: ignored,
			hidden: hidden,
			pins: pins
		))
	}

	private func _source(_ id: String, _ apps: [(name: String, version: String)]) throws -> AppUpdateChecker.SourceSnapshot {
		let json: [String: Any] = [
			"name": id,
			"identifier": id,
			"apps": apps.enumerated().map { index, app in
				[
					"name": app.name,
					"bundleIdentifier": _key,
					"version": app.version,
					"iconURL": "https://example.com/icon.png",
					"downloadURL": "https://example.com/\(id)/\(index).ipa"
				]
			}
		]
		let repository = try JSONDecoder().decode(ASRepository.self, from: JSONSerialization.data(withJSONObject: json))
		return .init(id: id, name: id, repository: repository)
	}

	private func _pin(_ source: String, _ name: String) -> AppOrigin {
		AppOrigin(source: source, appID: _key, name: name, version: nil)
	}

	/// Source, app name, then versions
	private func _rows(_ output: AppUpdateChecker.Output) -> [[String]] {
		(output.listings[_key] ?? []).map {
			[$0.newest.sourceID, $0.newest.app.name ?? ""] + $0.versions
		}
	}

	private struct LibraryApp: AppInfoPresentable {
		var name: String? = "Example App"
		var version: String? = "32.5"
		var identifier: String?
		var originalIdentifier: String? = nil
		var date: Date? = nil
		var icon: String? = nil
		var uuid: String? = "library"
		var isSigned = true
		var appDescription: String? = nil
	}
}
