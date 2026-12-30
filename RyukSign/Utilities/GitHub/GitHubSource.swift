//
//  GitHubSource.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit
import NimbleJSON

struct GitHubSource: Equatable {
	let owner: String
	let repo: String
	var prereleases: Bool
	/// What GitHub Actions built from the default branch, only downloads with a token
	var nightlies: Bool

	private static let _allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")

	init?(_ url: URL) {
		guard
			["http", "https"].contains(url.scheme?.lowercased()),
			["github.com", "www.github.com"].contains(url.host?.lowercased())
		else { return nil }

		let path = url.path.split(separator: "/").map(String.init)
		// Files inside a repository or release are regular sources
		guard path.count >= 2, path.count == 2 || path[2] == "tree" || (path[2] == "releases" && !path.contains("download")) else { return nil }

		let repo = path[1].hasSuffix(".git") ? String(path[1].dropLast(4)) : path[1]
		guard [path[0], repo].allSatisfy({ !$0.isEmpty && $0 != ".." && $0.rangeOfCharacter(from: Self._allowed.inverted) == nil }) else { return nil }

		self.owner = path[0]
		self.repo = repo
		let options = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
		self.prereleases = options.contains("prereleases")
		self.nightlies = options.contains("nightlies")
	}

	init?(text: String) {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: text.contains("://") ? text : "https://" + text) else { return nil }
		self.init(url)
	}

	init?(_ repository: ASRepository) {
		guard let source = repository.website.flatMap(GitHubSource.init), source.id == repository.id else { return nil }
		self = source
	}

	static func id(owner: String, repo: String) -> String { "github.com/\(owner)/\(repo)".lowercased() }

	static let nightlyPath = "actions"

	static func isNightly(_ app: String?) -> Bool {
		guard let path = app?.split(separator: "/"), path.count > 3 else { return false }
		return path[0] == "github.com" && path[3] == nightlyPath
	}

	var id: String { Self.id(owner: owner, repo: repo) }
	var name: String { "\(owner)/\(repo)" }
	var url: URL {
		let options = [prereleases ? "prereleases=1" : nil, nightlies ? "nightlies=1" : nil].compactMap { $0 }
		return URL(string: "https://github.com/\(name)" + (options.isEmpty ? "" : "?" + options.joined(separator: "&")))!
	}

	func page(for app: String? = nil) -> URL {
		let page = app.map { Self.isNightly($0) ? "/actions" : "/releases" } ?? ""
		return URL(string: "https://github.com/\(name)\(page)")!
	}

	private var _iconURL: String { "https://github.com/\(owner).png?size=256" }
}

// MARK: - Responses
private extension GitHubSource {
	struct Repository: Decodable {
		let id: Int
		let `private`: Bool
		let defaultBranch: String
	}

	struct Release: Decodable {
		struct Asset: Decodable {
			let name: String
			let size: Int64
			let updatedAt: Date
			let url: String
			let browserDownloadUrl: String
		}

		let tagName: String
		let body: String?
		let draft: Bool
		let prerelease: Bool
		let publishedAt: Date?
		let assets: [Asset]
	}

	struct Artifacts: Decodable {
		struct Artifact: Decodable {
			struct Run: Decodable {
				let id: Int
				let headBranch: String?
				let headSha: String
				let headRepositoryId: Int?
			}

			let name: String
			let sizeInBytes: Int64
			let archiveDownloadUrl: String
			let expired: Bool
			let createdAt: Date
			let workflowRun: Run?
		}

		let artifacts: [Artifact]
	}
}

