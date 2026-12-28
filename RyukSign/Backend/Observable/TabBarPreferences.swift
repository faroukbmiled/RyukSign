//
//  TabBarPreferences.swift
//  RyukSign
//

import UIKit
import Combine

/// Default tabs carry no `.customizationID`, so their order is the ForEach order
final class TabBarPreferences: ObservableObject {
	static let shared = TabBarPreferences()

	/// Settings is never a tab: it opens
	/// only from the Home profile button or long-pressing the Home tab.
	static let hideableTabs: [TabEnum] = [.search, .sources, .library, .tweaks, .files, .downloads]

	/// AppStorage keys owned by Tab Bar settings; both default to true.
	static let profileButtonKey = "wasm.profileButtonEnabled"
	static let longPressHomeSettingsKey = "wasm.longPressHomeSettings"
	/// Search is opt-in: hidden until enabled in Tab Bar settings.
	static let hiddenByDefault: Set<TabEnum> = [.search, .files, .downloads, .settings]

	static let isPhone = UIDevice.current.userInterfaceIdiom == .phone

	/// Six tabs maximum in total. The native iPhone bar itself
	/// holds five; the sixth is the user-picked separate tab,
	/// sitting in its own round button beside the bar on the
	/// other side (never floating above it). Six inside the
	/// bar would make iOS replace the last ones with its More
	/// tab, so that state is never allowed: no More tab, ever.
	static let maxVisibleTabs = 6
	static let maxInBarTabs = 5

	@Published private(set) var order: [TabEnum]
	@Published private(set) var hidden: Set<TabEnum>
	@Published var showsNames: Bool {
		didSet { _save() }
	}
	@Published var collapses: Bool {
		didSet { _save() }
	}
	/// Separate-tab style (replaces the old Shrinked option):
	/// five tabs in the native bar plus the user-picked sixth
	/// in a separate round button beside it, aligned with the
	/// bar. The bar still minimizes while scrolling on iOS 26.
	@Published var separateTabEnabled: Bool {
		didSet { _normalize(); _save() }
	}
	@Published var separateTabChoice: TabEnum {
		didSet { _normalize(); _save() }
	}
	@Published var defaultLaunch: TabEnum {
		didSet { _save() }
	}

	private let _key = "Feather.tabBarPreferences"
	/// One-time v5.8 migration: Separate Tab becomes the default
	/// look (always-visible detached circle). Set once, so turning
	/// it off afterwards is respected forever.
	private let _separateDefaultKey = "wasm.separateTabDefaultV58"
	private var _isNormalizing = false

	private struct Stored: Codable {
		var order: [String]
		var hidden: [String]
		var defaultLaunch: String
		var extra: String?
		var showsNames: Bool?
		var collapses: Bool?
		/// Old Shrinked keys, kept so stored prefs migrate to the separate tab.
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
		var loadedSeparateEnabled = false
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
			loadedSeparateEnabled = stored.shrinked ?? false
			loadedSeparate = stored.shrinkedSeparateTab.flatMap(TabEnum.init) ?? .search
		} else if defaults.object(forKey: "Feather.showTweaksTab") != nil,
				  defaults.bool(forKey: "Feather.showTweaksTab") == false {
			loadedHidden.insert(.tweaks)
		}

		// v5.7 shipped Separate Tab opt-in only, so for most
		// saved states nothing visibly changed. Turn it on once
		// by default on iOS 26+ iPhone; the flag makes a later
		// manual off stick.
		if Self.isPhone, #available(iOS 26.0, *),
		   !defaults.bool(forKey: _separateDefaultKey) {
			loadedSeparateEnabled = true
			defaults.set(true, forKey: _separateDefaultKey)
		}

		self.order = loadedOrder
		self.hidden = loadedHidden
		self.defaultLaunch = loadedLaunch
		self.showsNames = loadedNames
		self.collapses = loadedCollapses
		self.separateTabEnabled = loadedSeparateEnabled
		self.separateTabChoice = Self.hideableTabs.contains(loadedSeparate) ? loadedSeparate : .search

