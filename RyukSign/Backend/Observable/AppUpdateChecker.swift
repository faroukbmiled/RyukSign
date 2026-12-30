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
			sourceID == pin.source
				&& (pin.name == nil || app.name == pin.name || Self.unversioned(app.name) == Self.unversioned(pin.name))
		}

		func isSameMod(as origin: AppOrigin?) -> Bool {
			guard let origin, origin.name != nil else { return false }
			return matches(origin)
		}

		/// "RyukGram 2.1.0" has to follow "RyukGram 2.0.0"
		static func unversioned(_ name: String?) -> String {
			let version = #"(?i)[-_ ]*(?<![a-z0-9])v?[0-9]+([._][0-9]+)+([-_ ]?(alpha|beta|rc|b)[0-9]+)?(?![a-z0-9])"#
			let name = (name ?? "").lowercased()
			let rest = name.replacingOccurrences(of: version, with: "", options: .regularExpression)
				.trimmingCharacters(in: .whitespacesAndNewlines)
			return rest.isEmpty ? name : rest
		}
	}

	/// A source with the newest version of every name it lists the app under
	struct Source: Identifiable, Hashable, Sendable {
		let id: String
		let name: String
		let iconURL: URL?
		var apps: [Candidate] = []
	}

	let id: String
	let name: String
	let installedVersion: String
	let libraryUUID: String
	let libraryUUIDs: [String]
	let candidates: [Candidate]
	/// The chosen source leaves no doubt which file is next
	let isPinned: Bool
	/// Nothing else lists the app, or it's the same mod from the same source
	let isOnlyChoice: Bool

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
			isPinned: isPinned && scoped[0].id == best.id,
			isOnlyChoice: scoped.count == 1 && (isOnlyChoice || sourceIDs.count == 1)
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
	@Published private(set) var pins: [String: AppOrigin]

	/// Everything the sources list for a library app, older versions too
	private(set) var candidates: [String: [AppUpdate.Candidate]] = [:]
	private var _libraryKeys: Set<String> = []
	private var _unloaded: Set<String> = []
	private var _byLibraryUUID: [String: AppUpdate] = [:]
	private var _sourceIDs: [String: String] = [:]
	private var _didPrune = false
	private var _task: Task<Void, Never>?
	private var _cancellables = Set<AnyCancellable>()
	private let _trigger = PassthroughSubject<Void, Never>()

	private static let _pinsKey = "RyukSign.updatePins"

	var updateCount: Int { updates.count }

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

	func updates(in sourceIDs: Set<String>) -> [AppUpdate] {
		updates.compactMap { $0.scoped(to: sourceIDs) }
	}

	func key(for app: ASRepository.App) -> String? {
		Self._ids(of: app).first(where: _libraryKeys.contains)
	}

	func key(for app: AppInfoPresentable) -> String? {
		Self._key(for: app, origin: app.uuid.flatMap { AppOrigins.shared.all[$0] })
	}

	func libraryApp(for key: String) -> AppInfoPresentable? {
		Storage.shared.getAllApps().first { self.key(for: $0) == key }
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
			|| (update.isOnlyChoice && defaults.object(forKey: Self.singleSourceKey) as? Bool ?? true)
	}

	/// False when the caller should show the picker
	@discardableResult
	func autoUpdate(_ update: AppUpdate) -> Bool {
		guard isAutomatic(update) else { return false }
		DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
		return true
	}

	/// `appID` finds apps the source lists under another bundle ID
	func pin(source: String?, name: String? = nil, appID: String? = nil, for key: String) {
		pins[key] = source.map { AppOrigin(source: $0, appID: appID, name: name, version: nil) }
		UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: Self._pinsKey)
		_trigger.send()
	}

	func activePin(for key: String) -> AppOrigin? {
		Self._activePin(pins[key], in: candidates[key] ?? [], unloaded: _unloaded)
	}

	func pinnedSource(for key: String) -> AppUpdate.Source? {
		guard let id = activePin(for: key)?.source, let source = Storage.shared.getSources().first(where: { $0.identifier == id }) else { return nil }
		return AppUpdate.Source(id: id, name: source.name ?? id, iconURL: source.iconURL)
	}

	// MARK: Compute

	func recompute() async {
		_recompute()
		await _task?.value
	}

	func find(_ name: String) async -> [AppUpdate.Candidate] {
		let name = name.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty else { return [] }
		let sources = _loadedSources, hidden = SourceCollections.shared.hiddenApps

		return await Task.detached(priority: .userInitiated) {
			let matches = sources.flatMap { source in
				source.repository.apps
					.filter { $0.id != nil && $0.currentName.localizedCaseInsensitiveContains(name) && !SourceCollections.isHidden($0, in: source.repository, hidden: hidden) }
					.map { AppUpdate.Candidate(sourceID: source.id, sourceName: source.name, repository: source.repository, app: $0) }
			}
			// Short names are the closest matches
			let apps = Self.sources(from: matches).flatMap(\.apps).sorted {
				($0.app.currentName.count, $0.sourceName, $0.id) < ($1.app.currentName.count, $1.sourceName, $1.id)
			}
			return Array(apps.prefix(100))
		}.value
	}

	private var _loadedSources: [SourceSnapshot] {
		SourcesViewModel.shared.sources.compactMap { source, repo in
			source.identifier.map { SourceSnapshot(id: $0, name: source.name ?? repo.name ?? $0, repository: repo) }
		}
	}

	private func _recompute() {
		let sources = _loadedSources
		_unloaded = Set(Storage.shared.getSources().compactMap(\.identifier))
			.subtracting(sources.filter { !$0.repository.apps.isEmpty }.map(\.id))
		let origins = AppOrigins.shared.all
		let library = Storage.shared.getAllApps().compactMap { LibraryEntry($0, origins: origins) }

		if !_didPrune, !library.isEmpty {
			_didPrune = true
			let uuids = Set(library.map(\.uuid))
			AppOrigins.shared.prune(keeping: uuids)
			AppOffload.shared.prune(keeping: uuids)
		}

		let input = Input(
			sources: sources,
			library: library,
			ignored: SkippedUpdatesManager.shared.bundleIDs,
			hidden: SourceCollections.shared.hiddenApps,
			pins: pins,
			unloaded: _unloaded
		)

		_task?.cancel()
		_task = Task {
			let result = await Task.detached(priority: .utility) { Self.compute(input) }.value
			guard !Task.isCancelled else { return }

			_sourceIDs = result.sourceIDs
			_libraryKeys = result.libraryKeys
			candidates = result.candidates
			_byLibraryUUID = result.updates.reduce(into: [:]) { map, update in
				for uuid in update.libraryUUIDs { map[uuid] = update }
			}
			updates = result.updates
		}
	}

	// Nightly builds count in dates, so they only compare with each other
	nonisolated private static func _key(for app: AppInfoPresentable, origin: AppOrigin?) -> String? {
		if let appID = origin?.appID, GitHubSource.isNightly(appID) { return appID }
		return (app.originalIdentifier ?? app.identifier).flatMap { $0.isEmpty ? nil : $0 }
	}

	nonisolated private static func _ids(of app: ASRepository.App) -> [String] {
		guard let id = app.id else { return [] }
		guard let real = app.realIdentifier, !GitHubSource.isNightly(id) else { return [id] }
		return [id, real]
	}

	private static func _touchesLibrary(_ note: Notification) -> Bool {
		[NSInsertedObjectsKey, NSDeletedObjectsKey, NSUpdatedObjectsKey].contains { key in
			(note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is Signed || $0 is Imported } == true
		}
	}

	struct SourceSnapshot: Sendable {
		let id: String
		let name: String
		let repository: ASRepository
	}

	struct LibraryEntry: Sendable {
		let uuid: String
		let key: String
		let name: String
		let version: String
		let origin: AppOrigin?

		var installedVersion: String { AppUpdateChecker.installedVersion(source: origin?.version, bundle: version) }

		init?(_ app: AppInfoPresentable, origins: [String: AppOrigin]) {
			guard
				let uuid = app.uuid,
				let key = AppUpdateChecker._key(for: app, origin: origins[uuid]),
				let version = app.version
			else {
				return nil
			}
			let origin = origins[uuid]
			self.uuid = uuid
			self.key = key
			self.name = app.name ?? app.originalIdentifier ?? app.identifier ?? key
			self.version = version
			self.origin = origin
		}
	}

	struct Input: Sendable {
		let sources: [SourceSnapshot]
		let library: [LibraryEntry]
		let ignored: Set<String>
		let hidden: Set<String>
		let pins: [String: AppOrigin]
		let unloaded: Set<String>
	}

	struct Output: Sendable {
		let updates: [AppUpdate]
		let sourceIDs: [String: String]
		let libraryKeys: Set<String>
		let candidates: [String: [AppUpdate.Candidate]]
	}

	private struct Group {
		let key: String
		let entries: [LibraryEntry]
		let top: LibraryEntry
		var candidates: [AppUpdate.Candidate] = []
	}

	nonisolated static func compute(_ input: Input) -> Output {
		var groups: [String: Group] = Dictionary(grouping: input.library, by: \.key).mapValues { entries in
			let top = entries.max { isNewerVersion($1.installedVersion, than: $0.installedVersion) }!
			return Group(key: top.key, entries: entries, top: top)
		}

		var keysByAppID: [String: [String]] = [:]
		for group in groups.values {
			for id in Set([group.key] + group.entries.compactMap(\.origin?.appID) + [input.pins[group.key]?.appID].compactMap { $0 }) {
				keysByAppID[id, default: []].append(group.key)
			}
		}

		var sourceIDs: [String: String] = [:]
		for source in input.sources {
			for app in source.repository.apps {
				sourceIDs[app.currentUniqueId] = source.id

				let keys = Set(_ids(of: app).flatMap { keysByAppID[$0] ?? [] })
				guard !keys.isEmpty, !SourceCollections.isHidden(app, in: source.repository, hidden: input.hidden) else { continue }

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

			let pin = _activePin(input.pins[group.key], in: group.candidates, unloaded: input.unloaded)
			if let pin { candidates.removeAll { !$0.matches(pin) } }
			guard let best = candidates.first else { return nil }

			// Several mods, or files that look the same, still need a choice
			let isClear = Set(candidates.map { AppUpdate.Candidate.unversioned($0.app.name) }).count == 1
				&& !candidates.dropFirst().contains { $0.app.name == best.app.name && $0.version == best.version }
			let isOnlySource = group.candidates.allSatisfy { $0.sourceID == best.sourceID }

			return AppUpdate(
				id: group.key,
				name: group.top.name,
				installedVersion: group.top.installedVersion,
				libraryUUID: group.top.uuid,
				libraryUUIDs: group.entries.map(\.uuid),
				candidates: candidates,
				isPinned: pin != nil && isClear,
				isOnlyChoice: candidates.count == 1 && (isOnlySource || best.isSameMod(as: group.top.origin))
			)
		}
		.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		return Output(
			updates: updates,
			sourceIDs: sourceIDs,
			libraryKeys: Set(groups.keys),
			candidates: groups.mapValues(\.candidates)
		)
	}

	/// What a pin means right now, nil checks every source
	nonisolated private static func _activePin(_ pin: AppOrigin?, in candidates: [AppUpdate.Candidate], unloaded: Set<String>) -> AppOrigin? {
		guard let pin, let source = pin.source else { return nil }
		if unloaded.contains(source) || candidates.contains(where: { $0.matches(pin) }) { return pin }
		return candidates.contains { $0.sourceID == source } ? AppOrigin(source: source, appID: nil, name: nil, version: nil) : nil
	}

	nonisolated static func sources(from candidates: [AppUpdate.Candidate]) -> [AppUpdate.Source] {
		Dictionary(grouping: candidates, by: \.sourceID).values.map { candidates in
			var newest: [String: AppUpdate.Candidate] = [:]
			for candidate in candidates {
				let name = AppUpdate.Candidate.unversioned(candidate.app.name)
				if let current = newest[name], !_isPreferred(candidate, current) { continue }
				newest[name] = candidate
			}
			return AppUpdate.Source(
				id: candidates[0].sourceID,
				name: candidates[0].sourceName,
				iconURL: candidates[0].repository.currentIconURL,
				apps: newest.sorted { _isPreferred($0.value, $1.value) || (!_isPreferred($1.value, $0.value) && $0.key < $1.key) }.map(\.value)
			)
		}
		.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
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
		return _prerelease(old).lexicographicallyPrecedes(_prerelease(new))
	}

	/// "5.0b6" comes after "5.0b5" and before "5.0"
	nonisolated private static func _prerelease(_ version: String) -> [Int] {
		let suffix = #"(?i)^[^0-9]*[0-9.]+[-_ ]?(alpha|beta|rc|[ab](?=[0-9]))(?![a-z])[-_. ]?[0-9]*"#
		guard let match = version.range(of: suffix, options: .regularExpression) else { return [3, 0] }
		let ending = version[match].trimmingPrefix { !$0.isNumber }.lowercased()
		let stage = ending.contains("rc") ? 2 : ending.contains("b") ? 1 : 0
		return [stage, Int(ending.reversed().prefix(while: \.isNumber).reversed().map(String.init).joined()) ?? 0]
	}

	// Tweaked builds misreport their bundle version, so the source's wins if it has a number.
	nonisolated static func installedVersion(source: String?, bundle: String) -> String {
		guard let source, !_components(source).isEmpty else { return bundle }
		return source
	}

	nonisolated private static func _components(_ version: String) -> [Int] {
		// "8b6e503" is a commit, not version 8
		if [7, 40].contains(version.count), version.contains(where: \.isLetter), version.allSatisfy(\.isHexDigit) { return [] }
		return version
			.drop { !($0.isASCII && $0.isNumber) }
			.prefix { ($0.isASCII && $0.isNumber) || $0 == "." }
			.split(separator: ".")
			.compactMap { Int($0) }
	}
}
