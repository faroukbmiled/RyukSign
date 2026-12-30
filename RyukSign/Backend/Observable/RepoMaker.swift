//
//  RepoMaker.swift
//  RyukSign
//
//  Repo Maker: build your own AltStore-compatible source
//  (repository) JSON on-device. Drafts live locally in
//  Application Support; nothing is uploaded anywhere —
//  the finished JSON is exported/shared by the user and
//  hosted wherever they like (GitHub, a gist, any static
//  host), then added back as a normal source.
//

import Foundation
import AltSourceKit

// MARK: - Draft model

struct RepoVersionEntry: Codable, Hashable, Identifiable {
	var id = UUID()
	var version = ""
	var buildVersion = ""
	var date = Date()
	var localizedDescription = ""
	var downloadURL = ""
	/// Bytes; 0 = unknown (omitted from the JSON).
	var size: Int64 = 0
	var minOSVersion = ""
}

struct RepoAppEntry: Codable, Hashable, Identifiable {
	var id = UUID()
	var name = ""
	var bundleIdentifier = ""
	var developerName = ""
	var subtitle = ""
	var localizedDescription = ""
	var iconURL = ""
	/// Hex without "#", e.g. "C96FAD". Empty = unset.
	var tintColor = ""
	var category = "utilities"
	var beta = false
	var screenshotURLs: [String] = []
	var versions: [RepoVersionEntry] = [RepoVersionEntry()]

	var latestVersion: RepoVersionEntry? { versions.first }
}

struct RepoNewsEntry: Codable, Hashable, Identifiable {
	var id = UUID()
	var identifier = ""
	var title = ""
	var caption = ""
	var tintColor = ""
	var imageURL = ""
	var url = ""
	/// Bundle ID of a related app in this repo, if any.
	var appID = ""
	var date = Date()
	var notify = false
	var pinned = false
}

struct RepoDraft: Codable, Hashable, Identifiable {
	var id = UUID()
	var name = ""
	var identifier = ""
	var subtitle = ""
	var description = ""
	var iconURL = ""
	var headerURL = ""
	var website = ""
	var tintColor = ""
	/// Where the exported JSON will be hosted. Written into
	/// the JSON and used for the add-source links.
	var sourceURL = ""
	var patreonURL = ""
	var apps: [RepoAppEntry] = []
	var news: [RepoNewsEntry] = []
	/// Bundle IDs shown as featured, in order.
	var featuredApps: [String] = []
	/// Emit an empty `appPermissions` block per app; some
	/// strict clients refuse apps without one.
	var includePermissions = true
	var createdAt = Date()
	var updatedAt = Date()

	var totalSize: Int64 {
		apps.reduce(0) { $0 + ($1.latestVersion?.size ?? 0) }
	}
}

// MARK: - Validation

struct RepoIssue: Identifiable, Hashable {
	enum Severity: Int, Comparable {
		case error, warning
		static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
	}

	let severity: Severity
	let message: String
	var id: String { "\(severity.rawValue)|\(message)" }
}

// MARK: - Store

final class RepoMakerStore: ObservableObject {
	static let shared = RepoMakerStore()

	@Published private(set) var drafts: [RepoDraft] = []

	private static let _directory = URL.applicationSupportDirectory
		.appendingPathComponent("WasmSign", isDirectory: true)
		.appendingPathComponent("RepoMaker", isDirectory: true)
	private static var _file: URL { _directory.appendingPathComponent("drafts.json") }

	private var _saveWork: DispatchWorkItem?

	private init() {
		if let data = try? Data(contentsOf: Self._file),
		   let decoded = try? JSONDecoder().decode([RepoDraft].self, from: data) {
			drafts = decoded.sorted { $0.updatedAt > $1.updatedAt }
		}
	}

	@discardableResult
	func add(_ draft: RepoDraft) -> RepoDraft {
		drafts.insert(draft, at: 0)
		_scheduleSave()
		return draft
	}

	func update(_ draft: RepoDraft) {
		guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
		var copy = draft
		copy.updatedAt = Date()
		drafts[index] = copy
		_scheduleSave()
	}

	func remove(_ draft: RepoDraft) {
		drafts.removeAll { $0.id == draft.id }
		_scheduleSave()
	}

