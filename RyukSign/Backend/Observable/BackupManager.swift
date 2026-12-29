//
//  BackupManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Zip

struct BackupComponents: OptionSet, Hashable, Codable {
	let rawValue: Int

	static let certificates = BackupComponents(rawValue: 1 << 0)
	static let sources = BackupComponents(rawValue: 1 << 1)
	static let settings = BackupComponents(rawValue: 1 << 2)
	static let tweaks = BackupComponents(rawValue: 1 << 3)
	/// GitHub token + Telegram credentials/session. Secrets, so this
	/// component is only written into a password-encrypted backup.
	static let accounts = BackupComponents(rawValue: 1 << 4)

	static let ordered: [BackupComponents] = [.certificates, .sources, .settings, .tweaks, .accounts]

	init(rawValue: Int) { self.rawValue = rawValue }

	init(from decoder: Decoder) throws {
		rawValue = try decoder.singleValueContainer().decode(Int.self)
	}

	func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(rawValue)
	}

	var title: String {
		switch self {
		case .certificates: .localized("Certificates")
		case .sources: .localized("Sources")
		case .settings: .localized("Settings")
		case .tweaks: .localized("Tweaks")
		case .accounts: .localized("Accounts & Tokens")
		default: ""
		}
	}

	var icon: String {
		switch self {
		case .certificates: "checkmark.seal"
		case .sources: TabEnum.sources.icon
		case .settings: "gear"
		case .tweaks: TabEnum.tweaks.icon
		case .accounts: "key.fill"
		default: "questionmark"
		}
	}
}

struct BackupManifest: Codable {
	var version: Int
	var createdAt: Date
	var appVersion: String
	var contents: BackupComponents?
	var includesTweaks: Bool?
	var includesAccounts: Bool?
	var counts: [String: Int]?
	var selectedCertUUID: String?
	var certificates: [Cert]
	var sources: [Source]

	struct Cert: Codable {
		var uuid: String
		var nickname: String?
		var password: String?
		var expiration: Date
		var ppq: Bool
	}

	struct Source: Codable {
		var identifier: String
		var name: String?
		var url: URL
		var iconURL: URL?
	}

	var storedContents: BackupComponents {
		if let contents { return contents }
		var inferred: BackupComponents = [.settings]
		if !certificates.isEmpty { inferred.insert(.certificates) }
		if !sources.isEmpty { inferred.insert(.sources) }
		if includesTweaks == true { inferred.insert(.tweaks) }
		if includesAccounts == true { inferred.insert(.accounts) }
		return inferred
	}

	func count(of component: BackupComponents) -> Int? {
		switch component {
		case .certificates: certificates.count
		case .sources: sources.count
		default: counts?[String(component.rawValue)]
		}
	}
}

final class BackupArchive: Identifiable {
	let id = UUID()
	let manifest: BackupManifest
	fileprivate let root: URL
	private let _work: URL

	fileprivate init(manifest: BackupManifest, root: URL, work: URL) {
		self.manifest = manifest
		self.root = root
		self._work = work
	}

	deinit {
		try? FileManager.default.removeItem(at: _work)
	}

	var contents: BackupComponents { manifest.storedContents }
}

struct BackupRestoreSummary {
	private(set) var restored: BackupComponents = []
	private var _added: [BackupComponents: Int] = [:]
	private var _skipped: [BackupComponents: Int] = [:]

	mutating func record(_ component: BackupComponents, added: Int, skipped: Int) {
		restored.insert(component)
		_added[component] = added
		_skipped[component] = max(0, skipped)
	}

	var lines: [String] {
		BackupComponents.ordered.compactMap { component in
			guard restored.contains(component) else { return nil }
			let added = _added[component] ?? 0
			let skipped = _skipped[component] ?? 0
			return skipped > 0
			? String.localized("%@: %lld added, %lld skipped", arguments: component.title, added, skipped)
			: String.localized("%@: %lld added", arguments: component.title, added)
		}
	}
}

@MainActor
final class BackupManager {
	static let shared = BackupManager()
	private let _fm = FileManager.default

	enum Failure: LocalizedError {
		case empty
		case accountsNeedPassword

		var errorDescription: String? {
			switch self {
			case .empty: String.localized("Nothing to back up.")
			case .accountsNeedPassword: String.localized("Accounts & Tokens can only be included in a password-encrypted backup. Set a password and try again.")
			}
		}
	}

