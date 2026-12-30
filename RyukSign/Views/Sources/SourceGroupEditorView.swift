//
//  SourceGroupEditorView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import CoreData
import NimbleViews

struct SourceGroupEditorView: View {
	@Environment(\.dismiss) private var _dismiss

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	private let _group: SourceGroup?
	@State private var _name: String
	@State private var _query = ""
	@State private var _selected: Set<String>

	init(group: SourceGroup? = nil, selection: [AltSource] = []) {
		_group = group
		__name = State(initialValue: group?.name ?? "")
		__selected = State(initialValue: Set(group?.sources ?? selection.compactMap(\.identifier)))
	}

	/// Without sources that were deleted since
	private var _chosen: [String] {
		_sources.compactMap(\.identifier).filter(_selected.contains)
	}

	private var _canSave: Bool {
		!_name.trimmingCharacters(in: .whitespaces).isEmpty && !_chosen.isEmpty
	}

	var body: some View {
		NBNavigationView(_group == nil ? .localized("New Group") : .localized("Edit Group"), displayMode: .inline) {
			Form {
				Section {
					TextField(.localized("Name"), text: $_name)
				}

				NBSection(.localized("Sources"), secondary: "\(_chosen.count)") {
					ForEach(_sources.filter { ($0.name ?? "").matches(search: _query) }) { source in
						_row(source)
					}
				}
			}
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
			.toolbar {
				NBToolbarButton(role: .cancel)
				NBToolbarButton(.localized("Save"), style: .text, placement: .confirmationAction, isDisabled: !_canSave) {
					_save()
				}
			}
		}
	}

	private func _row(_ source: AltSource) -> some View {
		let id = source.identifier ?? ""
		return SourceSelectRow(source: source, isSelected: _selected.contains(id)) {
			_selected.formSymmetricDifference([id])
		}
	}

	private func _save() {
		var group = _group ?? SourceGroup(name: "", sources: [])
		group.name = _name.trimmingCharacters(in: .whitespaces)
		group.sources = _chosen
		SourceCollections.shared.save(group)
		_dismiss()
	}
}

struct SourceSelectRow: View {
	let source: AltSource
	let isSelected: Bool
	let toggle: () -> Void

	var body: some View {
		Button(action: toggle) {
			HStack {
				FRIconCellView(
					title: source.name ?? .localized("Unknown"),
					subtitle: source.sourceURL?.host ?? "",
					iconUrl: source.iconURL,
					size: 36
				)
				Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
					.font(.title3)
					.foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
			}
		}
		.buttonStyle(.plain)
		.disabled(source.identifier == nil)
	}
}
