//
//  SourceCollections.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit

struct SourceGroup: Codable, Identifiable, Hashable {
	var id = UUID()
	var name: String
	var sources: [String]
}

enum SourcesHome: Hashable {
	case list
	case all
	case favorites
	case group(UUID)

	init(rawValue: String) {
		switch rawValue {
		case "all": self = .all
		case "favorites": self = .favorites
		default:
			if rawValue.hasPrefix("group:"), let id = UUID(uuidString: String(rawValue.dropFirst(6))) {
				self = .group(id)
			} else {
				self = .list
			}
		}
	}

	var rawValue: String {
		switch self {
		case .list: "list"
		case .all: "all"
		case .favorites: "favorites"
		case .group(let id): "group:\(id.uuidString)"
		}
	}
}

final class SourceCollections: ObservableObject {
	static let shared = SourceCollections()

	private enum Key {
		static let favoriteSources = "RyukSign.favoriteSources"
		static let favoriteApps = "RyukSign.favoriteApps"
		static let hiddenApps = "RyukSign.hiddenApps"
		static let filters = "RyukSign.sourceFilters"
		static let isCurated = "RyukSign.curatedCatalog"
		static let favoriteScope = "RyukSign.favoriteAppsSources"
		static let groups = "RyukSign.sourceGroups"
		static let home = "RyukSign.sourcesHome"
		static let legacyShowAll = "Feather.sourcesTabShowAllReposDirectly"
	}

	private let _defaults = UserDefaults.standard

	@Published private(set) var favoriteSources: Set<String>
	@Published private(set) var favoriteApps: Set<String>
	@Published var hidden: HiddenApps {
		didSet {
			_defaults.set(Array(hidden.keys), forKey: Key.hiddenApps)
			_defaults.set(try? JSONEncoder().encode(hidden.filters), forKey: Key.filters)
		}
	}
	@Published private(set) var groups: [SourceGroup]
	@Published var favoriteScope: Set<String>? {
		didSet { _defaults.set(favoriteScope.map(Array.init), forKey: Key.favoriteScope) }
	}
	@Published var home: SourcesHome {
		didSet { _defaults.set(home.rawValue, forKey: Key.home) }
	}

	private init() {
		favoriteSources = Set(_defaults.stringArray(forKey: Key.favoriteSources) ?? [])
		favoriteApps = Set(_defaults.stringArray(forKey: Key.favoriteApps) ?? [])
		hidden = HiddenApps(
			keys: Set(_defaults.stringArray(forKey: Key.hiddenApps) ?? []),
			filters: _defaults.data(forKey: Key.filters).flatMap { try? JSONDecoder().decode([SourceFilter].self, from: $0) } ?? []
		)
		groups = _defaults.data(forKey: Key.groups).flatMap { try? JSONDecoder().decode([SourceGroup].self, from: $0) } ?? []
		favoriteScope = _defaults.stringArray(forKey: Key.favoriteScope).map(Set.init)

		if let raw = _defaults.string(forKey: Key.home) {
			home = SourcesHome(rawValue: raw)
		} else {
			home = _defaults.bool(forKey: Key.legacyShowAll) ? .all : .list
		}
		refreshCuration()
	}

	// MARK: Sources

	func isFavorite(_ source: AltSource) -> Bool {
		source.identifier.map(favoriteSources.contains) ?? false
	}

	func toggleFavorite(_ source: AltSource) {
		guard let id = source.identifier else { return }
		favoriteSources.formSymmetricDifference([id])
		_defaults.set(Array(favoriteSources), forKey: Key.favoriteSources)
	}

	// MARK: Apps

	static func key(of repository: ASRepository) -> String {
		repository.id ?? repository.name ?? ""
	}

	static func appKey(_ app: ASRepository.App, in repository: ASRepository) -> String {
		"\(key(of: repository))|\(app.id ?? app.name ?? "")"
	}

	func isFavorite(_ app: ASRepository.App, in repository: ASRepository) -> Bool {
		favoriteApps.contains(Self.appKey(app, in: repository))
	}

	func toggleFavorite(_ app: ASRepository.App, in repository: ASRepository) {
		favoriteApps.formSymmetricDifference([Self.appKey(app, in: repository)])
		_defaults.set(Array(favoriteApps), forKey: Key.favoriteApps)
	}

