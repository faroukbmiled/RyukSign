//
//  ExtraTab.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine
import NimbleViews

private struct ClosesTabPageKey: EnvironmentKey {
	static let defaultValue = false
}

private extension EnvironmentValues {
	var closesTabPage: Bool {
		get { self[ClosesTabPageKey.self] }
		set { self[ClosesTabPageKey.self] = newValue }
	}
}

extension TabEnum {
	/// Extra bottom clearance past the system's own tab-bar
	/// safe area. On iOS 26 the floating glass bar (plus the
	/// separate circle beside it) overlays content by
	/// design, and the last rows/buttons ended up covered
	/// by it with nowhere left to scroll; pre-26 the docked
	/// bar only needs breathing room. iPad's sidebar needs
	/// none. Applied as a bottom safe-area inset on every
	/// tab page, so scroll views gain the matching content
	/// inset and fixed bottom bars sit clear of the bar.
	static var tabBarBottomClearance: CGFloat {
		guard TabBarPreferences.isPhone else { return 0 }
		if #available(iOS 26.0, *) { return 18 }
		return 10
	}

	@ViewBuilder
	func barPage(sizeClass: UserInterfaceSizeClass?) -> some View {
		// No floating tab ever: every visible tab (six maximum)
		// sits inside the native bar itself.
		Self.view(for: self)
			.environment(\.horizontalSizeClass, sizeClass)
			.background { HomeTabLongPressSetup() }
			// Tab-bar glass setup on EVERY tab, Home and
			// Search included: it used to ride `tabPage()`,
			// which Home never calls, so with Settings
			// sheeted over Home (and no other tab visited
			// yet) the Glass Transparency slider had no
			// live receiver at all and the bar never moved.
			.background { TabBarGlassSetup() }
			.safeAreaInset(edge: .bottom, spacing: 0) {
				Color.clear.frame(height: Self.tabBarBottomClearance)
			}
	}

	var sheetPage: some View {
		let selection = TabSelectionObserver.shared
		return Self.view(for: self)
			.environment(\.closesTabPage, true)
			.environment(\.managedObjectContext, Storage.shared.context)
			.environmentObject(selection)
			// The sheet itself is a receiver too: its setup
			// view finds the tab bar behind the sheet by
			// window lookup, so the slider restyles the bar
			// live even if the tab underneath has no setup
			// mounted (or was never visited).
			.background { TabBarGlassSetup() }
			.onAppear { selection.isSheetVisible = true }
			.onDisappear { selection.isSheetVisible = false }
	}
}

extension View {
	/// For the first page of a tab, before its own toolbar, or the close button isn't last
	func tabPage(isRoot: Bool = true) -> some View {
		modifier(TabPage(isRoot: isRoot))
	}
}

private struct TabPage: ViewModifier {
	let isRoot: Bool
	@Environment(\.closesTabPage) private var _closes

	func body(content: Content) -> some View {
		content.toolbar {
			if isRoot, _closes {
				#if compiler(>=6.2)
				if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
				#endif
				ToolbarItem(placement: .topBarTrailing) {
					Button { TabSelectionObserver.shared.presentedTab = nil } label: {
						Image(systemName: "xmark").accessibilityLabel(String.localized("Close"))
					}
				}
			}
		}
	}
}

/// Hosts the UIKit tab-bar setup. Installed by `barPage`
/// (every tab) and `sheetPage` (every presented tab), never
/// by `tabPage()` — Home/Search don't call that, and sheet
/// roots were excluded from it, which is exactly where the
/// slider lives. Reads the stored clarity here so committing
/// the slider invalidates this view and `updateUIView`
/// restyles the native bar directly; relying on the
/// UserDefaults change notification alone left the bar
/// unchanged on device (the notification could arrive before
/// the new value was readable, the guard then swallowed it,
/// and no later event re-applied the slider).
private struct TabBarGlassSetup: View {
	@AppStorage(GlassTransparency.key)
	private var _clarity = GlassTransparency.defaultClarity

