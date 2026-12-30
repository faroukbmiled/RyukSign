//
//  UpdateSourceTests.swift
//  RyukSignTests
//

import XCTest
import AltSourceKit
@testable import RyukSign

final class UpdateSourceTests: XCTestCase {
	private let _key = "com.example.app"

	func testListsTheNewestVersionOfEveryNameInEverySource() throws {
		let output = try _compute([
			_source("mods", [("Example Mod", "32.4"), ("Example Mod", "32.5")]),
			_source("plus", [("Example Plus", "32.5.20007"), ("Example Plus Lite", "32.3")])
		])

		XCTAssertEqual(_rows(output), [
			["mods", "Example Mod", "32.5"],
			["plus", "Example Plus", "32.5.20007"],
			["plus", "Example Plus Lite", "32.3"]
		])
		XCTAssertEqual(AppUpdateChecker.sources(from: output.candidates[_key] ?? []).map(\.id), ["mods", "plus"])
	}

	func testListsAppsFoundByTheirSourceBundleID() throws {
		let output = try _compute(
			[_source("mods", [("Example Mod", "32.5")])],
			identifier: "com.example.renamed",
			origins: ["library": AppOrigin(source: "mods", appID: _key, name: "Example Mod", version: nil)]
		)

		XCTAssertEqual(output.candidates["com.example.renamed"]?.map(\.sourceID), ["mods"])
	}

	func testGitHubAppsMatchTheirRealBundleIDExceptNightlies() throws {
		let defaults = UserDefaults.standard, stored = "RyukSign.gitHubAppIdentifiers"
		let previous = defaults.object(forKey: stored)
		addTeardownBlock { defaults.set(previous, forKey: stored) }
		let id = "github.com/example/example"
		defaults.set([try XCTUnwrap(id.sha256()): _key], forKey: stored)

		let releases = try _source("github", [("Example", "32.6")], bundleID: id)
		XCTAssertEqual(try _compute([releases]).updates.first?.best.version, "32.6")
		let nightlies = try _source("github", [("Example Nightly", "2026.12.30")], bundleID: id + "/actions")
		XCTAssertTrue(try _compute([nightlies]).updates.isEmpty)
	}

	func testLinkedAppUpdatesFromAnotherBundleID() throws {
		let sources = [try _source("mods", [("Example Mod", "32.6")])]
		XCTAssertTrue(try _compute(sources, identifier: "com.example.clone").updates.isEmpty)

		let pin = AppOrigin(source: "mods", appID: _key, name: "Example Mod", version: nil)
		let update = try _compute(sources, identifier: "com.example.clone", pins: ["com.example.clone": pin]).updates.first
		XCTAssertEqual(update?.id, "com.example.clone")
		XCTAssertEqual(update?.isPinned, true)
	}

	func testChosenSourceIsTheOnlyOneOffered() throws {
		let sources = [try _source("mods", [("Example Mod", "32.6")]), try _source("plus", [("Example Plus", "32.7")])]
		for name in ["Example Mod", nil] {
			let update = try _compute(sources, pins: [_key: _pin("mods", name)]).updates.first
			XCTAssertEqual(update?.candidates.map(\.sourceID), ["mods"])
			XCTAssertEqual(update?.isPinned, true)
		}
	}

	func testFilesThatLookTheSameNeedAChoice() throws {
		let sources = [try _source("mods", [("Example", "32.6"), ("Example", "32.6"), ("Example", "32.5.1")])]
		XCTAssertEqual(try _compute(sources, pins: [_key: _pin("mods", "Example")]).updates.first?.isPinned, false)
	}

	func testSkipsTheChoiceOnlyWithoutADoubt() throws {
		let plus = try _source("plus", [("Example Plus", "32.7")])
		XCTAssertEqual(try _compute([plus]).updates.first?.isOnlyChoice, true)

		let both = [plus, try _source("mods", [("Example Mod", "32.5")])]
		XCTAssertEqual(try _compute(both).updates.first?.isOnlyChoice, false)

		let mine = ["library": AppOrigin(source: "plus", appID: _key, name: "Example Plus", version: "32.5")]
		XCTAssertEqual(try _compute(both, origins: mine).updates.first?.isOnlyChoice, true)

		let other = ["library": AppOrigin(source: "mods", appID: _key, name: "Example Mod", version: "32.5")]
		let update = try _compute(both, origins: other).updates.first
		XCTAssertEqual(update?.isOnlyChoice, false)
		XCTAssertEqual(update?.scoped(to: ["plus"])?.isOnlyChoice, true)
		XCTAssertEqual(update?.scoped(to: ["plus", "mods"])?.isOnlyChoice, false)
	}

	func testLeavesOutHiddenApps() throws {
		let mods = try _source("mods", [("Example Mod", "32.5")])
		let plus = try _source("plus", [("Example Plus", "32.5.20007")])
		let hiddenEntry = SourceCollections.appKey(plus.repository.apps[0], in: plus.repository)

		let oneHidden = try _compute([mods, plus], hidden: HiddenApps(keys: [hiddenEntry]))
		XCTAssertEqual(_rows(oneHidden), [["mods", "Example Mod", "32.5"]])
		XCTAssertTrue(oneHidden.updates.isEmpty)

		let allHidden = try _compute([mods, plus], hidden: HiddenApps(keys: [_key]))
		XCTAssertEqual(_rows(allHidden), [])
	}

	func testPinToCurrentSourceHidesOtherSourcesUntilAutomatic() throws {
		let sources = [
			try _source("mods", [("Example Mod", "32.5")]),
			try _source("plus", [("Example Plus", "32.5.20007")])
		]

		let pinned = try _compute(sources, pins: [_key: _pin("mods", "Example Mod")])
		XCTAssertTrue(pinned.updates.isEmpty)
		XCTAssertEqual(_rows(pinned).count, 2)

		let automatic = try _compute(sources)
		XCTAssertEqual(automatic.updates.first?.best.sourceID, "plus")
	}

