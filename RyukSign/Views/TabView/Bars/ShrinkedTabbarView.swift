//
//  ShrinkedTabbarView.swift
//  RyukSign
//
//  Shrinked tab bar: a compact floating pill with the selected tab
//  highlighted in its own capsule, plus one separate circular tab
//  beside it (user-picked in Tab Bar settings, Search by default).
//

import SwiftUI

struct ShrinkedTabbarView: View {
	@ObservedObject private var _selection = TabSelectionObserver.shared
	@ObservedObject private var _prefs = TabBarPreferences.shared
	@Environment(\.horizontalSizeClass) private var _sizeClass
	private let _badges = TabBadges()
	@ObservedObject private var _downloads = DownloadStatus.shared.bar
	@State private var _suppressNextTap = false

	private var _selected: TabEnum {
		_prefs.shrinkedSelectableTabs.contains(_selection.selectedTab)
			? _selection.selectedTab
			: (_prefs.shrinkedPillTabs.first ?? .home)
	}

	var body: some View {
		ZStack {
			// Every selectable page stays alive so navigation state
			// survives tab switches, like the native TabView.
			ForEach(_prefs.shrinkedSelectableTabs, id: \.self) { tab in
				tab.barPage(extra: nil, sizeClass: _sizeClass)
					.environmentObject(_selection)
					.opacity(tab == _selected ? 1 : 0)
					.allowsHitTesting(tab == _selected)
					.accessibilityHidden(tab != _selected)
			}
		}
		.safeAreaInset(edge: .bottom) {
			Color.clear.frame(height: 74)
		}
		.overlay(alignment: .bottom) {
			HStack(alignment: .center, spacing: 12) {
				_pill
				_separateButton
			}
			.padding(.horizontal, 16)
			.padding(.bottom, 8)
			.ignoresSafeArea(.keyboard)
		}
		.animation(.smooth, value: _selected)
	}

	private var _pill: some View {
		HStack(spacing: 2) {
			ForEach(_prefs.shrinkedPillTabs, id: \.self) { tab in
				_pillItem(tab)
			}
		}
		.padding(5)
		.modifier(ShrinkedSurface(shape: Capsule()))
	}

	private func _pillItem(_ tab: TabEnum) -> some View {
		let isSelected = tab == _selected
		return Button {
			_tap(tab)
		} label: {
			VStack(spacing: 2) {
				Image(systemName: tab.icon)
					.font(.system(size: 20, weight: .medium))
				if _prefs.showsNames {
					Text(tab.title)
						.font(.system(size: 10, weight: .medium))
						.lineLimit(1)
				}
			}
			.foregroundStyle(isSelected ? Color.accentColor : Color.primary)
			.frame(maxWidth: .infinity)
			.padding(.vertical, _prefs.showsNames ? 7 : 11)
			.background {
				if isSelected {
					Capsule().fill(Color.primary.opacity(0.12))
				}
			}
			.contentShape(Capsule())
			.overlay(alignment: .topTrailing) { _badge(tab) }
		}
		.buttonStyle(.plain)
		.simultaneousGesture(_homeLongPress(tab))
		.accessibilityLabel(tab.title)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}

	private var _separateButton: some View {
		let tab = _prefs.shrinkedSeparateTab
		let isSelected = tab == _selected
		return Button {
			_tap(tab)
		} label: {
			Image(systemName: tab.roundIcon)
				.font(.system(size: 22, weight: .medium))
				.foregroundStyle(isSelected ? Color.accentColor : Color.primary)
				.frame(width: 58, height: 58)
				.contentShape(Circle())
				.overlay(alignment: .topTrailing) { _badge(tab) }
		}
		.buttonStyle(.plain)
		.modifier(ShrinkedSurface(shape: Circle()))
		.simultaneousGesture(_homeLongPress(tab))
		.accessibilityLabel(tab.title)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}

	@ViewBuilder
	private func _badge(_ tab: TabEnum) -> some View {
		let count = _badges.count(for: tab, downloads: _downloads.state)
		if count > 0 {
			Text(verbatim: "\(count)")
				.font(.system(size: 11, weight: .semibold))
				.foregroundStyle(.white)
				.padding(.horizontal, 5)
				.frame(minWidth: 18, minHeight: 18)
				.background(.red, in: Capsule())
				.offset(x: 2, y: -2)
		}
	}

	private func _tap(_ tab: TabEnum) {
		if _suppressNextTap {
			_suppressNextTap = false
			return
		}
		if tab == _selection.selectedTab, tab == .sources {
			_selection.sourcesRetapped.toggle()
		}
		_selection.presentedTab = nil
		_selection.selectedTab = tab
	}

	/// Long-pressing Home opens Settings, same as the standard bar.
	private func _homeLongPress(_ tab: TabEnum) -> some Gesture {
		LongPressGesture(minimumDuration: 0.45).onEnded { _ in
			guard tab == .home,
				  UserDefaults.standard.object(forKey: TabBarPreferences.longPressHomeSettingsKey) as? Bool ?? true
			else { return }
			_suppressNextTap = true
			UIImpactFeedbackGenerator(style: .medium).impactOccurred()
			TabSelectionObserver.shared.open(.settings)
		}
	}
}

/// Glass on iOS 26, material before that, matching the floating tab.
private struct ShrinkedSurface<S: InsettableShape>: ViewModifier {
	let shape: S

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular.interactive(), in: shape)
		} else {
			_material(content)
		}
		#else
		_material(content)
		#endif
	}

	private func _material(_ content: Content) -> some View {
		content
			.background(.regularMaterial, in: shape)
			.overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
			.shadow(color: Color.black.opacity(0.16), radius: 10, y: 4)
	}
}
