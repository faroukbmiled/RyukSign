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

struct StorePackage: Identifiable, Equatable, Codable {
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
	// Package images, only when the source actually
	// provides them (Mustafa, 2026-12-30): APT Icon /
	// Depiction / SileoDepiction / Screenshot(s) fields,
	// GitHub release-body images. Empty/nil hides every
	// image surface — never a broken placeholder.
	var iconURL: URL? = nil
	var depictionURL: URL? = nil
	var sileoDepictionURL: URL? = nil
	var screenshotURLs: [URL] = []
	/// `Tag: cydia::commercial` — paid package behind
	/// the store's payment provider (Chariz/Havoc).
	var isCommercial: Bool = false
	/// Real release date of this exact version, only
	/// when the source states it (APT Date-like field,
	/// GitHub release published_at). Nil = unknown;
	/// the detail page may fill it from the file's
	/// real Last-Modified header. Never invented.
	var versionDate: Date? = nil

	var id: String { source.name + "|" + packageID + "|" + version }
	/// Unique per downloadable build (architecture
	/// variants share `id`): version-picker identity.
	var versionRowID: String { id + "|" + architecture + "|" + filename }
	var isTheme: Bool {
		section.localizedCaseInsensitiveContains("theme")
			|| packageID.localizedCaseInsensitiveContains("theme")
	}
	var downloadURL: URL {
		if let directURL { return directURL }
		if filename.hasPrefix("http"), let u = URL(string: filename) { return u }
		return source.url.appendingPathComponent(filename)
	}
	// Architecture is plain metadata only: every package downloads
	// normally whatever its architecture (Mustafa, 2026-12-30).
	var jailbreakDeps: [String] {
		let keys = ["mobilesubstrate", "ellekit", "preferenceloader", "snowboard", "libhooker", "substrate"]
		return depends.filter { d in keys.contains { d.lowercased().contains($0) } }
	}
	var sizeText: String {
		size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : ""
	}
}

/// Debian/APT version ordering (dpkg algorithm):
/// epoch, upstream, revision; `~` sorts before
/// everything, digit runs compare numerically.
/// Plain string compare put v3.10 before v3.9 and
/// could crown an old build as "latest".
enum DebianVersion {
	static func compare(_ a: String, _ b: String) -> ComparisonResult {
		let (epochA, restA) = _splitEpoch(a)
		let (epochB, restB) = _splitEpoch(b)
		if epochA != epochB {
			return epochA < epochB ? .orderedAscending : .orderedDescending
		}
		let (upA, revA) = _splitRevision(restA)
		let (upB, revB) = _splitRevision(restB)
		let upstream = _comparePart(upA, upB)
		if upstream != .orderedSame { return upstream }
		return _comparePart(revA, revB)
	}

	private static func _splitEpoch(_ v: String) -> (Int, String) {
		guard let colon = v.firstIndex(of: ":"),
			let epoch = Int(v[..<colon]) else { return (0, v) }
		return (epoch, String(v[v.index(after: colon)...]))
	}

	private static func _splitRevision(_ v: String) -> (String, String) {
		guard let dash = v.lastIndex(of: "-") else { return (v, "") }
		return (String(v[..<dash]), String(v[v.index(after: dash)...]))
	}

	private static func _order(_ c: Character?) -> Int {
		guard let c else { return 0 }
		if c == "~" { return -1 }
		if c.isNumber { return 0 }
		if c.isLetter { return Int(c.unicodeScalars.first?.value ?? 0) }
		return Int(c.unicodeScalars.first?.value ?? 0) + 256
	}

	private static func _comparePart(_ a: String, _ b: String) -> ComparisonResult {
		var ia = a.startIndex, ib = b.startIndex
		while ia < a.endIndex || ib < b.endIndex {
			// Non-digit run.
			while (ia < a.endIndex && !a[ia].isNumber)
				|| (ib < b.endIndex && !b[ib].isNumber) {
				let oa = _order(ia < a.endIndex ? a[ia] : nil)
				let ob = _order(ib < b.endIndex ? b[ib] : nil)
				if oa != ob {
					return oa < ob ? .orderedAscending : .orderedDescending
				}
				if ia < a.endIndex { ia = a.index(after: ia) }
				if ib < b.endIndex { ib = b.index(after: ib) }
			}
			// Digit run: skip leading zeros, longer wins,
			// else first differing digit decides.
			while ia < a.endIndex && a[ia] == "0" { ia = a.index(after: ia) }
			while ib < b.endIndex && b[ib] == "0" { ib = b.index(after: ib) }
			var firstDiff = 0
			while ia < a.endIndex && ib < b.endIndex
				&& a[ia].isNumber && b[ib].isNumber {
				if firstDiff == 0, a[ia] != b[ib] {
					firstDiff = a[ia] < b[ib] ? -1 : 1
				}
				ia = a.index(after: ia)
				ib = b.index(after: ib)
			}
			if ia < a.endIndex && a[ia].isNumber { return .orderedDescending }
			if ib < b.endIndex && b[ib].isNumber { return .orderedAscending }
			if firstDiff != 0 {
				return firstDiff < 0 ? .orderedAscending : .orderedDescending
			}
		}
		return .orderedSame
	}
}

extension StorePackage {
	/// Newest first; ties (same version, other
	/// architecture/source) prefer a real icon, then
	/// source name, so the representative row is stable.
	static func newestFirst(_ a: StorePackage, _ b: StorePackage) -> Bool {
		let order = DebianVersion.compare(a.version, b.version)
		if order != .orderedSame { return order == .orderedDescending }
		if (a.iconURL != nil) != (b.iconURL != nil) { return a.iconURL != nil }
		if a.source.name != b.source.name { return a.source.name < b.source.name }
		return a.architecture < b.architecture
	}
}

