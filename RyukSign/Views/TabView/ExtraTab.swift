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
			if isRoot, !_closes, TabBarPreferences.isPhone { TabPageSetup() }
		}
	}
}

private struct TabPageSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> SetupView { SetupView() }
	func updateUIView(_ view: SetupView, context: Context) {}

	final class SetupView: UIView {
		private weak var _container: UIViewController?
		private var _changes: AnyCancellable?
		private var _glassChanges: AnyCancellable?
		private var _lastClarity: Double?

		override func didMoveToWindow() {
			super.didMoveToWindow()
			isUserInteractionEnabled = false
			guard window != nil, _container == nil else { return }
			// Right away, or a crowded bar shows its wide layout for a moment
			_find()
			if _container == nil { DispatchQueue.main.async { [weak self] in self?._find() } }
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
					guard let self, GlassTransparency.stored != self._lastClarity else { return }
					self._updateBar()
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
		private func _updateBar() {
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

			_applyGlass(to: bar)
		}

		/// Glass Transparency for the native bar. iOS 26+
		/// keeps its real Liquid Glass (assigning a
		/// UITabBarAppearance there replaces the glass with
		/// a flat material bar): the slider's frosted half
		/// lays a page-coloured wash over the glass, and
		/// from the default clarity up the wash is gone, so
		/// the top end is the system's own fully clear
		/// glass with nothing added. Before iOS 26 there is
		/// no glass to preserve, so the appearance itself
		/// carries the slider: material blur + wash,
		/// thinning to fully transparent at the top end.
		private func _applyGlass(to bar: UITabBar) {
			let clarity = GlassTransparency.stored
			_lastClarity = clarity

			if #available(iOS 26.0, *) {
				let frost = GlassTransparency.frostOpacity(clarity)
				if frost > 0.01 {
					let wash = UIColor.systemBackground.withAlphaComponent(CGFloat(frost))
					bar.backgroundColor = wash
					bar.barTintColor = wash
				} else {
					bar.backgroundColor = .clear
					bar.barTintColor = nil
				}
				return
			}

			let appearance = UITabBarAppearance()
			if let blur = GlassTransparency.blurStyle(clarity) {
				appearance.configureWithDefaultBackground()
				appearance.backgroundEffect = UIBlurEffect(style: blur)
				appearance.backgroundColor = UIColor.systemBackground
					.withAlphaComponent(CGFloat((1 - clarity) * 0.45))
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
