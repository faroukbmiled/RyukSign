//
//  BuiltInSources.swift
//  RyukSign
//
//  Sources that ship with WasmSign itself. TryBox publishes its
//  IPA at a versioned URL but no AltStore source JSON, so the
//  catalog is synthesized here: seeded into Sources once on
//  launch (deleting it is respected — it is never re-added),
//  and update checks probe the official release URL pattern
//  for a newer version, so Library/Home update detection and
//  notifications work for it like any other source app.
//

import Foundation
import AltSourceKit

enum BuiltInSources {
	// MARK: - TryBox

	static let tryBoxIdentifier = "wasm.builtin.trybox"
	/// Not a fetchable catalog: SourcesViewModel intercepts
	/// this URL and answers with the synthesized catalog.
	static let tryBoxSourceURL = URL(string: "wasm-builtin://trybox")!
	static let tryBoxBundleID = "app.tv.trybox.ios"
	static let tryBoxBaselineVersion = "1.1.24"
	static let tryBoxIconURL = URL(string: "https://trybox.app/__l5e/assets-v1/fa96f25f-e648-498f-b4f6-cf44857e2518/trybox-logo.png")!

	// v2: the v1 flag could be set without the source ever
	// landing in Sources (set on a build where the seed did
	// not persist), which then blocked seeding forever and
	// left TryBox invisible. Re-seed once under the new key;
	// deleting it after that is respected as before.
	private static let _seededKey = "wasm.builtin.trybox.seeded.v2"
	private static let _latestVersionKey = "wasm.builtin.trybox.latestVersion"
	private static let _latestSizeKey = "wasm.builtin.trybox.latestSize"
	private static let _latestDateKey = "wasm.builtin.trybox.latestDate"
	private static let _lastProbeKey = "wasm.builtin.trybox.lastProbe"
	/// Probing is HEAD requests against the release CDN;
	/// once per six hours is plenty between manual refreshes
	/// (a pull-to-refresh / update check always probes).
	private static let _probeInterval: TimeInterval = 6 * 3600

	static func isTryBox(_ url: URL) -> Bool {
		url.absoluteString == tryBoxSourceURL.absoluteString
	}

	// MARK: - Arcade Games (aggregate)

	/// Built-in games-only source: every real game from all
	/// the user's own sources, gathered into one catalog.
	/// Strictly games — no apps, emulators or tools. Hard
	/// vetoes run before any inclusion rule, ambiguous or
	/// mixed/non-game filing is vetoed unless the headline
	/// itself explicitly says game, and the cached catalog
	/// is re-filtered through the same classifier (with its
	/// original evidence) before it may paint. Synthesized
	/// locally from the already-loaded catalogs, deduped to
	/// the newest copy per game.
	static let gamesIdentifier = "wasm.builtin.arcade-games"
	static let gamesName = "Arcade Games"
	static let gamesSourceURL = URL(string: "wasm-builtin://arcade-games")!
	/// Bundled artwork, never a remote/raw URL: the icon
	/// ships inside the app (Resources/ArcadeGames.png), so
	/// it cannot 404, go stale on a branch, or need network.
	/// Computed because the bundle container path changes
	/// across updates; the seeded source row is repaired to
	/// this URL on every launch (see _seedGamesIfNeeded).
	static var gamesIconURL: URL? {
		Bundle.main.url(forResource: "ArcadeGames", withExtension: "png")
	}
	/// Bump whenever the classifier changes: cached
	/// aggregates written by an older classifier are then
	/// refused at paint time instead of showing non-games
	/// until the rebuild lands.
	static let gamesClassifierVersion = 3
	private static let _gamesSeededKey = "wasm.builtin.arcade-games.seeded.v1"

	static func isGames(_ url: URL) -> Bool {
		url.absoluteString == gamesSourceURL.absoluteString
	}

	@MainActor
	private static func _seedGamesIfNeeded() {
		let defaults = UserDefaults.standard
		// Repair first, every launch: an already-seeded row
		// keeps whatever name/URL/icon the build that seeded
		// it wrote (stale raw icon URL, old container path).
		if Storage.shared.updateSource(
			identifier: gamesIdentifier,
			name: gamesName,
			url: gamesSourceURL,
			iconURL: gamesIconURL
		) {
			defaults.set(true, forKey: _gamesSeededKey)
			return
		}
		guard !defaults.bool(forKey: _gamesSeededKey) else { return }
		Storage.shared.addSource(
			gamesSourceURL,
			name: gamesName,
			identifier: gamesIdentifier,
			iconURL: gamesIconURL
		) { error in
			if error == nil, Storage.shared.sourceExists(gamesIdentifier) {
				defaults.set(true, forKey: _gamesSeededKey)
			}
		}
	}

	private struct _GamesEntry {
		var app: ASRepository.App
		var fromGamesSource: Bool
	}