struct PreInjectionReport {
	// No architecture verdicts: downloading/saving is never gated,
	// flagged or warned on architecture. Warnings below are factual
	// and non-blocking (jailbreak libraries, store sign-in).
	var isTheme: Bool
	var jailbreakDeps: [String]
	var warnings: [String]

	static func check(_ p: StorePackage) -> PreInjectionReport {
		var w: [String] = []
		if !p.jailbreakDeps.isEmpty {
			w.append("Needs jailbreak libraries: \(p.jailbreakDeps.joined(separator: ", ")). ElleKit is added automatically when injecting; other libraries must be injected too.")
		}
		if p.source.requiresLogin {
			w.append("\(p.source.name) packages may need your own account/purchase. Sign in from the source row; paid downloads use the store's signed link.")
		}
		return .init(isTheme: p.isTheme,
					 jailbreakDeps: p.jailbreakDeps, warnings: w)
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
			// Image fields are spelled inconsistently
			// across repos, so look them up case-insensitively.
			var lower: [String: String] = [:]
			for (k, v) in f { lower[k.lowercased()] = v }
			func field(_ names: [String]) -> String? {
				for name in names {
					if let v = lower[name], !v.isEmpty { return v }
				}
				return nil
			}
			// Screenshot/Screenshots may carry several URLs
			// separated by spaces, commas or continuation lines.
			let screenshots = [field(["screenshot"]), field(["screenshots"])]
				.compactMap { $0 }
				.flatMap {
					$0.components(separatedBy: CharacterSet.whitespacesAndNewlines
						.union(CharacterSet(charactersIn: ",")))
				}
				.compactMap { resolveImageURL($0, base: source.url) }
			return StorePackage(
				packageID: id, name: f["Name"] ?? id, version: f["Version"] ?? "",
				architecture: f["Architecture"] ?? "", section: f["Section"] ?? "",
				description: f["Description"] ?? "", filename: fn,
				size: Int64(f["Size"] ?? "") ?? 0,
				depends: (f["Depends"] ?? "").split(separator: ",").map {
					String($0).trimmingCharacters(in: .whitespaces)
				},
				source: source, directURL: nil,
				iconURL: field(["icon"]).flatMap { resolveImageURL($0, base: source.url) },
				depictionURL: field(["depiction"]).flatMap { resolveImageURL($0, base: source.url) },
				sileoDepictionURL: field(["sileodepiction"]).flatMap { resolveImageURL($0, base: source.url) },
				screenshotURLs: Array(screenshots.prefix(12)),
				// Real paid metadata only: the APT Tag
				// field's commercial token (Chariz/Havoc
				// spell it `cydia::commercial`, some
				// repos plain `commercial`). Never
				// inferred from source or name.
				isCommercial: (lower["tag"] ?? "").lowercased()
					.split(whereSeparator: { $0 == "," || $0 == " " })
					.contains { $0 == "cydia::commercial" || $0 == "commercial" },
				versionDate: field(["date", "created-at", "created_at",
									"created", "last-modified",
									"updated-at", "updated_at", "timestamp"])
					.flatMap(parseVersionDate))
		}
	}

	/// Parse a source-stated version date: ISO 8601,
	/// `yyyy-MM-dd[ HH:mm:ss]`, RFC 1123/2822, or a
	/// Unix timestamp. Anything else is nil — a date
	/// is shown only when the source really states it.
	static func parseVersionDate(_ raw: String) -> Date? {
		let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !value.isEmpty else { return nil }
		if let seconds = Double(value), seconds > 946_684_800 {
			// Seconds, or milliseconds when far future.
			let date = Date(timeIntervalSince1970:
				seconds > 4_102_444_800 ? seconds / 1000 : seconds)
			return date <= Date().addingTimeInterval(7 * 86_400) ? date : nil
		}
		let iso = ISO8601DateFormatter()
		iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		if let date = iso.date(from: value) { return date }
		iso.formatOptions = [.withInternetDateTime]
		if let date = iso.date(from: value) { return date }
		for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd",
					   "EEE, dd MMM yyyy HH:mm:ss zzz",
					   "EEE, dd MMM yyyy HH:mm:ss Z",
					   "dd MMM yyyy HH:mm:ss zzz"] {
			let formatter = DateFormatter()
			formatter.locale = Locale(identifier: "en_US_POSIX")
			formatter.timeZone = TimeZone(secondsFromGMT: 0)
			formatter.dateFormat = format
			if let date = formatter.date(from: value) { return date }
		}
		return nil
	}

	/// Absolute http(s) URL for an image/depiction field,
	/// resolving relative paths against the repo. Anything
	/// else (file:, data:, junk) is dropped, never shown.
	static func resolveImageURL(_ raw: String, base: URL) -> URL? {
		let trimmed = raw.trimmingCharacters(
			in: CharacterSet.whitespacesAndNewlines
				.union(CharacterSet(charactersIn: "<>\"'")))
		guard !trimmed.isEmpty,
			let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
			let scheme = url.scheme?.lowercased(),
			scheme == "http" || scheme == "https",
			url.host != nil
		else { return nil }
		return url
	}
}

// MARK: - Store account (Keychain)

/// Real store sign-in (Mustafa, 2026-12-30): the Sileo
/// Payment Providers API that Chariz, Havoc and every
/// other payment repo implement. The repo publishes
/// `payment_endpoint` (plain-text HTTPS vendor base);
/// sign-in happens on the vendor's own page in an
/// ASWebAuthenticationSession (`/authenticate?udid=&model=`)
/// and returns `sileo://authentication_success?token=…&
/// payment_secret=…`. Token + secret live only in the
/// Keychain, are never logged, and only ever travel in
/// POST bodies to that vendor endpoint. Paid downloads
/// call `/package/<id>/authorize_download` and fetch the
/// one-time signed URL — no bypass: the vendor decides
/// from the user's own purchases.
enum TweakStoreAccount {
	private static let _service = "WasmSign.TweakStore"

	private static func _accountKey(_ source: TweakSource) -> String {
		source.url.host?.lowercased() ?? source.name
	}

