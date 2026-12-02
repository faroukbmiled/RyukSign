//
//  SigningPresetsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SigningPresetsView: View {
	@ObservedObject private var _manager = SigningPresetManager.shared
	@State private var _renaming: SigningPreset?
	@State private var _name = ""

	var body: some View {
		List {
			ForEach(_manager.presets) { preset in
				Text(preset.name)
					.swipeActions(edge: .trailing) {
						Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
							_manager.delete(preset)
						}
						Button(.localized("Rename"), systemImage: "pencil") {
							_name = preset.name
							_renaming = preset
						}
						.tint(.accentColor)
					}
			}
		}
		.navigationTitle(.localized("Presets"))
		.navigationBarTitleDisplayMode(.inline)
		.overlay {
			if _manager.presets.isEmpty {
				NBContentUnavailable(
					.localized("No Presets"),
					systemImage: "square.stack",
					description: .localized("Save signing settings from the Presets menu.")
				)
			}
		}
		.alert(
			.localized("Rename"),
			isPresented: Binding(get: { _renaming != nil }, set: { if !$0 { _renaming = nil } })
		) {
			TextField(.localized("Name"), text: $_name)
			Button(.localized("Save")) {
				let name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
				guard let preset = _renaming, !name.isEmpty else { return }
				_manager.rename(preset, to: name)
			}
			Button(.localized("Cancel"), role: .cancel) {}
		}
	}
}
