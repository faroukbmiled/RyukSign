//
//  AppUpdateChecker.swift
//  RyukSign
//

import Foundation
import Combine
import CoreData
import AltSourceKit

struct AppUpdate: Identifiable, Sendable {
	struct Candidate: Identifiable, Hashable, Sendable {
		let sourceID: String
		let sourceName: String
		let repository: ASRepository
		let app: ASRepository.App

		var id: String { sourceID + "/" + app.currentUniqueId }
		var version: String { app.currentVersion ?? "" }

		static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
		func hash(into hasher: inout Hasher) { hasher.combine(id) }

		func matches(_ pin: AppOrigin) -> Bool {
			sourceID == pin.source && app.name == pin.name
		}
	}

	let id: String
	let name: String
	let installedVersion: String
	let libraryUUID: String
	let libraryUUIDs: [String]
	let candidates: [Candidate]
	let isPinned: Bool

	var best: Candidate { candidates[0] }

	func scoped(to sourceIDs: Set<String>) -> AppUpdate? {
		let scoped = candidates.filter { sourceIDs.contains($0.sourceID) }
		guard !scoped.isEmpty else { return nil }
		return AppUpdate(
			id: id,
			name: name,
			installedVersion: installedVersion,
			libraryUUID: libraryUUID,
			libraryUUIDs: libraryUUIDs,
			candidates: scoped,
			isPinned: isPinned && scoped[0].id == best.id
		)
	}
}

@MainActor
final class AppUpdateChecker: ObservableObject {
	static let shared = AppUpdateChecker()
	static let newestKey = "RyukSign.updateToNewest"
	static let singleSourceKey = "RyukSign.updateSingleSourceDirectly"
	static let launchCheckKey = "RyukSign.checkUpdatesOnLaunch"
	static let groupKey = "RyukSign.groupUpdatesByApp"
	static let updateAllKey = "RyukSign.showsUpdateAll"

	@Published private(set) var updates: [AppUpdate] = []
	/// True once a recompute ran with sources actually loaded. Until
	/// then the badge shows the persisted count, never 0.
	@Published private(set) var hasComputed = false
	@Published private(set) var cachedUpdateCount: Int =
		UserDefaults.standard.integer(forKey: "RyukSign.appUpdates.cachedCount")
	@Published private(set) var pins: [String: AppOrigin]

	/// Published so GET flips to OPEN the moment the library is known.
	@Published private(set) var libraryKeys: Set<String> = []
	/// One shared Library index (exact identifier / original
	/// identifier / lowercased name -> entries) so every source
	/// row stops carrying two unpredicated FetchRequests and
	/// scanning the whole Library on appear.
	struct LibraryMatch {
		let uuid: String
		let name: String
		let version: String?
		let isSigned: Bool
		let entry: AppInfoPresentable
	}
	@Published private(set) var libraryMatchesByKey: [String: [LibraryMatch]] = [:]
	@Published private(set) var libraryRevision = 0
	private var _updateCandidateIDs: Set<String> = []
	private var _byLibraryUUID: [String: AppUpdate] = [:]
	private var _byBundleID: [String: AppUpdate] = [:]
	private var _sourceIDs: [String: String] = [:]
	private var _didPrune = false
	private var _task: Task<Void, Never>?
	private var _cancellables = Set<AnyCancellable>()
	private let _trigger = PassthroughSubject<Void, Never>()

	private static let _pinsKey = "RyukSign.updatePins"

	var updateCount: Int { hasComputed ? updates.count : cachedUpdateCount }

	private init() {
		pins = UserDefaults.standard.data(forKey: Self._pinsKey)
			.flatMap { try? JSONDecoder().decode([String: AppOrigin].self, from: $0) } ?? [:]

		let library = NotificationCenter.default
			.publisher(for: .NSManagedObjectContextObjectsDidChange, object: Storage.shared.context)
			.filter(Self._touchesLibrary)
			.map { _ in }

		Publishers.MergeMany(
			SourcesViewModel.shared.$sources.map { _ in }.eraseToAnyPublisher(),
			library.eraseToAnyPublisher(),
			NotificationCenter.default.publisher(for: .skippedUpdatesChanged).map { _ in }.eraseToAnyPublisher(),
			NotificationCenter.default.publisher(for: AppOrigins.didChange).map { _ in }.eraseToAnyPublisher(),
			SourceCollections.shared.$hiddenApps.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
			_trigger.eraseToAnyPublisher()
		)
		.debounce(for: .milliseconds(300), scheduler: RunLoop.main)
		.sink { [weak self] in self?._recompute() }
		.store(in: &_cancellables)
	}

