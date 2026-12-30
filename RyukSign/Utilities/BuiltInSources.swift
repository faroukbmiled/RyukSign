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

	static func downloadURL(version: String) -> URL {
		URL(string: "https://assets.trybox.app/releases/trybox-ios-\(version).ipa")!
	}

	/// Adds the TryBox source the first time this build runs.
	/// The seeded flag is set even if the user later deletes
	/// the source, so deletion sticks.
	@MainActor
	static func seedIfNeeded() {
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