	private static func _read(_ account: String) -> String? {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: _service,
			kSecAttrAccount as String: account,
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne,
		]
		var item: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
			let data = item as? Data, !data.isEmpty
		else { return nil }
		return String(data: data, encoding: .utf8)
	}

	private static func _write(_ value: String?, account: String,
							   userPresence: Bool = false) {
		let base: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: _service,
			kSecAttrAccount as String: account,
		]
		SecItemDelete(base as CFDictionary)
		guard let value, !value.isEmpty else { return }
		var add = base
		add[kSecValueData as String] = Data(value.utf8)
		if userPresence,
			let access = SecAccessControlCreateWithFlags(
				nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
				.userPresence, nil) {
			// Payment secret: Face ID / Touch ID /
			// passcode to read, per the Sileo spec.
			add[kSecAttrAccessControl as String] = access
		} else {
			add[kSecAttrAccessible as String] =
				kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		}
		if SecItemAdd(add as CFDictionary, nil) != errSecSuccess,
			userPresence {
			// Access-control item refused (e.g. no
			// passcode set): keep the secret rather
			// than lose the sign-in entirely.
			add.removeValue(forKey: kSecAttrAccessControl as String)
			add[kSecAttrAccessible as String] =
				kSecAttrAccessibleWhenUnlockedThisDeviceOnly
			SecItemAdd(add as CFDictionary, nil)
		}
	}

	static func token(for source: TweakSource) -> String? {
		_read(_accountKey(source)) ?? _read(source.name)
	}

	static func save(token: String, for source: TweakSource) {
		_write(token.isEmpty ? nil : token, account: _accountKey(source))
		if _accountKey(source) != source.name {
			_write(nil, account: source.name)
		}
	}

	static func saveCredentials(token: String, paymentSecret: String?,
								endpoint: URL, for source: TweakSource) {
		save(token: token, for: source)
		_write(paymentSecret, account: _accountKey(source) + "|payment_secret",
			   userPresence: true)
		_write(endpoint.absoluteString, account: _accountKey(source) + "|endpoint")
	}

	static func paymentSecret(for source: TweakSource) -> String? {
		_read(_accountKey(source) + "|payment_secret")
	}

	static func endpoint(for source: TweakSource) -> URL? {
		_read(_accountKey(source) + "|endpoint").flatMap(URL.init(string:))
	}

	/// Display-only account summary (name/email/purchases)
	/// from /user_info. No secret material.
	struct UserSummary: Codable {
		var name: String = ""
		var email: String = ""
		var purchased: [String] = []
	}

	static func userSummary(for source: TweakSource) -> UserSummary? {
		guard let raw = _read(_accountKey(source) + "|user"),
			let data = raw.data(using: .utf8)
		else { return nil }
		return try? JSONDecoder().decode(UserSummary.self, from: data)
	}

	static func saveUserSummary(_ summary: UserSummary?, for source: TweakSource) {
		let raw = summary.flatMap {
			(try? JSONEncoder().encode($0)).flatMap {
				String(data: $0, encoding: .utf8)
			}
		}
		_write(raw, account: _accountKey(source) + "|user")
	}

	/// Real logout (Mustafa, 2026-12-31): nothing of the
	/// account stays saved — token, payment secret,
	/// endpoint, user summary, and every legacy key
	/// variant (host- and name-keyed) are deleted from
	/// the Keychain, so signing in again with ANY
	/// account starts completely clean.
	static func signOutLocally(for source: TweakSource) {
		for base in Set([_accountKey(source), source.name]) {
			for suffix in ["", "|payment_secret", "|endpoint", "|user"] {
				_write(nil, account: base + suffix)
			}
		}
	}

	/// Stable per-install device id in UDID shape (40 hex).
	/// A sideloaded app cannot read the real UDID; the
	/// vendor links this id to the account at sign-in and
	/// checks the same id on every later request, which
	/// is exactly how Sileo/Zebra device-linking works.
	/// Generated once, kept in the Keychain, never logged.
	static var deviceID: String {
		if let existing = _read("device-id") { return existing }
		let hex = UUID().uuidString.replacingOccurrences(of: "-", with: "")
			.lowercased()
		let id = hex + String(hex.prefix(8))
		_write(id, account: "device-id")
		return id
	}

	/// Hardware model, e.g. iPhone15,2.
	static var deviceModel: String {
		var info = utsname()
		uname(&info)
		return withUnsafeBytes(of: &info.machine) {
			String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
		}
	}
}

// MARK: - Payment provider client

enum TweakStorePayment {
	struct VendorInfo {
		var name: String = ""
		var bannerMessage: String = ""
		var bannerButton: String = ""
	}

	struct PackageInfo {
		var price: String = ""
		var purchased: Bool = false
		var available: Bool = true
		var error: String = ""
	}

	enum PaymentError: LocalizedError {
		case noEndpoint(String)
		case signInRequired(String)
		case vendor(String)
		case badResponse(String)

		var errorDescription: String? {
			switch self {
			case .noEndpoint(let name):
				return "\(name) does not publish a store sign-in endpoint, so in-app sign-in is not available for this source."
			case .signInRequired(let name):
				return "Sign in to \(name) first — this package needs your own account/purchase."
			case .vendor(let message):
				return message
			case .badResponse(let name):
				return "\(name) returned an unexpected response. Try again."
			}
		}
	}

	private static let _endpointLock = NSLock()
	private static var _endpoints: [String: URL?] = [:]