	/// Secrets payload of the accounts component. Only ever written inside
	/// the password-sealed archive (AES-GCM, PBKDF2), never in the clear.
	private struct AccountSecrets: Codable {
		var githubToken: String?
		var telegramApiId: String?
		var telegramApiHash: String?
		var telegramPhone: String?
		var telegramDbKey: String?
		var telegramPinnedChatIds: String?
	}

	private static var _telegramDirectory: URL {
		URL.applicationSupportDirectory.appendingPathComponent("Telegram", isDirectory: true)
	}

	private static var _telegramChatsCache: URL {
		URL.applicationSupportDirectory.appendingPathComponent("TelegramChatsCache.json")
	}

	/// File-backed settings the defaults plist cannot carry: per-app and
	/// preset icons, and where each library app came from.
	private static var _settingsExtras: [(archiveName: String, source: URL)] {
		let support = URL.applicationSupportDirectory
		return [
			("lastSigningIcons", support.appendingPathComponent("LastSigningIcons", isDirectory: true)),
			("presetIcons", support.appendingPathComponent("PresetIcons", isDirectory: true)),
			("AppOrigins.json", support.appendingPathComponent("AppOrigins.json")),
		]
	}

	/// Any key in the app's namespaces except device specific ones
	private static let _settingPrefixes = ["Feather.", "feather.", "RyukSign.", "signing_options", "wasm."]
	private static let _settingDenylist: Set<String> = [
		Storage.selectedCertificateKey,      // restored from the manifest only when that cert comes back
		"feather.selectedCert",
		"RyukSign.premiumSourceHosts",       // premium activation is install-bound
		"RyukSign.defaultImportFolderName",
		"RyukSign.offloadedApps",
		"RyukSign.defaultImportFolderBookmark", // security-scoped, dead on another install
		"Feather.downloadBubblePositionX",
		"Feather.downloadBubblePositionY",
		"Feather.webManager.pass", // secret, never in a plain settings export
		"wasm.profileImagePath", // device-local file path; image itself is not backed up
		"wasm.backgroundImagePath", // same: local file, link still backs up
	]

	/// Keys outside the app prefixes that are still ours to restore.
	private static let _settingAllowlist: Set<String> = [
		"telegramPinnedChatIds", // pinned Telegram channels/groups
		"telegramPinnedNotifications",
	]

	static func isBackupableSettingKey(_ key: String) -> Bool {
		if _settingAllowlist.contains(key) { return true }
		guard _settingPrefixes.contains(where: { key.hasPrefix($0) }) else { return false }
		if _settingDenylist.contains(key) { return false }
		if key.hasPrefix("Feather.certHash.") { return false }
		if key.hasPrefix("RyukSign.importFolderBookmark.") { return false }
		return true
	}

	func availableComponents() -> (components: BackupComponents, counts: [BackupComponents: Int]) {
		let counts: [BackupComponents: Int] = [
			.certificates: Storage.shared.getAllCertificates().count,
			.sources: Storage.shared.getSources().count,
			.tweaks: TweakManager.shared.tweaks.count,
			.settings: UserDefaults.standard.dictionaryRepresentation().keys.filter(Self.isBackupableSettingKey).count,
			.accounts: (GitHubTokenStore.token != nil ? 1 : 0)
				+ (TelegramCredentials().isConfigured ? 1 : 0),
		]
		var components: BackupComponents = []
		for (component, count) in counts where count > 0 { components.insert(component) }
		return (components, counts)
	}

