//
//  GlassTransparency.swift
//  RyukSign
//
//  One central Liquid Glass clarity preference, like the
//  iPhone's own glass transparency slider: 0 is frosted /
//  tinted, 1 is fully clear (nearly fully transparent clear
//  Liquid Glass, rim only). Stored once in AppStorage,
//  injected into the environment at the root
//  (`wasmRootEnvironment`), and read by the shared glass
//  helpers (`WasmGlassButton`, `ClearGlassCircle`) and by
//  the native tab bar setup, so moving the slider restyles
//  the tab bar, glass buttons and glass containers live,
//  everywhere, with no per-screen wiring.
//

import SwiftUI
import UIKit

enum GlassTransparency {
	static let key = "wasm.glassClarity"

	/// The look the app shipped with before the slider
	/// existed: clear glass over a whisper of wash. Every
	/// scale below is normalised so the default clarity
	/// reproduces that look exactly.
	static let defaultClarity = 0.72

	static func clamp(_ value: Double) -> Double {
		min(max(value, 0), 1)
	}

	/// For UIKit surfaces (the native tab bar) that read the
	/// preference outside SwiftUI.
	static var stored: Double {
		guard let value = UserDefaults.standard.object(forKey: key) as? Double else {
			return defaultClarity
		}
		return clamp(value)
	}

	/// Multiplier for a tone's translucent wash: 1 at the
	/// default, 0 at fully clear, stronger towards frosted.
	static func washScale(_ clarity: Double) -> Double {
		let clarity = clamp(clarity)
		if clarity >= defaultClarity {
			return (1 - clarity) / (1 - defaultClarity)
		}
		return 1 + (defaultClarity - clarity) / defaultClarity * 1.6
	}

	/// Multiplier for the hairline rim. The rim never fully
	/// vanishes, so a fully clear button/bar still reads as
	/// a shape (the screenshot look), just barely.
	static func edgeScale(_ clarity: Double) -> Double {
		let clarity = clamp(clarity)
		if clarity >= defaultClarity {
			let t = (clarity - defaultClarity) / (1 - defaultClarity)
			return 1 - t * 0.7
		}
		return 1 + (defaultClarity - clarity) / defaultClarity * 0.5
	}

	/// Extra page-coloured frost under flat (non-blurring)
	/// glass surfaces, so the frosted end reads frosted
	/// without a backdrop-blur pass per scrolling row.
	static func frostOpacity(_ clarity: Double) -> Double {
		let clarity = clamp(clarity)
		guard clarity < defaultClarity else { return 0 }
		return (defaultClarity - clarity) / defaultClarity * 0.62
	}

	/// Material for the pre-iOS 26 fallback, and for how
	/// much blur sits under the wash. Nil at (near) fully
	/// clear: no material at all, just the rim.
	static func material(_ clarity: Double) -> Material? {
		switch clamp(clarity) {
		case ..<0.34: return .regularMaterial
		case ..<0.67: return .thinMaterial
		case ..<0.97: return .ultraThinMaterial
		default: return nil
		}
	}

	/// UIKit twin of `material(_:)` for the native tab bar
	/// on iOS versions without Liquid Glass.
	static func blurStyle(_ clarity: Double) -> UIBlurEffect.Style? {
		switch clamp(clarity) {
		case ..<0.34: return .systemMaterial
		case ..<0.67: return .systemThinMaterial
		case ..<0.97: return .systemUltraThinMaterial
		default: return nil
		}
	}
}

private struct GlassClarityKey: EnvironmentKey {
	static let defaultValue = GlassTransparency.defaultClarity
}

extension EnvironmentValues {
	/// Current glass clarity, 0 (frosted) to 1 (fully clear).
	var glassClarity: Double {
		get { self[GlassClarityKey.self] }
		set { self[GlassClarityKey.self] = GlassTransparency.clamp(newValue) }
	}
}

/// Reads the stored clarity once at the root and publishes
/// it through the environment; every glass helper below
/// updates live when the slider moves.
struct GlassClarityEnvironment: ViewModifier {
	@AppStorage(GlassTransparency.key)
	private var _clarity = GlassTransparency.defaultClarity

	func body(content: Content) -> some View {
		content.environment(\.glassClarity, _clarity)
	}
}

extension View {
	func glassClarityEnvironment() -> some View {
		modifier(GlassClarityEnvironment())
	}
}

/// The slider itself, shared by Appearance and Tab Bar
/// settings, with a live preview (mini tab bar + separate
/// circle + glass pill over colour, so the transparency
/// change is visible before leaving Settings).
struct GlassTransparencySlider: View {
	@AppStorage(GlassTransparency.key)
	private var _clarity = GlassTransparency.defaultClarity

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 8) {
				Label(String.localized("Glass Transparency"), systemImage: "circle.lefthalf.filled")
				NewTag(setting: "glass.transparency")
				Spacer()
				if abs(_clarity - GlassTransparency.defaultClarity) > 0.01 {
					Button {
						withAnimation(.easeOut(duration: 0.2)) {
							_clarity = GlassTransparency.defaultClarity
						}
					} label: {
						Image(systemName: "arrow.counterclockwise")
							.accessibilityLabel(String.localized("Reset"))
					}
					.buttonStyle(.plain)
					.foregroundStyle(.secondary)
				}
				Text(verbatim: "\(Int((_clarity * 100).rounded()))%")
					.foregroundStyle(.secondary)
					.monospacedDigit()
			}

			_preview

			HStack(spacing: 10) {
				Text(verbatim: .localized("Frosted"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
				Slider(value: $_clarity, in: 0...1)
					.accessibilityLabel(String.localized("Glass Transparency"))
					.accessibilityValue("\(Int((_clarity * 100).rounded()))%")
				Text(verbatim: .localized("Clear"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 4)
	}

	private var _preview: some View {
		ZStack {
			LinearGradient(
				colors: [.teal, .blue, .purple, .pink],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)
			HStack(spacing: 10) {
				HStack(spacing: 0) {
					ForEach(["house.fill", "square.stack.3d.up", "square.grid.2x2", "folder"], id: \.self) { icon in
						Image(systemName: icon)
							.font(.wasm(size: 17, weight: .semibold))
							.frame(maxWidth: .infinity)
					}
				}
				.padding(.horizontal, 8)
				.frame(height: 52)
				.wasmGlassSurface(corner: 26)

				Image(systemName: "magnifyingglass")
					.font(.wasm(size: 17, weight: .semibold))
					.frame(width: 52, height: 52)
					.modifier(ClearGlassCircle(interactive: false))

				Text(verbatim: .localized("GET"))
					.font(.wasm(.headline).bold())
					.padding(.horizontal, 14)
					.frame(height: 38)
					.wasmGlassButton(corner: 19)
			}
			.padding(.horizontal, 12)
		}
		.frame(height: 84)
		.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
		// Explicit, so the preview tracks the slider even in
		// a sheet whose root environment has not caught up.
		.environment(\.glassClarity, _clarity)
		.animation(.easeOut(duration: 0.15), value: _clarity)
		.accessibilityHidden(true)
	}
}