	// MARK: Queries

	func update(for app: AppInfoPresentable) -> AppUpdate? {
		app.uuid.flatMap { _byLibraryUUID[$0] }
	}

	/// O(1) lookup for Home pills: every pill used to linear-scan
	/// `updates` (and every candidate) on every render.
	func update(forBundleID bundleID: String) -> AppUpdate? {
		_byBundleID[bundleID]
	}

	func hasUpdateCandidate(uniqueID: String) -> Bool {
		_updateCandidateIDs.contains(uniqueID)
	}

	/// Library entries matching a source app by name, exact ID,
	/// or a dotted prefix of its ID (signed variant IDs).
	func libraryMatches(bundleID: String, name: String) -> [LibraryMatch] {
		var keys = ["name:" + name.lowercased()]
		if !bundleID.isEmpty {
			var prefix = ""
			for part in bundleID.split(separator: ".") {
				prefix = prefix.isEmpty ? String(part) : prefix + "." + part
				keys.append("id:" + prefix)
			}
		}
		var seen = Set<String>()
		return keys.flatMap { libraryMatchesByKey[$0] ?? [] }
			.filter { seen.insert($0.uuid).inserted }
	}

	func updates(in sourceIDs: Set<String>) -> [AppUpdate] {
		updates.compactMap { $0.scoped(to: sourceIDs) }
	}

	func libraryApp(for update: AppUpdate) -> AppInfoPresentable? {
		Storage.shared.app(withUuid: update.libraryUUID)
	}

	func origin(for app: ASRepository.App, source: String? = nil, version: String? = nil) -> AppOrigin? {
		(source ?? _sourceIDs[app.currentUniqueId]).map {
			AppOrigin(source: $0, appID: app.id, name: app.name, version: version ?? app.currentVersion)
		}
	}

	// MARK: Actions

	func isAutomatic(_ update: AppUpdate) -> Bool {
		let defaults = UserDefaults.standard
		return update.isPinned
			|| defaults.bool(forKey: Self.newestKey)
			|| (update.candidates.count == 1 && defaults.object(forKey: Self.singleSourceKey) as? Bool ?? true)
	}

	/// False when the caller should show the picker
	@discardableResult
	func autoUpdate(_ update: AppUpdate) -> Bool {
		guard isAutomatic(update) else { return false }
		DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
		return true
	}

