//
//  RowButton.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Buttons in lists tint all their text, here only the icon keeps the theme color
struct RowButton: View {
	let title: String
	let systemImage: String
	var value: String?
	var accessory: String?
	let action: () -> Void

	init(_ title: String, systemImage: String, value: String? = nil, accessory: String? = nil, action: @escaping () -> Void) {
		self.title = title
		self.systemImage = systemImage
		self.value = value
		self.accessory = accessory
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			HStack {
				RowLabel(title: title, systemImage: systemImage)
				if value != nil || accessory != nil { Spacer() }
				if let value {
					Text(value)
						.font(.wasm(accessory == nil ? .body : .footnote))
						.foregroundColor(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				if let accessory {
					Image(systemName: accessory)
						.font(.wasm(.footnote))
				}
			}
		}
	}
}

/// Apple Settings style row: coloured tile with a white SF
/// Symbol, then the title (see SettingsIconTile).
struct RowLabel: View {
	let title: String
	let systemImage: String
	var color: Color?

	var body: some View {
		SettingsLabel(
			title,
			systemImage: systemImage,
			color: color ?? .settingsTile(for: systemImage)
		)
	}
}
