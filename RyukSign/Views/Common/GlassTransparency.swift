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
//  the native tab bar setup, so committing the slider
//  restyles the tab bar, glass buttons and glass
//  containers everywhere, with no per-screen wiring.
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
		surfaceFrost(clarity)
	}

	/// Continuous page-coloured frost laid under the real
	/// glass on every surface. This is what makes the
	/// slider real across its whole travel: iOS 26
	/// `.clear` Liquid Glass is constant, and the tone
	/// wash is only 5-8%, so above the old 0.34 switch
	/// nothing visibly moved. Strong range (2026-12-31,
	/// Chroma-style clear tab bar): frost runs from 0.92
	/// at Frosted (near-opaque) to exactly 0 at Clear
	/// (only the system's clear glass + rim remains),
	/// normalised through the shipped default look
	/// (~0.13 at 0.72) so the default does not move, with
	/// a steeper-than-linear run on both sides so every
	/// part of the travel visibly changes the glass. A
	/// plain fill, so it costs no blur pass.
	static func surfaceFrost(_ clarity: Double) -> Double {
		let clarity = clamp(clarity)
		let atDefault = 0.13
		if clarity >= defaultClarity {
			let t = (1 - clarity) / (1 - defaultClarity)
			return atDefault * pow(t, 0.8)
		}
		let t = (defaultClarity - clarity) / defaultClarity
		return atDefault + (0.92 - atDefault) * pow(t, 1.2)
	}

	/// Posted by the slider on every drag tick with the
	/// draft clarity as an NSNumber, so the native tab
	/// bar restyles live under the thumb (Chroma-style
	/// control) without writing AppStorage per tick,
	/// which invalidated the whole tree and hung.
	static let draftNotification = Notification.Name("wasm.glassClarityDraft")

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
///
/// Light by design: dragging only moves a local `@State`
/// draft, which the preview reads directly, so the preview
/// tracks the thumb instantly while nothing else in the app
/// is touched. The stored value (and with it the root
/// `glassClarity` environment every glass helper reads, and
/// the UserDefaults change the native tab bar restyles on)
/// is written once, when the finger lifts — writing
/// `@AppStorage` on every tick invalidated the whole view
/// tree and restyled the native bar per tick, which is
/// what made this slider feel heavy.
struct GlassTransparencySlider: View {
	@AppStorage(GlassTransparency.key)
	private var _stored = GlassTransparency.defaultClarity

	/// In-flight drag value; nil when not dragging.
	@State private var _draft: Double?

	private var _clarity: Double { _draft ?? _stored }

	private var _binding: Binding<Double> {
		Binding(
			get: { _clarity },
			set: {
				let value = GlassTransparency.clamp($0)
				_draft = value
				// Live tab bar only: a plain notification the
				// bar's setup view listens for. No AppStorage
				// write per tick, so no tree invalidation.
				NotificationCenter.default.post(
					name: GlassTransparency.draftNotification,
					object: NSNumber(value: value)
				)
			}
		)
	}

	private func _commit() {
		guard let draft = _draft else { return }
		_draft = nil
		if abs(draft - _stored) > 0.0001 {
			_stored = draft
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 8) {
				Label(String.localized("Glass Transparency"), systemImage: "circle.lefthalf.filled")
				NewTag(setting: "glass.transparency")
				Spacer()
				if abs(_clarity - GlassTransparency.defaultClarity) > 0.01 {
					Button {
						// One stored write, no animation: animating
						// the stored value would re-invalidate the
						// whole tree on every animation frame.
						_draft = nil
						_stored = GlassTransparency.defaultClarity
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

			_preview(clarity: _clarity)

			HStack(spacing: 10) {
				Text(verbatim: .localized("Frosted"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
				Slider(value: _binding, in: 0...1, onEditingChanged: { editing in
					if !editing { _commit() }
				})
				.accessibilityLabel(String.localized("Glass Transparency"))
				.accessibilityValue("\(Int((_clarity * 100).rounded()))%")
				Text(verbatim: .localized("Clear"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 4)
		// Leaving the page mid-drag still lands the value
		// the preview was showing.
		.onDisappear { _commit() }
	}

	/// The preview reads the local draft value directly and
	/// paints its own frost tint from it: the shared glass
	/// helpers alone barely move across most of the range
	/// (a 5-8% wash, and `.clear` Liquid Glass is constant
	/// above 0.34), so the change read as dead. The tint
	/// below runs continuously from near-opaque page colour
	/// at Frosted to nothing at Clear, over the real glass
	/// helpers (kept, fed the same local value through the
	/// environment, scoped to this preview only). No
	/// animation on the value: the preview must sit exactly
	/// where the thumb is, every tick.
	private func _preview(clarity: Double) -> some View {
		let tint = Color(.systemBackground).opacity(GlassTransparency.surfaceFrost(clarity))
		return ZStack {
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
				.background(
					RoundedRectangle(cornerRadius: 26, style: .continuous)
						.fill(tint)
				)
				.wasmGlassSurface(corner: 26)

				Image(systemName: "magnifyingglass")
					.font(.wasm(size: 17, weight: .semibold))
					.frame(width: 52, height: 52)
					.background(Circle().fill(tint))
					.modifier(ClearGlassCircle(interactive: false))

				Text(verbatim: .localized("GET"))
					.font(.wasm(.headline).bold())
					.padding(.horizontal, 14)
					.frame(height: 38)
					.background(
						RoundedRectangle(cornerRadius: 19, style: .continuous)
							.fill(tint)
					)
					.wasmGlassButton(corner: 19)
			}
			.padding(.horizontal, 12)
		}
		.frame(height: 84)
		.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
		// Local value, scoped to the preview subtree only:
		// dragging restyles these three shapes and nothing
		// else in the app until the value is committed.
		.environment(\.glassClarity, clarity)
		.accessibilityHidden(true)
	}
}
