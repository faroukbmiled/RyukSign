//
//  SourcesReselect.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Tapping Sources/Home again scrolls the open page up first.
/// UIKit setContentOffset starts immediately; SwiftUI scrollTo
/// over Home's huge LazyVStack materialised every cell between
/// and hung before moving.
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
		(TabSelectionObserver.shared.selectedTab == .sources || TabSelectionObserver.shared.selectedTab == .home) && _isOnSelectedTab(touch) && _scrolledList != nil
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

// MARK: - Long-press tabs open their settings

/// Holding the Home tab jumps straight to Settings (the route back
/// when the Settings tab itself is hidden); holding Library or
/// Sources opens that tab's own settings page. SwiftUI's TabView
/// has no long-press API, so — like SourcesReselect above — a UIKit
/// gesture watches the real tab bar and only ever claims touches
/// that land on those buttons. Home respects
/// `wasm.longPressHomeSettings` (default on, toggled in Tab Bar
/// settings). Normal taps, retap scrolling and the shrink-while-
/// scrolling behaviour are untouched.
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
		_pressedTab = nil
		return (Self.isEnabled && _isOnTab(touch, .home)) || _isOnTab(touch, .library) || _isOnTab(touch, .sources)
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

	@objc private func _openSettings(_ gesture: UILongPressGestureRecognizer) {
		guard gesture.state == .began else { return }
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()
		switch _pressedTab {
		case .library:
			TabSelectionObserver.shared.showLibrarySettings = true
		case .sources:
			TabSelectionObserver.shared.showSourcesSettings = true
		case .home:
			TabSelectionObserver.shared.open(.settings)
		default:
			break
		}
	}
	private var _pressedTab: TabEnum?

	/// The iOS 18+ bar keeps button views for hidden tabs too, so
	/// counting controls against visible items always mismatched
	/// and the press was silently dropped. Identify Home from the
	/// visible controls instead, falling back to equal segments
	/// across their extent when the structure is unfamiliar
	/// (iOS 26 glass bar).
	private func _isOnTab(_ touch: UITouch, _ tab: TabEnum) -> Bool {
		guard
			let bar = _controller?.tabBar, !bar.isHidden,
			let view = touch.view, view.isDescendant(of: bar)
		else { return false }
		// Match against every rendered tab, separate round
		// button included: it lives in the same bar hierarchy
		// and its extent shifts the segment maths, so counting
		// only in-bar tabs mapped Tweaks onto Sources.
		let tabs = TabBarPreferences.shared.barTabs
		guard let homeIndex = tabs.firstIndex(of: tab), !tabs.isEmpty else { return false }
		let isRTL = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
		let visualHomeIndex = isRTL ? tabs.count - 1 - homeIndex : homeIndex

		let controls = _visibleControls(in: bar)
		if controls.count == tabs.count {
			let hit = controls[visualHomeIndex] === sequence(first: view, next: \.superview)
				.first(where: { $0 is UIControl })
			if hit { _pressedTab = tab }
			return hit
		}

		let extent = controls.reduce(CGRect.null) { $0.union($1.convert($1.bounds, to: bar)) }
		let area = extent.isNull ? bar.bounds : extent
		guard area.width > 0 else { return false }
		let x = touch.location(in: bar).x - area.minX
		guard x >= 0, x <= area.width else { return false }
		let segment = min(tabs.count - 1, max(0, Int(x / (area.width / CGFloat(tabs.count)))))
		let hit = segment == visualHomeIndex
		if hit { _pressedTab = tab }
		return hit
	}

	/// Outermost visible controls in the bar, left to right.
	private func _visibleControls(in view: UIView) -> [UIControl] {
		var found: [UIControl] = []
		func walk(_ current: UIView) {
			for subview in current.subviews where !subview.isHidden && subview.alpha > 0.01 {
				if let control = subview as? UIControl, control.bounds.width > 10, control.bounds.height > 10 {
					found.append(control)
				} else {
					walk(subview)
				}
			}
		}
		walk(view)
		return found.sorted {
			$0.convert($0.bounds, to: view).minX < $1.convert($1.bounds, to: view).minX
		}
	}
}

struct HomeTabLongPressSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> TabBarFinder.FinderView {
		TabBarFinder.FinderView { HomeTabLongPress.shared.install(on: $0) }
	}
	func updateUIView(_ view: TabBarFinder.FinderView, context: Context) {}
}
