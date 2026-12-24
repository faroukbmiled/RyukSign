//
//  NBPinnedSearch.swift
//  NimbleKit
//
//  Created by Ryuk
//

import SwiftUI

public extension View {
	/// iOS 26 drops the glass of the navigation bar's own search field during pushes
	func pinnedSearch<Accessory: View>(
		text: Binding<String>,
		prompt: String,
		hasLargeTitle: Bool = true,
		@ViewBuilder accessory: () -> Accessory = { EmptyView() }
	) -> some View {
		modifier(NBPinnedSearch(text: text, prompt: prompt, hasLargeTitle: hasLargeTitle, accessory: accessory()))
	}
}

private struct NBPinnedSearch<Accessory: View>: ViewModifier {
	@Binding var text: String
	let prompt: String
	let hasLargeTitle: Bool
	let accessory: Accessory

	private let _isPad = UIDevice.current.userInterfaceIdiom == .pad
	@State private var _pull = NBPull()

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			if _isPad {
				content
					.safeAreaBar(edge: .top, spacing: 0) { VStack(spacing: 0) { accessory } }
					.searchable(text: $text, prompt: prompt)
			} else {
				content
					.modifier(NBTopEdgeEffect(pull: _pull, hidesAtTop: hasLargeTitle))
					.safeAreaBar(edge: .top, spacing: 0) {
						VStack(spacing: 0) {
							NBSearchBar(text: $text, prompt: prompt).padding(.horizontal, 8)
							accessory
						}
						.modifier(NBPullOffset(pull: _pull))
					}
					.scrollDismissesKeyboard(.immediately)
			}
		} else {
			content
				// An empty inset blanks lists on iOS 16, a stack always counts as a view
				.safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { accessory }.background(Color(.systemBackground)) }
				.searchable(text: $text, placement: _isPad ? .automatic : .navigationBarDrawer(displayMode: .always), prompt: prompt)
		}
	}
}

/// How far the page is pulled down past its top
private final class NBPull: ObservableObject {
	@Published var distance: CGFloat = 0
}

/// Large titles move with a pull, the bar has to come along or they slide under it
private struct NBPullOffset: ViewModifier {
	@ObservedObject var pull: NBPull

	func body(content: Content) -> some View { content.offset(y: pull.distance) }
}

/// The blur under the bar also washes out large titles, so it waits for something to scroll below it
@available(iOS 26.0, *)
private struct NBTopEdgeEffect: ViewModifier {
	let pull: NBPull
	let hidesAtTop: Bool
	@State private var _isAtTop = false

	func body(content: Content) -> some View {
		content
			.onScrollGeometryChange(for: CGFloat.self) {
				max(0, -($0.contentOffset.y + $0.contentInsets.top))
			} action: { _, distance in
				pull.distance = distance
			}
			.onScrollGeometryChange(for: Bool.self) {
				$0.contentOffset.y + $0.contentInsets.top <= 1
			} action: { _, isAtTop in
				_isAtTop = isAtTop
			}
			.scrollEdgeEffectHidden(hidesAtTop && _isAtTop, for: .top)
	}
}

private struct NBSearchBar: UIViewRepresentable {
	@Binding var text: String
	let prompt: String

	func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

	func makeUIView(context: Context) -> UISearchBar {
		let bar = UISearchBar()
		bar.searchBarStyle = .minimal
		bar.autocapitalizationType = .none
		bar.autocorrectionType = .no
		bar.delegate = context.coordinator
		return bar
	}

	func updateUIView(_ bar: UISearchBar, context: Context) {
		context.coordinator.text = $text
		bar.placeholder = prompt
		if bar.text != text { bar.text = text }
	}

	final class Coordinator: NSObject, UISearchBarDelegate {
		var text: Binding<String>

		init(text: Binding<String>) { self.text = text }

		func searchBar(_ bar: UISearchBar, textDidChange query: String) { text.wrappedValue = query }

		func searchBarTextDidBeginEditing(_ bar: UISearchBar) { bar.setShowsCancelButton(true, animated: true) }

		func searchBarTextDidEndEditing(_ bar: UISearchBar) { bar.setShowsCancelButton(false, animated: true) }

		func searchBarSearchButtonClicked(_ bar: UISearchBar) { bar.resignFirstResponder() }

		func searchBarCancelButtonClicked(_ bar: UISearchBar) {
			bar.text = ""
			text.wrappedValue = ""
			bar.resignFirstResponder()
		}
	}
}
