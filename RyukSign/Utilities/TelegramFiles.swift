import Foundation
import UIKit
import Security
import UserNotifications
import NimbleExtensions
import TDLibKit

/// Mango-style "IPAs from Telegram": the user's own Telegram account appears
/// in Sources; chats/channels are browsed for .ipa/.dylib/.deb documents.
///
/// Privacy: credentials and the TDLib session database live only on this
/// device (Keychain + app container). Nothing is sent to any RyukSign server;
/// traffic goes directly to Telegram via TDLib.
///
/// Scope (Mustafa): channels and groups that contain files only — no
/// personal-chat browsing. Files are .ipa/.dylib/.deb documents inside them.
enum TelegramFileKind: String, CaseIterable, Hashable {
	case ipa, dylib, deb
	static func of(filename: String) -> TelegramFileKind? {
		TelegramFileKind(rawValue: (filename as NSString).pathExtension.lowercased())
	}
}

struct TelegramChatFile: Identifiable, Hashable {
	let id: Int64          // TDLib message id
	let chatId: Int64
	let tdFileId: Int      // TDLib file id, carried with the file (message ids repeat across chats)
	let filename: String
	let size: Int64
	let date: Foundation.Date
	/// Channel/group the file lives in; filled by global search (message ids
	/// repeat across chats, so rows key on chatId + id, never id alone).
	var chatTitle: String = ""
	var kind: TelegramFileKind? { .of(filename: filename) }
	var uniqueKey: String { "\(chatId)-\(id)" }

	/// Raw Telegram filenames are ugly ("Yalla Ludo-4.6.0_@iosdecrypt.ipa").
	/// Split one into a clean title, its version and any trailing tag
	/// ("blatant patch") so search rows read like app rows. The raw
	/// filename stays untouched for download/import and copy actions.
	var displayParts: (title: String, version: String?, tag: String?) {
		var base = (filename as NSString).deletingPathExtension
		if let at = base.firstIndex(of: "@") { base = String(base[..<at]) }
		let tokens = base
			.replacingOccurrences(of: "_", with: " ")
			.replacingOccurrences(of: "-", with: " ")
			.split(separator: " ").map(String.init)
		func version(of token: String) -> String? {
			var t = token
			if t.hasPrefix("v") || t.hasPrefix("V") { t = String(t.dropFirst()) }
			let parts = t.split(separator: ".")
			guard parts.count >= 2, parts.count <= 4,
				parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) })
			else { return nil }
			return t
		}
		guard let index = tokens.firstIndex(where: { version(of: $0) != nil }),
			index > 0 else {
			let title = tokens.joined(separator: " ")
			return (title.isEmpty ? filename : title, nil, nil)
		}
		let title = tokens[..<index].joined(separator: " ")
		let tagTokens = tokens[(index + 1)...].filter { !$0.hasPrefix("@") }
		let tag = tagTokens.joined(separator: " ")
		return (title, version(of: tokens[index]),
			tag.isEmpty || tag.count > 24 ? nil : tag)
	}
}

/// One page of global (all channels + groups) file search. A nil offset
/// means that chat type is exhausted; "" means "start from the newest".
struct TelegramGlobalSearchPage {
	let files: [TelegramChatFile]
	let channelOffset: String?
	let groupOffset: String?
	var hasMore: Bool { channelOffset != nil || groupOffset != nil }
}

/// What the user pasted into "Join channel": a private invite link or a
/// public username. Parsing is pure so it can be reasoned about offline.
enum TelegramJoinTarget: Equatable {
	case inviteLink(String)   // normalized https://t.me/+hash
	case username(String)     // without @

	static func parse(_ raw: String) -> TelegramJoinTarget? {
		var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return nil }
		// tg://join?invite=HASH
		if text.lowercased().hasPrefix("tg://join") {
			guard let hash = text.split(separator: "=").last.map(String.init), isInviteHash(hash)
			else { return nil }
			return .inviteLink("https://t.me/+\(hash)")
		}
		if text.hasPrefix("@") { return username(String(text.dropFirst())) }
		for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
			text = String(text.dropFirst(scheme.count))
		}
		let parts = text.split(separator: "/").map(String.init)
		let hosts = ["t.me", "telegram.me", "telegram.dog", "www.t.me", "www.telegram.me"]
		if let host = parts.first?.lowercased(), hosts.contains(host) {
			let path = Array(parts.dropFirst()).map { $0.split(separator: "?").first.map(String.init) ?? $0 }
			switch path.count {
			case 1 where path[0].hasPrefix("+"):
				let hash = String(path[0].dropFirst())
				return isInviteHash(hash) ? .inviteLink("https://t.me/+\(hash)") : nil
			case 2 where path[0].lowercased() == "joinchat":
				return isInviteHash(path[1]) ? .inviteLink("https://t.me/+\(path[1])") : nil
			case 2 where path[0].lowercased() == "s":
				return username(path[1])
			case 2 where path[1].allSatisfy(\.isNumber):
				return username(path[0])   // t.me/name/123 post link
			case 1:
				return username(path[0])
			default:
				return nil
			}
		}
		// Bare username, e.g. "somechannel" (a pasted +hash also lands here).
		if text.hasPrefix("+"), isInviteHash(String(text.dropFirst())) {
			return .inviteLink("https://t.me/\(text)")
		}
		return username(text)
	}

	private static func isInviteHash(_ hash: String) -> Bool {
		hash.count >= 8 && !hash.allSatisfy(\.isNumber)
			&& hash.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
	}

	private static func username(_ name: String) -> TelegramJoinTarget? {
		let reserved = ["joinchat", "share", "addstickers", "addemoji", "proxy", "socks",
		                "setlanguage", "iv", "login", "confirmphone", "bg", "s"]
		guard (5...32).contains(name.count), !reserved.contains(name.lowercased()),
		      name.first?.isLetter == true,
		      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
		else { return nil }
		return .username(name)
	}
}

