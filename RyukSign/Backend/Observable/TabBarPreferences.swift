//
//  TabBarPreferences.swift
//  RyukSign
//

import UIKit

/// Default tabs carry no `.customizationID`, so their order is the ForEach order
final class TabBarPreferences: ObservableObject {
	static let shared = TabBarPreferences()

	/// Settings is never a tab (and never the floating tab): it opens
	/// only from the Home profile button or long-pressing the Home tab.
	static let hideableTabs: [TabEnum] = [.search, .sources, .library, .tweaks, .files, .downloads]

	/// AppStorage keys owned by Tab Bar settings; both default to true.
	static let profileButtonKey = "wasm.profileButtonEnabled"
	static let longPressHomeSettingsKey = "wasm.longPressHomeSettings"
	/// Search is opt-in: hidden until enabled in Tab Bar settings.
	static let hiddenByDefault: Set<TabEnum> = [.search, .files, .downloads, .settings]

	/// On iPhone one tab can float above the bar
	static let hasExtra = UIDevice.current.userInterfaceIdiom == .phone

	/// Six tabs maximum, ever: five in the native bar plus the
	/// floating tab. Past that iOS would invent a More tab, which
	/// is exactly what this cap prevents.
	static let maxVisibleTabs = 6

	@Published private(set) var order: [TabEnum]
	@Published private(set) var hidden: Set<TabEnum>
	@Published private(set) var extra: TabEnum?
	@Published private var _appliedExtra: TabEnum?
	@Published var showsNames: Bool {
		didSet { _save() }
	}
	@Published var collapses: Bool {
		didSet { _save() }
	}
	/// Shrinked style: compact floating pill plus one separate
	/// circular tab beside it (user-picked, Search by default).
	@Published var shrinked: Bool {
		didSet { _save() }
	}
	@Published var shrinkedSeparateTab: TabEnum {
		didSet { _save() }
	}
	@Published var defaultLaunch: TabEnum {
		didSet { _save() }
	}

	private let _key = "Feather.tabBarPreferences"

	private struct Stored: Codable {
		var order: [String]
		var hidden: [String]
		var defaultLaunch: String
		var extra: String?
		var showsNames: Bool?
		var collapses: Bool?
		var shrinked: Bool?
		var shrinkedSeparateTab: String?

		// Was on by default under its own name in test builds
		enum CodingKeys: String, CodingKey {
			case order, hidden, defaultLaunch, extra, showsNames, shrinked, shrinkedSeparateTab
			case collapses = "shrinksWhileScrolling"
		}

		init(order: [String], hidden: [String], defaultLaunch: String, extra: String?, showsNames: Bool, collapses: Bool, shrinked: Bool = false, shrinkedSeparateTab: String? = nil) {
			self.order = order
			self.hidden = hidden
			self.defaultLaunch = defaultLaunch
			self.extra = extra
			self.showsNames = showsNames
			self.collapses = collapses
			self.shrinked = shrinked
			self.shrinkedSeparateTab = shrinkedSeparateTab
		}

		// Tolerant so a future non-optional field can't fail the whole decode and reset the bar.
		init(from decoder: Decoder) throws {
			let c = try decoder.container(keyedBy: CodingKeys.self)
			order = try c.decodeIfPresent([String].self, forKey: .order) ?? []
			hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
			defaultLaunch = try c.decodeIfPresent(String.self, forKey: .defaultLaunch) ?? TabEnum.library.rawValue
			extra = try c.decodeIfPresent(String.self, forKey: .extra)
			showsNames = try c.decodeIfPresent(Bool.self, forKey: .showsNames)
			collapses = try c.decodeIfPresent(Bool.self, forKey: .collapses)
			shrinked = try c.decodeIfPresent(Bool.self, forKey: .shrinked)
			shrinkedSeparateTab = try c.decodeIfPresent(String.self, forKey: .shrinkedSeparateTab)
		}
	}

