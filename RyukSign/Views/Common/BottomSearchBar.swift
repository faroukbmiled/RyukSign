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

/// Where the search field sits. The navigation bar is the default; bottom puts
/// it within thumb reach, the way iOS 26 places search.
enum SearchBarPosition: String, CaseIterable, Identifiable {
	case top
	case bottom

	static let storageKey = "RyukSign.searchBarPosition"

	var id: String { rawValue }

	var title: String {
		switch self {
		case .top: .localized("Top")
		case .bottom: .localized("Bottom")
		}
	}
}

private struct _SearchField: ViewModifier {
	@AppStorage(SearchBarPosition.storageKey) private var _position: SearchBarPosition = .top

	@Binding var text: String
	let prompt: String
	let isActive: Bool

	func body(content: Content) -> some View {
		switch _position {
		case .top:
			content.searchable(text: $text, placement: .platform(), prompt: Text(prompt))
		case .bottom:
			content.safeAreaInset(edge: .bottom) {
				if isActive {
					BottomSearchBar(text: $text, prompt: prompt)
						.transition(.move(edge: .bottom).combined(with: .opacity))
				}
			}
		}
	}
}

extension View {
	/// The tab's search field, placed per the user's setting. Pass `isActive: false`
	/// while another bottom bar (selection actions) owns that space.
	func searchField(
		text: Binding<String>,
		prompt: String = .localized("Search"),
		isActive: Bool = true
	) -> some View {
		modifier(_SearchField(text: text, prompt: prompt, isActive: isActive))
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
