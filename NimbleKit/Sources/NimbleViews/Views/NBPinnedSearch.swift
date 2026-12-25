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

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			if _isPad {
				content
					.modifier(NBTopBar(hasLargeTitle: hasLargeTitle) { accessory })
					.searchable(text: $text, prompt: prompt)
			} else {
				content
					.modifier(NBTopBar(hasLargeTitle: hasLargeTitle) {
						NBSearchBar(text: $text, prompt: prompt).padding(.horizontal, 8)
						accessory
					})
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

@available(iOS 26.0, *)
private struct NBTopBar<Bar: View>: ViewModifier {
	let hasLargeTitle: Bool
	@ViewBuilder let bar: Bar
	@State private var _pull = NBPull()
	@State private var _isAtTop = false

	func body(content: Content) -> some View {
		if hasLargeTitle {
			content
				.onScrollGeometryChange(for: CGFloat.self) {
					max(0, -($0.contentOffset.y + $0.contentInsets.top))
				} action: { _, distance in
					_pull.distance = distance
				}
				.onScrollGeometryChange(for: Bool.self) {
					$0.contentOffset.y + $0.contentInsets.top <= 1
				} action: { _, isAtTop in
					_isAtTop = isAtTop
				}
				// The blur under the bar also washes out large titles, so it waits for something to scroll below it
				.scrollEdgeEffectHidden(_isAtTop, for: .top)
				// safeAreaBar breaks large titles with pull to refresh
				.safeAreaInset(edge: .top, spacing: 0) {
					VStack(spacing: 0) { bar }
						.background(NBTopEdgeBlur(isAtTop: _isAtTop))
						.modifier(NBPullOffset(pull: _pull))
				}
		} else {
			content.safeAreaBar(edge: .top, spacing: 0) { VStack(spacing: 0) { bar } }
		}
	}
}

@available(iOS 26.0, *)
private struct NBTopEdgeBlur: UIViewRepresentable {
	// Unused, its change runs updateUIView once the page is there
	let isAtTop: Bool

	func makeCoordinator() -> UIScrollEdgeElementContainerInteraction { UIScrollEdgeElementContainerInteraction() }

	func makeUIView(context: Context) -> UIView {
		// No blur without a label or image inside
		let shape = UIImageView(image: UIImage())
		shape.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		let view = UIView()
		view.isUserInteractionEnabled = false
		view.addSubview(shape)
		context.coordinator.edge = .top
		view.addInteraction(context.coordinator)
		return view
	}

	func updateUIView(_ view: UIView, context: Context) {
		guard view.window != nil, context.coordinator.scrollView?.window == nil else { return }
		context.coordinator.scrollView = sequence(first: view, next: \.superview).lazy
			.compactMap { _scrollView(in: $0, tallerThan: view.bounds.height) }
			.first
	}

	private func _scrollView(in view: UIView, tallerThan height: CGFloat) -> UIScrollView? {
		if let scroll = view as? UIScrollView, scroll.bounds.height > height { return scroll }
		return view.subviews.lazy.compactMap { _scrollView(in: $0, tallerThan: height) }.first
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
