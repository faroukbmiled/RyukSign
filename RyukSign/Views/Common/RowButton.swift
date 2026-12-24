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
						.font(accessory == nil ? .body : .footnote)
						.foregroundColor(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				if let accessory {
					Image(systemName: accessory)
						.font(.footnote)
				}
			}
		}
	}
}

struct RowLabel: View {
	let title: String
	let systemImage: String

	var body: some View {
		Label {
			Text(title).foregroundColor(.primary)
		} icon: {
			Image(systemName: systemImage)
		}
	}
}