	var body: some View {
		if TabBarPreferences.isPhone {
			TabPageSetup(clarity: _clarity)
		} else {
			Color.clear
		}
	}
}

private struct TabPageSetup: UIViewRepresentable {
	let clarity: Double

	func makeUIView(context: Context) -> SetupView { SetupView() }

	func updateUIView(_ view: SetupView, context: Context) {
		view.applyClarity(clarity)
	}

	final class SetupView: UIView {
		private weak var _bar: UITabBar?
		private var _subscribed = false
		private var _changes: AnyCancellable?
		private var _glassChanges: AnyCancellable?
		private var _draftChanges: AnyCancellable?
		private var _lastClarity: Double?
		/// Every tab + sheet hosts a setup view now; they
		/// all resolve to the same bar, so the apply itself
		/// is deduped across instances — first receiver
		/// wins, the rest no-op for that clarity.
		private static weak var _appliedBar: UITabBar?
		private static var _appliedClarity: Double?

		override func didMoveToWindow() {
			super.didMoveToWindow()
			isUserInteractionEnabled = false
			guard window != nil else { return }
			_subscribeIfNeeded()
			// Right away, or a crowded bar shows its wide
			// layout for a moment; retry next turn if the
			// bar is not in the window hierarchy yet.
			_updateBar()
			if _bar == nil {
				DispatchQueue.main.async { [weak self] in self?._updateBar() }
			}
		}

		/// Slider commit path: SwiftUI hands the new clarity
		/// straight here, so the bar restyles even if the
		/// defaults notification was missed or swallowed.
		func applyClarity(_ clarity: Double) {
			guard _findBar() != nil else {
				// Bar not reachable yet (first frames, sheet
				// still presenting): the lookup silently
				// no-opped and nothing retried, leaving the
				// slider dead until the next trait/clarity
				// change. Retry next turn.
				DispatchQueue.main.async { [weak self] in
					self?._updateBar(clarity: clarity)
				}
				return
			}
			guard clarity != _lastClarity else { return }
			_updateBar(clarity: clarity)
		}

		/// The native tab bar for this setup view, however
		/// it is hosted: inside a tab (responder chain to
		/// the tab controller), inside a sheet over the
		/// tabs (no tab controller in the chain — search
		/// the window hierarchy for the bar behind the
		/// sheet), or on a tab whose root has no navigation
		/// controller at all (Home). Cached weak; a bar
		/// that left the window is looked up again.
		private func _findBar() -> UITabBar? {
			if let _bar, _bar.window != nil { return _bar }
			let controllers = sequence(first: self as UIResponder, next: \.next)
				.lazy.compactMap { $0 as? UIViewController }
			for controller in controllers {
				if let tab = controller as? UITabBarController {
					_bar = tab.tabBar
					return _bar
				}
				if let bar = controller.tabBarController?.tabBar {
					_bar = bar
					return bar
				}
			}
			guard let window else { return nil }
			var found: UITabBar?
			var stack = [window as UIView]
			while let view = stack.popLast() {
				if let bar = view as? UITabBar {
					if !bar.isHidden, bar.alpha > 0.01,
					   bar.frame.width > 1, bar.frame.height > 1 {
						_bar = bar
						return bar
					}
					if found == nil { found = bar }
					continue
				}
				stack.append(contentsOf: view.subviews)
			}
			_bar = found
			return found
		}

