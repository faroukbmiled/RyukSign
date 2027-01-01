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
	/// cannot be identified. Identity first, geometry
	/// last, and never equal-segment guessing (that is
	/// what mapped a Tweaks long-press onto Sources):
	///
	/// 1. The pressed button's own title — its
	///    accessibility label or title label text — matched
	///    against the rendered tabs' titles. Exact on
	///    every bar shape, minimized included, whatever
	///    controls iOS nests inside the glass.
	/// 2. A pressed control the system marks selected is
	///    the selected tab (the minimized circle).
	/// 3. Clustered control geometry, trusted only when
	///    the cluster count matches a known rendered set
	///    exactly: every bar tab with the separate round
	///    button included, or the in-bar tabs alone when
	///    that button is not a control in the bar.
	///
	/// v6.25 trusted only (3) with a raw control count;
	/// on the iOS 27 glass bar that count never matched
	/// (nested/extra controls, minimized bar showing just
	/// the selected tab + Search), so no long-press was
	/// ever claimed and the shortcut read as dead.
	private func _tab(at touch: UITouch) -> TabEnum? {
		guard
			let bar = _controller?.tabBar, !bar.isHidden,
			let view = touch.view, view.isDescendant(of: bar)
		else { return nil }
		let prefs = TabBarPreferences.shared
		if let tab = _tabByTitle(from: view, in: bar, tabs: prefs.barTabs) {
			return tab
		}
		if let control = sequence(first: view, next: \.superview)
			.first(where: { $0 is UIControl }) as? UIControl,
		   control.isSelected,
		   prefs.barTabs.contains(TabSelectionObserver.shared.selectedTab) {
			return TabSelectionObserver.shared.selectedTab
		}
		return _tabByGeometry(at: touch, in: bar, prefs: prefs)
	}

	/// Match a rendered tab by the pressed button's own
	/// title. Ancestors up to the bar are checked, plus —
	/// for a control ancestor — its subtree, since the
	/// hit view can be icon/label plumbing inside the
	/// button. A subtree naming several tabs is a
	/// container, not a button, and identifies nothing.
	private func _tabByTitle(from view: UIView, in bar: UITabBar, tabs: [TabEnum]) -> TabEnum? {
		var current: UIView? = view
		while let ancestor = current, ancestor !== bar {
			if let tab = _tab(named: ancestor.accessibilityLabel, in: tabs) {
				return tab
			}
			if let label = ancestor as? UILabel,
			   let tab = _tab(named: label.text, in: tabs) {
				return tab
			}
			if ancestor is UIControl {
				let named = _tabsNamed(in: ancestor, tabs: tabs)
				if named.count == 1 { return named.first }
				if named.count > 1 { return nil }
			}
			current = ancestor.superview
		}
		return nil
	}

	/// Distinct rendered tabs named anywhere in a subtree
	/// (accessibility labels and label texts), bounded so
	/// a container-sized subtree stays cheap per touch.
	private func _tabsNamed(in root: UIView, tabs: [TabEnum]) -> Set<TabEnum> {
		var named: Set<TabEnum> = []
		var stack = [root]
		var visited = 0
		while let view = stack.popLast(), visited < 200 {
			visited += 1
			if let tab = _tab(named: view.accessibilityLabel, in: tabs) {
				named.insert(tab)
			}
			if let label = view as? UILabel,
			   let tab = _tab(named: label.text, in: tabs) {
				named.insert(tab)
			}
			if named.count > 1 { return named }
			stack.append(contentsOf: view.subviews)
		}
		return named
	}

	/// A title match is exact, or the title followed by
	/// the badge phrasing iOS appends ("Home, 18
	/// notifications"). Titles are distinct, so no tab's
	/// title is a prefix of another's.
	private func _tab(named name: String?, in tabs: [TabEnum]) -> TabEnum? {
		guard let name, !name.isEmpty else { return nil }
		return tabs.first {
			name == $0.title
				|| name.hasPrefix($0.title + ",")
				|| name.hasPrefix($0.title + " ")
		}
	}

	/// Geometry fallback: visible controls clustered by
	/// substantial x-overlap (a button, its icon control
	/// and its badge are one tab; adjacent tab segments
	/// merely touch and stay separate, as does the
	/// detached round button across its gap). Trusted
	/// only on an exact cluster-count match, and only
	/// when the touch lands inside a cluster.
	private func _tabByGeometry(at touch: UITouch, in bar: UITabBar, prefs: TabBarPreferences) -> TabEnum? {
		let clusters = _controlClusters(in: bar)
		let tabs: [TabEnum]
		if clusters.count == prefs.barTabs.count {
			tabs = prefs.barTabs
		} else if clusters.count == prefs.inBarTabs.count {
			tabs = prefs.inBarTabs
		} else {
			return nil
		}
		guard !tabs.isEmpty else { return nil }
		// Clusters are sorted visually left to right; in
		// RTL the first tab sits rightmost.
		let ordered = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
			? Array(tabs.reversed()) : tabs
		let point = touch.location(in: bar)
		guard let index = clusters.firstIndex(where: {
			point.x >= $0.minX - 4 && point.x <= $0.maxX + 4
		}) else { return nil }
		return ordered[index]
	}

	/// One rect per tab-sized cluster of visible controls
	/// in the bar, left to right, in bar coordinates.
	/// Pill-wide background controls are not tabs and are
	/// dropped before clustering.
	private func _controlClusters(in bar: UITabBar) -> [CGRect] {
		let rects = _visibleControls(in: bar)
			.map { $0.convert($0.bounds, to: bar) }
			.filter { $0.width <= bar.bounds.width * 0.6 }
			.sorted { $0.minX < $1.minX }
		var clusters: [CGRect] = []
		for rect in rects {
			if let last = clusters.last {
				let overlap = min(last.maxX, rect.maxX) - max(last.minX, rect.minX)
				if overlap > min(last.width, rect.width) * 0.5 {
					clusters[clusters.count - 1] = last.union(rect)
					continue
				}
			}
			clusters.append(rect)
		}
		return clusters
	}

	/// Outermost controls in the bar that are actually on
	/// screen: the control and every ancestor up to the
	/// bar shown (a minimized bar hides the unselected
	/// items, possibly via their container).
	private func _visibleControls(in bar: UITabBar) -> [UIControl] {
		var found: [UIControl] = []
		func walk(_ current: UIView) {
			for subview in current.subviews {
				if let control = subview as? UIControl {
					if control.bounds.width > 10, control.bounds.height > 10,
					   _isVisible(control, in: bar) {
						found.append(control)
					}
				} else {
					walk(subview)
				}
			}
		}
		walk(bar)
		return found
	}

	private func _isVisible(_ control: UIControl, in bar: UITabBar) -> Bool {
		var view: UIView? = control
		while let current = view, current !== bar {
			if current.isHidden || current.alpha <= 0.01 { return false }
			view = current.superview
		}
		return view === bar
	}
}

struct HomeTabLongPressSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> TabBarFinder.FinderView {
		TabBarFinder.FinderView { HomeTabLongPress.shared.install(on: $0) }
	}
	func updateUIView(_ view: TabBarFinder.FinderView, context: Context) {}
}
