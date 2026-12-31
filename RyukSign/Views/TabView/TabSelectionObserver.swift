//
//  TabSelectionObserver.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

final class TabSelectionObserver: ObservableObject {
	static let shared = TabSelectionObserver()

	@Published var selectedTab = TabBarPreferences.shared.resolvedLaunchTab
	/// The extra tab, or a hidden one something links to
	@Published var presentedTab: TabEnum?
	@Published var showLibrarySettings = false
	@Published var showSourcesSettings = false
	@Published var highlightedAppUUID: String?
	@Published var sourcesRetapped = false
	/// Tapping Home while already on Home: scroll Home to top.
	@Published var homeRetapped = false
	/// A shared .dylib/.deb landed in Saved: Tweaks opens on Saved.
	@Published var tweaksSavedRequested = false

	/// A sheet asked for while a menu was open never shows but stays set
	var isSheetVisible = false

	private var _highlightTimer: Timer?

	func open(_ tab: TabEnum) {
		let prefs = TabBarPreferences.shared
		if prefs.barTabs.contains(tab) {
			presentedTab = nil
			selectedTab = tab
		} else if isSheetVisible {
			presentedTab = tab
		} else {
			Presentation.afterDismiss { [self] in
				presentedTab = nil
				DispatchQueue.main.async { self.presentedTab = tab }
			}
		}
	}

	func openTweaksSaved() {
		tweaksSavedRequested = true
		open(.tweaks)
	}

	func navigateToLibraryWithHighlight(uuid: String) {
		highlightedAppUUID = uuid
		DispatchQueue.main.async { self.open(.library) }

		_highlightTimer?.invalidate()
		_highlightTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
			withAnimation(.easeOut(duration: 0.3)) { self?.highlightedAppUUID = nil }
		}
	}
}
