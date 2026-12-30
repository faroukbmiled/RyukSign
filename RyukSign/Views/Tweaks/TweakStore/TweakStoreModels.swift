import Foundation
import SWCompression
import Security

// Tweak Store (v6.6): Cydia/Sileo APT sources + GitHub releases.
// Paid packages stay behind the store's own login/purchase — no bypass.

enum TweakSourceKind: String, Codable, CaseIterable {
	case cydia, sileo, github, iconThemes
	var label: String {
		switch self {
		case .cydia: return "Cydia"
		case .sileo: return "Sileo"
		case .github: return "GitHub"
		case .iconThemes: return "Icon Themes"
		}
	}
}

struct TweakSource: Codable, Identifiable, Equatable, Hashable {
	var id: UUID = UUID()
	var name: String
	var url: URL
	var kind: TweakSourceKind
	var requiresLogin: Bool = false

	static let defaults: [TweakSource] = [
		.init(name: "Check0ver", url: URL(string: "https://check0ver.com/")!, kind: .sileo),
		.init(name: "Havoc", url: URL(string: "https://havoc.app/")!, kind: .sileo, requiresLogin: true),
		.init(name: "Chariz", url: URL(string: "https://repo.chariz.com/")!, kind: .sileo, requiresLogin: true),
		.init(name: "Twickd", url: URL(string: "https://repo.twickd.com/")!, kind: .sileo),
		.init(name: "SparkDev", url: URL(string: "https://sparkdev.me/")!, kind: .sileo),
		.init(name: "BigBoss", url: URL(string: "http://apt.thebigboss.org/repofiles/cydia/")!, kind: .cydia),
	]
}

struct StorePackage: Identifiable, Equatable {
	var packageID: String
	var name: String
	var version: String
	var architecture: String
	var section: String
	var description: String
	var filename: String
	var size: Int64
	var depends: [String]
	var source: TweakSource
	var directURL: URL?

	var id: String { source.name + "|" + packageID + "|" + version }
	var isTheme: Bool {
		section.localizedCaseInsensitiveContains("theme")
			|| packageID.localizedCaseInsensitiveContains("theme")
	}
	var downloadURL: URL {
		if let directURL { return directURL }
		if filename.hasPrefix("http"), let u = URL(string: filename) { return u }
		return source.url.appendingPathComponent(filename)
	}
	var archOK: Bool {
		["iphoneos-arm64", "iphoneos-arm64e", "all", ""].contains(architecture.lowercased())
	}
	var jailbreakDeps: [String] {
		let keys = ["mobilesubstrate", "ellekit", "preferenceloader", "snowboard", "libhooker", "substrate"]
		return depends.filter { d in keys.contains { d.lowercased().contains($0) } }
	}
	var sizeText: String {
		size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : ""
	}
}

struct PreInjectionReport {
	var archOK: Bool
	var jailbreakDeps: [String]
	var warnings: [String]
	var canInject: Bool { archOK }

	static func check(_ p: StorePackage) -> PreInjectionReport {
		var w: [String] = []
		if !p.archOK {
			w.append("Architecture \(p.architecture) is not arm64 — it will not load on this iPhone.")
		}
		if !p.jailbreakDeps.isEmpty {
			w.append("Needs jailbreak libraries: \(p.jailbreakDeps.joined(separator: ", ")). ElleKit is added automatically when injecting; other libraries must be injected too.")
		}
		if p.isTheme {
			w.append("Icon theme: applies through Icon Themes, not dylib injection.")
		}
		if p.source.requiresLogin {
			w.append("\(p.source.name) packages may need your own account/purchase. Sign in from the source row; paid downloads use the store's signed link.")
		}
		return .init(archOK: p.archOK, jailbreakDeps: p.jailbreakDeps, warnings: w)
	}
}

enum APTParser {
	static func parse(_ text: String, source: TweakSource) -> [StorePackage] {
		text.components(separatedBy: "\n\n").compactMap { stanza in
			var f: [String: String] = [:]
			var key: String?
			for line in stanza.split(separator: "\n", omittingEmptySubsequences: false) {
				if line.hasPrefix(" "), let k = key {
					f[k, default: ""] += "\n" + line.dropFirst()
				} else if let i = line.firstIndex(of: ":") {
					key = String(line[..<i])
					f[key!] = String(line[line.index(after: i)...]).trimmingCharacters(in: .whitespaces)
				}
			}
			guard let id = f["Package"], let fn = f["Filename"] else { return nil }
			return StorePackage(
				packageID: id, name: f["Name"] ?? id, version: f["Version"] ?? "",
				architecture: f["Architecture"] ?? "", section: f["Section"] ?? "",
				description: f["Description"] ?? "", filename: fn,
				size: Int64(f["Size"] ?? "") ?? 0,
				depends: (f["Depends"] ?? "").split(separator: ",").map {
					String($0).trimmingCharacters(in: .whitespaces)
				},
				source: source, directURL: nil)
		}
	}
}

