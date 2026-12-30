//
//  SourceFilterPickers.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import AltSourceKit
import NimbleViews

struct SourceFilterFieldsView: View {
	@Binding var selection: Set<SourceFilter.Field>

	var body: some View {
		Form {
			Section {
				SelectRow(isSelected: selection.isEmpty) { selection = [] } content: {
					Text(.localized("Anywhere"))
				}
			} footer: {
				Text(.localized("Download URLs are only searched when chosen below."))
			}
			Section {
				ForEach(SourceFilter.Field.allCases, id: \.self) { field in
					SelectRow(isSelected: selection.contains(field)) {
						selection.formSymmetricDifference([field])
					} content: {
						Text(field.title)
					}
				}
			}
		}
		.navigationTitle(.localized("Search In"))
		.navigationBarTitleDisplayMode(.inline)
	}
}

struct SourceFilterSourcesView: View {
	@Binding var selection: Set<String>
	let sources: [SourceFilterSource]

	@State private var _query = ""

	private var _visible: [SourceFilterSource] {
		sources.filter { $0.name.matches(search: _query) || $0.host.matches(search: _query) }
	}

	var body: some View {
		Form {
			if _query.isEmpty {
				Section {
					SelectRow(isSelected: selection.isEmpty) { selection = [] } content: {
						Text(.localized("All Sources"))
					}
				}
			}
			Section {
				ForEach(_visible) { source in
					SelectRow(isSelected: selection.contains(source.id)) {
						selection.formSymmetricDifference([source.id])
					} content: {
						FRIconCellView(title: source.name, subtitle: source.host, iconUrl: source.iconURL, size: 36)
					}
				}
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
		.noResults(!_query.isEmpty && _visible.isEmpty)
		.navigationTitle(.localized("Sources"))
		.navigationBarTitleDisplayMode(.inline)
	}
}

struct SourceFilterSource: Identifiable {
	/// `SourceCollections.key(of:)`
	let id: String
	let name: String
	var host = ""
	var iconURL: URL?

	/// Chosen ones first, also when they're removed or not loaded
	@MainActor
	static func all(including chosen: Set<String>) -> [Self] {
		var sources: [String: Self] = [:]
		for (source, repository) in SourcesViewModel.shared.sources {
			let key = SourceCollections.key(of: repository)
			sources[key] = Self(
				id: key,
				name: source.name ?? repository.name ?? .localized("Unknown"),
				host: source.sourceURL?.host ?? "",
				iconURL: source.iconURL
			)
		}
		for key in chosen where sources[key] == nil { sources[key] = Self(id: key, name: key) }
		return sources.values.sorted { lhs, rhs in
			guard chosen.contains(lhs.id) == chosen.contains(rhs.id) else { return chosen.contains(lhs.id) }
			return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
		}
	}
}
