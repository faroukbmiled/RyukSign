//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//
import SwiftUI
import NimbleViews

enum TabEnum: String, CaseIterable, Hashable, Codable, Identifiable {
	case home
	case search
	case sources
	case library
	case tweaks
	case files
	case downloads
	case settings
	case certificates

	var id: Self { self }

	var title: String {
		switch self {
		case .home:        	return .localized("Home")
		case .search:      	return .localized("Search")
		case .sources:     	return .localized("Sources")
		case .library: 		return .localized("Library")
		case .tweaks: 		return .localized("Tweaks")
		case .files: 		return .localized("Files")
		case .downloads: 	return .localized("Downloads")
		case .settings: 	return .localized("Settings")
		case .certificates:	return .localized("Certificates")
		}
	}

	var icon: String {
		switch self {
		case .home: 		return "house.fill"
		case .search: 		return "magnifyingglass"
		case .sources: 		return "square.stack.3d.up"
		case .library: 		return "square.grid.2x2"
		case .tweaks: 		return "wrench.and.screwdriver"
		case .files: 		return "folder"
		case .downloads: 	return "arrow.down.circle"
		case .settings: 	return "gearshape"
		case .certificates: return "person.text.rectangle"
		}
	}

	/// For round buttons, where a circle would sit inside another one
	var roundIcon: String { self == .downloads ? "arrow.down" : icon }

	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
		case .home: HomeView()
		case .search: SearchTabView()
		case .sources: SourcesView()
		case .library: LibraryView()
		case .tweaks: TweaksView()
		case .files: FilesView()
		case .downloads: DownloadsView()
		case .settings: SettingsView()
		case .certificates: NBNavigationView(String.localized("Certificates")) { CertificatesView() }
		}
	}

	static var defaultTabs: [TabEnum] {
		return [
			.home,
			.search,
			.sources,
			.library,
			.tweaks,
			.files,
			.downloads,
			.settings
		]
	}
	
	static var customizableTabs: [TabEnum] {
		return [
			.certificates
		]
	}
}
