//
//  FilterChip.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct FilterChip<Content: View>: View {
	let isSelected: Bool
	@ViewBuilder let content: Content

	var body: some View {
		HStack(spacing: 6) { content }
			.font(.subheadline.weight(.semibold))
			.foregroundStyle(isSelected ? .white : .primary)
			.padding(.horizontal, 14)
			.frame(height: 34)
			.background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(.secondarySystemFill)), in: Capsule())
			.contentShape(Capsule())
			.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

struct FilterBar<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) { content }
				.buttonStyle(.plain)
				.padding(.horizontal, 16)
				.padding(.vertical, 8)
		}
	}
}