	/// Builds the Arcade Games catalog from the user's loaded
	/// source catalogs (the aggregate itself excluded).
	/// Pure in-memory work over already-decoded catalogs —
	/// no network, no re-decode — and the result is written
	/// to SourceCache behind the publish for instant paint
	/// next launch, together with each entry's original
	/// category/source evidence so the cached copy can be
	/// re-filtered before painting. Returns an empty-apps
	/// catalog (never nil) when no games qualify yet, so the
	/// source still opens and fills in as sources load.
	static func gamesCatalog(from repositories: [ASRepository]) -> ASRepository {
		// Cross-source identity veto: if ANY copy of the
		// same bundle or same exact name reveals itself as an emulator/
		// tool/store (name, bundle ID, headline or
		// description), no cleaner-filed copy of it may
		// enter under a Games category elsewhere.
		var vetoedBundleIDs: Set<String> = []
		var vetoedNames: Set<String> = []
		for repo in repositories where repo.id != gamesIdentifier {
			for app in repo.apps where _hasHardIdentityVeto(app) {
				if let id = app.id?.lowercased(), !id.isEmpty {
					vetoedBundleIDs.insert(id)
				}
				vetoedNames.insert(_normalizedName(app.currentName))
			}
		}
		var best: [String: _GamesEntry] = [:]
		for repo in repositories where repo.id != gamesIdentifier {
			let fromGamesSource = _isGamesSource(repo)
			for app in repo.apps {
				let key = _gamesKey(app)
				guard !(app.id.map { vetoedBundleIDs.contains($0.lowercased()) } ?? false),
					  !vetoedNames.contains(_normalizedName(app.currentName)),
					  app.iconURL != nil,
					  app.currentDownloadUrl != nil,
					  // Identity veto already settled by
					  // the cross-source pre-pass above.
					  _isRealGame(app, fromGamesSource: fromGamesSource,
					              skipIdentityVeto: true)
				else { continue }
				if let existing = best[key] {
					// Newest copy wins for version/download, but
					// artwork merges across copies: the newest
					// listing often ships no banner/screenshots
					// while another source's copy has the game's
					// real picture — losing it left the hero on
					// a bare icon/letter.
					var winner = _isNewerCopy(app, than: existing.app)
						? app : existing.app
					let donor = _isNewerCopy(app, than: existing.app)
						? existing.app : app
					if winner.bannerURL == nil { winner.bannerURL = donor.bannerURL }
					// Union, not winner-or-donor: a winner
					// whose only "screenshots" are its icon
					// (or dead URLs) used to discard the
					// donor copy's real artwork entirely,
					// leaving the Arcade hero/poster with
					// nothing to show. Winner's shots lead,
					// donor's follow, deduped, capped.
					var shots = winner.currentScreenshotURLs
					for shot in donor.currentScreenshotURLs
					where !shots.contains(shot) {
						shots.append(shot)
						if shots.count >= 8 { break }
					}
					if shots != winner.currentScreenshotURLs {
						winner.screenshotURLs = shots
						winner.screenshots = nil
					}
					if winner.tintColor == nil { winner.tintColor = donor.tintColor }
					best[key] = _GamesEntry(
						app: winner,
						fromGamesSource: existing.fromGamesSource || fromGamesSource)
				} else {
					best[key] = _GamesEntry(app: app, fromGamesSource: fromGamesSource)
				}
			}
		}
		var entries = Array(best.values)
		// Newest first, name tiebreak: deterministic order
		// regardless of source load order. Cap keeps the
		// catalog light even with huge game sources.
		entries.sort {
			let a = $0.app.currentDate?.date ?? .distantPast
			let b = $1.app.currentDate?.date ?? .distantPast
			if a != b { return a > b }
			return $0.app.currentName.lowercased() < $1.app.currentName.lowercased()
		}
		if entries.count > 2000 { entries = Array(entries.prefix(2000)) }
		// File every entry under Games in this source,
		// whatever genre its home source used. The cache
		// keeps the original category as evidence (below).
		let games = entries.map { entry -> ASRepository.App in
			var copy = entry.app
			copy.category = "games"
			return copy
		}
		let catalog = ASRepository(
			id: gamesIdentifier,
			name: gamesName,
			subtitle: "Every game from your sources",
			description: "All the games from your sources in one place — games only, no apps, emulators or tools. Built into WasmSign and kept up to date automatically.",
			iconURL: gamesIconURL,
			apps: games,
			featuredApps: [],
			news: []
		)
		// Store even when empty: skipping the write left
		// the previous games painting from cache after
		// their sources were removed.
		if let data = _gamesCatalogData(entries) {
			Task.detached(priority: .utility) {
				SourceCache.store(data, for: gamesSourceURL)
			}
		}
		return catalog
	}