/// Preview shown before actually joining, so a pasted link never joins
/// anything sight-unseen.
struct TelegramJoinPreview {
	let target: TelegramJoinTarget
	let title: String
	let memberCount: Int?
	let isChannel: Bool?          // nil for invite links (TDLib doesn't say)
	let createsJoinRequest: Bool  // joining only sends a request for approval
}

struct TelegramChatSummary: Identifiable, Hashable, Codable {
	let id: Int64
	let title: String
	let isChannel: Bool
	var fileCount: Int
	var photoPath: String? = nil   // cached original channel photo (small variant)
	var latestFileDate: Foundation.Date? = nil   // newest IPA/deb/dylib message date, for Sort By date
}

enum TelegramKeychain {
	private static let service = "RyukSign.Telegram"
	private static let lock = NSLock()

	/// The TDLib database lives in the app container, but its encryption
	/// key and the API credentials live in Keychain. Re-signing with a
	/// different team/certificate (or keychain isolation) changes the
	/// keychain access group, which used to make those values vanish
	/// while the database stayed — Telegram then demanded a fresh
	/// login and a new dbKey could not open the old database.
	/// A file-protected mirror inside the same container lets the
	/// session survive keychain-group changes across updates.
	private static var mirrorURL: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("Telegram", isDirectory: true)
			.appendingPathComponent(".session-mirror.json")
	}

	private static func mirror() -> [String: String] {
		guard let data = try? Data(contentsOf: mirrorURL),
		      let values = try? JSONDecoder().decode([String: String].self, from: data)
		else { return [:] }
		return values
	}

	private static func writeMirror(_ values: [String: String]) {
		let url = mirrorURL
		try? FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		guard let data = try? JSONEncoder().encode(values) else { return }
		try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
		var protectedURL = url
		var resourceValues = URLResourceValues()
		resourceValues.isExcludedFromBackup = true
		try? protectedURL.setResourceValues(resourceValues)
	}

	static func set(_ value: String?, for key: String) {
		lock.lock()
		defer { lock.unlock() }

		var values = mirror()
		if let value, !value.isEmpty {
			values[key] = value
		} else {
			values.removeValue(forKey: key)
		}
		writeMirror(values)

		let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service, kSecAttrAccount as String: key]
		guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
			SecItemDelete(query as CFDictionary)
			return
		}
		let attributes: [String: Any] = [
			kSecValueData as String: data,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		]
		if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
			var item = query
			item.merge(attributes) { _, new in new }
			SecItemAdd(item as CFDictionary, nil)
		}
	}

	/// The mirror lives in the same container as the TDLib database, so
	/// it is authoritative: a Keychain value from a different access
	/// group (e.g. a freshly generated dbKey after a re-sign) must
	/// never overwrite the mirrored key that actually opens the DB —
	/// that overwrite is what caused "401 Wrong database encryption
	/// key" with no way back.
	static func mirroredValue(for key: String) -> String? {
		lock.lock(); defer { lock.unlock() }
		let value = mirror()[key]
		return (value?.isEmpty == false) ? value : nil
	}

	static func keychainValue(for key: String) -> String? {
		var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service, kSecAttrAccount as String: key]
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var out: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
		      let data = out as? Data,
		      let value = String(data: data, encoding: .utf8), !value.isEmpty
		else { return nil }
		return value
	}

	static func get(_ key: String) -> String? {
		if let mirrored = mirroredValue(for: key) {
			// Restore into the current Keychain group so the next
			// update finds it either way.
			if keychainValue(for: key) != mirrored { set(mirrored, for: key) }
			return mirrored
		}
		guard let value = keychainValue(for: key) else { return nil }
		// Seed the mirror for values saved before it existed.
		set(value, for: key)
		return value
	}

	/// Drop the database key + session flag but keep apiId/apiHash/phone,
	/// so an unrecoverable database can be reset and the user only has
	/// to enter a fresh login code once.
	static func resetSessionPreservingCredentials() {
		set(nil, for: "dbKey")
		set(nil, for: "sessionReady")
	}
}

/// Credentials the user creates at my.telegram.org (their own api_id/api_hash,
/// like every third-party Telegram client). Stored in Keychain only.
struct TelegramCredentials {
	var apiId: String { get { TelegramKeychain.get("apiId") ?? "" } set { TelegramKeychain.set(newValue, for: "apiId") } }
	var apiHash: String { get { TelegramKeychain.get("apiHash") ?? "" } set { TelegramKeychain.set(newValue, for: "apiHash") } }
	var phone: String { get { TelegramKeychain.get("phone") ?? "" } set { TelegramKeychain.set(newValue, for: "phone") } }
	var isConfigured: Bool { !apiId.isEmpty && !apiHash.isEmpty && !phone.isEmpty }
	/// Set after a successful login so the next launch restores silently
	/// instead of showing the Connect card again.
	var hasSavedSession: Bool {
		get {
			guard isConfigured else { return false }
			if TelegramKeychain.get("sessionReady") == "1" { return true }
			// Sessions created before this flag existed: TDLib database on disk.
			let dir = URL.applicationSupportDirectory.appendingPathComponent("Telegram", isDirectory: true)
			let contents = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
			return !contents.isEmpty
		}
		set { TelegramKeychain.set(newValue ? "1" : nil, for: "sessionReady") }
	}
	func clear() { ["apiId", "apiHash", "phone", "sessionReady", "dbKey"].forEach { TelegramKeychain.set(nil, for: $0) } }
}

/// Pause/resume/cancel handle for one Telegram download, driven from the
/// Downloads tab through DownloadManager's external-download hooks.
final class TelegramDownloadControl: @unchecked Sendable {
	enum State { case running, paused, cancelled }
	private let lock = NSLock()
	private var _state: State = .running
	var state: State { lock.lock(); defer { lock.unlock() }; return _state }
	func pause() { lock.lock(); if _state == .running { _state = .paused }; lock.unlock() }
	func resume() { lock.lock(); if _state == .paused { _state = .running }; lock.unlock() }
	func cancel() { lock.lock(); _state = .cancelled; lock.unlock() }
}

