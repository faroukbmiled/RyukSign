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
	case signingOptions
	case tweaks
	case installation
	case filesCompression
	case webManager
	case storage
	case history
	case logs
	case console
	case backup
	case reset

	static var available: [Self] { allCases.filter(\.isAvailable) }

	var isAvailable: Bool { self != .console || InstallConnection.hasDeveloperServices }

	var title: String {
		switch self {
		case .about: .localized("About %@", arguments: Bundle.main.name)
		case .appearance: .localized("Appearance")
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
		case .signingOptions: .localized("Signing Options")
		case .tweaks: .localized("Tweaks")
		case .installation: .localized("Installation")
		case .filesCompression: .localized("Files & Compression")
		case .webManager: .localized("Web Manager")
		case .storage: .localized("Storage")
		case .history: .localized("History")
		case .logs: .localized("Activity Logs")
		case .console: .localized("Console")
		case .backup: .localized("Backup & Restore")
		case .reset: .localized("Reset")
		}
	}

	var systemImage: String {
		switch self {
		case .about: "info.circle"
		case .appearance: "paintbrush"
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
		case .signingOptions: "signature"
		case .tweaks: TabEnum.tweaks.icon
		case .installation: "arrow.down.app"
		case .filesCompression: "archivebox"
		case .webManager: "externaldrive.badge.wifi"
		case .storage: "internaldrive"
		case .history: "clock"
		case .logs: "text.alignleft"
		case .console: "terminal"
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
		case .appIcon: []
		case .tabBar: ["Open On Launch", "Show Names", "Files", "Downloads"] + (TabBarPreferences.hasExtra ? ["Floating Tab", "Shrink While Scrolling"] : []) + ["Reset to Default"]
		case .notifications: ["Finished", "Needs Review", "Failed or Paused", "Success", "Info", "Errors", "Undo", "Color", "Shape", "Size", "Position", "Icon", "Countdown", "Duration", "When Busy", "Haptics", "History"]
		case .sources: ["Layout", "Store Cell Appearance", "Default View", "Hidden Apps", "Show App Counts", "News in All Repositories", "User-Agent", "GitHub Tokens", "Keep Sources Offline", "Refresh"]
		case .premium: (CleanupRules.isAvailable ? ["Clean Apps"] : []) + (CleanupRules.hidesListings ? ["Curated Catalog"] : [])
		case .downloads: ["Show Progress", "Icon Size", "Menu Color", "Fit Menu to Downloads", "Starts As", "Show in Sources Tab", "Downloads Tab", "Keep Recent Downloads"]
		case .selfUpdates: ["All Versions", "Automatic Update Checks", "Install Method", "Signing Certificate"]
		case .appUpdates: ["Check on Launch", "Show in Library", "Show Updates as Tab", "Keep Updates Tab on Top", "Update Count Badge", "Update From", "Skip Choice for One Source", "Group by App", "Show Update All", "Ignored Updates"]
		case .certificates: ["Expiry Reminders"]
		case .signingOptions: ["Presets", "Display Names", "Identifiers", "Library Identifiers", "Show Logs While Signing", "PPQ Protection", "Merge Entitlements", "Keychain Isolation", "Block Sandbox Escape", "Remove App Groups", "Scan Before Signing", "Minimum Requirement", "Signing Type", "Injection Path", "Injection Folder", "Inject into Extensions", "Replace Existing Tweaks", "File Sharing", "iTunes File Sharing", "Pro Motion", "Game Mode", "iPad Fullscreen", "Fix File Picker", "Always Remove", "Remove URL Scheme", "Remove Extensions", "Remove Provisioning", "Force Localize", "Auto Sign", "Install After Signing", "Delete After Signing", "Replace Substrate with ElleKit", "Disable Liquid Glass", "Enable iPhone Duo Support"]
		case .tweaks: []
		case .installation: ["Installation Type", "Connect With", "Use Server on Mobile Data"]
		case .filesCompression: ["Compression Level", "Compression Engine", "Show Sheet when Exporting", "Remember Last Export Location", "Import Folders"]
		case .webManager: ["Enable Server", "Port", "Require Password", "Keep Alive"]
		case .storage: ["Free Up Space", "Automatic Cleanup"]
		case .history: []
		case .logs, .console: []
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
		case .signingOptions: ConfigurationView()
		case .tweaks: TweakLibraryList().navigationTitle(.localized("Tweaks"))
		case .installation: InstallationView()
		case .filesCompression: FilesCompressionView()
		case .webManager: WebManagerView()
		case .storage: StorageView()
		case .history: InstallHistoryView()
		case .logs: LogsHistoryView()
		case .console: ConsoleView()
		case .backup: BackupView()
		case .reset: ResetView()
		}
	}
}
