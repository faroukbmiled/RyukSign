//
//  SettingsPage.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct SettingsRoute: Hashable {
	let page: SettingsPage
	var focus: String?
}

enum SettingsPage: CaseIterable {
	case about
	case appearance
	case language
	case appIcon
	case tabBar
	case notifications
	case confirmations
	case sources
	case premium
	case downloads
	case selfUpdates
	case appUpdates
	case certificates
	case reSignApps
	case signingOptions
	case tweaks
	case installation
	case filesCompression
	case webManager
	case storage
	case history
	case logs
	case backup
	case reset

	var title: String {
		switch self {
		case .about: .localized("About %@", arguments: Bundle.main.name)
		case .appearance: .localized("Appearance")
		case .language: .localized("Language")
		case .appIcon: .localized("App Icon")
		case .tabBar: .localized("Tab Bar")
		case .notifications: .localized("Notifications")
		case .confirmations: .localized("Confirmations")
		case .sources: .localized("Sources")
		case .premium: .localized("Premium RyukSign")
		case .downloads: .localized("Downloads")
		case .selfUpdates: .localized("RyukSign Updates")
		case .appUpdates: .localized("App Updates")
		case .certificates: .localized("Certificates")
		case .reSignApps: .localized("Re-sign Apps")
		case .signingOptions: .localized("Signing Options")
		case .tweaks: .localized("Tweaks")
		case .installation: .localized("Installation")
		case .filesCompression: .localized("Files & Compression")
		case .webManager: .localized("Web Manager")
		case .storage: .localized("Storage")
		case .history: .localized("History")
		case .logs: .localized("Activity Logs")
		case .backup: .localized("Backup & Restore")
		case .reset: .localized("Reset")
		}
	}

	var systemImage: String {
		switch self {
		case .about: "info.circle"
		case .appearance: "paintbrush"
		case .language: "globe"
		case .appIcon: "app.badge"
		case .tabBar: "squares.below.rectangle"
		case .notifications: "bell.badge"
		case .confirmations: "hand.raised"
		case .sources: TabEnum.sources.icon
		case .premium: "crown"
		case .downloads: "arrow.down.circle"
		case .selfUpdates: "arrow.triangle.2.circlepath"
		case .appUpdates: "app.badge.checkmark"
		case .certificates: "checkmark.seal"
		case .reSignApps: "arrow.2.squarepath"
		case .signingOptions: "signature"
		case .tweaks: TabEnum.tweaks.icon
		case .installation: "arrow.down.app"
		case .filesCompression: "archivebox"
		case .webManager: "externaldrive.badge.wifi"
		case .storage: "internaldrive"
		case .history: "clock"
		case .logs: "text.alignleft"
		case .backup: "clock.arrow.circlepath"
		case .reset: "trash"
		}
	}

	/// Each title needs a matching `settingsAnchor` in its page.
	var settings: [String] {
		if self == .confirmations { return Confirmation.allCases.map(\.title) + [.localized("Single Items")] }
		let keys: [String] = switch self {
		case .about, .confirmations: []
		case .appearance: ["Dynamic Icons", "Tinted Icons", "Menu Items", "Enable Liquid Glass"]
		case .appIcon, .language: []
		case .tabBar: ["Open On Launch", "Update Count Badge", "Show Names", "Home", "Sources", "Library", "Tweaks", "Files", "Downloads", "Settings"] + (TabBarPreferences.hasExtra ? ["Floating Tab", "Shrink While Scrolling"] : []) + ["Reset to Default"]
		case .notifications: ["Finished", "Needs Review", "Failed or Paused", "Success", "Info", "Errors", "Undo", "Color", "Shape", "Size", "Position", "Icon", "Countdown", "Duration", "When Busy", "Haptics", "History"]
		case .sources: ["Layout", "Store Cell Appearance", "Default View", "Hidden Apps", "Show App Counts", "News in All Repositories", "GitHub Token", "User-Agent", "Keep Sources Offline", "Refresh"]
		case .premium: []
		case .downloads: ["Show Progress", "Icon Size", "Menu Color", "Fit Menu to Downloads", "Starts As", "Show in Sources Tab", "Downloads Tab", "Keep Recent Downloads"]
		case .selfUpdates: ["All Versions", "Automatic Update Checks", "Install Method", "Signing Certificate"]
		case .appUpdates: ["Check on Launch", "Show in Library", "Show Updates as Tab", "Keep Updates Tab on Top", "Update Count Badge", "Update From", "Skip Choice for One Source", "Group by App", "Show Update All", "Update Notifications", "Library App Updates", "New Source Releases", "GitHub Source Releases", "Background Notifications", "Ignored Updates"]
		case .certificates: ["Expiry Reminders"]
		case .reSignApps: ["Move To Certificate", "Re-sign Apps"]
		case .signingOptions: ["Presets", "Display Names", "Identifiers", "Library Identifiers", "Show Logs While Signing", "PPQ Protection", "Merge Entitlements", "Keychain Isolation", "Block Sandbox Escape", "Remove App Groups", "Scan Before Signing", "Minimum Requirement", "Signing Type", "Injection Path", "Injection Folder", "Inject into Extensions", "Replace Existing Tweaks", "File Sharing", "iTunes File Sharing", "Pro Motion", "Game Mode", "iPad Fullscreen", "Fix File Picker", "Remove URL Scheme", "Remove Extensions", "Remove Provisioning", "Force Localize", "Auto Sign", "Install After Signing", "Delete After Signing", "Replace Substrate with ElleKit", "Disable Liquid Glass", "Enable iPhone Duo Support"]
		case .tweaks: []
		case .installation: ["Installation Type", "Connect With", "Use Server on Mobile Data"]
		case .filesCompression: ["Compression Level", "Compression Engine", "Show Sheet when Exporting", "Remember Last Export Location", "Import Folders"]
		case .webManager: ["Enable Server", "Port", "Require Password", "Keep Alive"]
		case .storage: ["Free Up Space", "Automatic Cleanup"]
		case .history: []
		case .logs: []
		case .backup: ["Create Backup", "Restore from Backup"]
		case .reset: ["Reset Work Cache", "Reset Network Cache", "Reset Sources", "Reset Signed Apps", "Reset Imported Apps", "Reset Tweaks", "Reset Certificates", "Reset Settings", "Reset All"]
		}
		return keys.map { .localized($0) }
	}

	@ViewBuilder
	var destination: some View {
		switch self {
		case .about: AboutView()
		case .appearance: AppearanceView()
		case .language: LanguageSettingsView()
		case .appIcon: AppIconView()
		case .tabBar: TabBarSettingsView()
		case .notifications: ToastSettingsView()
		case .confirmations: ConfirmationsView()
		case .sources: SourcesSettingsView()
		case .premium: PremiumSettingsView()
		case .downloads: DownloadsSettingsView()
		case .selfUpdates: UpdatesSettingsView()
		case .appUpdates: AppUpdatesSettingsView()
		case .certificates: CertificatesView()
		case .reSignApps: ReSignAppsView()
		case .signingOptions: ConfigurationView()
		case .tweaks: TweakLibraryList().navigationTitle(.localized("Tweaks"))
		case .installation: InstallationView()
		case .filesCompression: FilesCompressionView()
		case .webManager: WebManagerView()
		case .storage: StorageView()
		case .history: InstallHistoryView()
		case .logs: LogsHistoryView()
		case .backup: BackupView()
		case .reset: ResetView()
		}
	}
}
