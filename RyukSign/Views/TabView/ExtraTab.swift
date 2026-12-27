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
	@ViewBuilder
	func barPage(extra: TabEnum?, sizeClass: UserInterfaceSizeClass?) -> some View {
		if TabBarPreferences.hasExtra {
			Self.view(for: self)
				.modifier(ExtraTabOverlay(tab: extra))
				.environment(\.horizontalSizeClass, sizeClass)
				.background { HomeTabLongPressSetup() }
		} else {
			Self.view(for: self)
				.background { HomeTabLongPressSetup() }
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
			if isRoot, !_closes, TabBarPreferences.hasExtra { TabPageSetup() }
		}
	}
}

private struct TabPageSetup: UIViewRepresentable {
	func makeUIView(context: Context) -> SetupView { SetupView() }
	func updateUIView(_ view: SetupView, context: Context) {}

	final class SetupView: UIView {
		private weak var _container: UIViewController?
		private var _changes: AnyCancellable?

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
			_changes = Publishers.Merge(BottomBarMetrics.shared.$height.map { _ in }, TabBarPreferences.shared.objectWillChange)
				.receive(on: DispatchQueue.main)
				.sink { [weak self] in self?._update() }
		}

		override func traitCollectionDidChange(_ previous: UITraitCollection?) {
			super.traitCollectionDidChange(previous)
			_updateBar()
		}

		private func _update() {
			_updateBar()
			_updateRoom()
		}

		/// The bar is the stock system bar again; clear any size-class
		/// override an older build left on it.
		private func _updateBar() {
			guard #available(iOS 17.0, *), let bar = _container?.tabBarController?.tabBar else { return }
			if bar.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
				bar.traitOverrides.remove(UITraitHorizontalSizeClass.self)
			}
		}

		/// Lets the last row scroll clear of the button, SwiftUI insets don't reach pushed pages
		private func _updateRoom() {
			let isShown = TabBarPreferences.shared.extraTab != nil && BottomBarMetrics.shared.height == 0
			let room = isShown ? ExtraTabButton.size + ExtraTabButton.margin : 0
			guard let _container, _container.additionalSafeAreaInsets.bottom != room else { return }
			UIView.animate(withDuration: 0.3) {
				_container.additionalSafeAreaInsets.bottom = room
				_container.view.layoutIfNeeded()
			}
		}
	}
}

/// Sits over the whole navigation stack, so it stays on pushed pages and only makes room for bottom bars
private struct ExtraTabOverlay: ViewModifier {
	let tab: TabEnum?
	@ObservedObject private var _bottomBar = BottomBarMetrics.shared

	private var _shown: TabEnum? { _bottomBar.height > 0 ? nil : tab }

	func body(content: Content) -> some View {
		content
			.overlay {
				ZStack(alignment: .bottomTrailing) {
					Color.clear.allowsHitTesting(false)
					if let _shown { ExtraTabButton(tab: _shown).transition(.scale(scale: 0.5).combined(with: .opacity)) }
				}
				.animation(.smooth, value: _shown)
				.ignoresSafeArea(.keyboard)
			}
	}
}

/// Floats above the tab bar and drops next to it once it collapses
struct ExtraTabButton: View {
	static let size: CGFloat = 54
	static let margin: CGFloat = 12

	let tab: TabEnum
	private let _badges = TabBadges()
	@ObservedObject private var _downloads = DownloadStatus.shared
	@ObservedObject private var _collapse = TabBarCollapse.shared
	@State private var _home = CGRect.zero
	@State private var _suppressNextTap = false

	/// Mirrors the collapsed bar on the other side
	private var _offset: CGSize {
		guard let bar = _collapse.frame, _home != .zero else { return .zero }
		return CGSize(width: UIScreen.main.bounds.width - bar.midX - _home.midX, height: bar.midY - _home.midY)
	}

	var body: some View {
		Button {
			if _suppressNextTap { _suppressNextTap = false } else {
				TabSelectionObserver.shared.open(tab)
			}
		} label: {
			ExtraTabFace(tab: tab, badge: _badges.count(for: tab, downloads: _downloads.state), downloads: _downloads.state)
		}
		.buttonStyle(.plain)
		.simultaneousGesture(
			LongPressGesture(minimumDuration: 0.45).onEnded { _ in
				guard tab == .home,
					  UserDefaults.standard.object(forKey: "wasm.longPressHomeSettings") as? Bool ?? true
				else { return }
				_suppressNextTap = true
				UIImpactFeedbackGenerator(style: .medium).impactOccurred()
				TabSelectionObserver.shared.open(.settings)
			}
		)
		.accessibilityLabel(tab.title)
		.scaleEffect(_collapse.frame.map { $0.height / Self.size } ?? 1)
		.offset(_offset)
		.animation(.spring(response: 0.4, dampingFraction: 0.8), value: _collapse.frame)
		.background { TabBarFinder() }
		.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _home = $0 }
		.padding(.trailing, 20)
		.padding(.bottom, Self.margin)
	}
}

struct ExtraTabFace: View {
	let tab: TabEnum
	var badge = 0
	var downloads = DownloadStatus.State()

	private var _isRunning: Bool { tab == .downloads && downloads.isActive }
	private var _symbol: String { _isRunning ? downloads.phase.icon : tab.roundIcon }

	var body: some View {
		ZStack {
			if _isRunning {
				DownloadPhaseRing(tint: .primary, progress: downloads.progress, isWaiting: downloads.isWaiting, size: ExtraTabButton.size - 12)
					.transition(.scale(scale: 0.8).combined(with: .opacity))
			}
			Image(systemName: _symbol)
				.symbolVariant(.fill)
				.font(.system(size: _isRunning ? 17 : 22, weight: tab.roundIcon == tab.icon ? .medium : .semibold))
				.foregroundStyle(.primary)
				.id(_symbol)
				.transition(.scale(scale: 0.6).combined(with: .opacity))
		}
			.animation(.smooth, value: _isRunning)
			.animation(.smooth, value: _symbol)
			.frame(width: ExtraTabButton.size, height: ExtraTabButton.size)
			.contentShape(Circle())
			.modifier(FloatingSurface())
			.overlay(alignment: .topTrailing) {
				if badge > 0 {
					Text(verbatim: "\(badge)")
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(.white)
						.padding(.horizontal, 5)
						.frame(minWidth: 19, minHeight: 19)
						.background(.red, in: Capsule())
				}
			}
	}
}

/// Looks like the tab bar it belongs to
struct FloatingSurface: ViewModifier {
	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular.interactive(), in: .circle)
		} else {
			_material(content)
		}
		#else
		_material(content)
		#endif
	}

	private func _material(_ content: Content) -> some View {
		content
			.background(.regularMaterial, in: Circle())
			.overlay(Circle().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
			.shadow(color: .black.opacity(0.16), radius: 10, y: 4)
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
