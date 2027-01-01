//
//  AlwaysRemoveView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct AlwaysRemoveView: View {
	@Binding var names: [String]

	@State private var _isAdding = false
	@State private var _name = ""

	var body: some View {
		List {
			ForEach(names, id: \.self) { name in
				Text(verbatim: name)
			}
			.onDelete { names.remove(atOffsets: $0) }
		}
		.onChange(of: names) { _ in OptionsManager.shared.saveOptions() }
		.navigationTitle(.localized("Always Remove"))
		.navigationBarTitleDisplayMode(.inline)
		.overlay {
			if names.isEmpty {
				NBContentUnavailable(
					.localized("Nothing to Remove"),
					systemImage: "minus.circle",
					description: .localized("Files you add here are left out of every app you sign. You can also hold one while signing.")
				)
			}
		}
		.toolbar {
			NBToolbarButton(.localized("Add"), systemImage: "plus", style: .icon, placement: .topBarTrailing) {
				_name = ""
				_isAdding = true
			}
		}
		.alert(.localized("Always Remove"), isPresented: $_isAdding) {
			TextField(text: $_name) { Text(verbatim: "Example.dylib") }
				.autocorrectionDisabled()
				.textInputAutocapitalization(.never)
			Button(.localized("Add"), action: _add)
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Name of a dylib, framework or extension (.appex). Use * for any text, so Mod*.dylib matches Mod1.dylib and ModMenu.dylib."))
		}
	}

	private func _add() {
		var name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty else { return }
		if !name.hasSuffix("*"), (name as NSString).pathExtension.isEmpty { name += ".dylib" }
		if !names.contains(name) { names.append(name) }
	}
}