	@discardableResult
	func duplicate(_ draft: RepoDraft) -> RepoDraft {
		var copy = draft
		copy.id = UUID()
		copy.name = draft.name.isEmpty
			? String.localized("Untitled Repo")
			: String.localized("%@ Copy", arguments: draft.name)
		copy.createdAt = Date()
		copy.updatedAt = Date()
		// Fresh IDs so the copy edits independently.
		copy.apps = draft.apps.map { app in
			var appCopy = app
			appCopy.id = UUID()
			appCopy.versions = appCopy.versions.map { var v = $0; v.id = UUID(); return v }
			return appCopy
		}
		copy.news = draft.news.map { var n = $0; n.id = UUID(); return n }
		return add(copy)
	}

	private func _scheduleSave() {
		_saveWork?.cancel()
		let snapshot = drafts
		let work = DispatchWorkItem {
			guard let data = try? JSONEncoder().encode(snapshot) else { return }
			try? FileManager.default.createDirectory(
				at: Self._directory, withIntermediateDirectories: true)
			try? data.write(to: Self._file, options: .atomic)
		}
		_saveWork = work
		DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
	}
}

// MARK: - JSON building

enum RepoMaker {
	static let categories = [
		"utilities", "games", "entertainment", "social", "productivity",
		"photo-video", "music", "developer", "education", "finance",
		"health", "lifestyle", "news", "shopping", "sports", "travel", "other"
	]