	private init() {
		let defaults = UserDefaults.standard

		var loadedOrder = TabEnum.defaultTabs
		var loadedHidden = Self.hiddenByDefault
		var loadedLaunch: TabEnum = .library
		var loadedExtra: TabEnum?
		var loadedNames = true
		var loadedCollapses = false
		var loadedShrinked = false
		var loadedSeparate: TabEnum = .search

		if
			let data = defaults.data(forKey: _key),
			let stored = try? JSONDecoder().decode(Stored.self, from: data)
		{
			loadedOrder = stored.order.compactMap { TabEnum(rawValue: $0) }
			loadedHidden = Set(stored.hidden.compactMap { TabEnum(rawValue: $0) })
				.union(Self.hiddenByDefault.filter { !loadedOrder.contains($0) })
			loadedLaunch = TabEnum(rawValue: stored.defaultLaunch) ?? .library
			loadedExtra = stored.extra.flatMap(TabEnum.init)
			loadedNames = stored.showsNames ?? true
			loadedCollapses = stored.collapses ?? false
			loadedShrinked = stored.shrinked ?? false
			loadedSeparate = stored.shrinkedSeparateTab.flatMap(TabEnum.init) ?? .search
		} else if defaults.object(forKey: "Feather.showTweaksTab") != nil,
				  defaults.bool(forKey: "Feather.showTweaksTab") == false {
			loadedHidden.insert(.tweaks)
		}

		self.order = loadedOrder
		self.hidden = loadedHidden
		self.defaultLaunch = loadedLaunch
		self.showsNames = loadedNames
		self.collapses = loadedCollapses
		self.shrinked = loadedShrinked
		self.shrinkedSeparateTab = loadedSeparate == .settings ? .search : loadedSeparate
		self.extra = loadedExtra
		self._appliedExtra = loadedExtra

		_normalize()
	}

	// MARK: Derived

	/// Default tabs in saved order (stale dropped, new ones go before Settings)
	var orderedTabs: [TabEnum] {
		var result = order.filter { TabEnum.defaultTabs.contains($0) && $0 != .settings }
		for tab in TabEnum.defaultTabs where tab != .settings && !result.contains(tab) {
			if tab == .home {
				result.insert(tab, at: 0)
			} else if tab == .search {
				result.insert(tab, at: min(1, result.endIndex))
			} else {
				result.insert(tab, at: result.firstIndex(of: .settings) ?? result.endIndex)
			}
		}
		return result
	}

	/// The extra tab isn't part of the bar's order, so it goes last
	var listedTabs: [TabEnum] {
		orderedTabs.filter { $0 != extra } + orderedTabs.filter { $0 == extra }
	}

	var visibleTabs: [TabEnum] {
		orderedTabs.filter { !hidden.contains($0) }
	}

	var extraTab: TabEnum? {
		guard Self.hasExtra, visibleTabs.count > 1 else { return nil }
		if let applied = _appliedExtra, applied != .settings, !hidden.contains(applied) { return applied }
		// No floating tab picked but six are visible: the sixth
		// floats automatically so the native bar stays at five
		// and iOS never shows More.
		return visibleTabs.count > 5 ? visibleTabs.last : nil
	}

	/// True when no more tabs can be shown (six already visible).
	var isAtTabLimit: Bool { visibleTabs.count >= Self.maxVisibleTabs }

	func canShow(_ tab: TabEnum) -> Bool {
		!isHidden(tab) || !isAtTabLimit
	}

	var barTabs: [TabEnum] {
		visibleTabs.filter { $0 != extraTab }
	}

	/// Shrinked style is iPhone-only; iPad keeps the standard bar.
	var isShrinkedActive: Bool { shrinked && Self.hasExtra }

	/// Tabs inside the shrinked pill: every visible tab except the
	/// separate circular one (the floating tab joins the pill here).
	var shrinkedPillTabs: [TabEnum] {
		visibleTabs.filter { $0 != shrinkedSeparateTab }
	}

	/// Pages the shrinked bar can select, separate tab included
	/// even when it is hidden from the normal bar.
	var shrinkedSelectableTabs: [TabEnum] {
		shrinkedPillTabs + [shrinkedSeparateTab]
	}

	/// Before iOS 18 the tab bar only changes once Settings is left
	var delayNote: String? {
		if #available(iOS 18, *) { return nil }
		guard TabSelectionObserver.shared.selectedTab == .settings else { return nil }
		return .localized("The tab bar changes when you leave Settings.")
	}