		private func _subscribeIfNeeded() {
			guard !_subscribed else { return }
			_subscribed = true
			_changes = TabBarPreferences.shared.objectWillChange
				.receive(on: DispatchQueue.main)
				.sink { [weak self] in
					// Bar structure may change (tab count,
					// separate tab): re-seat the frost even
					// at the same clarity.
					Self._appliedClarity = nil
					self?._updateBar()
				}
			// Glass Transparency slider: restyle the native
			// bar live while the user drags it in Settings.
			// Guarded on the value actually changing, since
			// defaults change for many unrelated reasons.
			_glassChanges = NotificationCenter.default
				.publisher(for: UserDefaults.didChangeNotification)
				.receive(on: DispatchQueue.main)
				.sink { [weak self] _ in
					// One more runloop turn: the notification
					// can land before the committed slider
					// value is readable from defaults, and
					// comparing too early swallowed the
					// change for good (dead slider, white
					// rectangle stuck behind the bar).
					DispatchQueue.main.async { [weak self] in
						guard let self, GlassTransparency.stored != self._lastClarity else { return }
						self._updateBar()
					}
				}
			// Live slider drag: restyle the bar from the
			// quantized draft, no defaults write. The sheet
			// receiver and the tabs behind it all hear this;
			// the cross-instance dedupe in `_applyGlass`
			// keeps it to one apply per step.
			_draftChanges = NotificationCenter.default
				.publisher(for: GlassTransparency.draftNotification)
				.receive(on: DispatchQueue.main)
				.sink { [weak self] note in
					guard let self, self.window != nil,
						let value = (note.object as? NSNumber)?.doubleValue
					else { return }
					// Slider already posts quantized steps
					// while dragging and the exact value on
					// commit; take it as posted.
					self._updateBar(clarity: value)
				}
		}

		override func traitCollectionDidChange(_ previous: UITraitCollection?) {
			super.traitCollectionDidChange(previous)
			if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle {
				// Frost fill / appearance colours resolve
				// against the style: same clarity, new
				// style must re-apply, not dedupe away.
				Self._appliedClarity = nil
			}
			_updateBar()
		}


		/// The bar is the stock system bar again; clear any size-class
		/// override an older build left on it, keep its items
		/// evenly spaced, and apply the Glass Transparency
		/// slider to it.
		private func _updateBar(clarity: Double? = nil) {
			guard let bar = _findBar() else { return }
			if #available(iOS 17.0, *), bar.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
				bar.traitOverrides.remove(UITraitHorizontalSizeClass.self)
			}

			// Even icon spacing at every tab count: items
			// share the bar's width equally instead of
			// clustering around their intrinsic widths
			// (the crowded/overlapping look with five tabs
			// plus the separate circle). Assigned only on a
			// real difference: _updateBar also runs on every
			// trait change, and re-assigning the same values
			// still invalidated the bar's layout each time.
			if bar.itemPositioning != .fill { bar.itemPositioning = .fill }
			if bar.itemWidth != 0 { bar.itemWidth = 0 }
			if bar.itemSpacing != 0 { bar.itemSpacing = 0 }

			_applyGlass(to: bar, clarity: clarity)
		}

		/// Glass Transparency for the native bar. iOS 26+
		/// keeps its real Liquid Glass (assigning a
		/// UITabBarAppearance there replaces the glass with
		/// a flat material bar), so the slider's frost is a
		/// capsule-shaped wash *behind* the glass pill and
		/// the separate circle, clipped to their shapes
		/// (`TabBarFrostView`). Never paint
		/// `bar.backgroundColor`/`barTintColor` here: those
		/// fill the tab bar's whole rectangular bounds,
		/// which is the white rectangle that appeared
		/// behind the floating bar. At the clear end the
		/// wash alpha is exactly 0 and only the system's
		/// own clear glass remains. Before iOS 26 there is
		/// no glass to preserve, so the appearance itself
		/// carries the slider: material blur + wash,
		/// thinning to fully transparent at the top end.
		private func _applyGlass(to bar: UITabBar, clarity: Double? = nil) {
			// The slider-commit path passes its value in
			// directly, so the bar restyles even if the
			// defaults write is not readable yet.
			let clarity = clarity ?? GlassTransparency.stored
			_lastClarity = clarity

			// One apply per (bar, clarity) across every
			// setup instance — unless the system dropped
			// the frost view while relayouting the bar,
			// which must re-seat even at the same clarity.
			if Self._appliedBar === bar, Self._appliedClarity == clarity {
				if #available(iOS 26.0, *),
				   TabBarFrostView.isInstalled(in: bar) {
					return
				}
				if #unavailable(iOS 26.0) { return }
			}
			Self._appliedBar = bar
			Self._appliedClarity = clarity

			if #available(iOS 26.0, *) {
				bar.backgroundColor = .clear
				bar.barTintColor = nil
				TabBarFrostView.install(in: bar, frost: GlassTransparency.tabBarFrost(clarity))
				return
			}
			TabBarFrostView.remove(from: bar)