protocol TelegramClientAdapter {
	func login(credentials: TelegramCredentials, code: String?, password: String?) async throws
	func channels() async throws -> [TelegramChatSummary]
	func files(in chatId: Int64) async throws -> [TelegramChatFile]
	/// Newest matching files only, one TDLib page (pinned-channel checks).
	func newestFiles(in chatId: Int64, limit: Int) async throws -> [TelegramChatFile]
	/// Global document search across channels and groups (never private
	/// chats). Nil offset skips that chat type; "" starts from the newest.
	func searchFiles(query: String, knownTitles: [Int64: String],
	                 channelOffset: String?, groupOffset: String?) async throws -> TelegramGlobalSearchPage
	func previewJoin(_ target: TelegramJoinTarget) async throws -> TelegramJoinPreview
	func join(_ target: TelegramJoinTarget) async throws -> TelegramChatSummary
	func download(_ file: TelegramChatFile, control: TelegramDownloadControl, progress: @escaping (Int64, Int64) -> Void) async throws -> URL
	func logout() async
}

enum TelegramError: LocalizedError {
	case needCode, needPassword, badCredentials, closed, unsupportedState(String), downloadFailed
	case invalidJoinLink, notChannelOrGroup, notConnected
	var errorDescription: String? {
		switch self {
		case .needCode: return "Telegram sent a login code. Enter it above and tap Connect again."
		case .needPassword: return "Two-step verification is on. Enter your Telegram password above and tap Connect again."
		case .badCredentials: return "Check API ID and API Hash from my.telegram.org (hash is 32 characters)."
		case .closed: return "Telegram session closed. Tap Connect to sign in again."
		case .unsupportedState(let s): return "Telegram asks for a step WasmSign can't do yet: \(s)"
		case .downloadFailed: return "Telegram download did not finish. Try again."
		case .invalidJoinLink: return .localized("That doesn't look like a Telegram channel link or username.")
		case .notChannelOrGroup: return .localized("That username is not a channel or group.")
		case .notConnected: return .localized("Connect Telegram first.")
		}
	}
}

/// Live TDLib client (TDLibKit SPM). Session database lives in the app
/// container, encrypted with a random key kept in Keychain; api_id/api_hash/
/// phone also Keychain-only. Traffic goes directly to Telegram.
final class LiveTelegramClient: TelegramClientAdapter {
	private var manager: TDLibClientManager?
	private var client: TDLibClient?
	private var configured = false

	private func ensureClient() -> TDLibClient {
		if let client { return client }
		let manager = TDLibClientManager()
		self.manager = manager
		let client = manager.createClient { _, _ in }
		self.client = client
		return client
	}

	private var lastUsedKey: Data?

	private func encryptionKey() -> Data {
		if let saved = TelegramKeychain.get("dbKey"), let data = Data(base64Encoded: saved) {
			lastUsedKey = data
			return data
		}
		var bytes = [UInt8](repeating: 0, count: 32)
		_ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
		let data = Data(bytes)
		TelegramKeychain.set(data.base64EncodedString(), for: "dbKey")
		lastUsedKey = data
		return data
	}

	private static func isWrongDatabaseKey(_ error: Swift.Error) -> Bool {
		guard let td = error as? TDLibKit.Error else { return false }
		return td.code == 401 && td.message.localizedCaseInsensitiveContains("encryption key")
	}

	private func discardClient() async {
		if let client { _ = try? await client.close() }
		client = nil; manager = nil; configured = false
	}

	/// "401 Wrong database encryption key": the saved key no longer
	/// opens the on-disk database (keychain group changed across a
	/// re-sign). Recover once — first with the mirrored key if it
	/// differs from the one just tried, otherwise reset the database
	/// cleanly (credentials kept) so login prompts for a code once
	/// instead of looping on the raw error forever.
	func login(credentials: TelegramCredentials, code: String?, password: String?) async throws {
		do {
			try await loginAttempt(credentials: credentials, code: code, password: password)
		} catch let error where Self.isWrongDatabaseKey(error) {
			await discardClient()
			if let mirrored = TelegramKeychain.mirroredValue(for: "dbKey"),
			   let mirroredData = Data(base64Encoded: mirrored),
			   mirroredData != lastUsedKey {
				TelegramKeychain.set(mirrored, for: "dbKey")
				do {
					try await loginAttempt(credentials: credentials, code: code, password: password)
					return
				} catch let retryError where Self.isWrongDatabaseKey(retryError) {
					await discardClient()
				}
			}
			// Unrecoverable: wipe only the Telegram database, keep
			// apiId/apiHash/phone, and start a fresh login. This
			// throws needCode/needPassword, which surfaces the
			// Connect card exactly once.
			// The mirror lives inside the database directory, so
			// capture the credentials before wiping and restore
			// them after — the user re-enters only a login code.
			let savedCredentials = ["apiId", "apiHash", "phone"].compactMap { key in
				TelegramKeychain.get(key).map { (key, $0) }
			}
			let dir = URL.applicationSupportDirectory.appendingPathComponent("Telegram", isDirectory: true)
			try? FileManager.default.removeItem(at: dir)
			TelegramKeychain.resetSessionPreservingCredentials()
			for (key, value) in savedCredentials { TelegramKeychain.set(value, for: key) }
			lastUsedKey = nil
			try await loginAttempt(credentials: credentials, code: code, password: password)
		}
	}

