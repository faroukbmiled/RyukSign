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

	/// Recognises github.com/owner/repo URLs (with or without scheme,
	/// trailing .git, /releases, query or fragment). Returns nil for
	/// anything else, including raw file / AltStore JSON links.
	public static func parse(_ urlString: String) -> RepoRef? {
		var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		if !s.contains("://") { s = "https://" + s }
		guard let url = URL(string: s),
			  let host = url.host?.lowercased(),
			  host == "github.com" || host == "www.github.com"
		else { return nil }
		let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
		guard parts.count >= 2 else { return nil }
		// Only repo root or its releases pages count as a repo source;
		// deeper links (blob/raw/issues/...) keep their old behaviour.
		if parts.count > 2 {
			guard parts[2] == "releases" else { return nil }
		}
		var repo = parts[1]
		if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
		guard !parts[0].isEmpty, !repo.isEmpty else { return nil }
		return RepoRef(owner: parts[0], repo: repo)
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
		struct Entry { var displayName: String; var versions: [[String: Any]]; var beta: Bool }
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
				entry.versions.append([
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
	public static func fetch(_ ref: RepoRef) async throws -> ASRepository {
		try await fetchWithData(ref).repository
	}

	/// Fetch plus the cacheable source JSON (see `repositoryData`).
	public static func fetchWithData(
		_ ref: RepoRef
	) async throws -> (repository: ASRepository, data: Data) {
		func get(_ path: String) async throws -> Data {
			var request = URLRequest(
				url: URL(string: "https://api.github.com\(path)")!)
			request.setValue("application/vnd.github+json",
							 forHTTPHeaderField: "Accept")
			request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
			let (data, response) = try await URLSession.shared.data(for: request)
			if let http = response as? HTTPURLResponse, http.statusCode != 200 {
				throw NSError(domain: "GitHubSource", code: http.statusCode,
							  userInfo: [NSLocalizedDescriptionKey:
								http.statusCode == 404
									? "GitHub repository \(ref.slug) not found (or private)."
									: http.statusCode == 403 || http.statusCode == 429
										? "GitHub API rate limit reached for \(ref.slug). Try again in a while."
										: "GitHub API error \(http.statusCode) for \(ref.slug)."])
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
		// README via raw host: no extra GitHub API quota.
		var readme: String?
		for name in ["README.md", "readme.md", "README.markdown", "README"] {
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
