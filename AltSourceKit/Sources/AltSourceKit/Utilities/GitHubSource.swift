//
//  GitHubSource.swift
//  AltSourceKit
//
//  Add a GitHub repository directly as a source: paste
//  https://github.com/owner/repo in Sources and its Releases'
//  IPA assets become installable apps, with every release as a
//  selectable version (latest first, pre-releases marked beta),
//  release notes as version descriptions and news items.
//

import Foundation

public enum GitHubSource {
	public struct RepoRef: Hashable, Sendable {
		public let owner: String
		public let repo: String
		public var slug: String { "\(owner)/\(repo)" }
		public var webURL: URL { URL(string: "https://github.com/\(slug)")! }
	}

	/// Recognises a GitHub repository as a source: a full
	/// github.com/owner/repo URL (with or without scheme), any repo
	/// subpage (releases, tree/<branch>, issues, ...), or the bare
	/// "owner/repo" shortcut (shortcut + subpage acceptance adapted
	/// from PPSign, GPL-3.0). Direct release-asset download links
	/// (.../releases/download/<tag>/<file>) and file links are NOT
	/// sources and return nil, as do non-GitHub hosts.
	public static func parse(_ urlString: String) -> RepoRef? {
		var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !s.isEmpty else { return nil }
		// Bare owner/repo shortcut (optionally owner/repo/subpage).
		if !s.contains("://"), !s.lowercased().hasPrefix("github.com/"),
		   !s.lowercased().hasPrefix("www.github.com/") {
			let parts = s.split(separator: "/").map(String.init)
			guard parts.count >= 2, _isValidSlugPart(parts[0]),
				  _isValidSlugPart(parts[1]) else { return nil }
			return _ref(owner: parts[0], repo: parts[1],
						rest: Array(parts.dropFirst(2)))
		}
		if !s.contains("://") { s = "https://" + s }
		guard let url = URL(string: s),
			  let host = url.host?.lowercased(),
			  host == "github.com" || host == "www.github.com"
		else { return nil }
		let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
		guard parts.count >= 2 else { return nil }
		return _ref(owner: parts[0], repo: parts[1],
					rest: Array(parts.dropFirst(2)))
	}

