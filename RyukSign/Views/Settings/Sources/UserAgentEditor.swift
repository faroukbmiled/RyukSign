//
//  UserAgentEditor.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct UserAgentEditor: View {
	let title: String
	let fallback: String
	let footer: String
	@Binding var value: String?

	@AppStorage("RyukSign.userAgentSkipsWarning") private var _skipsWarning = false
	@State private var _isConfirming = false

	var body: some View {
		Section {
			Toggle(title, isOn: Binding(
				get: { value != nil },
				set: { isOn in
					if !isOn {
						value = nil
					} else if _skipsWarning {
						value = fallback
					} else {
						_isConfirming = true
					}
				}
			))

			if let text = value {
				TextField(fallback, text: Binding(get: { text }, set: { value = $0 }), axis: .vertical)
					.font(.wasm(.footnote).monospaced())
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()

				Menu {
					ForEach(UserAgentSettings.Preset.allCases) { preset in
						Button(preset.rawValue) { value = preset.value }
					}
					Divider()
					Button(String.localized("Reset to Default")) { value = fallback }
				} label: {
					Label(String.localized("Presets"), systemImage: "list.bullet")
				}
			}
		} footer: {
			if let value, UserAgentSettings.validated(value) == nil {
				Text(verbatim: .localized("Use printable ASCII characters only."))
					.foregroundStyle(.red)
			} else {
				Text(footer)
			}
		}
		.alert(String.localized("Change User-Agent?"), isPresented: $_isConfirming) {
			Button(String.localized("I Know What I'm Doing"), role: .destructive) {
				value = fallback
			}
			Button(String.localized("Don't Show Again")) {
				_skipsWarning = true
				value = fallback
			}
			Button(String.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(verbatim: .localized("A wrong User-Agent can break sources and downloads."))
		}
	}
}

struct UserAgentOverrideSections: View {
	@Binding var value: String?

	var body: some View {
		let inherited = UserAgentSettings.value(forSource: nil) ?? UserAgentSettings.system

		NBSection(String.localized("Current Default")) {
			UserAgentText(value: inherited)
		}

		UserAgentEditor(
			title: .localized("Override"),
			fallback: inherited,
			footer: .localized("Used for this source and its app downloads."),
			value: $value
		)
	}
}

struct UserAgentText: View {
	let value: String

	var body: some View {
		Text(value)
			.font(.wasm(.footnote).monospaced())
			.foregroundStyle(.secondary)
			.textSelection(.enabled)
	}
}