// MARK: - Store account token (Keychain)

enum TweakStoreAccount {
	static func token(for source: TweakSource) -> String? {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: "WasmSign.TweakStore",
			kSecAttrAccount as String: source.name,
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne,
		]
		var item: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
			let data = item as? Data else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func save(token: String, for source: TweakSource) {
		let base: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: "WasmSign.TweakStore",
			kSecAttrAccount as String: source.name,
		]
		SecItemDelete(base as CFDictionary)
		guard !token.isEmpty else { return }
		var add = base
		add[kSecValueData as String] = Data(token.utf8)
		SecItemAdd(add as CFDictionary, nil)
	}
}

// MARK: - Fetching

enum TweakStoreService {
	static func fetchPackages(source: TweakSource) async throws -> [StorePackage] {
		// Detached: downloading + parsing a big APT index
		// (BigBoss is thousands of stanzas) on the main
		// actor froze the store while it loaded.
		try await Task.detached(priority: .userInitiated) {
			switch source.kind {
			case .github:
				return try await fetchGitHub(source: source)
			case .cydia, .sileo, .iconThemes:
				return try await fetchAPT(source: source)
			}
		}.value
	}

	private static func request(_ url: URL, source: TweakSource) -> URLRequest {
		var r = URLRequest(url: url)
		r.setValue("Sileo/2.5 CFNetwork", forHTTPHeaderField: "User-Agent")
		r.setValue("iphoneos-arm64", forHTTPHeaderField: "X-Machine")
		if let token = TweakStoreAccount.token(for: source), !token.isEmpty {
			r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		}
		return r
	}

	private static func fetchAPT(source: TweakSource) async throws -> [StorePackage] {
		// Prefer compressed index; fall back to plain Packages.
		for name in ["Packages.gz", "Packages"] {
			let url = source.url.appendingPathComponent(name)
			guard let (data, response) = try? await URLSession.shared.data(for: request(url, source: source)),
				(response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty
			else { continue }
			let text: String?
			if name.hasSuffix(".gz") {
				text = (try? GzipArchive.unarchive(archive: data)).flatMap {
					String(data: $0, encoding: .utf8)
				}
			} else {
				text = String(data: data, encoding: .utf8)
			}
			if let text {
				let pkgs = APTParser.parse(text, source: source)
				if !pkgs.isEmpty { return pkgs }
			}
		}
		throw URLError(.badServerResponse)
	}

	private struct GHRelease: Decodable {
		struct Asset: Decodable {
			var name: String
			var size: Int64
			var browser_download_url: String
		}
		var tag_name: String
		var name: String?
		var body: String?
		var assets: [Asset]
	}

	private static func fetchGitHub(source: TweakSource) async throws -> [StorePackage] {
		// Source URL is https://github.com/owner/repo
		let parts = source.url.pathComponents.filter { $0 != "/" }
		guard parts.count >= 2,
			let api = URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases?per_page=20")
		else { throw URLError(.badURL) }
		var r = URLRequest(url: api)
		r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		let (data, response) = try await URLSession.shared.data(for: r)
		guard (response as? HTTPURLResponse)?.statusCode == 200 else {
			throw URLError(.badServerResponse)
		}
		let releases = try JSONDecoder().decode([GHRelease].self, from: data)
		var out: [StorePackage] = []
		for rel in releases {
			for asset in rel.assets where asset.name.hasSuffix(".deb") || asset.name.hasSuffix(".dylib") {
				out.append(StorePackage(
					packageID: asset.name, name: rel.name ?? asset.name,
					version: rel.tag_name, architecture: "iphoneos-arm64",
					section: "GitHub", description: rel.body ?? "",
					filename: asset.name, size: asset.size, depends: [],
					source: source, directURL: URL(string: asset.browser_download_url)))
			}
		}
		return out
	}

	/// Downloads the package file and saves it into the existing tweaks library.
	@discardableResult
	static func downloadAndSave(_ package: StorePackage) async throws -> ManagedTweak {
		let (tmp, response) = try await URLSession.shared.download(for: request(package.downloadURL, source: package.source))
		guard (response as? HTTPURLResponse)?.statusCode == 200 else {
			throw URLError(.badServerResponse)
		}
		let ext = package.downloadURL.pathExtension.isEmpty ? "deb" : package.downloadURL.pathExtension
		let dest = FileManager.default.temporaryDirectory
			.appendingPathComponent(package.packageID.replacingOccurrences(of: "/", with: "-"))
			.appendingPathExtension(ext)
		try? FileManager.default.removeItem(at: dest)
		try FileManager.default.moveItem(at: tmp, to: dest)
		let saved = await MainActor.run {
			TweakManager.shared.addTweak(name: package.name, from: dest, versionLabel: package.version)
		}
		guard let saved else { throw URLError(.cannotCreateFile) }
		return saved
	}
}
