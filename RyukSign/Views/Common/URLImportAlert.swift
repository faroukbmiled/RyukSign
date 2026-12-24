//
//  URLImportAlert.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

extension View {
	func urlImportAlert(isPresented: Binding<Bool>) -> some View {
		modifier(URLImportAlert(isPresented: isPresented))
	}
}

private struct URLImportAlert: ViewModifier {
	@Binding var isPresented: Bool
	@State private var _address = ""

	func body(content: Content) -> some View {
		content
			.alert(.localized("Import from URL"), isPresented: $isPresented) {
				TextField(.localized("URL"), text: $_address)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button(.localized("Cancel"), role: .cancel) { _address = "" }
				Button(.localized("Download"), action: _download)
			}
	}

	private func _download() {
		defer { _address = "" }
		guard let url = URL(string: _address.trimmingCharacters(in: .whitespacesAndNewlines)), url.host != nil else {
			return Toast.error(.localized("Invalid URL"))
		}
		DownloadManager.shared.startDownload(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
	}
}