	// The bar keeps its original system look and size. Visible
	// tabs are capped at six (five in the bar + floating), so
	// iOS never moves overflow into a More tab.

	/// Every tab with a stable id, so showing or hiding one leaves the others where they were
	var placedTabs: [PlacedTab] {
		orderedTabs.enumerated()
			.map { PlacedTab(index: $1 == .settings ? -1 : $0, tab: $1) }
	}

	var placedBarTabs: [PlacedTab] { placedTabs.filter { barTabs.contains($0.tab) } }

	func isHideable(_ tab: TabEnum) -> Bool {
		Self.hideableTabs.contains(tab)
	}

	func isHidden(_ tab: TabEnum) -> Bool {
		hidden.contains(tab)
	}

	/// Settings is always hidden from the tab bar.
	var canHideSettings: Bool { true }

	/// Launch tab, guaranteed to be in the tab bar
	var resolvedLaunchTab: TabEnum {
		barTabs.contains(defaultLaunch) ? defaultLaunch : (barTabs.first ?? .library)
	}

	// MARK: Mutations

	func setHidden(_ tab: TabEnum, _ value: Bool) {
		guard isHideable(tab) else { return }
		// Locked at six visible tabs: hide one before showing another.
		if !value, isHidden(tab), isAtTabLimit { return }
		if value { hidden.insert(tab) } else { hidden.remove(tab) }
		if extra == tab { setExtra(nil) }
		_normalize()
		_save()
	}

	func setExtra(_ tab: TabEnum?) {
		// Settings never floats above the tab bar.
		extra = tab == .settings ? nil : tab
		_appliedExtra = extra
		_save()
	}


	var isDefault: Bool {
		order == TabEnum.defaultTabs && hidden == Self.hiddenByDefault && extra == nil
			&& defaultLaunch == .library && showsNames && !collapses && !shrinked && shrinkedSeparateTab == .search
	}

	func reset() {
		setExtra(nil)
		order = TabEnum.defaultTabs
		hidden = Self.hiddenByDefault
		defaultLaunch = .library
		showsNames = true
		collapses = false
		shrinked = false
		shrinkedSeparateTab = .search
	}

	func move(from source: IndexSet, to destination: Int) {
		var current = listedTabs.filter { $0 != extra }
		current.move(fromOffsets: source, toOffset: min(destination, current.count))
		if let extra, let place = orderedTabs.firstIndex(of: extra) { current.insert(extra, at: place) }
		order = current
		_save()
	}

	// MARK: Internal

	private func _normalize() {
		// Migrate any stored state where Settings was a visible or
		// floating tab: it is reachable only via Home shortcuts now.
		hidden.insert(.settings)
		hidden.remove(.home)
		if extra == .settings { extra = nil }
		if _appliedExtra == .settings { _appliedExtra = nil }
		order = orderedTabs
		// Trim any legacy over-limit state down to six visible,
		// keeping Settings and the earliest tabs in order.
		var kept = 0
		for tab in orderedTabs where !hidden.contains(tab) {
			kept += 1
			if kept > Self.maxVisibleTabs, isHideable(tab) { hidden.insert(tab) }
		}
		if !visibleTabs.contains(defaultLaunch) {
			defaultLaunch = visibleTabs.first ?? .library
		}
	}

	private func _save() {
		let stored = Stored(
			order: orderedTabs.map { $0.rawValue },
			hidden: hidden.map { $0.rawValue },
			defaultLaunch: defaultLaunch.rawValue,
			extra: extra?.rawValue,
			showsNames: showsNames,
			collapses: collapses,
			shrinked: shrinked,
			shrinkedSeparateTab: shrinkedSeparateTab.rawValue
		)
		if let data = try? JSONEncoder().encode(stored) {
			UserDefaults.standard.set(data, forKey: _key)
		}
		objectWillChange.send()
	}
}

/// Moved tabs keep stale UIKit images, so the position is part of the id. Settings stays put, tabs are changed there
struct PlacedTab: Hashable {
	let index: Int
	let tab: TabEnum
}
