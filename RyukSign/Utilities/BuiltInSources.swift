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
	/// Strictly games — no apps, emulators or tools (the
	/// same strict classifier rules as Home's Games to Try,
	/// with its hard veto). Synthesized locally from the
	/// already-loaded catalogs, deduped to the newest copy
	/// per game, and cached in SourceCache so it paints
	/// instantly like any other source.
	static let gamesIdentifier = "wasm.builtin.arcade-games"
	static let gamesName = "Arcade Games"
	static let gamesSourceURL = URL(string: "wasm-builtin://arcade-games")!
	static let gamesIconURL = URL(string: "https://raw.githubusercontent.com/MustafaMohammed12/WasmSign/main/.github/images/arcade-games.png")!
	private static let _gamesSeededKey = "wasm.builtin.arcade-games.seeded.v1"

	static func isGames(_ url: URL) -> Bool {
		url.absoluteString == gamesSourceURL.absoluteString
	}

	@MainActor
	private static func _seedGamesIfNeeded() {
		let defaults = UserDefaults.standard
		guard !defaults.bool(forKey: _gamesSeededKey) else { return }
		if Storage.shared.sourceExists(gamesIdentifier) {
			defaults.set(true, forKey: _gamesSeededKey)
			return
		}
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

	/// Builds the Arcade Games catalog from the user's loaded
	/// source catalogs (the aggregate itself excluded).
	/// Pure in-memory work over already-decoded catalogs —
	/// no network, no re-decode — and the result is written
	/// to SourceCache behind the publish for instant paint
	/// next launch. Returns an empty-apps catalog (never
	/// nil) when no games qualify yet, so the source still
	/// opens and fills in as sources load.
	static func gamesCatalog(from repositories: [ASRepository]) -> ASRepository {
		var best: [String: ASRepository.App] = [:]
		for repo in repositories where repo.id != gamesIdentifier {
			let fromGamesSource = _isGamesSource(repo)
			for app in repo.apps {
				guard app.iconURL != nil,
					  app.currentDownloadUrl != nil,
					  _isRealGame(app, fromGamesSource: fromGamesSource)
				else { continue }
				let key = app.id?.lowercased()
					?? "name:" + _normalizedName(app.currentName)
				if let existing = best[key] {
					if _isNewerCopy(app, than: existing) { best[key] = app }
				} else {
					best[key] = app
				}
			}
		}
		var games = Array(best.values)
		// Newest first, name tiebreak: deterministic order
		// regardless of source load order. Cap keeps the
		// catalog light even with huge game sources.
		games.sort {
			let a = $0.currentDate?.date ?? .distantPast
			let b = $1.currentDate?.date ?? .distantPast
			if a != b { return a > b }
			return $0.currentName.lowercased() < $1.currentName.lowercased()
		}
		if games.count > 2000 { games = Array(games.prefix(2000)) }
		// File every entry under Games in this source,
		// whatever genre its home source used.
		games = games.map { var copy = $0; copy.category = "games"; return copy }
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
		if !games.isEmpty, let data = _gamesCatalogData(games) {
			Task.detached(priority: .utility) {
				SourceCache.store(data, for: gamesSourceURL)
			}
		}
		return catalog
	}

	/// JSON form of the aggregate for SourceCache (the
	/// in-memory catalog above is authoritative; this only
	/// lets the next launch paint before sources refresh).
	private static func _gamesCatalogData(_ games: [ASRepository.App]) -> Data? {
		let iso = ISO8601DateFormatter()
		let apps: [[String: Any]] = games.compactMap { app in
			guard let icon = app.iconURL, let download = app.currentDownloadUrl
			else { return nil }
			var dict: [String: Any] = [
				"name": app.currentName,
				"iconURL": icon.absoluteString,
				"category": "games",
				"downloadURL": download.absoluteString,
			]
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
				dict["screenshotURLs"] = shots.map(\.absoluteString)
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
		guard !apps.isEmpty else { return nil }
		let catalog: [String: Any] = [
			"name": gamesName,
			"identifier": gamesIdentifier,
			"subtitle": "Every game from your sources",
			"description": "All the games from your sources in one place — games only, no apps, emulators or tools. Built into WasmSign and kept up to date automatically.",
			"iconURL": gamesIconURL.absoluteString,
			"apps": apps,
			"featuredApps": [String](),
			"news": [Any](),
		]
		return try? JSONSerialization.data(withJSONObject: catalog)
	}

	private static func _isGamesSource(_ repo: ASRepository) -> Bool {
		let text = [repo.name, repo.id, repo.subtitle].compactMap { $0 }
			.joined(separator: " ").lowercased()
		let words = Set(text.split { !$0.isLetter && !$0.isNumber }
			.map(String.init))
		if !words.isDisjoint(with: ["game", "games", "gaming", "gamez",
									 "gamehub", "gameshub"]) {
			return true
		}
		// Or most of its catalog filed under game categories.
		guard repo.apps.count >= 4 else { return false }
		let genres: Set<String> = [
			"action", "adventure", "arcade", "board", "card",
			"casino", "dice", "family", "music", "puzzle",
			"racing", "role playing", "role-playing", "rpg",
			"simulation", "sports", "strategy", "trivia", "word",
		]
		let filed = repo.apps.reduce(0) { count, app in
			let cat = (app.category ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			return count + ((cat.contains("game") || genres.contains(cat)) ? 1 : 0)
		}
		return filed * 2 >= repo.apps.count
	}

	/// Strict real-game test, mirroring Home's Games to Try
	/// classifier: explicit Games filing or an unambiguous
	/// game genre, ambiguous genres only with a game signal,
	/// uncategorized entries only from a games source, and a
	/// hard veto for emulators/tools/signers/stores whatever
	/// the source claims.
	private static func _isRealGame(
		_ app: ASRepository.App, fromGamesSource: Bool
	) -> Bool {
		let category = (app.category ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let name = app.currentName.lowercased()
		let text = name + " " + (app.subtitle ?? "").lowercased()
			+ " " + (app.localizedDescription ?? app.description ?? "").lowercased()
		func hasToken(_ haystack: String, _ tokens: [String]) -> Bool {
			let words = Set(haystack.split { !$0.isLetter && !$0.isNumber }
				.map(String.init))
			return tokens.contains { words.contains($0) }
		}
		let vetoNames: Set<String> = [
			"feather", "esign", "gbox", "scarlet", "altstore",
			"sidestore", "trollstore", "livecontainer", "utm",
			"dolphin", "ppsspp", "delta", "provenance",
			"retroarch", "folium", "manicemu", "ignited",
			"aethersx2", "playcover", "whisky", "ryujinx",
			"yuzu", "cemu", "xenia", "rpcs3", "pcsx2",
			"signulous", "appdb", "ipasigner", "zsign",
			"filza", "icleaner", "cercube", "uyouplus",
			"trybox", "wasmsign", "ryuksign",
		]
		if vetoNames.contains(_normalizedName(app.currentName)) { return false }
		if hasToken(name, ["emulator", "signer", "signing",
						   "sideload", "sideloading", "jailbreak",
						   "tweak", "tweaks", "injector",
						   "downloader", "installer", "certificate",
						   "certificates", "vpn", "cleaner",
						   "wallpaper", "wallpapers", "ringtone",
						   "ringtones", "keyboard", "launcher",
						   "gamepad", "controller"]) {
			return false
		}
		if text.contains("emulator for") || text.contains("sign apps")
			|| text.contains("sign ipa") || text.contains("sideload")
			|| text.contains("inject tweak")
			|| text.contains("install ipa") {
			return false
		}
		let nonGameCategories: Set<String> = [
			"utilities", "utility", "productivity", "social",
			"social networking", "finance", "business",
			"developer tools", "education", "reference",
			"photo & video", "photography", "health & fitness",
			"lifestyle", "news", "weather", "travel",
			"navigation", "books", "medical", "food & drink",
			"shopping", "entertainment", "tweaks", "emulators",
			"apps", "app", "tools", "other", "miscellaneous",
		]
		if nonGameCategories.contains(category) { return false }
		if category == "games" || category == "game"
			|| category.hasPrefix("games ") || category.hasPrefix("games&")
			|| category.hasPrefix("games/") {
			return true
		}
		let gameGenres: Set<String> = [
			"arcade", "puzzle", "racing", "role playing",
			"role-playing", "rpg", "strategy", "trivia",
			"casino", "dice", "simulation",
		]
		if gameGenres.contains(category) { return true }
		let ambiguousGenres: Set<String> = [
			"action", "adventure", "board", "card", "family",
			"music", "sports", "word",
		]
		if ambiguousGenres.contains(category) {
			return hasToken(text, ["game", "games",
								   "level", "levels", "quest",
								   "battle", "racing", "puzzle",
								   "multiplayer", "gameplay"])
		}
		// Uncategorized (or an unknown filing) only counts
		// when it lives in one of the user's games sources.
		return category.isEmpty && fromGamesSource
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
