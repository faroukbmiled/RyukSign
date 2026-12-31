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
	case downloads
	case selfUpdates
	case appUpdates
	case library
	case certificates
	case reSignApps
	case signingOptions
	case tweaks
	case converter
	case repoMaker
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
		case .downloads: .localized("Downloads")
		case .selfUpdates: .localized("WasmSign Updates")
		case .appUpdates: .localized("App Updates")
		case .library: .localized("Library")
		case .certificates: .localized("Certificates")
		case .reSignApps: .localized("Re-sign Apps")
		case .signingOptions: .localized("Signing Options")
		case .tweaks: .localized("Tweaks")
		case .converter: .localized("Deb / Dylib Converter")
		case .repoMaker: .localized("Repo Maker")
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

	/// Cute, simple outline SF Symbols (modern Apple style),
	/// drawn in the row colour on a soft tint of it — see
	/// SettingsIconTile, which adapts tint depth to
	/// light/dark mode. No filled glyphs.
	var systemImage: String {
		switch self {
		case .about: "info.circle"
		case .appearance: "paintpalette"
		case .language: "globe"
		case .appIcon: "app.dashed"
		case .tabBar: "rectangle.split.3x1"
		case .notifications: "bell.badge"
		case .confirmations: "hand.raised"
		case .sources: "square.stack.3d.up"
		case .downloads: "arrow.down.circle"
		case .selfUpdates: "arrow.triangle.2.circlepath"
		case .appUpdates: "app.badge.checkmark"
		case .library: "books.vertical"
		case .certificates: "checkmark.seal"
		case .reSignApps: "arrow.2.squarepath"
		case .signingOptions: "signature"
		case .tweaks: "wrench.and.screwdriver"
		case .converter: "arrow.triangle.2.circlepath"
		case .repoMaker: "shippingbox"
		case .installation: "arrow.down.app"
		case .filesCompression: "archivebox"
		case .webManager: "externaldrive.badge.wifi"
		case .storage: "internaldrive"
		case .history: "clock"
		case .logs: "list.bullet.rectangle"
		case .backup: "clock.arrow.circlepath"
		case .reset: "trash"
		}
	}

	/// Symbol/tint colour per page, from Apple's system
	/// palette — one harmonious colour per row, adapted to
	/// light/dark by SettingsIconTile.
	var iconColor: Color {
		switch self {
		case .about, .tabBar, .storage, .logs: .gray
		case .appearance, .signingOptions: .purple
		case .language, .downloads, .installation, .selfUpdates: .blue
		case .appIcon: .pink
		case .notifications, .reset: .red
		case .confirmations, .reSignApps, .tweaks, .filesCompression: .orange
		case .sources, .webManager, .converter, .repoMaker: .teal
		case .appUpdates, .certificates, .backup, .library: .green
		case .history: .indigo
		}
	}

	/// Each title needs a matching `settingsAnchor` in its page.
	var settings: [String] {
		if self == .confirmations { return Confirmation.allCases.map(\.title) + [.localized("Single Items")] }
		let keys: [String] = switch self {
		case .about, .confirmations: []
		case .appearance: ["Glass Transparency", "Hero Style", "Hero Auto-Change", "Custom Background", "Dynamic Icons", "Tinted Icons", "Menu Items", "Enable Liquid Glass"]
		case .appIcon, .language: []
		case .tabBar: ["Glass Transparency", "Open On Launch", "Separate Tab", "Separate Circular Tab", "Update Count Badge", "Show Names", "Home Tab", "Profile Button", "Long-Press Home for Settings", "Home", "Sources", "Library", "Tweaks", "Files", "Downloads", "Settings"] + (TabBarPreferences.isPhone ? ["Shrink While Scrolling"] : []) + ["Reset to Default"]
		case .notifications: ["Keep WasmSign Running", "Method", "Finished", "Needs Review", "Failed or Paused", "Success", "Info", "Errors", "Undo", "Color", "Shape", "Size", "Position", "Icon", "Countdown", "Duration", "When Busy", "Haptics", "History"]
		case .sources: ["Hero Sources", "Top 10 Apps Sources", "Top 10 Games Sources", "Layout", "Store Cell Appearance", "Default View", "Hidden Apps", "Show App Counts", "News in All Repositories", "GitHub Token", "User-Agent", "Keep Sources Offline", "Refresh"]
		case .downloads: ["Show Progress", "Icon Size", "Menu Color", "Fit Menu to Downloads", "Starts As", "Show in Sources Tab", "Downloads Tab", "Keep Recent Downloads"]
		case .selfUpdates: ["All Versions", "Automatic Update Checks", "Install Method", "Signing Certificate"]
		case .appUpdates: ["Check on Launch", "Show in Library", "Show Updates as Tab", "Keep Updates Tab on Top", "Update Count Badge", "Update From", "Skip Choice for One Source", "Group by App", "Show Update All", "Update Notifications", "Library App Updates", "New Source Releases", "GitHub Source Releases", "Background Notifications", "Ignored Updates"]
		case .library: ["Library Rows", "Show Bundle ID", "Sorted by", "Show in Library", "History"]
		case .certificates: ["Revocation Alerts"]
		case .reSignApps: ["Move To Certificate", "Re-sign Apps"]
		case .signingOptions: ["Presets", "Display Names", "Identifiers", "Library Identifiers", "Show Logs While Signing", "PPQ Protection", "Merge Entitlements", "Keychain Isolation", "Block Sandbox Escape", "Remove App Groups", "Scan Before Signing", "Minimum Requirement", "Signing Type", "Injection Path", "Injection Folder", "Inject into Extensions", "Replace Existing Tweaks", "File Sharing", "iTunes File Sharing", "Pro Motion", "Game Mode", "iPad Fullscreen", "Fix File Picker", "Remove URL Scheme", "Remove Extensions", "Remove Provisioning", "Auto Sign", "Install After Signing", "Delete After Signing", "Replace Substrate with ElleKit", "Disable Liquid Glass", "Enable iPhone Duo Support"]
		case .tweaks: []
		case .converter: ["Deb / Dylib Converter"]
		case .repoMaker: ["Repo Maker"]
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
		case .downloads: DownloadsSettingsView()
		case .selfUpdates: UpdatesSettingsView()
		case .appUpdates: AppUpdatesSettingsView()
		case .library: LibrarySettingsView()
		case .certificates: CertificatesView()
		case .reSignApps: ReSignAppsView()
		case .signingOptions: ConfigurationView()
		case .tweaks: TweakLibraryList().navigationTitle(String.localized("Tweaks"))
		case .converter: DebDylibConverterView()
		case .repoMaker: RepoMakerView()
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
