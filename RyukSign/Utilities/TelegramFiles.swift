import Foundation
import UIKit
import Security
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
	var kind: TelegramFileKind? { .of(filename: filename) }
}

struct TelegramChatSummary: Identifiable, Hashable {
	let id: Int64
	let title: String
	let isChannel: Bool
	let fileCount: Int
	var photoPath: String? = nil   // cached original channel photo (small variant)
}

enum TelegramKeychain {
	private static let service = "RyukSign.Telegram"
	static func set(_ value: String?, for key: String) {
		let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service, kSecAttrAccount as String: key]
		SecItemDelete(query as CFDictionary)
		guard let value, let data = value.data(using: .utf8) else { return }
		var item = query
		item[kSecValueData as String] = data
		item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		SecItemAdd(item as CFDictionary, nil)
	}
	static func get(_ key: String) -> String? {
		var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service, kSecAttrAccount as String: key]
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var out: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
		      let data = out as? Data else { return nil }
		return String(data: data, encoding: .utf8)
	}
}

/// Credentials the user creates at my.telegram.org (their own api_id/api_hash,
/// like every third-party Telegram client). Stored in Keychain only.
struct TelegramCredentials {
	var apiId: String { get { TelegramKeychain.get("apiId") ?? "" } set { TelegramKeychain.set(newValue, for: "apiId") } }
	var apiHash: String { get { TelegramKeychain.get("apiHash") ?? "" } set { TelegramKeychain.set(newValue, for: "apiHash") } }
	var phone: String { get { TelegramKeychain.get("phone") ?? "" } set { TelegramKeychain.set(newValue, for: "phone") } }
	var isConfigured: Bool { !apiId.isEmpty && !apiHash.isEmpty && !phone.isEmpty }
	func clear() { ["apiId", "apiHash", "phone"].forEach { TelegramKeychain.set(nil, for: $0) } }
}

protocol TelegramClientAdapter {
	func login(credentials: TelegramCredentials, code: String?, password: String?) async throws
	func channels() async throws -> [TelegramChatSummary]
	func files(in chatId: Int64) async throws -> [TelegramChatFile]
	func download(_ file: TelegramChatFile, progress: @escaping (Double) -> Void) async throws -> URL
	func logout() async
}

enum TelegramError: LocalizedError {
	case needCode, needPassword, badCredentials, closed, unsupportedState(String), downloadFailed
	var errorDescription: String? {
		switch self {
		case .needCode: return "Telegram sent a login code. Enter it above and tap Connect again."
		case .needPassword: return "Two-step verification is on. Enter your Telegram password above and tap Connect again."
		case .badCredentials: return "Check API ID and API Hash from my.telegram.org (hash is 32 characters)."
		case .closed: return "Telegram session closed. Tap Connect to sign in again."
		case .unsupportedState(let s): return "Telegram asks for a step RyukSign can't do yet: \(s)"
		case .downloadFailed: return "Telegram download did not finish. Try again."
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

	private func encryptionKey() -> Data {
		if let saved = TelegramKeychain.get("dbKey"), let data = Data(base64Encoded: saved) { return data }
		var bytes = [UInt8](repeating: 0, count: 32)
		_ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
		let data = Data(bytes)
		TelegramKeychain.set(data.base64EncodedString(), for: "dbKey")
		return data
	}

	func login(credentials: TelegramCredentials, code: String?, password: String?) async throws {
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
					out.append(.init(id: id, title: chat.title, isChannel: false, fileCount: found.count))
					photos[id] = chat.photo
				}
			default:
				continue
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

	func download(_ file: TelegramChatFile, progress: @escaping (Double) -> Void) async throws -> URL {
		let api = ensureClient()
		// Async download + polling: synchronous:true gives no progress and a
		// large IPA looks frozen/dead. Poll getFile until completed.
		var current = try await api.downloadFile(fileId: file.tdFileId, limit: 0, offset: 0, priority: 32, synchronous: false)
		let deadline = Date().addingTimeInterval(30 * 60)
		while !current.local.isDownloadingCompleted {
			if !current.local.isDownloadingActive && current.local.downloadedSize == 0 {
				// TDLib refused/stopped the download (e.g. file expired): retry once via fresh message scan.
				if let fresh = try await files(in: file.chatId).first(where: { $0.id == file.id }), fresh.tdFileId != file.tdFileId {
					current = try await api.downloadFile(fileId: fresh.tdFileId, limit: 0, offset: 0, priority: 32, synchronous: false)
				} else { throw TelegramError.downloadFailed }
			}
			guard Date() < deadline else { throw TelegramError.downloadFailed }
			if file.size > 0 { progress(min(1, Double(current.local.downloadedSize) / Double(file.size))) }
			try await Task.sleep(nanoseconds: 500_000_000)
			current = try await api.getFile(fileId: current.id)
		}
		progress(1)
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
		return td.code == 406 ? "Telegram error 406." : "Telegram error \(td.code): \(td.message)"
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
	@Published var downloadProgress: [Int64: Double] = [:]   // message id -> 0...1
	var credentials = TelegramCredentials()
	private let client: TelegramClientAdapter = LiveTelegramClient()

	func connect(code: String?, password: String? = nil) async {
		errorMessage = nil
		do { try await client.login(credentials: credentials, code: code, password: password); isConnected = true; chats = try await client.channels() }
		catch { errorMessage = telegramErrorMessage(error) }
	}
	@discardableResult
	func downloadAndImport(_ file: TelegramChatFile) async -> Bool {
		errorMessage = nil
		downloadProgress[file.id] = 0
		defer { downloadProgress[file.id] = nil }
		do {
			let url = try await client.download(file) { [weak self] value in
				Task { @MainActor in self?.downloadProgress[file.id] = value }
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
			case .dylib, .deb:
				guard TweakManager.shared.addTweak(name: url.deletingPathExtension().lastPathComponent, from: url) != nil
				else { throw TelegramError.downloadFailed }
			case nil: throw TelegramError.downloadFailed
			}
			return true
		} catch { errorMessage = telegramErrorMessage(error); return false }
	}
	func open(_ chat: TelegramChatSummary) async {
		do { files = try await client.files(in: chat.id).filter { $0.kind != nil } }
		catch { errorMessage = telegramErrorMessage(error) }
	}
	func disconnect() { Task { await client.logout() }; credentials.clear(); isConnected = false; chats = []; files = [] }
}