			let appearance = UITabBarAppearance()
			if let blur = GlassTransparency.blurStyle(clarity) {
				appearance.configureWithDefaultBackground()
				appearance.backgroundEffect = UIBlurEffect(style: blur)
				appearance.backgroundColor = UIColor.systemBackground
					.withAlphaComponent(CGFloat(GlassTransparency.tabBarFrost(clarity)))
				appearance.shadowColor = UIColor.separator.withAlphaComponent(0.5)
			} else {
				// Fully clear end of the slider.
				appearance.configureWithTransparentBackground()
				appearance.backgroundColor = .clear
				appearance.shadowColor = .clear
			}
			bar.standardAppearance = appearance
			bar.scrollEdgeAppearance = appearance
			bar.backgroundColor = .clear
			bar.barTintColor = nil
		}

	}

}

/// Capsule frost behind the iOS 26 floating glass tab
/// bar, shaped like the bar itself: one capsule under the
/// pill, one circle under the separate tab, following the
/// item controls as the bar expands/minimizes (shrink
/// behaviour untouched — the frost only follows it). The
/// real Liquid Glass sits over the wash, so it reads as
/// frosted glass, never as a rectangle. Plain shape
/// layers, no blur pass.
///
/// iOS 26 nests the item controls inside container views,
/// so they are NOT direct subviews of the bar: scanning
/// `bar.subviews` for controls found none, the frost
/// seated itself on top of the bar and clustered nothing.
/// Controls are therefore collected recursively, frames
/// converted into the frost's own superview, and the
/// frost seats in the controls' common superview, below
/// the first control but above that container's glass
/// background.
private final class TabBarFrostView: UIView {
	private weak var _bar: UITabBar?
	private var _frost: Double = 0
	private var _shapes: [CAShapeLayer] = []
	private var _lastClusters: [CGRect] = []
	private var _lastFrost: Double = -1
	private var _lastStyle: UIUserInterfaceStyle = .unspecified
	private var _observations: [NSKeyValueObservation] = []
	private var _observedIDs: Set<ObjectIdentifier> = []
	private var _refreshing = false
	private var _layoutScheduled = false

	static func install(in bar: UITabBar, frost: Double) {
		let view = _installed(in: bar) ?? TabBarFrostView(bar: bar)
		view._frost = frost
		view._refresh()
	}

	static func isInstalled(in bar: UITabBar) -> Bool {
		_installed(in: bar) != nil
	}

	static func remove(from bar: UITabBar) {
		_installed(in: bar)?.removeFromSuperview()
	}

	/// The frost may sit nested in the controls' container,
	/// not directly in the bar, so look recursively.
	private static func _installed(in bar: UITabBar) -> TabBarFrostView? {
		var stack = bar.subviews
		while let view = stack.popLast() {
			if let frost = view as? TabBarFrostView { return frost }
			stack.append(contentsOf: view.subviews)
		}
		return nil
	}

	private init(bar: UITabBar) {
		_bar = bar
		super.init(frame: bar.bounds)
		isUserInteractionEnabled = false
		backgroundColor = .clear
		autoresizingMask = [.flexibleWidth, .flexibleHeight]
		accessibilityElementsHidden = true
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		_layoutShapes()
	}

	override func traitCollectionDidChange(_ previous: UITraitCollection?) {
		super.traitCollectionDidChange(previous)
		_layoutShapes()
	}

	/// Every item control in the bar, however deeply the
	/// system nests it. A control's own subviews are not
	/// descended into (the outermost control is the item;
	/// anything inside it is its label/icon plumbing).
	private func _controls(in bar: UITabBar) -> [UIControl] {
		var controls: [UIControl] = []
		var stack = bar.subviews
		while let view = stack.popLast() {
			if view is TabBarFrostView { continue }
			if let control = view as? UIControl {
				controls.append(control)
				continue
			}
			stack.append(contentsOf: view.subviews)
		}
		return controls
	}

