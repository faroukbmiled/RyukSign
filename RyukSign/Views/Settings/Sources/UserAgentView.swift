//
//  UserAgentView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import CoreData
import NimbleViews

struct UserAgentView: View {
	@ObservedObject private var _settings = UserAgentSettings.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .default
	) private var _sources: FetchedResults<AltSource>

	@State private var _initialCustom = UserAgentSettings.shared.custom
	@State private var _editing: AltSource?
	@State private var _query = ""

	var body: some View {
		NBList(.localized("User-Agent")) {
			if _query.isEmpty {
				NBSection(.localized("Default")) {
					UserAgentText(value: UserAgentSettings.system)
				}

				UserAgentEditor(
					title: .localized("Custom User-Agent"),
					fallback: UserAgentSettings.system,
					footer: .localized("Sent to every source and app download."),
					value: $_settings.custom
				)
			}

			if !_sources.isEmpty {
				NBSection(.localized("Source Overrides")) {
					ForEach(_sources.filter { ($0.name ?? "").matches(search: _query) }) { source in
						Button {
							_editing = source
						} label: {
							FRIconCellView(
								title: source.name ?? .localized("Unknown"),
								subtitle: source.identifier.flatMap { _settings.overrides[$0] } ?? .localized("Default"),
								iconUrl: source.iconURL,
								size: 40
							)
						}
						.buttonStyle(.plain)
					}
				} footer: {
					Text(.localized("An override replaces the User-Agent for that source only."))
				}
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.sheet(item: $_editing) { source in
			SourceUserAgentView(source: source)
				.adaptiveSheetSizing()
		}
		.onDisappear {
			guard _settings.custom != _initialCustom else { return }
			_initialCustom = _settings.custom
			let affected = Storage.shared.getSources().filter { source in
				source.identifier.flatMap { UserAgentSettings.validated(_settings.overrides[$0]) } == nil
			}
			Task { await SourcesViewModel.shared.reload(affected) }
		}
	}
}
