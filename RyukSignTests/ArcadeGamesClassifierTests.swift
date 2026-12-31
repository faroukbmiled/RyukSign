//
//  ArcadeGamesClassifierTests.swift
//  RyukSignTests
//
//  Arcade Games is strictly games: no emulators, apps,
//  tools or stores, however a source files or names them,
//  and never from a stale cache. These examples pin every
//  inclusion rule and hard veto in BuiltInSources.
//

import XCTest
import AltSourceKit
@testable import RyukSign

final class ArcadeGamesClassifierTests: XCTestCase {
	private func app(
		_ name: String,
		id: String? = nil,
		subtitle: String? = nil,
		description: String? = nil,
		category: String? = nil
	) -> ASRepository.App {
		ASRepository.App(
			id: id ?? "com.example.\(name.lowercased().filter { $0.isLetter })",
			name: name,
			subtitle: subtitle,
			developer: "Example",
			version: "1.0",
			downloadURL: URL(string: "https://example.com/app.ipa"),
			localizedDescription: description,
			iconURL: URL(string: "https://example.com/icon.png"),
			category: category
		)
	}

	private func isGame(
		_ app: ASRepository.App, fromGamesSource: Bool = false
	) -> Bool {
		BuiltInSources.isRealGame(app, fromGamesSource: fromGamesSource)
	}

	// MARK: Included — explicit evidence only

	func testExplicitGamesAndGenresIncluded() {
		XCTAssertTrue(isGame(app("Star Racer", category: "Games")))
		XCTAssertTrue(isGame(app("Star Racer", category: "Video Games")))
		XCTAssertTrue(isGame(app("Star Racer", category: "Games - Action")))
		XCTAssertTrue(isGame(app("Star Racer", category: "Modded Games")))
		XCTAssertTrue(isGame(app("Block Quest", category: "Puzzle")))
		XCTAssertTrue(isGame(app("Block Quest", category: "Role Playing")))
		XCTAssertTrue(isGame(app("Block Quest", category: "Arcade")))
		// A real game whose name merely starts with an
		// emulator's name is not the emulator.
		XCTAssertTrue(isGame(app("Delta Force", category: "Games")))
	}

	func testAmbiguousGenreNeedsExplicitGameHeadline() {
		XCTAssertTrue(isGame(app(
			"Turbo League", subtitle: "A multiplayer soccer game",
			category: "Sports")))
		XCTAssertTrue(isGame(app(
			"Word Wizard Game", category: "Word")))
		// Weak tagline signals are not game evidence.
		XCTAssertFalse(isGame(app(
			"Fit Level Up", subtitle: "Battle your friends, level up daily",
			category: "Sports")))
		XCTAssertFalse(isGame(app(
			"Music Battle", subtitle: "Multiplayer quest levels",
			category: "Music")))
		XCTAssertFalse(isGame(app(
			"Family Photos", subtitle: "Puzzle together",
			category: "Family")))
		XCTAssertFalse(isGame(app("Turbo League", category: "Sports")))
	}

	func testUncategorizedNeedsGamesSourceAndExplicitHeadline() {
		XCTAssertTrue(isGame(
			app("Nebula Game"), fromGamesSource: true))
		XCTAssertFalse(isGame(app("Nebula Game")))
		XCTAssertFalse(isGame(
			app("Nebula Battle Quest"), fromGamesSource: true))
		XCTAssertFalse(isGame(
			app("Nebula", subtitle: "Epic multiplayer battles"),
			fromGamesSource: true))
	}

	// MARK: Hard veto — emulators/tools/stores, any filing

