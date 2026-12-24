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
		static let favoriteScope = "RyukSign.favoriteAppsSources"
		static let groups = "RyukSign.sourceGroups"
		static let home = "RyukSign.sourcesHome"
		static let legacyShowAll = "Feather.sourcesTabShowAllReposDirectly"
	}

	private let _defaults = UserDefaults.standard

	@Published private(set) var favoriteSources: Set<String>
	@Published private(set) var favoriteApps: Set<String>
	@Published private(set) var hiddenApps: Set<String>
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
		hiddenApps = Set(_defaults.stringArray(forKey: Key.hiddenApps) ?? [])
		groups = _defaults.data(forKey: Key.groups).flatMap { try? JSONDecoder().decode([SourceGroup].self, from: $0) } ?? []
		favoriteScope = _defaults.stringArray(forKey: Key.favoriteScope).map(Set.init)

		if let raw = _defaults.string(forKey: Key.home) {
			home = SourcesHome(rawValue: raw)
		} else {
			home = _defaults.bool(forKey: Key.legacyShowAll) ? .all : .list
		}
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

	static func appKey(_ app: ASRepository.App, in repository: ASRepository) -> String {
		"\(repository.id ?? repository.name ?? "")|\(app.id ?? app.name ?? "")"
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

	// Hidden keys are a bundle ID (every source) or an `appKey` (one source)
	static func isHidden(_ app: ASRepository.App, in repository: ASRepository, hidden: Set<String>) -> Bool {
		guard !hidden.isEmpty, let id = app.id else { return false }
		return hidden.contains(id) || hidden.contains(appKey(app, in: repository))
	}

	func isHidden(_ app: ASRepository.App, in repository: ASRepository) -> Bool {
		Self.isHidden(app, in: repository, hidden: hiddenApps)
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

	func setHidden(_ keys: Set<String>, hidden: Bool) {
		if hidden { hiddenApps.formUnion(keys) } else { hiddenApps.subtract(keys) }
		_defaults.set(Array(hiddenApps), forKey: Key.hiddenApps)
	}

	// Repos with nothing hidden are returned as-is so huge catalogs aren't copied
	static func visible(_ repositories: [ASRepository], hidden: Set<String>, favorites: Set<String>?) -> [ASRepository] {
		guard !hidden.isEmpty || favorites != nil else { return repositories }

		return repositories.compactMap { repository in
			let hides: (ASRepository.App) -> Bool = { isHidden($0, in: repository, hidden: hidden) }

			guard let favorites else {
				guard repository.apps.contains(where: hides) else { return repository }
				var filtered = repository
				filtered.apps.removeAll(where: hides)
				return filtered
			}

			var filtered = repository
			filtered.news = nil
			filtered.apps = repository.apps.filter { favorites.contains(appKey($0, in: repository)) && !hides($0) }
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
