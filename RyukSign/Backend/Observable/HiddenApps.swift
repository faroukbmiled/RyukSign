//
//  HiddenApps.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit

struct SourceFilter: Codable, Identifiable, Hashable, Sendable {
	enum Field: String, Codable, CaseIterable, Sendable {
		case name, description, developer, identifier, downloadURL

		var title: String {
			switch self {
			case .name: .localized("Name")
			case .description: .localized("Description")
			case .developer: .localized("Developer")
			case .identifier: .localized("Identifier")
			case .downloadURL: .localized("Download URL")
			}
		}

		var canBeExact: Bool {
			switch self {
			case .name, .developer, .identifier: true
			case .description, .downloadURL: false
			}
		}
	}

	private static let _anywhere: Set<Field> = [.name, .description, .developer, .identifier]

	var id = UUID()
	var keywords: [String] = []
	/// Empty means anywhere
	var fields: Set<Field> = []
	var isExact = false
	/// `SourceCollections.key(of:)`, empty means every source
	var sources: Set<String> = []

	var title: String { keywords.joined(separator: ", ") }

	var fieldsTitle: String {
		fields.isEmpty
			? .localized("Anywhere")
			: Field.allCases.filter(fields.contains).map(\.title).joined(separator: ", ")
	}

	func sourcesTitle(name: (String) -> String?) -> String {
		guard let first = sources.first else { return .localized("All Sources") }
		return sources.count == 1 ? name(first) ?? first : .localized("%lld Sources", arguments: sources.count)
	}

	func matches(_ app: ASRepository.App, in repository: ASRepository) -> Bool {
		guard sources.isEmpty || sources.contains(SourceCollections.key(of: repository)) else { return false }

		return (fields.isEmpty ? Self._anywhere : fields).contains { field in
			let isExact = isExact && !fields.isEmpty && field.canBeExact
			return _values(of: app, in: field).contains { value in
				guard let value else { return false }
				return keywords.contains { keyword in
					isExact
						? value.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(keyword) == .orderedSame
						: value.contains(ignoringCase: keyword)
				}
			}
		}
	}

	private func _values(of app: ASRepository.App, in field: Field) -> [String?] {
		switch field {
		case .name: [app.name]
		case .description: [app.subtitle, app.description, app.localizedDescription]
		case .developer: [app.developer]
		case .identifier: [app.id]
		case .downloadURL: [app.currentDownloadUrl?.absoluteString]
		}
	}
}

struct HiddenApps: Equatable, Sendable {
	/// A bundle ID (every source) or an `appKey` (one source)
	var keys: Set<String> = []
	var filters: [SourceFilter] = []
	var isCurated = false

	var isEmpty: Bool { count == 0 && !isCurated }
	var count: Int { keys.count + filters.count }

	func contains(_ app: ASRepository.App, in repository: ASRepository) -> Bool {
		containsKey(of: app, in: repository)
			|| (isCurated && CleanupRules.shared?.listings.contains { $0.matches(app) } == true)
			|| filter(hiding: app, in: repository) != nil
	}

	func containsKey(of app: ASRepository.App, in repository: ASRepository) -> Bool {
		guard !keys.isEmpty, let id = app.id else { return false }
		return keys.contains(id) || keys.contains(SourceCollections.appKey(app, in: repository))
	}

	func filter(hiding app: ASRepository.App, in repository: ASRepository) -> SourceFilter? {
		filters.first { $0.matches(app, in: repository) }
	}
}

extension String {
	// Foundation needs a second per filter for the descriptions of 20,000 apps
	func contains(ignoringCase text: String) -> Bool {
		text.utf8.allSatisfy { $0 < 0x80 }
			? withCString { strcasestr($0, text) != nil }
			: range(of: text, options: .caseInsensitive) != nil
	}
}