	func testEmulatorAndToolVariantsVetoed() {
		for name in [
			"Delta", "Delta Emulator", "PPSSPP Gold", "DolphinOS",
			"UTM SE", "RetroArch", "ManicEmu", "Provenance",
			"Feather", "Feather Pro", "FeatherSign", "ESign++",
			"Scarlet+", "AltStore PAL", "SideStore", "TrollStore",
			"LiveContainer2", "GBox", "Signulous", "Filza",
			"TryBox", "WasmSign",
		] {
			XCTAssertFalse(
				isGame(app(name, category: "Games")),
				"\(name) must never enter Arcade Games")
			XCTAssertFalse(
				isGame(app(name), fromGamesSource: true),
				"\(name) must never enter Arcade Games")
		}
		// Bundle-ID component gives it away under a clean name.
		XCTAssertFalse(isGame(app(
			"Play Everything", id: "com.example.delta",
			category: "Games")))
		XCTAssertFalse(isGame(app(
			"Play Everything", id: "io.altstore.app",
			category: "Arcade")))
	}

	func testEveryKnownEmulatorToolAndAppVetoed() {
		for name in [
			"Citra", "Lime3DS", "Azahar", "Sudachi", "Eden",
			"Suyu", "Skyline", "Egg NS", "NetherSX2",
			"DamonPS2", "ePSXe", "FPse", "DraStic",
			"melonDS", "DeSmuME", "mGBA", "My Boy!",
			"Pizza Boy", "Lemuroid", "Snes9x", "bsnes",
			"SameBoy", "Gambatte", "VisualBoyAdvance",
			"GBA4iOS", "NDS4iOS", "iNDS", "iGBA",
			"Happy Chick", "Vita3K", "Xemu", "MAME",
			"New Delta", "Best PPSSPP", "UTM Virtual Machines",
			"Dopamine", "palera1n", "unc0ver", "checkra1n",
			"iSH", "aShell", "Parallels", "QEMU",
			"FlekStore", "AppCake", "vShare",
			"YouTube Premium", "Spotify++", "Instagram Pro",
			"TikTok Unlocked", "WhatsApp Plus", "CapCut Pro",
		] {
			XCTAssertFalse(
				isGame(app(name, category: "Games")),
				"\(name) must never enter Arcade Games")
		}
		// Developer identity and release notes reveal it too.
		var byDeveloper = app("Play Everything", category: "Games")
		byDeveloper.developer = "Dolphin Emulator Project"
		XCTAssertFalse(isGame(byDeveloper))
		XCTAssertFalse(isGame(app(
			"Play Everything",
			description: "Fast emulation with save states.",
			category: "Games")))
		XCTAssertFalse(isGame(app(
			"Game Booster", category: "Games")))
		XCTAssertFalse(isGame(app(
			"Retro Frontend", category: "Arcade")))
		XCTAssertFalse(isGame(app(
			"Movie Game", subtitle: "Watch movies and TV",
			category: "Games")))
	}

	func testCrossSourceVetoByBundleOrNameAlone() {
		// Same bundle under a different clean name, and
		// same exact name under a different bundle: both
		// revealing copies veto the clean copy.
		let byBundle = BuiltInSources.gamesCatalog(from: [
			ASRepository(id: "a", name: "A", apps: [app(
				"Star Racer", id: "com.example.same",
				category: "Games")]),
			ASRepository(id: "b", name: "B", apps: [app(
				"Retro Player", id: "com.example.same",
				description: "An emulator for classic consoles.",
				category: "Entertainment")]),
		])
		XCTAssertTrue(byBundle.apps.isEmpty)
		let byName = BuiltInSources.gamesCatalog(from: [
			ASRepository(id: "a", name: "A", apps: [app(
				"Retro Player", id: "com.example.clean",
				category: "Games")]),
			ASRepository(id: "b", name: "B", apps: [app(
				"Retro Player", id: "com.example.other",
				description: "An emulator for classic consoles.",
				category: "Entertainment")]),
		])
		XCTAssertTrue(byName.apps.isEmpty)
		// A real game merely starting with an emulator's
		// name still survives.
		XCTAssertTrue(isGame(app("Delta Force", category: "Games")))
	}