		// Migration: an old floating extra tab joins the bar or
		// the separate button (cap enforced in _normalize).
		if let loadedExtra, Self.hideableTabs.contains(loadedExtra) {
			loadedHidden.remove(loadedExtra)
			self.hidden = loadedHidden
		}

		_normalize(migrateSixth: true)
		// Persist the migration (e.g. six saved tabs turning
		// Separate Tab on) so the fixed state survives relaunch.
		_save()
	}

	// MARK: Derived

	/// Default tabs in saved order (stale dropped, new ones go before Settings)
	var orderedTabs: [TabEnum] {
		// Stored order can come from an older build or a restored
		// backup; duplicates would create duplicate native tabs
		// and could push the bar past five into More.
		var seen: Set<TabEnum> = []
		var result = order.filter {
			TabEnum.defaultTabs.contains($0) && $0 != .settings && seen.insert($0).inserted
		}
		for tab in TabEnum.defaultTabs where tab != .settings && !result.contains(tab) {
			if tab == .home {
				result.insert(tab, at: 0)
			} else if tab == .search {
				result.insert(tab, at: min(1, result.endIndex))
			} else {
				result.insert(tab, at: result.firstIndex(of: .settings) ?? result.endIndex)
			}
		}
		// Home is pinned first: it carries the long-press
		// Settings shortcut, so it must always be in the bar
		// at a stable position.
		result.removeAll { $0 == .home }
		result.insert(.home, at: 0)
		return result
	}

	var listedTabs: [TabEnum] { orderedTabs }

	var visibleTabs: [TabEnum] {
		orderedTabs.filter { !hidden.contains($0) }
	}


	/// Effective cap: six only when the separate tab sits in
	/// its round button beside the bar; otherwise the native
	/// bar's five (iPad sidebar is not bound by the iPhone limit).
	var effectiveMaxVisibleTabs: Int {
		if !Self.isPhone { return Self.maxVisibleTabs }
		return isSeparateTabActive ? Self.maxVisibleTabs : Self.maxInBarTabs
	}

	/// True when no more tabs can be shown. Six tabs total on
	/// iPhone: five in the native bar plus the separate one
	/// beside it, so a sixth can always be shown (it turns
	/// Separate Tab on instead of becoming iOS's More tab).
	var isAtTabLimit: Bool {
		if !Self.isPhone { return visibleTabs.count >= Self.maxVisibleTabs }
		if #available(iOS 26.0, *) { return visibleTabs.count >= Self.maxVisibleTabs }
		return visibleTabs.count >= Self.maxInBarTabs
	}

	func canShow(_ tab: TabEnum) -> Bool {
		!isHidden(tab) || !isAtTabLimit
	}

	/// The separate sixth tab, when the design is on.
	var separateTab: TabEnum? { isSeparateTabActive ? separateTabChoice : nil }

	/// Tabs inside the native bar itself (five maximum).
	var inBarTabs: [TabEnum] {
		guard isSeparateTabActive else { return Array(visibleTabs.prefix(effectiveMaxVisibleTabs)) }
		return Array(visibleTabs.filter { $0 != separateTabChoice }.prefix(Self.maxInBarTabs))
	}

	/// Every tab on show: the five in the bar plus the separate
	/// one last, so iOS puts its round button on the other side
	/// of the bar. The separate tab joins even when hidden from
	/// the normal bar. Never a floating tab, never More.
	var barTabs: [TabEnum] {
		guard isSeparateTabActive else { return inBarTabs }
		return inBarTabs + [separateTabChoice]
	}

	/// The separate round button is the system's own detached
	/// tab, so it is native glass, aligned with the bar, and
	/// the bar minimizes while scrolling: iOS 26 via the search
	/// role, iOS 27+ via the prominent role (iOS 27 put the
	/// search role back inside the bar, which is why v5.7
	/// looked unchanged there). On older iOS there is no
	/// detached button, so the chosen tab stays in the native
	/// bar instead of floating above it.
	var isSeparateTabActive: Bool {
		guard separateTabEnabled, Self.isPhone, Self.hideableTabs.contains(separateTabChoice) else { return false }
		if #available(iOS 26.0, *) { return true }
		return false
	}

	/// Before iOS 18 the tab bar only changes once Settings is left
	var delayNote: String? {
		if #available(iOS 18, *) { return nil }
		guard TabSelectionObserver.shared.selectedTab == .settings else { return nil }
		return .localized("The tab bar changes when you leave Settings.")
	}

	// The bar keeps its original system look and size. Visible
	// tabs are capped at the native limit, so there is no
	// More tab and nothing floats.

	/// Every tab with a stable id, so showing or hiding one leaves the others where they were
	var placedTabs: [PlacedTab] {
		orderedTabs.enumerated()
			.map { PlacedTab(index: $1 == .settings ? -1 : $0, tab: $1) }
	}

	/// Bar order, separate tab LAST: the system's detached
	/// (search-role) button only separates when it is the
	/// final tab; rendering it in saved order left six regular
	/// tabs in the bar and iOS replaced the overflow with More.
	var placedBarTabs: [PlacedTab] {
		barTabs.compactMap { tab in placedTabs.first { $0.tab == tab } }
	}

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
		if !value, isHidden(tab), isAtTabLimit { return }
		if value {
			hidden.insert(tab)
		} else {
			// Showing a sixth tab turns Separate Tab on by
			// default, with that tab in the round button beside
			// the bar (always visible, like Odysseus) — never
			// six inside the bar, never More.
			if Self.isPhone, visibleTabs.count >= Self.maxInBarTabs {
				if #available(iOS 26.0, *) {
					separateTabChoice = tab
					separateTabEnabled = true
				}
			}
			hidden.remove(tab)
		}
		_normalize()
		_save()
	}



	var isDefault: Bool {
		order == TabEnum.defaultTabs && hidden == Self.hiddenByDefault
			&& defaultLaunch == .library && showsNames && !collapses && separateTabEnabled && separateTabChoice == .search
	}

	func reset() {
		order = TabEnum.defaultTabs
		hidden = Self.hiddenByDefault
		defaultLaunch = .library
		showsNames = true
		collapses = false
		separateTabEnabled = true
		separateTabChoice = .search
	}

	func move(from source: IndexSet, to destination: Int) {
		var current = listedTabs
		current.move(fromOffsets: source, toOffset: min(destination, current.count))
		order = current
		_save()
	}

	// MARK: Internal

	private func _normalize(migrateSixth: Bool = false) {
		guard !_isNormalizing else { return }
		_isNormalizing = true
		defer { _isNormalizing = false }
		// An invalid separate choice (e.g. Settings, picked in
		// an older build) silently deactivated the separate
		// button and left six regular tabs -> More. Repair it.
		if !Self.hideableTabs.contains(separateTabChoice) { separateTabChoice = .search }
		// Migrate any stored state where Settings was a visible
		// tab: it is reachable only via Home shortcuts now.
		hidden.insert(.settings)
		hidden.remove(.home)
		order = orderedTabs
		// Migrate saved state with six tabs selected but
		// Separate Tab off: turn it on, sixth tab beside the
		// bar, instead of trimming it or showing More.
		if migrateSixth, Self.isPhone, visibleTabs.count > Self.maxInBarTabs, !separateTabEnabled {
			if #available(iOS 26.0, *) {
				if !visibleTabs.contains(separateTabChoice) {
					separateTabChoice = visibleTabs[Self.maxInBarTabs]
				}
				separateTabEnabled = true
			}
		}
		// Trim any over-limit state (legacy six-in-bar, or the
		// separate tab turned off) down to the native cap, keeping
		// the earliest tabs in order. Home is first, never trimmed.
		var kept = 0
		for tab in orderedTabs where !hidden.contains(tab) {
			// The separate tab has its own button, so it never
			// eats one of the five slots inside the bar.
			if isSeparateTabActive, tab == separateTabChoice { continue }
			kept += 1
			if kept > (Self.isPhone ? Self.maxInBarTabs : Self.maxVisibleTabs), isHideable(tab) { hidden.insert(tab) }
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
			extra: nil, // old floating tab; key kept so old builds still decode
			showsNames: showsNames,
			collapses: collapses,
			shrinked: separateTabEnabled,
			shrinkedSeparateTab: separateTabChoice.rawValue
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