	/// `GET <repo>/payment_endpoint` → plain-text HTTPS
	/// vendor base URL. Nil = this repo has no store
	/// sign-in (free repos, GitHub, BigBoss…). Cached
	/// per launch; the signed-in endpoint is also kept
	/// in the Keychain beside the token.
	static func endpoint(for source: TweakSource) async -> URL? {
		guard source.kind == .sileo || source.kind == .cydia else { return nil }
		let key = source.url.absoluteString
		_endpointLock.lock()
		if let cached = _endpoints[key] {
			_endpointLock.unlock()
			return cached
		}
		_endpointLock.unlock()
		var found: URL?
		let url = source.url.appendingPathComponent("payment_endpoint")
		var request = URLRequest(url: url)
		request.timeoutInterval = 20
		request.setValue("Sileo/2.5 CFNetwork", forHTTPHeaderField: "User-Agent")
		if let (data, response) = try? await URLSession.shared.data(for: request),
			(response as? HTTPURLResponse)?.statusCode == 200,
			let text = String(data: data, encoding: .utf8) {
			let trimmed = text.trimmingCharacters(
				in: .whitespacesAndNewlines)
			if let vendor = URL(string: trimmed),
				vendor.scheme?.lowercased() == "https", vendor.host != nil {
				found = vendor
			}
		}
		if found == nil { found = TweakStoreAccount.endpoint(for: source) }
		_endpointLock.lock()
		_endpoints[key] = found
		_endpointLock.unlock()
		return found
	}

	static func vendorInfo(for source: TweakSource) async -> VendorInfo? {
		guard let endpoint = await endpoint(for: source) else { return nil }
		var request = URLRequest(
			url: endpoint.appendingPathComponent("info"))
		request.timeoutInterval = 20
		request.setValue("Sileo/2.5 CFNetwork", forHTTPHeaderField: "User-Agent")
		guard let (data, response) = try? await URLSession.shared.data(for: request),
			(response as? HTTPURLResponse)?.statusCode == 200,
			let json = try? JSONSerialization.jsonObject(with: data)
				as? [String: Any]
		else { return nil }
		let banner = json["authentication_banner"] as? [String: Any]
		return VendorInfo(
			name: json["name"] as? String ?? source.name,
			bannerMessage: banner?["message"] as? String ?? "",
			bannerButton: banner?["button"] as? String ?? "")
	}

	/// Sign-in page on the vendor's own site, device
	/// linked exactly like Sileo/Zebra do it.
	static func authenticateURL(endpoint: URL) -> URL? {
		var components = URLComponents(
			url: endpoint.appendingPathComponent("authenticate"),
			resolvingAgainstBaseURL: false)
		components?.queryItems = [
			URLQueryItem(name: "udid", value: TweakStoreAccount.deviceID),
			URLQueryItem(name: "model", value: TweakStoreAccount.deviceModel),
		]
		return components?.url
	}

	private static func _post(
		_ endpoint: URL, path: String, body: [String: Any],
		source: TweakSource
	) async throws -> [String: Any] {
		var request = URLRequest(
			url: endpoint.appendingPathComponent(path))
		request.httpMethod = "POST"
		request.timeoutInterval = 30
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.setValue("Sileo/2.5 CFNetwork", forHTTPHeaderField: "User-Agent")
		request.httpBody = try? JSONSerialization.data(withJSONObject: body)
		let (data, response) = try await URLSession.shared.data(for: request)
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		let json = (try? JSONSerialization.jsonObject(with: data))
			as? [String: Any] ?? [:]
		if let message = json["error"] as? String, !message.isEmpty {
			if (json["invalidate"] as? Bool) == true {
				TweakStoreAccount.signOutLocally(for: source)
			}
			throw PaymentError.vendor(message)
		}
		if (json["success"] as? Bool) == false {
			throw PaymentError.vendor(
				"\(source.name) refused the request. Sign in again and retry.")
		}
		guard status == 200 else {
			if status == 401 || status == 403 {
				throw PaymentError.signInRequired(source.name)
			}
			throw PaymentError.badResponse(source.name)
		}
		return json
	}

	private static func _authBody(token: String?) -> [String: Any] {
		var body: [String: Any] = [
			"udid": TweakStoreAccount.deviceID,
			"device": TweakStoreAccount.deviceModel,
		]
		if let token, !token.isEmpty { body["token"] = token }
		return body
	}

	/// Verify the session and refresh the account summary.
	/// Throws the vendor's own error (and clears dead
	/// credentials when the vendor says `invalidate`).
	@discardableResult
	static func refreshUser(for source: TweakSource) async throws
		-> TweakStoreAccount.UserSummary {
		guard let endpoint = await endpoint(for: source) else {
			throw PaymentError.noEndpoint(source.name)
		}
		guard let token = TweakStoreAccount.token(for: source) else {
			throw PaymentError.signInRequired(source.name)
		}
		let json = try await _post(endpoint, path: "user_info",
								   body: _authBody(token: token),
								   source: source)
		let user = json["user"] as? [String: Any]
		let summary = TweakStoreAccount.UserSummary(
			name: user?["name"] as? String ?? "",
			email: user?["email"] as? String ?? "",
			purchased: json["items"] as? [String] ?? [])
		TweakStoreAccount.saveUserSummary(summary, for: source)
		return summary
	}

