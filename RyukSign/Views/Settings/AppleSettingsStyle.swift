//
//  AppleSettingsStyle.swift
//  WasmSign
//
//  Settings rows the modern Apple way: every row leads with a
//  small rounded-square tile holding a cute, simple outline
//  SF Symbol in its system colour over a soft tint of the
//  same colour — harmonious with the page in both modes
//  (pale tint + saturated symbol in light mode, deeper tint
//  + the same symbol in dark), inset-grouped rows, and an
//  Apple ID style profile header. Symbols are Apple's own
//  SF Symbols, outline variants only.
//

import SwiftUI

/// Modern Settings icon tile: 30×30 squircle, soft tint of
/// the row colour behind an outline SF Symbol drawn in that
/// colour. Tint depth and hairline follow `colorScheme` so
/// the tile harmonises with light and dark pages alike —
/// no solid saturated slab, no white filled glyph.
/// Callers may still pass a `.fill` name (older rows across
/// Settings sub-pages do); the tile normalises it to the
/// outline variant, which exists for the symbols used here.
struct SettingsIconTile: View {
	let systemImage: String
	var color: Color
	@Environment(\.colorScheme) private var _colorScheme

	private var _outlineImage: String {
		systemImage.hasSuffix(".fill")
			? String(systemImage.dropLast(".fill".count))
			: systemImage
	}

	var body: some View {
		let dark = _colorScheme == .dark
		RoundedRectangle(cornerRadius: 9, style: .continuous)
			.fill(color.opacity(dark ? 0.24 : 0.14))
			.frame(width: 30, height: 30)
			.overlay {
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.strokeBorder(color.opacity(dark ? 0.38 : 0.24), lineWidth: 0.7)
			}
			.overlay {
				Image(systemName: _outlineImage)
					.font(.wasm(size: 15, weight: .semibold))
					.foregroundStyle(color)
			}
			.accessibilityHidden(true)
	}
}

/// Apple Settings row label: icon tile + title, optional subtitle.
struct SettingsLabel: View {
	let title: String
	let systemImage: String
	var color: Color
	var subtitle: String?

	init(_ title: String, systemImage: String, color: Color, subtitle: String? = nil) {
		self.title = title
		self.systemImage = systemImage
		self.color = color
		self.subtitle = subtitle
	}

	var body: some View {
		HStack(spacing: 12) {
			SettingsIconTile(systemImage: systemImage, color: color)
			if let subtitle {
				VStack(alignment: .leading, spacing: 1) {
					Text(title)
						.foregroundStyle(.primary)
					Text(subtitle)
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
				}
			} else {
				Text(title)
					.foregroundStyle(.primary)
			}
		}
	}
}

extension Color {
	/// Stable Apple-system colour for a settings symbol, so rows
	/// built from a bare symbol name (RowLabel/RowButton) still get
	/// the right tile colour everywhere in Settings.
	static func settingsTile(for systemImage: String) -> Color {
		switch systemImage {
		case "bell", "bell.fill", "bell.badge", "bell.badge.fill",
			 "trash", "trash.fill", "xmark.octagon.fill":
			return .red
		case "paintbrush", "paintbrush.fill", "paintpalette.fill",
			 "signature", "wand.and.stars":
			return .purple
		case "globe", "arrow.down.circle", "arrow.down.circle.fill",
			 "arrow.down.app", "folder", "folder.fill", "house", "house.fill",
			 "paperplane", "paperplane.fill", "person.crop.circle",
			 "person.crop.circle.fill", "person", "person.fill":
			return .blue
		case "checkmark.seal", "checkmark.seal.fill", "checkmark.circle.fill",
			 "clock.arrow.circlepath", "arrow.up.circle.fill":
			return .green
		case "hand.raised", "hand.raised.fill", "archivebox", "archivebox.fill",
			 "wrench.and.screwdriver", "wrench.and.screwdriver.fill",
			 "exclamationmark.triangle", "exclamationmark.triangle.fill":
			return .orange
		case "square.stack.3d.up", "square.stack.3d.up.fill",
			 "externaldrive.badge.wifi", "wifi":
			return .teal
		case "app.fill", "app.badge", "square.grid.2x2", "square.grid.2x2.fill":
			return .pink
		case "clock", "clock.fill", "moon.fill", "slider.horizontal.3":
			return .indigo
		case "key", "key.fill", "lock", "lock.fill", "lock.open":
			// Warm orange, not yellow: a yellow outline
			// glyph washes out on its own pale tint.
			return .orange
		default:
			return .gray
		}
	}
}
