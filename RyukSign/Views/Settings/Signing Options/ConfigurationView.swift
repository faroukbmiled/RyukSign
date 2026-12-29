//
//  SigningOptionsView.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct ConfigurationView: View {
	@StateObject private var _optionsManager = OptionsManager.shared
	@ObservedObject private var _presets = SigningPresetManager.shared
	@AppStorage("RyukSign.autoShowSigningLogs") private var _autoShowLogs: Bool = false
	@AppStorage(Storage.libraryIdentifiersKey) private var _libraryIdentifiers: Bool = true
	@State var isRandomAlertPresenting = false
	@State var randomString = ""
	
	// MARK: Body
    var body: some View {
		NBList(String.localized("Signing Options")) {
            Section {
                NavigationLink(destination: SigningPresetsView()) {
                    Label(String.localized("Presets"), systemImage: "square.stack")
                }
                .settingsAnchor(String.localized("Presets"))
                .badge(_presets.presets.count)
            } footer: {
                Text(verbatim: .localized("Save signing settings and reuse them when signing."))
            }
            Section {
                NavigationLink(destination: ConfigurationDictView(
                    title: .localized("Display Names"),
                        keyKind: .displayName,
                        dataDict: $_optionsManager.options.displayNames
                    )
                ) {
                    Label(String.localized("Display Names"), systemImage: "character.cursor.ibeam")
                }
                .settingsAnchor(String.localized("Display Names"))
                NavigationLink(destination: ConfigurationDictView(
                        title: .localized("Identifiers"),
                        keyKind: .identifier,
                        dataDict: $_optionsManager.options.identifiers
                    )
                ) {
                    Label(String.localized("Identifiers"), systemImage: "person.text.rectangle")
                }
                .settingsAnchor(String.localized("Identifiers"))
            }footer: {
                Text(verbatim: .localized("This allows you to set rules for automatically replacing the Bundle ID/Display Name when signing an app."))
            }
            Section {
                Toggle(String.localized("Library Identifiers"), systemImage: "books.vertical", isOn: $_libraryIdentifiers)
                    .settingsAnchor(String.localized("Library Identifiers"))
            } footer: {
                Text(verbatim: .localized("Suggest bundle IDs from other copies of the same app."))
            }
            Section {
                Toggle(String.localized("Show Logs While Signing"), systemImage: "text.alignleft", isOn: $_autoShowLogs)
                    .settingsAnchor(String.localized("Show Logs While Signing"))
            } footer: {
                Text(verbatim: .localized("Automatically open a live log console when signing starts. You can also open it from the Show Logs button while a sign is running."))
            }
            SigningOptionsView(options: $_optionsManager.options)
		}
		.dismissableKeyboard()
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				SigningPresetsMenu(options: _optionsManager.options) { preset in
					_optionsManager.options = _optionsManager.options.applyingShared(preset)
				}
			}
			NBToolbarMenu(
				String.localized("PPQ Protection"),
				systemImage: "character.textbox",
				style: .icon,
				placement: .topBarTrailing
			) {
				_randomMenuItem()
			}
		}
		.alert(_optionsManager.options.ppqString, isPresented: $isRandomAlertPresenting) {
			_randomMenuAlert()
		}
		.onChange(of: _optionsManager.options) { _ in
			_optionsManager.saveOptions()
		}
    }
}

// MARK: - Extension: View
extension ConfigurationView {
	@ViewBuilder
	private func _randomMenuItem() -> some View {
		Section(_optionsManager.options.ppqString) {
			Button(String.localized("Change")) {
				isRandomAlertPresenting = true
			}
			Button(String.localized("Copy")) {
				UIPasteboard.general.string = _optionsManager.options.ppqString
			}
		}
	}
	
	@ViewBuilder
	private func _randomMenuAlert() -> some View {
		TextField(String.localized("String"), text: $randomString)
		Button(String.localized("Save")) {
			if !randomString.isEmpty {
				_optionsManager.options.ppqString = randomString
			}
		}
		
		Button(String.localized("Cancel"), role: .cancel) {}
	}
}
