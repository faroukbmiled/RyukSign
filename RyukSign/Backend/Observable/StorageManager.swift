//
//  StorageManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Nuke

// MARK: - Category
enum StorageCategory: String, CaseIterable, Identifiable {
	case signed
	case imported
	case archives
	case tweaks
	case certificates
	case caches
	case logs
	case temporary
	case leftovers
	case other

	var id: String { rawValue }

	static let safeToClear: [StorageCategory] = [.caches, .logs, .temporary, .leftovers]

	var isBrowsable: Bool {
		switch self {
		case .tweaks, .certificates: false
		default: true
		}
	}

	var allowsExploring: Bool {
		switch self {
		case .signed, .imported, .archives: false
		default: true
		}
	}
}

// MARK: - Report
struct StorageUsage: Identifiable {
	let category: StorageCategory
	let size: Int64
	let count: Int

	var id: String { category.id }
}

struct StorageReport {
	let usages: [StorageUsage]
	let total: Int64
	let deviceFree: Int64

	var reclaimable: Int64 {
		usages
			.filter { StorageCategory.safeToClear.contains($0.category) }
			.reduce(0) { $0 + $1.size }
	}
}

enum StorageLocation: Hashable {
	case category(StorageCategory)
	case directory(URL)

	var title: String {
		switch self {
		case .category(let category): category.title
		case .directory(let url): url.lastPathComponent
		}
	}
}

struct StorageEntry: Identifiable, SortableItem {
	let id: String
	let name: String
	let version: String?
	let size: Int64
	let date: Date
	let url: URL
	let isDirectory: Bool
	let childCount: Int
	let isProtected: Bool
	let appUuid: String?

	var isMeasured: Bool { size >= 0 }

	func withSize(_ size: Int64) -> StorageEntry {
		StorageEntry(id: id, name: name, version: version, size: size, date: date, url: url, isDirectory: isDirectory, childCount: childCount, isProtected: isProtected, appUuid: appUuid)
	}

	var sortName: String { name }
	var sortDate: Date { date }
	var sortSize: Int64 { size }
}

// MARK: - Manager
@MainActor
final class StorageManager: ObservableObject {
	static let shared = StorageManager()

	@Published private(set) var report: StorageReport?
	@Published private(set) var entries: [StorageLocation: [StorageEntry]] = [:]

	private var _scan: Task<Void, Never>?
	private var _listings: [StorageLocation: Int] = [:]

	private init() {}

	func refresh() {
		_scan?.cancel()
		_scan = Task {
			let library = _librarySnapshot()
			let scanned = await Task.detached(priority: .utility) { StorageScanner.scan(library) }.value
			guard !Task.isCancelled else { return }
			report = scanned
		}
	}

	// Folder sizes are the slow part, so list first and fill sizes in after
	func refreshEntries(at location: StorageLocation) async {
		let library = _librarySnapshot()
		// Measuring is slow, an older pass must not bring back what changed since
		let pass = _listings[location, default: 0] + 1
		_listings[location] = pass
		if case .directory = location {
			let known = Dictionary((entries[location] ?? []).map { ($0.id, $0.size) }) { $1 }
			let listed = await Task.detached(priority: .userInitiated) {
				StorageScanner.entries(at: location, library, measuring: false)
			}.value
			guard _listings[location] == pass else { return }
			entries[location] = listed.map { $0.size < 0 ? $0.withSize(known[$0.id] ?? -1) : $0 }
		}
		let measured = await Task.detached(priority: .utility) {
			StorageScanner.entries(at: location, library)
		}.value
		if _listings[location] == pass { entries[location] = measured }
	}

	func listing(of directory: URL) async -> [StorageEntry] {
		let library = _librarySnapshot()
		return await Task.detached(priority: .userInitiated) {
			StorageScanner.entries(at: .directory(directory), library, measuring: false)
		}.value
	}

	func isProtected(_ url: URL) -> Bool {
		_librarySnapshot().protects(url)
	}