	func testPinToRemovedSourceChecksAllSources() throws {
		let output = try _compute([_source("plus", [("Example Plus", "32.6")])], pins: [_key: _pin("gone", "Example Mod")])
		XCTAssertEqual(output.updates.first?.best.sourceID, "plus")
		XCTAssertEqual(output.updates.first?.isPinned, false)
	}

	func testPinnedSourceThatIsNotLoadedPausesUpdates() throws {
		let sources = [try _source("plus", [("Example Plus", "32.6")])]
		for name in ["Example Mod", nil] {
			XCTAssertTrue(try _compute(sources, pins: [_key: _pin("mods", name)], unloaded: ["mods"]).updates.isEmpty)
		}
	}

	func testRenamedModStaysWithItsSource() throws {
		let sources = [try _source("mods", [("New Name", "32.6")]), try _source("plus", [("Example Plus", "32.7")])]
		let update = try _compute(sources, pins: [_key: _pin("mods", "Old Name")]).updates.first
		XCTAssertEqual(update?.candidates.map(\.sourceID), ["mods"])
		XCTAssertEqual(update?.isPinned, true)
	}

	func testPinnedSourceTakesAnyNameButAsksBetweenMods() throws {
		let plus = try _source("plus", [("Example Plus", "32.9")])
		let one = try _compute([plus, _source("mods", [("Random 8f3a", "32.6"), ("Old", "32.1")])], pins: [_key: _pin("mods", nil)]).updates.first
		XCTAssertEqual(one?.candidates.map(\.version), ["32.6"])
		XCTAssertEqual(one?.isPinned, true)

		let several = try _compute([plus, _source("mods", [("Mod A", "32.6"), ("Mod B", "32.7")])], pins: [_key: _pin("mods", nil)]).updates.first
		XCTAssertEqual(several?.candidates.map(\.version), ["32.7", "32.6"])
		XCTAssertEqual(several?.isPinned, false)
	}

	func testPinFollowsTheNextVersionOfAMod() throws {
		let sources = [
			try _source("mods", [("Example (Mod 2.0.0)", "32.5"), ("Example (Mod 2.1.0)", "32.6"), ("Example (Plus 1.0)", "32.7")]),
			try _source("plus", [("Example Plus", "32.8")])
		]
		let output = try _compute(sources, pins: [_key: _pin("mods", "Example (Mod 2.0.0)")])

		XCTAssertEqual(output.updates.first?.best.app.name, "Example (Mod 2.1.0)")
		XCTAssertEqual(_rows(output).map { $0[1] }, ["Example (Plus 1.0)", "Example (Mod 2.1.0)", "Example Plus"])
	}

	func testOnlyVersionNumbersAreIgnoredInNames() {
		let name = AppUpdate.Candidate.unversioned
		XCTAssertEqual(name("Regram_1.0-b10_347.2.5"), name("Regram_1.0-b7_335.0.8"))
		XCTAssertEqual(name("Photomath"), name("Photomath_8.42.0"))
		XCTAssertNotEqual(name("Mod (1.3 - iOS 15+)"), name("Mod (1.3 - iOS 16+)"))
		XCTAssertNotEqual(name("Duolingo"), name("Duolingo++"))
		XCTAssertNotEqual(name("Shadow Fight 2"), name("Shadow Fight 3"))
		XCTAssertNotEqual(name("1.2"), name("1.3"))
	}

	func testListsSourcesOfIgnoredApps() throws {
		let output = try _compute(
			[_source("plus", [("Example Plus", "32.5.20007")])],
			ignored: [_key]
		)

		XCTAssertTrue(output.updates.isEmpty)
		XCTAssertEqual(_rows(output).count, 1)
	}

	// MARK: Helpers

	private func _compute(
		_ sources: [AppUpdateChecker.SourceSnapshot],
		identifier: String = "com.example.app",
		origins: [String: AppOrigin] = [:],
		ignored: Set<String> = [],
		hidden: HiddenApps = HiddenApps(),
		pins: [String: AppOrigin] = [:],
		unloaded: Set<String> = []
	) throws -> AppUpdateChecker.Output {
		let app = LibraryApp(identifier: identifier)
		let entry = try XCTUnwrap(AppUpdateChecker.LibraryEntry(app, origins: origins))

		return AppUpdateChecker.compute(.init(
			sources: sources,
			library: [entry],
			ignored: ignored,
			hidden: hidden,
			pins: pins,
			unloaded: unloaded
		))
	}

	private func _source(_ id: String, _ apps: [(name: String, version: String)], bundleID: String? = nil) throws -> AppUpdateChecker.SourceSnapshot {
		let json: [String: Any] = [
			"name": id,
			"identifier": id,
			"apps": apps.enumerated().map { index, app in
				[
					"name": app.name,
					"bundleIdentifier": bundleID ?? _key,
					"version": app.version,
					"iconURL": "https://example.com/icon.png",
					"downloadURL": "https://example.com/\(id)/\(index).ipa"
				]
			}
		]
		let repository = try JSONDecoder().decode(ASRepository.self, from: JSONSerialization.data(withJSONObject: json))
		return .init(id: id, name: id, repository: repository)
	}

	private func _pin(_ source: String, _ name: String?) -> AppOrigin {
		AppOrigin(source: source, appID: _key, name: name, version: nil)
	}

	private func _rows(_ output: AppUpdateChecker.Output) -> [[String]] {
		AppUpdateChecker.sources(from: output.candidates[_key] ?? []).flatMap(\.apps).map { [$0.sourceID, $0.app.name ?? "", $0.version] }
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
