//
//  WhatsNew.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct WhatsNewItem {
	let page: SettingsPage
	var setting: String?
	let release: String
	var isAvailable: () -> Bool = { true }

	var id: String { "\(release)|\(page)|\(setting ?? "")" }
}

extension WhatsNewItem {
	// Tags expire on their own once the app moves past `release`, so this list never needs pruning
	static let all: [WhatsNewItem] = [
		WhatsNewItem(page: .tabBar, setting: "tab.files", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.downloads", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.extra", release: "4.8") { TabBarPreferences.hasExtra },
		WhatsNewItem(page: .tabBar, setting: "tab.names", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.collapses", release: "4.8") {
			if #available(iOS 26.0, *) { TabBarPreferences.hasExtra } else { false }
		},
		WhatsNewItem(page: .installation, setting: "connection", release: "4.8") {
			InstallConnection.available.count > 1 && UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1
		},
		WhatsNewItem(page: .installation, setting: "serverOnMobileData", release: "4.8") {
			UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1
		},
		WhatsNewItem(page: .sources, setting: "sourcesLayout", release: "4.8"),
		WhatsNewItem(page: .sources, setting: "sourcesHome", release: "4.8"),
		WhatsNewItem(page: .sources, setting: "hiddenApps", release: "4.8"),
		WhatsNewItem(page: .appUpdates, setting: SourceTabBarView.pinsKey, release: "4.8") {
			UserDefaults.standard.bool(forKey: "Feather.sourcesShowUpdatesAsTab")
		},
		WhatsNewItem(page: .appIcon, release: "4.8"),
		WhatsNewItem(page: .confirmations, release: "4.8"),
		WhatsNewItem(page: .downloads, setting: DownloadBubble.sizeKey, release: "4.8") {
			UserDefaults.standard.string(forKey: DownloadDisplay.key) ?? DownloadDisplay.floating.rawValue == DownloadDisplay.floating.rawValue
		},
		WhatsNewItem(page: .notifications, setting: DownloadAlert.finished.key, release: "4.8"),
		WhatsNewItem(page: .notifications, setting: DownloadAlert.review.key, release: "4.8"),
		WhatsNewItem(page: .notifications, setting: DownloadAlert.problem.key, release: "4.8"),
		WhatsNewItem(page: .notifications, setting: "toastColor", release: "4.8"),
		WhatsNewItem(page: .notifications, setting: "toastShape", release: "4.8"),
		WhatsNewItem(page: .notifications, setting: "toastIcon", release: "4.8"),
		WhatsNewItem(page: .signingOptions, setting: "removeExtensions", release: "4.8"),
		WhatsNewItem(page: .storage, setting: "offload", release: "4.8"),
		WhatsNewItem(page: .appIcon, release: "4.9"),
		WhatsNewItem(page: .certificates, release: "4.9"),
		WhatsNewItem(page: .sources, setting: "gitHubTokens", release: "4.9"),
		WhatsNewItem(page: .sources, setting: "hiddenApps", release: "4.9"),
		WhatsNewItem(page: .appearance, setting: MenuAction.openWithJIT.rawValue, release: "4.9") { MenuAction.openWithJIT.isAvailable },
		WhatsNewItem(page: .appearance, setting: MenuAction.updateSource.rawValue, release: "4.9"),
		WhatsNewItem(page: .premium, setting: "curatedCatalog", release: "4.9") { CleanupRules.hidesListings },
		WhatsNewItem(page: .premium, setting: "cleanApps", release: "4.9") { CleanupRules.isAvailable },
		WhatsNewItem(page: .signingOptions, setting: "alwaysRemove", release: "4.9"),
		WhatsNewItem(page: .console, release: "4.9") { SettingsPage.console.isAvailable }
	]
}

final class WhatsNew: ObservableObject {
	static let shared = WhatsNew()

	private static let _seenKey = "RyukSign.whatsNewSeen"
	private let _release = Bundle.main.version.split(separator: ".").prefix(2).joined(separator: ".")

	@Published private(set) var seen: Set<String>

	private init() {
		seen = Set(UserDefaults.standard.stringArray(forKey: Self._seenKey) ?? [])
	}

	private var _unseen: [WhatsNewItem] {
		WhatsNewItem.all.filter { $0.release == _release && !seen.contains($0.id) && $0.isAvailable() }
	}

	func isNew(_ page: SettingsPage) -> Bool {
		_unseen.contains { $0.page == page }
	}

	func isNew(setting: String) -> Bool {
		_unseen.contains { $0.setting == setting }
	}

	func markSeen(_ page: SettingsPage) {
		_markSeen(_unseen.filter { $0.page == page && $0.setting == nil })
	}

	func markSeen(setting: String) {
		_markSeen(_unseen.filter { $0.setting == setting })
	}

	private func _markSeen(_ items: [WhatsNewItem]) {
		guard !items.isEmpty else { return }
		seen.formUnion(items.map(\.id))
		UserDefaults.standard.set(Array(seen), forKey: Self._seenKey)
	}
}

struct NewTag: View {
	@ObservedObject private var _whatsNew = WhatsNew.shared

	private let _page: SettingsPage?
	private let _setting: String?
	@State private var _wasVisible = false

	init(_ page: SettingsPage) { (_page, _setting) = (page, nil) }
	init(setting: String) { (_page, _setting) = (nil, setting) }

	private var _isNew: Bool {
		_setting.map(_whatsNew.isNew(setting:)) ?? _page.map(_whatsNew.isNew) ?? false
	}

	var body: some View {
		if _isNew {
			Text(.localized("NEW"))
				.font(.caption2.weight(.heavy))
				.foregroundStyle(.white)
				.padding(.horizontal, 6)
				.padding(.vertical, 2)
				.background(Color.accentColor, in: Capsule())
				// Lists also build rows that never reach the screen
				.onGeometryChange(for: Bool.self) {
					UIScreen.main.bounds.insetBy(dx: 0, dy: 80).intersects($0.frame(in: .global))
				} action: {
					if $0 { _wasVisible = true }
				}
				.onDisappear {
					if _wasVisible { _setting.map(_whatsNew.markSeen(setting:)) }
				}
		}
	}
}
