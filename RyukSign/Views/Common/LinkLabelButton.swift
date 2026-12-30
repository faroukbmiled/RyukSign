//
//  LinkLabelButton.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Small link inside a row that has its own tap
struct LinkLabelButton: View {
	private let _title: String
	private let _isProminent: Bool
	private let _action: () -> Void

	init(_ title: String, isProminent: Bool = true, action: @escaping () -> Void) {
		_title = title
		_isProminent = isProminent
		_action = action
	}

	var body: some View {
		Button(action: _action) {
			HStack(spacing: 3) {
				Text(_title)
					.lineLimit(1)
				Image(systemName: "chevron.right")
					.font(.caption2.weight(.semibold))
			}
			.font(.footnote.weight(_isProminent ? .semibold : .regular))
			.foregroundStyle(_isProminent ? Color.accentColor : Color.secondary)
			.padding(.vertical, 3)
			.contentShape(Rectangle())
		}
		.buttonStyle(.borderless)
	}
}
