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
						Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
							_manager.delete(preset)
						}
						Button(String.localized("Rename"), systemImage: "pencil") {
							_name = preset.name
							_renaming = preset
						}
						.tint(.accentColor)
					}
			}
		}
		.navigationTitle(String.localized("Presets"))
		.navigationBarTitleDisplayMode(.inline)
		.overlay {
			if _manager.presets.isEmpty {
				NBContentUnavailable(
					String.localized("No Presets"),
					systemImage: "square.stack",
					description: String.localized("Save signing settings from the Presets menu.")
				)
			}
		}
		.alert(
			String.localized("Rename"),
			isPresented: Binding(get: { _renaming != nil }, set: { if !$0 { _renaming = nil } })
		) {
			TextField(String.localized("Name"), text: $_name)
			Button(String.localized("Save")) {
				let name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
				guard let preset = _renaming, !name.isEmpty else { return }
				_manager.rename(preset, to: name)
			}
			Button(String.localized("Cancel"), role: .cancel) {}
		}
	}
}
