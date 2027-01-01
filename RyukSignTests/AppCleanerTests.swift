//
//  AppCleanerTests.swift
//  RyukSignTests
//

import XCTest
import AltSourceKit
import Zsign
@testable import RyukSign

final class AppCleanerTests: XCTestCase {
	private let _app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
	private let _marker = UUID().uuidString
	private let _kept = UUID().uuidString
	private let _old = UUID().uuidString
	private let _new = UUID().uuidString
	private var _frameworks: URL { _app.appendingPathComponent("Frameworks") }

	override func setUpWithError() throws {
		try FileManager.default.createDirectory(at: _frameworks, withIntermediateDirectories: true)
	}

	override func tearDownWithError() throws {
		try FileManager.default.removeItem(at: _app)
	}

	func testReplacesTextWithoutMovingTheRest() throws {
		let library = try _dylib("A.dylib")
		try _append([_marker, _old, _old].joined(separator: " "), to: library)
		let original = try Data(contentsOf: library)
		let cleaner = try _cleaner(#"{"contains": ["\#(_marker)"], "without": [], "replace": {"\#(_old)": "\#(_new)"}}"#)

		XCTAssertEqual(try cleaner.clean().changed, ["A.dylib"])
		let changed = try Data(contentsOf: library)
		XCTAssertEqual(changed.count, original.count)
		XCTAssertNil(changed.range(of: Data(_old.utf8)))
		XCTAssertEqual(try cleaner.clean().changed, [])
	}

	func testIgnoresReplacementsOfAnotherLength() throws {
		try _append("\(_marker) \(_old)", to: _dylib("A.dylib"))
		let cleaner = try _cleaner(#"{"contains": ["\#(_marker)"], "without": [], "replace": {"\#(_old)": "short"}}"#)
		XCTAssertEqual(try cleaner.clean().changed, [])
	}

	func testRemovesMatchesAndWhatTheyShareLinksWith() throws {
		let host = try _framework("Host", loading: ["@rpath/A.framework/A"])
		try _append(_marker, to: _framework("A", loading: ["@rpath/B.framework/B"]))
		_ = try _framework("B", loading: ["@rpath/A.framework/A"])
		try _append("\(_marker) \(_kept)", to: _dylib("C.dylib"))
		let cleaner = try _cleaner(#"{"contains": ["\#(_marker)"], "without": ["\#(_kept)"]}"#)

		XCTAssertEqual(Set(try cleaner.clean().removed), ["A.framework", "B.framework"])
		XCTAssertEqual(_loads(of: host), [])
		XCTAssertTrue(_exists("C.dylib"))
	}

	func testRemovesLeftovers() throws {
		_ = try _framework("Host", loading: [])
		for folder in ["Frameworks/Host.framework/Headers", "Headers"] {
			try FileManager.default.createDirectory(at: _app.appendingPathComponent(folder), withIntermediateDirectories: true)
		}
		let cleaner = try _cleaner("", leftovers: ["Frameworks/*.framework/Headers"])

		XCTAssertEqual(try cleaner.clean().removed, ["Frameworks/Host.framework/Headers"])
		XCTAssertTrue(FileManager.default.fileExists(atPath: _app.appendingPathComponent("Headers").path))
	}

	func testAlwaysRemoveMatchesWholeNames() throws {
		let host = try _framework("Host", loading: ["@rpath/A.dylib", "@rpath/libA.dylib", "/usr/lib/A.dylib"])
		_ = try _dylib("A.dylib")
		_ = try _dylib("libA.dylib")

		XCTAssertEqual(try AppComponents(app: _app).remove(matching: ["a.dylib"]), ["A.dylib"])
		XCTAssertEqual(_loads(of: host), ["@rpath/libA.dylib", "/usr/lib/A.dylib"])
		XCTAssertTrue(_exists("libA.dylib"))
	}

	func testAlwaysRemoveTakesPatternsAndExtensions() throws {
		_ = try _framework("ModMenu", loading: [])
		_ = try _bundle(at: _app.appendingPathComponent("PlugIns/Share.appex"), name: "Share")
		_ = try _bundle(at: _app.appendingPathComponent("PlugIns/Widget.appex"), name: "Widget")

		XCTAssertEqual(Set(try AppComponents(app: _app).remove(matching: ["Mod*.framework", "Share.appex"])), ["ModMenu.framework", "Share.appex"])
		XCTAssertTrue(["[A].dylib"].matches(fileName: "[A].dylib"))
		XCTAssertTrue(FileManager.default.fileExists(atPath: _app.appendingPathComponent("PlugIns/Widget.appex").path))
	}

	func testBundledRulesAreValid() throws {
		for name in ["CleanupRules", "CleanupRules.local"] {
			guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { continue }
			let rules = try JSONDecoder().decode(CleanupRules.self, from: Data(contentsOf: url))
			for rule in rules.files {
				XCTAssertFalse(rule.contains.isEmpty)
				for (old, new) in rule.replace ?? [:] { XCTAssertEqual(old.utf8.count, new.utf8.count, old) }
			}
		}
		XCTAssertNotNil(CleanupRules.shared)
	}

	func testListingNeedsDeveloperAndText() throws {
		let listing = CleanupRules.Listing(developer: "team a", contains: ["type x"], without: ["lite"])
		let apps = try JSONDecoder().decode(ASRepository.self, from: JSONSerialization.data(withJSONObject: ["name": "Repo", "apps": [
			["Team A 1", "Type X"], ["Team A 2", "Type Y"], ["Team A 3", "Type X Lite"], ["Team B", "Type X"]
		].map { ["name": $0[0], "bundleIdentifier": $0[0], "developerName": $0[0], "localizedDescription": $0[1], "iconURL": "https://example.com/icon.png"] }])).apps

		XCTAssertEqual(apps.filter(listing.matches).map(\.id), ["Team A 1"])
	}

	// MARK: Fixtures

	private func _cleaner(_ file: String, leftovers: [String] = []) throws -> AppCleaner {
		let rules = #"{"files": [\#(file)], "listings": [], "leftovers": \#(leftovers.isEmpty ? "[]" : "[\"\(leftovers.joined(separator: "\",\""))\"]")}"#
		return AppCleaner(app: _app, rules: try JSONDecoder().decode(CleanupRules.self, from: Data(rules.utf8)))
	}

	private func _dylib(_ name: String) throws -> URL {
		let url = _frameworks.appendingPathComponent(name)
		try FileManager.default.copyItem(at: XCTUnwrap(Bundle(for: Self.self).executableURL), to: url)
		return url
	}

	private func _bundle(at directory: URL, name: String) throws -> URL {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try (["CFBundleExecutable": name] as NSDictionary).write(to: directory.appendingPathComponent("Info.plist"))
		let executable = directory.appendingPathComponent(name)
		try FileManager.default.copyItem(at: XCTUnwrap(Bundle(for: Self.self).executableURL), to: executable)
		return executable
	}

	private func _framework(_ name: String, loading paths: [String]) throws -> URL {
		let executable = try _bundle(at: _frameworks.appendingPathComponent("\(name).framework"), name: name)
		for path in paths { XCTAssertTrue(Zsign.injectDyLib(appExecutable: executable.path, with: path)) }
		return executable
	}

	private func _exists(_ name: String) -> Bool {
		FileManager.default.fileExists(atPath: _frameworks.appendingPathComponent(name).path)
	}

	private func _loads(of executable: URL) -> [String] {
		Zsign.listDylibs(appExecutable: executable.path).filter { ["A", "B", "A.dylib", "libA.dylib"].contains(($0 as NSString).lastPathComponent) }
	}

	private func _append(_ text: String, to file: URL) throws {
		let handle = try FileHandle(forWritingTo: file)
		defer { try? handle.close() }
		try handle.seekToEnd()
		try handle.write(contentsOf: Data(text.utf8))
	}
}