	/// The only way a cached Arcade catalog may paint:
	/// it must carry the current classifier version and
	/// per-entry original evidence, and every entry must
	/// pass the current classifier again with that
	/// evidence. Anything else (older cache, forced
	/// "games" category with no evidence, tampered rows)
	/// returns nil and the source waits for the rebuild —
	/// non-games never paint from cache.
	static func sanitizedCachedGamesCatalog(_ data: Data) -> ASRepository? {
		guard let object = try? JSONSerialization.jsonObject(with: data),
			  let root = object as? [String: Any],
			  root["identifier"] as? String == gamesIdentifier,
			  root["wasmArcadeClassifierVersion"] as? Int == gamesClassifierVersion,
			  let rawApps = root["apps"] as? [[String: Any]]
		else { return nil }
		if rawApps.isEmpty {
			return ASRepository(
				id: gamesIdentifier, name: gamesName,
				subtitle: "Every game from your sources",
				iconURL: gamesIconURL, apps: [],
				featuredApps: [], news: []
			)
		}
		guard let decoded = try? JSONDecoder().decode(ASRepository.self, from: data),
			  decoded.apps.count == rawApps.count
		else { return nil }
		var vetoedBundleIDs: Set<String> = []
		var vetoedNames: Set<String> = []
		for app in decoded.apps where _hasHardIdentityVeto(app) {
			if let id = app.id?.lowercased(), !id.isEmpty {
				vetoedBundleIDs.insert(id)
			}
			vetoedNames.insert(_normalizedName(app.currentName))
		}
		var seen: Set<String> = []
		var games: [ASRepository.App] = []
		for (app, raw) in zip(decoded.apps, rawApps) {
			guard let fromGamesSource = raw["wasmFromGamesSource"] as? Bool,
				  raw.keys.contains("wasmOriginalCategory")
			else { continue }
			var evidence = app
			evidence.category = raw["wasmOriginalCategory"] as? String
			guard app.iconURL != nil, app.currentDownloadUrl != nil,
				  !(app.id.map { vetoedBundleIDs.contains($0.lowercased()) } ?? false),
				  !vetoedNames.contains(_normalizedName(app.currentName)),
				  isRealGame(evidence, fromGamesSource: fromGamesSource)
			else { continue }
			guard seen.insert(_gamesKey(app)).inserted else { continue }
			var copy = app
			copy.category = "games"
			games.append(copy)
			if games.count >= 2000 { break }
		}
		return ASRepository(
			id: gamesIdentifier,
			name: gamesName,
			subtitle: "Every game from your sources",
			description: "All the games from your sources in one place — games only, no apps, emulators or tools. Built into WasmSign and kept up to date automatically.",
			iconURL: gamesIconURL,
			apps: games,
			featuredApps: [],
			news: []
		)
	}

	/// JSON form of the aggregate for SourceCache (the
	/// in-memory catalog above is authoritative; this only
	/// lets the next launch paint before sources refresh,
	/// after sanitizedCachedGamesCatalog re-filters it).
	/// No iconURL is stored: the bundled icon's absolute
	/// path goes stale across updates and is re-attached
	/// from the current bundle at paint time.
	private static func _gamesCatalogData(_ entries: [_GamesEntry]) -> Data? {
		let iso = ISO8601DateFormatter()
		let apps: [[String: Any]] = entries.compactMap { entry in
			let app = entry.app
			guard let icon = app.iconURL, let download = app.currentDownloadUrl
			else { return nil }
			var dict: [String: Any] = [
				"name": app.currentName,
				"iconURL": icon.absoluteString,
				"category": "games",
				"downloadURL": download.absoluteString,
				"wasmFromGamesSource": entry.fromGamesSource,
			]
			// NSNull when uncategorized, so "no evidence
			// stored" stays distinguishable from "evidence
			// was an empty category".
			dict["wasmOriginalCategory"] = app.category ?? NSNull()
			if let id = app.id { dict["bundleIdentifier"] = id }
			if let developer = app.developer { dict["developerName"] = developer }
			if let subtitle = app.subtitle { dict["subtitle"] = subtitle }
			if let description = app.localizedDescription ?? app.description {
				dict["localizedDescription"] = description
			}
			if let version = app.currentVersion { dict["version"] = version }
			if let date = app.currentDate?.date {
				dict["versionDate"] = iso.string(from: date)
			}
			if let size = app.size ?? app.currentAppVersion?.size.map(Int64.init) {
				dict["size"] = size
			}
			if let banner = app.bannerURL { dict["bannerURL"] = banner.absoluteString }
			let shots = app.currentScreenshotURLs
			if !shots.isEmpty {
				dict["screenshotURLs"] = Array(shots.prefix(6)).map(\.absoluteString)
			}
			if let versions = app.versions, !versions.isEmpty {
				dict["versions"] = versions.compactMap { version -> [String: Any]? in
					guard let url = version.downloadURL else { return nil }
					var entry: [String: Any] = [
						"version": version.version,
						"downloadURL": url.absoluteString,
					]
					if let build = version.build { entry["buildVersion"] = build }
					if let date = version.date?.date {
						entry["date"] = iso.string(from: date)
					}
					if let size = version.size { entry["size"] = size }
					if let notes = version.localizedDescription {
						entry["localizedDescription"] = notes
					}
					return entry
				}
			}
			return dict
		}
		let catalog: [String: Any] = [
			"name": gamesName,
			"identifier": gamesIdentifier,
			"subtitle": "Every game from your sources",
			"description": "All the games from your sources in one place — games only, no apps, emulators or tools. Built into WasmSign and kept up to date automatically.",
			"wasmArcadeClassifierVersion": gamesClassifierVersion,
			"apps": apps,
			"featuredApps": [String](),
			"news": [Any](),
		]
		return try? JSONSerialization.data(withJSONObject: catalog)
	}