	func favoriteSources(_ sources: some Sequence<AltSource>) -> [AltSource] {
		guard let scope = favoriteScope else { return Array(sources) }
		return sources.filter { $0.identifier.map(scope.contains) ?? false }
	}

	func clearFavoriteApps() {
		favoriteApps.removeAll()
		_defaults.removeObject(forKey: Key.favoriteApps)
	}

	func hide(_ app: ASRepository.App, in repository: ASRepository?) -> String? {
		guard let id = app.id else { return nil }
		let key = repository.map { Self.appKey(app, in: $0) } ?? id
		setHidden([key], hidden: true)
		return key
	}

	func unhide(_ app: ASRepository.App, in repository: ASRepository) {
		setHidden([app.id ?? "", Self.appKey(app, in: repository)], hidden: false)
	}

	func setHidden(_ keys: Set<String>, hidden isHidden: Bool) {
		if isHidden { hidden.keys.formUnion(keys) } else { hidden.keys.subtract(keys) }
	}

	var isCurated: Bool {
		get { hidden.isCurated }
		set {
			_defaults.set(newValue, forKey: Key.isCurated)
			refreshCuration()
		}
	}

	func refreshCuration() {
		let isCurated = CleanupRules.hidesListings && _defaults.object(forKey: Key.isCurated) as? Bool ?? true
		if hidden.isCurated != isCurated { hidden.isCurated = isCurated }
	}

	func save(_ filter: SourceFilter) {
		if let index = hidden.filters.firstIndex(where: { $0.id == filter.id }) {
			hidden.filters[index] = filter
		} else {
			hidden.filters.append(filter)
		}
	}

	func delete(_ filter: SourceFilter) {
		hidden.filters.removeAll { $0.id == filter.id }
	}

	// Repos with nothing hidden are returned as-is so huge catalogs aren't copied
	static func visible(_ repositories: [ASRepository], hidden: HiddenApps, favorites: Set<String>?) -> [ASRepository] {
		guard !hidden.isEmpty || favorites != nil else { return repositories }

		return repositories.compactMap { repository in
			guard let favorites else {
				let apps = repository.apps.filter { !hidden.contains($0, in: repository) }
				guard apps.count < repository.apps.count else { return repository }
				var filtered = repository
				filtered.apps = apps
				return filtered
			}

			var filtered = repository
			filtered.news = nil
			filtered.apps = repository.apps.filter { favorites.contains(appKey($0, in: repository)) && !hidden.contains($0, in: repository) }
			return filtered.apps.isEmpty ? nil : filtered
		}
	}

	struct Matches {
		var count = 0
		var icons: [URL] = []
	}

	static func matches(of favorites: Set<String>, in repositories: [ASRepository]) -> Matches {
		var missing = favorites
		var matches = Matches()
		for repository in repositories {
			for app in repository.apps {
				// Large catalogs, so stop once everything was found
				guard !missing.isEmpty else { return matches }
				guard missing.remove(appKey(app, in: repository)) != nil else { continue }
				matches.count += 1
				if matches.icons.count < 4, let url = app.iconURL { matches.icons.append(url) }
			}
		}
		return matches
	}

	// MARK: Groups

	func group(_ id: UUID) -> SourceGroup? {
		groups.first { $0.id == id }
	}

	func save(_ group: SourceGroup) {
		if let index = groups.firstIndex(where: { $0.id == group.id }) {
			groups[index] = group
		} else {
			groups.append(group)
		}
		_persistGroups()
	}

	func delete(_ group: SourceGroup) {
		groups.removeAll { $0.id == group.id }
		if home == .group(group.id) { home = .list }
		_persistGroups()
	}

	func toggle(_ source: AltSource, in group: SourceGroup) {
		guard let id = source.identifier else { return }
		var group = group
		if let index = group.sources.firstIndex(of: id) {
			group.sources.remove(at: index)
		} else {
			group.sources.append(id)
		}
		save(group)
	}

	private func _persistGroups() {
		_defaults.set(try? JSONEncoder().encode(groups), forKey: Key.groups)
	}
}

extension SourceGroup {
	func resolve(_ sources: some Sequence<AltSource>) -> [AltSource] {
		let ids = Set(self.sources)
		return sources.filter { $0.identifier.map(ids.contains) ?? false }
	}
}