	/// Visible on screen: the control and every ancestor
	/// up to the bar shown, with a real frame. (Minimized
	/// bar: the unselected items are hidden/faded by the
	/// system, possibly via their container.)
	private func _isVisible(_ control: UIControl, in bar: UITabBar) -> Bool {
		guard control.frame.width > 1, control.frame.height > 1 else { return false }
		var view: UIView? = control
		while let current = view, current !== bar {
			if current.isHidden || current.alpha <= 0.01 { return false }
			view = current.superview
		}
		return view === bar
	}

	private func _refresh() {
		guard let bar = _bar, !_refreshing else { return }
		_refreshing = true
		defer { _refreshing = false }

		let controls = _controls(in: bar)
		// Seat in the controls' common superview, below
		// the first control: behind the background the
		// wash was swallowed by the pill's own material
		// and the slider barely showed on the bar; here
		// its alpha is exactly the frost the slider asks
		// for, 0 at Clear (system clear glass only,
		// Chroma style) to near-opaque at Frosted. The
		// system can drop unknown subviews while
		// relayouting, so re-seat whenever the seat drifts.
		let parents = Set(controls.compactMap { $0.superview }.map { ObjectIdentifier($0) })
		let parent: UIView = parents.count == 1
			? (controls.first?.superview ?? bar)
			: bar
		let firstControl = controls.first { $0.superview === parent }
		let seated = superview === parent && firstControl.map {
			parent.subviews.firstIndex(of: self) ?? .max
				< (parent.subviews.firstIndex(of: $0) ?? .max)
		} ?? (superview === parent)
		if !seated {
			removeFromSuperview()
			if let firstControl {
				parent.insertSubview(self, belowSubview: firstControl)
			} else {
				parent.insertSubview(self, at: 0)
			}
			// New superview = new coordinate space: the
			// cached clusters no longer describe shapes.
			_lastClusters = []
			_lastFrost = -1
		}
		if frame != parent.bounds { frame = parent.bounds }
		_observeControls(controls, in: bar)
		_layoutShapes()
	}

	/// Item frames move as the bar minimizes to the
	/// selected circle and expands again, without this
	/// view's own bounds changing, so follow the controls
	/// — and their ancestors, since the minimize may move
	/// a container while each control's own frame (in
	/// container coordinates) stays put.
	private func _observeControls(_ controls: [UIControl], in bar: UITabBar) {
		var watched: [UIView] = []
		var seen = Set<ObjectIdentifier>()
		for control in controls {
			var view: UIView? = control
			while let current = view, current !== bar {
				if seen.insert(ObjectIdentifier(current)).inserted {
					watched.append(current)
				}
				view = current.superview
			}
		}
		let ids = Set(watched.map { ObjectIdentifier($0) })
		guard ids != _observedIDs else { return }
		_observedIDs = ids
		_observations = watched.map { view in
			view.observe(\.frame, options: [.new]) { [weak self] _, _ in
				self?._scheduleLayoutShapes()
			}
		}
	}

