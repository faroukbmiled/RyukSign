//
//  FileTextEditorView.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import SwiftUI
import NimbleViews
import NimbleExtensions

// MARK: - View
struct FileTextEditorView: View {
	@Environment(\.dismiss) private var dismiss

	let url: URL

	@State private var _text = ""
	@State private var _original: String?
	@State private var _error: String?

	private var _isDirty: Bool { _original.map { $0 != _text } ?? false }

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if _original != nil {
					TextEditor(text: $_text)
						.font(.system(.footnote, design: .monospaced))
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
						.padding(.horizontal, 8)
						.dismissableKeyboard()
				} else {
					NBContentUnavailable(String.localized("Can't Open"), systemImage: "exclamationmark.triangle", description: _error ?? "")
						.opacity(_error == nil ? 0 : 1)
				}
			}
			.navigationTitle(url.lastPathComponent)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					EditorCancelButton(isDirty: _isDirty)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(String.localized("Save")) { _save() }
						.fontWeight(.semibold)
						.disabled(!_isDirty)
				}
			}
		}
		.interactiveDismissDisabled(_isDirty)
		.task { await _load() }
	}

	// Read + decode off main: a multi-megabyte text file
	// froze the sheet on open.
	private func _load() async {
		let url = url
		let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
			do {
				let data = try Data(contentsOf: url)
				guard let text = String(data: data, encoding: .utf8) else {
					return .failure(NSError(domain: "FileTextEditor", code: 1, userInfo: [
						NSLocalizedDescriptionKey: String.localized("This file isn't UTF-8 text.")
					]))
				}
				return .success(text)
			} catch {
				return .failure(error)
			}
		}.value
		switch result {
		case .success(let text):
			_text = text
			_original = text
		case .failure(let error):
			_error = error.localizedDescription
		}
	}

	private func _save() {
		do {
			try Data(_text.utf8).write(to: url, options: .atomic)
			Toast.success(String.localized("Saved %@", arguments: url.lastPathComponent))
			dismiss()
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}
