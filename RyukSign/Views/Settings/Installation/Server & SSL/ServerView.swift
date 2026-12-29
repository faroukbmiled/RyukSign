//
//  ServerView.swift
//  RyukSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct ServerView: View {
	@Environment(\.scenePhase) private var _scenePhase
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = false
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0
	@AppStorage(LocalCertificate.enabledKey) private var _useLocalCertificate: Bool = false
	@AppStorage(AppInstaller.detectsRejectionKey) private var _detectsRejection: Bool = true
	@State private var _isTrusted = false
	private let _serverMethods: [String] = [.localized("Fully Local"), .localized("Semi Local")]
	
	// MARK: Body
	var body: some View {
		Group {
			Section {
				Picker(String.localized("Server Type"), systemImage: "server.rack", selection: $_serverMethod) {
					ForEach(_serverMethods.indices, id: \.description) { index in
						Text(_serverMethods[index]).tag(index)
					}
				}
				if _serverMethod == 1 {
					Toggle(String.localized("Only use localhost address"), systemImage: "lifepreserver", isOn: $_ipFix)
				}
			}
			
			if _serverMethod == 0 {
				_certificateSection
			}

			Section {
				Toggle(String.localized("Detect Failed Installs"), systemImage: "exclamationmark.shield", isOn: $_detectsRejection)
			} footer: {
				Text(verbatim: .localized("Shows an error when iOS rejects an app, like an update signed with a different certificate. Turn it off if installs that worked show as failed."))
			}
		}
		.task(id: _useLocalCertificate) { _refreshTrust() }
		.onChange(of: _scenePhase) { phase in
			if phase == .active { _refreshTrust() }
		}
	}
}

// MARK: - View extension
private extension ServerView {
	var _usesLocalCertificate: Bool { _useLocalCertificate || !InstallService.isAvailable }

	var _certificateSection: some View {
		Section {
			if InstallService.isAvailable {
				Picker(String.localized("Certificate"), systemImage: "lock.shield", selection: $_useLocalCertificate) {
					Text(verbatim: "WasmSign").tag(false)
					Text(verbatim: .localized("On Device")).tag(true)
				}
			}

			if _usesLocalCertificate {
				LabeledContent(String.localized("Status")) {
					Text(verbatim: _isTrusted ? String.localized("Trusted") : String.localized("Not Trusted"))
						.foregroundStyle(_isTrusted ? .green : .orange)
				}
				Button(String.localized("Install Profile"), systemImage: "arrow.down.doc") {
					do {
						try LocalCertificateProfileServer.open()
					} catch {
						UIAlertController.showAlertWithOk(title: .localized("Certificate"), message: error.localizedDescription)
					}
				}
			} else {
				Button(String.localized("Update SSL Certificates"), systemImage: "arrow.down.doc") {
					Task {
						let success = await InstallService.refresh()
						if success { UINotificationFeedbackGenerator().notificationOccurred(.success) }
						UIAlertController.showAlertWithOk(
							title: .localized("SSL Certificates"),
							message: success
								? String.localized("Certificates updated successfully.")
								: String.localized("Failed to download, check your internet connection and try again.")
						)
					}
				}
			}
		} footer: {
			if _usesLocalCertificate {
				Text(verbatim: .localized("After installing the profile, turn on full trust for it in Settings › General › About › Certificate Trust Settings."))
			}
		}
	}

	func _refreshTrust() {
		guard _usesLocalCertificate else { return }
		try? LocalCertificate.prepare()
		_isTrusted = LocalCertificate.isTrusted
	}
}