	private static let _iso: ISO8601DateFormatter = {
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withInternetDateTime]
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		return formatter
	}()

	/// AltStore source JSON as an object graph. Empty fields
	/// are omitted; the latest version is mirrored into the
	/// legacy top-level app fields older clients read.
	static func jsonObject(for draft: RepoDraft) -> [String: Any] {
		var repo: [String: Any] = [:]
		func put(_ key: String, _ value: String) {
			let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { repo[key] = trimmed }
		}
		put("name", draft.name)
		put("identifier", draft.identifier)
		put("subtitle", draft.subtitle)
		put("description", draft.description)
		put("iconURL", draft.iconURL)
		put("headerURL", draft.headerURL)
		put("website", draft.website)
		put("tintColor", normalizedHex(draft.tintColor))
		put("sourceURL", draft.sourceURL)
		put("patreonURL", draft.patreonURL)

		let featured = draft.featuredApps.filter { id in
			draft.apps.contains { $0.bundleIdentifier == id }
		}
		if !featured.isEmpty { repo["featuredApps"] = featured }

		repo["apps"] = draft.apps.map { appObject($0, includePermissions: draft.includePermissions) }
		repo["news"] = draft.news.map(newsObject)
		return repo
	}

	private static func appObject(_ app: RepoAppEntry, includePermissions: Bool) -> [String: Any] {
		var object: [String: Any] = [:]
		func put(_ key: String, _ value: String) {
			let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { object[key] = trimmed }
		}
		put("name", app.name)
		put("bundleIdentifier", app.bundleIdentifier)
		put("developerName", app.developerName)
		put("subtitle", app.subtitle)
		put("localizedDescription", app.localizedDescription)
		put("iconURL", app.iconURL)
		put("tintColor", normalizedHex(app.tintColor))
		put("category", app.category)
		if app.beta { object["beta"] = true }
		let shots = app.screenshotURLs
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
		object["screenshotURLs"] = shots

		object["versions"] = app.versions.map(versionObject)
		if let latest = app.latestVersion {
			put("version", latest.version)
			object["versionDate"] = _iso.string(from: latest.date)
			put("versionDescription", latest.localizedDescription)
			put("downloadURL", latest.downloadURL)
			if latest.size > 0 { object["size"] = latest.size }
		}
		if includePermissions {
			object["appPermissions"] = ["entitlements": [String](), "privacy": [String: String]()]
		}
		return object
	}

	private static func versionObject(_ version: RepoVersionEntry) -> [String: Any] {
		var object: [String: Any] = ["version": version.version, "date": _iso.string(from: version.date)]
		func put(_ key: String, _ value: String) {
			let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { object[key] = trimmed }
		}
		put("buildVersion", version.buildVersion)
		put("localizedDescription", version.localizedDescription)
		put("downloadURL", version.downloadURL)
		put("minOSVersion", version.minOSVersion)
		if version.size > 0 { object["size"] = version.size }
		return object
	}

	private static func newsObject(_ news: RepoNewsEntry) -> [String: Any] {
		var object: [String: Any] = [
			"identifier": news.identifier.isEmpty ? slug(news.title) : news.identifier,
			"title": news.title,
			"caption": news.caption,
			"date": _iso.string(from: news.date),
			"notify": news.notify
		]
		func put(_ key: String, _ value: String) {
			let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { object[key] = trimmed }
		}
		put("tintColor", normalizedHex(news.tintColor))
		put("imageURL", news.imageURL)
		put("url", news.url)
		put("appID", news.appID)
		if news.pinned { object["pinned"] = true }
		return object
	}

	static func jsonData(for draft: RepoDraft) -> Data {
		(try? JSONSerialization.data(
			withJSONObject: jsonObject(for: draft),
			options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
	}

	static func jsonString(for draft: RepoDraft) -> String {
		String(data: jsonData(for: draft), encoding: .utf8) ?? "{}"
	}

	/// Writes the JSON to a shareable temp file, named after
	/// the hosting URL when there is one (apps.json etc.).
	static func exportFile(for draft: RepoDraft) -> URL? {
		var filename = slug(draft.name)
		if filename.isEmpty { filename = "repo" }
		filename += ".json"
		if let hosted = URL(string: draft.sourceURL.trimmingCharacters(in: .whitespaces)),
		   hosted.lastPathComponent.hasSuffix(".json") {
			filename = hosted.lastPathComponent
		}
		let directory = URL.temporaryDirectory.appendingPathComponent("RepoMaker", isDirectory: true)
		try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let url = directory.appendingPathComponent(filename)
		do {
			try jsonData(for: draft).write(to: url, options: .atomic)
			return url
		} catch {
			return nil
		}
	}

	/// One-tap add links for the hosted JSON.
	static func addLinks(for draft: RepoDraft) -> [(title: String, link: String)] {
		let source = draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard isValidWebURL(source) else { return [] }
		let encoded = source.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? source
		return [
			("WasmSign", "feather://source/\(encoded)"),
			("AltStore", "altstore://source?url=\(encoded)"),
			("SideStore", "sidestore://source?url=\(encoded)")
		]
	}
}

// MARK: - Validation & auto-fix

extension RepoMaker {
	static func isValidWebURL(_ string: String) -> Bool {
		let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https", url.host != nil else { return false }
		return true
	}

	static func issues(for draft: RepoDraft) -> [RepoIssue] {
		var issues: [RepoIssue] = []
		func error(_ message: String) { issues.append(RepoIssue(severity: .error, message: message)) }
		func warning(_ message: String) { issues.append(RepoIssue(severity: .warning, message: message)) }

		if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
			error(String.localized("The repo has no name."))
		}
		if draft.apps.isEmpty {
			error(String.localized("The repo has no apps — most clients refuse empty sources."))
		}
		if draft.subtitle.isEmpty { warning(String.localized("No subtitle. Sources look much better with one.")) }
		if draft.description.isEmpty { warning(String.localized("No description.")) }
		if draft.iconURL.isEmpty {
			warning(String.localized("No repo icon URL."))
		} else if !isValidWebURL(draft.iconURL) {
			error(String.localized("The repo icon URL is not a valid web URL."))
		}
		if !draft.headerURL.isEmpty, !isValidWebURL(draft.headerURL) {
			error(String.localized("The header image URL is not a valid web URL."))
		}
		if !draft.website.isEmpty, !isValidWebURL(draft.website) {
			warning(String.localized("The website URL is not a valid web URL."))
		}
		if draft.sourceURL.isEmpty {
			warning(String.localized("No source URL yet — set where you will host the JSON to get add-source links."))
		} else if !isValidWebURL(draft.sourceURL) {
			error(String.localized("The source URL is not a valid web URL."))
		} else if !draft.sourceURL.lowercased().hasPrefix("https://") {
			warning(String.localized("The source URL is not HTTPS — some clients will refuse it."))
		}

		var seenBundleIDs: Set<String> = []
		for app in draft.apps {
			let label = app.name.isEmpty ? String.localized("Unnamed app") : app.name
			if app.name.isEmpty { error(String.localized("An app has no name.")) }
			if app.bundleIdentifier.isEmpty {
				error(String.localized("%@: no bundle identifier.", arguments: label))
			} else {
				if !seenBundleIDs.insert(app.bundleIdentifier).inserted {
					warning(String.localized("%@: duplicate bundle identifier %@.", arguments: label, app.bundleIdentifier))
				}
				if app.bundleIdentifier.contains(" ") || !app.bundleIdentifier.contains(".") {
					warning(String.localized("%@: bundle identifier should look like com.example.app.", arguments: label))
				}
			}
			if app.iconURL.isEmpty {
				error(String.localized("%@: no icon URL — clients require one.", arguments: label))
			} else if !isValidWebURL(app.iconURL) {
				error(String.localized("%@: icon URL is not a valid web URL.", arguments: label))
			}
			if app.developerName.isEmpty { warning(String.localized("%@: no developer name.", arguments: label)) }
			if app.subtitle.isEmpty, app.localizedDescription.isEmpty {
				warning(String.localized("%@: no subtitle or description.", arguments: label))
			}
			if app.screenshotURLs.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
				warning(String.localized("%@: no screenshots.", arguments: label))
			}
			for shot in app.screenshotURLs where !shot.isEmpty && !isValidWebURL(shot) {
				warning(String.localized("%@: a screenshot URL is not a valid web URL.", arguments: label))
				break
			}
			if app.versions.isEmpty {
				error(String.localized("%@: no versions.", arguments: label))
			}
			var seenVersions: Set<String> = []
			for version in app.versions {
				if version.version.isEmpty {
					error(String.localized("%@: a version has no version number.", arguments: label))
				} else if !seenVersions.insert(version.version + "|" + version.buildVersion).inserted {
					warning(String.localized("%@: version %@ appears more than once.", arguments: label, version.version))
				}
				if version.downloadURL.isEmpty {
					error(String.localized("%@: version %@ has no download URL.", arguments: label, version.version))
				} else if !isValidWebURL(version.downloadURL) {
					error(String.localized("%@: version %@ download URL is not a valid web URL.", arguments: label, version.version))
				} else if !version.downloadURL.lowercased().hasSuffix(".ipa")
							&& !version.downloadURL.lowercased().contains(".ipa?") {
					warning(String.localized("%@: version %@ download URL does not end in .ipa.", arguments: label, version.version))
				}
				if version.size == 0 {
					warning(String.localized("%@: version %@ has no size. Use Fetch Size in the version editor.", arguments: label, version.version))
				}
			}
			if let first = app.versions.first, let second = app.versions.dropFirst().first,
			   compareVersions(first.version, second.version) == .orderedAscending {
				warning(String.localized("%@: versions look out of order — the first one is treated as latest. Auto-fix sorts them.", arguments: label))
			}
		}

		for featured in draft.featuredApps
		where !draft.apps.contains(where: { $0.bundleIdentifier == featured }) {
			warning(String.localized("Featured app %@ is not in the repo and will be dropped.", arguments: featured))
		}
		for item in draft.news {
			if item.title.isEmpty || item.caption.isEmpty {
				error(String.localized("A news item is missing its title or caption."))
			}
			if !item.appID.isEmpty, !draft.apps.contains(where: { $0.bundleIdentifier == item.appID }) {
				warning(String.localized("News \"%@\" points at an app that is not in the repo.", arguments: item.title))
			}
		}
		return issues.sorted { $0.severity < $1.severity }
	}

	/// Safe mechanical fixes: trimming, https:// for bare
	/// domains, hex normalising, de-duplication, version
	/// sorting, slug identifiers, pruning featured ghosts.
	static func autoFix(_ draft: inout RepoDraft) {
		func clean(_ value: inout String, url: Bool = false) {
			value = value.trimmingCharacters(in: .whitespacesAndNewlines)
			if url, !value.isEmpty, !value.contains("://"), value.contains(".") {
				value = "https://" + value
			}
		}
		clean(&draft.name); clean(&draft.subtitle); clean(&draft.description)
		clean(&draft.iconURL, url: true); clean(&draft.headerURL, url: true)
		clean(&draft.website, url: true); clean(&draft.sourceURL, url: true)
		clean(&draft.patreonURL, url: true); clean(&draft.identifier)
		draft.tintColor = normalizedHex(draft.tintColor)
		if draft.identifier.isEmpty, !draft.name.isEmpty {
			draft.identifier = "com.repomaker." + slug(draft.name)
		}

		for index in draft.apps.indices {
			var app = draft.apps[index]
			clean(&app.name); clean(&app.bundleIdentifier); clean(&app.developerName)
			clean(&app.subtitle); clean(&app.localizedDescription)
			clean(&app.iconURL, url: true)
			app.tintColor = normalizedHex(app.tintColor)
			app.category = app.category.lowercased()
			if !categories.contains(app.category) { app.category = "other" }
			var seenShots: Set<String> = []
			app.screenshotURLs = app.screenshotURLs.compactMap { shot in
				var cleanedShot = shot
				clean(&cleanedShot, url: true)
				guard !cleanedShot.isEmpty, seenShots.insert(cleanedShot).inserted else { return nil }
				return cleanedShot
			}
			for vIndex in app.versions.indices {
				clean(&app.versions[vIndex].version)
				clean(&app.versions[vIndex].buildVersion)
				clean(&app.versions[vIndex].localizedDescription)
				clean(&app.versions[vIndex].downloadURL, url: true)
				clean(&app.versions[vIndex].minOSVersion)
				if app.versions[vIndex].version.lowercased().hasPrefix("v"),
				   app.versions[vIndex].version.dropFirst().first?.isNumber == true {
					app.versions[vIndex].version.removeFirst()
				}
			}
			app.versions.sort {
				if $0.date != $1.date { return $0.date > $1.date }
				return compareVersions($0.version, $1.version) == .orderedDescending
			}
			draft.apps[index] = app
		}

		draft.featuredApps = draft.featuredApps.filter { id in
			draft.apps.contains { $0.bundleIdentifier == id }
		}
		for index in draft.news.indices {
			clean(&draft.news[index].title); clean(&draft.news[index].caption)
			clean(&draft.news[index].imageURL, url: true)
			clean(&draft.news[index].url, url: true)
			clean(&draft.news[index].appID)
			draft.news[index].tintColor = normalizedHex(draft.news[index].tintColor)
			if draft.news[index].identifier.isEmpty {
				draft.news[index].identifier = slug(draft.news[index].title)
			}
		}
	}

	static func slug(_ string: String) -> String {
		let lowered = string.lowercased()
		let mapped = lowered.map { character -> Character in
			character.isLetter || character.isNumber ? character : "-"
		}
		var result = String(mapped)
		while result.contains("--") { result = result.replacingOccurrences(of: "--", with: "-") }
		return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
	}

	/// " #c96fad " -> "C96FAD"; invalid input -> "".
	static func normalizedHex(_ string: String) -> String {
		var hex = string.trimmingCharacters(in: .whitespacesAndNewlines)
		if hex.hasPrefix("#") { hex.removeFirst() }
		guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else { return "" }
		return hex.uppercased()
	}

	static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
		let a = lhs.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
		let b = rhs.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
		for index in 0..<max(a.count, b.count) {
			let x = index < a.count ? a[index] : 0
			let y = index < b.count ? b[index] : 0
			if x != y { return x < y ? .orderedAscending : .orderedDescending }
		}
		return .orderedSame
	}
}