	func testToolWordsAndPhrasesVetoed() {
		XCTAssertFalse(isGame(app(
			"Retro Player", subtitle: "NES emulator",
			category: "Games")))
		XCTAssertFalse(isGame(app(
			"Retro Player",
			description: "An emulator for classic consoles.",
			category: "Games")))
		XCTAssertFalse(isGame(app(
			"App Hub",
			description: "Sign apps and install IPA files.",
			category: "Games")))
		XCTAssertFalse(isGame(app(
			"Gamepad Mapper", category: "Games")))
		XCTAssertFalse(isGame(app(
			"Wallpaper Quest Game", category: "Games")))
	}

	func testMixedAndNonGameFilingVetoed() {
		for category in [
			"Games & Apps", "Games/Utilities", "Games & Entertainment",
			"Entertainment", "Utilities", "Photo & Video",
			"Productivity", "Social Networking", "Tweaks",
			"Emulators", "Apps", "Tools", "Other", "Modded",
			"Video", "Switch Ports",
		] {
			XCTAssertFalse(
				isGame(app("Star Racer Game", category: category)),
				"category \(category) must veto")
		}
	}

	func testCrossSourceIdentityVeto() {
		// Clean Games filing in one source, but another
		// copy of the same bundle+name says what it is.
		let clean = app(
			"Retro Player", id: "com.example.retro", category: "Games")
		let revealing = app(
			"Retro Player", id: "com.example.retro",
			description: "An emulator for classic consoles.",
			category: "Entertainment")
		let catalog = BuiltInSources.gamesCatalog(from: [
			ASRepository(id: "a", name: "A", apps: [clean]),
			ASRepository(id: "b", name: "B", apps: [revealing]),
		])
		XCTAssertTrue(catalog.apps.isEmpty)
	}

	// MARK: Cached catalog

	func testStaleCacheWithoutEvidenceRefused() {
		// Older cache shape: non-games forced under "games",
		// no classifier version or original evidence.
		let stale = """
		{"name":"Arcade Games","identifier":"wasm.builtin.arcade-games",
		 "apps":[{"name":"Delta","bundleIdentifier":"com.example.delta",
		          "iconURL":"https://example.com/i.png","category":"games",
		          "downloadURL":"https://example.com/a.ipa","version":"1.0"}]}
		"""
		XCTAssertNil(
			BuiltInSources.sanitizedCachedGamesCatalog(Data(stale.utf8)))
	}

	func testCurrentCacheRefilteredWithOriginalEvidence() throws {
		let version = BuiltInSources.gamesClassifierVersion
		let cached = """
		{"name":"Arcade Games","identifier":"wasm.builtin.arcade-games",
		 "wasmArcadeClassifierVersion":\(version),
		 "apps":[
		  {"name":"Star Racer","bundleIdentifier":"com.example.racer",
		   "iconURL":"https://example.com/i.png","category":"games",
		   "downloadURL":"https://example.com/a.ipa","version":"1.0",
		   "wasmOriginalCategory":"Racing","wasmFromGamesSource":false},
		  {"name":"Delta Emulator","bundleIdentifier":"com.example.delta",
		   "iconURL":"https://example.com/i.png","category":"games",
		   "downloadURL":"https://example.com/b.ipa","version":"1.0",
		   "wasmOriginalCategory":"Games","wasmFromGamesSource":true},
		  {"name":"Fit Level Up","bundleIdentifier":"com.example.fit",
		   "iconURL":"https://example.com/i.png","category":"games",
		   "downloadURL":"https://example.com/c.ipa","version":"1.0",
		   "wasmOriginalCategory":"Sports","wasmFromGamesSource":true}
		 ]}
		"""
		let catalog = try XCTUnwrap(
			BuiltInSources.sanitizedCachedGamesCatalog(Data(cached.utf8)))
		XCTAssertEqual(catalog.apps.map(\.currentName), ["Star Racer"])
	}
}
