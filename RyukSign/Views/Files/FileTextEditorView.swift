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
	@State private var _isFinding = false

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
						.findNavigator(isPresented: $_isFinding)
						.padding(.horizontal, 8)
						.dismissableKeyboard()
				} else {
					NBContentUnavailable(.localized("Can't Open"), systemImage: "exclamationmark.triangle", description: _error ?? "")
						.opacity(_error == nil ? 0 : 1)
				}
			}
			.navigationTitle(url.lastPathComponent)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					EditorCancelButton(isDirty: _isDirty)
				}
				ToolbarItemGroup(placement: .topBarTrailing) {
					if url.pathExtension.lowercased() == "json" {
						Button(.localized("Format"), systemImage: "curlybraces", action: _format)
					}
					Button(.localized("Find"), systemImage: "magnifyingglass") { _isFinding.toggle() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) { _save() }
						.fontWeight(.semibold)
						.disabled(!_isDirty)
				}
			}
		}
		.interactiveDismissDisabled(_isDirty)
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
			_original = text
		} catch {
			_error = error.localizedDescription
		}
	}

	private func _format() {
		do {
			_ = try JSONSerialization.jsonObject(with: Data(_text.utf8), options: .fragmentsAllowed)
			_text = JSONFormatter.format(_text)
		} catch {
			// The debug text has the line of the mistake
			Toast.error((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)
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