// MARK: - Import

extension RepoMaker {
	/// Tolerant import of an existing source JSON — accepts
	/// the field-name variants seen in the wild, like the
	/// catalog parser does.
	static func draft(fromJSONData data: Data, sourceURL: String = "") -> RepoDraft? {
		guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
			return nil
		}
		func string(_ dict: [String: Any], _ keys: [String]) -> String {
			for key in keys {
				if let value = dict[key] as? String, !value.isEmpty { return value }
			}
			return ""
		}
		func date(_ value: Any?) -> Date {
			if let number = value as? Double { return Date(timeIntervalSince1970: number) }
			guard let text = value as? String else { return Date() }
			if let parsed = _iso.date(from: text) { return parsed }
			let day = DateFormatter()
			day.locale = Locale(identifier: "en_US_POSIX")
			day.timeZone = TimeZone(secondsFromGMT: 0)
			day.dateFormat = "yyyy-MM-dd"
			return day.date(from: text) ?? Date()
		}

		var draft = RepoDraft()
		draft.name = string(object, ["name"])
		draft.identifier = string(object, ["identifier", "id"])
		draft.subtitle = string(object, ["subtitle"])
		draft.description = string(object, ["description"])
		draft.iconURL = string(object, ["iconURL"])
		draft.headerURL = string(object, ["headerURL"])
		draft.website = string(object, ["website"])
		draft.tintColor = normalizedHex(string(object, ["tintColor"]))
		draft.sourceURL = string(object, ["sourceURL"]).isEmpty ? sourceURL : string(object, ["sourceURL"])
		draft.patreonURL = string(object, ["patreonURL"])
		draft.featuredApps = (object["featuredApps"] as? [String]) ?? []

