//
//  HomePreferences.swift
//  RyukSign
//
//  Home customization: section order/visibility plus apps, sources and
//  Telegram channels hidden from Home only. Hiding here never touches
//  Sources/Library — the global hide lives in SourceCollections.
//

import SwiftUI
import UIKit

/// One reorderable/hideable block on Home. The downloading strip is a
/// fixed utility row and is not a section.
enum HomeSectionID: String, CaseIterable, Identifiable {
	case featured
	case certificates
	case updates
	case categories
	case gamesToTry
	case suggested
	case recentlyAdded
	case todayNews
	case topSources
	case gitHub
	case telegram
	case topApps
	case top10
	case top10Games

	var id: String { rawValue }

	var title: String {
		switch self {
		case .featured: return .localized("Featured")
		case .certificates: return .localized("Certificates")
		case .updates: return .localized("Updates Available")
		case .categories: return .localized("Browse Categories")
		case .gamesToTry: return .localized("Games to Try")
		case .suggested: return .localized("Suggested for You")
		case .recentlyAdded: return .localized("Recently Added")
		case .todayNews: return .localized("Today")
		case .topSources: return .localized("Newest From Your Top Sources")
		case .gitHub: return .localized("GitHub Releases")
		case .telegram: return .localized("Telegram")
		case .topApps: return .localized("Top Apps")
		case .top10: return .localized("Top 10")
		case .top10Games: return .localized("Top 10 Games")
		}
	}

	var systemImage: String {
		switch self {
		case .featured: return "sparkles"
		case .certificates: return "checkmark.seal"
		case .updates: return "arrow.triangle.2.circlepath"
		case .categories: return "square.grid.2x2"
		case .gamesToTry: return "gamecontroller"
		case .suggested: return "wand.and.stars"
		case .recentlyAdded: return "clock.arrow.circlepath"
		case .todayNews: return "newspaper"
		case .topSources: return "square.stack.3d.up"
		case .gitHub: return "chevron.left.forwardslash.chevron.right"
		case .telegram: return "paperplane"
		case .topApps: return "chart.bar"
		case .top10: return "trophy"
		case .top10Games: return "gamecontroller.fill"
		}
	}

	/// Editorial default order, App Store Today/Apps spirit: the big
	/// story first, then what's actionable, then browsing shelves.
	static let defaultOrder: [HomeSectionID] = [
		.featured, .certificates, .updates, .categories, .gamesToTry, .suggested, .recentlyAdded,
		.todayNews, .topSources, .gitHub, .telegram, .top10, .top10Games, .topApps,
	]
}

@MainActor
final class HomePreferences: ObservableObject {
	static let shared = HomePreferences()

	@Published private(set) var order: [HomeSectionID]
	@Published private(set) var hiddenSections: Set<HomeSectionID>
	/// Owner-renamed section titles (long-press a title).
	@Published private(set) var customTitles: [HomeSectionID: String]
	/// `SourceCollections.appKey` values ("source|bundleID").
	@Published private(set) var hiddenApps: Set<String>
	/// Source keys: repository id, falling back to its name.
	@Published private(set) var hiddenSources: Set<String>
	@Published private(set) var hiddenChannels: Set<Int64>

	private enum Key {
		static let order = "RyukSign.home.sectionOrder"
		static let hiddenSections = "RyukSign.home.hiddenSections"
		static let customTitles = "RyukSign.home.customTitles"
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
			// Top 10 Games was added under Top 10 Apps:
			// slot it directly beneath that row in an
			// existing custom order, not at its default
			// index (which could land it elsewhere).
			if section == .top10Games,
			   let apps = merged.firstIndex(of: .top10) {
				merged.insert(section, at: apps + 1)
			} else {
				merged.insert(section, at: min(index, merged.endIndex))
			}
		}
		order = merged
		hiddenSections = Set((_defaults.stringArray(forKey: Key.hiddenSections) ?? [])
			.compactMap(HomeSectionID.init(rawValue:)))
		customTitles = Dictionary(
			uniqueKeysWithValues: (_defaults.dictionary(forKey: Key.customTitles) ?? [:])
				.compactMap { key, value in
					guard let section = HomeSectionID(rawValue: key),
						  let title = value as? String, !title.isEmpty
					else { return nil }
					return (section, title)
				})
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

	/// Custom title if renamed, else the default title.
	func title(for section: HomeSectionID) -> String {
		customTitles[section] ?? section.title
	}

	func setCustomTitle(_ title: String, for section: HomeSectionID) {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty || trimmed == section.title {
			customTitles.removeValue(forKey: section)
		} else {
			customTitles[section] = trimmed
		}
		_defaults.set(
			Dictionary(uniqueKeysWithValues: customTitles.map { ($0.key.rawValue, $0.value) }),
			forKey: Key.customTitles)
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
		order == HomeSectionID.defaultOrder && hiddenSections.isEmpty && customTitles.isEmpty && !hasHiddenContent
	}

	func reset() {
		order = HomeSectionID.defaultOrder
		hiddenSections = []
		customTitles = [:]
		hiddenApps = []
		hiddenSources = []
		hiddenChannels = []
		for key in [Key.order, Key.hiddenSections, Key.customTitles, Key.hiddenApps, Key.hiddenSources, Key.hiddenChannels] {
			_defaults.removeObject(forKey: key)
		}
	}
}


// MARK: - Hero style + custom background (Nuvio-inspired)

/// How the Home hero is presented. Full-bleed is the Nuvio look
/// (artwork behind the status bar); Card keeps the same carousel
/// inside a rounded card with page margins.
enum WasmHeroStyle: String, CaseIterable {
	case fullBleed
	case card

