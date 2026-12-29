//
//  LanguageSettingsView.swift
//  RyukSign
//

import SwiftUI
import NimbleViews

struct LanguageSettingsView: View {
	@AppStorage(AppLanguage.storageKey) private var _storedLanguage: String = AppLanguage.english.rawValue

	private var _current: AppLanguage {
		AppLanguage(rawValue: _storedLanguage) ?? .english
	}

	/// English and Arabic are the choices; System only shows for existing
	/// users migrated onto it, so they can see (and leave) that state.
	private var _choices: [AppLanguage] {
		_current == .system ? [.english, .arabic, .system] : [.english, .arabic]
	}

	var body: some View {
		NBList(String.localized("Language")) {
			Section {
				ForEach(_choices, id: \.rawValue) { language in
					Button {
						guard language != _current else { return }
						language.apply()
					} label: {
						HStack {
							Text(verbatim: language.nativeName)
								.foregroundStyle(.primary)
							Spacer()
							if language == _current {
								Image(systemName: "checkmark")
									.fontWeight(.semibold)
									.foregroundStyle(Color.accentColor)
							}
						}
						.contentShape(Rectangle())
					}
					.accessibilityAddTraits(language == _current ? [.isSelected] : [])
				}
			} footer: {
				Text(verbatim: .localized("WasmSign switches right away and refreshes the screen, so you will land back on the Settings list. Arabic is Egyptian dialect, right-to-left."))
			}
		}
	}
}
