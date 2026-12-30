//
//  GitHubAppInfo.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit

/// GitHub only knows file names, so icons and identifiers come from the apps once they were imported
enum GitHubAppInfo {
	static let didLearn = Notification.Name("RyukSign.gitHubAppInfoChanged")

	private static let _identifiersKey = "RyukSign.gitHubAppIdentifiers"
	private static let _icons = RecordIcons(
		directory: URL.applicationSupportDirectory.appendingPathComponent("GitHubIcons", isDirectory: true),
		queue: DispatchQueue(label: "ryuksign.github-icons", qos: .utility)
	)

	private static func _key(_ id: String) -> String {
		var path = id.split(separator: "/")
		if GitHubSource.isNightly(id) { path.remove(at: 3) }
		let id = path.joined(separator: "/")
		return id.sha256() ?? id
	}

	@MainActor
	static func learn(from app: AppInfoPresentable, for id: String) {
		guard id.contains("/"), let bundle = Storage.shared.getAppDirectory(for: app) else { return }

		var identifiers = UserDefaults.standard.dictionary(forKey: _identifiersKey) ?? [:]
		identifiers[_key(id)] = app.originalIdentifier ?? app.identifier
		UserDefaults.standard.set(identifiers, forKey: _identifiersKey)

		_icons.save(from: bundle, for: _key(id)) {
			SourcesViewModel.shared.refreshGitHubIcons()
			NotificationCenter.default.post(name: didLearn, object: nil)
		}
	}

	static func identifier(for id: String) -> String? {
		UserDefaults.standard.dictionary(forKey: _identifiersKey)?[_key(id)] as? String
	}

	static func icon(for id: String) -> URL? {
		let icon = _icons.url(for: _key(id))
		return FileManager.default.fileExists(atPath: icon.path) ? icon : nil
	}

	static func applyIcons(to repository: ASRepository) -> ASRepository {
		guard GitHubSource(repository) != nil else { return repository }
		var repository = repository
		for index in repository.apps.indices {
			if let icon = repository.apps[index].id.flatMap(icon) { repository.apps[index].iconURL = icon }
		}
		return repository
	}
}
