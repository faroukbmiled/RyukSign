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
	func barPage(sizeClass: UserInterfaceSizeClass?) -> some View {
		// No floating tab ever: every visible tab (six maximum)
		// sits inside the native bar itself.
		Self.view(for: self)
			.environment(\.horizontalSizeClass, sizeClass)
			.background { HomeTabLongPressSetup() }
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
		}

		override func traitCollectionDidChange(_ previous: UITraitCollection?) {
			super.traitCollectionDidChange(previous)
			_updateBar()
		}


		/// The bar is the stock system bar again; clear any size-class
		/// override an older build left on it.
		private func _updateBar() {
			guard #available(iOS 17.0, *), let bar = _container?.tabBarController?.tabBar else { return }
			if bar.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
				bar.traitOverrides.remove(UITraitHorizontalSizeClass.self)
			}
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
