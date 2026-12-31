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
	// Read here, not only in the UIKit setup view, so
	// committing the Glass Transparency slider invalidates
	// this modifier and `updateUIView` restyles the native
	// bar directly. Relying on the UserDefaults change
	// notification alone left the bar unchanged on device:
	// the notification could arrive before the new value
	// was readable, the guard then swallowed it, and no
	// later event re-applied the slider.
	@AppStorage(GlassTransparency.key)
	private var _clarity = GlassTransparency.defaultClarity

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
		.background {
			if isRoot, !_closes, TabBarPreferences.isPhone {
				TabPageSetup(clarity: _clarity)
			}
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
		private weak var _container: UIViewController?
		private var _changes: AnyCancellable?
		private var _glassChanges: AnyCancellable?
		private var _draftChanges: AnyCancellable?
		private var _lastClarity: Double?

		override func didMoveToWindow() {
			super.didMoveToWindow()
			isUserInteractionEnabled = false
			guard window != nil, _container == nil else { return }
			// Right away, or a crowded bar shows its wide layout for a moment
			_find()
			if _container == nil { DispatchQueue.main.async { [weak self] in self?._find() } }
		}

		/// Slider commit path: SwiftUI hands the new clarity
		/// straight here, so the bar restyles even if the
		/// defaults notification was missed or swallowed.
		func applyClarity(_ clarity: Double) {
			if _container == nil { _find() }
			guard _container != nil else {
				DispatchQueue.main.async { [weak self] in
					self?._find()
					self?._updateBar()
				}
				return
			}
			guard clarity != _lastClarity else { return }
			_updateBar(clarity: clarity)
		}

		private func _find() {
			let page = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }
			guard let navigation = page.compactMap({ $0 as? UINavigationController ?? $0.navigationController }).first else { return }
			_container = navigation.splitViewController ?? navigation
			_updateBar()
			_changes = TabBarPreferences.shared.objectWillChange
				.receive(on: DispatchQueue.main)
				.sink { [weak self] in self?._updateBar() }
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
			// Live slider drag: restyle only this bar from
			// the draft value, no defaults write. Visible
			// tab only, so hidden roots don't redo the work.
			_draftChanges = NotificationCenter.default
				.publisher(for: GlassTransparency.draftNotification)
				.receive(on: DispatchQueue.main)
				.sink { [weak self] note in
					guard let self, self.window != nil,
						let value = (note.object as? NSNumber)?.doubleValue
					else { return }
					self._updateBar(clarity: value)
				}
		}

		override func traitCollectionDidChange(_ previous: UITraitCollection?) {
			super.traitCollectionDidChange(previous)
			_updateBar()
		}


		/// The bar is the stock system bar again; clear any size-class
		/// override an older build left on it, keep its items
		/// evenly spaced, and apply the Glass Transparency
		/// slider to it.
		private func _updateBar(clarity: Double? = nil) {
			guard let bar = _container?.tabBarController?.tabBar else { return }
			if #available(iOS 17.0, *), bar.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
				bar.traitOverrides.remove(UITraitHorizontalSizeClass.self)
			}

			// Even icon spacing at every tab count: items
			// share the bar's width equally instead of
			// clustering around their intrinsic widths
			// (the crowded/overlapping look with five tabs
			// plus the separate circle).
			bar.itemPositioning = .fill
			bar.itemWidth = 0
			bar.itemSpacing = 0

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

			if #available(iOS 26.0, *) {
				bar.backgroundColor = .clear
				bar.barTintColor = nil
				TabBarFrostView.install(in: bar, frost: GlassTransparency.frostOpacity(clarity))
				return
			}
			TabBarFrostView.remove(from: bar)

			let appearance = UITabBarAppearance()
			if let blur = GlassTransparency.blurStyle(clarity) {
				appearance.configureWithDefaultBackground()
				appearance.backgroundEffect = UIBlurEffect(style: blur)
				appearance.backgroundColor = UIColor.systemBackground
					.withAlphaComponent(CGFloat(GlassTransparency.surfaceFrost(clarity)))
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
/// item controls as the bar expands/minimizes. Inserted at
/// the back of the tab bar so the real Liquid Glass sits
/// over it and the wash reads as frosted glass, never as
/// a rectangle. Plain shape layers, no blur pass.
private final class TabBarFrostView: UIView {
	private weak var _bar: UITabBar?
	private var _frost: Double = 0
	private var _shapes: [CAShapeLayer] = []
	private var _observations: [NSKeyValueObservation] = []
	private var _observedIDs: Set<ObjectIdentifier> = []

	static func install(in bar: UITabBar, frost: Double) {
		let view = bar.subviews.compactMap { $0 as? TabBarFrostView }.first
			?? TabBarFrostView(bar: bar)
		view._frost = frost
		view._refresh()
	}

	static func remove(from bar: UITabBar) {
		bar.subviews.compactMap { $0 as? TabBarFrostView }.forEach { $0.removeFromSuperview() }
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

	private func _refresh() {
		guard let bar = _bar else { return }
		// Seat above the glass background but below the
		// item controls: behind the background the wash
		// was swallowed by the pill's own material and
		// the slider barely showed on the bar; here its
		// alpha is exactly the frost the slider asks for,
		// 0 at Clear (system clear glass only, Chroma
		// style) to near-opaque at Frosted. The system
		// can drop unknown subviews while relayouting,
		// so re-seat whenever the order drifts.
		let firstControl = bar.subviews.first { $0 is UIControl }
		let seated = superview === bar && firstControl.map {
			bar.subviews.firstIndex(of: self) ?? .max
				< (bar.subviews.firstIndex(of: $0) ?? .max)
		} ?? false
		if !seated {
			removeFromSuperview()
			if let firstControl {
				bar.insertSubview(self, belowSubview: firstControl)
			} else {
				bar.addSubview(self)
			}
		}
		frame = bar.bounds
		_observeControls()
		_layoutShapes()
	}

	/// Item frames move as the bar minimizes to the
	/// selected circle and expands again, without this
	/// view's own bounds changing, so follow the controls.
	private func _observeControls() {
		guard let bar = _bar else { return }
		let controls = bar.subviews.compactMap { $0 as? UIControl }
		let ids = Set(controls.map { ObjectIdentifier($0) })
		guard ids != _observedIDs else { return }
		_observedIDs = ids
		_observations = controls.map { control in
			control.observe(\.frame, options: [.new]) { [weak self] _, _ in
				self?._layoutShapes()
			}
		}
	}

	private func _layoutShapes() {
		guard let bar = _bar, superview === bar else { return }
		_observeControls()

		let controls = bar.subviews
			.compactMap { $0 as? UIControl }
			.filter { !$0.isHidden && $0.alpha > 0.01 && $0.frame.width > 1 && $0.frame.height > 1 }
			.sorted { $0.frame.minX < $1.frame.minX }

		// Cluster contiguous items: the pill's tabs form
		// one cluster, the separate circle its own, and a
		// minimized bar leaves the selected circle alone.
		var clusters: [CGRect] = []
		for control in controls {
			if let last = clusters.last, control.frame.minX - last.maxX <= 28 {
				clusters[clusters.count - 1] = last.union(control.frame)
			} else {
				clusters.append(control.frame)
			}
		}

		while _shapes.count < clusters.count {
			let shape = CAShapeLayer()
			layer.addSublayer(shape)
			_shapes.append(shape)
		}
		while _shapes.count > clusters.count {
			_shapes.removeLast().removeFromSuperlayer()
		}

		let fill = UIColor.systemBackground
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