	private static func _isValidSlugPart(_ part: String) -> Bool {
		!part.isEmpty && part.range(
			of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil
	}

	private static func _ref(owner: String, repo rawRepo: String,
							 rest: [String]) -> RepoRef? {
		// GitHub's own top-level pages are not repositories.
		let reserved: Set<String> = ["settings", "login", "join",
			"marketplace", "explore", "notifications", "search", "orgs",
			"users", "sponsors", "topics", "trending", "collections",
			"events", "features", "pricing", "about", "apps", "codespaces"]
		guard !reserved.contains(owner.lowercased()),
			  _isValidSlugPart(owner) else { return nil }
		var repo = rawRepo
		if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
		guard _isValidSlugPart(repo) else { return nil }
		// Direct asset downloads and file views are not sources:
		// .../releases/download/<tag>/<file>, .../blob/..., .../raw/...
		if rest.count >= 2, rest[0] == "releases", rest[1] == "download" {
			return nil
		}
		if let first = rest.first, first == "blob" || first == "raw" {
			return nil
		}
		return RepoRef(owner: owner, repo: repo)
	}

	public static func parse(_ url: URL) -> RepoRef? { parse(url.absoluteString) }

	// MARK: - GitHub API models
	struct APIRepo: Decodable {
		var defaultBranch: String?
		var name: String?
		var fullName: String?
		var description: String?
		var homepage: String?
		var owner: Owner?
		struct Owner: Decodable { var login: String?; var avatarUrl: URL? }
	}
	struct APIRelease: Decodable {
		var tagName: String
		var name: String?
		var body: String?
		var draft: Bool?
		var prerelease: Bool?
		var publishedAt: String?
		var htmlUrl: URL?
		var assets: [Asset]?
		struct Asset: Decodable {
			var name: String
			var size: Int64?
			var browserDownloadUrl: URL?
			/// Real per-asset download count from the GitHub API
			/// (download_count, snake-case converted).
			var downloadCount: Int64?
		}
	}

	/// Builds an ASRepository from GitHub API payloads. Pure and
	/// testable: feed it the JSON of GET /repos/{o}/{r} and
	/// GET /repos/{o}/{r}/releases.
	public static func repository(
		ref: RepoRef,
		repoData: Data?,
		releasesData: Data,
		readme: String? = nil
	) throws -> ASRepository {
		try JSONDecoder().decode(ASRepository.self, from: repositoryData(
			ref: ref, repoData: repoData,
			releasesData: releasesData, readme: readme))
	}

	/// Same conversion as `repository(...)`, returning the source JSON
	/// so callers can cache it like any other source. Without caching,
	/// every launch burned 2 unauthenticated GitHub API calls per
	/// GitHub source until the 60/hour limit ran out and the sources
	/// silently showed empty.
	public static func repositoryData(
		ref: RepoRef,
		repoData: Data?,
		releasesData: Data,
		readme: String? = nil
	) throws -> Data {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		let releases = try decoder.decode([APIRelease].self, from: releasesData)
		let info = repoData.flatMap { try? decoder.decode(APIRepo.self, from: $0) }
		let branch = info?.defaultBranch ?? "main"
		let images = readmeImages(readme ?? "", ref: ref, branch: branch)
		let socialPreview = URL(string:
			"https://opengraph.githubassets.com/1/\(ref.slug)")!
		let screenshots = images.screenshots.isEmpty
			? [socialPreview] : images.screenshots
		let icon = images.icon ?? info?.owner?.avatarUrl

		// Group IPA assets across releases by normalised asset name,
		// so each app carries its full version history.
		struct Entry { var displayName: String; var versions: [[String: Any]]; var beta: Bool; var downloads: Int64 = 0 }
		var order: [String] = []
		var grouped: [String: Entry] = [:]
		var news: [[String: Any]] = []

		for release in releases where release.draft != true {
			let version = release.tagName.hasPrefix("v")
				? String(release.tagName.dropFirst()) : release.tagName
			let ipas = (release.assets ?? []).filter {
				$0.name.lowercased().hasSuffix(".ipa") && $0.browserDownloadUrl != nil
			}
			if !ipas.isEmpty {
				news.append([
					"identifier": "\(ref.slug)-\(release.tagName)",
					"title": release.name?.isEmpty == false ? release.name! : release.tagName,
					"caption": String((release.body ?? "").prefix(280)),
					"date": release.publishedAt ?? "",
					"url": release.htmlUrl?.absoluteString ?? ref.webURL.absoluteString,
					"imageURL": screenshots.first?.absoluteString ?? "",
					"notify": release.prerelease != true,
				])
			}
			for asset in ipas {
				let stem = String(asset.name.dropLast(4))
				let key = stem.lowercased()
					.replacingOccurrences(of: "[0-9]+(\\.[0-9]+)*", with: "",
										  options: .regularExpression)
					.trimmingCharacters(in: CharacterSet(charactersIn: "-_ ."))
				var entry = grouped[key] ?? Entry(
					displayName: stem, versions: [], beta: release.prerelease == true)
				if grouped[key] == nil { order.append(key) }
				entry.downloads += asset.downloadCount ?? 0
				entry.versions.append([
					"downloadCount": asset.downloadCount ?? 0,
					"version": version,
					"date": release.publishedAt ?? "",
					"localizedDescription": release.body ?? "",
					"downloadURL": asset.browserDownloadUrl!.absoluteString,
					"size": asset.size ?? 0,
				])
				grouped[key] = entry
			}
		}

		guard !order.isEmpty else {
			throw NSError(domain: "GitHubSource", code: 1, userInfo: [
				NSLocalizedDescriptionKey:
					"No IPA assets found in \(ref.slug) releases."])
		}

		let apps: [[String: Any]] = order.map { key in
			let entry = grouped[key]!
			return [
				"name": entry.displayName,
				"bundleIdentifier": "github.\(ref.owner).\(ref.repo).\(key)"
					.lowercased()
					.replacingOccurrences(of: "[^a-z0-9.]", with: "-",
										  options: .regularExpression),
				"developerName": info?.owner?.login ?? ref.owner,
				"subtitle": "GitHub · \(ref.slug)",
				"localizedDescription": info?.description ?? "",
				"iconURL": icon?.absoluteString ?? "",
				"screenshotURLs": screenshots.map(\.absoluteString),
				"beta": entry.beta,
				"downloadCount": entry.downloads,
				"versions": entry.versions,
			]
		}

		let json: [String: Any] = [
			"identifier": "github.\(ref.slug.lowercased())",
			"name": info?.name ?? ref.repo,
			"subtitle": "GitHub Releases · \(ref.slug)",
			"description": info?.description ?? "",
			"website": ref.webURL.absoluteString,
			"iconURL": icon?.absoluteString ?? "",
			"apps": apps,
			"news": news,
		]
		return try JSONSerialization.data(withJSONObject: json)
	}

	/// Extracts project images from README markdown/HTML: screenshots
	/// for the app detail page plus an icon/logo candidate. Badges,
	/// download buttons and counters are filtered out; relative paths
	/// resolve against raw.githubusercontent.com.
	public static func readmeImages(
		_ markdown: String, ref: RepoRef, branch: String
	) -> (icon: URL?, screenshots: [URL]) {
		var candidates: [(alt: String, raw: String, loc: Int)] = []
		func collect(_ pattern: String, altGroup: Int, urlGroup: Int) {
			guard let regex = try? NSRegularExpression(
				pattern: pattern, options: [.caseInsensitive]) else { return }
			let range = NSRange(markdown.startIndex..., in: markdown)
			for match in regex.matches(in: markdown, range: range) {
				func group(_ i: Int) -> String {
					guard i < match.numberOfRanges,
						  let r = Range(match.range(at: i), in: markdown)
					else { return "" }
					return String(markdown[r])
				}
				candidates.append((group(altGroup), group(urlGroup), match.range.location))
			}
		}
		// ![alt](url "title") and ![alt](<url>)
		collect(#"!\[([^\]]*)\]\(\s*<?([^\s)>]+)>?(?:\s+"[^"]*")?\s*\)"#, altGroup: 1, urlGroup: 2)
		// <img src="url" alt="..."> / alt before src
		collect(#"<img[^>]+src=["']([^"']+)["'][^>]*?(?:alt=["']([^"']*)["'])?"#, altGroup: 2, urlGroup: 1)
		collect(#"<img[^>]+alt=["']([^"']*)["'][^>]+src=["']([^"']+)["']"#, altGroup: 1, urlGroup: 2)
		// Reference style: ![alt][id] with [id]: url
		var refs: [String: String] = [:]
		collect(#"(?m)^\[([^\]]+)\]:\s*<?([^\s>]+)>?"#, altGroup: 1, urlGroup: 2)
		for c in candidates where !c.alt.isEmpty { refs[c.alt.lowercased()] = c.raw }
		var refImages: [(alt: String, raw: String, loc: Int)] = []
		if let regex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\[([^\]]+)\]"#) {
			let range = NSRange(markdown.startIndex..., in: markdown)
			for match in regex.matches(in: markdown, range: range) {
				let alt = Range(match.range(at: 1), in: markdown).map { String(markdown[$0]) } ?? ""
				let id = Range(match.range(at: 2), in: markdown).map { String(markdown[$0]) } ?? ""
				if let raw = refs[id.lowercased()] { refImages.append((alt, raw, match.range.location)) }
			}
		}
		candidates = (candidates + refImages).sorted { $0.loc < $1.loc }

		let base = URL(string:
			"https://raw.githubusercontent.com/\(ref.slug)/\(branch)/")!
		var icon: URL?
		var screenshots: [URL] = []
		var seen = Set<String>()
		for candidate in candidates {
			var raw = candidate.raw.trimmingCharacters(
				in: CharacterSet(charactersIn: " \t\"'<>"))
			guard !raw.isEmpty, !raw.hasPrefix("data:") else { continue }
			// github.com/.../blob/<branch>/<path> -> raw
			if raw.contains("github.com/"), raw.contains("/blob/") {
				raw = raw.replacingOccurrences(
					of: "https://github.com/", with: "https://raw.githubusercontent.com/")
					.replacingOccurrences(of: "/blob/", with: "/")
			}
			guard let url = URL(string: raw, relativeTo: base)?.absoluteURL,
				  url.scheme == "https" || url.scheme == "http"
			else { continue }
			let lower = url.absoluteString.lowercased()
			let alt = candidate.alt.lowercased()
			let file = url.lastPathComponent.lowercased()
			let ext = url.pathExtension.lowercased()
			// Filter badges, counters, download/store buttons, sponsors.
			let badgeHosts = ["img.shields.io", "shields.io", "badgen.net",
				"codecov.io", "coveralls.io", "badge.fury.io",
				"api.codacy.com", "sonarcloud.io", "hits.seeyoufarm.com",
				"visitor-badge", "star-history.com", "opencollective.com"]
			if badgeHosts.contains(where: { lower.contains($0) }) { continue }
			if lower.contains("/badge") || file.contains("badge")
				|| lower.contains("actions/workflows") { continue }
			if lower.contains("/download/") || alt.hasPrefix("get it")
				|| alt.hasPrefix("download") || alt.contains("add to altstore")
				|| alt.contains("install with") { continue }
			guard ["png", "jpg", "jpeg", "webp", "gif", "avif"].contains(ext)
			else { continue }
			guard seen.insert(lower).inserted else { continue }
			let isIcon = file.contains("icon") || file.contains("logo")
				|| alt.contains("icon") || alt.contains("logo")
			if isIcon {
				if icon == nil { icon = url }
				continue
			}
			if screenshots.count < 12 { screenshots.append(url) }
		}
		return (icon, screenshots)
	}

	/// Fetches repo info + releases (up to 100) from the public
	/// GitHub API and converts them to a source. No token needed
	/// for public repos; rate limits apply unauthenticated.
	public static func fetch(_ ref: RepoRef,
							 token: String? = nil) async throws -> ASRepository {
		try await fetchWithData(ref, token: token).repository
	}

	/// Fetch plus the cacheable source JSON (see `repositoryData`).
	/// `token` is the user's optional GitHub token (Keychain, set in
	/// Settings > Sources > GitHub Token): it lifts the API limit
	/// from 60 to 5,000 requests/hour and unlocks private repos.
	public static func fetchWithData(
		_ ref: RepoRef, token: String? = nil
	) async throws -> (repository: ASRepository, data: Data) {
		func get(_ path: String, accept: String = "application/vnd.github+json")
			async throws -> Data {
			var request = URLRequest(
				url: URL(string: "https://api.github.com\(path)")!)
			request.setValue(accept, forHTTPHeaderField: "Accept")
			if let token, !token.isEmpty {
				request.setValue("Bearer \(token)",
								 forHTTPHeaderField: "Authorization")
			}
			request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
			let (data, response) = try await URLSession.shared.data(for: request)
			if let http = response as? HTTPURLResponse, http.statusCode != 200 {
				let hasToken = token?.isEmpty == false
				let message: String
				switch http.statusCode {
				case 401:
					message = "GitHub rejected your token for \(ref.slug). "
						+ "Check it in Settings > Sources > GitHub Token "
						+ "(it may have expired), then save a new one."
				case 403, 429:
					message = hasToken
						? "GitHub API rate limit reached for \(ref.slug) even with your token. Try again in a while."
						: "GitHub API rate limit reached for \(ref.slug) (60/hour without a token). "
							+ "Add a token in Settings > Sources > GitHub Token to raise it to 5,000/hour, or try again later."
				case 404:
					message = hasToken
						? "GitHub repository \(ref.slug) not found, or your token has no access to it. Check the name and the token's repository access."
						: "GitHub repository \(ref.slug) not found. If it is private, add a token with access to it in Settings > Sources > GitHub Token."
				default:
					message = "GitHub API error \(http.statusCode) for \(ref.slug)."
				}
				throw NSError(domain: "GitHubSource", code: http.statusCode,
							  userInfo: [NSLocalizedDescriptionKey: message])
			}
			return data
		}
		async let repoData = try? await get("/repos/\(ref.slug)")
		let releasesData = try await get("/repos/\(ref.slug)/releases?per_page=100")
		let repo = await repoData
		let branch: String = {
			guard let repo else { return "main" }
			let decoder = JSONDecoder()
			decoder.keyDecodingStrategy = .convertFromSnakeCase
			return (try? decoder.decode(APIRepo.self, from: repo))?
				.defaultBranch ?? "main"
		}()
		// README via raw host: no extra GitHub API quota. With a
		// token, the API README endpoint also covers private repos.
		var readme: String?
		if token?.isEmpty == false,
		   let data = try? await get("/repos/\(ref.slug)/readme",
				accept: "application/vnd.github.raw+json") {
			readme = String(data: data, encoding: .utf8)
		}
		for name in ["README.md", "readme.md", "README.markdown", "README"]
		where readme == nil {
			let url = URL(string:
				"https://raw.githubusercontent.com/\(ref.slug)/\(branch)/\(name)")!
			if let (data, response) = try? await URLSession.shared.data(from: url),
			   (response as? HTTPURLResponse)?.statusCode == 200,
			   let text = String(data: data, encoding: .utf8) {
				readme = text; break
			}
		}
		let data = try repositoryData(ref: ref, repoData: repo,
									  releasesData: releasesData, readme: readme)
		return (try JSONDecoder().decode(ASRepository.self, from: data), data)
	}
}
