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
		// Identify the pressed tab once, then claim only
		// Home (when enabled), Library and Sources. Every
		// other tab — Tweaks included — keeps its normal
		// long-press behaviour and opens no sheet.
		_pressedTab = _tab(at: touch)
		switch _pressedTab {
		case .home: return Self.isEnabled
		case .library, .sources: return true
		default: return false
		}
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

	/// The tab actually under the touch, or nil when it
	/// cannot be identified exactly. The visible controls
	/// (left to right) are trusted only when their count
	/// matches a known rendered set exactly: every bar tab
	/// with the separate round button included, or the
	/// in-bar tabs alone when that button is not a control
	/// in the bar hierarchy. Any other structure — a
	/// minimized bar, hidden-tab buttons kept around,
	/// unfamiliar iOS 26 glass nesting — claims nothing.
	/// Guessing with equal segments across the controls'
	/// extent is what mapped a Tweaks long-press onto
	/// Sources and opened the wrong sheet; never guess.
	private func _tab(at touch: UITouch) -> TabEnum? {
		guard
			let bar = _controller?.tabBar, !bar.isHidden,
			let view = touch.view, view.isDescendant(of: bar)
		else { return nil }
		let prefs = TabBarPreferences.shared
		let controls = _visibleControls(in: bar)
		let tabs: [TabEnum]
		if controls.count == prefs.barTabs.count {
			tabs = prefs.barTabs
		} else if controls.count == prefs.inBarTabs.count {
			tabs = prefs.inBarTabs
		} else {
			return nil
		}
		guard !tabs.isEmpty else { return nil }
		// Controls are sorted visually left to right; in
		// RTL the first tab sits rightmost.
		let ordered = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
			? Array(tabs.reversed()) : tabs
		// The pressed control itself first…
		if let control = sequence(first: view, next: \.superview)
			.first(where: { $0 is UIControl }) as? UIControl,
		   let index = controls.firstIndex(where: { $0 === control }) {
			return ordered[index]
		}
		// …else the control whose real frame holds the
		// touch (the hit view can be plumbing inside the
		// button, or the button's own background).
		let point = touch.location(in: bar)
		guard let index = controls.firstIndex(where: {
			$0.convert($0.bounds, to: bar).contains(point)
		}) else { return nil }
		return ordered[index]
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