	/// Loose files in the library's folders count as leftovers and get cleaned up
	nonisolated static func canHoldFiles(_ folder: URL) -> Bool {
		let fm = FileManager.default
		let path = folder.standardizedFileURL.path
		let parent = folder.standardizedFileURL.deletingLastPathComponent().path
		let isManaged = [fm.tweaksLibrary, fm.entitlementsLibrary, fm.certificates].contains { (path + "/").hasPrefix($0.standardizedFileURL.path + "/") }
		let isAppFolder = [fm.signed, fm.unsigned].contains { [path, parent].contains($0.standardizedFileURL.path) }
		return !isManaged && !isAppFolder
	}

	func delete(_ items: [StorageEntry]) {
		let deletable = items.filter { !$0.isProtected }
		guard !deletable.isEmpty else { return }

		let uuids = Set(deletable.compactMap(\.appUuid))
		if !uuids.isEmpty {
			Storage.shared.deleteApps(Storage.shared.getAllApps().filter { uuids.contains($0.uuid ?? "") })
		}

		for item in deletable where item.appUuid == nil {
			try? FileManager.default.removeItem(at: item.url)
		}

		// TDLib only creates its files directory at login, so deleting the
		// Telegram download cache from Storage must leave an empty one
		// behind or a download later in this session has nowhere to land.
		// Empty caches are filtered out of the listing, so it won't
		// reappear as a phantom entry.
		for item in deletable where item.isDirectory
			&& StorageScanner.telegramCaches.contains(where: { $0.url.standardizedFileURL == item.url.standardizedFileURL }) {
			try? FileManager.default.createDirectory(at: item.url, withIntermediateDirectories: true)
		}

		let removed = Set(deletable.map(\.id))
		entries = entries.mapValues { $0.filter { !removed.contains($0.id) } }
		refresh()
	}

	func clear(_ categories: [StorageCategory]) async {
		let library = _librarySnapshot()
		await Task.detached(priority: .utility) {
			for category in categories { StorageScanner.clear(category, library) }
		}.value

		entries.removeAll()
		refresh()
	}

	private func _librarySnapshot() -> LibrarySnapshot {
		let storage = Storage.shared

		let apps = storage.getAllApps().reduce(into: [String: AppDescriptor]()) { result, app in
			guard let uuid = app.uuid else { return }
			result[uuid] = AppDescriptor(
				name: app.name ?? String.localized("Unknown"),
				version: app.version,
				date: app.date ?? .distantPast,
				isSigned: app.isSigned
			)
		}

		let certificates = ((try? storage.context.fetch(CertificatePair.fetchRequest())) ?? [])
			.reduce(into: [String: String]()) { names, cert in
				guard let uuid = cert.uuid else { return }
				names[uuid] = cert.nickname ?? storage.getProvisionFileDecoded(for: cert)?.Name ?? uuid
			}

		let fm = FileManager.default
		var protected = Set([fm.signed, fm.unsigned, fm.certificates, fm.tweaksLibrary, fm.entitlementsLibrary].map(\.standardizedFileURL.path))
		if let store = storage.container.persistentStoreDescriptions.first?.url?.standardizedFileURL {
			let base = store.deletingPathExtension()
			for suffix in ["sqlite", "sqlite-wal", "sqlite-shm"] {
				protected.insert(base.appendingPathExtension(suffix).path)
			}
		}

		return LibrarySnapshot(apps: apps, certificateNames: certificates, protected: protected)
	}
}

// MARK: - Manager extension: purging
extension StorageManager {
	nonisolated static func purgeCaches() {
		URLCache.shared.removeAllCachedResponses()
		DataLoader.sharedUrlCache.removeAllCachedResponses()
		HTTPCookieStorage.shared.removeCookies(since: .distantPast)
		(ImagePipeline.shared.configuration.dataCache as? DataCache)?.removeAll()
		ImagePipeline.shared.configuration.imageCache?.removeAll()
		// Live caches first, then the files they left behind, which is what Storage measures.
		StorageScanner.purge(contentsOf: StorageScanner.cachesDirectory)
		// Telegram downloads live in Application Support, not Library/Caches.
		StorageScanner.purgeTelegramCaches()
	}

