//
//  BottomSearchBar.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//
//  Search field pinned above the tab bar, the way iOS 26 places search.
//  `.searchable` can only put the field in the navigation bar, so this reuses
//  the `.safeAreaInset(edge: .bottom)` pattern of `SelectionActionBar`.
//

import SwiftUI
import NimbleExtensions

struct BottomSearchBar: View {
	@Binding var text: String
	var prompt: String

	var body: some View {
		HStack(spacing: 8) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.secondary)

			TextField(prompt, text: $text)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.submitLabel(.search)

			if !text.isEmpty {
				Button {
					text = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized("Clear"))
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 11)
		.modifier(_GlassCapsule())
		.padding(.horizontal, 20)
		.padding(.bottom, 6)
		.animation(.snappy, value: text.isEmpty)
		.reportsBottomBarHeight()
	}
}

extension View {
	/// Search field above the tab bar. Pass `isActive: false` while another
	/// bottom bar (selection actions) owns that space.
	@ViewBuilder
	func bottomSearch(
		text: Binding<String>,
		prompt: String = .localized("Search"),
		isActive: Bool = true
	) -> some View {
		safeAreaInset(edge: .bottom) {
			if isActive {
				BottomSearchBar(text: text, prompt: prompt)
					.transition(.move(edge: .bottom).combined(with: .opacity))
			}
		}
	}
}

/// Liquid Glass, matching the tab bar; material is the pre-iOS 26 stand-in.
private struct _GlassCapsule: ViewModifier {
	func body(content: Content) -> some View {
		if #available(iOS 26, *) {
			content.glassEffect(.regular, in: .capsule)
		} else {
			content
				.background(.ultraThinMaterial, in: Capsule())
				.overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
				.shadow(color: .black.opacity(0.18), radius: 14, y: 4)
		}
	}
}
