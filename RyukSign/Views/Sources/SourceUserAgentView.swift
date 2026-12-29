//
//  SourceUserAgentView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SourceUserAgentView: View {
	@Environment(\.dismiss) private var dismiss

	let source: AltSource

	@State private var _value: String?

	init(source: AltSource) {
		self.source = source
		__value = State(initialValue: source.identifier.flatMap { UserAgentSettings.shared.overrides[$0] })
	}

	var body: some View {
		NBNavigationView(source.name ?? String.localized("Unknown"), displayMode: .inline) {
			Form {
				UserAgentOverrideSections(value: $_value)
			}
			.toolbar {
				NBToolbarButton(role: .cancel)

				NBToolbarButton(
					String.localized("Save"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: _value.map { UserAgentSettings.validated($0) == nil } ?? false
				) {
					_save()
				}
			}
		}
	}

	private func _save() {
		if let id = source.identifier {
			let value = UserAgentSettings.validated(_value)
			if value != UserAgentSettings.shared.overrides[id] {
				UserAgentSettings.shared.setOverride(value, for: id)
				Task { await SourcesViewModel.shared.reload([source]) }
			}
		}
		dismiss()
	}
}