	nonisolated static func purgeTemporary() {
		StorageScanner.purge(contentsOf: FileManager.default.temporaryDirectory)
	}

	nonisolated static func purgeStaleTemporary() {
		let fm = FileManager.default
		guard let items = try? fm.contentsOfDirectory(
			at: fm.temporaryDirectory,
			includingPropertiesForKeys: [.contentModificationDateKey]
		) else {
			return
		}

		let day: TimeInterval = 24 * 60 * 60
		let staging = fm.downloadStaging.lastPathComponent
		for item in items {
			// A background download can finish while the app is dead, so staged IPAs get a day to be imported.
			if item.lastPathComponent == staging {
				StorageScanner.purge(contentsOf: item, olderThan: day)
			} else if item.lastPathComponent.hasPrefix("CFNetworkDownload_"), StorageScanner.isNewer(item, than: day) {
				// Interrupted downloads continue from their partial file
				continue
			} else {
				try? fm.removeItem(at: item)
			}
		}
	}
}

// MARK: - Library snapshot
struct AppDescriptor {
	let name: String
	let version: String?
	let date: Date
	let isSigned: Bool
}

struct LibrarySnapshot {
	let apps: [String: AppDescriptor]
	let certificateNames: [String: String]
	let protected: Set<String>

	var certificates: Set<String> { Set(certificateNames.keys) }

	func descriptor(for url: URL) -> (name: String, version: String?)? {
		let uuid = url.lastPathComponent
		switch url.deletingLastPathComponent().standardizedFileURL {
		case FileManager.default.signed.standardizedFileURL, FileManager.default.unsigned.standardizedFileURL:
			return apps[uuid].map { ($0.name, $0.version) }
		case FileManager.default.certificates.standardizedFileURL:
			return certificateNames[uuid].map { ($0, nil) }
		default:
			return nil
		}
	}

	func owns(_ uuid: String, signed: Bool) -> Bool {
		apps[uuid]?.isSigned == signed
	}

	func protects(_ url: URL) -> Bool {
		let path = url.standardizedFileURL.path
		return protected.contains { $0 == path || $0.hasPrefix(path + "/") }
			|| path.hasPrefix(FileManager.default.tweaksLibrary.standardizedFileURL.path + "/")
			|| _isOwned(url)
			|| _isOwned(url.deletingLastPathComponent())
	}

	private func _isOwned(_ url: URL) -> Bool {
		let parent = url.deletingLastPathComponent().standardizedFileURL
		return descriptor(for: url) != nil
			|| parent == FileManager.default.entitlementsLibrary.standardizedFileURL
	}
}

// MARK: - Scanner
private enum StorageScanner {
	static let fm = FileManager.default

	struct Partition {
		var size: Int64 = 0
		var count = 0
		var orphans: [URL] = []
		var orphanSize: Int64 = 0
	}

	static func scan(_ library: LibrarySnapshot) -> StorageReport {
		let signed = partition(fm.signed) { library.owns($0, signed: true) }
		let imported = partition(fm.unsigned) { library.owns($0, signed: false) }
		let certificates = partition(fm.certificates) { library.certificates.contains($0) }

		let inbox = contents(of: fm.webManagerInbox)
		let leftoverSize = signed.orphanSize + imported.orphanSize + certificates.orphanSize
			+ inbox.reduce(0) { $0 + fm.allocatedSize(at: $1) }
		let leftoverCount = signed.orphans.count + imported.orphans.count + certificates.orphans.count + inbox.count

		let other = otherPaths()

		// Telegram's download caches sit inside Application Support, which
		// Other claims wholesale, so Caches claiming them too would count
		// them twice in the usage bar. Other gives those bytes up.
		let telegram = presentTelegramCaches()
		let telegramSize = telegram.reduce(Int64(0)) { $0 + $1.size }

		let usages: [StorageUsage] = [
			StorageUsage(category: .signed, size: signed.size, count: signed.count),
			StorageUsage(category: .imported, size: imported.size, count: imported.count),
			StorageUsage(category: .leftovers, size: leftoverSize, count: leftoverCount),
			StorageUsage(category: .certificates, size: certificates.size, count: certificates.count),
			StorageUsage(category: .other, size: max(other.reduce(0) { $0 + fm.allocatedSize(at: $1) } - telegramSize, 0), count: other.count),
			measure(.archives, fm.archives),
			measure(.tweaks, fm.tweaksLibrary),
			measure(.logs, fm.logs),
			measure(.temporary, fm.temporaryDirectory),
			StorageUsage(
				category: .caches,
				size: fm.allocatedSize(at: cachesDirectory) + telegramSize,
				count: contents(of: cachesDirectory).count + telegram.count
			)
		]

		return StorageReport(
			usages: usages.filter { $0.size > 0 },
			total: fm.allocatedSize(at: URL.documentsDirectory)
				+ fm.allocatedSize(at: libraryDirectory)
				+ fm.allocatedSize(at: fm.temporaryDirectory),
			deviceFree: fm.availableImportantCapacity(at: URL.documentsDirectory) ?? 0
		)
	}

