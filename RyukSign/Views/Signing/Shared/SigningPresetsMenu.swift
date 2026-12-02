//
//  SigningPresetsMenu.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct SigningPresetsMenu: View {
	let options: Options
	var icon: UIImage? = nil
	let onApply: (SigningPreset) -> Void

	@ObservedObject private var _manager = SigningPresetManager.shared
	@State private var _isSaving = false
	@State private var _name = ""

	var body: some View {
		Menu {
			Section {
				ForEach(_manager.presets) { preset in
					Button {
						onApply(preset)
						Toast.success(.localized("Applied %@", arguments: preset.name))
					} label: {
						if preset.matches(options) {
							Label(preset.name, systemImage: "checkmark")
						} else {
							Text(preset.name)
						}
					}
				}
			}

			Section {
				Button(.localized("Save as Preset…"), systemImage: "plus") {
					_name = ""
					_isSaving = true
				}
				if !_manager.presets.isEmpty {
					Menu {
						ForEach(_manager.presets) { preset in
							Button(preset.name, role: .destructive) {
								_manager.delete(preset)
							}
						}
					} label: {
						Label(.localized("Delete Preset"), systemImage: "trash")
					}
				}
			}
		} label: {
			Label(.localized("Presets"), systemImage: "square.stack")
		}
		.alert(.localized("Save as Preset"), isPresented: $_isSaving) {
			TextField(.localized("Name"), text: $_name)
			Button(.localized("Save")) {
				let name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !name.isEmpty else { return }
				_manager.save(options, icon: icon, as: name)
				Toast.success(.localized("Preset Saved"))
			}
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Saves every signing setting, including tweaks."))
		}
	}
}