	private static func _tokens(_ text: String) -> [String] {
		text.lowercased()
			.split { !$0.isLetter && !$0.isNumber }
			.map(String.init)
	}

	/// Name/bundle cores with variant dressing stripped,
	/// every stage kept: "Feather Pro", "ESign++",
	/// "AltStore PAL" (stages altstorepal -> altstore ->
	/// alt; checking only the final stage would miss the
	/// vetoed altstore), "UTM SE", "LiveContainer2",
	/// "PPSSPP Gold" and "FeatherSign" all reduce to the
	/// vetoed tool at some stage, while a real game like
	/// "Delta Force" (deltaforce) never does.
	private static func _coreCandidates(_ tokens: [String]) -> [String] {
		var candidates = [tokens.joined()]
		var parts = tokens.filter { $0 != "the" }
		let suffixes = [
			"emulator", "emulators", "emulation", "sideloading",
			"signing", "signer", "premium", "unlocked",
			"official", "mobile", "plus", "pro", "lite",
			"gold", "vip", "beta", "pal", "app", "ios",
			"emu", "os", "se", "sign", "store", "edition",
			"hd", "max", "ultra", "project", "team", "llc",
			"inc", "virtual", "machine", "machines",
		]
		let prefixes: Set<String> = [
			"new", "best", "free", "latest", "updated",
			"official", "emulator", "emu", "download",
		]
		while let first = parts.first, prefixes.contains(first),
			  parts.count > 1 {
			parts.removeFirst()
		}
		while let last = parts.last, suffixes.contains(last), parts.count > 1 {
			parts.removeLast()
		}
		var core = parts.joined()
		candidates.append(core)
		while let last = core.last, last.isNumber { core.removeLast() }
		candidates.append(core)
		var stripped = true
		while stripped {
			stripped = false
			for prefix in prefixes where core.count > prefix.count
				&& core.hasPrefix(prefix) {
				core = String(core.dropFirst(prefix.count))
				candidates.append(core)
				stripped = true
				break
			}
			if stripped { continue }
			for suffix in suffixes where core.count > suffix.count
				&& core.hasSuffix(suffix) {
				core = String(core.dropLast(suffix.count))
				while let last = core.last, last.isNumber {
					core.removeLast()
				}
				candidates.append(core)
				stripped = true
				break
			}
		}
		return candidates
	}

	private static func _isGamesSource(_ repo: ASRepository) -> Bool {
		let text = [repo.name, repo.id, repo.subtitle, repo.description].compactMap { $0 }
			.joined(separator: " ")
		let words = Set(_tokens(text))
		// A "games" source that also advertises apps/tools/
		// emulators/tweaks is a mixed store, not a games
		// source: its uncategorized entries get no trust.
		let mixed = !words.isDisjoint(with: [
			"app", "apps", "tool", "tools", "emulator",
			"emulators", "tweak", "tweaks", "utility",
			"utilities", "signing", "sideload",
		])
		if mixed { return false }
		let nameSaysGames = !words.isDisjoint(with: [
			"game", "games", "gaming", "gamez", "gamehub", "gameshub",
		])
		guard repo.apps.count >= 4 else { return nameSaysGames }
		var filed = 0
		var nonGameFiled = 0
		for app in repo.apps {
			switch _categoryVerdict(app.category) {
			case .explicitGame: filed += 1
			case .nonGame: nonGameFiled += 1
			case .ambiguous, .uncategorized: break
			}
		}
		// Strict majority filed as explicit games/genres.
		// (Counting Music/Family/Sports/Card — ordinary app
		// categories — or any category merely containing
		// "game" like "Games & Apps" made mixed sources
		// into "games sources" and admitted their apps.)
		if filed * 2 > repo.apps.count { return true }
		// Name alone is trusted only when the catalog does
		// not contradict it with mostly non-game filing.
		return nameSaysGames && nonGameFiled * 2 <= repo.apps.count
	}