		for rawApp in (object["apps"] as? [[String: Any]]) ?? [] {
			var app = RepoAppEntry()
			app.name = string(rawApp, ["name"])
			app.bundleIdentifier = string(rawApp, ["bundleIdentifier", "id", "identifier"])
			app.developerName = string(rawApp, ["developerName", "developer"])
			app.subtitle = string(rawApp, ["subtitle"])
			app.localizedDescription = string(rawApp, ["localizedDescription", "description"])
			app.iconURL = string(rawApp, ["iconURL"])
			app.tintColor = normalizedHex(string(rawApp, ["tintColor"]))
			app.category = string(rawApp, ["category"]).isEmpty ? "utilities" : string(rawApp, ["category"])
			app.beta = (rawApp["beta"] as? Bool) ?? false
			if let shots = rawApp["screenshotURLs"] as? [String] {
				app.screenshotURLs = shots
			} else if let shots = rawApp["screenshots"] as? [String] {
				app.screenshotURLs = shots
			} else if let dict = rawApp["screenshots"] as? [String: Any] {
				app.screenshotURLs = ((dict["iphone"] as? [String]) ?? [])
					+ ((dict["iPhone"] as? [String]) ?? [])
					+ ((dict["ipad"] as? [String]) ?? [])
			}
			var versions: [RepoVersionEntry] = []
			for rawVersion in (rawApp["versions"] as? [[String: Any]]) ?? [] {
				var version = RepoVersionEntry()
				version.version = string(rawVersion, ["version"])
				version.buildVersion = string(rawVersion, ["buildVersion", "build"])
				version.date = date(rawVersion["date"])
				version.localizedDescription = string(rawVersion, ["localizedDescription", "description"])
				version.downloadURL = string(rawVersion, ["downloadURL"])
				version.size = (rawVersion["size"] as? NSNumber)?.int64Value ?? 0
				version.minOSVersion = string(rawVersion, ["minOSVersion"])
				versions.append(version)
			}
			if versions.isEmpty {
				var version = RepoVersionEntry()
				version.version = string(rawApp, ["version"])
				version.date = date(rawApp["versionDate"] ?? rawApp["date"])
				version.localizedDescription = string(rawApp, ["versionDescription"])
				version.downloadURL = string(rawApp, ["downloadURL"])
				version.size = (rawApp["size"] as? NSNumber)?.int64Value ?? 0
				versions = [version]
			}
			app.versions = versions
			draft.apps.append(app)
		}

