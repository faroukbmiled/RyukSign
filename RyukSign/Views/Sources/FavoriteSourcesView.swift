//
//  FavoriteSourcesView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import CoreData
import NimbleViews

struct FavoriteSourcesView: View {
	@Environment(\.dismiss) private var _dismiss

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _allSources: Bool
	@State private var _selected: Set<String>

	init() {
		let scope = SourceCollections.shared.favoriteScope
		__allSources = State(initialValue: scope == nil)
		__selected = State(initialValue: scope ?? [])
	}

	/// Without sources that were deleted since
	private var _chosen: Set<String> {
		_selected.intersection(_sources.compactMap(\.identifier))
	}

	var body: some View {
		NBNavigationView(String.localized("Favorite Apps"), displayMode: .inline) {
			Form {
				Section {
					Toggle(String.localized("All Sources"), isOn: $_allSources.animation())
				} footer: {
					Text(verbatim: .localized("Favorite Apps only lists apps from these sources."))
				}

				if !_allSources {
					NBSection(String.localized("Sources"), secondary: "\(_chosen.count)") {
						ForEach(_sources) { source in
							SourceSelectRow(source: source, isSelected: _selected.contains(source.identifier ?? "")) {
								_selected.formSymmetricDifference([source.identifier ?? ""])
							}
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				NBToolbarButton(String.localized("Save"), style: .text, placement: .confirmationAction, isDisabled: !_allSources && _chosen.isEmpty) {
					SourceCollections.shared.favoriteScope = _allSources ? nil : _chosen
					_dismiss()
				}
			}
		}
	}
}
