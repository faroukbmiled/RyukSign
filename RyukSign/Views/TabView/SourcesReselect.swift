//
//  SourcesReselect.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Tapping Sources again goes back to its first page right away, this scrolls the open one up first
private final class SourcesReselect: NSObject, UIGestureRecognizerDelegate {
	static let shared = SourcesReselect()

	private let _largeTitleHeight: CGFloat = 52
	private weak var _controller: UITabBarController?
	private lazy var _tap: UITapGestureRecognizer = {
		let tap = UITapGestureRecognizer(target: self, action: #selector(_scrollUp))
		tap.delegate = self
		return tap
	}()

	func install(on controller: UITabBarController) {
		_controller = controller
		if _tap.view !== controller.view { controller.view.addGestureRecognizer(_tap) }
	}

	func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		TabSelectionObserver.shared.selectedTab == .sources && _isOnSelectedTab(touch) && _scrolledList != nil
	}

	func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }

	@objc private func _scrollUp() {
		guard let list = _scrolledList else { return }
		// A collapsed large title only grows back when the list is pulled past its top
		let title = _page?.navigationItem.largeTitleDisplayMode == .never ? 0 : _largeTitleHeight
		list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top - title), animated: true)
	}

	private func _isOnSelectedTab(_ touch: UITouch) -> Bool {
		guard
			let bar = _controller?.tabBar, let view = touch.view, view.isDescendant(of: bar),
			let button = sequence(first: view, next: \.superview).first(where: { $0 is UIControl }) as? UIControl
		else { return false }
		if button.isSelected { return true }

		// Buttons don't say they're selected before iOS 26, but they're in the order of the items
		let buttons = (button.superview?.subviews ?? []).filter { $0 is UIControl }.sorted { $0.frame.minX < $1.frame.minX }
		guard let index = bar.items?.firstIndex(where: { $0 === bar.selectedItem }), buttons.count == bar.items?.count else { return false }
		let isRTL = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
		return buttons[isRTL ? buttons.count - 1 - index : index] === button
	}

	private var _page: UIViewController? { _controller?.selectedViewController.flatMap(_navigation)?.topViewController }

	private var _scrolledList: UIScrollView? {
		guard
			let page = _page,
			let list = _list(in: page.view),
			list.contentOffset.y > 1 - list.adjustedContentInset.top
		else { return nil }
		return list
	}

	private func _navigation(in controller: UIViewController) -> UINavigationController? {
		if let navigation = controller as? UINavigationController { return navigation }
		return controller.children.lazy.compactMap(_navigation).first
	}

	/// The frontmost one, updates lie on top of all apps
	private func _list(in view: UIView) -> UIScrollView? {
		if view.isHidden || view.alpha < 0.01 { return nil }
		if let list = view as? UIScrollView, list.bounds.height > 300 { return list }
		return view.subviews.reversed().lazy.compactMap(_list).first
	}
}

struct SourcesReselectSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> TabBarFinder.FinderView {
		TabBarFinder.FinderView { SourcesReselect.shared.install(on: $0) }
	}

	func updateUIView(_ view: TabBarFinder.FinderView, context: Context) {}
}

// MARK: - Long-press Home tab opens Settings

/// Holding the Home tab jumps straight to Settings (the route back
/// when the Settings tab itself is hidden). SwiftUI's TabView has no
/// long-press API, so — like SourcesReselect above — a UIKit gesture
/// watches the real tab bar and only ever claims touches that land
/// on the Home button. Respects `wasm.longPressHomeSettings`
/// (default on, toggled in Tab Bar settings).
private final class HomeTabLongPress: NSObject, UIGestureRecognizerDelegate {
	static let shared = HomeTabLongPress()

	static var isEnabled: Bool {
		UserDefaults.standard.object(forKey: "wasm.longPressHomeSettings") as? Bool ?? true
	}

	private weak var _controller: UITabBarController?
	private lazy var _press: UILongPressGestureRecognizer = {
		let press = UILongPressGestureRecognizer(target: self, action: #selector(_openSettings(_:)))
		press.minimumPressDuration = 0.45
		// Swallow the touch so releasing doesn't also select Home
		// over the Settings page we just opened.
		press.cancelsTouchesInView = true
		press.delegate = self
		return press
	}()

	func install(on controller: UITabBarController) {
		_controller = controller
		if _press.view !== controller.view {
			controller.view.addGestureRecognizer(_press)
		}
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		Self.isEnabled && _isOnHomeTab(touch)
	}

	@objc private func _openSettings(_ gesture: UILongPressGestureRecognizer) {
		guard gesture.state == .began else { return }
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()
		TabSelectionObserver.shared.open(.settings)
	}

	/// Same button identification as SourcesReselect: bar buttons are
	/// in item order, mirrored in RTL. Bails when the counts disagree
	/// (collapsed iOS 26 bar, sidebar) rather than guessing.
	private func _isOnHomeTab(_ touch: UITouch) -> Bool {
		guard
			let bar = _controller?.tabBar, !bar.isHidden,
			let view = touch.view, view.isDescendant(of: bar),
			let button = sequence(first: view, next: \.superview).first(where: { $0 is UIControl }) as? UIControl,
			let items = bar.items
		else { return false }
		let buttons = (button.superview?.subviews ?? []).filter { $0 is UIControl }
			.sorted { $0.frame.minX < $1.frame.minX }
		let tabs = TabBarPreferences.shared.barTabs
		guard buttons.count == items.count, tabs.count == items.count,
			  let homeIndex = tabs.firstIndex(of: .home)
		else { return false }
		let isRTL = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
		return buttons[isRTL ? buttons.count - 1 - homeIndex : homeIndex] === button
	}
}

struct HomeTabLongPressSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> TabBarFinder.FinderView {
		TabBarFinder.FinderView { HomeTabLongPress.shared.install(on: $0) }
	}
	func updateUIView(_ view: TabBarFinder.FinderView, context: Context) {}
}
