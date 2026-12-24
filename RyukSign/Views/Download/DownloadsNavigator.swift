//
//  DownloadsNavigator.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Where progress shows inside the app, on top of the Downloads tab
enum DownloadDisplay: String, CaseIterable {
	case floating, header, off

	static let key = "Feather.downloadDisplayMode"

	var title: String {
		switch self {
		case .floating: .localized("Floating Icon")
		case .header: .localized("Header")
		case .off: .localized("Off")
		}
	}

	func note(hasTab: Bool) -> String {
		switch self {
		case .floating: .localized("Drag it to either edge, or onto the cross to put it away.")
		case .header: .localized("A header at the top of the screen, swipe it to resize.")
		case .off where hasTab: .localized("Only the Downloads tab shows progress.")
		case .off: .localized("Nothing pops up in the app. Live Activities and notifications stay on.")
		}
	}
}

/// Behind the floating icon's menu, light mode is always white
enum DownloadMenuColor: String, CaseIterable {
	case darkGrey, greyish, system = "default"

	static let key = "Feather.downloadOverlayTheme"

	var title: String {
		switch self {
		case .darkGrey: .localized("Dark Grey")
		case .greyish: .localized("Greyish")
		case .system: .localized("System")
		}
	}

	var dark: Color {
		switch self {
		case .darkGrey: Color(white: 0.08)
		case .greyish: Color(white: 0.15)
		case .system: .black
		}
	}
}

@MainActor
final class DownloadsNavigator: ObservableObject {
	static let shared = DownloadsNavigator()

	/// The floating button and header step aside while the page is up
	@Published var isPageVisible = false {
		didSet { if isPageVisible { acknowledgeFailures() } }
	}

	private init() {}

	func open() {
		if !isPageVisible { TabSelectionObserver.shared.open(.downloads) }
	}

	/// Seen failures stay in the history, there's no need to keep pointing at them
	func acknowledgeFailures() {
		let manager = DownloadManager.shared
		let failures = manager.failedDownloads
		if !failures.isEmpty { manager.dismissRecent(failures) }
	}
}

struct DownloadsPageLink: View {
	let title: String

	var body: some View {
		Button { DownloadsNavigator.shared.open() } label: {
			HStack(spacing: 4) {
				Text(title)
				Image(systemName: "chevron.forward").imageScale(.small)
			}
			.font(.caption.weight(.semibold))
			.foregroundStyle(.secondary)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}