	private func loginAttempt(credentials: TelegramCredentials, code: String?, password: String?) async throws {
		let apiIdText = credentials.apiId.filter(\.isNumber)
		let apiHash = credentials.apiHash.trimmingCharacters(in: .whitespacesAndNewlines)
		var phone = credentials.phone.filter { $0.isNumber || $0 == "+" }
		if phone.hasPrefix("00") { phone = "+" + phone.dropFirst(2) }
		if phone.hasPrefix("01"), phone.count == 11 { phone = "+20" + phone.dropFirst() }
		guard let apiId = Int(apiIdText), apiId > 0, apiHash.count == 32 else { throw TelegramError.badCredentials }
		let api = ensureClient()
		for _ in 0..<100 {
			switch try await api.getAuthorizationState() {
			case .authorizationStateReady:
				return
			case .authorizationStateWaitTdlibParameters:
				let dir = URL.applicationSupportDirectory.appendingPathComponent("Telegram", isDirectory: true)
				try FileManager.default.createDirectory(at: dir.appendingPathComponent("files"), withIntermediateDirectories: true)
				_ = try await api.setTdlibParameters(
					apiHash: apiHash, apiId: apiId,
					applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
					databaseDirectory: dir.path, databaseEncryptionKey: encryptionKey(),
					deviceModel: "iPhone", filesDirectory: dir.appendingPathComponent("files").path,
					systemLanguageCode: Locale.current.language.languageCode?.identifier ?? "en",
					systemVersion: UIDevice.current.systemVersion, useChatInfoDatabase: true, useFileDatabase: true,
					useMessageDatabase: true, useSecretChats: false, useTestDc: false)
				configured = true
			case .authorizationStateWaitPhoneNumber:
				_ = try await api.setAuthenticationPhoneNumber(phoneNumber: phone, settings: nil)
			case .authorizationStateWaitCode:
				guard let code, !code.isEmpty else { throw TelegramError.needCode }
				_ = try await api.checkAuthenticationCode(code: code.trimmingCharacters(in: .whitespacesAndNewlines))
			case .authorizationStateWaitPassword:
				guard let password, !password.isEmpty else { throw TelegramError.needPassword }
				_ = try await api.checkAuthenticationPassword(password: password)
			case .authorizationStateClosed:
				client = nil; manager = nil; configured = false
				throw TelegramError.closed
			case .authorizationStateLoggingOut, .authorizationStateClosing:
				try await Task.sleep(nanoseconds: 300_000_000)
			default:
				throw TelegramError.unsupportedState("email/registration confirmation")
			}
			try await Task.sleep(nanoseconds: 200_000_000)
		}
		throw TelegramError.closed
	}

	/// Channels always; groups only when a document scan finds matching files.
	/// Private/secret chats are never listed.
	func channels() async throws -> [TelegramChatSummary] {
		let api = ensureClient()
		for _ in 0..<10 { if (try? await api.loadChats(chatList: .chatListMain, limit: 100)) == nil { break } }
		let ids = try await api.getChats(chatList: .chatListMain, limit: 500).chatIds
		var out: [TelegramChatSummary] = []
		var photos: [Int64: ChatPhotoInfo] = [:]
		for id in ids {
			guard let chat = try? await api.getChat(chatId: id) else { continue }
			switch chat.type {
			case .chatTypeSupergroup(let sg) where sg.isChannel:
				out.append(.init(id: id, title: chat.title, isChannel: true, fileCount: 0))
				photos[id] = chat.photo
			case .chatTypeSupergroup, .chatTypeBasicGroup:
				let found = (try? await files(in: id)) ?? []
				if !found.isEmpty {
					var summary = TelegramChatSummary(id: id, title: chat.title, isChannel: false, fileCount: found.count)
					summary.latestFileDate = found.map(\.date).max()
					out.append(summary)
					photos[id] = chat.photo
				}
			default:
				continue
			}
		}
		// Real file count per channel/group: only .ipa/.deb/.dylib
		// documents count (not PDFs/ZIPs/etc). TDLib totalCount per
		// extension query, summed, fetched in parallel.
		await withTaskGroup(of: (Int64, Int, Foundation.Date?).self) { group in
			for summary in out {
				group.addTask {
					var total = 0
					var any = false
					var latest: Foundation.Date?
					for ext in [".ipa", ".deb", ".dylib"] {
						if let page = try? await api.searchChatMessages(chatId: summary.id, filter: .searchMessagesFilterDocument, fromMessageId: 0, limit: 1, offset: 0, query: ext, senderId: nil, topicId: nil) {
							total += page.totalCount
							any = true
							// Newest matching message dates the channel
							// for Sort By date (same query, no extra calls).
							for message in page.messages {
								guard case .messageDocument(let md) = message.content,
								      TelegramFileKind.of(filename: md.document.fileName) != nil
								else { continue }
								let date = Foundation.Date(timeIntervalSince1970: TimeInterval(message.date))
								if latest == nil || date > latest! { latest = date }
							}
						}
					}
					return (summary.id, any ? total : summary.fileCount, latest)
				}
			}
			for await (chatId, count, latest) in group {
				if let i = out.firstIndex(where: { $0.id == chatId }) {
					out[i].fileCount = count
					if let latest { out[i].latestFileDate = latest }
				}
			}
		}
		// Original channel photos (small 160px variant), cached on device.
		await withTaskGroup(of: (Int64, String?).self) { group in
			for summary in out {
				guard let photo = photos[summary.id] else { continue }
				group.addTask { (summary.id, await self.cachedPhoto(chatId: summary.id, photo: photo)) }
			}
			for await (chatId, path) in group {
				if let path, let index = out.firstIndex(where: { $0.id == chatId }) { out[index].photoPath = path }
			}
		}
		return out
	}

