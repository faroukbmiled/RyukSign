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
						Toast.success(String.localized("Applied %@", arguments: preset.name))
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
				Button(String.localized("Save as Preset…"), systemImage: "plus") {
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
						Label(String.localized("Delete Preset"), systemImage: "trash")
					}
				}
			}
		} label: {
			Label(String.localized("Presets"), systemImage: "square.stack")
		}
		.alert(String.localized("Save as Preset"), isPresented: $_isSaving) {
			TextField(String.localized("Name"), text: $_name)
			Button(String.localized("Save")) {
				let name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !name.isEmpty else { return }
				_manager.save(options, icon: icon, as: name)
				Toast.success(String.localized("Preset Saved"))
			}
			Button(String.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(verbatim: .localized("Saves every signing setting, including tweaks."))
		}
	}
}
