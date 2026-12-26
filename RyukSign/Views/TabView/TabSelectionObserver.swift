//
//  TabSelectionObserver.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine

final class TabSelectionObserver: ObservableObject {
	static let shared = TabSelectionObserver()

	@Published var selectedTab = TabBarPreferences.shared.resolvedLaunchTab
	/// The extra tab, or a hidden one something links to
	@Published var presentedTab: TabEnum?
	@Published var highlightedAppUUID: String?
	@Published var sourcesRetapped = false
	/// Sidebar pages don't change `selectedTab`, so opening the same tab again needs its own signal
	let opened = PassthroughSubject<TabEnum, Never>()

	/// A sheet asked for while a menu was open never shows but stays set
	var isSheetVisible = false

	private var _highlightTimer: Timer?

	func open(_ tab: TabEnum) {
		if TabBarPreferences.shared.barTabs.contains(tab) {
			presentedTab = nil
			selectedTab = tab
			opened.send(tab)
		} else if isSheetVisible {
			presentedTab = tab
		} else {
			Presentation.afterDismiss { [self] in
				presentedTab = nil
				DispatchQueue.main.async { self.presentedTab = tab }
			}
		}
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
