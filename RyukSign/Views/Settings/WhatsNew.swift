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
	// Tags expire on their own once the app moves two releases past `release`, so this list never needs pruning. Every NewTag(setting:) in the UI needs an entry here, or it can never show.
	static let all: [WhatsNewItem] = [
		// v6.26: the floating download bubble stays hidden while the self-update card is open and returns when the card is closed or hidden. Long-pressing a tab works again — Home opens Settings, Library and Sources open their own settings (Sources only ever Sources), Tweaks opens nothing — including on the minimized bar. Every hero picture — game or app, Card or Full Screen — now fills the whole card or screen edge-to-edge in the Poster+ style: the artwork itself is the card, sharp at high resolution with the least crop its shape allows and the deep bottom gradient under the title. Alternate app icons now really change: every icon declares its loose files in the bundle and through self-signing, including the newest Violet and Mint Light. Top 10 posters now fill the whole card edge-to-edge in the same Poster+ style — sharp high-resolution artwork, category sash flush on top, deep gradient in the app's own colours under the title and GET. The download bubble also stays hidden behind the post-update What's New card. WasmSign has a new primary app icon — clear glass W with a checkmark — everywhere, including its AltStore source.
		// v6.25: Tools section in Settings, smoother update-card swipe, Arcade hero artwork and Today/Home fixes, Tweaks long-press fixed, splash plays in full, alternate icons preserved through self-signing, Arcade Games purged of emulators/tools. New WasmSign Violet Light and Mint Light alternate icons. A failed update install now retries from the already-downloaded IPA instead of downloading it again; the cached file is validated (size, IPA structure, release digest) and only cleared when corrupt. Top 10 Apps and Top 10 Games now have separate source choices (up to 3 each). Today is richer and fresher — up to 7 cards (lead story plus a compact grid), at most 2 per source, recent pinned first, stale news dropped, and real fresh drops fill the grid when sources post no news. Top 10 Games now ranks the best-rated recent games by real App Store rating and recency, with original posters shown whole — no crop, no pixelation. Tweak package Versions are now a drop-down menu collapsed to the chosen version; expand to pick another version or architecture. Paid tweaks now carry a PAID badge on their cards, detail page and version rows, from the source's real commercial tag or vendor price. Each version in the drop-down now shows its real release date when the source states one or the file reports it.
		// v6.24: update card feature list always scrolls with no clipped text, smoother swipe-down to close, internal build notes never shown, new Glow Dark / Glass Light / Wave Light icons fixed, Arcade hero shows the game screenshot or banner, Top 10 posters in the new sash style, and a Top 10 Games row under Top 10 Apps.
		WhatsNewItem(page: .selfUpdates, release: "6.26"),
		WhatsNewItem(page: .appIcon, release: "6.26"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.26"),
		WhatsNewItem(page: .appearance, setting: "heroArtworkStyle", release: "6.26"),
		WhatsNewItem(page: .tabBar, release: "6.26"),
		WhatsNewItem(page: .downloads, release: "6.26"),
		WhatsNewItem(page: .sources, setting: "top10AppsSources", release: "6.26"),
		WhatsNewItem(page: .sources, setting: "top10GamesSources", release: "6.26"),
		WhatsNewItem(page: .selfUpdates, release: "6.25"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.violetIcon", release: "6.25"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.mintLightIcon", release: "6.25"),
		WhatsNewItem(page: .sources, setting: "top10AppsSources", release: "6.25"),
		WhatsNewItem(page: .sources, setting: "top10GamesSources", release: "6.25"),
		WhatsNewItem(page: .selfUpdates, release: "6.24"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.glowIcons", release: "6.24"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.24"),
		WhatsNewItem(page: .sources, setting: "top10Sources", release: "6.24"),
		// v6.23: real Deb to Dylib and Dylib to Deb converter in Settings and on Saved tweak rows, Extract Dylibs in the Library Install menu with Save to Tweaks or Save to Files, Arcade Games feeds the hero when chosen, long-press Sources tab opens Sources settings, tab bar stays clear glass across the slider, white download progress in glass GET buttons, splash matches the approved glass logo, plus fixes for the update card buttons, Home smoothness, download card readability, and Missing FilePickerFix.
		WhatsNewItem(page: .converter, setting: "converter.debDylib", release: "6.23"),
		// Tools section in Settings (Converter + Repo Maker):
		// page tags on both rows, cleared by visiting the page.
		WhatsNewItem(page: .converter, release: "6.25"),
		WhatsNewItem(page: .repoMaker, release: "6.25"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.glowIcons", release: "6.23"),
		WhatsNewItem(page: .selfUpdates, release: "6.23"),
		// v6.22: update card buttons fully inside the card in every state, Home hang root fixes, Home GET buttons show live download progress, install never hangs on Sending Payload with Retry, full-app audit fixes, glass slider visibly changes the tab bar live, Home icons stay cached, hero and Top 10 refresh only every 5 minutes, Arcade Games strictly games only, Tweak of the Day never auto-rotates.
		WhatsNewItem(page: .appearance, setting: "glass.transparency", release: "6.22"),
		WhatsNewItem(page: .sources, setting: "sources.arcadeGames", release: "6.22"),
		WhatsNewItem(page: .selfUpdates, release: "6.22"),
		// v6.21: download card readability with far less transparency, Home GET clear glass buttons showing live download progress, hero Cards/Full Screen swap in place without reloading Home, Home tab retap scrolls to top instantly, Tweak of the Day manual-swipe multi-card shelf (never auto-rotates) from all sources with no lag, pencil in Settings to reorder sections freely, built-in Arcade Games source gathering every game from all your sources, games only.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.21"),
		WhatsNewItem(page: .appearance, setting: "settings.editSections", release: "6.21"),
		WhatsNewItem(page: .sources, setting: "sources.arcadeGames", release: "6.21"),
		WhatsNewItem(page: .selfUpdates, release: "6.21"),
		// v6.20: Top 10 outlined-rank poster style with spaced cards and fixed category badge, long-press Home section titles to rename/reset/hide, concise notifications with app name as title and installed-app icon thumbnail, update card English only with unclipped buttons, stability and lightness with glass preserved.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.20"),
		WhatsNewItem(page: .notifications, release: "6.20"),
		WhatsNewItem(page: .selfUpdates, release: "6.20"),
		// v6.19: hero dots below GET with page sizes fixed, Top 10 original shape slightly smaller.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.19"),
		WhatsNewItem(page: .selfUpdates, release: "6.19"),
		// v6.18: hero restored original size/composition, artwork/title separation root fix, Whats New card shorter black edges better animation.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.18"),
		WhatsNewItem(page: .selfUpdates, release: "6.18"),
		// v6.17: Home chips/hero/cards App Store style, Open same path as context menu, resume hang root fix, Tweak Store dedupe+versions+real logout, Search chips unclipped, landscape root fix, row animation.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.17"),
		WhatsNewItem(page: .selfUpdates, release: "6.17"),
		// v6.16 batch: For You row directly above the hero
		// (below the greeting, hero shape coordinated, all
		// four chips fully visible in every mode), hero dots
		// position fixed with slower smoother motion, light
		// haptic per page and no background glitch, Open /
		// Install & Open root fix for any Library app
		// (finds the actually installed signed copy), and a
		// light haptic when the install card pops up.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.16"),
		WhatsNewItem(page: .selfUpdates, release: "6.16"),
		// v6.15 batch: split Install button (Install & Open / Open, verified launch), Updates redesign with new icon, For You row above hero, hero dots press/drag scrub, landscape fixes (Cards + Full Screen + Search), native iPhone glass search box, download card no backdrop fade and raised above tab bar, black bar behind tweak download removed, resume-from-background hang fixed (staggered work), keep-alive verifies system Location and background audio actually running.
		WhatsNewItem(page: .notifications, setting: "keepAlive", release: "6.15"),
		WhatsNewItem(page: .notifications, setting: "keepAliveMethod", release: "6.15"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.15"),
		WhatsNewItem(page: .library, setting: "library.autoSign", release: "6.15"),
		WhatsNewItem(page: .selfUpdates, release: "6.15"),
		// v6.14 batch: full landscape support everywhere
		// (hero included), lighter What's New card (smooth
		// movement, no placeholder entries, readable in
		// light mode), clipped Home cards fixed, hero
		// animation + Home scroll lightened (no lag, no
		// bottom shadow band), Repo Maker jailbreak
		// sources, flexible portrait/landscape screenshot
		// previews, pull-to-refresh everywhere, and real
		// private in-app sign-in for jailbreak stores.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.14"),
		WhatsNewItem(page: .appearance, setting: "heroAutoAdvance", release: "6.14"),
		WhatsNewItem(page: .selfUpdates, release: "6.14"),
		// Next batch: Repo Maker also builds jailbreak
		// (APT) sources — .deb packages, Release/Packages
		// export, import, add to Tweak Store to test.
		WhatsNewItem(page: .sources, setting: "sources.repoMakerJailbreak", release: "6.14"),
		// Next batch: real in-app store sign-in for
		// jailbreak sources (Chariz/Havoc payment
		// providers), purchased tweaks via signed links.
		WhatsNewItem(page: .tweaks, setting: "tweakStore.storeSignIn", release: "6.14"),
		// v6.13 batch: all Home text unified white on the
		// colour field (GET included, no truncated titles),
		// app banner as hero at full quality (no crop, no
		// pixelation, never an empty hero), hero background
		// finger-following fast/smooth/accurate in every
		// shape, and real jailbreak source pictures in the
		// Tweak Store.
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.13"),
		WhatsNewItem(page: .appearance, setting: "heroArtworkStyle", release: "6.13"),
		WhatsNewItem(page: .sources, setting: "heroSources", release: "6.13"),
		WhatsNewItem(page: .tweaks, setting: "tweakStore.packagePage", release: "6.13"),
		// v6.12 batch: What's New card readable over the
		// hero (opacity floor + backdrop dim), hero back
		// to 10 apps, white Home text on the colour field,
		// Cards background harmony, and one shared cache
		// for app + jailbreak sources (Tweak Store opens
		// instantly from cache).
		WhatsNewItem(page: .selfUpdates, release: "6.12"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.12"),
		WhatsNewItem(page: .appearance, setting: "heroArtworkStyle", release: "6.12"),
		WhatsNewItem(page: .sources, setting: "heroSources", release: "6.12"),
		WhatsNewItem(page: .tweaks, setting: "tweakStore.packagePage", release: "6.12"),
		// v6.11 batch: Tweak Store (architecture never gates
		// downloads, Sileo-style package pages with
		// screenshots/icons, glass filter card with
		// collapse/expand), hero background from the app
		// icon's own colours in every shape, tab bar
		// transparency slider fixed (no white rectangle),
		// and the floating glass What's New card for both
		// update and post-update.
		WhatsNewItem(page: .tweaks, setting: "tweakStore.archFree", release: "6.11"),
		WhatsNewItem(page: .tweaks, setting: "tweakStore.packagePage", release: "6.11"),
		WhatsNewItem(page: .tweaks, setting: "tweakStore.filterCollapse", release: "6.11"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "6.11"),
		WhatsNewItem(page: .appearance, setting: "heroArtworkStyle", release: "6.11"),
		WhatsNewItem(page: .appearance, setting: "glass.transparency", release: "6.11"),
		WhatsNewItem(page: .tabBar, setting: "glass.transparency", release: "6.11"),
		WhatsNewItem(page: .selfUpdates, release: "6.11"),
		// v6.10 emergency batch: everything below was prepared
		// for v6.6-v6.9 but dropped from those uploads, so it
		// only actually ships now — retagged 6.10 or the NEW
		// marks would already be expired on arrival.
		WhatsNewItem(page: .sources, setting: "sources.repoMaker", release: "6.10"),
		WhatsNewItem(page: .sources, setting: "sources.tryBox", release: "6.10"),
		WhatsNewItem(page: .appearance, setting: "glass.transparency", release: "6.10"),
		WhatsNewItem(page: .tabBar, setting: "glass.transparency", release: "6.10"),
		WhatsNewItem(page: .notifications, setting: "keepAlive", release: "6.10"),
		WhatsNewItem(page: .notifications, setting: "keepAliveMethod", release: "6.10"),
		WhatsNewItem(page: .sources, setting: "heroSources", release: "6.10"),
		WhatsNewItem(page: .sources, setting: "top10Sources", release: "6.10"),
		WhatsNewItem(page: .selfUpdates, release: "6.10"),
		// v6.10 late addition: Tweak Store adds many
		// sources at once, or straight from the clipboard.
		// The tag sits beside the store's add button.
		WhatsNewItem(page: .tweaks, setting: "tweakStore.multiSource", release: "6.10"),
		// v6.7 batch: Repo Maker (build your own AltStore
		// source on-device) in Settings > Sources and the
		// Sources tab options menu.
		WhatsNewItem(page: .sources, setting: "sources.repoMaker", release: "6.7"),
		// v6.7 batch: built-in TryBox source (seeded once,
		// updates probed from its official release URLs).
		WhatsNewItem(page: .sources, setting: "sources.tryBox", release: "6.7"),
		// v6.6 batch: glass transparency slider, tab bar
		// rework (spacing / overlap / separate tab), the
		// keep-alive audio/location rows and Hero Sources
		// whose NEW tags shipped without entries here (a
		// tag with no entry can never show — that is why
		// v6.5's new rows had no NEW marks).
		WhatsNewItem(page: .appearance, setting: "glass.transparency", release: "6.6"),
		WhatsNewItem(page: .tabBar, setting: "glass.transparency", release: "6.6"),
		WhatsNewItem(page: .tabBar, setting: "tab.separate", release: "6.6"),
		WhatsNewItem(page: .tabBar, setting: "tab.separateChoice", release: "6.6"),
		WhatsNewItem(page: .tabBar, setting: "tab.names", release: "6.6"),
		WhatsNewItem(page: .tabBar, setting: "tab.collapses", release: "6.6") {
			if #available(iOS 26.0, *) { TabBarPreferences.isPhone } else { false }
		},
		WhatsNewItem(page: .notifications, setting: "keepAlive", release: "6.6"),
		WhatsNewItem(page: .notifications, setting: "keepAliveMethod", release: "6.6"),
		WhatsNewItem(page: .sources, setting: "heroSources", release: "6.6"),
		WhatsNewItem(page: .sources, setting: "top10Sources", release: "6.6"),
		WhatsNewItem(page: .sources, setting: "sourceHealth", release: "6.6"),
		WhatsNewItem(page: .appUpdates, setting: "notifications.checkNow", release: "6.6"),
		// v5.7: every new/changed settings item gets a NEW tag
		// beside it (and on its Settings row) until seen; add an
		// entry here + NewTag(setting:) beside the control for
		// each future batch.
		WhatsNewItem(page: .tabBar, setting: "tab.separate", release: "5.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.separateChoice", release: "5.8"),
		WhatsNewItem(page: .installation, setting: "installation.fixedOptions", release: "5.8"),
		WhatsNewItem(page: .sources, setting: "sources.cache", release: "5.8"),
		// v6.2 batch
		WhatsNewItem(page: .library, setting: "library.settingsPage", release: "6.2"),
		// v6.1 stable batch
		WhatsNewItem(page: .sources, setting: "sources.directCache", release: "6.1"),
		WhatsNewItem(page: .selfUpdates, setting: "selfUpdate.preDownload", release: "6.1"),
		WhatsNewItem(page: .selfUpdates, release: "6.1"),
		WhatsNewItem(page: .appUpdates, setting: "notifications.essentialOnly", release: "6.1"),
		WhatsNewItem(page: .appIcon, release: "6.1"),
		WhatsNewItem(page: .downloads, setting: "downloads.glassSheet", release: "6.1"),
		WhatsNewItem(page: .appearance, setting: "library.clean", release: "6.1"),
		WhatsNewItem(page: .selfUpdates, setting: "selfUpdate.closeOnInstall", release: "5.8"),
		WhatsNewItem(page: .appearance, setting: "appFont", release: "5.8"),
		WhatsNewItem(page: .appearance, setting: "library.rowStyle", release: "5.8"),
		// v6.0
		WhatsNewItem(page: .appearance, setting: "heroArtworkStyle", release: "6.0"),
		WhatsNewItem(page: .appearance, setting: "fonts.page", release: "6.0"),
		WhatsNewItem(page: .appearance, setting: "library.clean", release: "6.0"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.aquaIcons", release: "6.0"),
		WhatsNewItem(page: .appIcon, release: "6.0"),
		WhatsNewItem(page: .selfUpdates, release: "6.0"),
		WhatsNewItem(page: .downloads, setting: "downloads.glassSheet", release: "6.0"),
		WhatsNewItem(page: .signingOptions, setting: "escape.trustedApps", release: "6.0"),
		WhatsNewItem(page: .appearance, setting: "library.native", release: "5.9"),
		WhatsNewItem(page: .certificates, setting: "certificates.revocationAlerts", release: "5.9"),
		WhatsNewItem(page: .appUpdates, setting: "notifications.essentialOnly", release: "5.9"),
		WhatsNewItem(page: .language, release: "5.8"),
		WhatsNewItem(page: .appearance, setting: "home.certificatesSection", release: "5.8"),
		WhatsNewItem(page: .reSignApps, setting: "certTransfer", release: "5.8"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.bubbleIcon", release: "5.8"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.applyFix", release: "5.8"),
		WhatsNewItem(page: .appearance, setting: "heroStyle", release: "5.7"),
		WhatsNewItem(page: .appearance, setting: "customBackground", release: "5.7"),
		WhatsNewItem(page: .appIcon, setting: "appIcon.newIcons", release: "5.7"),
		WhatsNewItem(page: .notifications, release: "5.7"),
		WhatsNewItem(page: .tabBar, setting: "tab.profileButton", release: "5.3"),
		WhatsNewItem(page: .tabBar, setting: "tab.longPressHome", release: "5.3"),
		WhatsNewItem(page: .reSignApps, release: "5.0"),
		WhatsNewItem(page: .language, release: "5.0"),
		WhatsNewItem(page: .tabBar, setting: "tab.home", release: "4.9"),
		WhatsNewItem(page: .tabBar, setting: "tab.files", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.downloads", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.names", release: "4.8"),
		WhatsNewItem(page: .tabBar, setting: "tab.collapses", release: "4.8") {
			if #available(iOS 26.0, *) { TabBarPreferences.isPhone } else { false }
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
		WhatsNewItem(page: .storage, setting: "offload", release: "4.8")
	]
}

final class WhatsNew: ObservableObject {
	static let shared = WhatsNew()

	private static let _seenKey = "RyukSign.whatsNewSeen"

	@Published private(set) var seen: Set<String>

	private init() {
		seen = Set(UserDefaults.standard.stringArray(forKey: Self._seenKey) ?? [])
	}

	/// (major, minor) of a "6.6"-style release string.
	private static func _version(_ release: String) -> (Int, Int) {
		let parts = release.split(separator: ".").map { Int($0) ?? 0 }
		return (parts.first ?? 0, parts.count > 1 ? parts[1] : 0)
	}

	/// An entry shows in its own release and the one after
	/// it. Exact-release matching (the old rule) meant a
	/// skipped version — or entries added for a release
	/// whose version bump landed separately — silently
	/// never showed their NEW marks at all.
	private func _isCurrent(_ release: String) -> Bool {
		let current = Self._version(Bundle.main.version)
		let entry = Self._version(release)
		guard entry <= current else { return false }
		let floor = current.1 > 0 ? (current.0, current.1 - 1) : (current.0, 0)
		return entry >= floor
	}

	private var _unseen: [WhatsNewItem] {
		WhatsNewItem.all.filter { _isCurrent($0.release) && !seen.contains($0.id) && $0.isAvailable() }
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
			Text(verbatim: .localized("NEW"))
				.font(.wasm(.caption2).weight(.heavy))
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
