//
//  MenuAction.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// Optional long-press items, each case gets a toggle in settings
enum MenuAction: String, CaseIterable, Identifiable {
	case viewOnAppStore, updateSource, ignoreUpdates, scanApp, exportApp, offloadApp
	case scanTweak

	enum Menu: CaseIterable {
		case library, tweaks

		var title: String {
			switch self {
			case .library: .localized("Library")
			case .tweaks: .localized("Tweaks")
			}
		}
	}

	static let hiddenKey = "Feather.hiddenMenuActions"

	var id: String { rawValue }

	var menu: Menu {
		switch self {
		case .viewOnAppStore, .updateSource, .ignoreUpdates, .scanApp, .exportApp, .offloadApp: .library
		case .scanTweak: .tweaks
		}
	}

	var title: String {
		switch self {
		case .viewOnAppStore: .localized("View on App Store")
		case .updateSource: .localized("Update Source")
		case .ignoreUpdates: .localized("Ignore Updates")
		case .scanApp, .scanTweak: .localized("Scan for Escapes")
		case .exportApp: .localized("Export")
		case .offloadApp: .localized("Offload")
		}
	}

	var systemImage: String {
		switch self {
		case .viewOnAppStore: "bag"
		case .updateSource: "pin"
		case .ignoreUpdates: "bell.slash"
		case .scanApp, .scanTweak: "checkmark.shield"
		case .exportApp: "square.and.arrow.up"
		case .offloadApp: "arrow.up.bin"
		}
	}

	func isShown(in stored: String) -> Bool {
		!stored.split(separator: ",").contains { $0 == rawValue }
	}

	func toggled(in stored: String) -> String {
		var hidden = Set(stored.split(separator: ",").map(String.init))
		if hidden.remove(rawValue) == nil { hidden.insert(rawValue) }
		return hidden.sorted().joined(separator: ",")
	}
}
