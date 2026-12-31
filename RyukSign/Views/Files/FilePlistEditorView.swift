//
//  FilePlistEditorView.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import SwiftUI
import NimbleViews
import NimbleExtensions

// MARK: - View
struct FilePlistEditorView: View {
	@Environment(\.dismiss) private var dismiss

	let url: URL

	@State private var _dictionary: [String: Any]?
	@State private var _isDirty = false
	@State private var _format: PropertyListSerialization.PropertyListFormat = .xml
	@State private var _error: String?

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if let dictionary = _dictionary {
					PlistNodeView(title: url.lastPathComponent, value: dictionary) { value in
						guard let updated = value as? [String: Any] else { return }
						_dictionary = updated
						_isDirty = true
					}
				} else {
					NBContentUnavailable(String.localized("Can't Open"), systemImage: "exclamationmark.triangle", description: _error ?? "")
						.opacity(_error == nil ? 0 : 1)
				}
			}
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

	// Read + parse off main, same reason as the text editor.
	private func _load() async {
		final class Box: @unchecked Sendable {
			var dictionary: [String: Any]?
			var format = PropertyListSerialization.PropertyListFormat.xml
			var error: String?
		}
		let url = url
		let box = await Task.detached(priority: .userInitiated) { () -> Box in
			let box = Box()
			do {
				let data = try Data(contentsOf: url)
				var format = PropertyListSerialization.PropertyListFormat.xml
				let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
				guard let dictionary = parsed as? [String: Any] else {
					box.error = .localized("Only property lists with a dictionary at the top can be edited here.")
					return box
				}
				box.format = format == .openStep ? .xml : format
				box.dictionary = dictionary
			} catch {
				box.error = error.localizedDescription
			}
			return box
		}.value
		if let dictionary = box.dictionary {
			_format = box.format
			_dictionary = dictionary
		} else {
			_error = box.error
		}
	}

	private func _save() {
		guard let dictionary = _dictionary else { return }
		do {
			let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: _format, options: 0)
			try data.write(to: url, options: .atomic)
			Toast.success(String.localized("Saved %@", arguments: url.lastPathComponent))
			dismiss()
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}