	/// KVO fires once per watched view per animation frame
	/// while the bar minimizes/expands on scroll, and each
	/// callback walked the bar's whole subtree. Coalesce to
	/// one walk per runloop turn: the async block runs in
	/// the same turn, before the next frame renders, so the
	/// frost still tracks the bar frame-for-frame.
	private func _scheduleLayoutShapes() {
		guard !_layoutScheduled else { return }
		_layoutScheduled = true
		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			_layoutScheduled = false
			_layoutShapes()
		}
	}

	private func _layoutShapes() {
		guard let bar = _bar, let parent = superview else { return }
		let controls = _controls(in: bar)
		// The system restructured the bar under us (the
		// controls' container changed): re-seat in the
		// new common superview instead of painting
		// clusters in a stale coordinate space.
		let parents = Set(controls.compactMap { $0.superview }.map { ObjectIdentifier($0) })
		if parents.count == 1, let only = controls.first?.superview, only !== parent {
			_refresh()
			return
		}
		_observeControls(controls, in: bar)
		// The container may relayout unknown subviews;
		// keep covering it exactly, then measure control
		// frames in this view's own coordinates.
		if frame != parent.bounds { frame = parent.bounds }

		let rects = controls
			.filter { _isVisible($0, in: bar) }
			.map { $0.convert($0.bounds, to: self) }
			.sorted { $0.minX < $1.minX }

		// Cluster contiguous items: the pill's tabs form
		// one cluster, the separate circle its own, and a
		// minimized bar leaves the selected circle alone.
		var clusters: [CGRect] = []
		for rect in rects {
			if let last = clusters.last, rect.minX - last.maxX <= 28 {
				clusters[clusters.count - 1] = last.union(rect)
			} else {
				clusters.append(rect)
			}
		}

		// KVO fires per animation frame while the bar
		// minimizes on Home scroll; identical clusters +
		// frost + style need no layer invalidation.
		let style = traitCollection.userInterfaceStyle
		if clusters == _lastClusters, _frost == _lastFrost,
		   style == _lastStyle, _shapes.count == clusters.count {
			return
		}
		_lastClusters = clusters
		_lastFrost = _frost
		_lastStyle = style

		while _shapes.count < clusters.count {
			let shape = CAShapeLayer()
			layer.addSublayer(shape)
			_shapes.append(shape)
		}
		while _shapes.count > clusters.count {
			_shapes.removeLast().removeFromSuperlayer()
		}

		let fill = UIColor.secondarySystemBackground
			.resolvedColor(with: traitCollection)
			.withAlphaComponent(CGFloat(min(max(_frost, 0), 1)))
		for (shape, cluster) in zip(_shapes, clusters) {
			// Match the glass pill around the items: grow
			// a short item row to pill height, keep a lone
			// minimized circle round, never exceed bounds.
			var rect = cluster
			let pillHeight: CGFloat = 62
			if rect.height < pillHeight {
				rect = rect.insetBy(dx: 0, dy: -(pillHeight - rect.height) / 2)
			}
			if rect.width <= pillHeight + 14 {
				let side = max(rect.width, rect.height)
				rect = CGRect(
					x: rect.midX - side / 2, y: rect.midY - side / 2,
					width: side, height: side
				)
			} else {
				rect = rect.insetBy(dx: -8, dy: 0)
			}
			rect = rect.intersection(bounds)
			shape.frame = bounds
			shape.path = UIBezierPath(
				roundedRect: rect, cornerRadius: rect.height / 2
			).cgPath
			shape.fillColor = fill.cgColor
		}
		isHidden = _frost <= 0.005 || clusters.isEmpty
	}
}

struct TabBadges: DynamicProperty {
	@ObservedObject private var _updates = GeneralUpdatesModel.shared
	// Observed so the badge re-reads the moment installed updates change,
	// not only when the general model finishes recomputing.
	@ObservedObject private var _installed = AppUpdateChecker.shared
	@ObservedObject private var _tweaks = TweakManager.shared
	@AppStorage("Feather.showSourcesUpdateBadge") private var _showsUpdates = true

	@MainActor
	func count(for tab: TabEnum, downloads: DownloadStatus.State) -> Int {
		switch tab {
		case .home: _showsUpdates ? _updates.badgeCount : 0
		// Library badge = library/installed apps with an update
		// available. updateCount is the persisted count until the
		// first complete recompute, so it shows instantly on open.
		case .library: _showsUpdates ? _installed.updateCount : 0
		case .tweaks: _tweaks.defaultInjectCount
		case .downloads: downloads.badge
		case .search, .sources, .files, .settings, .certificates: 0
		}
	}
}

extension View {
	@ViewBuilder
	func collapsesTabBar(_ collapses: Bool) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) { tabBarMinimizeBehavior(collapses ? .onScrollDown : .never) } else { self }
		#else
		self
		#endif
	}
}
