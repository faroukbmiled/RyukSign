//
//  CertificatesAddView.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers

// MARK: - View
struct CertificatesAddView: View {
	@Environment(\.dismiss) private var dismiss
	
	@State private var _p12URL: URL? = nil
	@State private var _provisionURL: URL? = nil
	@State private var _p12Password: String = ""
	@State private var _certificateName: String = ""
	
	
	var saveButtonDisabled: Bool {
		_p12URL == nil || _provisionURL == nil
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(String.localized("New Certificate"), displayMode: .inline) {
			Form {
				NBSection(String.localized("Files")) {
					_importButton(String.localized("Import Certificate File"), file: _p12URL) {
						DocumentPicker.open([.p12], folder: .certificates) { urls in
							_p12URL = urls.first
						}
					}
					_importButton(String.localized("Import Provisioning File"), file: _provisionURL) {
						DocumentPicker.open([.mobileProvision], folder: .certificates) { urls in
							_provisionURL = urls.first
						}
					}
				}
				NBSection(String.localized("Password")) {
					SecureField(String.localized("Enter Password"), text: $_p12Password)
				} footer: {
					Text(verbatim: .localized("Enter the password associated with the private key. Leave it blank if theres no password required."))
				}
				
				Section {
					TextField(String.localized("Nickname (Optional)"), text: $_certificateName)
				}
			}
			.dismissableKeyboard()
			.toolbar {
				NBToolbarButton(role: .cancel)
				
				NBToolbarButton(
					String.localized("Save"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: saveButtonDisabled
				) {
					_saveCertificate()
				}
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesAddView {
	@ViewBuilder
	private func _importButton(
		_ title: String,
		file: URL?,
		action: @escaping () -> Void
	) -> some View {
		Button(title) {
			action()
		}
		.foregroundColor(file == nil ? .accentColor : .disabled())
		.disabled(file != nil)
		.animation(.easeInOut(duration: 0.3), value: file != nil)
	}
}

// MARK: - Extension: View (import)
extension CertificatesAddView {
	private func _saveCertificate() {
		guard
			let p12URL = _p12URL,
			let provisionURL = _provisionURL,
			FR.checkPasswordForCertificate(for: p12URL, with: _p12Password, using: provisionURL)
		else {
			Toast.error(String.localized("Please check the password and try again."), duration: .sticky)
			return
		}

		FR.handleCertificateFiles(
			p12URL: p12URL,
			provisionURL: provisionURL,
			p12Password: _p12Password,
			certificateName: _certificateName
		) { error in
			if let error {
				Toast.error(error.localizedDescription, duration: .sticky)
			} else {
				Toast.success(String.localized("Certificate added"), systemImage: "checkmark.seal.fill")
				dismiss()
			}
		}
	}
}

