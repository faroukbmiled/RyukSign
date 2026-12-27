//
//  HomePreferences.swift
//  RyukSign
//
//  Home customization: section order/visibility plus apps, sources and
//  Telegram channels hidden from Home only. Hiding here never touches
//  Sources/Library — the global hide lives in SourceCollections.
//

import SwiftUI

/// One reorderable/hideable block on Home. The certificate strip and the
/// downloading strip are fixed utility rows and are not sections.
enum HomeSectionID: String, CaseIterable, Identifiable {
	case featured
	case updates
	case suggested
	case recentlyAdded
	case todayNews
	case topSources
	case gitHub
	case telegram
	case topApps

	var id: String { rawValue }

	var title: String {
		switch self {
		case .featured: return .localized("Featured")
		case .updates: return .localized("Updates Available")
		case .suggested: return .localized("Suggested for You")
		case .recentlyAdded: return .localized("Recently Added")
		case .todayNews: return .localized("Today")
		case .topSources: return .localized("Newest From Your Top Sources")
		case .gitHub: return .localized("GitHub Releases")
		case .telegram: return .localized("Telegram")
		case .topApps: return .localized("Top Apps")
		}
	}

	var systemImage: String {
		switch self {
		case .featured: return "sparkles"
		case .updates: return "arrow.triangle.2.circlepath"
		case .suggested: return "wand.and.stars"
		case .recentlyAdded: return "clock.arrow.circlepath"
		case .todayNews: return "newspaper"
		case .topSources: return "square.stack.3d.up"
		case .gitHub: return "chevron.left.forwardslash.chevron.right"
		case .telegram: return "paperplane"
		case .topApps: return "chart.bar"
		}
	}

	/// Editorial default order, App Store Today/Apps spirit: the big
	/// story first, then what's actionable, then browsing shelves.
	static let defaultOrder: [HomeSectionID] = [
		.featured, .updates, .suggested, .recentlyAdded, .todayNews,
		.topSources, .gitHub, .telegram, .topApps,
	]
}

@MainActor
final class HomePreferences: ObservableObject {
	static let shared = HomePreferences()

	@Published private(set) var order: [HomeSectionID]
	@Published private(set) var hiddenSections: Set<HomeSectionID>
	/// `SourceCollections.appKey` values ("source|bundleID").
	@Published private(set) var hiddenApps: Set<String>
	/// Source keys: repository id, falling back to its name.
	@Published private(set) var hiddenSources: Set<String>
	@Published private(set) var hiddenChannels: Set<Int64>

	private enum Key {
		static let order = "RyukSign.home.sectionOrder"
		static let hiddenSections = "RyukSign.home.hiddenSections"
		static let hiddenApps = "RyukSign.home.hiddenApps"
		static let hiddenSources = "RyukSign.home.hiddenSources"
		static let hiddenChannels = "RyukSign.home.hiddenChannels"
	}

	private let _defaults = UserDefaults.standard

	private init() {
		let savedOrder = (_defaults.stringArray(forKey: Key.order) ?? [])
			.compactMap(HomeSectionID.init(rawValue:))
		// Stale ids dropped, sections added later slot in at their
		// default position instead of vanishing or jumping to the end.
		var merged = savedOrder
		for (index, section) in HomeSectionID.defaultOrder.enumerated()
		where !merged.contains(section) {
			merged.insert(section, at: min(index, merged.endIndex))
		}
		order = merged
		hiddenSections = Set((_defaults.stringArray(forKey: Key.hiddenSections) ?? [])
			.compactMap(HomeSectionID.init(rawValue:)))
		hiddenApps = Set(_defaults.stringArray(forKey: Key.hiddenApps) ?? [])
		hiddenSources = Set(_defaults.stringArray(forKey: Key.hiddenSources) ?? [])
		hiddenChannels = Set((_defaults.array(forKey: Key.hiddenChannels) as? [NSNumber] ?? [])
			.map { $0.int64Value })
	}

	// MARK: Sections

	var visibleSections: [HomeSectionID] {
		order.filter { !hiddenSections.contains($0) }
	}

	func isSectionHidden(_ section: HomeSectionID) -> Bool {
		hiddenSections.contains(section)
	}

	func setSection(_ section: HomeSectionID, hidden: Bool) {
		if hidden { hiddenSections.insert(section) } else { hiddenSections.remove(section) }
		_defaults.set(hiddenSections.map(\.rawValue), forKey: Key.hiddenSections)
	}

	func moveSections(from source: IndexSet, to destination: Int) {
		order.move(fromOffsets: source, toOffset: destination)
		_defaults.set(order.map(\.rawValue), forKey: Key.order)
	}

	// MARK: Hidden apps / sources / channels (Home only)

	func isAppHidden(appKey: String, sourceKey: String) -> Bool {
		hiddenApps.contains(appKey) || hiddenSources.contains(sourceKey)
	}

	func hideApp(appKey: String, name: String) {
		hiddenApps.insert(appKey)
		_defaults.set(Array(hiddenApps), forKey: Key.hiddenApps)
		Toast.undo(
			String(format: .localized("Hid %@ from Home"), name),
			systemImage: "eye.slash",
			restore: { Task { @MainActor in HomePreferences.shared.unhideApp(appKey: appKey) } },
			commit: {}
		)
	}

	func unhideApp(appKey: String) {
		hiddenApps.remove(appKey)
		_defaults.set(Array(hiddenApps), forKey: Key.hiddenApps)
	}

	func hideSource(sourceKey: String, name: String) {
		hiddenSources.insert(sourceKey)
		_defaults.set(Array(hiddenSources), forKey: Key.hiddenSources)
		Toast.undo(
			String(format: .localized("Hid %@ from Home"), name),
			systemImage: "eye.slash",
			restore: { Task { @MainActor in HomePreferences.shared.unhideSource(sourceKey: sourceKey) } },
			commit: {}
		)
	}

	func unhideSource(sourceKey: String) {
		hiddenSources.remove(sourceKey)
		_defaults.set(Array(hiddenSources), forKey: Key.hiddenSources)
	}

	func hideChannel(id: Int64, title: String) {
		hiddenChannels.insert(id)
		_saveChannels()
		Toast.undo(
			String(format: .localized("Hid %@ from Home"), title),
			systemImage: "eye.slash",
			restore: { Task { @MainActor in HomePreferences.shared.unhideChannel(id: id) } },
			commit: {}
		)
	}

	func unhideChannel(id: Int64) {
		hiddenChannels.remove(id)
		_saveChannels()
	}

	private func _saveChannels() {
		_defaults.set(hiddenChannels.map { NSNumber(value: $0) }, forKey: Key.hiddenChannels)
	}

	var hasHiddenContent: Bool {
		!hiddenApps.isEmpty || !hiddenSources.isEmpty || !hiddenChannels.isEmpty
	}

	var isDefault: Bool {
		order == HomeSectionID.defaultOrder && hiddenSections.isEmpty && !hasHiddenContent
	}

	func reset() {
		order = HomeSectionID.defaultOrder
		hiddenSections = []
		hiddenApps = []
		hiddenSources = []
		hiddenChannels = []
		for key in [Key.order, Key.hiddenSections, Key.hiddenApps, Key.hiddenSources, Key.hiddenChannels] {
			_defaults.removeObject(forKey: key)
		}
	}
}
