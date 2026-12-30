//
//  FileCompressView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct FileCompressView: View {
	@Environment(\.dismiss) private var _dismiss

	let onCompress: (FileCompression) -> Void

	@State private var _request: FileCompression
	@State private var _usesPassword = false

	/// Zip only reads plain passwords back
	private var _isPasswordValid: Bool { !_usesPassword || !_request.password.isEmpty && _request.password.allSatisfy(\.isASCII) }

	init(entries: [StorageEntry], onCompress: @escaping (FileCompression) -> Void) {
		self.onCompress = onCompress
		let name = entries.count == 1 ? entries[0].name : String.localized("Archive")
		__request = State(initialValue: FileCompression(urls: entries.map(\.url), name: name))
	}

	var body: some View {
		NBNavigationView(String.localized("Compress"), displayMode: .inline) {
			Form {
				Section {
					LabeledContent(String.localized("Name")) {
						TextField(String.localized("Name"), text: $_request.name)
							.multilineTextAlignment(.trailing)
							.autocorrectionDisabled()
					}
				} footer: {
					Text(verbatim: .localized("%lld items", arguments: _request.urls.count))
				}

				Section {
					Picker(String.localized("Compression"), selection: $_request.level) {
						ForEach(FileCompression.Level.allCases, id: \.self) { level in
							Text(level.title).tag(level)
						}
					}
					.pickerStyle(.segmented)
				} header: {
					Text(verbatim: .localized("Compression"))
				}

				Section {
					Toggle(String.localized("Password"), isOn: $_usesPassword.animation())
					if _usesPassword {
						SecureField(String.localized("Password"), text: $_request.password)
					}
				} footer: {
					if !_request.password.allSatisfy(\.isASCII) {
						Text(verbatim: .localized("Use only English letters, numbers and symbols."))
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				NBToolbarButton(
					String.localized("Compress"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: _request.name.trimmingCharacters(in: .whitespaces).isEmpty || !_isPasswordValid
				) {
					var request = _request
					if !_usesPassword { request.password = "" }
					_dismiss()
					onCompress(request)
				}
			}
		}
		.adaptiveSheetSizing(phone: [.medium, .large])
	}
}