	func makeBackup(password: String, components: BackupComponents) async throws -> URL {
		let staging = _fm.uniqueTemporaryDirectory("RyukBackup")
		try _fm.createDirectory(at: staging, withIntermediateDirectories: true)
		defer { try? _fm.removeItem(at: staging) }

		var written: BackupComponents = []
		var counts: [String: Int] = [:]
		var certEntries: [BackupManifest.Cert] = []
		var sources: [BackupManifest.Source] = []
		var selectedUUID: String?

		if components.contains(.certificates) {
			let certs = Storage.shared.getAllCertificates()
			let certsDir = staging.appendingPathComponent("certs")
			for cert in certs {
				guard
					let uuid = cert.uuid,
					let p12 = Storage.shared.getFile(.certificate, from: cert),
					let provision = Storage.shared.getFile(.provision, from: cert)
				else { continue }

				let dst = certsDir.appendingPathComponent(uuid)
				try _fm.createDirectory(at: dst, withIntermediateDirectories: true)
				try _fm.copyItem(at: p12, to: dst.appendingPathComponent("certificate.p12"))
				try _fm.copyItem(at: provision, to: dst.appendingPathComponent("certificate.mobileprovision"))
				certEntries.append(.init(
					uuid: uuid,
					nickname: cert.nickname,
					password: cert.password,
					expiration: cert.expiration ?? Date(),
					ppq: cert.ppQCheck
				))
			}

			let stored = UserDefaults.standard.string(forKey: Storage.selectedCertificateKey)
			selectedUUID = certs.first { $0.uuid == stored }?.uuid
			if !certEntries.isEmpty { written.insert(.certificates) }
		}

		if components.contains(.sources) {
			sources = Storage.shared.getSources().compactMap { source in
				guard let url = source.sourceURL, let identifier = source.identifier else { return nil }
				guard !RyukSignAPI.isPremiumSource(url) else { return nil }
				return .init(identifier: identifier, name: source.name, url: url, iconURL: source.iconURL)
			}
			if !sources.isEmpty { written.insert(.sources) }
		}

		if components.contains(.settings) {
			var settings: [String: Any] = [:]
			for (key, value) in UserDefaults.standard.dictionaryRepresentation() where Self.isBackupableSettingKey(key) {
				settings[key] = value
			}
			if !settings.isEmpty {
				let data = try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
				try data.write(to: staging.appendingPathComponent("settings.plist"))
				counts[String(BackupComponents.settings.rawValue)] = settings.count
				written.insert(.settings)
			}

			for extra in Self._settingsExtras where _fm.fileExists(atPath: extra.source.path) {
				try _fm.copyItem(at: extra.source, to: staging.appendingPathComponent(extra.archiveName))
				written.insert(.settings)
			}
		}

		if components.contains(.tweaks), _fm.fileExists(atPath: _fm.tweaksLibrary.path) {
			try _fm.copyItem(at: _fm.tweaksLibrary, to: staging.appendingPathComponent("tweaks"))
			counts[String(BackupComponents.tweaks.rawValue)] = TweakManager.shared.tweaks.count
			written.insert(.tweaks)
		}

		if components.contains(.accounts) {
			// Tokens and the Telegram session key must never land in an
			// unencrypted (plainMagic) backup.
			guard !password.isEmpty else { throw Failure.accountsNeedPassword }

			let secrets = AccountSecrets(
				githubToken: GitHubTokenStore.token,
				telegramApiId: TelegramKeychain.get("apiId"),
				telegramApiHash: TelegramKeychain.get("apiHash"),
				telegramPhone: TelegramKeychain.get("phone"),
				telegramDbKey: TelegramKeychain.get("dbKey"),
				telegramPinnedChatIds: UserDefaults.standard.string(forKey: "telegramPinnedChatIds")
			)
			let hasTelegram = secrets.telegramApiId != nil || secrets.telegramApiHash != nil
			if secrets.githubToken != nil || hasTelegram {
				let accountsDir = staging.appendingPathComponent("accounts")
				try _fm.createDirectory(at: accountsDir, withIntermediateDirectories: true)
				try JSONEncoder().encode(secrets)
					.write(to: accountsDir.appendingPathComponent("secrets.json"))

				if hasTelegram, _fm.fileExists(atPath: Self._telegramDirectory.path) {
					// Session database only: the files/ subfolder holds
					// downloaded documents, which Telegram can fetch again.
					try _copyDirectory(
						Self._telegramDirectory,
						to: accountsDir.appendingPathComponent("telegram"),
						skippingTopLevel: ["files"]
					)
				}
				if hasTelegram, let data = try? Data(contentsOf: Self._telegramChatsCache),
				   var chats = try? JSONDecoder().decode([TelegramChatSummary].self, from: data) {
					// Cached avatar paths point at this install's container.
					for index in chats.indices { chats[index].photoPath = nil }
					try? JSONEncoder().encode(chats)
						.write(to: accountsDir.appendingPathComponent("TelegramChatsCache.json"))
				}

				counts[String(BackupComponents.accounts.rawValue)] =
					(secrets.githubToken != nil ? 1 : 0) + (hasTelegram ? 1 : 0)
				written.insert(.accounts)
			}
		}

		guard !written.isEmpty else { throw Failure.empty }

		let manifest = BackupManifest(
			version: 2,
			createdAt: Date(),
			appVersion: Bundle.main.version,
			contents: written,
			includesTweaks: written.contains(.tweaks),
			includesAccounts: written.contains(.accounts),
			counts: counts,
			selectedCertUUID: selectedUUID,
			certificates: certEntries,
			sources: sources
		)
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.prettyPrinted]
		try encoder.encode(manifest).write(to: staging.appendingPathComponent("manifest.json"))

