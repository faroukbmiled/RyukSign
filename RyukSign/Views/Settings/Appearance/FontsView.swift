//
//  FontsView.swift
//  RyukSign
//
//  One organized page for the app font: a live preview on top,
//  then Design / Arabic Fonts / English Fonts. Picking a row
//  applies it across the whole app right away (see AppFont).
//

import SwiftUI
import NimbleViews

struct FontsView: View {
	@AppStorage(AppFont.storageKey)
	private var _appFontRaw: String = AppFont.rounded.rawValue

	private var _current: AppFont { AppFont(rawValue: _appFontRaw) ?? .rounded }

	var body: some View {
		NBList(String.localized("Fonts")) {
			NBSection(String.localized("Preview")) {
				_preview
			} footer: {
				Text(verbatim: .localized("Rounded is the default. The font applies across the whole app right away."))
			}

			_fontSection(
				String.localized("Design"),
				AppFont.allCases.filter { !$0.isArabicPreset && !$0.isEnglishPreset })
			_fontSection(
				String.localized("Arabic Fonts"),
				AppFont.allCases.filter(\.isArabicPreset))
			_fontSection(
				String.localized("English Fonts"),
				AppFont.allCases.filter(\.isEnglishPreset))
		}
	}

	/// The chosen font at the sizes the app actually uses, so
	/// the switch is visible before leaving this page. Explicit
	/// styles go through Font.wasm like everywhere else.
	private var _preview: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: 8) {
				Text(verbatim: _current.title)
					.font(.wasm(.title3).weight(.bold))
				Spacer()
				Text(verbatim: "123")
					.font(.wasm(.subheadline).monospacedDigit())
					.foregroundStyle(.secondary)
			}
			Text(verbatim: "WasmSign \u{2022} \u{0648}\u{0633}\u{0645}\u{0633}\u{0627}\u{064A}\u{0646}")
				.font(.wasm(.headline))
			Text(verbatim: .localized("The font applies across the whole app right away."))
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
			HStack(spacing: 10) {
				Text(verbatim: .localized("OPEN"))
					.font(.wasm(.footnote).weight(.semibold))
					.foregroundStyle(Color.wasmAction)
					.padding(.horizontal, 14)
					.frame(minHeight: 32)
					.wasmGlassButton(corner: 12)
				Text(verbatim: .localized("Library"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
				Text(verbatim: .localized("Sources"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}
			.padding(.top, 4)
		}
		.padding(.vertical, 4)
		.animation(.easeInOut(duration: 0.25), value: _appFontRaw)
		.accessibilityHidden(true)
	}

	@ViewBuilder
	private func _fontSection(_ title: String, _ fonts: [AppFont]) -> some View {
		NBSection(title) {
			ForEach(fonts, id: \.rawValue) { font in
				Button {
					_appFontRaw = font.rawValue
				} label: {
					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text(verbatim: font.title)
								.font(font.font(size: 17, weight: .semibold))
								.foregroundStyle(.primary)
							Text(verbatim: "WasmSign \u{2022} \u{0648}\u{0633}\u{0645} 123")
								.font(font.font(size: 15))
								.foregroundStyle(.secondary)
						}
						Spacer()
						if font.rawValue == _appFontRaw {
							Image(systemName: "checkmark.circle.fill")
								.foregroundStyle(Color.accentColor)
						}
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityAddTraits(font.rawValue == _appFontRaw ? [.isSelected] : [])
			}
		}
	}
}