	private func cachedPhoto(chatId: Int64, photo: ChatPhotoInfo) async -> String? {
		let dir = URL.applicationSupportDirectory.appendingPathComponent("TelegramAvatars", isDirectory: true)
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let key = photo.small.remote.uniqueId.filter { $0.isLetter || $0.isNumber }
		let dest = dir.appendingPathComponent("\(chatId)-\(key).jpg")
		if FileManager.default.fileExists(atPath: dest.path) { return dest.path }
		if photo.small.local.isDownloadingCompleted, !photo.small.local.path.isEmpty {
			try? FileManager.default.copyItem(at: URL(fileURLWithPath: photo.small.local.path), to: dest)
			if FileManager.default.fileExists(atPath: dest.path) { return dest.path }
		}
		guard let done = try? await ensureClient().downloadFile(
			fileId: photo.small.id, limit: 0, offset: 0, priority: 16, synchronous: true),
		      done.local.isDownloadingCompleted, !done.local.path.isEmpty else { return nil }
		try? FileManager.default.copyItem(at: URL(fileURLWithPath: done.local.path), to: dest)
		return FileManager.default.fileExists(atPath: dest.path) ? dest.path : nil
	}

	func files(in chatId: Int64) async throws -> [TelegramChatFile] {
		let api = ensureClient()
		var out: [TelegramChatFile] = []
		var from: Int64 = 0
		for _ in 0..<5 {
			let page = try await api.searchChatMessages(
				chatId: chatId, filter: .searchMessagesFilterDocument, fromMessageId: from,
				limit: 100, offset: 0, query: "", senderId: nil, topicId: nil)
			for message in page.messages {
				guard case .messageDocument(let md) = message.content,
				      TelegramFileKind.of(filename: md.document.fileName) != nil else { continue }
				out.append(.init(id: message.id, chatId: chatId, tdFileId: md.document.document.id, filename: md.document.fileName,
				                 size: md.document.document.size,
				                 date: Date(timeIntervalSince1970: TimeInterval(message.date))))
			}
			if page.nextFromMessageId == 0 || page.messages.isEmpty { break }
			from = page.nextFromMessageId
		}
		return out
	}

	private func chatFile(from message: Message, chatTitle: String) -> TelegramChatFile? {
		guard case .messageDocument(let md) = message.content,
		      TelegramFileKind.of(filename: md.document.fileName) != nil else { return nil }
		return .init(id: message.id, chatId: message.chatId, tdFileId: md.document.document.id,
		             filename: md.document.fileName, size: md.document.document.size,
		             date: Date(timeIntervalSince1970: TimeInterval(message.date)),
		             chatTitle: chatTitle)
	}

	func newestFiles(in chatId: Int64, limit: Int) async throws -> [TelegramChatFile] {
		let page = try await ensureClient().searchChatMessages(
			chatId: chatId, filter: .searchMessagesFilterDocument, fromMessageId: 0,
			limit: limit, offset: 0, query: "", senderId: nil, topicId: nil)
		return page.messages.compactMap { chatFile(from: $0, chatTitle: "") }
	}

	/// One debounced pair of TDLib searches (channels, then groups) per
	/// page. Private chats are excluded by the chat-type filter, matching
	/// the channels/groups-with-files scope. Callers debounce and cancel.
	func searchFiles(query: String, knownTitles: [Int64: String],
	                 channelOffset: String?, groupOffset: String?) async throws -> TelegramGlobalSearchPage {
		let api = ensureClient()
		var titles = knownTitles
		var out: [TelegramChatFile] = []
		var nextChannel: String?
		var nextGroup: String?
		// (offset, isChannel) — sequential on purpose: two small calls, no burst.
		for (offset, isChannel) in [(channelOffset, true), (groupOffset, false)] {
			guard let offset else { continue }
			try Task.checkCancellation()
			let page = try await api.searchMessages(
				chatList: .chatListMain,
				chatTypeFilter: isChannel ? .searchMessagesChatTypeFilterChannel
				                          : .searchMessagesChatTypeFilterGroup,
				filter: .searchMessagesFilterDocument, limit: 50, maxDate: 0, minDate: 0,
				offset: offset, query: query)
			for message in page.messages {
				if titles[message.chatId] == nil {
					titles[message.chatId] = (try? await api.getChat(chatId: message.chatId))?.title ?? ""
				}
				if let file = chatFile(from: message, chatTitle: titles[message.chatId] ?? "") {
					out.append(file)
				}
			}
			let next = page.messages.isEmpty || page.nextOffset.isEmpty ? nil : page.nextOffset
			if isChannel { nextChannel = next } else { nextGroup = next }
		}
		out.sort { $0.date > $1.date }
		return .init(files: out, channelOffset: nextChannel, groupOffset: nextGroup)
	}

	private func summary(from chat: Chat) async -> TelegramChatSummary {
		var isChannel = false
		if case .chatTypeSupergroup(let sg) = chat.type { isChannel = sg.isChannel }
		var summary = TelegramChatSummary(id: chat.id, title: chat.title, isChannel: isChannel, fileCount: 0)
		if let photo = chat.photo { summary.photoPath = await cachedPhoto(chatId: chat.id, photo: photo) }
		return summary
	}

	/// Channels/groups only: a public username resolving to a user or bot
	/// is rejected, keeping the no-personal-chats scope.
	private func publicChannelOrGroup(username: String) async throws -> Chat {
		let chat = try await ensureClient().searchPublicChat(username: username)
		switch chat.type {
		case .chatTypeSupergroup, .chatTypeBasicGroup: return chat
		default: throw TelegramError.notChannelOrGroup
		}
	}

	func previewJoin(_ target: TelegramJoinTarget) async throws -> TelegramJoinPreview {
		switch target {
		case .inviteLink(let link):
			let info = try await ensureClient().checkChatInviteLink(inviteLink: link)
			return .init(target: target, title: info.title,
			             memberCount: info.memberCount > 0 ? info.memberCount : nil,
			             isChannel: nil, createsJoinRequest: info.createsJoinRequest)
		case .username(let name):
			let chat = try await publicChannelOrGroup(username: name)
			var isChannel = false
			if case .chatTypeSupergroup(let sg) = chat.type { isChannel = sg.isChannel }
			return .init(target: target, title: chat.title, memberCount: nil,
			             isChannel: isChannel, createsJoinRequest: false)
		}
	}