	func pin(_ candidate: AppUpdate.Candidate?, for key: String) {
		pins[key] = candidate.map {
			AppOrigin(source: $0.sourceID, appID: $0.app.id, name: $0.app.name, version: nil)
		}
		UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: Self._pinsKey)
		_trigger.send()
	}

	func isPinned(_ candidate: AppUpdate.Candidate, for key: String) -> Bool {
		pins[key].map(candidate.matches) ?? false
	}

	// MARK: Compute

	func recompute() async {
		_recompute()
		await _task?.value
	}

	private func _recompute() {
		let sources = SourcesViewModel.shared.sources.compactMap { source, repo -> SourceSnapshot? in
			// Arcade Games duplicates every game; scanning
			// it again doubled update work and overwrote
			// origin source ids with the aggregate's.
			guard source.identifier != BuiltInSources.gamesIdentifier else { return nil }
			return source.identifier.map { SourceSnapshot(id: $0, name: source.name ?? repo.name ?? "", repository: repo) }
		}
		let origins = AppOrigins.shared.all
		let allApps = Storage.shared.getAllApps()
		var matchesByKey: [String: [LibraryMatch]] = [:]
		for entry in allApps {
			let match = LibraryMatch(uuid: entry.uuid ?? "", name: entry.name ?? "",
				version: entry.version, isSigned: entry.isSigned, entry: entry)
			for id in [entry.identifier, entry.originalIdentifier].compactMap({ $0 }) where !id.isEmpty {
				// Every dotted prefix too, so a signed variant ID
				// (original + suffix) is found from the source ID.
				var prefix = ""
				for part in id.split(separator: ".") {
					prefix = prefix.isEmpty ? String(part) : prefix + "." + part
					matchesByKey["id:" + prefix, default: []].append(match)
				}
			}
			if let name = entry.name, !name.isEmpty {
				matchesByKey["name:" + name.lowercased(), default: []].append(match)
			}
		}
		let indexChanged = matchesByKey.count != libraryMatchesByKey.count
			|| matchesByKey.contains { key, value in
				libraryMatchesByKey[key]?.map(\.uuid) != value.map(\.uuid)
			}
		if indexChanged {
			libraryMatchesByKey = matchesByKey
			libraryRevision += 1
		}
		let library = allApps.compactMap { LibraryEntry($0, origins: origins) }

		if !_didPrune, !library.isEmpty {
			_didPrune = true
			let uuids = Set(library.map(\.uuid))
			AppOrigins.shared.prune(keeping: uuids)
			AppOffload.shared.prune(keeping: uuids)
		}

		let configuredSources = Storage.shared.getSources().count
		let sourcesReady = configuredSources == 0 || !sources.isEmpty
		let input = Input(
			sources: sources,
			library: library,
			ignored: SkippedUpdatesManager.shared.bundleIDs,
			hidden: SourceCollections.shared.hiddenApps,
			pins: pins
		)

		_task?.cancel()
		_task = Task {
			let result = await Task.detached(priority: .utility) { Self._compute(input) }.value
			guard !Task.isCancelled else { return }

			_sourceIDs = result.sourceIDs
			if libraryKeys != result.libraryKeys { libraryKeys = result.libraryKeys }
			_byLibraryUUID = result.updates.reduce(into: [:]) { map, update in
				for uuid in update.libraryUUIDs { map[uuid] = update }
			}
			_updateCandidateIDs = Set(result.updates.flatMap { $0.candidates.map(\.app.currentUniqueId) })
			_byBundleID = Dictionary(
				result.updates.map { ($0.id, $0) },
				uniquingKeysWith: { first, _ in first }
			)
			// Sources still loading: keep the persisted count on
			// screen instead of flashing 0 then counting up.
			guard sourcesReady else { return }
			if updates.map(\.id) != result.updates.map(\.id)
				|| updates.map({ $0.best.version }) != result.updates.map({ $0.best.version }) {
				updates = result.updates
			}
			if !hasComputed { hasComputed = true }
			if cachedUpdateCount != result.updates.count {
				cachedUpdateCount = result.updates.count
			}
			let defaults = UserDefaults.standard
			defaults.set(cachedUpdateCount, forKey: "RyukSign.appUpdates.cachedCount")
			let summary = result.updates.map { "\($0.id)|\($0.name)|\($0.installedVersion)|\($0.best.version)" }
			defaults.set(summary, forKey: "RyukSign.appUpdates.cachedSummary")
		}
	}

	private static func _touchesLibrary(_ note: Notification) -> Bool {
		[NSInsertedObjectsKey, NSDeletedObjectsKey, NSUpdatedObjectsKey].contains { key in
			(note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is Signed || $0 is Imported } == true
		}
	}

	private struct SourceSnapshot: Sendable {
		let id: String
		let name: String
		let repository: ASRepository
	}

	private struct LibraryEntry: Sendable {
		let uuid: String
		let key: String
		let signedIdentifier: String?
		let name: String
		let version: String
		let origin: AppOrigin?

		// Tweaked builds misreport their bundle version.
		var installedVersion: String {
			guard let originVersion = origin?.version else { return version }
			return AppUpdateChecker.isNewerVersion(version, than: originVersion) ? version : originVersion
		}

		init?(_ app: AppInfoPresentable, origins: [String: AppOrigin]) {
			guard
				let uuid = app.uuid,
				let key = app.originalIdentifier ?? app.identifier, !key.isEmpty,
				let version = app.version
			else {
				return nil
			}
			self.uuid = uuid
			self.key = key
			self.signedIdentifier = app.identifier
			self.name = app.name ?? key
			self.version = version
			self.origin = origins[uuid]
		}
	}

	private struct Input: Sendable {
		let sources: [SourceSnapshot]
		let library: [LibraryEntry]
		let ignored: Set<String>
		let hidden: Set<String>
		let pins: [String: AppOrigin]
	}

	private struct Output: Sendable {
		let updates: [AppUpdate]
		let sourceIDs: [String: String]
		let libraryKeys: Set<String>
	}

	private struct Group {
		let key: String
		let entries: [LibraryEntry]
		let top: LibraryEntry
		var candidates: [AppUpdate.Candidate] = []
	}

	nonisolated private static func _compute(_ input: Input) -> Output {
		var groups: [String: Group] = Dictionary(grouping: input.library, by: \.key).mapValues { entries in
			let top = entries.max { isNewerVersion($1.installedVersion, than: $0.installedVersion) }!
			return Group(key: top.key, entries: entries, top: top)
		}

		var keysByAppID: [String: [String]] = [:]
		for group in groups.values {
			for id in Set([group.key] + group.entries.compactMap(\.origin?.appID)) {
				keysByAppID[id, default: []].append(group.key)
			}
		}

		var sourceIDs: [String: String] = [:]
		for source in input.sources {
			for app in source.repository.apps {
				sourceIDs[app.currentUniqueId] = source.id

				guard
					let keys = app.id.flatMap({ keysByAppID[$0] }),
					!SourceCollections.isHidden(app, in: source.repository, hidden: input.hidden)
				else { continue }

				let candidate = AppUpdate.Candidate(sourceID: source.id, sourceName: source.name, repository: source.repository, app: app)
				for key in keys { groups[key]?.candidates.append(candidate) }
			}
		}

		let updates = groups.values.compactMap { group -> AppUpdate? in
			let ignored = input.ignored.contains(group.key) || group.entries.contains { $0.origin?.appID.map(input.ignored.contains) == true }
			guard !ignored else { return nil }

			var seen: Set<String> = []
			var candidates = group.candidates
				.filter { isNewerVersion($0.version, than: group.top.installedVersion) && seen.insert($0.id).inserted }
				.sorted(by: _isPreferred)

			let pin = input.pins[group.key]
			let pinnedExists = pin.map { pin in group.candidates.contains { $0.matches(pin) } } ?? false
			if let pin, pinnedExists {
				guard let index = candidates.firstIndex(where: { $0.matches(pin) }) else { return nil }
				candidates.insert(candidates.remove(at: index), at: 0)
			}

			guard !candidates.isEmpty else { return nil }

			return AppUpdate(
				id: group.key,
				name: group.top.name,
				installedVersion: group.top.installedVersion,
				libraryUUID: group.top.uuid,
				libraryUUIDs: group.entries.map(\.uuid),
				candidates: candidates,
				isPinned: pinnedExists
			)
		}
		.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		var allKeys = Set(groups.keys)
		for group in groups.values {
			for entry in group.entries {
				if let appID = entry.origin?.appID { allKeys.insert(appID) }
				if let signed = entry.signedIdentifier { allKeys.insert(signed) }
			}
		}
		return Output(updates: updates, sourceIDs: sourceIDs, libraryKeys: allKeys)
	}

	nonisolated private static func _isPreferred(_ lhs: AppUpdate.Candidate, _ rhs: AppUpdate.Candidate) -> Bool {
		if isNewerVersion(lhs.version, than: rhs.version) { return true }
		if isNewerVersion(rhs.version, than: lhs.version) { return false }
		return (lhs.app.currentDate?.date ?? .distantPast) > (rhs.app.currentDate?.date ?? .distantPast)
	}

	// MARK: Versions

	// "1.2 (tweak 3.0)" reads as 1.2.
	nonisolated static func isNewerVersion(_ new: String, than old: String) -> Bool {
		let lhs = _components(new)
		let rhs = _components(old)

		for i in 0..<max(lhs.count, rhs.count) {
			let a = i < lhs.count ? lhs[i] : 0
			let b = i < rhs.count ? rhs[i] : 0
			if a != b { return a > b }
		}
		return false
	}

	nonisolated private static func _components(_ version: String) -> [Int] {
		version
			.drop { !($0.isASCII && $0.isNumber) }
			.prefix { ($0.isASCII && $0.isNumber) || $0 == "." }
			.split(separator: ".")
			.compactMap { Int($0) }
	}
}