		for rawNews in (object["news"] as? [[String: Any]]) ?? [] {
			var item = RepoNewsEntry()
			item.identifier = string(rawNews, ["identifier", "id"])
			item.title = string(rawNews, ["title"])
			item.caption = string(rawNews, ["caption"])
			item.tintColor = normalizedHex(string(rawNews, ["tintColor"]))
			item.imageURL = string(rawNews, ["imageURL"])
			item.url = string(rawNews, ["url"])
			item.appID = string(rawNews, ["appID"])
			item.date = date(rawNews["date"])
			item.notify = (rawNews["notify"] as? Bool) ?? false
			item.pinned = (rawNews["pinned"] as? Bool) ?? false
			draft.news.append(item)
		}
		return draft
	}

	/// Convert an already-loaded catalog (one of My Sources)
	/// into an editable draft.
	static func draft(from repository: ASRepository, sourceURL: String = "") -> RepoDraft {
		var draft = RepoDraft()
		draft.name = repository.name ?? ""
		draft.identifier = repository.id ?? ""
		draft.subtitle = repository.subtitle ?? ""
		draft.description = repository.description ?? ""
		draft.iconURL = repository.iconURL?.absoluteString ?? ""
		draft.headerURL = repository.headerURL?.absoluteString ?? ""
		draft.website = repository.website?.absoluteString ?? ""
		draft.tintColor = repository.tintColor.map { normalizedHex($0.toHex) } ?? ""
		draft.sourceURL = sourceURL
		draft.featuredApps = (repository.featuredApps ?? []).compactMap { $0 }
		draft.apps = repository.apps.map { app(from: $0) }
		draft.news = (repository.news ?? []).map { item in
			var news = RepoNewsEntry()
			news.identifier = item.id
			news.title = item.title
			news.caption = item.caption
			news.tintColor = item.tintColor.map { normalizedHex($0.toHex) } ?? ""
			news.imageURL = item.imageURL?.absoluteString ?? ""
			news.url = item.url?.absoluteString ?? ""
			// ASRepository.App.ID is Optional<String>, so
			// item.appID is String?? — flatten both layers.
			news.appID = (item.appID ?? nil) ?? ""
			news.date = item.date?.date ?? Date()
			news.notify = item.notify
			news.pinned = item.pinned
			return news
		}
		return draft
	}

	/// Copy one catalog app into an editable entry.
	static func app(from catalogApp: ASRepository.App) -> RepoAppEntry {
		var app = RepoAppEntry()
		app.name = catalogApp.name ?? ""
		app.bundleIdentifier = catalogApp.id ?? ""
		app.developerName = catalogApp.developer ?? ""
		app.subtitle = catalogApp.subtitle ?? ""
		app.localizedDescription = catalogApp.localizedDescription ?? catalogApp.description ?? ""
		app.iconURL = catalogApp.iconURL?.absoluteString ?? ""
		app.tintColor = catalogApp.tintColor.map { normalizedHex($0.toHex) } ?? ""
		app.category = catalogApp.category ?? "utilities"
		app.beta = catalogApp.beta ?? false
		app.screenshotURLs = catalogApp.currentScreenshotURLs.map(\.absoluteString)
		if let versions = catalogApp.versions, !versions.isEmpty {
			app.versions = versions.map { version in
				var entry = RepoVersionEntry()
				entry.version = version.version
				entry.buildVersion = version.build ?? ""
				entry.date = version.date?.date ?? Date()
				entry.localizedDescription = version.localizedDescription ?? ""
				entry.downloadURL = version.downloadURL?.absoluteString ?? ""
				entry.size = Int64(version.size ?? 0)
				entry.minOSVersion = version.minOSVersion?.description ?? ""
				return entry
			}
		} else {
			var entry = RepoVersionEntry()
			entry.version = catalogApp.version ?? ""
			entry.date = catalogApp.currentDate?.date ?? Date()
			entry.localizedDescription = catalogApp.versionDescription ?? ""
			entry.downloadURL = catalogApp.downloadURL?.absoluteString ?? ""
			entry.size = catalogApp.size ?? 0
			app.versions = [entry]
		}
		return app
	}

	/// Seed an entry from a Library app. The icon and the
	/// download URL still have to be filled in — a Library
	/// IPA is a local file, not a hosted link.
	static func app(fromLibrary app: AppInfoPresentable) -> RepoAppEntry {
		var entry = RepoAppEntry()
		entry.name = app.name ?? ""
		entry.bundleIdentifier = app.originalIdentifier ?? app.identifier ?? ""
		entry.localizedDescription = app.appDescription ?? ""
		var version = RepoVersionEntry()
		version.version = app.version ?? ""
		version.date = app.date ?? Date()
		entry.versions = [version]
		return entry
	}
}