	func join(_ target: TelegramJoinTarget) async throws -> TelegramChatSummary {
		switch target {
		case .inviteLink(let link):
			let api = ensureClient()
			// joinChatByInviteLink returns a ChatJoinResult, not the Chat;
			// re-check the link after joining to learn the chat id.
			_ = try await api.joinChatByInviteLink(inviteLink: link)
			let info = try await api.checkChatInviteLink(inviteLink: link)
			guard info.chatId != 0 else { throw TelegramError.invalidJoinLink }
			return await summary(from: try await api.getChat(chatId: info.chatId))
		case .username(let name):
			let chat = try await publicChannelOrGroup(username: name)
			do {
				_ = try await ensureClient().joinChat(chatId: chat.id)
			} catch let error as TDLibKit.Error where error.message.contains("ALREADY") {
				// Already a member: joining again is a no-op success.
			}
			return await summary(from: chat)
		}
	}

	func download(_ file: TelegramChatFile, control: TelegramDownloadControl, progress: @escaping (Int64, Int64) -> Void) async throws -> URL {
		let api = ensureClient()
		// Async download + polling: synchronous:true gives no progress and a
		// large IPA looks frozen/dead. Poll getFile until completed.
		// Pause/cancel come from the Downloads tab via `control`: pausing
		// stops TDLib (partial bytes stay cached), resuming re-issues
		// downloadFile and TDLib continues from the cached part.
		var current = try await api.downloadFile(fileId: file.tdFileId, limit: 0, offset: 0, priority: 32, synchronous: false)
		var tdPaused = false
		var deadline = Date().addingTimeInterval(30 * 60)
		while !current.local.isDownloadingCompleted {
			switch control.state {
			case .cancelled:
				_ = try? await api.cancelDownloadFile(fileId: current.id, onlyIfPending: false)
				throw CancellationError()
			case .paused:
				if !tdPaused {
					_ = try? await api.cancelDownloadFile(fileId: current.id, onlyIfPending: false)
					tdPaused = true
				}
				deadline = deadline.addingTimeInterval(0.5)   // paused time doesn't count
				try await Task.sleep(nanoseconds: 500_000_000)
				continue
			case .running:
				if tdPaused {
					tdPaused = false
					current = try await api.downloadFile(fileId: current.id, limit: 0, offset: 0, priority: 32, synchronous: false)
				}
			}
			if !current.local.isDownloadingActive && current.local.downloadedSize == 0 {
				// TDLib refused/stopped the download (e.g. file expired): retry once via fresh message scan.
				if let fresh = try await files(in: file.chatId).first(where: { $0.id == file.id }), fresh.tdFileId != file.tdFileId {
					current = try await api.downloadFile(fileId: fresh.tdFileId, limit: 0, offset: 0, priority: 32, synchronous: false)
				} else { throw TelegramError.downloadFailed }
			}
			guard Date() < deadline else { throw TelegramError.downloadFailed }
			progress(current.local.downloadedSize, file.size)
			try await Task.sleep(nanoseconds: 500_000_000)
			current = try await api.getFile(fileId: current.id)
		}
		progress(file.size, file.size)
		guard !current.local.path.isEmpty else { throw TelegramError.downloadFailed }
		let dest = FileManager.default.temporaryDirectory.appendingPathComponent(file.filename)
		try? FileManager.default.removeItem(at: dest)
		try FileManager.default.copyItem(at: URL(fileURLWithPath: current.local.path), to: dest)
		return dest
	}

	func logout() async {
		if let client { _ = try? await client.logOut() }
		client = nil; manager = nil; configured = false
		TelegramKeychain.set(nil, for: "dbKey")
		try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent("Telegram"))
	}
}

func telegramErrorMessage(_ error: Swift.Error) -> String {
	if let td = error as? TDLibKit.Error {
		if td.code == 406 { return String.localized("Telegram error 406.") }
		if td.code == 401 && td.message.localizedCaseInsensitiveContains("encryption key") {
			return String.localized("Telegram session was reset. Enter the login code to connect again.")
		}
		return String.localized("Telegram error %lld: %@", arguments: td.code, td.message)
	}
	return error.localizedDescription
}

@MainActor
final class TelegramFilesModel: ObservableObject {
	static let shared = TelegramFilesModel()
	@Published var chats: [TelegramChatSummary] = []
	@Published var files: [TelegramChatFile] = []
	@Published var errorMessage: String?
	@Published var isConnected = false
	@Published var isRestoring = false
	/// True only when Telegram actually asks for a fresh code/password;
	/// the Connect card stays hidden while a saved session restores.
	@Published var needsLogin = false
	var hasSavedSession: Bool { credentials.hasSavedSession }
	private var restoreTask: Task<Void, Never>?
	private var _autoRefreshTask: Task<Void, Never>?
	@Published var downloadProgress: [Int64: Double] = [:]   // message id -> 0...1
	private var _progressPublishedAt: [Int64: Foundation.Date] = [:]
	/// Downloads already running, keyed chat+message like the
	/// DownloadManager entry id, so a second tap (Search row, context
	/// menu, swipe) can't start a duplicate TDLib download feeding
	/// the same Downloads-tab entry.
	private var _activeDownloadKeys: Set<String> = []
	var credentials = TelegramCredentials()
	private let client: TelegramClientAdapter = LiveTelegramClient()

	private init() {
		// Show last known channels instantly, then restore the session.
		if credentials.hasSavedSession { chats = Self.loadCachedChats() }
		restoreSessionIfNeeded()
	}

	private static var chatCacheURL: URL {
		URL.applicationSupportDirectory.appendingPathComponent("TelegramChatsCache.json")
	}
	private static func loadCachedChats() -> [TelegramChatSummary] {
		guard let data = try? Data(contentsOf: chatCacheURL),
		      let decoded = try? JSONDecoder().decode([TelegramChatSummary].self, from: data)
		else { return [] }
		return decoded
	}
	private func cacheChats() {
		if let data = try? JSONEncoder().encode(chats) {
			try? data.write(to: Self.chatCacheURL, options: .atomic)
		}
	}

