//
//  AppleSettingsStyle.swift
//  WasmSign
//
//  Settings redesigned the Apple way (iOS Settings): every row
//  leads with a 29pt rounded-square tile in a system colour with
//  a white SF Symbol on it, inset-grouped rows, and an Apple ID
//  style profile header. Symbols are Apple's own SF Symbols.
//

import SwiftUI

/// The coloured rounded-square icon tile from iOS Settings:
/// 29×29, ~7pt continuous corners, white semibold SF Symbol.
struct SettingsIconTile: View {
	let systemImage: String
	var color: Color

	var body: some View {
		RoundedRectangle(cornerRadius: 7, style: .continuous)
			.fill(
				LinearGradient(
					colors: [color.opacity(0.85), color],
					startPoint: .top,
					endPoint: .bottom
				)
			)
			.frame(width: 29, height: 29)
			.overlay {
				Image(systemName: systemImage)
					.font(.wasm(size: 15, weight: .semibold))
					.foregroundStyle(.white)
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
			return .yellow
		default:
			return .gray
		}
	}
}