// MARK: - Network helpers (size probe, GitHub releases)

extension RepoMaker {
	struct IPAProbe {
		var size: Int64 = 0
		var date: Date?
		var filename = ""
	}

	/// HEAD an IPA URL for its size and last-modified date.
	static func probeIPA(_ urlString: String) async -> IPAProbe? {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed) else { return nil }
		var request = URLRequest(url: url)
		request.httpMethod = "HEAD"
		request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
		guard let (_, response) = try? await URLSession.shared.data(for: request),
			  let http = response as? HTTPURLResponse,
			  (200..<400).contains(http.statusCode) else { return nil }
		var probe = IPAProbe()
		probe.size = max(http.expectedContentLength, 0)
		probe.filename = http.suggestedFilename ?? url.lastPathComponent
		if let modified = http.value(forHTTPHeaderField: "Last-Modified") {
			let formatter = DateFormatter()
			formatter.locale = Locale(identifier: "en_US_POSIX")
			formatter.timeZone = TimeZone(secondsFromGMT: 0)
			formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
			probe.date = formatter.date(from: modified)
		}
		return probe
	}

	/// Every .ipa asset from a GitHub repo's recent releases,
	/// grouped by asset name into apps with version history.
	/// Accepts "owner/repo" or any github.com URL for it.
	static func appsFromGitHub(_ input: String) async throws -> [RepoAppEntry] {
		let parts = input
			.replacingOccurrences(of: "https://github.com/", with: "")
			.replacingOccurrences(of: "http://github.com/", with: "")
			.split(separator: "/").map(String.init)
		guard parts.count >= 2 else {
			throw NSError(domain: "RepoMaker", code: 1, userInfo: [
				NSLocalizedDescriptionKey: String.localized("Enter a GitHub repository as owner/repo or a github.com link.")
			])
		}
		let owner = parts[0]
		let repo = parts[1].replacingOccurrences(of: ".git", with: "")
		var request = URLRequest(url: URL(
			string: "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=20")!)
		request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
		if let token = GitHubTokenStore.token {
			request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		}
		let (data, response) = try await URLSession.shared.data(for: request)
		let status = (response as? HTTPURLResponse)?.statusCode ?? -1
		guard status == 200,
			  let releases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
			throw NSError(domain: "RepoMaker", code: status, userInfo: [
				NSLocalizedDescriptionKey: status == 404
					? String.localized("GitHub repository not found (or it is private and needs a token in Settings > Sources).")
					: String.localized("GitHub returned error %lld.", arguments: status)
			])
		}

		var grouped: [String: RepoAppEntry] = [:]
		var order: [String] = []
		for release in releases {
			let tag = (release["tag_name"] as? String) ?? ""
			var versionNumber = tag
			if versionNumber.lowercased().hasPrefix("v"),
			   versionNumber.dropFirst().first?.isNumber == true {
				versionNumber.removeFirst()
			}
			let notes = ((release["body"] as? String) ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines)
			let published = (release["published_at"] as? String)
				.flatMap { _iso.date(from: $0) } ?? Date()
			for asset in (release["assets"] as? [[String: Any]]) ?? [] {
				guard let assetName = asset["name"] as? String,
					  assetName.lowercased().hasSuffix(".ipa"),
					  let download = asset["browser_download_url"] as? String else { continue }
				var version = RepoVersionEntry()
				version.version = versionNumber
				version.date = published
				version.localizedDescription = String(notes.prefix(2000))
				version.downloadURL = download
				version.size = (asset["size"] as? NSNumber)?.int64Value ?? 0

				let appName = String(assetName.dropLast(4))
					.replacingOccurrences(of: "_", with: " ")
					.replacingOccurrences(of: "-", with: " ")
				if grouped[assetName] == nil {
					var app = RepoAppEntry()
					app.name = appName
					app.bundleIdentifier = "com.github.\(slug(owner)).\(slug(appName).replacingOccurrences(of: "-", with: ""))"
					app.developerName = owner
					app.iconURL = "https://github.com/\(owner).png?size=256"
					app.versions = []
					grouped[assetName] = app
					order.append(assetName)
				}
				grouped[assetName]?.versions.append(version)
			}
		}
		return order.compactMap { grouped[$0] }
	}
}

