//
//  AppMetaChip.swift
//  RyukSign
//
//  Option C app-row chips, kept deliberately cheap to render:
//  one Text on a flat colour fill. No material, glass, border,
//  shadow or blur per chip — those force offscreen passes for
//  every visible row and are what made chip rows feel heavy
//  while scrolling on iPhone 12. Equatable so SwiftUI can skip
//  re-rendering a chip whose text/style did not change.
//

import SwiftUI

struct AppMetaChip: View, Equatable {
	enum Style: Equatable {
		/// Version / size / date / category.
		case plain
		/// Certificate state, tinted by health colour.
		case tinted(Color)
	}

	let text: String
	var style: Style = .plain
	/// Over the Home hero colour field: white ink on a
	/// dark wash instead of secondary grey (unreadable
	/// on the saturated gradient in light mode).
	var onDark: Bool = false

	private var _foreground: Color {
		switch style {
		case .plain: onDark ? .white.opacity(0.85) : .secondary
		// Tinted = certificate state: coloured text on a
		// whisper of the same colour, not a solid block —
		// same quiet status language as the clean rows.
		case .tinted(let color): color
		}
	}

	private var _fill: Color {
		switch style {
		case .plain: onDark ? Color.black.opacity(0.28) : Color(.quaternarySystemFill)
		case .tinted(let color): color.opacity(0.14)
		}
	}

	var body: some View {
		Text(text)
			.font(.wasm(.caption2).weight(style == .plain ? .medium : .semibold))
			.foregroundStyle(_foreground)
			.lineLimit(1)
			.minimumScaleFactor(0.7)
			.truncationMode(.tail)
			.padding(.horizontal, 6)
			.frame(height: 18)
			.background(_fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
	}
}