	static func entries(at location: StorageLocation, _ library: LibrarySnapshot, measuring: Bool = true) -> [StorageEntry] {
		switch location {
		case .directory(let url):
			return contents(of: url).map { entry($0, library, measuring: measuring) }
		case .category(let category):
			return categoryEntries(category, library)
		}
	}

	static func clear(_ category: StorageCategory, _ library: LibrarySnapshot) {
		switch category {
		case .caches:
			StorageManager.purgeCaches()
		case .logs:
			FileLogger.clear()
		case .temporary:
			purge(contentsOf: fm.temporaryDirectory)
		case .leftovers:
			for url in leftovers(library) { try? fm.removeItem(at: url) }
		case .archives:
			purge(contentsOf: fm.archives)
		default:
			break
		}
	}

	static func purge(contentsOf directory: URL, olderThan age: TimeInterval? = nil) {
		for url in contents(of: directory) {
			if let age, isNewer(url, than: age) { continue }
			try? fm.removeItem(at: url)
		}
	}

	static func isNewer(_ url: URL, than age: TimeInterval) -> Bool {
		guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return false }
		return Date().timeIntervalSince(modified) < age
	}

	// MARK: Entries

	private static func categoryEntries(_ category: StorageCategory, _ library: LibrarySnapshot) -> [StorageEntry] {
		switch category {
		case .signed, .imported:
			let signed = category == .signed
			return contents(of: signed ? fm.signed : fm.unsigned).compactMap { url in
				let uuid = url.lastPathComponent
				guard let app = library.apps[uuid], app.isSigned == signed else { return nil }
				return StorageEntry(
					id: uuid,
					name: app.name,
					version: app.version,
					size: fm.allocatedSize(at: url),
					date: app.date,
					url: url,
					isDirectory: true,
					childCount: 0,
					isProtected: false,
					appUuid: uuid
				)
			}
		case .archives:
			return contents(of: fm.archives).map { entry($0, library) }
		case .leftovers:
			return leftovers(library).map { entry($0, library) }
		case .caches:
			return contents(of: cachesDirectory).map { entry($0, library) }
				+ presentTelegramCaches().map { entry($0.url, library, name: $0.name) }
		case .temporary:
			return contents(of: fm.temporaryDirectory).map { entry($0, library) }
		case .logs:
			return contents(of: fm.logs).map { entry($0, library) }
		case .other:
			// Match scan(): Application Support's size here excludes the
			// Telegram caches that the Caches category now claims.
			let telegramSize = presentTelegramCaches().reduce(Int64(0)) { $0 + $1.size }
			return otherPaths().map { url in
				let listed = entry(url, library)
				guard url.standardizedFileURL == URL.applicationSupportDirectory.standardizedFileURL else { return listed }
				return listed.withSize(max(listed.size - telegramSize, 0))
			}
		case .tweaks, .certificates:
			return []
		}
	}

	private static func otherPaths() -> [URL] {
		let claimed = Set(
			[fm.signed, fm.unsigned, fm.certificates, fm.archives, fm.tweaksLibrary, fm.logs, fm.webManagerInbox]
				.map(\.lastPathComponent)
		)

		return contents(of: URL.documentsDirectory).filter { !claimed.contains($0.lastPathComponent) }
			+ contents(of: libraryDirectory).filter { $0.lastPathComponent != cachesDirectory.lastPathComponent }
	}

	private static func entry(_ url: URL, _ library: LibrarySnapshot, measuring: Bool = true, name: String? = nil) -> StorageEntry {
		let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
		let isDirectory = values?.isDirectory == true
		let descriptor = library.descriptor(for: url)

		return StorageEntry(
			id: url.path,
			name: name ?? descriptor?.name ?? url.lastPathComponent,
			version: descriptor?.version,
			size: isDirectory && !measuring ? -1 : fm.allocatedSize(at: url),
			date: values?.contentModificationDate ?? .distantPast,
			url: url,
			isDirectory: isDirectory,
			childCount: isDirectory ? contents(of: url).count : 0,
			isProtected: library.protects(url),
			appUuid: descriptor != nil && library.apps[url.lastPathComponent] != nil ? url.lastPathComponent : nil
		)
	}

	private static func leftovers(_ library: LibrarySnapshot) -> [URL] {
		partition(fm.signed) { library.owns($0, signed: true) }.orphans
		+ partition(fm.unsigned) { library.owns($0, signed: false) }.orphans
		+ partition(fm.certificates) { library.certificates.contains($0) }.orphans
		+ contents(of: fm.webManagerInbox)
	}

	// MARK: Measuring

	private static func partition(_ directory: URL, isKnown: (String) -> Bool) -> Partition {
		var partition = Partition()

		for url in contents(of: directory) {
			let size = fm.allocatedSize(at: url)
			if isKnown(url.lastPathComponent) {
				partition.size += size
				partition.count += 1
			} else {
				partition.orphans.append(url)
				partition.orphanSize += size
			}
		}

		return partition
	}

	private static func contents(of directory: URL) -> [URL] {
		(try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
	}

	private static func measure(_ category: StorageCategory, _ directory: URL) -> StorageUsage {
		StorageUsage(
			category: category,
			size: fm.allocatedSize(at: directory),
			count: contents(of: directory).count
		)
	}

	static var cachesDirectory: URL {
		fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
	}

	// MARK: Telegram caches

	/// TDLib keeps downloaded documents in Application Support
	/// (Telegram/files, its filesDirectory), not Library/Caches, so the
	/// Caches category has to claim them explicitly or they only surface
	/// buried inside Other > Application Support and Free Up Space never
	/// reclaims them. Only the re-downloadable caches are claimed: the
	/// Telegram folder itself holds the session database and
	/// .session-mirror.json, which must never be offered for deletion
	/// here or the user is logged out.
	static var telegramCaches: [(name: String, url: URL)] {
		let support = URL.applicationSupportDirectory
		return [
			(String.localized("Telegram Downloads"),
			 support.appendingPathComponent("Telegram", isDirectory: true)
				.appendingPathComponent("files", isDirectory: true)),
			(String.localized("Telegram Avatars"),
			 support.appendingPathComponent("TelegramAvatars", isDirectory: true)),
			(String.localized("Telegram Chats Cache"),
			 support.appendingPathComponent("TelegramChatsCache.json"))
		]
	}

	/// The Telegram caches that actually hold bytes. Empty directories
	/// (fresh login, or just deleted above) stay out of the listing and
	/// the item count instead of showing as phantom 0 KB entries.
	private static func presentTelegramCaches() -> [(name: String, url: URL, size: Int64)] {
		telegramCaches.compactMap { cache in
			let size = fm.allocatedSize(at: cache.url)
			return size > 0 ? (cache.name, cache.url, size) : nil
		}
	}

	/// Empty the Telegram caches without touching the session: directory
	/// contents go, the directories themselves stay for TDLib.
	static func purgeTelegramCaches() {
		for cache in telegramCaches {
			if cache.url.hasDirectoryPath {
				purge(contentsOf: cache.url)
			} else {
				try? fm.removeItem(at: cache.url)
			}
		}
	}

	private static var libraryDirectory: URL {
		fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
	}
}