// MARK: - Templates

extension RepoMaker {
	enum Template: String, CaseIterable, Identifiable {
		case blank, personal, games, utilities
		var id: String { rawValue }

		var title: String {
			switch self {
			case .blank: return String.localized("Blank Repo")
			case .personal: return String.localized("My Apps")
			case .games: return String.localized("Games Collection")
			case .utilities: return String.localized("Utilities Collection")
			}
		}

		var systemImage: String {
			switch self {
			case .blank: return "doc"
			case .personal: return "person.crop.rectangle.stack"
			case .games: return "gamecontroller"
			case .utilities: return "wrench.and.screwdriver"
			}
		}

		func makeDraft() -> RepoDraft {
			var draft = RepoDraft()
			switch self {
			case .blank:
				draft.name = String.localized("Untitled Repo")
			case .personal:
				draft.name = String.localized("My Apps")
				draft.subtitle = String.localized("My personal app collection")
				draft.description = String.localized("Apps I use and share, in one source.")
				draft.tintColor = "0A84FF"
			case .games:
				draft.name = String.localized("Games Collection")
				draft.subtitle = String.localized("Games worth installing")
				draft.description = String.localized("A hand-picked collection of games.")
				draft.tintColor = "BF5AF2"
			case .utilities:
				draft.name = String.localized("Utilities Collection")
				draft.subtitle = String.localized("Useful tools in one place")
				draft.description = String.localized("A hand-picked collection of utilities.")
				draft.tintColor = "30D158"
			}
			if self != .blank {
				var welcome = RepoNewsEntry()
				welcome.identifier = "welcome"
				welcome.title = String.localized("Welcome!")
				welcome.caption = String.localized("Thanks for adding this source. New apps and updates will appear here.")
				welcome.tintColor = draft.tintColor
				welcome.pinned = true
				draft.news = [welcome]
			}
			return draft
		}
	}
}
