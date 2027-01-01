//
//  AppRoute.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

/// Places widgets, Home Screen actions and ryuksign:// links can open
enum AppRoute: String, CaseIterable {
	case importApps = "import"
	case updates
	case downloads
	case downloadSettings
	case vpn
	case certificates
	case tabBar
	case premium = "premiumSettings"

	@MainActor
	func open() {
		switch self {
		case .importApps:
			TabSelectionObserver.shared.open(.library)
			Presentation.afterDismiss { FR.importAppsFromFiles() }
		case .updates:
			AppNavigationManager.shared.open(self, in: .sources)
		case .downloads:
			DownloadsNavigator.shared.open()
		case .certificates, .downloadSettings, .tabBar, .premium:
			AppNavigationManager.shared.open(self, in: .settings)
		case .vpn:
			guard BuiltInTunnel.isEnabled else { return AppNavigationManager.shared.open(self, in: .settings) }
			Task {
				await BuiltInTunnel.shared.waitUntilLoaded()
				// Widgets can't switch in place there
				if #unavailable(iOS 17.0), BuiltInTunnel.shared.status == .connected {
					await BuiltInTunnel.shared.stopAndWait()
					return Toast.info(.localized("VPN disconnected"), systemImage: "lock.shield")
				}
				do {
					try await BuiltInTunnel.shared.start()
					Toast.success(.localized("VPN connected"), systemImage: "lock.shield.fill")
				} catch {
					Toast.error(error.localizedDescription)
				}
			}
		}
	}

	var settingsRoute: SettingsRoute? {
		switch self {
		case .certificates: SettingsRoute(page: .certificates)
		case .vpn:
			// The VPN's own settings only show with IDevice
			SettingsRoute(page: .installation, focus: .localized(UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1 ? "Connect With" : "Installation Type"))
		case .downloadSettings: SettingsRoute(page: .downloads)
		case .tabBar: SettingsRoute(page: .tabBar)
		case .premium: SettingsRoute(page: .premium)
		case .importApps, .updates, .downloads: nil
		}
	}

	// MARK: Home Screen actions

	init?(_ item: UIApplicationShortcutItem) { self.init(rawValue: item.type) }

	@MainActor
	static func installShortcuts() {
		UIApplication.shared.shortcutItems = [
			_shortcut(.importApps, .localized("Import from Files"), "square.and.arrow.down"),
			_shortcut(.downloads, .localized("Downloads"), "arrow.down.circle"),
			_shortcut(.updates, .localized("App Updates"), "arrow.triangle.2.circlepath"),
			_shortcut(.certificates, .localized("Certificates"), "checkmark.seal")
		]
	}

	private static func _shortcut(_ route: AppRoute, _ title: String, _ icon: String) -> UIApplicationShortcutItem {
		UIApplicationShortcutItem(type: route.rawValue, localizedTitle: title, localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: icon))
	}
}

/// Only here for the Home Screen actions, SwiftUI has no hook for them
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
		guard let route = options.shortcutItem.flatMap(AppRoute.init) else { return }
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { route.open() }
	}

	func windowScene(_ scene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
		let route = AppRoute(item)
		route?.open()
		completionHandler(route != nil)
	}
}
