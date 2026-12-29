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

	var body: some View {
		NBList(String.localized("User-Agent")) {
			NBSection(String.localized("Default")) {
				UserAgentText(value: UserAgentSettings.system)
			}

			UserAgentEditor(
				title: .localized("Custom User-Agent"),
				fallback: UserAgentSettings.system,
				footer: .localized("Sent to every source and app download."),
				value: $_settings.custom
			)

			if !_sources.isEmpty {
				NBSection(String.localized("Source Overrides")) {
					ForEach(_sources) { source in
						Button {
							_editing = source
						} label: {
							FRIconCellView(
								title: source.name ?? String.localized("Unknown"),
								subtitle: source.identifier.flatMap { _settings.overrides[$0] } ?? String.localized("Default"),
								iconUrl: source.iconURL,
								size: 40
							)
						}
						.buttonStyle(.plain)
					}
				} footer: {
					Text(verbatim: .localized("An override replaces the User-Agent for that source only."))
				}
			}
		}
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
