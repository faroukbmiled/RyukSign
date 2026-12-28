//
//  InstallationView.swift
//  RyukSign
//
//  Created by samara on 3.06.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct InstallationView: View {
	@AppStorage("Feather.installationMethod") private var _installationMethod: Int = 0
	@State private var _showMethodChangedAlert = false

	private let _installationMethods: [String] = [
		.localized("Server"),
		.localized("idevice")
	]
	
	// MARK: Body
    var body: some View {
		NBList(.localized("Installation")) {
			Section {
				Picker(selection: $_installationMethod) {
					ForEach(_installationMethods.indices, id: \.description) { index in
						Text(_installationMethods[index]).tag(index)
					}
				} label: {
					Label {
						HStack(spacing: 8) {
							Text(.localized("Installation Type"))
							NewTag(setting: "installation.fixedOptions")
						}
					} icon: {
						Image(systemName: "arrow.down.app")
					}
				}
				.settingsAnchor(.localized("Installation Type"))
			} footer: {
				Text(_installationMethod == 0
					? .localized("Installs through a local server. Recommended for most people. Your choice never changes on its own.")
					: .localized("Installs directly with a pairing file. Reliable, and needs no SSL certificate. Your choice never changes on its own."))
			}
			
			if _installationMethod == 0 {
				ServerView()
			} else if _installationMethod == 1 {
				TunnelView()
			}
		}
		.onChange(of: _installationMethod) { newValue in
			guard newValue == 1 else { return }
			_showMethodChangedAlert = true
		}
		.alert(.localized("Advanced Installation Method"), isPresented: $_showMethodChangedAlert) {
			Button(.localized("Switch Back"), role: .destructive) {
				_installationMethod = 0
			}
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("IDevice needs a pairing file and more setup than Server."))
		}
		.animation(.default, value: _installationMethod)
    }
}
