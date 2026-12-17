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
/// Edits any plist on disk with the signing screens' own editors. A binary plist is written back
/// as binary — rewriting an app's `Info.plist` as XML is a quiet way to break the bundle.
struct FilePlistEditorView: View {
	@Environment(\.dismiss) private var dismiss

	let url: URL

	@State private var _dictionary: [String: Any]?
	@State private var _format: PropertyListSerialization.PropertyListFormat = .xml
	@State private var _error: String?

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if let dictionary = _dictionary {
					PlistNodeView(title: url.lastPathComponent, value: dictionary) { value in
						if let updated = value as? [String: Any] { _dictionary = updated }
					}
				} else {
					NBContentUnavailable(
						_error == nil ? .localized("Loading") : .localized("Can't Open"),
						systemImage: _error == nil ? "hourglass" : "exclamationmark.triangle",
						description: _error ?? ""
					)
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) { _save() }
						.fontWeight(.semibold)
						.disabled(_dictionary == nil)
				}
			}
		}
		.task { _load() }
	}

	private func _load() {
		do {
			let data = try Data(contentsOf: url)
			var format = PropertyListSerialization.PropertyListFormat.xml
			let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)

			guard let dictionary = parsed as? [String: Any] else {
				_error = .localized("Only property lists with a dictionary at the top can be edited here.")
				return
			}
			_format = format == .openStep ? .xml : format
			_dictionary = dictionary
		} catch {
			_error = error.localizedDescription
		}
	}

	private func _save() {
		guard let dictionary = _dictionary else { return }
		do {
			let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: _format, options: 0)
			try data.write(to: url, options: .atomic)
			Toast.success(.localized("Saved %@", arguments: url.lastPathComponent))
			dismiss()
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}
