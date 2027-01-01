//
//  AppCleaner.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct AppCleaner {
	static let enabledKey = "RyukSign.cleansApps"

	static var isEnabled: Bool {
		CleanupRules.isAvailable && UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}

	let app: URL
	let rules: CleanupRules

	func clean() throws -> (removed: [String], changed: [String]) {
		let components = AppComponents(app: app)
		let libraries = components.libraries
		let matches = libraries.reduce(into: [URL: CleanupRules.File]()) { matches, library in
			matches[library.url] = rules.files.first { rule in
				rule.contains.allSatisfy(library.contains) && !rule.without.contains(where: library.contains)
			}
		}

		let marked = libraries.filter { matches[$0.url].map { $0.replace == nil } ?? false }
		let removed = marked + libraries.filter { library in
			!marked.contains(library) && marked.contains { $0.loads(library) && library.loads($0) }
		}
		try components.remove(removed)

		let changed = try libraries.filter { library in
			guard !removed.contains(library), let replacements = matches[library.url]?.replace else { return false }
			return try _replace(replacements, in: library.executable)
		}
		return try (removed.map(\.name) + _removeLeftovers(), changed.map(\.name))
	}

	private func _replace(_ replacements: [String: String], in file: URL) throws -> Bool {
		var data = try Data(contentsOf: file)
		var isChanged = false
		for (old, new) in replacements where old != new && old.utf8.count == new.utf8.count {
			var start = data.startIndex
			while let range = data.range(of: Data(old.utf8), in: start..<data.endIndex) {
				data.replaceSubrange(range, with: Data(new.utf8))
				start = range.upperBound
				isChanged = true
			}
		}
		if isChanged { try data.write(to: file) }
		return isChanged
	}

	private func _removeLeftovers() throws -> [String] {
		guard !rules.leftovers.isEmpty, let files = FileManager.default.enumerator(atPath: app.path) else { return [] }

		var removed: [String] = []
		for case let path as String in files where rules.leftovers.contains(where: { fnmatch($0, path, FNM_PATHNAME) == 0 }) {
			files.skipDescendants()
			try FileManager.default.removeItem(at: app.appendingPathComponent(path))
			removed.append(path)
		}
		return removed
	}
}