	/// Silent auto-reconnect from the saved TDLib session + Keychain
	/// credentials. No code/password: if Telegram wants a fresh login,
	/// needsLogin flips on and only then does the Connect card appear.
	func restoreSessionIfNeeded() {
		guard !isConnected, restoreTask == nil, credentials.hasSavedSession else { return }
		isRestoring = true
		restoreTask = Task { [weak self] in
			guard let self else { return }
			defer { self.isRestoring = false; self.restoreTask = nil }
			do {
				try await self.client.login(credentials: self.credentials, code: nil, password: nil)
				self.credentials.hasSavedSession = true
				self.isConnected = true
				self.needsLogin = false
				self.chats = try await self.client.channels()
				self.cacheChats(); self.startAutoRefresh()
				// Runs after this task's defer clears isRestoring (MainActor order).
				Task { await self.checkPinnedChannelsForNewFiles() }
			} catch TelegramError.needCode, TelegramError.needPassword, TelegramError.closed {
				self.needsLogin = true
			} catch {
				// Transient failure: keep cached channels, retry next open.
				self.errorMessage = telegramErrorMessage(error)
			}
		}
	}

	/// Channels keep updating continuously while connected (every 60s),
	/// so new files/counts appear without manual pull-to-refresh.
	func startAutoRefresh() {
		guard _autoRefreshTask == nil else { return }
		_autoRefreshTask = Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(nanoseconds: 60_000_000_000)
				guard let self, self.isConnected else { continue }
				if let fresh = try? await self.client.channels() {
					self.chats = fresh; self.cacheChats()
				}
			}
		}
	}

	func connect(code: String?, password: String? = nil) async {
		errorMessage = nil
		do {
			try await client.login(credentials: credentials, code: code, password: password)
			credentials.hasSavedSession = true
			isConnected = true; needsLogin = false
			chats = try await client.channels(); cacheChats(); startAutoRefresh()
			Task { await checkPinnedChannelsForNewFiles() }
		} catch {
			if case TelegramError.needCode = error { needsLogin = true }
			if case TelegramError.needPassword = error { needsLogin = true }
			errorMessage = telegramErrorMessage(error)
		}
	}
	@discardableResult
	func downloadAndImport(_ file: TelegramChatFile) async -> Bool {
		let key = "\(file.chatId)_\(file.id)"
		guard !_activeDownloadKeys.contains(key) else { return false }
		_activeDownloadKeys.insert(key)
		errorMessage = nil
		downloadProgress[file.id] = 0
		defer {
			_activeDownloadKeys.remove(key)
			downloadProgress[file.id] = nil; _progressPublishedAt[file.id] = nil
		}
		// Show in the Downloads tab like any other download, with working
		// progress and pause/resume/cancel wired to TDLib.
		let control = TelegramDownloadControl()
		let entry = DownloadManager.shared.startExternalDownload(
			id: "FeatherManualDownload_Telegram_\(file.chatId)_\(file.id)",
			fileName: file.filename, totalBytes: file.size,
			pause: { control.pause() }, resume: { control.resume() }, cancel: { control.cancel() })
		do {
			let url = try await client.download(file, control: control) { [weak self] downloaded, total in
				DownloadManager.shared.updateExternalProgress(entry, bytesDownloaded: downloaded, totalBytes: total)
				Task { @MainActor in
					// TDLib reports per chunk; publishing each one
					// re-rendered every Telegram observer (Home,
					// Sources, Search) many times a second.
					guard let self else { return }
					let progress = total > 0 ? min(1, Double(downloaded) / Double(total)) : 0
					let now = Date()
					if progress >= 1 || now.timeIntervalSince(self._progressPublishedAt[file.id] ?? .distantPast) >= 0.2 {
						self._progressPublishedAt[file.id] = now
						self.downloadProgress[file.id] = progress
					}
				}
			}
			switch file.kind {
			case .ipa:
				// Wait for the actual import so success/failure is real, not assumed.
				let importError = await withCheckedContinuation { (continuation: CheckedContinuation<Swift.Error?, Never>) in
					_ = DownloadManager.shared.startArchive(from: url, appName: file.filename) { error in
						continuation.resume(returning: error.map { $0 as Swift.Error })
					}
				}
				if let importError { throw importError }
				// Import entry takes over in the Downloads tab; no duplicate history.
				DownloadManager.shared.finishExternalDownload(entry, recordHistory: false)
			case .dylib, .deb:
				guard TweakManager.shared.addTweak(name: url.deletingPathExtension().lastPathComponent, from: url) != nil
				else { throw TelegramError.downloadFailed }
				DownloadManager.shared.finishExternalDownload(entry)
			case nil: throw TelegramError.downloadFailed
			}
			return true
		} catch is CancellationError {
			// User cancelled from the Downloads tab; entry already removed there.
			return false
		} catch {
			DownloadManager.shared.finishExternalDownload(entry, error: error)
			errorMessage = telegramErrorMessage(error)
			return false
		}
	}
	func open(_ chat: TelegramChatSummary) async {
		do { files = try await client.files(in: chat.id).filter { $0.kind != nil } }
		catch { errorMessage = telegramErrorMessage(error) }
	}

	// MARK: - Global search & join

	func searchFiles(query: String, channelOffset: String?, groupOffset: String?) async throws -> TelegramGlobalSearchPage {
		guard isConnected else { throw TelegramError.notConnected }
		let titles = Dictionary(uniqueKeysWithValues: chats.map { ($0.id, $0.title) })
		return try await client.searchFiles(query: query, knownTitles: titles,
		                                    channelOffset: channelOffset, groupOffset: groupOffset)
	}

	func previewJoin(_ target: TelegramJoinTarget) async throws -> TelegramJoinPreview {
		guard isConnected else { throw TelegramError.notConnected }
		return try await client.previewJoin(target)
	}

	/// Joins, then refreshes the channel list so the new channel appears
	/// (and is searchable) without a manual pull-to-refresh.
	func join(_ target: TelegramJoinTarget) async throws -> TelegramChatSummary {
		guard isConnected else { throw TelegramError.notConnected }
		let joined = try await client.join(target)
		if let refreshed = try? await client.channels() {
			chats = refreshed; cacheChats()
		} else if !chats.contains(where: { $0.id == joined.id }) {
			chats.append(joined); cacheChats()
		}
		return chats.first { $0.id == joined.id } ?? joined
	}

	// MARK: - Pinned-channel new-file notifications
	//
	// Local notifications only. The check runs when RyukSign opens (session
	// restore / connect / Telegram screen) and, once the coordinator wires
	// the one line noted in the batch report, from the existing
	// BGAppRefresh pass. iOS decides background timing, so an alert can be
	// delayed — the UI says exactly that, nothing stronger.

	static let pinnedIdsKey = "telegramPinnedChatIds"            // shared with the views/Home
	static let pinnedNotificationsKey = "telegramPinnedNotifications"
	private static let _pinnedBaselineKey = "telegramPinnedFileBaseline"
	private static let _pinnedLastCheckKey = "telegramPinnedFileLastCheck"
	private var isCheckingPinned = false

	/// Parse the stored pin list, de-duplicated in pin order.
	/// A raw value with a repeated id (backup restore, older
	/// build, double pin) used to surface the same channel
	/// twice in every shelf/list — duplicate ForEach identities.
	static func parsePinnedIds(_ raw: String) -> [Int64] {
		var seen = Set<Int64>()
		return raw.split(separator: ",")
			.compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
			.filter { seen.insert($0).inserted }
	}

	static var pinnedChatIds: [Int64] {
		parsePinnedIds(UserDefaults.standard.string(forKey: pinnedIdsKey) ?? "")
	}
	var pinnedNotificationsEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Self.pinnedNotificationsKey) }
		set { UserDefaults.standard.set(newValue, forKey: Self.pinnedNotificationsKey) }
	}

	private func pinnedBaseline() -> [String: Int64] {
		guard let data = UserDefaults.standard.data(forKey: Self._pinnedBaselineKey),
		      let decoded = try? JSONDecoder().decode([String: Int64].self, from: data)
		else { return [:] }
		return decoded
	}
	private func savePinnedBaseline(_ baseline: [String: Int64]) {
		if let data = try? JSONEncoder().encode(baseline) {
			UserDefaults.standard.set(data, forKey: Self._pinnedBaselineKey)
		}
	}

	/// Records a channel's newest file without notifying, so pinning (or
	/// enabling notifications) never floods alerts for old files.
	func seedPinnedBaseline(chatId: Int64) async {
		guard isConnected, let newest = try? await client.newestFiles(in: chatId, limit: 1).first
		else { return }
		var baseline = pinnedBaseline()
		baseline[String(chatId)] = max(baseline[String(chatId)] ?? 0, newest.id)
		savePinnedBaseline(baseline)
	}
	func seedAllPinnedBaselines() async {
		for chatId in Self.pinnedChatIds.prefix(10) { await seedPinnedBaseline(chatId: chatId) }
	}

	/// Diffs each pinned channel's newest files against the baseline and
	/// posts one local notification per channel with new files. Throttled;
	/// silent when disconnected, unauthorized, or a fresh login is needed.
	func checkPinnedChannelsForNewFiles(force: Bool = false) async {
		guard pinnedNotificationsEnabled, !isCheckingPinned, !isRestoring else { return }
		let pinned = Array(Self.pinnedChatIds.prefix(10))
		guard !pinned.isEmpty else { return }
		let last = UserDefaults.standard.double(forKey: Self._pinnedLastCheckKey)
		guard force || Date().timeIntervalSince1970 - last > 60 else { return }
		let settings = await UNUserNotificationCenter.current().notificationSettings()
		guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
		isCheckingPinned = true
		defer { isCheckingPinned = false }
		if !isConnected {
			// Background wake: restore silently; a code/password prompt
			// can't be answered there, so bail without touching baselines.
			guard credentials.hasSavedSession,
			      (try? await client.login(credentials: credentials, code: nil, password: nil)) != nil
			else { return }
			isConnected = true; needsLogin = false
			// No channel-list refresh here: background time is short and
			// cached titles (loaded in init) are enough for the alert text.
		}
		UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self._pinnedLastCheckKey)
		var baseline = pinnedBaseline()
		for chatId in pinned {
			guard let found = try? await client.newestFiles(in: chatId, limit: 50),
			      let newest = found.map(\.id).max() else { continue }
			let key = String(chatId)
			defer { baseline[key] = max(baseline[key] ?? 0, newest) }
			guard let seen = baseline[key] else { continue }   // first sight: seed only
			let fresh = found.filter { $0.id > seen }.sorted { $0.date > $1.date }
			guard let first = fresh.first else { continue }
			let title = chats.first { $0.id == chatId }?.title ?? String.localized("Pinned channel")
			let content = UNMutableNotificationContent()
			content.title = .localized("New file in %@", arguments: title)
			content.body = fresh.count == 1
				? first.filename
				: String.localized("%lld new files, newest: %@", arguments: fresh.count, first.filename)
			content.sound = .default
			NotificationRouter.configure(content, kind: .telegram, route: .telegram(chatID: chatId))
			try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
				identifier: "telegram.pinned.\(chatId).\(newest)", content: content, trigger: nil))
		}
		savePinnedBaseline(baseline)
	}
	func disconnect() {
		Task { await client.logout() }
		credentials.clear(); isConnected = false; needsLogin = false; chats = []; files = []
		pinnedNotificationsEnabled = false
		UserDefaults.standard.removeObject(forKey: Self._pinnedBaselineKey)
		UserDefaults.standard.removeObject(forKey: Self._pinnedLastCheckKey)
		try? FileManager.default.removeItem(at: Self.chatCacheURL)
	}
}
