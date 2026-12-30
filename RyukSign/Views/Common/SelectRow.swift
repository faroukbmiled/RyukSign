//
//  SelectRow.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct SelectRow<Content: View>: View {
	let isSelected: Bool
	let toggle: () -> Void
	@ViewBuilder let content: Content

	var body: some View {
		Button(action: toggle) {
			HStack {
				content
				Spacer(minLength: 0)
				Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
					.font(.title3)
					.foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}
