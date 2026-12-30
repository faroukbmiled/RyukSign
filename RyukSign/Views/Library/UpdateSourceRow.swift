//
//  UpdateSourceRow.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NukeUI
import NimbleExtensions

struct UpdateSourceRow<Accessory: View>: View {
	let title: String
	let subtitle: String
	var iconURL: URL?
	let isSelected: Bool
	let action: () -> Void
	@ViewBuilder var accessory: Accessory

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
				.font(.title2)
				.foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.5))

			if let iconURL {
				LazyImage(url: iconURL) { state in
					(state.image ?? Image("App_Unknown")).appIconStyle(size: 40)
				}
			}

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.headline)
					.lineLimit(2)
				Text(subtitle)
					.font(.subheadline)
					.foregroundStyle(.secondary)
				accessory
			}
			Spacer(minLength: 0)
		}
		.contentShape(Rectangle())
		.onTapGesture {
			NBHaptic.selection()
			action()
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityAction(.default, action)
	}
}

extension UpdateSourceRow where Accessory == EmptyView {
	init(title: String, subtitle: String, iconURL: URL? = nil, isSelected: Bool, action: @escaping () -> Void) {
		self.init(title: title, subtitle: subtitle, iconURL: iconURL, isSelected: isSelected, action: action) { EmptyView() }
	}
}