	/// Real logout: invalidate the token at the vendor
	/// (POST /sign_out with token + device, like every
	/// other authenticated call), then clear EVERYTHING
	/// local either way — Keychain credentials, cached
	/// endpoint, cookies and URL cache for the vendor
	/// and repo hosts — so no information or token
	/// remains saved and re-login with any account
	/// starts clean. Local clearing happens even when
	/// the vendor is unreachable.
	static func signOut(for source: TweakSource) async {
		let endpoint = await endpoint(for: source)
		if let endpoint,
			let token = TweakStoreAccount.token(for: source) {
			_ = try? await _post(endpoint, path: "sign_out",
								 body: _authBody(token: token),
								 source: source)
		}
		TweakStoreAccount.signOutLocally(for: source)
		_endpointLock.lock()
		_endpoints[source.url.absoluteString] = nil
		_endpointLock.unlock()
		let hosts = Set([source.url.host, endpoint?.host]
			.compactMap { $0?.lowercased() })
		for cookie in HTTPCookieStorage.shared.cookies ?? []
		where hosts.contains(cookie.domain.lowercased()
			.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
			|| hosts.contains(where: {
				cookie.domain.lowercased().hasSuffix("." + $0)
			}) {
			HTTPCookieStorage.shared.deleteCookie(cookie)
		}
		URLCache.shared.removeAllCachedResponses()
	}

	static func packageInfo(for package: StorePackage) async -> PackageInfo? {
		guard let endpoint = await endpoint(for: package.source) else {
			return nil
		}
		let token = TweakStoreAccount.token(for: package.source)
		guard let json = try? await _post(
			endpoint,
			path: "package/\(package.packageID)/info",
			body: _authBody(token: token), source: package.source)
		else { return nil }
		return PackageInfo(
			price: json["price"] as? String ?? "",
			purchased: (json["purchased"] as? Bool) ?? false,
			available: (json["available"] as? Bool) ?? true,
			error: json["error"] as? String ?? "")
	}

	/// The URL to actually download: for a payment repo,
	/// the vendor's one-time signed URL (paid packages
	/// require sign-in + ownership; signed-in free
	/// packages are authorized too, like Sileo). Repos
	/// without a payment endpoint download directly.
	static func authorizedDownloadURL(for package: StorePackage) async throws -> URL {
		guard let endpoint = await endpoint(for: package.source) else {
			if package.isCommercial {
				throw PaymentError.signInRequired(package.source.name)
			}
			return package.downloadURL
		}
		let token = TweakStoreAccount.token(for: package.source)
		if token == nil {
			if package.isCommercial {
				throw PaymentError.signInRequired(package.source.name)
			}
			return package.downloadURL
		}
		var body = _authBody(token: token)
		body["version"] = package.version
		body["repo"] = package.source.url.absoluteString
		do {
			let json = try await _post(
				endpoint,
				path: "package/\(package.packageID)/authorize_download",
				body: body, source: package.source)
			guard let raw = json["url"] as? String,
				let url = URL(string: raw),
				url.scheme?.lowercased() == "https"
			else { throw PaymentError.badResponse(package.source.name) }
			return url
		} catch {
			// A free package must never break because the
			// vendor hiccuped: fall back to the direct
			// file. Paid packages surface the vendor's
			// real error (not owned, sign in again…).
			if !package.isCommercial { return package.downloadURL }
			throw error
		}
	}
}

// MARK: - Fetching

enum TweakStoreService {
	// Unified cache (Mustafa, 2026-12-30): tweak indexes,
	// GitHub release lists, depiction JSON and parsed
	// snapshots live in the same SourceCache store as app
	// catalogs — same directory, expiry and Clear Cache.
	// Keys are namespace + URL; an authenticated source's
	// index is namespaced apart from the public one, and
	// the token itself is never cached (Keychain only).

	private static let _inFlightLock = NSLock()
	private static var _inFlight: [String: Task<[StorePackage], Error>] = [:]

	private static func _namespace(for source: TweakSource) -> String {
		let token = TweakStoreAccount.token(for: source)
		return (token?.isEmpty == false) ? "tweak-auth-\(source.name)" : "tweak"
	}

	/// Parsed snapshot for instant open: the first 300
	/// packages (name order, matching the All Sources cap)
	/// decoded from the unified cache — no index download,
	/// no APT parse. Empty when nothing is cached yet.
	static func cachedPackages(source: TweakSource) async -> [StorePackage] {
		await Task.detached(priority: .userInitiated) {
			guard let hit = SourceCache.data(
					for: source.url, namespace: _namespace(for: source) + "-snapshot"),
				let packages = try? JSONDecoder().decode(
					[StorePackage].self, from: hit.data)
			else { return [] }
			return packages
		}.value
	}

	static func fetchPackages(
		source: TweakSource, forceRefresh: Bool = false
	) async throws -> [StorePackage] {
		// Single-flight: warm-up, instant-open refresh and a
		// source switch asking for the same source share one
		// fetch instead of downloading the index two or
		// three times. A forced pull-to-refresh never joins
		// a non-forced task that may answer from cache.
		let key = _namespace(for: source) + "|" + source.kind.rawValue
			+ "|" + source.url.absoluteString + (forceRefresh ? "|force" : "")
		_inFlightLock.lock()
		if let running = _inFlight[key] {
			_inFlightLock.unlock()
			return try await running.value
		}
		let task = Task.detached(priority: .userInitiated) {
			try await _fetchPackages(source: source, forceRefresh: forceRefresh)
		}
		_inFlight[key] = task
		_inFlightLock.unlock()
		defer {
			_inFlightLock.lock()
			_inFlight[key] = nil
			_inFlightLock.unlock()
		}
		return try await task.value
	}

	/// Background warm-up (after app sources refresh):
	/// stale/missing tweak indexes only — fresh cache is a
	/// no-op — bounded to 3 at a time, utility priority.
	static func warm(sources: [TweakSource]) {
		Task.detached(priority: .utility) {
			var index = 0
			while index < sources.count {
				let chunk = Array(sources[index..<min(index + 3, sources.count)])
				await withTaskGroup(of: Void.self) { group in
					for source in chunk {
						group.addTask {
							_ = await sourceIconData(for: source)
							_ = try? await fetchPackages(source: source)
						}
					}
				}
				index += chunk.count
			}
		}
	}

	static func warmConfiguredSources() {
		var sources = TweakSource.defaults
		if let data = UserDefaults.standard.data(forKey: "WasmSign.tweakStoreSources"),
			let decoded = try? JSONDecoder().decode([TweakSource].self, from: data),
			!decoded.isEmpty {
			sources = decoded
		}
		warm(sources: sources)
	}