	private enum _CategoryVerdict {
		case explicitGame, ambiguous, nonGame, uncategorized
	}

	/// Category filing, token by token. Any token that is
	/// not a game word, an unambiguous game genre, an
	/// ambiguous genre, or a harmless modifier makes the
	/// filing non-game/mixed/unknown — "Games & Apps",
	/// "Games/Utilities", "Entertainment", "Photo & Video"
	/// all veto, however the source spells them.
	private static func _categoryVerdict(_ category: String?) -> _CategoryVerdict {
		let tokens = _tokens(category ?? "")
		if tokens.isEmpty { return .uncategorized }
		let modifiers: Set<String> = [
			"game", "games", "video", "modded", "hacked",
			"switch", "port", "ports", "ios", "mobile",
			"premium", "unlocked", "free", "offline",
			"online", "multiplayer", "and",
		]
		// Unambiguous App Store game genres (role+playing
		// only together, handled below).
		let genres: Set<String> = [
			"arcade", "puzzle", "racing", "rpg", "strategy",
			"trivia", "casino", "dice", "simulation",
		]
		// Also plain app categories: never enough alone.
		let ambiguous: Set<String> = [
			"action", "adventure", "board", "card", "family",
			"music", "sports", "word",
		]
		var hasGenre = false
		var hasAmbiguous = false
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			if token == "role", index + 1 < tokens.count,
			   tokens[index + 1] == "playing" {
				hasGenre = true
				index += 2
				continue
			}
			if modifiers.contains(token) {
				// Explicit "game(s)" is decided after the
				// loop, once mixed tokens have vetoed.
			} else if genres.contains(token) {
				hasGenre = true
			} else if ambiguous.contains(token) {
				hasAmbiguous = true
			} else {
				return .nonGame
			}
			index += 1
		}
		if tokens.contains("game") || tokens.contains("games") || hasGenre {
			return .explicitGame
		}
		if hasAmbiguous { return .ambiguous }
		// Only modifiers ("Modded", "Video", "Switch Ports"
		// with no game word/genre): not evidence of a game.
		return .nonGame
	}

	private static let _vetoCores: Set<String> = [
		// Signers / sideloaders / containers / jailbreak.
		"feather", "esign", "gbox", "scarlet", "altstore",
		"sidestore", "trollstore", "livecontainer", "utm",
		"signulous", "appdb", "ipasigner", "zsign",
		"filza", "icleaner", "cercube", "uyouplus",
		"trybox", "wasmsign", "ryuksign", "cydia", "sileo",
		"zebra", "installer5", "dopamine", "palera1n",
		"unc0ver", "checkra1n", "taurine", "odyssey",
		"chimera", "electra", "h3lix", "phoenix", "yalu",
		"pangu", "taig", "evasi0n", "redsn0w", "snowbreeze",
		"limera1n", "greenpois0n", "absinthe", "ish",
		"ashell", "parallels", "vmware", "virtualbox",
		"qemu", "bochs", "crossover",
		// Emulators / frontends / compatibility layers.
		"dolphin", "ppsspp", "delta", "provenance",
		"retroarch", "folium", "manicemu", "ignited",
		"aethersx2", "nethersx2", "damonps2", "playcover",
		"whisky", "ryujinx", "yuzu", "sudachi", "eden",
		"suyu", "skyline", "eggns", "cemu", "xenia",
		"rpcs3", "pcsx2", "citra", "lime3ds", "azahar",
		"vita3k", "xemu", "cxbx", "mame", "epsxe",
		"fpse", "drastic", "melonds", "desmume", "mgba",
		"myboy", "pizzaboy", "lemuroid", "snes9x", "bsnes",
		"higan", "ares", "sameboy", "gambatte",
		"visualboyadvance", "vbam", "gba4ios", "nds4ios",
		"inds", "igba", "happychick", "johngbac",
		// Third-party stores / IPA libraries.
		"happymod", "tutuapp", "pandahelper", "appvalley",
		"tweakbox", "appstore", "playstore", "flekstore",
		"khoindvn", "applejr", "ioshaven", "appcake",
		"vshare", "kuaiyong", "tongbu", "pphelper",
		"xyhelper", "buildstore",
		// Ordinary apps repeatedly misfiled as games
		// (variant dressing strips to these cores).
		"youtube", "spotify", "instagram", "tiktok",
		"whatsapp", "telegram", "snapchat", "facebook",
		"messenger", "threads", "discord", "twitch",
		"netflix", "hulu", "capcut", "picsart",
		"lightroom", "photoshop", "canva", "locket",
		"bereal", "duolingo",
	]
	private static let _vetoHeadlineTokens: Set<String> = [
		"emulator", "emulators", "emulation", "emulate",
		"emulates", "frontend", "hypervisor", "bios",
		"signer", "signing", "sideload", "sideloading",
		"sideloader", "jailbreak", "jailbroken", "tweak",
		"tweaks", "injector", "injection", "downloader",
		"installer", "uninstaller", "extractor", "archiver",
		"certificate", "certificates", "ipa", "ipas", "vpn",
		"cleaner", "booster", "optimizer", "optimiser",
		"converter", "browser", "terminal", "ssh",
		"wallpaper", "wallpapers", "ringtone", "ringtones",
		"keyboard", "launcher", "gamepad", "controller",
		"rom", "roms", "streaming", "messenger",
		"cheat", "cheats",
	]
	private static let _vetoPhrases: [String] = [
		"emulator for", "is an emulator", "an emulator",
		"emulator that", "emulate ", "play roms",
		"sign apps", "sign ipa", "signing apps", "sideload",
		"inject tweak", "inject dylib", "install ipa",
		"install apps", "app store alternative",
		"alternative app store", "third party app store",
		"third-party app store", "signing certificate",
		"certificate service", "jailbreak tweak",
		"package manager", "download ipa", "ipa downloader",
		"ipa store", "tweak store", "virtual machine",
		"virtual machines", "run windows", "run linux",
		"run android", "operating system",
		"desktop environment", "multi-system",
		"multi system", "retro frontend", "save states",
		"load rom", "rom files", "game booster",
		"game launcher", "game store", "mod menu",
		"file manager", "download manager",
		"package manager", "app manager", "video player",
		"music player", "media player", "photo editor",
		"video editor", "watch movies", "movies and tv",
		"social media", "messaging app", "ipa library",
		"signing service", "emulation frontend",
	]

	/// Any stripping stage: checking only the final core
	/// would miss veto names that themselves end in a
	/// stripped suffix (ManicEmu, UYouPlus, TutuApp,
	/// AltStore PAL -> alt).
	private static func _isVetoName(_ tokens: [String]) -> Bool {
		_coreCandidates(tokens).contains { _vetoCores.contains($0) }
	}

	/// Strict real-game test. Order matters: hard vetoes
	/// first (known emulator/tool/store variants, tool
	/// words in the headline, tool phrases in the
	/// description, mixed/non-game filing), then inclusion
	/// only on explicit evidence:
	/// - explicit Games filing or unambiguous game genre;
	/// - ambiguous genre (Action/Music/Sports/…) ONLY when
	///   the headline itself explicitly says game/games/
	///   gameplay or a genre word — weak signals like
	///   level/battle/quest/multiplayer/racing/puzzle in a
	///   tagline are not game evidence;
	/// - uncategorized ONLY from a games source AND with
	///   that same explicit headline evidence.
	/// Everything else is out. Internal (not private) so
	/// the classifier tests can pin these examples.
	/// Bundle + name: same-bundle modded variants with
	/// different names are different entries in their
	/// sources and both belong here; bundle alone
	/// collapsed them into one.
	private static func _gamesKey(_ app: ASRepository.App) -> String {
		(app.id?.lowercased() ?? "name:")
			+ "|" + _normalizedName(app.currentName)
	}

	/// Identity hard veto, independent of filing: known
	/// emulator/tool/store variants in the name or any
	/// bundle-ID component, tool words in the headline,
	/// or tool phrases in the description.
	private static func _hasHardIdentityVeto(_ app: ASRepository.App) -> Bool {
		if _isVetoName(_tokens(app.currentName)) { return true }
		if let id = app.id {
			for component in _tokens(id) where _isVetoName([component]) {
				return true
			}
		}
		if let developer = app.developer,
		   _isVetoName(_tokens(developer)) {
			return true
		}
		let headline = app.currentName + " " + (app.subtitle ?? "")
		if !Set(_tokens(headline)).isDisjoint(with: _vetoHeadlineTokens) {
			return true
		}
		let descriptions = [
			app.localizedDescription, app.description,
			app.versionDescription,
			app.currentAppVersion?.localizedDescription,
		].compactMap { $0 }.joined(separator: " ")
		let text = (headline + " " + descriptions).lowercased()
		// A description that names emulation/sideloading/
		// jailbreaking at all is not a game, whatever the
		// filing says — purity over recall.
		let descriptionTokens = Set(_tokens(descriptions))
		if !descriptionTokens.isDisjoint(with: [
			"emulator", "emulators", "emulation", "emulate",
			"emulates", "sideloading", "sideloader",
			"jailbreak", "jailbroken", "injector",
		]) {
			return true
		}
		return _vetoPhrases.contains { text.contains($0) }
	}

	static func isRealGame(
		_ app: ASRepository.App, fromGamesSource: Bool
	) -> Bool {
		_isRealGame(app, fromGamesSource: fromGamesSource,
		            skipIdentityVeto: false)
	}

	private static func _isRealGame(
		_ app: ASRepository.App, fromGamesSource: Bool,
		skipIdentityVeto: Bool
	) -> Bool {
		if !skipIdentityVeto, _hasHardIdentityVeto(app) { return false }
		let headlineTokens = Set(_tokens(
			app.currentName + " " + (app.subtitle ?? "")))
		let strongHeadline = !headlineTokens.isDisjoint(with: [
			"game", "games", "gameplay", "rpg", "arcade",
			"shooter", "platformer", "roguelike",
		])
		switch _categoryVerdict(app.category) {
		case .explicitGame:
			return true
		case .ambiguous:
			return strongHeadline
		case .uncategorized:
			return fromGamesSource && strongHeadline
		case .nonGame:
			return false
		}
	}

	private static func _normalizedName(_ name: String) -> String {
		var s = name.lowercased()
		for sep in ["_v", "-v", " v", "_", "-"] {
			if let r = s.range(of: sep) {
				let tail = s[r.upperBound...]
				if tail.first?.isNumber == true {
					s = String(s[..<r.lowerBound]); break
				}
			}
		}
		return s.filter { $0.isLetter || $0.isNumber }
	}

	/// Newest copy wins: higher version, then newer date,
	/// then the copy carrying screenshots.
	private static func _isNewerCopy(
		_ app: ASRepository.App, than existing: ASRepository.App
	) -> Bool {
		let a = app.currentVersion ?? ""
		let b = existing.currentVersion ?? ""
		if a != b { return _isNewer(a, than: b) }
		let dateA = app.currentDate?.date ?? .distantPast
		let dateB = existing.currentDate?.date ?? .distantPast
		if dateA != dateB { return dateA > dateB }
		return app.firstScreenshotURL != nil
			&& existing.firstScreenshotURL == nil
	}

	static func downloadURL(version: String) -> URL {
		URL(string: "https://assets.trybox.app/releases/trybox-ios-\(version).ipa")!
	}

	/// Adds the TryBox source the first time this build runs.
	/// The seeded flag is set even if the user later deletes
	/// the source, so deletion sticks.
	@MainActor
	static func seedIfNeeded() {
		_seedGamesIfNeeded()
		let defaults = UserDefaults.standard
		guard !defaults.bool(forKey: _seededKey) else { return }
		if Storage.shared.sourceExists(tryBoxIdentifier) {
			defaults.set(true, forKey: _seededKey)
			return
		}
		Storage.shared.addSource(
			tryBoxSourceURL,
			name: "TryBox",
			identifier: tryBoxIdentifier,
			iconURL: tryBoxIconURL
		) { error in
			// Only mark seeded once the source is actually
			// stored and fetchable — a "successful" save that
			// did not persist must retry on the next launch
			// instead of hiding TryBox forever.
			if error == nil, Storage.shared.sourceExists(tryBoxIdentifier) {
				defaults.set(true, forKey: _seededKey)
			}
		}
	}

	// MARK: - Catalog

	private struct _Release {
		var version: String
		var size: Int64?
		var date: Date?
	}

	private static var _knownRelease: _Release {
		let defaults = UserDefaults.standard
		let version = defaults.string(forKey: _latestVersionKey) ?? tryBoxBaselineVersion
		let size = defaults.object(forKey: _latestSizeKey) as? Int64
		let stamp = defaults.object(forKey: _latestDateKey) as? Double
		return _Release(
			version: _isNewer(version, than: tryBoxBaselineVersion) ? version : tryBoxBaselineVersion,
			size: size,
			date: stamp.map { Date(timeIntervalSince1970: $0) }
		)
	}

	/// The synthesized TryBox catalog. Probes for a newer
	/// release when forced (pull-to-refresh, update check)
	/// or when the last probe is over six hours old; the
	/// result is written into SourceCache so the source
	/// paints instantly and Source Health sees a real fetch.
	static func tryBoxCatalog(forceProbe: Bool) async -> ASRepository? {
		var release = _knownRelease
		let defaults = UserDefaults.standard
		let lastProbe = (defaults.object(forKey: _lastProbeKey) as? Double)
			.map { Date(timeIntervalSince1970: $0) }
		let probeDue = forceProbe
			|| lastProbe.map { Date().timeIntervalSince($0) > _probeInterval } ?? true
		if probeDue, let probed = await _probe(after: release) {
			release = probed
			defaults.set(Date().timeIntervalSince1970, forKey: _lastProbeKey)
			defaults.set(release.version, forKey: _latestVersionKey)
			if let size = release.size {
				defaults.set(size, forKey: _latestSizeKey)
			}
			if let date = release.date {
				defaults.set(date.timeIntervalSince1970, forKey: _latestDateKey)
			}
		}
		guard let data = _catalogData(release),
			  let repository = try? JSONDecoder().decode(ASRepository.self, from: data)
		else { return nil }
		Task.detached(priority: .utility) {
			SourceCache.store(data, for: tryBoxSourceURL)
		}
		return repository
	}

	private static func _catalogData(_ release: _Release) -> Data? {
		// 2026-12-29, the day v1.1.24 shipped; replaced by the
		// real Last-Modified as soon as a probe answers.
		let date = release.date ?? Date(timeIntervalSince1970: 1_798_502_400)
		let iso = ISO8601DateFormatter().string(from: date)
		var version: [String: Any] = [
			"version": release.version,
			"date": iso,
			"downloadURL": downloadURL(version: release.version).absoluteString,
			"minOSVersion": "17.0"
		]
		var app: [String: Any] = [
			"name": "TryBox",
			"bundleIdentifier": tryBoxBundleID,
			"developerName": "TryBox",
			"subtitle": "Movies and TV",
			"localizedDescription": "TryBox is a fast, clean way to watch movies and TV shows on your iPhone or iPad in 4K, with zero ads. Currently in private beta (invite-only).",
			"iconURL": tryBoxIconURL.absoluteString,
			"category": "entertainment",
			"version": release.version,
			"versionDate": iso,
			"downloadURL": downloadURL(version: release.version).absoluteString
		]
		if let size = release.size, size > 0 {
			version["size"] = size
			app["size"] = size
		}
		app["versions"] = [version]
		let catalog: [String: Any] = [
			"name": "TryBox",
			"identifier": tryBoxIdentifier,
			"subtitle": "Built into WasmSign",
			"description": "Official TryBox releases, built into WasmSign. Updates are checked automatically.",
			"website": "https://trybox.app/",
			"iconURL": tryBoxIconURL.absoluteString,
			"apps": [app],
			"featuredApps": [tryBoxBundleID],
			"news": []
		]
		return try? JSONSerialization.data(withJSONObject: catalog)
	}

	// MARK: - Update probe

	/// HEAD-probes the release URL pattern for versions newer
	/// than the known one (next patches, next minor, next
	/// major) plus the known version itself for size/date.
	/// Returns nil when the network gave no usable answer at
	/// all, so the caller keeps the known release and retries
	/// on the next due probe instead of stamping a failure.
	private static func _probe(after known: _Release) async -> _Release? {
		let candidates = _candidateVersions(after: known.version)
		let versions = [known.version] + candidates
		var found: [_Release] = []
		var answered = false
		await withTaskGroup(of: (answered: Bool, release: _Release?).self) { group in
			for version in versions {
				group.addTask { await _head(version) }
			}
			for await result in group {
				if result.answered { answered = true }
				if let release = result.release { found.append(release) }
			}
		}
		guard answered else { return nil }
		// Highest existing version wins; the known release is
		// the floor even if its own HEAD 404s (pulled build).
		let best = found.max { _isNewer($1.version, than: $0.version) }
		guard let best, _isNewer(best.version, than: known.version) else {
			if let current = found.first(where: { $0.version == known.version }) {
				return _Release(
					version: known.version,
					size: current.size ?? known.size,
					date: current.date ?? known.date
				)
			}
			return known
		}
		return best
	}

	private static func _candidateVersions(after version: String) -> [String] {
		let parts = _components(version)
		guard parts.count >= 3 else { return [] }
		let (major, minor, patch) = (parts[0], parts[1], parts[2])
		var candidates = (1...12).map { "\(major).\(minor).\(patch + $0)" }
		candidates += (0...3).map { "\(major).\(minor + 1).\($0)" }
		candidates.append("\(major).\(minor + 2).0")
		candidates.append("\(major + 1).0.0")
		return candidates
	}

	private static func _head(_ version: String) async -> (answered: Bool, release: _Release?) {
		var request = URLRequest(url: downloadURL(version: version))
		request.httpMethod = "HEAD"
		request.timeoutInterval = 10
		guard let (_, response) = try? await URLSession.shared.data(for: request),
			  let http = response as? HTTPURLResponse
		else { return (false, nil) }
		guard (200..<300).contains(http.statusCode) else { return (true, nil) }
		let size = http.expectedContentLength > 0
			? http.expectedContentLength
			: (http.value(forHTTPHeaderField: "Content-Length")).flatMap(Int64.init)
		let date = (http.value(forHTTPHeaderField: "Last-Modified"))
			.flatMap { _httpDateFormatter.date(from: $0) }
		return (true, _Release(version: version, size: size, date: date))
	}

	private static let _httpDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
		return formatter
	}()

	// MARK: - Version compare

	private static func _components(_ version: String) -> [Int] {
		version.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
	}

	private static func _isNewer(_ lhs: String, than rhs: String) -> Bool {
		let a = _components(lhs)
		let b = _components(rhs)
		for index in 0..<max(a.count, b.count) {
			let x = index < a.count ? a[index] : 0
			let y = index < b.count ? b[index] : 0
			if x != y { return x > y }
		}
		return false
	}
}