	static let key = "wasm.heroStyle"
	static var current: WasmHeroStyle {
		WasmHeroStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .fullBleed
	}
	var title: String {
		switch self {
		case .fullBleed: return .localized("Full Screen")
		case .card: return .localized("Card")
		}
	}
}

/// What fills the full hero, two strictly distinct looks.
/// Full Artwork: the real artwork image — the app's
/// screenshot (or its source's header banner) — filling
/// the whole hero; with no artwork, the app's tint field
/// alone, never its icon enlarged. Icons: the app icon as
/// a tile on a harmonious field of its own colours.
/// Full Artwork is the default.
enum WasmHeroArtworkStyle: String, CaseIterable {
	case fullArtwork
	case icons

	static let key = "wasm.heroArtworkStyle"
	static var current: WasmHeroArtworkStyle {
		WasmHeroArtworkStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .fullArtwork
	}
	var title: String {
		switch self {
		case .fullArtwork: return .localized("Full Artwork")
		case .icons: return .localized("Icons")
		}
	}
}

/// How often the hero auto-advances. 45 seconds is the
/// agreed default; Off stops auto-advance entirely (manual
/// swipes still work). Persisted in Settings > Appearance.
enum WasmHeroAutoAdvanceInterval: Int, CaseIterable {
	case off = 0
	case seconds15 = 15
	case seconds30 = 30
	case seconds45 = 45
	case seconds60 = 60
	case seconds90 = 90
	case seconds120 = 120

	static let key = "wasm.hero.autoAdvanceInterval"
	static let `default` = WasmHeroAutoAdvanceInterval.seconds45
	static var current: WasmHeroAutoAdvanceInterval {
		WasmHeroAutoAdvanceInterval(
			rawValue: UserDefaults.standard.object(forKey: key) as? Int
				?? Self.default.rawValue) ?? .default
	}
	var title: String {
		self == .off
			? .localized("Off")
			: String(format: .localized("%d seconds"), rawValue)
	}
}

/// User-chosen Home background (photo or image link), stored like
/// the profile picture: file in Documents, defaults keep the name
/// and the source link. When set it sits UNDER the ambient hero
/// artwork (muted), so the page always stays harmonised with the
/// hero on screen instead of the photo replacing it.
enum WasmBackgroundStore {
	static let pathKey = "wasm.backgroundImagePath"
	static let urlKey = "wasm.backgroundImageURL"
	/// Bumped on every save/remove. Views observe this via
	/// `@AppStorage`, so the Settings preview, its remove button
	/// and the Home background repaint immediately when the
	/// background changes — even if the new photo somehow lands
	/// on the same path/URL values as the old one.
	static let revisionKey = "wasm.backgroundRevision"

	static var hasImage: Bool {
		let defaults = UserDefaults.standard
		return !(defaults.string(forKey: pathKey) ?? "").isEmpty
			|| !(defaults.string(forKey: urlKey) ?? "").isEmpty
	}

	static func loadImage(path: String) -> UIImage? {
		guard !path.isEmpty else { return nil }
		let file = URL.documentsDirectory
			.appendingPathComponent((path as NSString).lastPathComponent)
		return UIImage(contentsOfFile: file.path)
	}

	/// Caps at 1600px on the long side and stores as JPEG. A fresh
	/// file name every save so `@AppStorage` observers repaint.
	@discardableResult
	static func save(_ image: UIImage, sourceURL: String? = nil) -> Bool {
		let longest = max(image.size.width, image.size.height)
		guard longest > 0 else { return false }
		let scale = min(1, 1600 / longest)
		let size = CGSize(width: image.size.width * scale,
						  height: image.size.height * scale)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		let rendered = UIGraphicsImageRenderer(size: size, format: format)
			.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
		guard let data = rendered.jpegData(compressionQuality: 0.85) else { return false }
		let name = "wasm-background-\(UUID().uuidString).jpg"
		let file = URL.documentsDirectory.appendingPathComponent(name)
		guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
		let defaults = UserDefaults.standard
		if let old = defaults.string(forKey: pathKey), !old.isEmpty, old != name {
			try? FileManager.default.removeItem(
				at: URL.documentsDirectory.appendingPathComponent((old as NSString).lastPathComponent))
		}
		defaults.set(name, forKey: pathKey)
		defaults.set(sourceURL ?? "", forKey: urlKey)
		defaults.set(UUID().uuidString, forKey: revisionKey)
		return true
	}

	static func remove() {
		let defaults = UserDefaults.standard
		if let old = defaults.string(forKey: pathKey), !old.isEmpty {
			try? FileManager.default.removeItem(
				at: URL.documentsDirectory.appendingPathComponent((old as NSString).lastPathComponent))
		}
		defaults.removeObject(forKey: pathKey)
		defaults.removeObject(forKey: urlKey)
		defaults.set(UUID().uuidString, forKey: revisionKey)
	}

	/// Downloads an external image link as the background. Only
	/// http(s), size-capped, must really decode as an image.
	static func download(from link: String) async -> Bool {
		let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed),
			  ["http", "https"].contains(url.scheme?.lowercased() ?? "")
		else { return false }
		guard let (data, response) = try? await URLSession.shared.data(from: url),
			  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
			  data.count <= 25 * 1024 * 1024,
			  let image = UIImage(data: data)
		else { return false }
		// save() renders/encodes/writes; none of it needs
		// the main actor, and a 25MB image froze the UI.
		return await Task.detached(priority: .userInitiated) {
			save(image, sourceURL: trimmed)
		}.value
	}
}