// MARK: - Builds
private extension GitHubBuild {
	init?(_ release: GitHubSource.Release, isPrivate: Bool) {
		func assets(_ type: String) -> [GitHubSource.Release.Asset] {
			release.assets.filter { ($0.name as NSString).pathExtension.lowercased() == type && Self._isForPhones($0.name) }
		}
		let assets = [assets("ipa"), assets("tipa")].first { !$0.isEmpty } ?? []
		guard !release.draft, !assets.isEmpty else { return nil }

		let tag = release.tagName
		let number = tag.replacingOccurrences(of: #"^([A-Za-z]+[-_/ ]+)?[vV]?(?=\d)"#, with: "", options: .regularExpression)
		// "1.2-3" and "1.2-build-3" have to compare as numbers
		let version = number.replacingOccurrences(of: #"(?<=\d)-(build-)?(?=\d)"#, with: ".", options: .regularExpression)
		let boundary = number.count > 2 ? "[0-9]" : "[A-Za-z0-9]"
		// Tags like "nightly" keep replacing their files instead of getting a new version
		let isRolling = tag.range(of: #"(?<![A-Za-z0-9])[vV]?\d+(?![A-Za-z0-9])"#, options: .regularExpression) == nil
		let date = (isRolling ? assets.map(\.updatedAt).max() : release.publishedAt) ?? .distantPast

		self.init(
			version: isRolling ? "\(tag) \(Self._day(date))" : version,
			date: date,
			notes: Self._notes(release.body ?? "", limit: 10_000 / max(1, assets.count / 5)),
			// Links to files in private repositories only work in a browser
			files: assets.map { File(name: $0.name, url: isPrivate ? $0.url : $0.browserDownloadUrl, size: $0.size) },
			versionPatterns: [tag, number].map { "(?<!\(boundary))\(NSRegularExpression.escapedPattern(for: $0))(?!\(boundary))" }
		)
	}

	init?(_ artifacts: [GitHubSource.Artifacts.Artifact]) {
		let candidates = artifacts.filter { Self._isForPhones($0.name) }
		// What's inside only shows after downloading, so the clearest names win
		let apps = [#"(?i)(?<![a-z])ipa(?![a-z])"#, #"(?i)(?<![a-z])(ios|iphone)(?![a-z])"#].lazy
			.map { pattern in candidates.filter { $0.name.range(of: pattern, options: .regularExpression) != nil } }
			.first { !$0.isEmpty } ?? candidates
		guard let first = apps.first, let run = first.workflowRun else { return nil }

		let commit = String(run.headSha.prefix(7))
		self.init(
			version: "\(Self._day(first.createdAt)).\(Self._time(first.createdAt)) (\(commit))",
			date: first.createdAt,
			notes: [run.headBranch, commit].compactMap { $0 }.joined(separator: " · "),
			files: apps.map { File(name: $0.name, url: $0.archiveDownloadUrl, size: $0.sizeInBytes) },
			versionPatterns: [commit + "[0-9a-f]*"]
		)
	}

	static func _notes(_ body: String, limit: Int) -> String {
		let tags = #"</?[A-Za-z][A-Za-z0-9]{0,20}(\s[^<>]{0,500})?/?>"#
		let comments = #"<!--[\s\S]{0,2000}?-->"#
		let quotes = #"(?m)^> ?(\[!\w+\])?"#
		let text = [tags, comments, quotes].reduce(String(body.prefix(limit))) {
			$0.replacingOccurrences(of: $1, with: "", options: .regularExpression)
		}
		return MarkdownView.plainText(text)
	}

	static func _isForPhones(_ name: String) -> Bool {
		let others = ["tvos", "visionos", "watchos", "macos", "android", "windows", "linux", "dsym", "symbols", "xcarchive", "xcresult", "simulator", "sysroot", "logs", "coverage"]
		return !others.contains { name.lowercased().contains($0) }
	}

	static func _day(_ date: Date) -> String {
		date.formatted(.iso8601.year().month().day()).replacingOccurrences(of: "-", with: ".")
	}

	static func _time(_ date: Date) -> String {
		String(date.formatted(.iso8601.time(includingFractionalSeconds: false)).filter(\.isNumber).prefix(4))
	}
}

// MARK: - Catalog
extension GitHubSource {
	enum Failure: LocalizedError {
		case noApps, notFound, rateLimited, other(Int)

		init(_ response: HTTPURLResponse) {
			let isLimited = response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" || response.value(forHTTPHeaderField: "retry-after") != nil
			switch response.statusCode {
			case 404: self = .notFound
			case 429: self = .rateLimited
			case 403 where isLimited: self = .rateLimited
			default: self = .other(response.statusCode)
			}
		}

		var errorDescription: String? {
			switch self {
			case .noApps: .localized("No IPAs in this repository's releases.")
			case .notFound: .localized("Repository not found. Private ones need a GitHub token.")
			case .rateLimited: .localized("GitHub's hourly limit is reached. Try again later, or add a GitHub token.")
			case .other(let status): NBFetchService.NBFetchServiceError.httpError(status).errorDescription
			}
		}
	}

	func catalog(headers: [String: String]) async throws -> Data {
		let access = try await _access(headers)
		async let releases = _releases(access, page: 1, headers)
		async let nightlies = nightlies ? _nightlies(access, page: 1, headers) : Page()

		let stable = try await releases
		var source = self
		source.prereleases = prereleases || stable.hasOnlyPrereleases
		var apps = _apps(from: stable.builds, id: id)
		var hasMore = stable.hasMore
		do {
			let nightlies = try await nightlies
			apps += _apps(from: nightlies.builds, id: "\(id)/\(Self.nightlyPath)", suffix: "Nightly")
			hasMore = hasMore || nightlies.hasMore
		} catch where !apps.isEmpty {
			FileLogger.error("no nightly builds from \(name): \(error.message)", category: "sources")
		}
		guard !apps.isEmpty else { throw Failure.noApps }

		return try JSONSerialization.data(withJSONObject: [
			"identifier": id,
			"name": repo,
			"subtitle": owner,
			"website": source.url.absoluteString,
			"iconURL": _iconURL,
			"hasOlderVersions": hasMore,
			"apps": apps
		])
	}

	func versions(of app: String, page: Int) async throws -> (versions: [ASRepository.App.Version], hasMore: Bool) {
		let headers = UserAgentSettings.headers(forSource: id)
		let nightlyID = "\(id)/\(Self.nightlyPath)"
		let isNightly = Self.isNightly(app)

		let access = try await _access(headers)
		let page = isNightly
			? try await _nightlies(access, page: page, headers)
			: try await _releases(access, page: page, headers)
		let versions = _apps(from: page.builds, id: isNightly ? nightlyID : id)
			.first { $0["bundleIdentifier"] as? String == app }?["versions"] ?? []
		let data = try JSONSerialization.data(withJSONObject: versions)
		return (try JSONDecoder().decode([ASRepository.App.Version].self, from: data), page.hasMore)
	}

	// MARK: Pages

	private static let _pageSize = 100

	private struct Page {
		var builds: [GitHubBuild] = []
		var hasMore = false
		var hasOnlyPrereleases = false
	}

	private typealias Access = (repository: Repository?, token: GitHubToken?)

	/// Only a token tells private repositories apart, and only one of them may open it
	private func _access(_ headers: [String: String]) async throws -> Access {
		var failure: Error?
		for (index, token) in GitHubTokens.candidates(for: id).enumerated() {
			do {
				let repository = try await _get(Repository.self, "", headers, token: token)
				if index > 0 { await GitHubTokens.shared.use(token.id, for: id) }
				return (repository, token)
			} catch Failure.notFound {
				failure = failure ?? Failure.notFound
			} catch GitHubToken.Failure.rejected {
				failure = GitHubToken.Failure.rejected
			}
		}
		guard let failure else { return (nil, nil) }
		// Public repositories still open when the token is expired or an organization blocks it
		guard let repository = try? await _get(Repository.self, "", headers, token: nil) else { throw failure }
		return (repository, nil)
	}

	private func _releases(_ access: Access, page: Int, _ headers: [String: String]) async throws -> Page {
		let isFirst = page == 1
		let all = try await _get([Release].self, "/releases?per_page=\(Self._pageSize)&page=\(page)", headers, token: access.token)
		func builds(_ releases: [Release]) -> [GitHubBuild] {
			releases.compactMap { GitHubBuild($0, isPrivate: access.repository?.private == true) }.sorted { $0.date > $1.date }
		}

		var page = Page(builds: builds(prereleases ? all : all.filter { !$0.prerelease }), hasMore: all.count == Self._pageSize)
		if isFirst, page.builds.isEmpty {
			page.builds = builds(all)
			page.hasOnlyPrereleases = !page.builds.isEmpty
		}
		return page
	}

	/// Pull requests can come from anyone, so only builds of the repository's own default branch count
	private func _nightlies(_ access: Access, page: Int, _ headers: [String: String]) async throws -> Page {
		guard let repository = access.repository, let token = access.token else { return Page() }
		let all = try await _get(Artifacts.self, "/actions/artifacts?per_page=\(Self._pageSize)&page=\(page)", headers, token: token).artifacts
		let own = all.filter {
			!$0.expired && $0.workflowRun?.headRepositoryId == repository.id && $0.workflowRun?.headBranch == repository.defaultBranch
		}
		let builds = Dictionary(grouping: own) { $0.workflowRun?.id }.values
			.compactMap { GitHubBuild($0.sorted { $0.createdAt > $1.createdAt }) }
		return Page(builds: builds.sorted { $0.date > $1.date }, hasMore: all.count == Self._pageSize)
	}

	private func _apps(from builds: [GitHubBuild], id: String, suffix: String? = nil) -> [[String: Any]] {
		builds.apps(in: repo).map { app in
			let versions = app.versions.map { version -> [String: Any] in
				[
					"version": version.name,
					"date": version.build.date.ISO8601Format(),
					"localizedDescription": version.build.notes,
					"downloadURL": version.file.url,
					"size": version.file.size
				]
			}

			var entry: [String: Any] = [
				"bundleIdentifier": app.key.isEmpty ? id : "\(id)/\(app.key)",
				"name": [app.name, suffix].compactMap { $0 }.joined(separator: " "),
				"subtitle": name,
				"developerName": owner,
				"iconURL": _iconURL,
				"versions": versions
			]
			for key in ["version", "downloadURL", "size"] { entry[key] = versions.first?[key] }
			entry["versionDate"] = versions.first?["date"]
			return entry
		}
	}

	private func _get<T: Decodable>(_ type: T.Type, _ path: String, _ headers: [String: String], token: GitHubToken?) async throws -> T {
		var request = URLRequest(url: URL(string: "https://\(GitHubToken.host)/repos/\(name)\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
		headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
		token?.authorize(&request)

		let (data, response) = try await GitHubToken.send(request)
		guard response.statusCode == 200 else {
			let failure = Failure(response)
			if token != nil, case .other(401...403) = failure { throw GitHubToken.Failure.rejected }
			throw failure
		}

		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		decoder.dateDecodingStrategy = .iso8601
		return try decoder.decode(type, from: data)
	}
}

// MARK: - Fetching
extension NBFetchService {
	func fetchSource(
		from url: URL,
		headers: [String: String],
		onData: ((Data) -> Void)? = nil,
		completion: @escaping (Result<ASRepository, Error>) -> Void
	) {
		guard let source = GitHubSource(url) else {
			return fetch(from: url, headers: headers, onData: onData, completion: completion)
		}
		Task.detached {
			do {
				let data = try await source.catalog(headers: headers)
				let repository = try JSONDecoder().decode(ASRepository.self, from: data)
				onData?(data)
				completion(.success(repository))
			} catch {
				completion(.failure(error))
			}
		}
	}
}

extension ASRepository.App {
	/// Apps from GitHub have a made up identifier
	var bundleID: String? { id.flatMap { $0.contains("/") ? nil : $0 } }
	var realIdentifier: String? { bundleID ?? id.flatMap(GitHubAppInfo.identifier) }
}