	private static func _fetchPackages(
		source: TweakSource, forceRefresh: Bool
	) async throws -> [StorePackage] {
		let packages: [StorePackage]
		switch source.kind {
		case .github:
			packages = try await fetchGitHub(source: source, forceRefresh: forceRefresh)
		case .cydia, .sileo, .iconThemes:
			packages = try await fetchAPT(source: source, forceRefresh: forceRefresh)
		}
		// Refresh the instant-open snapshot beside the raw
		// index. Name order + 300 cap matches what All
		// Sources renders first; the full list still
		// replaces it when the fetch lands.
		let snapshot = Array(packages
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
			.prefix(300))
		if let data = try? JSONEncoder().encode(snapshot) {
			SourceCache.store(data, for: source.url,
							  namespace: _namespace(for: source) + "-snapshot")
			SourceCache.protect([source.url],
								namespace: _namespace(for: source) + "-snapshot")
		}
		return packages
	}

	private static func request(_ url: URL, source: TweakSource) -> URLRequest {
		var r = URLRequest(url: url)
		r.cachePolicy = .reloadIgnoringLocalCacheData
		r.timeoutInterval = 30
		r.setValue("Sileo/2.5 CFNetwork", forHTTPHeaderField: "User-Agent")
		r.setValue("iphoneos-arm64", forHTTPHeaderField: "X-Machine")
		// No Authorization header here: the store token
		// only ever goes to the payment vendor's own
		// HTTPS endpoint in a POST body (Sileo Payment
		// Providers API), never to the repo or a CDN
		// redirect.
		return r
	}

	/// One conditional fetch through the unified cache:
	/// fresh cache answers with zero requests; stale cache
	/// revalidates with ETag/Last-Modified (304 = no body
	/// re-download); any network failure falls back to the
	/// cached copy, which is never wiped here.
	private static func cachedData(
		_ url: URL, source: TweakSource, namespace: String,
		forceRefresh: Bool, authenticated: Bool = true,
		extraHeaders: [String: String] = [:]
	) async -> Data? {
		SourceCache.protect([url], namespace: namespace)
		let cached = SourceCache.data(for: url, namespace: namespace)
		if let cached, !forceRefresh, !SourceCache.isStale(cached.date) {
			return cached.data
		}
		// Identical URL already fetched as an app source:
		// same resource, one download serves both sides of
		// the unified cache (public entries only — an
		// authenticated index never reads the public copy).
		if cached == nil, namespace == "tweak" || namespace == "tweak-github",
			let shared = SourceCache.data(for: url),
			!SourceCache.isStale(shared.date) {
			SourceCache.store(shared.data, for: url, namespace: namespace)
			return shared.data
		}
		var r = authenticated ? request(url, source: source) : URLRequest(url: url)
		if !authenticated {
			r.cachePolicy = .reloadIgnoringLocalCacheData
			r.timeoutInterval = 30
		}
		for (field, value) in extraHeaders {
			r.setValue(value, forHTTPHeaderField: field)
		}
		if cached != nil, let validators = SourceCache.validators(for: url, namespace: namespace) {
			if let etag = validators.etag {
				r.setValue(etag, forHTTPHeaderField: "If-None-Match")
			}
			if let lastModified = validators.lastModified {
				r.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
			}
		}
		guard let (data, response) = try? await URLSession.shared.data(for: r),
			let http = response as? HTTPURLResponse
		else { return cached?.data }
		let etag = http.value(forHTTPHeaderField: "ETag")
		let lastModified = http.value(forHTTPHeaderField: "Last-Modified")
		if http.statusCode == 304, let cached {
			SourceCache.touch(for: url, namespace: namespace,
							  etag: etag, lastModified: lastModified)
			return cached.data
		}
		guard http.statusCode == 200, !data.isEmpty else { return cached?.data }
		SourceCache.store(data, for: url, namespace: namespace,
						  etag: etag, lastModified: lastModified)
		return data
	}

