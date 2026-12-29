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
		String.localized("Server"),
		String.localized("idevice")
	]
	
	// MARK: Body
    var body: some View {
		NBList(String.localized("Installation")) {
			Section {
				Picker(selection: $_installationMethod) {
					ForEach(_installationMethods.indices, id: \.description) { index in
						Text(verbatim: _installationMethods[index]).tag(index)
					}
				} label: {
					Label {
						HStack(spacing: 8) {
							Text(verbatim: String.localized("Installation Type"))
							NewTag(setting: "installation.fixedOptions")
						}
					} icon: {
						Image(systemName: "arrow.down.app")
					}
				}
				.settingsAnchor(String.localized("Installation Type"))
			} footer: {
				Text(verbatim: _installationMethod == 0
					? String.localized("Installs through a local server. Recommended for most people. Your choice never changes on its own.")
					: String.localized("Installs directly with a pairing file. Reliable, and needs no SSL certificate. Your choice never changes on its own."))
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
		.alert(String.localized("Advanced Installation Method"), isPresented: $_showMethodChangedAlert) {
			Button(String.localized("Switch Back"), role: .destructive) {
				_installationMethod = 0
			}
			Button(String.localized("OK"), role: .cancel) {}
		} message: {
			Text(verbatim: String.localized("IDevice needs a pairing file and more setup than Server."))
		}
		.animation(.default, value: _installationMethod)
    }
}