		let packDir = _fm.uniqueTemporaryDirectory("RyukBackupPack")
		try _fm.createDirectory(at: packDir, withIntermediateDirectories: true)
		defer { try? _fm.removeItem(at: packDir) }
		let packURL = packDir.appendingPathComponent("pack.zip")

		let packed = try await Task.detached(priority: .userInitiated) {
			try Zip.zipFiles(paths: [staging], zipFilePath: packURL, password: nil, progress: nil)
			return try BackupCrypto.seal(try Data(contentsOf: packURL), password: password)
		}.value

		let outDir = _fm.uniqueTemporaryDirectory("RyukBackupOut")
		try _fm.createDirectory(at: outDir, withIntermediateDirectories: true)
		let file = outDir.appendingPathComponent("WasmSign-Backup-\(Self._stamp()).ryukbackup")
		try packed.write(to: file)
		return file
	}

	func open(_ url: URL, password: String) async throws -> BackupArchive {
		let data = try Data(contentsOf: url)
		let work = _fm.uniqueTemporaryDirectory("RyukRestore")
		try _fm.createDirectory(at: work, withIntermediateDirectories: true)

		do {
			let extractDir = work.appendingPathComponent("extract")
			try await Task.detached(priority: .userInitiated) {
				let plaintext = try BackupCrypto.unseal(data, password: password)
				let packURL = work.appendingPathComponent("pack.zip")
				try plaintext.write(to: packURL)
				try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
				try ZipListing.requireSafe(packURL)
				try Zip.unzipFile(packURL, destination: extractDir, overwrite: true, password: nil)
			}.value

			guard let root = _findRoot(in: extractDir) else { throw BackupCrypto.Failure.badFormat }
			let manifestData = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
			let manifest = try JSONDecoder().decode(BackupManifest.self, from: manifestData)
			return BackupArchive(manifest: manifest, root: root, work: work)
		} catch {
			try? _fm.removeItem(at: work)
			throw error
		}
	}

	func restore(_ archive: BackupArchive, components: BackupComponents) -> BackupRestoreSummary {
		let manifest = archive.manifest
		let root = archive.root
		let wanted = components.intersection(archive.contents)
		var summary = BackupRestoreSummary()

		if wanted.contains(.certificates) {
			var added = 0
			var skipped = 0
			let existing = Set(Storage.shared.getAllCertificates().compactMap { $0.uuid })
			for cert in manifest.certificates {
				if existing.contains(cert.uuid) { skipped += 1; continue }
				let srcDir = root.appendingPathComponent("certs").appendingPathComponent(cert.uuid)
				guard _fm.fileExists(atPath: srcDir.path) else { continue }
				let dstDir = _fm.certificates(cert.uuid)
				do {
					try _fm.removeFileIfNeeded(at: dstDir)
					try _fm.copyItem(at: srcDir, to: dstDir)
				} catch {
					continue
				}
				Storage.shared.addCertificate(
					uuid: cert.uuid,
					password: cert.password,
					nickname: cert.nickname,
					ppq: cert.ppq,
					expiration: cert.expiration
				) { _ in }
				added += 1
			}
			summary.record(.certificates, added: added, skipped: skipped)

			if let cert = Storage.shared.certificate(for: manifest.selectedCertUUID) {
				UserDefaults.standard.set(cert.uuid, forKey: Storage.selectedCertificateKey)
			}
		}

		if wanted.contains(.sources) {
			var added = 0
			var skipped = 0
			for source in manifest.sources {
				if Storage.shared.sourceExists(source.identifier) { skipped += 1; continue }
				Storage.shared.addSource(source.url, name: source.name, identifier: source.identifier, iconURL: source.iconURL) { _ in }
				added += 1
			}
			summary.record(.sources, added: added, skipped: skipped)
		}

		if
			wanted.contains(.settings),
			let data = try? Data(contentsOf: root.appendingPathComponent("settings.plist")),
			let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
		{
			var added = 0
			for (key, value) in dict where Self.isBackupableSettingKey(key) {
				UserDefaults.standard.set(value, forKey: key)
				added += 1
			}
			Storage.shared.migrateCertificateSelection()
			summary.record(.settings, added: added, skipped: 0)
		}

		if wanted.contains(.settings) {
			for extra in Self._settingsExtras {
				let src = root.appendingPathComponent(extra.archiveName)
				guard _fm.fileExists(atPath: src.path) else { continue }
				_mergeCopy(from: src, to: extra.source)
			}
		}

		if wanted.contains(.accounts) {
			let accountsDir = root.appendingPathComponent("accounts")
			var added = 0
			if let data = try? Data(contentsOf: accountsDir.appendingPathComponent("secrets.json")),
			   let secrets = try? JSONDecoder().decode(AccountSecrets.self, from: data) {
				if let token = secrets.githubToken {
					GitHubTokenStore.token = token
					added += 1
				}
				if secrets.telegramApiId != nil || secrets.telegramApiHash != nil {
					TelegramKeychain.set(secrets.telegramApiId, for: "apiId")
					TelegramKeychain.set(secrets.telegramApiHash, for: "apiHash")
					TelegramKeychain.set(secrets.telegramPhone, for: "phone")
					TelegramKeychain.set(secrets.telegramDbKey, for: "dbKey")
					if let pinned = secrets.telegramPinnedChatIds {
						UserDefaults.standard.set(pinned, forKey: "telegramPinnedChatIds")
					}

					let sessionSrc = accountsDir.appendingPathComponent("telegram")
					if _fm.fileExists(atPath: sessionSrc.path) {
						// Replace wholesale: a half-merged TDLib database
						// would not open. Restart (prompted after restore)
						// lets Telegram pick the session up cleanly.
						try? _fm.removeItem(at: Self._telegramDirectory)
						try? _fm.copyItem(at: sessionSrc, to: Self._telegramDirectory)
						TelegramKeychain.set("1", for: "sessionReady")
					} else {
						// Credentials without a session: sign in fresh
						// instead of claiming a saved session exists.
						TelegramKeychain.set(nil, for: "sessionReady")
					}

					let cacheSrc = accountsDir.appendingPathComponent("TelegramChatsCache.json")
					if _fm.fileExists(atPath: cacheSrc.path) {
						try? _fm.removeItem(at: Self._telegramChatsCache)
						try? _fm.copyItem(at: cacheSrc, to: Self._telegramChatsCache)
					}
					added += 1
				}
			}
			summary.record(.accounts, added: added, skipped: 0)
		}

		let tweaksDir = root.appendingPathComponent("tweaks")
		if wanted.contains(.tweaks), _fm.fileExists(atPath: tweaksDir.path) {
			let added = TweakManager.shared.mergeFromBackup(tweaksDir: tweaksDir)
			summary.record(.tweaks, added: added, skipped: (manifest.count(of: .tweaks) ?? added) - added)
		}

		return summary
	}

	/// Recursive copy that can leave top-level subfolders behind.
	private func _copyDirectory(_ src: URL, to dst: URL, skippingTopLevel: Set<String>) throws {
		try _fm.createDirectory(at: dst, withIntermediateDirectories: true)
		for item in try _fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) {
			if skippingTopLevel.contains(item.lastPathComponent) { continue }
			let target = dst.appendingPathComponent(item.lastPathComponent)
			var isDirectory: ObjCBool = false
			if _fm.fileExists(atPath: item.path, isDirectory: &isDirectory), isDirectory.boolValue {
				try _copyDirectory(item, to: target, skippingTopLevel: [])
			} else {
				try _fm.copyItem(at: item, to: target)
			}
		}
	}

	/// Copies a file or merges a directory over whatever is already here.
	private func _mergeCopy(from src: URL, to dst: URL) {
		var isDirectory: ObjCBool = false
		guard _fm.fileExists(atPath: src.path, isDirectory: &isDirectory) else { return }
		if isDirectory.boolValue {
			try? _fm.createDirectory(at: dst, withIntermediateDirectories: true)
			for item in (try? _fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)) ?? [] {
				_mergeCopy(from: item, to: dst.appendingPathComponent(item.lastPathComponent))
			}
		} else {
			try? _fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
			try? _fm.removeItem(at: dst)
			try? _fm.copyItem(at: src, to: dst)
		}
	}

	private func _findRoot(in dir: URL) -> URL? {
		if _fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) { return dir }
		guard let items = try? _fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
		return items.first { _fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
	}

	private static func _stamp() -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyyMMdd-HHmm"
		return formatter.string(from: Date())
	}
}