	private static func fetchAPT(
		source: TweakSource, forceRefresh: Bool
	) async throws -> [StorePackage] {
		// Prefer compressed index; fall back to plain Packages.
		for name in ["Packages.gz", "Packages"] {
			let url = source.url.appendingPathComponent(name)
			guard let data = await cachedData(
					url, source: source, namespace: _namespace(for: source),
					forceRefresh: forceRefresh),
				!data.isEmpty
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
		var published_at: String?
		var created_at: String?
		var assets: [Asset]
	}

	private static func fetchGitHub(
		source: TweakSource, forceRefresh: Bool
	) async throws -> [StorePackage] {
		// Source URL is https://github.com/owner/repo
		let parts = source.url.pathComponents.filter { $0 != "/" }
		guard parts.count >= 2,
			let api = URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases?per_page=20")
		else { throw URLError(.badURL) }
		guard let data = await cachedData(
				api, source: source, namespace: "tweak-github",
				forceRefresh: forceRefresh, authenticated: false,
				extraHeaders: ["Accept": "application/vnd.github+json"]),
			let releases = try? JSONDecoder().decode([GHRelease].self, from: data)
		else { throw URLError(.badServerResponse) }
		var out: [StorePackage] = []
		for rel in releases {
			for asset in rel.assets where asset.name.hasSuffix(".deb") || asset.name.hasSuffix(".dylib") {
				out.append(StorePackage(
					packageID: asset.name, name: rel.name ?? asset.name,
					version: rel.tag_name, architecture: "iphoneos-arm64",
					section: "GitHub", description: rel.body ?? "",
					filename: asset.name, size: asset.size, depends: [],
					source: source, directURL: URL(string: asset.browser_download_url),
					// Repo owner's avatar as the package icon;
					// release-body images as screenshots.
					iconURL: URL(string: "https://github.com/\(parts[0]).png?size=128"),
					screenshotURLs: bodyImageURLs(rel.body ?? ""),
					versionDate: (rel.published_at ?? rel.created_at)
						.flatMap(APTParser.parseVersionDate)))
			}
		}
		return out
	}

	/// Image URLs from a GitHub release body: markdown
	/// `![alt](url)` and HTML `<img src="url">`. Badges
	/// and SVGs are skipped (AsyncImage cannot render
	/// SVG, and a CI badge is not a screenshot).
	private static func bodyImageURLs(_ body: String) -> [URL] {
		var found: [String] = []
		for marker in ["![", "<img"] {
			var searchFrom = body.startIndex
			while let range = body.range(of: marker, options: .caseInsensitive,
										 range: searchFrom..<body.endIndex) {
				let tail = body[range.upperBound...]
				if marker == "![" {
					if let open = tail.firstIndex(of: "("),
						let close = tail[open...].firstIndex(of: ")") {
						found.append(String(tail[tail.index(after: open)..<close]))
					}
				} else if let src = tail.range(of: "src=", options: .caseInsensitive) {
					let after = tail[src.upperBound...]
						.drop(while: { $0 == "\"" || $0 == "'" || $0.isWhitespace })
					found.append(String(after.prefix(while: {
						!$0.isWhitespace && $0 != "\"" && $0 != "'" && $0 != ">"
					})))
				}
				searchFrom = range.upperBound
			}
		}
		var seen = Set<String>()
		return found.compactMap { raw -> URL? in
			// Markdown may append a title: (url "title").
			let first = raw.split(separator: " ").first.map(String.init) ?? raw
			guard let url = APTParser.resolveImageURL(
					first, base: URL(string: "https://github.com/")!),
				!url.path.lowercased().hasSuffix(".svg"),
				!(url.host?.contains("shields.io") ?? false),
				!url.absoluteString.lowercased().contains("badge"),
				seen.insert(url.absoluteString).inserted
			else { return nil }
			return url
		}.prefix(12).map { $0 }
	}

	/// Lazily fetch a package's SileoDepiction JSON and
	/// pull its image URLs out. Called only when the
	/// package page opens — never during list load.
	/// Any failure returns [] and the section just hides.
	static func fetchDepictionImages(_ package: StorePackage) async -> [URL] {
		guard let depiction = package.sileoDepictionURL else { return [] }
		guard let data = await cachedData(
				depiction, source: package.source,
				namespace: _namespace(for: package.source) + "-depiction",
				forceRefresh: false),
			let json = try? JSONSerialization.jsonObject(with: data)
		else { return [] }
		var screenshots: [URL] = []
		var header: [URL] = []
		collectDepictionImages(json, base: depiction,
							   screenshots: &screenshots, header: &header)
		var seen = Set<String>()
		return (screenshots + header).filter {
			seen.insert($0.absoluteString).inserted
		}.prefix(12).map { $0 }
	}

	/// Walk native depiction JSON recursively. Image URLs
	/// live in DepictionScreenshotsView.screenshots[].url,
	/// DepictionImageView.url/image, and headerImage.
	/// A generic "url" elsewhere is a link, not an image,
	/// so it is only collected inside those known views.
	private static func collectDepictionImages(
		_ node: Any, base: URL,
		screenshots: inout [URL], header: inout [URL]
	) {
		if let dict = node as? [String: Any] {
			let viewClass = (dict["class"] as? String) ?? ""
			if let raw = dict["headerImage"] as? String,
				let url = APTParser.resolveImageURL(raw, base: base) {
				header.append(url)
			}
			if viewClass == "DepictionScreenshotsView",
				let shots = dict["screenshots"] as? [Any] {
				for shot in shots {
					if let shotDict = shot as? [String: Any],
						let raw = (shotDict["url"] as? String)
							?? (shotDict["image"] as? String),
						let url = APTParser.resolveImageURL(raw, base: base) {
						screenshots.append(url)
					} else if let raw = shot as? String,
						let url = APTParser.resolveImageURL(raw, base: base) {
						screenshots.append(url)
					}
				}
			}
			if viewClass == "DepictionImageView" {
				for key in ["url", "image", "imageURL"] {
					if let raw = dict[key] as? String,
						let url = APTParser.resolveImageURL(raw, base: base) {
						screenshots.append(url)
					}
				}
			}
			// Some depictions carry a bare screenshots
			// array without the view class wrapper.
			if viewClass != "DepictionScreenshotsView",
				let shots = dict["screenshots"] as? [Any] {
				for shot in shots {
					if let shotDict = shot as? [String: Any],
						let raw = (shotDict["url"] as? String)
							?? (shotDict["image"] as? String),
						let url = APTParser.resolveImageURL(raw, base: base) {
						screenshots.append(url)
					}
				}
			}
			for value in dict.values {
				collectDepictionImages(value, base: base,
									   screenshots: &screenshots, header: &header)
			}
		} else if let array = node as? [Any] {
			for value in array {
				collectDepictionImages(value, base: base,
									   screenshots: &screenshots, header: &header)
			}
		}
	}

	// MARK: - Source pictures (Mustafa, 2026-12-30)

	/// Real picture for a jailbreak source, shown in the
	/// avatar row instead of the drawn letter circle:
	/// the repo's own icon (Release `Icon:` field, then
	/// the standard CydiaIcon.png / icon.png at the repo
	/// root — Havoc, Chariz, Check0ver, Twickd, SparkDev,
	/// BigBoss all serve one), or the GitHub owner's
	/// avatar. Cached in the unified SourceCache, so a
	/// fresh icon costs zero requests and Clear Cache
	/// clears it with everything else. Nil = letter
	/// fallback (loading or genuinely no picture).
	private static var _iconInFlight: [String: Task<Data?, Never>] = [:]
	private static var _iconFailed: Set<String> = []

	static func sourceIconData(for source: TweakSource) async -> Data? {
		let key = source.url.absoluteString
		_inFlightLock.lock()
		if _iconFailed.contains(key) {
			_inFlightLock.unlock()
			return nil
		}
		if let running = _iconInFlight[key] {
			_inFlightLock.unlock()
			return await running.value
		}
		let task = Task.detached(priority: .utility) {
			await _fetchSourceIcon(source: source)
		}
		_iconInFlight[key] = task
		_inFlightLock.unlock()
		let data = await task.value
		_inFlightLock.lock()
		_iconInFlight[key] = nil
		if data == nil { _iconFailed.insert(key) }
		_inFlightLock.unlock()
		return data
	}

	private static func _fetchSourceIcon(source: TweakSource) async -> Data? {
		var candidates: [URL] = []
		if source.kind == .github {
			let parts = source.url.pathComponents.filter { $0 != "/" }
			if let owner = parts.first,
				let avatar = URL(string: "https://github.com/\(owner).png?size=156") {
				candidates.append(avatar)
			}
		} else {
			// The Release file's Icon: field is the repo
			// declaring its own picture — try it first.
			let releaseURL = source.url.appendingPathComponent("Release")
			if let data = await cachedData(
					releaseURL, source: source,
					namespace: "tweak-source-icon-release",
					forceRefresh: false, authenticated: false),
				let text = String(data: data, encoding: .utf8) {
				for line in text.split(separator: "\n") {
					let parts = line.split(separator: ":", maxSplits: 1)
					guard parts.count == 2,
						parts[0].trimmingCharacters(in: .whitespaces)
							.lowercased() == "icon",
						let icon = APTParser.resolveImageURL(
							String(parts[1]), base: source.url)
					else { continue }
					candidates.append(icon)
					break
				}
			}
			candidates.append(source.url.appendingPathComponent("CydiaIcon.png"))
			candidates.append(source.url.appendingPathComponent("icon.png"))
			// Repo in a subpath (BigBoss): the picture may
			// live at the origin root instead.
			if source.url.path != "/", !source.url.path.isEmpty,
				let root = URL(string: "/", relativeTo: source.url)?.absoluteURL {
				candidates.append(root.appendingPathComponent("CydiaIcon.png"))
			}
		}
		var seen = Set<String>()
		for candidate in candidates
		where seen.insert(candidate.absoluteString).inserted {
			guard let data = await cachedData(
					candidate, source: source,
					namespace: "tweak-source-icon",
					forceRefresh: false, authenticated: false),
				_isImageData(data)
			else { continue }
			return data
		}
		return nil
	}

	/// PNG/JPEG/GIF/WebP magic bytes, sane size — an HTML
	/// error page served with 200 is not a picture.
	private static func _isImageData(_ data: Data) -> Bool {
		guard data.count > 100, data.count < 2_000_000 else { return false }
		let head = [UInt8](data.prefix(12))
		if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
		if head.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
		if head.starts(with: [0x47, 0x49, 0x46, 0x38]) { return true }
		if head.count == 12,
			Array(head[0..<4]) == [0x52, 0x49, 0x46, 0x46],
			Array(head[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return true }
		return false
	}

	/// Real per-version dates for the Versions drop
	/// menu (Mustafa, 2026-12-31): APT indexes carry
	/// no date, so for versions the source did not
	/// date, ask the file itself — one HEAD request
	/// reading its real `Last-Modified` header.
	/// Bounded to 6 at a time, cached in the unified
	/// SourceCache (misses too, until stale), paid
	/// packages skipped (their file needs the signed
	/// link). No header / refused = no date shown,
	/// never an invented one.
	static func versionDates(
		for versions: [StorePackage]
	) async -> [String: Date] {
		var found: [String: Date] = [:]
		var pending: [StorePackage] = []
		for version in versions where version.versionDate == nil
			&& !version.isCommercial
			&& version.source.kind != .github {
			let url = version.downloadURL
			if let hit = SourceCache.data(
					for: url, namespace: "tweak-version-date"),
				!SourceCache.isStale(hit.date) {
				if let stamp = Double(
						String(decoding: hit.data, as: UTF8.self)),
					stamp > 0 {
					found[version.versionRowID] =
						Date(timeIntervalSince1970: stamp)
				}
			} else {
				pending.append(version)
			}
		}
		var index = 0
		while index < pending.count {
			let chunk = Array(pending[index..<min(index + 6, pending.count)])
			await withTaskGroup(of: (String, URL, Date?).self) { group in
				for version in chunk {
					group.addTask {
						(version.versionRowID, version.downloadURL,
						 await _fileLastModified(version))
					}
				}
				for await (rowID, url, date) in group {
					if let date { found[rowID] = date }
					SourceCache.store(
						Data(String(date?.timeIntervalSince1970 ?? 0).utf8),
						for: url, namespace: "tweak-version-date")
				}
			}
			index += chunk.count
		}
		return found
	}

	private static func _fileLastModified(
		_ version: StorePackage
	) async -> Date? {
		var head = request(version.downloadURL, source: version.source)
		head.httpMethod = "HEAD"
		head.timeoutInterval = 10
		guard let (_, response) = try? await URLSession.shared.data(for: head),
			let http = response as? HTTPURLResponse,
			http.statusCode == 200,
			let raw = http.value(forHTTPHeaderField: "Last-Modified"),
			let date = APTParser.parseVersionDate(raw),
			date > Date(timeIntervalSince1970: 946_684_800),
			date <= Date().addingTimeInterval(7 * 86_400)
		else { return nil }
		return date
	}

	/// Downloads the package file and saves it into the existing tweaks library.
	@discardableResult
	static func downloadAndSave(_ package: StorePackage) async throws -> ManagedTweak {
		// Paid / signed-in downloads go through the
		// vendor's authorize_download first and fetch
		// the one-time signed URL it returns — the
		// Packages filename alone 403s for paid tweaks.
		let url = try await TweakStorePayment.authorizedDownloadURL(for: package)
		let (tmp, response) = try await URLSession.shared.download(for: request(url, source: package.source))
		guard (response as? HTTPURLResponse)?.statusCode == 200 else {
			throw URLError(.badServerResponse)
		}
		let ext = url.pathExtension.isEmpty ? "deb" : url.pathExtension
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
