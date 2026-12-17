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
	@State private var _loaded = false
	@State private var _error: String?

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if _loaded {
					TextEditor(text: $_text)
						.font(.system(.footnote, design: .monospaced))
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
						.padding(.horizontal, 8)
						.dismissableKeyboard()
				} else {
					NBContentUnavailable(
						_error == nil ? .localized("Loading") : .localized("Can't Open"),
						systemImage: _error == nil ? "hourglass" : "exclamationmark.triangle",
						description: _error ?? ""
					)
				}
			}
			.navigationTitle(url.lastPathComponent)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) { _save() }
						.fontWeight(.semibold)
						.disabled(!_loaded)
				}
			}
		}
		.task { _load() }
	}

	private func _load() {
		do {
			let data = try Data(contentsOf: url)
			guard let text = String(data: data, encoding: .utf8) else {
				_error = .localized("This file isn't UTF-8 text.")
				return
			}
			_text = text
			_loaded = true
		} catch {
			_error = error.localizedDescription
		}
	}

	private func _save() {
		do {
			try Data(_text.utf8).write(to: url, options: .atomic)
			Toast.success(.localized("Saved %@", arguments: url.lastPathComponent))
			dismiss()
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}
