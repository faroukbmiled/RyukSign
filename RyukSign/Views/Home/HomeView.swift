//
//  HomeView.swift
//  RyukSign
//
//  Full-bleed swipeable hero (apps + games) over an Odysseus-style
//  Discover Home (midnight theme, 3-row shelves; adapted from
//  Odysseus, GPL-3.0 — see README credits),
//  keeping WasmSign profile/bell/certificate/Telegram/GitHub/updates, fed only by real data already in the app: sources,
//  library updates, new versions, GitHub releases, downloads, the
//  selected certificate and pinned Telegram channels. Sections can be
//  reordered/hidden and apps/sources/channels hidden from Home via
//  HomePreferences; every shelf has a See All page and every GET pill
//  actually downloads (OPEN/UPDATE when applicable).
//

import SwiftUI
import PhotosUI
import CoreData
import AltSourceKit
import Nuke
import NukeUI
import CoreText

/// Fractional hero page (2.35 = 35% of the way from page 2 to
/// page 3), written by the pager's scroll geometry and observed
/// ONLY by the background host below — so the ambient backdrop
/// can blend continuously with the swipe itself, frame by
/// frame, without re-rendering Home on every scroll tick.
@MainActor
final class HomeHeroTransitionModel: ObservableObject {
	@Published private(set) var fractionalPage: CGFloat = 0
	@Published private(set) var isLive = false

	func update(fractionalPage value: CGFloat) {
		let clamped = max(0, value)
		// Exact finger-following: every scroll-geometry tick
		// lands (only true duplicates are dropped). The old
		// 1%-of-a-page quantization made the background move
		// in visible steps behind the finger. Per-frame cost
		// stays tiny because the two gradient fields are
		// equatable — only their opacity changes per tick.
		guard !isLive || abs(clamped - fractionalPage) >= 0.0005 else { return }
		fractionalPage = clamped
		isLive = true
	}

	/// Batch/style changed under the pager: the stored
	/// fractional page was measured against the OLD pages
	/// (or old stride/inset), so it must not paint until
	/// the next geometry tick re-measures it. Until then
	/// the background shows the settled entry exactly —
	/// identical behaviour in every hero shape.
	func invalidate() {
		if isLive { isLive = false }
	}
}

/// Observes the transition model in isolation: only this tiny
/// host (and the background it builds) re-renders while the
/// hero is swiping, never the catalog page behind it.
private struct HomeHeroBackgroundHost<Content: View>: View {
	@ObservedObject var model: HomeHeroTransitionModel
	@ViewBuilder var content: (CGFloat, Bool) -> Content
	var body: some View { content(model.fractionalPage, model.isLive) }
}

/// Feeds exact fractional page from scroll geometry (iOS 18+).
/// visibleRect is in content coordinates, so minX / pageWidth
/// is the fractional page in both LTR and RTL. Older systems
/// keep the settled-page crossfade in the background.
private struct _HeroGeometryFeed: ViewModifier {
	let model: HomeHeroTransitionModel?
	/// Page stride (page width + inter-page spacing).
	let pageWidth: CGFloat
	/// Leading content margin (Cards peek). At rest on page i
	/// the visible rect starts at i * stride - peek, so the
	/// peek must be added back or a settled page reads as
	/// i - peek/stride and the background keeps ~12% of the
	/// previous app's colour forever (inaccurate settle).
	var leadingInset: CGFloat = 0
	func body(content: Content) -> some View {
		if #available(iOS 18.0, *), let model {
			content.onScrollGeometryChange(for: CGFloat.self) { geometry in
				pageWidth > 0
					? (geometry.visibleRect.minX + leadingInset) / pageWidth
					: 0
			} action: { _, fractional in
				model.update(fractionalPage: fractional)
			}
		} else {
			content
		}
	}
}

/// The pre-v6.8 hero page pass, restored: tied 1:1 to the
/// finger, the outgoing page drifts back (parallax),
/// settles smaller, tilts in 3D and fades. v6.8 cut this
/// to a flat opacity fade and the hero read as broken;
/// the values below are the old look, kept cheap on
/// purpose — transform/opacity only (compositor), no
/// blur, no shadow animation, no material, nothing
/// re-rendered per frame beyond the two visible pages.
/// Reduce Motion: identity, pages simply page.
/// Kept as its own tiny modifier with explicitly typed
/// values: inlining this in the pager closure is what
/// made the compiler time out type-checking HomeView.
@available(iOS 17.0, *)
private struct _HeroPageTransition: ViewModifier {
	let reduceMotion: Bool
	/// Cards turn like Kanaba poster cards (stronger 3D,
	/// side peek from _HeroSnap); Full Screen keeps the
	/// same feel a touch calmer, so full-bleed artwork
	/// barely shows an edge over the matching ambient
	/// background behind it.
	let card: Bool
	func body(content: Content) -> some View {
		content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
			// No local bindings in this closure (compile-risk
			// rule); amount/direction are inlined, Reduce
			// Motion collapses both to zero.
			return view
				.opacity(1 - (reduceMotion ? 0 : min(abs(phase.value), 1)) * (card ? 0.14 : 0.10))
				.scaleEffect(1 - (reduceMotion ? 0 : min(abs(phase.value), 1)) * (card ? 0.045 : 0.010))
				.rotation3DEffect(
					.degrees(Double(reduceMotion ? 0 : phase.value) * (card ? -8 : -1.5)),
					axis: (x: 0, y: 1, z: 0),
					perspective: 0.35)
				.offset(x: (reduceMotion ? 0 : phase.value) * (card ? -10 : -12))
		}
	}
}


/// One snap behaviour in both hero styles: view-aligned,
/// with the side margin carrying the difference — Cards
/// peek (neighbour cards show at the edges, Kanaba
/// carousel), Full Screen margin 0 (pages edge to edge,
/// page width == viewport width, so view-aligned lands
/// exactly like paging). Deliberately a single concrete
/// type with no branch: the old if/else made Cards and
/// Full Screen different view types, so switching hero
/// style destroyed and rebuilt the ScrollView — scroll
/// position, gesture and identity all reset mid-switch.
@available(iOS 17.0, *)
private struct _HeroSnap: ViewModifier {
	let peek: CGFloat
	func body(content: Content) -> some View {
		content
			.scrollTargetBehavior(.viewAligned)
			.contentMargins(.horizontal, peek, for: .scrollContent)
	}
}

/// Updates-shelf gate, isolated so AppUpdateChecker /
/// GeneralUpdatesModel publishes re-render only the shelf
/// (and only when it appears/disappears or its content
/// changes), never the whole Home page mid-scroll.
private struct _HomeUpdatesGate<Content: View>: View {
	@ObservedObject private var _updates = AppUpdateChecker.shared
	@ObservedObject private var _general = GeneralUpdatesModel.shared
	@ViewBuilder var content: (Bool) -> Content
	var body: some View {
		content(!_updates.updates.isEmpty || !_general.newVersions.isEmpty)
	}
}

/// Notifications bell with its badge, isolated for the
/// same reason: a badge recount re-renders this 44pt
/// circle only.
private struct _HomeNotificationsBell: View {
	let onHero: Bool
	/// 44 portrait; compact in landscape so the greeting
	/// header stays short over the shorter hero.
	var size: CGFloat = 44
	@ObservedObject private var _general = GeneralUpdatesModel.shared
	@Environment(\.layoutDirection) private var _layoutDirection

	var body: some View {
		NavigationLink {
			HomeUpdatesView()
		} label: {
			Image(systemName: "bell.fill")
				.font(.wasm(size: size * 0.43, weight: .medium))
				.foregroundStyle(onHero ? Color.white : Color.wasmAction)
				.frame(width: size, height: size)
				.modifier(ClearGlassCircle(tone: onHero ? .onDark : .adaptive))
				.overlay(alignment: .topTrailing) {
					if _general.badgeCount > 0 {
						Text("\(_general.badgeCount)")
							.font(.wasm(.caption2).weight(.bold))
							.foregroundStyle(.white)
							.padding(.horizontal, 6).padding(.vertical, 2)
							.background(Color.red, in: Capsule())
							.offset(x: _layoutDirection == .rightToLeft ? -6 : 6, y: -6)
					}
				}
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.accessibilityLabel(String.localized("Notifications"))
	}
}

struct HomeView: View {
	// Deliberately NOT @ObservedObject for the catalog /
	// updates / general models: observing them here meant
	// every publish (a catalog landing, a badge recount)
	// re-rendered the whole Home page mid-scroll. Catalog
	// publishes bump _catalogRevision via onReceive below
	// (the rebuild key), the bell badge and the Updates
	// shelf observe their models in isolated subviews, and
	// everything else reads the shared models directly.
	private var _sourcesVM: SourcesViewModel { SourcesViewModel.shared }
	@State private var _catalogRevision = 0
	// NOT @ObservedObject: SelfUpdateManager publishes
	// install/pre-download progress many times a second,
	// and observing it re-rendered all of Home on every
	// tick while an update downloaded. Only the banner
	// availability + prompt state are mirrored below.
	private var _selfUpdate: SelfUpdateManager { SelfUpdateManager.shared }
	@State private var _availableUpdate: SelfUpdateRelease?
	@State private var _selfUpdatePromptKey = ""
	@ObservedObject private var _prefs = HomePreferences.shared
	@State private var _renameSection: HomeSectionID?
	@State private var _renameText = ""
	@State private var _showSelfUpdate = false
	/// App Store-style profile button next to the bell (Settings toggle).
	@AppStorage("wasm.profileButtonEnabled") private var _profileButtonEnabled = true
	@AppStorage(WasmProfileStore.nameKey) private var _profileName = ""
	@State private var _showProfileSettings = false
	@State private var _showProfileEditor = false
	/// Hero presentation + custom background (Settings > Appearance).
	@AppStorage(WasmHeroStyle.key) private var _heroStyleRaw = WasmHeroStyle.fullBleed.rawValue
	@AppStorage(WasmHeroArtworkStyle.key)
	private var _heroArtworkStyleRaw = WasmHeroArtworkStyle.fullArtwork.rawValue
	/// Hero auto-change duration (Settings > Appearance);
	/// 45s default, 0 = Off.
	@AppStorage(WasmHeroAutoAdvanceInterval.key)
	private var _heroAutoAdvanceRaw = WasmHeroAutoAdvanceInterval.default.rawValue
	@AppStorage(WasmBackgroundStore.pathKey) private var _bgPath = ""
	@AppStorage(WasmBackgroundStore.urlKey) private var _bgURL = ""
	@AppStorage(WasmBackgroundStore.revisionKey) private var _bgRevision = ""
	/// Custom background decoded once per revision, never in body:
	/// reading + decoding the file on every render (every hero
	/// swipe) was a visible hitch. `nil` image + settled state
	/// means the stored file is missing/unreadable (failed), so
	/// Home falls back to the ambient hero layer alone instead of
	/// pretending a custom background is applied.
	@State private var _customBgImage: UIImage? = WasmBackgroundStore.loadImage(
		path: UserDefaults.standard.string(forKey: WasmBackgroundStore.pathKey) ?? "")
	@State private var _customBgSettledRevision = ""
	/// Last session's hero, restored synchronously from disk so
	/// the FIRST frame already shows the finished hero (local
	/// artwork file + title/meta/description), never a loading
	/// shape. Live sections replace it as soon as the catalog
	/// rebuild lands; refresh continues behind it.
	@State private var _snapshot: HomeHeroSnapshot? = HomeHeroSnapshotStore.load()
	private var _heroStyle: WasmHeroStyle { WasmHeroStyle(rawValue: _heroStyleRaw) ?? .fullBleed }
	private var _heroArtworkStyle: WasmHeroArtworkStyle {
		WasmHeroArtworkStyle(rawValue: _heroArtworkStyleRaw) ?? .fullArtwork
	}
	private var _heroAutoAdvanceInterval: WasmHeroAutoAdvanceInterval {
		WasmHeroAutoAdvanceInterval(rawValue: _heroAutoAdvanceRaw) ?? .default
	}

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _category: String?
	@State private var _filter = "For You"
	@Namespace private var _filterChipNamespace
	@State private var _heroPage = HomeHeroSnapshotStore.load()?.page ?? 0
	/// Scroll-position twin of _heroPage for the native paging
	/// hero (iOS 17+): swipes write it, auto-advance/dots read
	/// _heroPage, and the pager keeps the two in sync.
	@State private var _heroScrollID: String?
	/// Fractional page while the finger presses/drags the page
	/// dots (nil when not scrubbing). Drives the pill stretch
	/// 1:1 with the finger; _heroPage follows the nearest page
	/// so the pager itself moves with the scrub, and release
	/// snaps to that page.
	@State private var _dotsScrub: Double?
	/// Light selection tick for dots navigation, prepared
	/// at scrub start so the first crossing never lags.
	private static let _dotsHaptic = UISelectionFeedbackGenerator()
	/// Wrap last→first snaps instead of springing backwards
	/// through every page.
	@State private var _heroWrapSnap = false
	/// Page the ambient background is showing. It lags _heroPage
	/// until the swipe settles: crossfading a full-screen blurred
	/// layer mid-swipe, while the pager is also compositing, was
	/// a visible frame-rate dip on iPhone 12.
	@State private var _heroBackgroundPage = HomeHeroSnapshotStore.load()?.page ?? 0
	/// Hero sources picker (max 3 sourceKeys, comma-joined;
	/// empty = every source). Settings > Appearance > Home.
	@AppStorage("wasm.hero.sources") private var _heroSourcesRaw = ""
	/// Top 10 Apps sources picker (max 3 sourceKeys,
	/// comma-joined; empty = every source). The original
	/// key is kept so existing choices carry over.
	@AppStorage("wasm.top10.sources") private var _top10SourcesRaw = ""
	/// Top 10 Games has its own independent picker.
	@AppStorage("wasm.top10Games.sources") private var _top10GamesSourcesRaw = ""
	/// Status-bar height, measured from the root geometry, so the
	/// hero artwork can extend up behind the status bar (the
	/// ScrollView's own safe-area inset would otherwise leave a
	/// black strip above it). 47 is the notched-iPhone default
	/// until the first measurement lands.
	@State private var _topSafeInset: CGFloat = 47
	/// Measured window width. The vertical ScrollView proposes no
	/// width to the hero, so without this the page sized itself
	/// to the description's ideal (unwrapped) width and the text
	/// ran off both edges of the screen instead of wrapping.
	@State private var _viewportWidth: CGFloat = UIScreen.main.bounds.width
	/// Measured window height + side safe-area insets,
	/// tracked beside the width for landscape: hero height
	/// adapts to the short side, and content width excludes
	/// the notch side(s) so nothing interactive sits under
	/// the notch / Dynamic Island after rotation.
	@State private var _viewportHeight: CGFloat = UIScreen.main.bounds.height
	@State private var _leadingSafeInset: CGFloat = 0
	@State private var _trailingSafeInset: CGFloat = 0
	/// Exact ScrollView frame height (safe-area viewport:
	/// excludes the tab bar). Landscape hero height is
	/// budgeted from this, never from a % of the window:
	/// greeting + row + hero + dots must end above the
	/// tab bar on the first screen (iPhone 12 landscape
	/// 844x390, tab-safe viewport ~320pt).
	@State private var _scrollViewportHeight: CGFloat = 0
	/// Landscape = wider than tall, from measured geometry
	/// (never the device orientation API, which lags the
	/// actual window during rotation / split view).
	private var _isLandscape: Bool {
		_viewportHeight > 0 && _viewportWidth > _viewportHeight
	}
	/// Width actually usable by Home content. The measuring
	/// GeometryReader sits inside the safe area, so
	/// _viewportWidth is ALREADY the safe-area width
	/// (750 on iPhone 12 landscape) — subtracting the side
	/// insets again double-counted the notch: content and
	/// the ambient background shrank to 656 centred on
	/// screen, leaving black bars/corners on both sides
	/// and clipping the right column. Portrait side
	/// insets are 0, so portrait is unchanged.
	private var _contentWidth: CGFloat {
		max(0, _viewportWidth)
	}
	/// Finger-on-Home flag (reference box, deliberately not
	/// @State/@Published: flipping it must not re-render Home
	/// at the exact moment a scroll starts). Also carries the
	/// deferred catalog-bump state (see _bumpCatalogRevision):
	/// reference-box fields, so marking a bump pending never
	/// invalidates Home mid-scroll either.
	private final class _TouchFlag {
		var touching = false
		var catalogBumpPending = false
		var catalogBumpWaiterRunning = false
	}
	/// Memoized hero pool (reference box, no invalidation):
	/// _heroPool was recomputed on EVERY access — _showsHero,
	/// the ink colours, the background fields, the carousel,
	/// dots, prewarm/auto-advance keys each re-filtered,
	/// re-dated (walking every version of every candidate)
	/// and re-sorted the pool, dozens of times per Home body
	/// evaluation, and body re-evaluates on every hero page
	/// turn. The pool only changes when the captured hero
	/// entries, the hero-source selection, or the hidden
	/// sets change, so cache on exactly those inputs.
	private final class _HeroPoolCache {
		var heroIDs: [String] = []
		var heroIcons: [String?] = []
		var heroVersions: [String?] = []
		var heroDates: [Date] = []
		var heroSubtitles: [String] = []
		/// Banner/screenshot/source identity per hero entry.
		/// Without it the pool served the snapshot copy of a
		/// game (same id/icon/version/date/subtitle, banner
		/// stripped by the snapshot DTO) forever after the
		/// live Arcade catalog landed with real artwork —
		/// the Arcade hero sat on its icon/letter tile.
		var heroArtwork: [String] = []
		var pickedRaw: String?
		var hiddenApps: Set<String> = []
		var hiddenSources: Set<String> = []
		var result: [Entry] = []
		var valid = false
	}
	@State private var _heroPoolCache = _HeroPoolCache()
	/// Memoized Today-card app resolution: the scan is
	/// over the full catalog and ran per card per render.
	private final class _TodayLinkCache {
		var values: [String: (app: ASRepository.App?, entry: Entry?)] = [:]
		/// Bundle/name index over the catalog, rebuilt once
		/// per sections revision. Resolving each Today card
		/// used to scan the WHOLE catalog on the main thread
		/// with localizedCaseInsensitiveContains per entry —
		/// seven cards after every rebuild was a Home hang.
		var indexKey: String?
		var byBundle: [String: Entry] = [:]
		var byName: [String: Entry] = [:]
	}
	@State private var _touch = _TouchFlag()
	/// Pull-to-refresh state (reference box, deliberately not
	/// observed here: only the pinned hero wrapper and the
	/// glass indicator observe it, so pulling never re-renders
	/// the whole Home page). See HomePullRefresh.swift.
	@State private var _pullRefresh = HomePullRefreshModel()
	/// Continuous hero-swipe progress for the ambient background
	/// (reference box, observed only by the background host).
	@State private var _heroTransition = HomeHeroTransitionModel()
	/// Rebuild coalescing gate (reference box, no view
	/// invalidation): sources land one by one during launch,
	/// and every landing used to start a fresh full-catalog
	/// rebuild in a detached task — detached tasks ignore
	/// cancellation, so they piled up and fought each other
	/// (plus decode, network and image work) for the CPU,
	/// which is exactly when Home felt heavy. Now rebuilds
	/// start at most every ~0.9s after the first paint, and a
	/// superseded rebuild checks the generation and bails out
	/// instead of running to completion.
	private final class _RebuildGate: @unchecked Sendable {
		private let lock = NSLock()
		private var generation = 0
		private var lastStart: Date?
		func next() -> Int {
			lock.lock(); defer { lock.unlock() }
			generation += 1
			return generation
		}
		func isCurrent(_ gen: Int) -> Bool {
			lock.lock(); defer { lock.unlock() }
			return gen == generation
		}
		/// Seconds to wait before starting, so bursts coalesce
		/// but a trickle of sources still updates Home ~1/sec
		/// instead of starving until the last one lands.
		func delay(immediate: Bool) -> TimeInterval {
			guard !immediate else { return 0 }
			lock.lock(); defer { lock.unlock() }
			guard let lastStart else { return 0 }
			return max(0, 0.9 - Date().timeIntervalSince(lastStart))
		}
		func markStarted() {
			lock.lock(); defer { lock.unlock() }
			lastStart = Date()
		}
	}
	@State private var _rebuildGate = _RebuildGate()
	@State private var _todayLinkCache = _TodayLinkCache()
	/// Last hero window written to the snapshot store, so an
	/// identical rebuild doesn't rewrite it (and re-prefetch
	/// artwork) again.
	@State private var _lastSnapshotKey = ""
	/// Catalog revision the on-screen sections were built
	/// from; a load-finish rebuild with no new catalogs is a
	/// no-op unless the snapshot is still being held.
	@State private var _lastBuiltRevision = -1
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@Environment(\.layoutDirection) private var _layoutDirection
	@Environment(\.colorScheme) private var _colorScheme

	// MARK: - Real data, derived

	struct Entry: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let sourceID: String?
		let isGitHub: Bool
		let id: String
		/// Repository id (or name): identity for hiding a source from Home.
		let sourceKey: String
		/// `SourceCollections.appKey`: identity for hiding an app from Home.
		let appKey: String
		let date: Date
		let hasScreenshots: Bool
		let isFeatured: Bool
		let nameLower: String
		let sourceLower: String
		let name: String
		let subtitle: String
		let version: String?
		/// Relative-date text, formatted once when the entry
		/// is built (off-main in the rebuild). Formatting it
		/// in the row body meant every visible row paid a
		/// relative-date format on every scroll render.
		let dateText: String?
		/// True when this entry's source is one of the user's
		/// games sources (name/subtitle says games, or most
		/// of its catalog is filed under game categories).
		/// Games to Try is sourced from those first.
		let fromGamesSource: Bool
		/// Real download count from the source, when it has one.
		let downloads: Int64?
		/// Name with version suffixes/punctuation stripped, so
		/// "Feather" and "feather_v1.4.1" dedupe as one app.
		/// Stored, computed once at entry build: as a computed
		/// property it re-ran the separator scan + filter on
		/// every access, and the rebuild/chart passes access
		/// it for every catalog entry several times over.
		let normalizedName: String
		/// For Arcade Games aggregate entries: every original
		/// source key/id carrying this game. Empty for ordinary
		/// entries. Lets Top 10 Games obey its own source
		/// picker even though the row paints from Arcade.
		var originSourceKeys: [String] = []
		static func normalizedName(forNameLower nameLower: String) -> String {
			var s = nameLower
			for sep in ["_v", "-v", " v", "_", "-"] {
				if let r = s.range(of: sep) {
					let tail = s[r.upperBound...]
					if tail.first?.isNumber == true { s = String(s[..<r.lowerBound]); break }
				}
			}
			return s.filter { $0.isLetter || $0.isNumber }
		}
	}


	/// Is this one of the user's games sources? Its name,
	/// id or subtitle says so as a whole word ("iOS Games",
	/// "GameHub"), or — checked by the caller, which has
	/// the catalog — most of its apps are filed under game
	/// categories. Description is deliberately not read: a
	/// general source mentioning "apps and games" is not a
	/// games source.
	static func _isGamesSource(name: String?, id: String?, subtitle: String?) -> Bool {
		let text = [name, id, subtitle].compactMap { $0 }
			.joined(separator: " ").lowercased()
		let words = Set(text.split { !$0.isLetter && !$0.isNumber }
			.map(String.init))
		return !words.isDisjoint(with: ["game", "games", "gaming", "gamez",
									   "gamehub", "gameshub"])
	}

	/// Games to Try admits REAL games only, built on actual
	/// games-library signals — never "any app that landed in
	/// the section". The old test (category contains "game"
	/// OR category is any App Store genre) leaked badly:
	/// Music / Family / Sports / Card are ordinary app
	/// categories too, so music players and sports apps
	/// qualified, and tools/emulators misfiled under "Games"
	/// by a source qualified as well. Strict evidence now:
	/// an explicit Games category or an unambiguous game
	/// genre, ambiguous genres only with a game signal in
	/// the name/description, and a hard veto for known
	/// non-games (signers, stores, emulators, tweaks,
	/// downloaders, utilities) whatever the source claims.
	/// App Store top-games chart matches bypass the category
	/// requirement in _applyTopChartsIfNeeded (Apple's games
	/// chart IS the games library) but never the veto.
	private static func _isRealGame(_ e: Entry, chartMatched: Bool = false) -> Bool {
		let category = (e.app.category ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let name = e.nameLower
		let text = name + " " + e.subtitle.lowercased()
		func hasToken(_ haystack: String, _ tokens: [String]) -> Bool {
			let words = Set(haystack.split { !$0.isLetter && !$0.isNumber }
				.map(String.init))
			return tokens.contains { words.contains($0) }
		}
		// Hard veto: known non-game tools by name, and
		// tool/emulator wording in the name itself. An
		// emulator is not a game, a signer/store/downloader
		// is not a game, however a source files it.
		let vetoNames: Set<String> = [
			"feather", "esign", "gbox", "scarlet", "altstore",
			"sidestore", "trollstore", "livecontainer", "utm",
			"dolphin", "ppsspp", "delta", "provenance",
			"retroarch", "folium", "manicemu", "ignited",
			"aethersx2", "playcover", "whisky", "ryujinx",
			"yuzu", "cemu", "xenia", "rpcs3", "pcsx2",
			"signulous", "appdb", "ipasigner", "zsign",
			"filza", "icleaner", "cercube", "uYouPlus".lowercased(),
		]
		if vetoNames.contains(e.normalizedName) { return false }
		if hasToken(name, ["emulator", "signer", "signing",
						   "sideload", "sideloading", "jailbreak",
						   "tweak", "tweaks", "injector",
						   "downloader", "installer", "certificate",
						   "certificates", "vpn", "cleaner",
						   "wallpaper", "wallpapers", "ringtone",
						   "ringtones", "keyboard", "launcher",
						   "gamepad", "controller"]) {
			return false
		}
		// Description says what it is: an emulator/signing/
		// sideloading tool, even with a clean name.
		if text.contains("emulator for") || text.contains("sign apps")
			|| text.contains("sign ipa") || text.contains("sideload")
			|| text.contains("inject tweak")
			|| text.contains("install ipa") {
			return false
		}
		// Apple's top-games chart is itself the games
		// library: a bundle-ID chart match needs no
		// category evidence (sources file chart games
		// under Entertainment all the time). The tool/
		// emulator vetoes above still apply.
		if chartMatched { return true }
		// Non-game categories veto outright.
		let nonGameCategories: Set<String> = [
			"utilities", "utility", "productivity", "social",
			"social networking", "finance", "business",
			"developer tools", "education", "reference",
			"photo & video", "photography", "health & fitness",
			"lifestyle", "news", "weather", "travel",
			"navigation", "books", "medical", "food & drink",
			"shopping", "entertainment", "tweaks", "emulators",
			"apps", "app", "tools", "other", "miscellaneous",
		]
		if nonGameCategories.contains(category) { return false }
		// Explicit games filing: "Games", "Game", or a
		// category whose words include games/game (e.g.
		// "Games & Entertainment" still counts only when
		// games leads — entertainment-led filing is apps).
		if category == "games" || category == "game"
			|| category.hasPrefix("games ") || category.hasPrefix("games&")
			|| category.hasPrefix("games/") {
			return true
		}
		// Unambiguous App Store game genres: these words
		// are not ordinary app categories.
		let gameGenres: Set<String> = [
			"arcade", "puzzle", "racing", "role playing",
			"role-playing", "rpg", "strategy", "trivia",
			"casino", "dice", "simulation",
		]
		if gameGenres.contains(category) { return true }
		// Ambiguous genres (also plain app categories):
		// only with a corroborating game signal in the
		// name/description.
		let ambiguousGenres: Set<String> = [
			"action", "adventure", "board", "card", "family",
			"music", "sports", "word",
		]
		if ambiguousGenres.contains(category) {
			return hasToken(text, ["game", "games",
								   "level", "levels", "quest",
								   "battle", "racing", "puzzle",
								   "multiplayer", "gameplay"])
		}
		return false
	}

	/// One top source with its newest apps (App Store-style 3-row
	/// horizontal scroll on Home, longer list behind See All).
	/// Browse Categories sections, AresSign order first:
	/// Switch Ports, Modded Games, Photo & Video,
	/// Streaming & TV, Pro Unlocked, Action, Adventure and
	/// RPG, then every existing source category that is not
	/// already represented. A named section is fed only by
	/// real source apps that actually match it (category,
	/// name or description evidence) and is omitted when
	/// nothing matches — never a fake/empty tile. Computed
	/// once in the off-main rebuild (and once on snapshot
	/// restore), never in body.
	static func _makeBrowseCategories(
		byDate: [Entry],
		categories: [(name: String, count: Int)],
		topByCategory: [String: [Entry]]
	) -> [BrowseCategory] {
		typealias Row = (entry: Entry, category: String,
						 text: String, words: Set<String>)
		let rows: [Row] = byDate.map { entry in
			let category = (entry.app.category ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines)
				.lowercased()
			let text = category + " " + entry.nameLower + " "
				+ entry.subtitle.lowercased() + " " + entry.sourceLower
			let words = Set(text.split { !$0.isLetter && !$0.isNumber }
				.map(String.init))
			return (entry, category, text, words)
		}
		let gameGenres: Set<String> = [
			"action", "adventure", "arcade", "board", "card",
			"casino", "dice", "family", "puzzle", "racing",
			"role playing", "role-playing", "rpg", "simulation",
			"sports", "strategy", "trivia", "word",
		]
		func isGame(_ row: Row) -> Bool {
			row.entry.fromGamesSource
				|| row.category.contains("game")
				|| gameGenres.contains(row.category)
		}
		// (title, gradient pair, matcher). Exact AresSign
		// order and colours.
		let named: [(String, UInt, UInt, (Row) -> Bool)] = [
			("Switch Ports", 0x7C3AED, 0x4C1D95, { row in
				row.category.contains("switch")
					|| row.text.contains("switch port")
					|| row.text.contains("nintendo switch")
					|| (row.words.contains("switch") && isGame(row))
					|| (row.words.contains("port") && isGame(row)
						&& row.text.contains("switch"))
			}),
			("Modded Games", 0x22D3EE, 0x0E7490, { row in
				isGame(row) && (row.category.contains("mod")
					|| !row.words.isDisjoint(with: [
						"modded", "mod", "hacked", "cheat", "cheats",
						"unlimited", "mega"]))
			}),
			("Photo & Video", 0xF43F5E, 0xDB2777, { row in
				row.category.contains("photo")
					|| row.category.contains("video")
					|| row.category.contains("camera")
			}),
			("Streaming & TV", 0x38BDF8, 0x2563EB, { row in
				row.category.contains("stream")
					|| row.category == "tv"
					|| row.text.contains("streaming")
					|| row.text.contains("watch movies")
					|| row.text.contains("watch series")
					|| !row.words.isDisjoint(with: ["iptv", "streaming"])
					|| (row.words.contains("tv")
						&& !row.words.isDisjoint(with: [
							"watch", "movies", "series", "live",
							"channels", "stream"]))
			}),
			("Pro Unlocked", 0x6366F1, 0x4338CA, { row in
				row.text.contains("pro unlocked")
					|| row.text.contains("premium unlocked")
					|| row.words.contains("unlocked")
					|| row.text.contains("premium version")
					|| row.text.contains("pro version")
			}),
			("Action", 0xEF4444, 0xB91C1C, { row in
				row.category.contains("action")
			}),
			("Adventure", 0x34D399, 0x047857, { row in
				row.category.contains("adventure")
			}),
			("RPG", 0xA855F7, 0x6D28D9, { row in
				row.category == "rpg"
					|| row.category.contains("role playing")
					|| row.category.contains("role-playing")
					|| row.words.contains("rpg")
			}),
		]
		var out: [BrowseCategory] = []
		for (name, colorA, colorB, matches) in named {
			var seen = Set<String>()
			var entries: [Entry] = []
			var count = 0
			for row in rows where matches(row) {
				let key = (row.entry.app.id ?? row.entry.appKey)
					.lowercased() + "|" + row.entry.normalizedName
				guard seen.insert(key).inserted else { continue }
				count += 1
				if entries.count < 30 { entries.append(row.entry) }
			}
			guard !entries.isEmpty else { continue }
			out.append(BrowseCategory(
				name: name, count: count, entries: entries,
				colorA: colorA, colorB: colorB))
		}
		// Existing source categories after the named eight,
		// minus the ones a named section already represents.
		let represented: Set<String> = [
			"switch ports", "switch", "ports", "modded games",
			"modded", "photo & video", "photo", "video",
			"photography", "streaming & tv", "streaming", "tv",
			"pro unlocked", "action", "adventure", "rpg",
			"role playing", "role-playing",
		]
		for category in categories
		where !represented.contains(category.name.lowercased()) {
			let entries = topByCategory[category.name] ?? []
			guard !entries.isEmpty else { continue }
			let pair = _categoryColorPair(category.name)
			out.append(BrowseCategory(
				name: category.name, count: category.count,
				entries: entries, colorA: pair.0, colorB: pair.1))
		}
		return out
	}

	/// Gradient pair per existing category, matched by name
	/// so real source categories land on consistent colours;
	/// unknown names get a stable pair from the same palette.
	static func _categoryColorPair(_ name: String) -> (UInt, UInt) {
		let key = name.lowercased()
		switch true {
		case key.contains("switch"):
			return (0x7C3AED, 0x4C1D95)
		case key.contains("photo") || key.contains("video")
			|| key.contains("camera"):
			return (0xF43F5E, 0xDB2777)
		case key.contains("stream") || key == "tv":
			return (0x38BDF8, 0x2563EB)
		case key.contains("pro") && key.contains("unlock"):
			return (0x6366F1, 0x4338CA)
		case key.contains("social"):
			return (0xB49AF5, 0x8B5CF6)
		case key.contains("productiv"):
			return (0x86B6E8, 0x5B93D6)
		case key.contains("music") || key.contains("audio"):
			return (0x74C9DC, 0x3FA7C4)
		case key.contains("entertain") || key.contains("movie")
			|| key.contains("film"):
			return (0xF06BA8, 0xD94F8E)
		case key.contains("utilit")
			|| (key.contains("tool") && !key.contains("develop")):
			return (0x8A9BB5, 0x64748B)
		case key.contains("develop") || key.contains("coding"):
			return (0x64748B, 0x334155)
		case key.contains("educat") || key.contains("learn"):
			return (0xF5A83D, 0xE07B24)
		case key.contains("financ") || key.contains("bank")
			|| key.contains("money"):
			return (0x34B37E, 0x1E8A5A)
		case key.contains("health") || key.contains("fitness"):
			return (0xF26D6D, 0xDE3B3B)
		case key.contains("medical"):
			return (0x5BB5D9, 0x2E86AB)
		case key.contains("lifestyle"):
			return (0x4FB286, 0x2E8B6E)
		case key.contains("graphic") || key.contains("design")
			|| key.contains("art"):
			return (0xC084FC, 0x9333EA)
		case key.contains("business"):
			return (0x5B8DEF, 0x3563C9)
		case key.contains("book"):
			return (0xE8934C, 0xC96A24)
		case key.contains("food") || key.contains("drink"):
			return (0xF08A4B, 0xDE6224)
		case key.contains("travel"):
			return (0x4FB3D9, 0x2E86AB)
		case key.contains("sport"):
			return (0x4CAF50, 0x2E7D32)
		case key.contains("news") || key.contains("magazine"):
			return (0xE05252, 0xB92C2C)
		case key.contains("shop"):
			return (0xF27D9D, 0xDE4F79)
		case key.contains("navigat") || key.contains("map"):
			return (0x3FA7A0, 0x237A73)
		case key.contains("weather"):
			return (0x64B5E8, 0x3E8FD0)
		case key.contains("reference"):
			return (0xA98A6D, 0x84684D)
		case key.contains("kid") || key.contains("family"):
			return (0xF2C14E, 0xE89B2E)
		case key.contains("modded") || key.contains("mod"):
			return (0x22D3EE, 0x0E7490)
		case key.contains("tweak"):
			return (0x7C6BD9, 0x5546B8)
		case key.contains("action"):
			return (0xEF4444, 0xB91C1C)
		case key.contains("adventure"):
			return (0x34D399, 0x047857)
		case key.contains("puzzle"):
			return (0xF2B84B, 0xDE9424)
		case key.contains("racing") || key.contains("race"):
			return (0xE05252, 0xB92C2C)
		case key.contains("strategy"):
			return (0x5B6BD9, 0x3D4CB8)
		case key.contains("role") || key.contains("rpg"):
			return (0xA855F7, 0x6D28D9)
		case key.contains("simulation"):
			return (0x4F9DD9, 0x2E74AB)
		case key.contains("casual"):
			return (0xF27D9D, 0xDE4F79)
		case key.contains("board"):
			return (0xA98A6D, 0x84684D)
		case key.contains("card") || key.contains("casino"):
			return (0x3FA66A, 0x23784A)
		case key.contains("indie"):
			return (0xF2C14E, 0xE89B2E)
		case key.contains("game") || key.contains("arcade"):
			return (0x6D6DE8, 0x4F46C9)
		default:
			let palette: [(UInt, UInt)] = [
				(0x6D6DE8, 0x4F46C9), (0x3FA7C4, 0x237A9E),
				(0xF06BA8, 0xD94F8E), (0x34B37E, 0x1E8A5A),
				(0xF5A83D, 0xE07B24), (0x8B5CF6, 0x6D28D9),
			]
			return palette[key.unicodeScalars.reduce(0) {
				$0 + Int($1.value)
			} % palette.count]
		}
	}

	/// One Browse Categories tile (AresSign shape): a named
	/// section fed only by real matching source apps, or an
	/// existing source category. Colours are hex pairs so the
	/// model stays Sendable for the off-main rebuild.
	struct BrowseCategory: Identifiable, Sendable {
		let name: String
		let count: Int
		let entries: [Entry]
		let colorA: UInt
		let colorB: UInt
		var id: String { name }
	}

	private struct SourceRow: Identifiable, Sendable {
		let source: ASRepository
		let sourceKey: String
		let apps: [Entry]
		var id: String { sourceKey }
	}

	/// Shelf identity that survives catalog re-decodes,
	/// rebuilds and the snapshot-to-live swap. The old id
	/// embedded `currentUniqueId`, which falls back to a
	/// per-decode UUID for versions[] apps with no top-level
	/// downloadURL — every rebuild handed those rows a new
	/// SwiftUI identity, destroying and recreating their
	/// icon views (the visible reload/flicker). Bundle id
	/// (or name), version and the download path (query
	/// stripped: tokens there are not identity) are stable
	/// for the same listing; exact duplicates within one
	/// catalog get a deterministic suffix from the caller.
	private static func _stableEntryID(sourceKey: String, app: ASRepository.App) -> String {
		let identity = (app.id?.trimmingCharacters(in: .whitespacesAndNewlines))
			.flatMap { $0.isEmpty ? nil : $0.lowercased() }
			?? app.currentName.lowercased()
		var download = ""
		if let url = app.currentDownloadUrl,
		   var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
			components.scheme = components.scheme?.lowercased()
			components.host = components.host?.lowercased()
			components.query = nil
			components.fragment = nil
			download = components.string ?? ""
		}
		return sourceKey + "/" + identity
			+ "/" + (app.currentVersion ?? "") + "/" + download
	}

	// Sections are computed ONCE per sources change, off the main thread,
	// and cached. Body must never sort/filter every app: with big sources
	// that was re-run on every render (and every download progress tick),
	// which froze Home on open. Lists are capped a little past what the
	// shelf shows so See All has more without keeping whole catalogs.
	private struct Sections: Sendable {
		var entries: [Entry] = []
		var hero: [Entry] = []
		var suggested: [Entry] = []
		var news: [(source: ASRepository, sourceKey: String, item: ASRepository.News)] = []
		var gitHub: [Entry] = []
		var recent: [Entry] = []
		var topRows: [SourceRow] = []
		var categories: [(name: String, count: Int)] = []
		var browseCategories: [BrowseCategory] = []
		var gamesToTry: [Entry] = []
		var topByCategory: [String: [Entry]] = [:]
		var topAll: [Entry] = []
		var top10: [Entry] = []
		var top10Games: [Entry] = []
		/// Catalogs these sections were built from, and the
		/// full catalog app count (snapshot entries are only
		/// the shelf-sized union, so the All chip needs this).
		var sourceCount = 0
		var totalCount = 0
		/// Restored from disk at launch: held on screen until
		/// a live rebuild covers as many sources, so sections
		/// never shrink/jump while catalogs decode behind it.
		var isSnapshot = false
	}
	/// Instant Home: last built sections survive view recreation
	/// (tab switches, language flips), and a cold launch
	/// restores the persisted sections snapshot synchronously —
	/// hero and every shelf in place on the first frame, before
	/// any catalog decodes. Preload + stale refresh run behind
	/// it; the live rebuild replaces it only once complete.
	private static var _cachedSections = _restoredSections()
	@State private var _sections = HomeView._cachedSections

	/// Strict 5-minute gate for the hero + Top 10 lists.
	/// Their sources refresh every 5 minutes, but catalogs
	/// publish constantly (launch trickle, stale refresh,
	/// other sources, chart enrichment) and every publish
	/// used to rebuild/reorder hero + Top 10 on the spot —
	/// they changed alone, all the time. Now the displayed
	/// lists are a frozen capture: a rebuild may replace
	/// them only on the first live capture, when the
	/// 5-minute refresh comes due (and at least 5 minutes
	/// have passed since the capture), or on an explicit
	/// user action (hero/Top 10 source selection change,
	/// source added/removed, pull-to-refresh). Every other
	/// publish rebuilds the remaining shelves and keeps
	/// the captured hero/Top 10 exactly as shown. Static,
	/// like `_cachedSections`, so tab switches / view
	/// recreation cannot reset the clock. Main-actor only:
	/// rebuild, refresh loop and the scroll-idle waiter
	/// all run there.
	private final class _HeroTop10Gate {
		/// When the displayed lists were captured.
		var capturedAt: Date?
		/// The 5-minute refresh fetched; next rebuild swaps.
		var swapDue = false
		/// Pull-to-refresh fetched; next rebuild swaps
		/// regardless of the clock (explicit user action).
		var userSwapDue = false
		/// Selection / source set the capture was made under.
		var selectionKey: String?
		var sourceSetKey: Int?
		/// Due swap held back while the user is scrolling;
		/// applied by the waiter once scroll is idle.
		var pending: (hero: [Entry], top10: [Entry], top10Games: [Entry])?
		var waiterRunning = false
	}
	private static let _heroTop10Gate = _HeroTop10Gate()
	/// Minimum seconds between periodic hero/Top 10 swaps.
	private static let _heroTop10RefreshInterval: TimeInterval = 300

	private var _entries: [Entry] { _sections.entries }
	private var _categories: [(name: String, count: Int)] { _sections.categories }
	private var _browseCategories: [BrowseCategory] { _sections.browseCategories }

	/// Drops apps/sources hidden from Home (cheap: shelf-sized lists).
	private func _visible(_ entries: [Entry], limit: Int? = nil) -> [Entry] {
		var out: [Entry] = []
		out.reserveCapacity(min(entries.count, limit ?? entries.count))
		for entry in entries
		where !_prefs.isAppHidden(appKey: entry.appKey, sourceKey: entry.sourceKey) {
			out.append(entry)
			if let limit, out.count >= limit { break }
		}
		return out
	}

	/// Hero sources the user chose (max 3; empty = every
	/// source, as the picker itself says).
	private var _heroPicked: Set<String> {
		Set(_heroSourcesRaw.split(separator: ",")
			.prefix(3).map(String.init))
	}
	/// The persisted first-frame hero carries no source
	/// identity, so it can only stand in when no hero
	/// sources are chosen; with a selection it could show
	/// an app from an unchosen source. The restored
	/// sections hero (filtered below) covers that case.
	private var _usableHeroSnapshot: HomeHeroSnapshot? {
		_heroPicked.isEmpty ? _snapshot : nil
	}
	/// Newest release date an entry carries: the entry
	/// date, the app-level dates, and every version date,
	/// so a source that lists versions out of order still
	/// ranks by its latest release.
	private static func _heroLatestDate(_ entry: Entry) -> Date {
		var latest = entry.date
		if let date = entry.app.versionDate?.date, date > latest {
			latest = date
		}
		if let date = entry.app.date?.date, date > latest {
			latest = date
		}
		for version in entry.app.versions ?? [] {
			if let date = version.date?.date, date > latest {
				latest = date
			}
		}
		return latest
	}
	private static func _heroBundleKey(_ entry: Entry) -> String {
		(entry.app.id ?? entry.appKey).lowercased()
	}
	/// Everything the hero picture can come from, as one
	/// comparable string (see _HeroPoolCache.heroArtwork).
	private static func _heroArtworkSignature(_ entry: Entry) -> String {
		(entry.sourceID ?? "") + "|" + (entry.app.bannerURL?.absoluteString ?? "")
			+ "|" + entry.app.currentScreenshotURLs.prefix(6)
				.map(\.absoluteString).joined(separator: ",")
			+ "|" + (entry.source.headerURL?.absoluteString ?? "")
	}
	/// The hero is exactly the latest, newest apps from
	/// the sources the user chose: newest release first,
	/// one copy per app, ten at a time. No diversity
	/// scoring, no featured/artwork boost, no seen-app
	/// demotion, and no rotation into older batches —
	/// when a chosen source publishes something newer,
	/// it leads the hero at the next gated swap (the
	/// 5-minute refresh or an explicit user action —
	/// never on a stray publish; see `_HeroTop10Gate`).
	/// Display-side
	/// as well as rebuild-side, so a restored snapshot
	/// built under an older selection/order can never
	/// show an unchosen or out-of-order app. A chosen
	/// selection with no matching apps shows no hero,
	/// never a fallback to unchosen sources.
	private var _heroPool: [Entry] {
		// Memoized on the pool's exact inputs (see
		// _HeroPoolCache): entry identity + icon + version
		// (a re-decoded catalog copy of the same listing
		// with a new icon/version must not serve the stale
		// entry), the selection, and the hidden sets.
		let cache = _heroPoolCache
		let hero = _sections.hero
		if cache.valid,
		   cache.pickedRaw == _heroSourcesRaw,
		   cache.hiddenApps == _prefs.hiddenApps,
		   cache.hiddenSources == _prefs.hiddenSources,
		   cache.heroIDs.count == hero.count,
		   zip(cache.heroIDs, hero).allSatisfy({ $0 == $1.id }),
		   zip(cache.heroIcons, hero).allSatisfy({
			   $0 == $1.app.iconURL?.absoluteString
		   }),
		   zip(cache.heroVersions, hero).allSatisfy({ $0 == $1.version }),
		   zip(cache.heroDates, hero).allSatisfy({ $0 == $1.date }),
		   zip(cache.heroSubtitles, hero).allSatisfy({ $0 == $1.subtitle }),
		   cache.heroArtwork == hero.map(Self._heroArtworkSignature) {
			return cache.result
		}
		let picked = _heroPicked
		let candidates = _visible(hero).filter {
			picked.isEmpty
				|| picked.contains($0.sourceKey)
				|| ($0.sourceID.map { picked.contains($0) } ?? false)
		}
		let dated = candidates.map { (entry: $0, date: Self._heroLatestDate($0)) }
		let sorted = dated.sorted {
			if $0.date != $1.date { return $0.date > $1.date }
			return $0.entry.id < $1.entry.id
		}.map(\.entry)
		var seen = Set<String>()
		var out: [Entry] = []
		for entry in sorted
		where seen.insert(Self._heroBundleKey(entry)).inserted {
			out.append(entry)
			if out.count >= 10 { break }
		}
		cache.heroIDs = hero.map(\.id)
		cache.heroIcons = hero.map { $0.app.iconURL?.absoluteString }
		cache.heroVersions = hero.map(\.version)
		cache.heroDates = hero.map(\.date)
		cache.heroSubtitles = hero.map(\.subtitle)
		cache.heroArtwork = hero.map(Self._heroArtworkSignature)
		cache.pickedRaw = _heroSourcesRaw
		cache.hiddenApps = _prefs.hiddenApps
		cache.hiddenSources = _prefs.hiddenSources
		cache.result = out
		cache.valid = true
		return out
	}
	private var _hero: [Entry] { _heroPool }
	private var _suggested: [Entry] { _visible(_sections.suggested, limit: 12) }
	private var _gamesToTry: [Entry] { _visible(_sections.gamesToTry, limit: 9) }
	private var _news: [(source: ASRepository, sourceKey: String, item: ASRepository.News)] {
		_sections.news.filter { !_prefs.hiddenSources.contains($0.sourceKey) }
	}
	private var _gitHubReleases: [Entry] { _visible(_sections.gitHub, limit: 6) }
	private var _recentlyAdded: [Entry] { _visible(_sections.recent, limit: 12) }
	private var _topSourceRows: [SourceRow] {
		_sections.topRows.compactMap { row in
			guard !_prefs.hiddenSources.contains(row.sourceKey) else { return nil }
			let apps = _visible(row.apps, limit: 12)
			return apps.isEmpty ? nil : SourceRow(source: row.source, sourceKey: row.sourceKey, apps: apps)
		}
	}
	/// At most 3 sources per Top 10 row, even if an older
	/// build or a restored backup stored more. Apps and
	/// Games selections are independent and persisted
	/// under separate keys.
	private static func _pickedSources(_ raw: String) -> Set<String> {
		Set(raw.split(separator: ",").prefix(3).map(String.init))
	}
	private var _top10Picked: Set<String> {
		Self._pickedSources(_top10SourcesRaw)
	}
	private var _top10GamesPicked: Set<String> {
		Self._pickedSources(_top10GamesSourcesRaw)
	}
	private func _inTop10Sources(_ entry: Entry) -> Bool {
		let picked = _top10Picked
		guard !picked.isEmpty else { return true }
		return picked.contains(entry.sourceKey)
			|| (entry.sourceID.map { picked.contains($0) } ?? false)
	}
	private func _inTop10GamesSources(_ entry: Entry) -> Bool {
		Self._inTop10GamesSources(entry, picked: _top10GamesPicked)
	}
	private static func _inTop10GamesSources(
		_ entry: Entry, picked: Set<String>
	) -> Bool {
		guard !picked.isEmpty else { return true }
		// Choosing Arcade Games itself means the whole
		// strict-games aggregate, exactly as before.
		if picked.contains(BuiltInSources.gamesIdentifier)
			|| picked.contains(BuiltInSources.gamesName) {
			return true
		}
		return picked.contains(entry.sourceKey)
			|| (entry.sourceID.map { picked.contains($0) } ?? false)
			|| !picked.isDisjoint(with: entry.originSourceKeys)
	}
	/// Display filter as a safety belt over the rebuild
	/// filter: a restored snapshot built under a previous
	/// selection can never show apps from unchosen sources
	/// while the live rebuild is still running.
	private var _top10: [Entry] {
		_visible(_sections.top10.filter { _inTop10Sources($0) }, limit: 10)
	}
	/// Top 10 Games: the strict Arcade Games aggregate
	/// only (hard-veto classifier in BuiltInSources, so
	/// games only — no emulators, no apps), best-rated
	/// recent first (see _rankTop10Games),
	/// filtered by its own max-3 source picker. Built and
	/// gated with hero/Top 10 (5-minute freeze). The
	/// display filter is the safety belt for snapshots
	/// built under a previous Games selection.
	private var _top10Games: [Entry] {
		_visible(_sections.top10Games.filter {
			_inTop10GamesSources($0)
		}, limit: 10)
	}
	private var _top10GamesAll: [Entry] {
		_visible(_sections.top10Games.filter {
			_inTop10GamesSources($0)
		}, limit: 30)
	}
	private var _topApps: [Entry] {
		_visible(_category.flatMap { _sections.topByCategory[$0] } ?? _sections.topAll, limit: 10)
	}

	/// Identity of the stored source set (FetchRequest order
	/// is name-sorted, so this is stable across renders).
	private var _sourceSetKey: Int {
		var hasher = Hasher()
		for source in _sources { hasher.combine(source.sourceURL) }
		return hasher.finalize()
	}

	private var _sourcesKey: Int {
		// Bumped only by the onReceive catalog/completed-load
		// hooks in body — Home does not observe the sources
		// model itself (see the property note at the top).
		// The Top 10 selection rides along so changing it in
		// Settings rebuilds the shelf from the chosen
		// sources right away, with no catalog change needed.
		_catalogRevision &* 31 &+ SourceCollections.shared.hiddenApps.count
			&+ _top10SourcesRaw.hashValue
			&+ _top10GamesSourcesRaw.hashValue
			&+ _heroSourcesRaw.hashValue
			&+ _heroArtworkStyleRaw.hashValue
	}

	/// Identity for the 5-minute hero/Top 10 source
	/// refresh task: either selection changing (or the
	/// source set) restarts the clock.
	private var _heroRefreshKey: String {
		_heroSourcesRaw + "|" + _top10SourcesRaw + "|" + _top10GamesSourcesRaw + "|" + String(_sourceSetKey)
	}

	/// Selection identity the hero/Top 10 capture was made
	/// under; a change is an explicit user action and
	/// swaps immediately, gate or no gate.
	private var _heroTop10SelectionKey: String {
		_heroSourcesRaw + "|" + _top10SourcesRaw
			+ "|" + _top10GamesSourcesRaw
	}

	/// Sources the 5-minute refresh re-fetches. Arcade
	/// Games is synthesized from every source and the
	/// Top 10 Games row always feeds from it, so the
	/// refresh covers every stored source; unchanged
	/// catalogs answer 304 via ETag revalidation and
	/// publish nothing, keeping the tick light.
	private func _heroTop10RefreshSources() -> [AltSource] {
		Array(_sources)
	}

	/// Every 5 minutes while the app is active, re-fetch
	/// the hero + Top 10 sources' catalogs so a newer
	/// release from a chosen source enters on its own —
	/// no pull-to-refresh, and unrelated to the hero page
	/// auto-advance. This loop is the ONLY periodic path
	/// allowed to change the displayed hero/Top 10 (see
	/// `_HeroTop10Gate`): it fetches, marks the swap due,
	/// and forces one rebuild to consume it. Publishes
	/// landing during the fetch rebuild the other shelves
	/// and keep the frozen capture. Light by construction:
	/// unchanged catalogs answer 304 via ETag
	/// revalidation and publish nothing, other sources
	/// stay stale-filtered inside reload(). The first
	/// tick is a full 5 minutes out, and a tick never
	/// fires before 5 minutes have passed since the last
	/// capture (the first capture can land minutes after
	/// launch, inside the first sleep) — swaps are never
	/// closer than 5 minutes. Background ticks are
	/// skipped, not queued — iOS suspends the sleep
	/// anyway, and foregrounding has its own stale
	/// refresh (which, per the gate, does not reorder
	/// hero/Top 10 by itself).
	private func _refreshHeroSourcesLoop() async {
		while !Task.isCancelled {
			try? await Task.sleep(
				nanoseconds: UInt64(Self._heroTop10RefreshInterval * 1_000_000_000))
			guard !Task.isCancelled else { return }
			guard UIApplication.shared.applicationState == .active
			else { continue }
			if let capturedAt = Self._heroTop10Gate.capturedAt {
				let wait = Self._heroTop10RefreshInterval
					- Date().timeIntervalSince(capturedAt)
				if wait > 0 {
					try? await Task.sleep(
						nanoseconds: UInt64(wait * 1_000_000_000))
					guard !Task.isCancelled,
						  UIApplication.shared.applicationState == .active
					else { continue }
				}
			}
			let changed = _heroTop10RefreshSources()
			guard !changed.isEmpty else { continue }
			await _sourcesVM.reload(changed)
			guard !Task.isCancelled else { return }
			Self._heroTop10Gate.swapDue = true
			// Force the consuming rebuild even if every
			// catalog answered 304 and published nothing:
			// the due swap (and its chart pass) still runs
			// once, then the gate closes for 5 minutes.
			_bumpCatalogRevision()
		}
	}

	/// Explicit user refresh (pull / accessibility action)
	/// finished fetching: allow the next rebuild to swap
	/// hero/Top 10 now, clock or no clock, and force that
	/// rebuild even if nothing published.
	private func _requestHeroTop10UserSwap() {
		Self._heroTop10Gate.userSwapDue = true
		_catalogRevision &+= 1
	}

	/// Catalog-driven invalidation, scroll-aware. Every
	/// catalog publish / completed load / due 5-minute swap
	/// used to bump _catalogRevision on the spot: that one
	/// @State write re-evaluated the whole Home body (and
	/// restarted the section rebuild, whose apply then
	/// re-rendered every shelf) even mid-scroll — during a
	/// launch/refresh trickle that landed every ~0.15-0.9s
	/// under the finger, which is the Home hang/jank that
	/// survived every per-view isolation. While the user is
	/// scrolling and Home already has content, coalesce
	/// bumps and land ONE when scroll goes idle (capped, so
	/// a long continuous scroll still updates within ~4s;
	/// the hero/Top 10 swap deferral already in the rebuild
	/// then applies on top). Empty Home (first install, no
	/// snapshot) never waits: first content paints at once.
	private func _bumpCatalogRevision() {
		guard _touch.touching, !_sections.entries.isEmpty else {
			_catalogRevision &+= 1
			return
		}
		_touch.catalogBumpPending = true
		guard !_touch.catalogBumpWaiterRunning else { return }
		_touch.catalogBumpWaiterRunning = true
		let touch = _touch
		Task { @MainActor in
			var waited: TimeInterval = 0
			while touch.catalogBumpPending, touch.touching, waited < 4 {
				try? await Task.sleep(nanoseconds: 200_000_000)
				waited += 0.2
			}
			touch.catalogBumpWaiterRunning = false
			if touch.catalogBumpPending {
				touch.catalogBumpPending = false
				_catalogRevision &+= 1
			}
		}
	}

	private func _rebuildSections() async {
		let revision = _sourcesVM.revision &* 31
			&+ SourceCollections.shared.hiddenApps.count
			&+ _top10SourcesRaw.hashValue
			&+ _top10GamesSourcesRaw.hashValue
			&+ _heroSourcesRaw.hashValue
			&+ _heroArtworkStyleRaw.hashValue
		// A due hero/Top 10 swap forces its rebuild even
		// when no catalog changed (all-304 refresh, pull
		// with nothing new): the swap + chart pass run
		// once, then the gate closes again.
		let heroGate = Self._heroTop10Gate
		if revision == _lastBuiltRevision, !_sections.isSnapshot,
		   !heroGate.swapDue, !heroGate.userSwapDue,
		   !(heroGate.capturedAt == nil && _sourcesVM.isFinished) { return }
		// Coalesce refresh bursts: catalogs publish one by one,
		// and rebuilding + redrawing all of Home for each one
		// is exactly the scroll hitch during a refresh. First
		// paint (nothing on screen yet) stays immediate; later
		// rebuilds throttle to ~1/sec (a plain debounce would
		// starve while sources keep trickling in), and the
		// generation gate makes a superseded detached rebuild
		// bail out instead of piling up behind the new one.
		let gate = _rebuildGate
		let generation = gate.next()
		let wait = gate.delay(immediate: _sections.entries.isEmpty)
		if wait > 0 {
			try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
			guard !Task.isCancelled, gate.isCurrent(generation) else { return }
		}
		gate.markStarted()
		// fallbackKey: a source whose repository ships no id AND
		// no name used to key as "" — every such source collided
		// into one (duplicate entry ids, one merged hero/top row,
		// hiding one hid all). Key those by their stored identity
		// (identifier / URL), never by the empty string.
		let pairs: [(repo: ASRepository, sourceID: String?, isGitHub: Bool, fallbackKey: String)] =
			_sourcesVM.sources
				.filter { $0.key.identifier != BuiltInSources.gamesIdentifier }
				.enumerated().map { index, pair in
				let (alt, repo) = pair
				return (repo, alt.identifier,
						alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil,
						alt.identifier ?? alt.sourceURL?.absoluteString ?? "source-\(index)")
			}
		// Arcade Games is an aggregate of games already in
		// the catalogs above, so it stays out of the general
		// Home entries (every shelf would duplicate). But it
		// IS a real choosable hero source: excluding it here
		// outright meant picking Arcade Games for the hero
		// matched zero entries and the hero showed nothing
		// from it. Capture its catalog separately and feed
		// it to the hero candidates only (below).
		let arcadeRepo = _sourcesVM.sources.first {
			$0.key.identifier == BuiltInSources.gamesIdentifier
		}?.value
		let globallyHidden = SourceCollections.shared.hiddenApps
		// Hero is the latest, newest apps from the chosen
		// hero sources (see _heroPool): candidates are
		// rebuilt from the live catalog on every source
		// update, but the displayed hero/Top 10 only swap
		// through the 5-minute gate at apply time (see
		// `_HeroTop10Gate`). Clear
		// the old daily-cache and seen-rotation keys left by
		// the short-lived stable/diverse-hero builds.
		let defaults = UserDefaults.standard
		defaults.removeObject(forKey: "wasm.hero.cachedIDs")
		defaults.removeObject(forKey: "wasm.hero.cachedDay")
		defaults.removeObject(forKey: "wasm.hero.cachedSources")
		defaults.removeObject(forKey: "wasm.hero.seenKeys")
		defaults.removeObject(forKey: "wasm.hero.rotation")
		// Top 10 Apps/Games sources (max 3 each; empty =
		// every source), captured before the detached
		// rebuild. Independent selections.
		let top10Picked = _top10Picked
		let top10GamesPicked = _top10GamesPicked
		// Hero sources (max 3 SOURCES; empty = every source),
		// captured the same way. The hero below is built from
		// these sources only.
		let heroPicked = Set(_heroSourcesRaw.split(separator: ",")
			.prefix(3).map(String.init))
		// Utility, not userInitiated: a full-catalog rebuild
		// at userInitiated competed core-for-core with
		// scroll/render (and the width-8 catalog decodes)
		// on iPhone 12's two performance cores — the
		// snapshot/previous sections stay painted meanwhile,
		// so the rebuild must yield to the finger, not race
		// it. Same priority as the chart/persist passes.
		let built = await Task.detached(priority: .utility) { () -> Sections in
			// Hero/row subtitle = the raw source description, which
			// is often markdown: image/link syntax, bare URLs and
			// HTML tags form single unbreakable tokens hundreds of
			// characters long — unwrappable, so the hero text ran
			// off both edges and clipped. Strip that once here
			// (off-main, regexes compiled once per rebuild), keep
			// the first readable paragraph, collapse whitespace.
			let mdImage = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\([^)]*\)"#)
			let mdLink = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*\)"#)
			let htmlTag = try? NSRegularExpression(pattern: #"<[^>]+>"#)
			let bareURL = try? NSRegularExpression(pattern: #"(?:https?://|www\.)\S+"#)
			func cleanSubtitle(_ raw: String) -> String {
				// Only the first ~40 words survive, so never run
				// four regexes over a multi-KB description, and
				// plain text (the common case) skips them entirely.
				var text = String(raw.prefix(1200))
				if !text.contains("[") && !text.contains("<")
					&& !text.contains("http") && !text.contains("www.")
					&& !text.contains("#") && !text.contains("*")
					&& !text.contains("`") {
					return text.split(whereSeparator: { $0.isWhitespace })
						.prefix(40).joined(separator: " ")
				}
				for (regex, template) in [(mdImage, ""), (mdLink, "$1"),
										  (htmlTag, " "), (bareURL, "")] {
					guard let regex else { continue }
					text = regex.stringByReplacingMatches(
						in: text, range: NSRange(text.startIndex..., in: text),
						withTemplate: template)
				}
				text = text.replacingOccurrences(
					of: "[#>*_`~|]+", with: " ", options: .regularExpression)
				let words = text.split(whereSeparator: { $0.isWhitespace })
				return words.prefix(40).joined(separator: " ")
			}
			// Relative-date text cached by hour bucket (same
			// as the snapshot restore): formatting it per
			// entry ran a relative-date format for every app
			// in every catalog on every rebuild, though only
			// shelf-sized lists ever display it and entries
			// in the same hour share identical text.
			var dateTextCache: [Int: String] = [:]
			func dateText(_ date: Date?) -> String? {
				guard let date, date != .distantPast else { return nil }
				let bucket = Int(date.timeIntervalSince1970 / 3600)
				if let hit = dateTextCache[bucket] { return hit }
				let text = date.formatted(.relative(presentation: .named))
				dateTextCache[bucket] = text
				return text
			}
			var out = Sections()
			var entries: [Entry] = []
			entries.reserveCapacity(pairs.reduce(0) { $0 + $1.repo.apps.count })
			// Exact-duplicate listings (same source, bundle,
			// version, download path) share a stable id; the
			// suffix keeps ForEach identities unique and is
			// deterministic in catalog order.
			var stableIDCounts: [String: Int] = [:]
			for (repo, sourceID, gh, fallbackKey) in pairs {
				// Superseded by a newer rebuild: bail instead of
				// finishing work nobody will paint.
				if !gate.isCurrent(generation) { return Sections() }
				let featured = Set(repo.featuredApps ?? [])
				let sourceLower = (repo.name ?? "").lowercased()
				let namedKey = [repo.id, repo.name]
					.compactMap { $0?.trimmingCharacters(in: .whitespaces) }
					.first { !$0.isEmpty }
				let sourceKey = namedKey ?? fallbackKey
				// Games source? Name/id/subtitle says games, or
				// at least half its catalog (min 4 apps) is
				// filed under a game category/genre.
				let gameCategoryNames: Set<String> = [
					"action", "adventure", "arcade", "board", "card",
					"casino", "dice", "family", "music", "puzzle",
					"racing", "role playing", "role-playing", "rpg",
					"simulation", "sports", "strategy", "trivia", "word",
				]
				let gameFiled = repo.apps.reduce(0) { count, app in
					let cat = (app.category ?? "")
						.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
					return count + ((cat.contains("game")
						|| gameCategoryNames.contains(cat)) ? 1 : 0)
				}
				let fromGamesSource = HomeView._isGamesSource(
						name: repo.name, id: repo.id, subtitle: repo.subtitle)
					|| (repo.apps.count >= 4 && gameFiled * 2 >= repo.apps.count)
				for app in repo.apps {
					// Apps hidden everywhere stay off Home too.
					if SourceCollections.isHidden(app, in: repo, hidden: globallyHidden) { continue }
					let appName = app.currentName
					let stableBase = HomeView._stableEntryID(sourceKey: sourceKey, app: app)
					let stableCount = stableIDCounts[stableBase, default: 0]
					stableIDCounts[stableBase] = stableCount + 1
					entries.append(Entry(
						source: repo, app: app, sourceID: sourceID, isGitHub: gh,
						id: stableCount == 0 ? stableBase : stableBase + "#\(stableCount + 1)",
						sourceKey: sourceKey,
						appKey: SourceCollections.appKey(app, in: repo),
						date: app.currentDate?.date ?? .distantPast,
						hasScreenshots: app.firstScreenshotURL != nil,
						isFeatured: app.id.map { featured.contains($0) } ?? false,
						nameLower: appName.lowercased(),
						sourceLower: sourceLower,
						name: appName,
						subtitle: cleanSubtitle(app.currentDescription ?? repo.name ?? ""),
						version: app.currentVersion,
						dateText: dateText(app.currentDate?.date),
						fromGamesSource: fromGamesSource,
						downloads: app.currentDownloadCount,
						normalizedName: Entry.normalizedName(
							forNameLower: appName.lowercased())))
				}
			}
			// Superseded rebuilds bail between phases, not
			// only per source: the phases below (Arcade
			// origins, games grouping, browse rows) are the
			// expensive half, and detached tasks ignore
			// cancellation — stale copies used to run to
			// completion against the live rebuild + scroll.
			if !gate.isCurrent(generation) { return Sections() }
			out.entries = entries
			// Deterministic: date ties break by id, so the same catalog
			// always yields the same order regardless of load order.
			let byDate = entries.sorted {
				if $0.date != $1.date { return $0.date > $1.date }
				return $0.id < $1.id
			}
			// Hero: exactly the latest, newest apps from the
			// chosen hero sources — newest release first, one
			// copy per app, ten at a time. Nothing else ranks
			// here: no featured/artwork/diversity scoring and
			// no seen-app demotion, so the first hero card is
			// always the newest release those sources carry.
			// (Category helpers below serve Games to Try.)
			let gameGenres: Set<String> = [
				"action", "adventure", "arcade", "board", "card",
				"casino", "dice", "family", "music", "puzzle",
				"racing", "role playing", "role-playing", "rpg",
				"simulation", "sports", "strategy", "trivia", "word",
			]
			func category(of e: Entry) -> String {
				(e.app.category ?? "")
					.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			}
			func isGameCategory(_ category: String) -> Bool {
				// App Store game genres: many sources file a game
				// under its genre instead of literally "Games".
				category.contains("game") || gameGenres.contains(category)
			}
			func heroKey(_ e: Entry) -> String {
				(e.app.id ?? e.appKey).lowercased()
			}
			func heroCategory(_ category: String, game: Bool) -> String {
				category.isEmpty ? (game ? "games" : "apps") : category
			}
			// Arcade Games entries, built every rebuild:
			// they feed Top 10 Games always, and the hero
			// when the user chose Arcade as a hero source
			// (the picker stores its repo id). The aggregate
			// is already strict-games-only and deduped to
			// the newest copy per game by BuiltInSources,
			// with artwork merged across copies.
			var arcadeEntries: [Entry] = []
			if let arcadeRepo {
				var arcadeIDCounts: [String: Int] = [:]
				// Light: the aggregate can hold 2,000 games
				// but hero + Top 10 Games only ever show the
				// latest few — date-sort the raw apps first
				// (cheap) and build Entries (subtitle
				// cleaning etc.) for the newest 300 only,
				// ample headroom for hidden games.
				func arcadeLatest(_ app: ASRepository.App) -> Date {
					var latest = app.currentDate?.date ?? .distantPast
					if let d = app.versionDate?.date, d > latest { latest = d }
					if let d = app.date?.date, d > latest { latest = d }
					for v in app.versions ?? [] {
						if let d = v.date?.date, d > latest { latest = d }
					}
					return latest
				}
				func arcadeIdentity(_ app: ASRepository.App) -> String {
					(app.id?.lowercased() ?? "name:") + "|"
						+ Entry.normalizedName(
							forNameLower: app.currentName.lowercased())
				}
				// Which original sources carry each Arcade game.
				// Only identities present in the aggregate are
				// collected, so this stays light over a huge
				// catalog. Both the picker key and the stored
				// source id are kept, matching Apps filtering.
				let arcadeIdentities = Set(arcadeRepo.apps.map(arcadeIdentity))
				var arcadeOrigins: [String: Set<String>] = [:]
				for entry in entries {
					let identity = arcadeIdentity(entry.app)
					guard arcadeIdentities.contains(identity) else { continue }
					arcadeOrigins[identity, default: []].insert(entry.sourceKey)
					if let sourceID = entry.sourceID {
						arcadeOrigins[identity, default: []].insert(sourceID)
					}
				}
				let arcadeSorted = arcadeRepo.apps
					.map { (app: $0, date: arcadeLatest($0)) }
					.sorted { $0.date > $1.date }
				// Newest 300 overall (hero), plus — when Games
				// sources are chosen — the newest 300 from those
				// sources, so a chosen source whose games are
				// older than the global newest 300 still fills
				// its row. Union, deduped by listing identity.
				var arcadeApps = Array(arcadeSorted.prefix(300))
				if !top10GamesPicked.isEmpty,
				   !top10GamesPicked.contains(BuiltInSources.gamesIdentifier),
				   !top10GamesPicked.contains(BuiltInSources.gamesName) {
					var seenListings = Set(arcadeApps.map {
						arcadeIdentity($0.app) + "|"
							+ ($0.app.currentDownloadUrl?.absoluteString ?? "")
							+ "|" + ($0.app.currentVersion ?? "")
					})
					for dated in arcadeSorted where arcadeApps.count < 600 {
						let origins = arcadeOrigins[arcadeIdentity(dated.app)] ?? []
						guard !top10GamesPicked.isDisjoint(with: origins)
						else { continue }
						let listing = arcadeIdentity(dated.app) + "|"
							+ (dated.app.currentDownloadUrl?.absoluteString ?? "")
							+ "|" + (dated.app.currentVersion ?? "")
						guard seenListings.insert(listing).inserted else { continue }
						arcadeApps.append(dated)
						if arcadeApps.count >= 600 { break }
					}
				}
				for dated in arcadeApps {
					let app = dated.app
					if SourceCollections.isHidden(app, in: arcadeRepo, hidden: globallyHidden) { continue }
					let appName = app.currentName
					let stableBase = HomeView._stableEntryID(
						sourceKey: BuiltInSources.gamesIdentifier, app: app)
					let stableCount = arcadeIDCounts[stableBase, default: 0]
					arcadeIDCounts[stableBase] = stableCount + 1
					arcadeEntries.append(Entry(
						source: arcadeRepo, app: app,
						sourceID: BuiltInSources.gamesIdentifier,
						isGitHub: false,
						id: stableCount == 0 ? stableBase : stableBase + "#\(stableCount + 1)",
						sourceKey: BuiltInSources.gamesIdentifier,
						appKey: SourceCollections.appKey(app, in: arcadeRepo),
						date: app.currentDate?.date ?? .distantPast,
						hasScreenshots: app.firstScreenshotURL != nil,
						isFeatured: false,
						nameLower: appName.lowercased(),
						sourceLower: BuiltInSources.gamesName.lowercased(),
						name: appName,
						subtitle: cleanSubtitle(app.currentDescription ?? BuiltInSources.gamesName),
						version: app.currentVersion,
						dateText: dateText(app.currentDate?.date),
						fromGamesSource: true,
						downloads: app.currentDownloadCount,
						normalizedName: Entry.normalizedName(
							forNameLower: appName.lowercased()),
						originSourceKeys: Array(
							arcadeOrigins[arcadeIdentity(app)] ?? []).sorted()))
				}
			}
			// Date each candidate ONCE before sorting: the
			// comparator used to call _heroLatestDate (a walk
			// over every version of the app) on both sides of
			// every comparison — with no hero sources chosen
			// the candidate list is the whole catalog, so one
			// rebuild paid ~n·log n version walks.
			let arcadeForHero = (heroPicked.contains(BuiltInSources.gamesIdentifier)
				|| heroPicked.contains(BuiltInSources.gamesName))
				? arcadeEntries : []
			let heroCandidates = (entries.filter {
				heroPicked.isEmpty
					|| heroPicked.contains($0.sourceKey)
					|| ($0.sourceID.map { heroPicked.contains($0) } ?? false)
			} + arcadeForHero)
				.map { (entry: $0, date: HomeView._heroLatestDate($0)) }
				.sorted {
					if $0.date != $1.date { return $0.date > $1.date }
					return $0.entry.id < $1.entry.id
				}
				.map(\.entry)
			var heroSeen = Set<String>()
			var hero: [Entry] = []
			for entry in heroCandidates
			where heroSeen.insert(heroKey(entry)).inserted {
				hero.append(entry)
				if hero.count >= 10 { break }
			}
			out.hero = hero
			// Top 10 Games candidates: latest strict Arcade
			// games from its own chosen sources (max 3;
			// none = every source; Arcade itself = whole
			// aggregate), one copy per game (bundle +
			// normalized name), dated once before sorting
			// like the hero. Keep 60 recent candidates:
			// _applyTopChartsIfNeeded re-ranks them by real
			// App Store rating + recency, and the headroom
			// means hiding a game still leaves ten.
			let gamesDated = arcadeEntries
				.filter {
					HomeView._inTop10GamesSources(
						$0, picked: top10GamesPicked)
				}
				.map { (entry: $0, date: HomeView._heroLatestDate($0)) }
				.sorted {
					if $0.date != $1.date { return $0.date > $1.date }
					return $0.entry.id < $1.entry.id
				}
			var gamesSeen = Set<String>()
			for dated in gamesDated {
				let entry = dated.entry
				guard gamesSeen.insert(heroKey(entry)).inserted,
					  gamesSeen.insert("n:" + entry.normalizedName).inserted
				else { continue }
				out.top10Games.append(entry)
				if out.top10Games.count >= 60 { break }
			}
			if !gate.isCurrent(generation) { return Sections() }
			var seen = Set<String>()
			for e in out.hero + byDate where e.hasScreenshots {
				// Bundle key, not entry id: an Arcade hero game
				// and its origin-source copy are one game and
				// must not both land in Suggested.
				if seen.insert(heroKey(e)).inserted { out.suggested.append(e) }
				if out.suggested.count >= 30 { break }
			}
			// Games to Try = the MOST IMPORTANT games in the
			// catalog, not the newest uploads. Importance is
			// scored from real signals only, strongest first:
			// download counts a source actually reports, how
			// many of his sources carry the same game (a game
			// every repo mirrors is a game people want), and a
			// source featuring it. Artwork is a small quality
			// bonus and recency only a tiebreak, so a random
			// fresh upload can no longer push a big game off
			// the shelf. _applyTopChartsIfNeeded then puts
			// App Store top-games chart matches first, in
			// chart order. Keep 30 so hiding a game or source
			// still leaves a full See All page.
			// Grouped by bundle id over ALL copies (not the
			// newest-first dedupe): the copy shown is the best
			// one (most downloads, then featured/artwork/newest)
			// and the copy count itself is an importance signal.
			typealias GameGroup = (entry: Entry, category: String,
				copies: Int, featured: Bool, downloads: Int64,
				fromGamesSource: Bool)
			var gameGroups: [String: GameGroup] = [:]
			var gameNameKeys: [String: String] = [:]
			for e in entries {
				let cat = category(of: e)
				// Real games only (strict classifier), and
				// deduped by normalized name as well as
				// bundle: the same game re-uploaded under
				// another bundle/name variant is one game.
				guard HomeView._isRealGame(e) else { continue }
				let key = gameNameKeys[e.normalizedName] ?? heroKey(e)
				gameNameKeys[e.normalizedName] = key
				let downloads = e.downloads ?? 0
				guard var group = gameGroups[key] else {
					gameGroups[key] = (e, heroCategory(cat, game: true),
						1, e.isFeatured, downloads, e.fromGamesSource)
					continue
				}
				group.copies += 1
				group.fromGamesSource = group.fromGamesSource || e.fromGamesSource
				group.featured = group.featured || e.isFeatured
				group.downloads = max(group.downloads, downloads)
				let current = group.entry
				// The copy shown comes from the games source
				// when one carries the game.
				let better = e.fromGamesSource != current.fromGamesSource
					? e.fromGamesSource
					: downloads != (current.downloads ?? 0)
						? downloads > (current.downloads ?? 0)
						: e.isFeatured != current.isFeatured
							? e.isFeatured
							: e.hasScreenshots != current.hasScreenshots
								? e.hasScreenshots
								: e.date > current.date
				if better { group.entry = e }
				gameGroups[key] = group
			}
			// Static score once per game, arithmetic in the loop.
			typealias GameCandidate = (entry: Entry, category: String, base: Double)
			var gamePool: [GameCandidate] = gameGroups.values.map { group in
				let e = group.entry
				var base = 0.0
				// Games to Try is sourced from the user's games
				// source(s) first: every game they carry ranks
				// ahead of the general catalog, which only
				// fills the shelf when the games sources run
				// out (or the user has none) — the existing
				// real-games importance order is the fallback.
				if group.fromGamesSource { base += 1_000 }
				if group.downloads > 0 {
					base += min(40, log10(Double(group.downloads) + 1) * 7)
				}
				base += min(24, Double(group.copies - 1) * 8)
				if group.featured { base += 14 }
				if e.hasScreenshots { base += 6 }
				if e.app.iconURL != nil { base += 2 }
				if e.date != .distantPast {
					let ageDays = max(0, Date().timeIntervalSince(e.date) / 86_400)
					base += max(0, 6 - ageDays / 30)
				}
				return (e, group.category, base)
			}
			var gameSourcePicks: [String: Int] = [:]
			var gameCategoryPicks: [String: Int] = [:]
			while out.gamesToTry.count < 30, !gamePool.isEmpty {
				var bestIndex = 0
				var bestScore = -Double.infinity
				for (index, cand) in gamePool.enumerated() {
					var score = cand.base
					// Mild diversity only: enough to stop one
					// repo or genre filling the whole shelf,
					// never enough to bury a more important
					// game under a lesser one.
					score -= Double(gameSourcePicks[cand.entry.sourceKey] ?? 0) * 5
					score -= Double(gameCategoryPicks[cand.category] ?? 0) * 3
					if score > bestScore {
						bestScore = score
						bestIndex = index
					}
				}
				let picked = gamePool[bestIndex]
				gamePool[bestIndex] = gamePool[gamePool.count - 1]
				gamePool.removeLast()
				out.gamesToTry.append(picked.entry)
				gameSourcePicks[picked.entry.sourceKey, default: 0] += 1
				gameCategoryPicks[picked.category, default: 0] += 1
			}
			if !gate.isCurrent(generation) { return Sections() }
			out.gitHub = Array(byDate.filter(\.isGitHub).prefix(30))
			out.recent = Array(byDate.filter { $0.date != .distantPast }.prefix(36))
			out.topAll = Array(byDate.prefix(30))
			// Top 10 = most downloaded across the chosen
			// sources (max 3 in Settings > Appearance > Home;
			// none chosen = every source), using
			// real counts where a source provides them (GitHub
			// release assets, downloadCount in source JSON),
			// deduped by bundle id keeping the highest count.
			// When counts don't fill ten, _applyTopCharts fills
			// from App Store top charts matched to the catalog,
			// then newest. Keep 30 candidates so hiding apps
			// still leaves ten visible.
			// Dedupe by bundle AND normalized name (same app
			// re-uploaded as feather_v1.4.1 is still Feather),
			// keeping the copy with most downloads, then newest.
			// The whole Top 10 pool comes from the chosen
			// sources only, so the shelf still fills ten
			// even when their apps never made the global
			// top 30. Strict: a chosen source that is gone
			// contributes nothing instead of silently
			// falling back to every source.
			let topEntries = top10Picked.isEmpty ? entries : entries.filter {
				top10Picked.contains($0.sourceKey)
					|| ($0.sourceID.map { top10Picked.contains($0) } ?? false)
			}
			let topByDate = top10Picked.isEmpty ? byDate : byDate.filter {
				top10Picked.contains($0.sourceKey)
					|| ($0.sourceID.map { top10Picked.contains($0) } ?? false)
			}
			var bestByKey: [String: Entry] = [:]
			for e in topEntries {
				for key in [(e.app.id ?? e.appKey).lowercased(), "n:" + e.normalizedName] {
					if let existing = bestByKey[key] {
						if (e.downloads ?? -1) > (existing.downloads ?? -1)
							|| ((e.downloads ?? -1) == (existing.downloads ?? -1) && e.date > existing.date) {
							bestByKey[key] = e
						}
					} else { bestByKey[key] = e }
				}
			}
			var distinctSeen = Set<String>()
			let distinct = bestByKey.values.filter {
				distinctSeen.insert(($0.app.id ?? $0.appKey).lowercased() + "|" + $0.normalizedName).inserted
			}
			let counted = distinct.filter { ($0.downloads ?? 0) > 0 }
				.sorted {
					if $0.downloads != $1.downloads { return ($0.downloads ?? 0) > ($1.downloads ?? 0) }
					return $0.date > $1.date
				}
			// Candidate pool: counted (most-downloaded) first,
			// then newest; greedy pick with a per-source penalty
			// so one source can't fill the shelf, plus a small
			// deterministic daily jitter so the line-up rotates
			// day to day instead of staying fixed.
			let daySeed = Int(Date.now.timeIntervalSince1970 / 86400)
			func jitter(_ e: Entry) -> Double {
				var h = daySeed
				for u in e.normalizedName.utf8 { h = h &* 31 &+ Int(u) }
				return Double(abs(h) % 100) / 100.0 * 6
			}
			var topPool: [(entry: Entry, base: Double)] = []
			var topPoolSeenB = Set<String>(); var topPoolSeenN = Set<String>()
			for (i, e) in (counted + topByDate).enumerated() {
				let b = (e.app.id ?? e.appKey).lowercased()
				guard topPoolSeenB.insert(b).inserted, topPoolSeenN.insert(e.normalizedName).inserted else { continue }
				// Counted apps keep a strong lead (most-downloaded
				// logic); newest fillers follow by recency rank.
				let base = i < counted.count ? 1000.0 - Double(i) * 10 : 500.0 - Double(i - counted.count)
				topPool.append((e, base + jitter(e)))
				if topPool.count >= 60 { break }
			}
			var topSourcePicks: [String: Int] = [:]
			while out.top10.count < 30, !topPool.isEmpty {
				var best = 0; var bestScore = -Double.infinity
				for (i, cand) in topPool.enumerated() {
					let score = cand.base - Double(topSourcePicks[cand.entry.sourceKey] ?? 0) * 25
					if score > bestScore { bestScore = score; best = i }
				}
				let picked = topPool.remove(at: best).entry
				topSourcePicks[picked.sourceKey, default: 0] += 1
				out.top10.append(picked)
			}
			var bySource: [String: [Entry]] = [:]
			var counts: [String: Int] = [:]
			for e in byDate {
				bySource[e.sourceKey, default: []].append(e)
				if let c = e.app.category?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
					counts[c, default: 0] += 1
					if out.topByCategory[c, default: []].count < 30 {
						out.topByCategory[c, default: []].append(e)
					}
				}
			}
			out.categories = counts.sorted { $0.value > $1.value }.prefix(12).map { ($0.key, $0.value) }
			if !gate.isCurrent(generation) { return Sections() }
			out.browseCategories = HomeView._makeBrowseCategories(
				byDate: byDate, categories: out.categories,
				topByCategory: out.topByCategory)
			out.topRows = bySource.values.filter { !$0.isEmpty }
				.sorted {
					if $0.count != $1.count { return $0.count > $1.count }
					return ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast)
				}
				.prefix(5)
				.map { SourceRow(source: $0[0].source, sourceKey: $0[0].sourceKey, apps: Array($0.prefix(30))) }
			if !gate.isCurrent(generation) { return Sections() }
			// Today, kept fresh and rich: up to 7 real
			// source-news cards (was 3), at most 2 per
			// source so one repo can't fill the section,
			// deduped across sources. Freshness wins: a
			// pinned card only leads while it is recent
			// (<=14 days); dated cards older than 60 days
			// drop out (pinned: 90), far-future filler and
			// ended cards never show, undated cards rank
			// below dated ones. When news is sparse the
			// view fills the grid with real fresh drops
			// from `recent`, so Today always feels alive
			// without inventing stories.
			let newsNow = Date.now
			var seenNews = Set<String>()
			var newsPerSource: [String: Int] = [:]
			out.news = pairs.flatMap { pair in
					(pair.repo.news ?? []).map { (pair.repo, $0, pair.fallbackKey) }
				}
				.filter { pair in
					if let end = pair.1.endDate?.date, end <= newsNow { return false }
					if let date = pair.1.date?.date {
						if date > newsNow.addingTimeInterval(7 * 24 * 3600) { return false }
						let maxAge: TimeInterval = pair.1.pinned ? 90 * 24 * 3600 : 60 * 24 * 3600
						if date < newsNow.addingTimeInterval(-maxAge) { return false }
					}
					return true
				}
				.sorted { a, b in
					func rank(_ pair: (ASRepository, ASRepository.News, String)) -> (Int, Date) {
						let date = pair.1.date?.date
						let freshPinned = pair.1.pinned
							&& (date.map { $0 > newsNow.addingTimeInterval(-14 * 24 * 3600) } ?? false)
						return (freshPinned ? 0 : (date == nil ? 2 : 1), date ?? .distantPast)
					}
					let ra = rank(a), rb = rank(b)
					if ra.0 != rb.0 { return ra.0 < rb.0 }
					return ra.1 > rb.1
				}
				.filter { pair in
					let key = pair.1.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
						+ "|" + pair.1.caption.prefix(60).lowercased()
					let sourceKey = [pair.0.id, pair.0.name]
						.compactMap { $0?.trimmingCharacters(in: .whitespaces) }
						.first { !$0.isEmpty } ?? pair.2
					guard seenNews.insert(key).inserted,
						(newsPerSource[sourceKey] ?? 0) < 2 else { return false }
					newsPerSource[sourceKey, default: 0] += 1
					return true
				}
				.prefix(7).map { pair in
					(pair.0,
					 [pair.0.id, pair.0.name]
						.compactMap { $0?.trimmingCharacters(in: .whitespaces) }
						.first { !$0.isEmpty } ?? pair.2,
					 pair.1)
				}
			return out
		}.value
		guard !Task.isCancelled, gate.isCurrent(generation) else { return }
		// Never blank a painted Home: an empty rebuild (sources
		// still loading / transient failure) keeps the last good
		// sections on screen until real data replaces them.
		guard !built.entries.isEmpty || _sections.entries.isEmpty else { return }
		var nextBuilt = built
		nextBuilt.sourceCount = pairs.count
		nextBuilt.totalCount = nextBuilt.entries.count
		// Never replace preserved sections with a partial
		// rebuild: while catalogs are still decoding/fetching
		// behind the snapshot, a rebuild covering fewer
		// sources would shrink and reshuffle every shelf.
		// Accept once it covers as many sources as the
		// snapshot (or every stored source), or when the load
		// has fully finished (a failed source must not hold
		// the snapshot forever). With nothing preserved
		// (first install) partial rebuilds paint progressively.
		let needed = min(_sections.sourceCount, _sources.count)
		guard nextBuilt.sourceCount >= needed || _sourcesVM.isFinished else { return }
		// Apply at scroll idle, not under the finger: a
		// rebuild that started before the scroll (or whose
		// bump landed at idle) still replaced _sections
		// mid-scroll, re-rendering and re-laying-out every
		// shelf in one frame. The painted sections (live or
		// snapshot) are complete meanwhile; cap the wait so
		// a long scroll still updates, and bail if a newer
		// rebuild superseded this one while waiting. Empty
		// Home never waits (first paint).
		if _touch.touching, !_sections.entries.isEmpty {
			var waited: TimeInterval = 0
			while _touch.touching, waited < 4 {
				try? await Task.sleep(nanoseconds: 200_000_000)
				waited += 0.2
				guard !Task.isCancelled, gate.isCurrent(generation)
				else { return }
			}
		}
		_lastBuiltRevision = revision
		// Hero/Top 10 gate (see `_HeroTop10Gate`): this
		// rebuild replaces the displayed lists only on the
		// first live capture, a due 5-minute refresh (never
		// <5 minutes after the capture), or an explicit
		// user action (selection/source-set change, pull).
		// Any other publish — launch trickle, stale
		// refresh, an unrelated source landing — keeps the
		// frozen capture exactly as shown while the rest
		// of Home rebuilds around it. Filling an empty
		// list is always allowed (nothing on screen to
		// reorder); blanking a shown list never is, unless
		// the swap itself is allowed.
		let selectionKey = _heroTop10SelectionKey
		let periodicDue = heroGate.swapDue
			&& (heroGate.capturedAt.map {
				Date().timeIntervalSince($0) >= Self._heroTop10RefreshInterval
			} ?? true)
		let swapAllowed = heroGate.capturedAt == nil
			|| periodicDue
			|| heroGate.userSwapDue
			|| (heroGate.selectionKey != nil
				&& heroGate.selectionKey != selectionKey)
			|| (heroGate.sourceSetKey != nil
				&& heroGate.sourceSetKey != _sourceSetKey)
		let displayedHero = _sections.hero
		let displayedTop10 = _sections.top10
		let displayedTop10Games = _sections.top10Games
		// A swap deferred for scrolling flushes on the
		// first rebuild after scroll idle too (the waiter
		// normally beats it; this covers Home being
		// recreated while a swap was pending, where the
		// waiter's captured state is no longer on screen).
		let flushPending = !_touch.touching ? heroGate.pending : nil
		let newHero = swapAllowed || displayedHero.isEmpty
			? nextBuilt.hero : (flushPending?.hero ?? displayedHero)
		let newTop10 = swapAllowed || displayedTop10.isEmpty
			? nextBuilt.top10 : (flushPending?.top10 ?? displayedTop10)
		let newTop10Games = swapAllowed || displayedTop10Games.isEmpty
			? nextBuilt.top10Games
			: (flushPending?.top10Games ?? displayedTop10Games)
		let heroChanged = newHero.map(\.id) != displayedHero.map(\.id)
		let top10Changed = newTop10.map(\.id) != displayedTop10.map(\.id)
		let top10GamesChanged = newTop10Games.map(\.id)
			!= displayedTop10Games.map(\.id)
		// A due swap landing mid-scroll waits for scroll
		// idle: reordering the hero/Top 10 under the
		// finger is exactly the jump being fixed. Filling
		// an empty list never waits.
		let deferSwap = _touch.touching
			&& ((heroChanged && !displayedHero.isEmpty)
				|| (top10Changed && !displayedTop10.isEmpty)
				|| (top10GamesChanged && !displayedTop10Games.isEmpty))
		let isCapture = swapAllowed
			|| (displayedHero.isEmpty && heroChanged)
			|| (displayedTop10.isEmpty && top10Changed)
			|| (displayedTop10Games.isEmpty && top10GamesChanged)
		// The clock starts only on a complete capture:
		// first-install partial rebuilds paint
		// progressively and may keep swapping until the
		// load finishes / covers every source, instead of
		// freezing a half-loaded hero for 5 minutes.
		// Replacing the restored snapshot counts as
		// complete (the coverage guard above already held
		// it until the rebuild was whole enough).
		let captureComplete = _sourcesVM.isFinished
			|| nextBuilt.sourceCount >= _sources.count
			|| _sections.isSnapshot
		if isCapture {
			// Capture bookkeeping lands now even when the
			// visible swap is deferred, so later publishes
			// stay frozen against the pending lists and
			// the 5-minute clock runs from this capture.
			if captureComplete {
				heroGate.capturedAt = Date()
				heroGate.selectionKey = selectionKey
				heroGate.sourceSetKey = _sourceSetKey
			}
			if periodicDue { heroGate.swapDue = false }
			heroGate.userSwapDue = false
		}
		if deferSwap {
			heroGate.pending = (hero: newHero, top10: newTop10,
								top10Games: newTop10Games)
			nextBuilt.hero = displayedHero
			nextBuilt.top10 = displayedTop10
			nextBuilt.top10Games = displayedTop10Games
		} else {
			heroGate.pending = nil
			nextBuilt.hero = newHero
			nextBuilt.top10 = newTop10
			nextBuilt.top10Games = newTop10Games
		}
		// Keep the page across rebuilds (clamped to the
		// hero actually on screen), so a rebuild landing
		// mid-swipe never snaps the hero back to the
		// first card.
		_heroPage = min(_heroPage, max(0, min(10, nextBuilt.hero.count) - 1))
		_sections = nextBuilt
		HomeView._cachedSections = nextBuilt
		_persistSectionsSnapshot()
		_persistHeroSnapshot()
		if deferSwap { _startHeroTop10WaiterIfNeeded() }
		await _applyTopChartsIfNeeded(
			generation: generation,
			top10SwapAllowed: swapAllowed || displayedTop10.isEmpty)
	}

	/// Applies a scroll-deferred hero/Top 10 swap once
	/// the finger is off Home and scrolling has settled.
	/// Polls the touch flag (a reference box, deliberately
	/// unobserved) a few times a second; only ever runs
	/// while a swap is actually pending.
	private func _startHeroTop10WaiterIfNeeded() {
		let heroGate = Self._heroTop10Gate
		guard !heroGate.waiterRunning else { return }
		heroGate.waiterRunning = true
		Task { @MainActor in
			while heroGate.pending != nil {
				if !_touch.touching {
					guard let pending = heroGate.pending else { break }
					heroGate.pending = nil
					_sections.hero = pending.hero
					_sections.top10 = pending.top10
					_sections.top10Games = pending.top10Games
					HomeView._cachedSections.hero = pending.hero
					HomeView._cachedSections.top10 = pending.top10
					HomeView._cachedSections.top10Games = pending.top10Games
					_heroPage = min(
						_heroPage, max(0, min(10, pending.hero.count) - 1))
					_persistSectionsSnapshot()
					_persistHeroSnapshot()
					break
				}
				try? await Task.sleep(nanoseconds: 250_000_000)
			}
			heroGate.waiterRunning = false
		}
	}

	/// Sources rarely carry download counts, so real-world
	/// popularity comes from Apple's charts, matched to the
	/// catalog by bundle ID, then name:
	/// - Top 10: if real counts don't fill it, top-free apps
	///   and games fill the rest; counted apps keep their
	///   download order first, newest fills last.
	/// - Games to Try: games on the top-free GAMES chart are
	///   the most important games there are, so chart matches
	///   lead the shelf in chart order (even when a source
	///   filed the game under a non-game category), followed
	///   by the importance-scored order from _rebuildSections.
	/// Runs after every rebuild; the generation gate stops a
	/// superseded rebuild's chart pass overwriting fresher
	/// sections. The Top 10 half obeys the 5-minute gate:
	/// chart enrichment may reorder Top 10 only as part of
	/// a capture/due swap (or into a scroll-deferred
	/// pending swap) — on any other publish the chart
	/// result is computed for Games to Try and the Top 10
	/// reorder is discarded, so Top 10 never changes alone
	/// between refreshes. Top 10 Games is ranked in the
	/// same pass under the same gate (see _rankTop10Games).
	private func _applyTopChartsIfNeeded(
		generation: Int, top10SwapAllowed: Bool
	) async {
		let effectiveTop10 = Self._heroTop10Gate.pending?.top10
			?? _sections.top10
		let counted = effectiveTop10.filter {
			($0.downloads ?? 0) > 0 && _inTop10Sources($0)
		}
		guard !_sections.entries.isEmpty else { return }
		async let chartTask = counted.count < 10
			? AppStoreTopCharts.ranked() : []
		async let gamesTask = AppStoreTopCharts.rankedGames()
		let (chart, gamesChart) = await (chartTask, gamesTask)
		guard !Task.isCancelled, _rebuildGate.isCurrent(generation)
		else { return }
		// Top 10 Games ranking obeys the same gate: only a
		// capture/due swap (or enriching the pending swap)
		// may reorder it, so it never changes alone between
		// refreshes either.
		let gamesSwapTarget = Self._heroTop10Gate.pending != nil
			|| top10SwapAllowed
		let rankedTop10Games = gamesSwapTarget
			? await _rankTop10Games(
				Self._heroTop10Gate.pending?.top10Games
					?? _sections.top10Games)
			: nil
		guard !Task.isCancelled, _rebuildGate.isCurrent(generation),
				!chart.isEmpty || !gamesChart.isEmpty
					|| rankedTop10Games != nil else { return }
		let entries = _sections.entries
		let currentTop = effectiveTop10.filter { _inTop10Sources($0) }
		let top10Picked = _top10Picked
		let currentGames = _sections.gamesToTry
		let out = await Task.detached(priority: .utility) {
			() -> (top: [Entry]?, games: [Entry]?) in
			func maps(for list: [Entry])
				-> (byBundle: [String: Entry], byName: [String: Entry]) {
				var byBundle: [String: Entry] = [:]
				var byName: [String: Entry] = [:]
				byBundle.reserveCapacity(list.count)
				byName.reserveCapacity(list.count)
				for e in list {
					// Best copy wins the match (most downloads,
					// then newest), not whichever source loaded
					// first.
					if let id = e.app.id?.lowercased() {
						if let old = byBundle[id] {
							if (e.downloads ?? 0) > (old.downloads ?? 0)
								|| ((e.downloads ?? 0) == (old.downloads ?? 0)
									&& e.date > old.date) {
								byBundle[id] = e
							}
						} else { byBundle[id] = e }
					}
					if byName[e.normalizedName] == nil { byName[e.normalizedName] = e }
				}
				return (byBundle, byName)
			}
			let (byBundle, byName) = maps(for: entries)
			// Top 10 chart matches come from the chosen
			// sources only (max 3; none = every source): a
			// chart app the chosen sources carry matches
			// their copy, never a copy from elsewhere.
			// Games to Try keeps the full-catalog maps.
			let (topByBundle, topByName) = top10Picked.isEmpty
				? (byBundle, byName)
				: maps(for: entries.filter {
					top10Picked.contains($0.sourceKey)
						|| ($0.sourceID.map { top10Picked.contains($0) } ?? false)
				})
			func key(_ e: Entry) -> String {
				(e.app.id ?? e.appKey).lowercased() + "|" + e.normalizedName
			}
			var top: [Entry]?
			if !chart.isEmpty {
				var result: [Entry] = []
				var seen = Set<String>()
				func push(_ e: Entry) {
					if seen.insert(key(e)).inserted { result.append(e) }
				}
				counted.forEach(push)
				for item in chart where result.count < 30 {
					if let e = topByBundle[item.bundleID]
						?? topByName[item.name.lowercased().filter { $0.isLetter || $0.isNumber }] { push(e) }
				}
				currentTop.forEach { if result.count < 30 { push($0) } }
				if result.count > counted.count { top = result }
			}
			var games: [Entry]?
			if !gamesChart.isEmpty {
				var result: [Entry] = []
				var seen = Set<String>()
				var seenNames = Set<String>()
				func push(_ e: Entry) {
					guard seenNames.insert(e.normalizedName).inserted else { return }
					if seen.insert(key(e)).inserted { result.append(e) }
				}
				var chartGames: [Entry] = []
				for item in gamesChart {
					// Bundle-ID chart match: Apple's games
					// chart is the evidence (veto still
					// applies). Name-only match: must pass
					// the strict real-game classifier, so a
					// non-game app sharing a game's name
					// never leaks into the section.
					if let e = byBundle[item.bundleID] {
						if HomeView._isRealGame(e, chartMatched: true) { chartGames.append(e) }
					} else if let e = byName[item.name.lowercased().filter { $0.isLetter || $0.isNumber }],
							  HomeView._isRealGame(e) {
						chartGames.append(e)
					}
				}
				// With a games source in play, the shelf stays
				// sourced from it: chart matches it carries
				// lead, then its importance order; chart games
				// from elsewhere only fill a shelf the games
				// sources could not fill. Without one, the
				// chart leads exactly as before.
				let hasGamesSource = currentGames.contains { $0.fromGamesSource }
					|| chartGames.contains { $0.fromGamesSource }
				if hasGamesSource {
					chartGames.filter { $0.fromGamesSource }
						.forEach { if result.count < 30 { push($0) } }
					currentGames.forEach { if result.count < 30 { push($0) } }
					if result.count < 9 {
						chartGames.forEach { if result.count < 30 { push($0) } }
					}
				} else {
					chartGames.forEach { if result.count < 30 { push($0) } }
					currentGames.forEach { if result.count < 30 { push($0) } }
				}
				// Only publish when the chart actually
				// matched something in his sources.
				if result.count > currentGames.count
					|| zip(result, currentGames).contains(where: { $0.id != $1.id }) {
					games = result
				}
			}
			return (top, games)
		}.value
		guard !Task.isCancelled, _rebuildGate.isCurrent(generation) else { return }
		var appliedTopToSections = false
		if let top = out.top {
			if var pending = Self._heroTop10Gate.pending {
				// Enrich the deferred swap; the waiter
				// persists when it lands on screen.
				pending.top10 = top
				Self._heroTop10Gate.pending = pending
			} else if top10SwapAllowed {
				_sections.top10 = top
				HomeView._cachedSections.top10 = top
				appliedTopToSections = true
			}
			// Otherwise frozen: discard the reorder.
		}
		if let games = out.games {
			_sections.gamesToTry = games
			HomeView._cachedSections.gamesToTry = games
		}
		if let rankedTop10Games {
			if var pending = Self._heroTop10Gate.pending {
				pending.top10Games = rankedTop10Games
				Self._heroTop10Gate.pending = pending
			} else if top10SwapAllowed {
				_sections.top10Games = rankedTop10Games
				HomeView._cachedSections.top10Games = rankedTop10Games
				appliedTopToSections = true
			}
		}
		if appliedTopToSections || out.games != nil {
			_persistSectionsSnapshot()
		}
	}

	/// Top 10 Games order: the best recent games first,
	/// scored from REAL App Store facts only (batch lookup,
	/// cached 7 days) — never invented ratings.
	/// - Bayesian average rating: a 5.0 from 3 ratings must
	///   not beat a 4.8 from 200k, so the average is pulled
	///   toward 4.2 until ~500 ratings prove it.
	/// - Popularity: log of the real rating count, capped,
	///   so a heavily-rated game edges an equally-rated
	///   obscure one without swamping quality.
	/// - Recency: the newer of the source release date and
	///   the App Store current-version date, decaying over
	///   ~6 months — recent AND great beats old and great,
	///   and a fresh upload with no ratings yet still
	///   ranks below proven games but above stale ones.
	/// Games with no App Store listing/rating keep a
	/// recency-only score below every rated game, so the
	/// row still fills from his sources alone offline.
	private func _rankTop10Games(_ candidates: [Entry]) async -> [Entry]? {
		let pool = candidates.filter { _inTop10GamesSources($0) }
		guard pool.count > 1 else { return nil }
		let bundleIDs = pool.compactMap { entry -> String? in
			guard let id = entry.app.id, !id.isEmpty else { return nil }
			return id
		}
		let metadata = bundleIDs.isEmpty
			? [:] : await AppMetadataLookup.metadata(forBundleIDs: bundleIDs)
		let now = Date()
		func score(_ entry: Entry) -> Double {
			let meta = entry.app.id.flatMap { metadata[$0] }
			let date = max(entry.date, meta?.releaseDate ?? .distantPast)
			let ageDays = date == .distantPast
				? 365.0 : max(0, now.timeIntervalSince(date) / 86_400)
			let recency = exp(-ageDays / 180)
			guard let rating = meta?.rating, rating > 0 else {
				return 3.0 + 0.5 * recency
			}
			let count = Double(max(0, meta?.ratingCount ?? 0))
			let bayesian = (rating * count + 4.2 * 500) / (count + 500)
			let popularity = min(0.3, log10(count + 1) / 20)
			return bayesian + popularity + 0.5 * recency
		}
		let ranked = pool
			.map { (entry: $0, score: score($0)) }
			.sorted {
				if $0.score != $1.score { return $0.score > $1.score }
				if $0.entry.date != $1.entry.date {
					return $0.entry.date > $1.entry.date
				}
				return $0.entry.id < $1.entry.id
			}
			.map(\.entry)
		// Candidates outside the chosen Games sources keep
		// their place after the ranked pool (display filter
		// hides them anyway; nothing is dropped).
		let rest = candidates.filter { !_inTop10GamesSources($0) }
		let result = ranked + rest
		return result.map(\.id) == candidates.map(\.id) ? nil : result
	}

	// MARK: - Body

	var body: some View {
		ZStack {
		NavigationStack {
			ScrollViewReader { _ in
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 0) {
					Color.clear.frame(height: 0).id("wasmHomeTop")
					// Pre-iOS 18 overscroll marker (iOS 18+
					// reads exact scroll geometry instead).
					if #unavailable(iOS 18.0) {
						HomePullMarker(model: _pullRefresh,
									   mode: _showsHero ? "hero-\(_heroStyleRaw)" : "header")
					}
					// Pinned against the pull: hero shape and
					// the bell/profile row never move while
					// pulling or bouncing back; only the
					// sections below slide with the finger.
					HomePullPinned(model: _pullRefresh) {
						// One order in every hero style:
						// greeting/header first, then the
						// filter row (For You / Updates /
						// GitHub / Telegram) directly above
						// the hero — never at the very top
						// of the page. No hero: plain header,
						// then the row. Same flat glass
						// chips, no extra blur or height.
						if _showsHero {
							_greetingRow
							_filterChips.padding(.horizontal, 20)
							// Greeting already sits above the
							// row, so the carousel carries no
							// greeting overlay of its own.
							_heroCarousel(showsChrome: false)
						} else {
							_header
							_filterChips.padding(.horizontal, 20)
						}
					}
					Group {
					if let update = _availableUpdate { _selfUpdateBanner(update) }
					if _filter == "For You" {
						HomeDownloadingSection(onField: _showsHero)
						ForEach(_prefs.visibleSections) { section in
							// Featured already rendered as the top hero.
							if !(_showsHero && section == .featured) {
								_sectionView(section)
							}
						}
					} else if _filter == "Updates" {
						_sectionView(.updates)
					} else if _filter == "GitHub" {
						_sectionView(.gitHub)
					} else if _filter == "Telegram" {
						_sectionView(.telegram)
					}
					if _entries.isEmpty && _sourcesVM.isFinished { _emptyState }
					}
					.animation(nil, value: _heroStyleRaw)
					.id(_filter)
					.transition(.asymmetric(
						insertion: .opacity.combined(with: .offset(y: 10)),
						removal: .opacity))
					.padding(.horizontal, 20)
				}
				// Hard bound: one over-wide child (long version
				// chip, source name) used to widen the whole
				// stack past the viewport, and the ScrollView
				// centred it — rows clipped on BOTH edges.
				.frame(width: _contentWidth)
				.padding(.bottom, _isLandscape ? 104 : 150)
			}
			.ignoresSafeArea(edges: _showsHero ? .top : [])
			.background {
				GeometryReader { proxy in
					Color.clear
						.onAppear { _scrollViewportHeight = proxy.size.height }
						.onChange(of: proxy.size.height) { _scrollViewportHeight = $0 }
				}
			}
			.background {
				// Capture hero + prebuilt colour fields ONCE
				// per Home render: the geometry feed ticks
				// at frame rate during a swipe, and the
				// background host must not recompute the
				// hero pool / rebuild field views per tick
				// — per frame it now only sets two opacities.
				let hero = _hero
				let light = _colorScheme != .dark
				let fields = hero.map { _heroColourField($0, light: light) }
				let snapshot = _usableHeroSnapshot
				let snapshotFields: [_HeroColourField] =
					(hero.isEmpty ? snapshot : nil).map { snap in
						snap.items.indices.map {
							_snapshotColourField(snap.items[$0],
								image: snap.images[$0], light: light)
						}
					} ?? []
				HomeHeroBackgroundHost(model: _heroTransition) { fractional, live in
					_homeBackground(fractionalPage: fractional, live: live,
						hero: hero, fields: fields,
						showsHero: _showsHero,
						backgroundEntry: _backgroundHeroEntry,
						snapshot: snapshot, snapshotFields: snapshotFields,
						customShowing: _customBgShowing,
						reduceMotion: _reduceMotion, heroPage: _heroPage)
				}
			}
			// Finger-on-Home tracking for the hero auto-advance
			// pause. The old simultaneous DragGesture competed
			// with both scroll views' pan gestures and made
			// hero swipes feel hesitant; scroll-phase tracking
			// observes without touching gesture arbitration.
			.wasmScrollTouchTracking { _touch.touching = $0 }
			// Custom pull-to-refresh: the native spinner shoved
			// the hero and bell/profile down; this one pins
			// them and shows a glass ring at the top centre.
			.coordinateSpace(name: "wasmHomeScroll")
			.modifier(_RenameSectionAlert(section: $_renameSection, text: $_renameText, prefs: _prefs))
			.wasmHomePullTracking(model: _pullRefresh) {
				let sources = Array(_sources)
				_pullRefresh.release {
					await _sourcesVM.fetchSources(sources, refresh: true)
					// Explicit refresh: hero/Top 10 swap
					// once the fetch lands (publishes
					// during it stay frozen), gate or no
					// gate. Deferred only while scrolling.
					_requestHeroTop10UserSwap()
				}
			}
			.accessibilityAction(named: Text(verbatim: .localized("Refresh"))) {
				let sources = Array(_sources)
				_pullRefresh.forceRefresh {
					await _sourcesVM.fetchSources(sources, refresh: true)
					_requestHeroTop10UserSwap()
				}
			}
			.navigationBarHidden(true)
			.overlay {
				if _showSelfUpdate, let update = _availableUpdate {
					SelfUpdateSheet(release: update, onClose: { _showSelfUpdate = false })
				}
			}
			// Keyed by the source set: an unkeyed task ran once,
			// possibly before FetchRequest delivered any sources,
			// and never again — Home stayed empty until the user
			// pulled to refresh.
			.task(id: _sourceSetKey) {
				await _sourcesVM.loadOnLaunch(Array(_sources))
			}
			.task(id: _sourcesKey) { await _rebuildSections() }
			// Hero + Top 10 apps refresh from their sources
			// every 5 minutes (the apps themselves, not the
			// hero page rotation), and only that refresh —
			// or an explicit user action — may reorder them
			// (see `_HeroTop10Gate`). Re-keyed by both
			// selections + source set, so changing any of
			// them restarts the clock with a fresh capture.
			.task(id: _heroRefreshKey) { await _refreshHeroSourcesLoop() }
			// Catalog publishes / completed loads bump the
			// rebuild key without Home observing the model.
			// The bump itself is scroll-aware (see
			// _bumpCatalogRevision): mid-scroll publishes
			// coalesce and land once at scroll idle instead
			// of re-rendering the page under the finger.
			.onReceive(SourcesViewModel.shared.$sources.dropFirst()) { _ in
				_bumpCatalogRevision()
			}
			.onReceive(SourcesViewModel.shared.$completedLoads.dropFirst()) { _ in
				_bumpCatalogRevision()
			}
			.onReceive(SelfUpdateManager.shared.$available) { _availableUpdate = $0 }
			.onReceive(SelfUpdateManager.shared.$prompted) { _ in
				_selfUpdatePromptKey = "\(SelfUpdateManager.shared.prompted?.id ?? 0)-\(SelfUpdateManager.shared.postUpdate?.id ?? "")"
			}
			.onReceive(SelfUpdateManager.shared.$postUpdate) { _ in
				_selfUpdatePromptKey = "\(SelfUpdateManager.shared.prompted?.id ?? 0)-\(SelfUpdateManager.shared.postUpdate?.id ?? "")"
			}
			.onAppear { _loadCustomBg() }
			.background { SourcesReselectSetup() }
			.onChange(of: _bgRevision) { _ in _loadCustomBg() }
			.onChange(of: _bgPath) { _ in _loadCustomBg() }
			.onChange(of: _heroPage) { _ in
				if !_hero.isEmpty { HomeHeroSnapshotStore.savePage(_heroPage) }
			}
			}
		}
		}
		// Pull-to-refresh glass ring: top centre, on the exact
		// bell/profile row, between them — their positions and
		// the hero shape never change while pulling.
		.overlay {
			HomePullRefreshIndicator(
				model: _pullRefresh,
				topPadding: _pullIndicatorTopPadding,
				onHero: _showsHero && _heroStyle != .card)
			.ignoresSafeArea(edges: .top)
		}
		.background {
			GeometryReader { proxy in
				Color.clear
					.onAppear {
						_topSafeInset = proxy.safeAreaInsets.top
						_viewportWidth = proxy.size.width
						_viewportHeight = proxy.size.height
						_leadingSafeInset = proxy.safeAreaInsets.leading
						_trailingSafeInset = proxy.safeAreaInsets.trailing
					}
					.onChange(of: proxy.safeAreaInsets.top) { _topSafeInset = $0 }
					.onChange(of: proxy.size.width) { _viewportWidth = $0 }
					.onChange(of: proxy.size.height) { _viewportHeight = $0 }
					.onChange(of: proxy.safeAreaInsets.leading) { _leadingSafeInset = $0 }
					.onChange(of: proxy.safeAreaInsets.trailing) { _trailingSafeInset = $0 }
			}
		}
		// Light status-bar content over the hero artwork.
		.toolbarColorScheme(_showsHero && _heroStyle == .fullBleed ? .dark : nil, for: .navigationBar)
		.sheet(isPresented: $_showProfileSettings) {
			SettingsView(onClose: { _showProfileSettings = false })
		}
		.sheet(isPresented: $_showProfileEditor) {
			WasmProfileEditorView()
		}
	}

	@ViewBuilder
	private func _sectionView(_ section: HomeSectionID) -> some View {
		switch section {
		case .featured:
			if !_hero.isEmpty {
				_heroCarousel(horizontalInset: 40, feedsBackground: false, showsChrome: false)
			}
		case .certificates:
			_certificateStrip
		case .updates:
			// Isolated observer: update-model publishes
			// re-render only this shelf, never all of Home.
			_HomeUpdatesGate { hasUpdates in
				if hasUpdates { _updatesSection }
			}
		case .categories:
			if !_browseCategories.isEmpty { _categoriesSection }
		case .gamesToTry:
			if !_gamesToTry.isEmpty { _gamesToTrySection }
		case .suggested:
			if !_suggested.isEmpty { _suggestedSection }
		case .recentlyAdded:
			if !_recentlyAdded.isEmpty { _recentlyAddedSection }
		case .todayNews:
			if !_news.isEmpty || !_todayDrops.isEmpty { _todaySection }
		case .topSources:
			if !_topSourceRows.isEmpty { _topSourcesSection }
		case .gitHub:
			if !_gitHubReleases.isEmpty { _gitHubSection }
		case .telegram:
			_telegramSection
		case .topApps:
			if !_topApps.isEmpty { _topSection }
		case .top10:
			if !_top10.isEmpty { _top10Section }
		case .top10Games:
			if !_top10Games.isEmpty { _top10GamesSection }
		}
	}

	// MARK: - RyukSign update banner

	private func _selfUpdateBanner(_ update: SelfUpdateRelease) -> some View {
		Button { _showSelfUpdate = true } label: {
			HStack(spacing: 12) {
				Image(systemName: "arrow.up.circle.fill")
					.font(.wasm(.title2))
					.foregroundStyle(_fieldInk)
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: .localized("WasmSign Update Available"))
						.font(.wasm(.subheadline).bold())
						.foregroundStyle(_fieldInk)
						.lineLimit(2).minimumScaleFactor(0.8)
						.fixedSize(horizontal: false, vertical: true)
					Text(update.version + (update.publishedAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
						.font(.wasm(.caption))
						.foregroundStyle(_fieldInkSecondary)
						.lineLimit(2).minimumScaleFactor(0.85)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer()
				Text(verbatim: .localized("View"))
					.font(.wasm(.subheadline).bold())
					.foregroundStyle(_fieldInk)
			}
			.padding(14)
			.wasmGlassButton(corner: 18, tone: _showsHero ? .onDarkSurface : .adaptiveSurface)
		}
		.buttonStyle(.plain)
		.padding(.top, 12)
	}

	// MARK: - Header

	/// Greeting follows the appearance, not the clock:
	/// light mode is Good Morning, dark mode Good Evening.
	private var _greetingTitle: String {
		_colorScheme == .dark
			? .localized("Good Evening")
			: .localized("Good Morning")
	}

	/// The name under the greeting: the profile display
	/// name the user set (WasmProfileStore), else Mustafa.
	private var _greetingName: String {
		let name = _profileName
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return name.isEmpty ? "Mustafa" : name
	}

	/// The Home header, one shape everywhere — above the
	/// Cards hero, over the Full Screen hero, and on the
	/// plain header: date eyebrow, greeting (Good Morning
	/// in light mode, Good Evening in dark), username chip
	/// on the leading side; glass bell + profile trailing.
	/// Nothing truncates: every line wraps in full (the
	/// greeting steps down a size when long), and the
	/// bell/profile keep their fixed size, so a long name
	/// can never push them off the edge or overlap them.
	private func _greetingHeader(onHero: Bool) -> some View {
		// Over the hero colour field the header ink is
		// white in BOTH modes (reference look); the field
		// is rich/saturated in light mode too. Only the
		// plain header (no hero) follows the mode.
		let onField = onHero || _showsHero
		let ink: Color = onField || _colorScheme == .dark ? .white : .black
		// Landscape: same header, one size step down and
		// tighter, so it clears the tile/artwork zone of
		// the much shorter hero. Still never truncates.
		let compact = _isLandscape
		if compact {
			// Landscape: ONE 34pt line (date, greeting, name
			// chip, bell, profile). The stacked portrait
			// header ate ~79pt of a 390pt-tall screen and
			// pushed the hero dots under the tab bar.
			return AnyView(HStack(alignment: .center, spacing: 10) {
				HStack(spacing: 5) {
					Image(systemName: _colorScheme == .dark
						  ? "moon.stars.fill" : "sun.max.fill")
						.font(.wasm(size: 11, weight: .bold))
						.accessibilityHidden(true)
					Text(verbatim: Date.now.formatted(
						.dateTime.weekday(.wide).day().month(.wide)))
						.font(.wasm(size: 11, weight: .bold))
						.textCase(.uppercase).kerning(0.8)
						.lineLimit(1).minimumScaleFactor(0.7)
				}
				.foregroundStyle(ink.opacity(0.85))
				Text(verbatim: _greetingTitle)
					.font(.wasm(size: 22, weight: .heavy))
					.kerning(-0.6).foregroundStyle(ink)
					.lineLimit(1).minimumScaleFactor(0.7)
				HStack(spacing: 5) {
					Image(systemName: "person.fill")
						.font(.wasm(size: 11, weight: .semibold))
						.accessibilityHidden(true)
					Text(verbatim: _greetingName)
						.font(.wasm(size: 13, weight: .semibold))
						.lineLimit(1).minimumScaleFactor(0.7)
				}
				.foregroundStyle(ink)
				.padding(.horizontal, 10).padding(.vertical, 3)
				.background(onField || _colorScheme == .dark
					? Color.black.opacity(0.30)
					: Color.white.opacity(0.45),
					in: RoundedRectangle(cornerRadius: 13, style: .continuous))
				Spacer(minLength: 0)
				_notificationsBell(onHero: onHero).fixedSize()
				if _profileButtonEnabled { _profileButton.fixedSize() }
			}
			.frame(height: 34)
			.padding(.horizontal, 20))
		}
		return AnyView(HStack(alignment: .top, spacing: 12) {
			VStack(alignment: .leading, spacing: compact ? 2 : 4) {
				HStack(spacing: 5) {
					Image(systemName: _colorScheme == .dark
						  ? "moon.stars.fill" : "sun.max.fill")
						.font(.wasm(size: 11, weight: .bold))
						.accessibilityHidden(true)
					Text(verbatim: Date.now.formatted(
						.dateTime.weekday(.wide).day().month(.wide)))
						.font(.wasm(size: compact ? 11 : 12, weight: .bold))
						.textCase(.uppercase)
						.kerning(0.8)
						.fixedSize(horizontal: false, vertical: true)
				}
				.foregroundStyle(ink.opacity(0.85))
				Text(verbatim: _greetingTitle)
					.font(.wasm(size: compact
								? (_greetingTitle.count <= 14 ? 24
									: _greetingTitle.count <= 20 ? 22 : 20)
								: (_greetingTitle.count <= 14 ? 32
									: _greetingTitle.count <= 20 ? 28 : 24),
								weight: .heavy))
					.kerning(-0.6)
					.foregroundStyle(ink)
					.lineSpacing(-2)
					.fixedSize(horizontal: false, vertical: true)
				HStack(spacing: 5) {
					Image(systemName: "person.fill")
						.font(.wasm(size: 11, weight: .semibold))
						.accessibilityHidden(true)
					Text(verbatim: _greetingName)
						.font(.wasm(size: compact ? 13 : 15, weight: .semibold))
						.fixedSize(horizontal: false, vertical: true)
				}
				.foregroundStyle(ink)
				.padding(.horizontal, 11).padding(.vertical, compact ? 3 : 4)
				.background(
					onField || _colorScheme == .dark
						? Color.black.opacity(0.30)
						: Color.white.opacity(0.45),
					in: RoundedRectangle(cornerRadius: 14,
										 style: .continuous))
				.overlay(RoundedRectangle(cornerRadius: 14,
										  style: .continuous)
					.strokeBorder(
						ink.opacity(0.25),
						lineWidth: 0.7))
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.layoutPriority(1)
			.shadow(color: onField || _colorScheme == .dark ? .black.opacity(0.40) : .white.opacity(0.35),
					radius: 6, y: 2)
			_notificationsBell(onHero: onHero)
				.fixedSize()
				.layoutPriority(2)
			if _profileButtonEnabled {
				_profileButton
					.fixedSize()
					.layoutPriority(2)
			}
		}
		.padding(.horizontal, 20))
	}

	/// Top of Home in both hero styles, above the filter
	/// row and the hero. Full Screen ignores the top safe
	/// area in BOTH styles (toggling ignoresSafeArea on a
	/// style swap reset the scroll position and relaid out
	/// all of Home — the reload/hang on Cards<->Full), so
	/// the greeting clears the status bar explicitly and
	/// the layout is identical whichever style is chosen.
	private var _greetingRow: some View {
		_greetingHeader(onHero: true)
			.padding(.top, (!_isLandscape ? _topSafeInset : 0)
					 + (_isLandscape ? 4 : 10))
			.padding(.bottom, _isLandscape ? 0 : 2)
	}

	/// Compact top row when the hero is not showing
	/// (another filter): the same greeting header, then
	/// straight into chips and sections.
	private var _header: some View {
		_greetingHeader(onHero: false)
			.padding(.top, _isLandscape ? 4 : 10)
	}

	/// Full-bleed hero shows only on For You, and only while the
	/// Featured section is not hidden in Edit Home.
	private var _showsHero: Bool {
		_filter == "For You" && (!_hero.isEmpty || _usableHeroSnapshot != nil)
			&& _prefs.visibleSections.contains(.featured)
	}

	/// Ink for anything sitting on the hero colour field
	/// (header, chips, section titles, rows): white in
	/// BOTH modes, like the reference — the field is a
	/// rich saturated gradient in light mode too, so
	/// mode-black ink read harsh and wrong on it. Off
	/// the field (plain page) ink stays adaptive.
	private var _fieldInk: Color { _showsHero ? .white : .primary }
	private var _fieldInkSecondary: Color {
		_showsHero ? .white.opacity(0.78) : .secondary
	}
	private var _seeAllInk: Color {
		_showsHero ? .white : Color.wasmSeeAll
	}

	/// Notifications bell; opens the Updates page. Badge counts
	/// installed updates + unseen new versions.
	private func _notificationsBell(onHero: Bool = false) -> some View {
		_HomeNotificationsBell(onHero: onHero, size: _isLandscape ? 34 : 44)
	}

	/// Circular profile avatar next to the bell, exact App Store
	/// placement. Tap opens Settings as a standard sheet;
	/// long-press changes the picture.
	private var _profileButton: some View {
		Button {
			TelegramHaptics.tap()
			_showProfileSettings = true
		} label: {
			WasmProfileAvatarView(size: _isLandscape ? 34 : 44)
				.frame(width: _isLandscape ? 34 : 44,
					   height: _isLandscape ? 34 : 44)
				.overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7))
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.contextMenu {
			Button(String.localized("Edit Profile"), systemImage: "person.crop.circle.badge.plus") {
				_showProfileEditor = true
			}
			if WasmProfileStore.hasImage {
				Button(String.localized("Remove Profile Picture"), systemImage: "trash", role: .destructive) {
					WasmProfileStore.remove()
				}
			}
		}
		.accessibilityLabel(WasmProfileStore.displayName.isEmpty ? String.localized("Profile") : WasmProfileStore.displayName)
		.accessibilityHint(String.localized("Opens Settings. Long-press to edit your profile."))
	}

	/// Gap above the filter row: one clean gap under the
	/// greeting in both hero styles, and the old gap
	/// under the plain header. The row is never pushed
	/// to the top of the page.
	private var _filterChipsTopPadding: CGFloat {
		// Portrait hero: row + hero sit a little lower
		// (8pt) under the greeting, by request.
		if _showsHero { return _isLandscape ? 4 : 14 }
		return _isLandscape ? 10 : 8
	}

	/// Pull ring stays on the bell/profile row, which is
	/// the greeting row at the top in every style.
	private var _pullIndicatorTopPadding: CGFloat {
		_topSafeInset + 6
	}

	private var _filterChips: some View {
		// All four chips share the row width equally, so
		// For You / Updates / GitHub / Telegram are always
		// fully visible with no horizontal clipping or
		// scrolling, in Cards/Full, portrait/landscape,
		// light/dark.
		HStack(spacing: 7) {
			ForEach(["For You", "Updates", "GitHub", "Telegram"], id: \.self) { f in
				Button {
					guard _filter != f else { return }
					TelegramHaptics.tap()
					if _reduceMotion { _filter = f } else {
						withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { _filter = f }
					}
				} label: {
					Text(verbatim: .localized(f)).font(.wasm(size: _isLandscape ? 14 : 15, weight: .semibold)).foregroundStyle(_fieldInk)
						.lineLimit(1).minimumScaleFactor(0.72)
						.padding(.horizontal, 4)
						.frame(maxWidth: .infinity, minHeight: _isLandscape ? 34 : 40)
						.background {
							if _filter == f {
								RoundedRectangle(cornerRadius: 14, style: .continuous)
									.fill(Color.white.opacity(_showsHero ? 0.16 : 0.10))
									.matchedGeometryEffect(id: "wasmFilterChipSelection", in: _filterChipNamespace)
							}
						}
						.scaleEffect(_filter == f ? 1.02 : 1)
						// Flat, not live glass: chips scroll
						// with Home, a material blur per chip
						// is a backdrop pass per chip.
						.wasmGlassButton(corner: 14, emphasized: _filter == f,
									tone: _showsHero ? .onDarkSurface : .adaptive, flat: true)
				}.buttonStyle(PressableStyle(scale: 0.94))
				.frame(maxWidth: .infinity)
				.accessibilityAddTraits(_filter == f ? .isSelected : [])
			}
		}
		.frame(height: _isLandscape ? 34 : 40)
		.padding(.top, _filterChipsTopPadding)
	}

	// MARK: - Certificate card

	/// Chic glass card, tinted by status: emerald when healthy, amber
	/// inside a month, orange inside a week, red when revoked/expired,
	/// indigo when none is selected. Ring counts the days left down.
	private var _certificateStrip: some View {
		let cert = Storage.shared.selectedCertificate
		let days = cert?.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		let status = _certificateStatus(cert: cert, days: days)
		let nickname = cert?.nickname?.trimmingCharacters(in: .whitespaces)
		return Button { TabSelectionObserver.shared.open(.certificates) } label: {
			ZStack(alignment: .topTrailing) {
				HStack(spacing: 16) {
					_certificateRing(cert: cert, days: days, status: status)
					VStack(alignment: .leading, spacing: 3) {
						Text(verbatim: .localized("Certificate").uppercased())
							.font(.wasm(.caption2).weight(.bold))
							.foregroundStyle(_showsHero ? Color.white : status.color)
							.kerning(1.1)
						Text(verbatim: cert == nil ? String.localized("Certificate")
							 : (nickname?.isEmpty == false ? nickname! : String.localized("Your certificate")))
							.font(.wasm(.title3).weight(.bold))
							.foregroundStyle(_fieldInk)
							.lineLimit(2).minimumScaleFactor(0.75)
							.fixedSize(horizontal: false, vertical: true)
						Text(status.subtitle)
							.font(.wasm(.subheadline)).foregroundStyle(_fieldInkSecondary)
							.lineLimit(2)
						if let expiration = cert?.expiration {
							Text(String(format: .localized("Expires %@"),
										expiration.formatted(date: .abbreviated, time: .omitted)))
								.font(.wasm(.caption)).foregroundStyle(_fieldInkSecondary)
						}
					}
					Spacer(minLength: 8)
					VStack(alignment: .trailing, spacing: 10) {
						Text(status.pill)
							.font(.wasm(.caption).weight(.bold))
							.foregroundStyle(_showsHero ? Color.white : status.color)
							.padding(.horizontal, 10).padding(.vertical, 4)
							.background(status.color.opacity(0.16), in: Capsule())
							.overlay(Capsule().strokeBorder(status.color.opacity(0.35), lineWidth: 0.7))
						Image(systemName: "chevron.right")
							.font(.wasm(.caption).weight(.bold))
							.foregroundStyle(_fieldInkSecondary)
							.frame(width: 28, height: 28)
							// Decoration inside the card button:
							// glass-on-glass must not both react.
							.modifier(ClearGlassCircle(interactive: false, tone: _showsHero ? .onDark : .adaptiveSurface))
					}
				}
				.padding(14)
			}
			.wasmGlassButton(corner: 22, tone: _showsHero ? .onDarkSurface : .adaptiveSurface)
		}
		.buttonStyle(PressableStyle(scale: 0.98))
		.padding(.top, 18)
		.accessibilityLabel(Text(verbatim: String.localized("Certificate") + ", " + status.subtitle))
	}

	private struct _CertificateStatus {
		let color: Color
		let pill: String
		let subtitle: String
		let icon: String
	}

	private func _certificateStatus(cert: CertificatePair?, days: Int?) -> _CertificateStatus {
		guard let cert else {
			return _CertificateStatus(
				color: Color(red: 0.42, green: 0.48, blue: 0.96),
				pill: .localized("Set Up"),
				subtitle: .localized("None selected — tap to set up"),
				icon: "plus")
		}
		let left = days ?? 0
		if cert.revoked {
			return _CertificateStatus(color: .red, pill: .localized("Revoked"),
									  subtitle: .localized("Revoked"), icon: "xmark")
		}
		if left < 0 {
			return _CertificateStatus(color: .red, pill: .localized("Expired"),
									  subtitle: .localized("Expired"), icon: "xmark")
		}
		if left <= 7 {
			return _CertificateStatus(
				color: Color(red: 0.98, green: 0.42, blue: 0.12),
				pill: .localized("Expiring Soon"),
				subtitle: String(format: .localized("Expires in %d days"), left),
				icon: "exclamationmark")
		}
		if left <= 30 {
			return _CertificateStatus(
				color: Color(red: 0.97, green: 0.66, blue: 0.08),
				pill: .localized("Expiring Soon"),
				subtitle: String(format: .localized("Expires in %d days"), left),
				icon: "clock.fill")
		}
		return _CertificateStatus(
			color: Color(red: 0.04, green: 0.72, blue: 0.44),
			pill: .localized("Healthy"),
			subtitle: String(format: .localized("Healthy • expires in %d days"), left),
			icon: "checkmark")
	}

	private func _certificateRing(cert: CertificatePair?, days: Int?, status: _CertificateStatus) -> some View {
		let fraction = (cert == nil || cert!.revoked) ? 0
			: min(1, max(0, Double(days ?? 0) / 365))
		return ZStack {
			Circle()
				.stroke(_showsHero ? Color.white.opacity(0.25) : Color.primary.opacity(0.12),
						style: StrokeStyle(lineWidth: 7, dash: cert == nil ? [4, 5] : []))
			Circle()
				.trim(from: 0, to: fraction)
				.stroke(LinearGradient(colors: [status.color, status.color.opacity(0.55)],
									   startPoint: .top, endPoint: .bottom),
						style: StrokeStyle(lineWidth: 7, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.animation(.spring(response: 0.7, dampingFraction: 0.85), value: fraction)
			if let days, cert != nil, !cert!.revoked, days >= 0 {
				VStack(spacing: -2) {
					Text("\(days)")
						.font(.wasm(size: 21, weight: .bold))
						.foregroundStyle(_fieldInk)
					Text(verbatim: .localized("days"))
						.font(.wasm(.caption2).weight(.semibold))
						.foregroundStyle(_fieldInkSecondary)
				}
			} else {
				Image(systemName: status.icon)
					.font(.wasm(.title3).weight(.bold))
					.foregroundStyle(status.color)
			}
		}
		.frame(width: 58, height: 58)
	}

	// MARK: - Ambient hero background (Nuvio-style)

	/// The hero entry currently on screen, if any.
	private var _currentHeroEntry: Entry? {
		guard _showsHero, _hero.indices.contains(_heroPage) else { return nil }
		return _hero[_heroPage]
	}

	/// Settled page for the ambient background (see
	/// _heroBackgroundPage): same entry, a beat later.
	private var _backgroundHeroEntry: Entry? {
		guard _showsHero, _hero.indices.contains(_heroBackgroundPage) else { return nil }
		return _hero[_heroBackgroundPage]
	}

	/// The one artwork source for a hero page, shared by the hero
	/// card and the page background so the two can never drift
	/// onto different images. The two Full Hero styles are
	/// strictly distinct: Full Artwork is real artwork only —
	/// the app's screenshot (or its source's header banner),
	/// never its icon blown up; Icons is the app icon only,
	/// never a screenshot. No artwork in Artwork style means
	/// the harmonious tint field alone, not a giant icon.
	private func _heroArtworkURL(_ entry: Entry) -> URL? {
		// Arcade Games hero pages always lead with the
		// game's own screenshot/banner (owner's word),
		// whichever Full Hero style is picked; the icon
		// tile on its gradient is only the fallback when
		// no real picture exists anywhere.
		if entry.sourceID == BuiltInSources.gamesIdentifier {
			return _heroArtworkCandidates(entry).first ?? entry.app.iconURL
		}
		switch _heroArtworkStyle {
		case .fullArtwork:
			return _heroArtworkCandidates(entry).first
		case .icons:
			return entry.app.iconURL
		}
	}

	/// Full Artwork candidates, best first: the app's
	/// BANNER first (source banner/header fields, then the
	/// cached App Store banner), then real screenshots,
	/// then its source's header banner.
	/// A candidate that IS the app icon (same URL — plenty
	/// of sources list the icon as their only
	/// "screenshot") is skipped: blown up to fill the hero
	/// it read as a giant icon over a void (the HALIDE
	/// screenshot). An icon hiding behind a different URL
	/// is caught later by aspect ratio in
	/// _HeroArtworkImage / the snapshot card, which show
	/// it as a tile on the tint field instead of filling.
	private func _heroArtworkCandidates(_ entry: Entry) -> [URL] {
		let icon = entry.app.iconURL?.absoluteString
		var seen = Set<String>()
		var out: [URL] = []
		let cachedBanner = entry.app.id.flatMap {
			AppStoreHelper.cachedBannerURL(for: $0)
		}
		for url in [entry.app.bannerURL, cachedBanner].compactMap({ $0 })
			+ Array(entry.app.currentScreenshotURLs.prefix(6))
			+ [entry.source.headerURL].compactMap({ $0 }) {
			guard url.absoluteString != icon else { continue }
			// App Store URLs arrive as small thumbnails
			// (392x696 screenshots): ask the CDN for the
			// original-resolution variant first, keep the
			// listed URL as the fallback if it refuses.
			for variant in AppStoreHelper.highResolutionVariants(url)
			where seen.insert(variant.absoluteString).inserted {
				out.append(variant)
			}
		}
		return out
	}

	/// Whole-Home background that ALWAYS follows the hero: the
	/// current hero app's own artwork, heavily blurred, under a
	/// wash of the app's tint colour and a readability scrim into
	/// the midnight theme, crossfading smoothly whenever the hero
	/// page changes (swipe or auto-advance) — the ambient-backdrop
	/// idea popularised by Nuvio, written from scratch here. A
	/// user-chosen custom background never replaces the hero
	/// layer: it sits underneath, desaturated, and the hero
	/// artwork + tint wash blend over it, so whatever photo the
	/// user picked stays harmonised with the hero on screen
	/// instead of fighting it. Artwork is decoded tiny (160px)
	/// before the blur, so the crossfade stays cheap on iPhone 12.
	/// One fallback colour for hero card AND page background.
	/// They used to disagree (card: tint ?? indigo gradient;
	/// background: tint ?? navy flat, wash: tint ?? navy), so an
	/// app with no tint — or artwork still loading/failed — sat
	/// on a page of a different colour than its own card.
	private func _heroFallbackColor(_ entry: Entry) -> Color {
		// Source tint only as a last resort (icon palette is
		// primary); never a hashed vivid colour — that painted
		// Telegram magenta. Neutral slate until the icon lands.
		entry.app.tintColor ?? Color(red: 0.16, green: 0.23, blue: 0.32)
	}


	/// True only when a custom background is actually showing:
	/// stored file decoded, or a link-only background (restored
	/// backup) still to load. A missing/unreadable file counts
	/// as no custom background, so the ambient layer is not
	/// dimmed for a photo that is not there.
	private var _customBgShowing: Bool {
		if _customBgImage != nil { return true }
		return _bgPath.isEmpty && !_bgURL.isEmpty
	}

	@ViewBuilder
	private func _homeBackground(fractionalPage: CGFloat, live: Bool,
								 hero: [Entry], fields: [_HeroColourField],
								 showsHero: Bool, backgroundEntry: Entry?,
								 snapshot: HomeHeroSnapshot?,
								 snapshotFields: [_HeroColourField],
								 customShowing: Bool,
								 reduceMotion: Bool, heroPage: Int) -> some View {
		ZStack {
			WasmHomeTheme.midnight
			if live, showsHero, !hero.isEmpty {
				// One full-bleed icon-colour field behind header,
				// hero, chips and tab area. Two prepared gradient
				// fields crossfade by exact swipe fraction —
				// finger-following, opacity only, no live blur,
				// no enlarged artwork/icon ghost, no scrim seam.
				// The field follows the pager's fractional
				// page exactly, clamped to the batch — never
				// snapped to the settled page. The old
				// harmony guard snapped whenever fractional
				// and _heroPage differed by >1 page, but
				// dots scrubbing / a fast swipe sets
				// _heroPage to the target while the pager
				// (and its geometry) is still pages behind:
				// the background jumped to the target colour
				// mid-turn, then jumped back into the blend
				// as geometry caught up — the visible glitch
				// during hero change. Stale fractional values
				// cannot paint here: batch/style/rotation
				// changes invalidate the model (live = false,
				// settled entry below) until the next
				// geometry tick re-measures.
				let clamped = min(max(fractionalPage, 0), CGFloat(hero.count - 1))
				let lower = Int(clamped.rounded(.down))
				let upper = min(lower + 1, hero.count - 1)
				// Linear blend = exact 1:1 with the finger. The
				// old smoothstep eased at both ends, so the
				// background lagged the swipe and then rushed.
				let blend = reduceMotion
					? (clamped - CGFloat(lower) < 0.5 ? 0 : 1)
					: clamped - CGFloat(lower)
				// One field only at rest (exact settled colour,
				// no neighbour bleed, half the compositing);
				// two pre-rendered fields crossfading by
				// opacity only while actually between pages.
				// Identity per entry, never per position: the
				// lower/upper slots are reused as pages turn,
				// and a position-reused field kept the PREVIOUS
				// app's palette in @State (init seeding is
				// ignored after first mount, and _load()
				// bailed on the non-nil stale palette) — the
				// background sat on the old colour and only
				// the incoming field faded over a wrong base.
				// Cards masked it (each card carries its own
				// per-page field); Full Screen Icons has ONLY
				// this page field, so it read as no fast/
				// smooth/accurate background interaction at
				// all. Per-entry identity re-seeds synchronously
				// from the prewarmed palette cache in the same
				// frame the page becomes lower/upper.
				// Identity-stable pair: ForEach keyed by entry
				// id, so at an integer crossing the incoming
				// field keeps its mounted view (it only moves
				// from upper/opacity-blend to lower/full)
				// instead of remounting its drawingGroup and
				// flashing a frame. The upper field stays
				// mounted at opacity 0 at rest, so a turn
				// never mounts a field mid-gesture either.
				ForEach(upper == lower ? [lower] : [lower, upper], id: \.self) { index in
					fields[index].equatable()
						.id(hero[index].id)
						.opacity(upper != lower && index == upper
								 ? blend : 1)
				}
			} else if let entry = backgroundEntry,
					let index = hero.firstIndex(where: { $0.id == entry.id }) {
				fields[index].equatable()
					.id(entry.id)
					.transition(.opacity)
			} else if showsHero, let snapshot, !snapshot.items.isEmpty,
					snapshotFields.count == snapshot.items.count {
				// Snapshot hero follows the finger too, same
				// exact linear blend as the live field, and
				// the same no-snap rule: while live the
				// fractional page is the truth (dots scrub
				// can be pages ahead of the pager). Before
				// the first geometry tick (fractional still
				// 0 while the restored page may be 8) the
				// settled snapshot page paints exactly —
				// the old blend painted item 0 on the first
				// frame behind a later restored page.
				let settled = CGFloat(min(max(heroPage, 0),
										  snapshot.items.count - 1))
				let fractional = live ? fractionalPage : settled
				let clamped = min(max(fractional, 0),
								  CGFloat(snapshot.items.count - 1))
				let lower = Int(clamped.rounded(.down))
				let upper = min(lower + 1, snapshot.items.count - 1)
				let blend = reduceMotion
					? (clamped - CGFloat(lower) < 0.5 ? 0 : 1)
					: clamped - CGFloat(lower)
				// Same identity-stable pair as the live
				// field: no remount/flash at integer
				// crossings, upper pre-mounted at opacity 0.
				ForEach(upper == lower ? [lower] : [lower, upper],
						id: \.self) { index in
					snapshotFields[index].equatable()
						.id(snapshot.items[index].id)
						.opacity(upper != lower && index == upper
								 ? blend : 1)
				}
			} else if customShowing {
				// Custom background only when no hero field is
				// showing; it never fights/tints the hero colours.
				_customBackground
					.id(_bgRevision + _bgPath + _bgURL)
					.transition(.opacity)
			}
		}
		// Explicit full-window size: ignoresSafeArea inside
		// a .background did not stretch the field past the
		// ScrollView frame in landscape, so the gradient
		// stopped at the safe area and black bars showed
		// at both corners. The field is centred on the
		// ScrollView (screen centre), so safe width + both
		// side insets reaches both physical edges; the
		// extra height covers top inset + tab-bar area.
		.frame(width: _viewportWidth + _leadingSafeInset + _trailingSafeInset + 4,
		       height: _viewportHeight + _topSafeInset + 160)
		.ignoresSafeArea()
		// Crossfade only on the non-live path (iOS 16 / no
		// geometry feed). When live, opacity already follows
		// the finger exactly — an extra eased animation on
		// top read as lag and neighbour bleed after settle.
		.animation(reduceMotion || live ? nil : .easeOut(duration: 0.25),
				   value: backgroundEntry?.id)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	// Concrete return type, not `some View`: callers use
	// `.equatable()`, which needs the Equatable conformance
	// visible — an opaque return hid it and CI read the
	// requirement as HomeView itself conforming.
	private func _heroColourField(_ entry: Entry, light: Bool) -> _HeroColourField {
		_HeroColourField(iconURL: entry.app.iconURL, bundleID: entry.app.id,
						 fallback: _heroFallbackColor(entry), light: light)
	}

	private func _snapshotColourField(_ item: HomeHeroSnapshotItem,
										 image: UIImage?, light: Bool) -> _HeroColourField {
		// Only an icon-like snapshot may seed the palette; a
		// screenshot (or a stored hashed tint from an old build)
		// must not paint the first frame a wrong colour.
		let seed = image.flatMap { img in
			(item.isIconArtwork || _HeroArtworkImage.isIconLike(img)) ? img : nil
		}
		// Persisted palette first: exact field on frame one,
		// no slate placeholder and no extraction. Icon URL
		// rides along so a missing palette can still load
		// (and then persist) behind the paint.
		return _HeroColourField(iconURL: item.iconURL.flatMap(URL.init(string:)), bundleID: nil,
							   fallback: Color(red: 0.16, green: 0.23, blue: 0.32),
							   light: light, seedImage: seed,
							   seedPalette: item.palette)
	}

	/// User-chosen background photo/link. Deliberately muted —
	/// blurred, desaturated, dimmed — because it is only the
	/// texture under the hero layer above it; the hero artwork
	/// and tint wash set the page's colours, so a custom photo
	/// can never clash with the hero on screen. The file image
	/// comes from the per-revision cache (see _loadCustomBg);
	/// a link-only background shows the theme colour while it
	/// loads and simply stays on it if the load fails — the
	/// ambient hero layer above carries the page either way.
	@ViewBuilder
	private var _customBackground: some View {
		ZStack {
			WasmHomeTheme.navy.opacity(0.9)
			if let image = _customBgImage {
				// No live full-screen blur: desaturated +
				// dimmed under the ambient layer is muted
				// enough, and blur here taxed every scroll.
				Image(uiImage: image).resizable().scaledToFill()
					.saturation(0.55).opacity(0.8)
			} else if _bgPath.isEmpty, let url = URL(string: _bgURL), !_bgURL.isEmpty {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.saturation(0.55).opacity(0.8)
							.transition(.opacity)
					}
				}
				.processors([.resize(width: 300)])
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
	}

	/// Decode the stored custom background once per revision
	/// (off the render path), tracking the settled state so a
	/// missing file is a known failure, not a silent navy page
	/// that still dims the ambient layer.
	private func _loadCustomBg() {
		let revision = _bgRevision + "|" + _bgPath
		guard _customBgSettledRevision != revision else { return }
		let path = _bgPath
		Task.detached(priority: .utility) {
			let image = WasmBackgroundStore.loadImage(path: path)
			await MainActor.run {
				_customBgImage = image
				_customBgSettledRevision = revision
			}
		}
	}

	// MARK: - Featured (full-bleed hero carousel)

	/// Soon Store-style hero: full-bleed app/game cards you swipe
	/// left/right through (TabView paging, so RTL swipe direction
	/// follows the layout direction), glass bell/profile in the
	/// top corners, headline + GET at the bottom. Midnight
	/// Odysseus sections continue below.
	/// Gap above the Cards hero (Full Screen: none). Carved
	/// out of the one height budget below, never added on
	/// top of it, so the carousel's total height is the
	/// same in both styles and switching style moves
	/// nothing below it.
	private var _heroTopPad: CGFloat {
		_heroStyle == .card ? (_isLandscape ? 6 : 12) : 0
	}

	/// The ONE hero height budget (top pad + hero), shared
	/// by both styles. The greeting and the filter row sit
	/// above the hero in both styles, so the budget leaves
	/// room for them plus the tab bar below: greeting +
	/// row + hero + dots all fit the first screen in
	/// portrait, dots clear of the tab bar. Full Screen
	/// takes what the viewport leaves after the greeting
	/// (~100pt + top inset), the row (66pt) and the
	/// tab-bar clearance (~126pt), capped so tall phones
	/// keep a calm composition; Cards spends the same
	/// budget minus its top pad. Landscape: the short
	/// viewport minus the compact greeting and row, so
	/// the tile/title/dots stay grouped inside the hero
	/// with no overlap. (The old per-style heights only
	/// matched at the cap: at the floor, Cards totalled
	/// 12pt more than Full Screen and the page jumped on
	/// every style switch.)
	private var _heroHeightBudget: CGFloat {
		if _isLandscape {
			// Budgeted from the measured tab-safe scroll
			// viewport, not a % of the window (the old
			// 0.76/0.72 of 390 = 296/281 PLUS greeting
			// and row overflowed the screen and put the
			// dots under the tab bar). iPhone 12
			// landscape 844x390: viewport ~320, greeting
			// 38 (34 + 4 top), row 44 (40 + 4 top),
			// clearance 8 above the tab bar -> budget
			// 215. Dots capsule sits 16pt inside the
			// hero bottom, so it ends clear of the tab
			// bar; GET ends 40pt inside.
			let viewport = _scrollViewportHeight > 0
				? _scrollViewportHeight
				: max(0, _viewportHeight - 70)
			let chrome: CGFloat = 38 + 44 + 8
			return min(215, max(190, viewport - chrome))
		}
		// Portrait: budgeted from the viewport so
		// greeting + row + hero + dots fit the first
		// screen above the tab bar in BOTH styles.
		// Chrome above the hero: top inset + 10 pad +
		// greeting ~92 + 2 + chips 46 = topInset + 150;
		// below: 94pt tab-bar clearance. iPhone 12 (844,
		// inset 47): fit 553 -> capped 500 both styles,
		// hero ends ~697, dots ~685, tab bar ~750. The
		// old fixed 700 Full Screen ran off-screen and
		// stranded the dots far below GET near the bar.
		let fit = UIScreen.main.bounds.height - _topSafeInset - 244
		return min(500, max(400, fit))
	}

	private var _heroHeight: CGFloat {
		_heroHeightBudget - _heroTopPad
	}

	/// The ONE finite width every hero page is built at. The old
	/// chain (TabView page -> ZStack -> VStack -> Text) could
	/// propose an unbounded width, so the title/description took
	/// their ideal single-line width and ran off BOTH edges,
	/// clipped by the card. Every page, artwork and text block
	/// now gets this exact width, so clipping is impossible by
	/// construction, whatever the source text contains.
	private func _heroPageWidth(horizontalInset: CGFloat) -> CGFloat {
		max(0, _contentWidth - horizontalInset - (_heroStyle == .card ? 56 : 0))
	}

	/// Native paging hero. TabView(.page) was the weak link:
	/// UIPageViewController paging inside the vertical ScrollView
	/// fought the outer pan gesture, programmatic page turns
	/// animated flatly, and every page stayed alive compositing
	/// artwork + mask + shadow. A horizontal ScrollView with
	/// .paging snaps with real scroll physics, LazyHStack only
	/// builds the visible page and its neighbours, and
	/// scrollTransition gives each page a parallax/scale/opacity
	/// pass as it moves. iOS 16 keeps TabView, but at the same
	/// explicit finite page width.
	@ViewBuilder
	private func _heroPager<Content: View>(
		ids: [String], pageWidth: CGFloat, feedsBackground: Bool = true,
		@ViewBuilder content: @escaping (Int) -> Content
	) -> some View {
		if #available(iOS 17.0, *) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: _heroStyle == .card ? 12 : 0) {
					ForEach(Array(ids.enumerated()), id: \.element) { index, id in
						content(index)
							.frame(width: pageWidth, height: _heroHeight)
							.modifier(_HeroPageTransition(reduceMotion: _reduceMotion, card: _heroStyle == .card))
							.id(id)
					}
				}
				.scrollTargetLayout()
			}
			.scrollPosition(id: $_heroScrollID)
			.modifier(_HeroGeometryFeed(
				model: feedsBackground ? _heroTransition : nil,
				pageWidth: pageWidth + (_heroStyle == .card ? 12 : 0),
				leadingInset: _heroStyle == .card
					? max(0, (_contentWidth - pageWidth - 12) / 2) : 0))
			.frame(width: _heroStyle == .card ? _contentWidth : pageWidth, height: _heroHeight)
			.modifier(_HeroSnap(peek: _heroStyle == .card
				? max(0, (_contentWidth - pageWidth - 12) / 2) : 0))
			.onAppear {
				if _heroScrollID == nil, ids.indices.contains(_heroPage) {
					_heroScrollID = ids[_heroPage]
				}
			}
			.onChange(of: _heroScrollID) { id in
				// A real swipe landed on a new page: follow it
				// (dots, background, auto-advance timer).
				if let id, let index = ids.firstIndex(of: id), index != _heroPage {
					_heroPage = index
				}
			}
			.onChange(of: _heroPage) { page in
				// Programmatic turn (auto-advance): spring the
				// scroll position to the same page.
				guard ids.indices.contains(page), _heroScrollID != ids[page] else { return }
				if _heroWrapSnap {
					_heroWrapSnap = false
					_heroScrollID = ids[page]
				} else {
					// Slow, smooth programmatic turn (dots /
					// auto-advance): the background blend
					// follows this same motion by geometry,
					// so a calmer spring is a calmer field.
					withAnimation(_reduceMotion ? nil : .spring(
						response: _dotsScrub != nil ? 0.45 : 0.62,
						dampingFraction: _dotsScrub != nil ? 0.92 : 0.90)) {
						_heroScrollID = ids[page]
					}
				}
			}
			.onChange(of: ids) { newIDs in
				if feedsBackground { _heroTransition.invalidate() }
				// Batch rotated / catalog rebuilt under us: if the
				// scrolled id vanished, land on the current page
				// of the new batch instead of a stale offset.
				if let current = _heroScrollID, !newIDs.contains(current),
				   newIDs.indices.contains(_heroPage) {
					_heroScrollID = newIDs[_heroPage]
				}
			}
		} else {
			TabView(selection: $_heroPage) {
				ForEach(Array(ids.enumerated()), id: \.element) { index, _ in
					content(index)
						.frame(width: pageWidth, height: _heroHeight)
						.tag(index)
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never))
			.frame(width: pageWidth, height: _heroHeight)
		}
	}

	@ViewBuilder private func _heroCarousel(extendsIntoStatusBar: Bool = false, horizontalInset: CGFloat = 0,
							   feedsBackground: Bool = true, showsChrome: Bool = true) -> some View {
		let pageWidth = _heroPageWidth(horizontalInset: horizontalInset)
		ZStack(alignment: .top) {
			if _hero.isEmpty, let snapshot = _usableHeroSnapshot {
				_snapshotCarousel(snapshot, pageWidth: pageWidth)
			} else {
				_heroPager(ids: _hero.map(\.id), pageWidth: pageWidth, feedsBackground: feedsBackground) { index in
					_heroCard(_hero[index], pageWidth: pageWidth)
						.contextMenu { _rowMenu(_hero[index]) }
				}
			}

			// The greeting sits above the filter row and
			// the hero in the body stack (both styles), so
			// the carousel itself carries no greeting
			// overlay; showsChrome stays only as an opt-in
			// for a standalone copy.
			if showsChrome, _heroStyle != .card {
				_greetingHeader(onHero: true)
					.padding(.top, _isLandscape ? 12 : (extendsIntoStatusBar ? _topSafeInset * 2 + 8 : 16))
			}

			// Page dots, bottom centre with real breathing
			// room inside the card/hero: clear of the GET
			// pill above and the card/hero edge below.
			// Press/drag on the dots scrubs the hero pages.
			// The dots view is a 36pt touch strip with the
			// 7pt capsule centred in it, so the strip's
			// bottom padding is the VISUAL capsule inset
			// minus (36 - 7) / 2 = 14.5pt. Padding by the
			// visual inset directly (the old 22/18/26) put
			// the capsule ~14pt too high, crowding GET.
			// Portrait capsule sits 12pt above the
			// hero/card edge (nudged 6pt down at his
			// word) with a calm 18pt gap under GET
			// (GET lowered a little at his word),
			// landscape Cards
			// ~16pt / ~19pt gap, landscape Full Screen
			// 16pt / ~27pt gap. Dots stay inside the hero,
			// whose height already clears the tab bar.
			VStack(alignment: .center) {
				Spacer()
				_heroDots(count: _hero.isEmpty ? (_usableHeroSnapshot?.items.count ?? 0) : _hero.count)
					.padding(.bottom, _isLandscape
						? (_heroStyle == .card ? 2 : 1.5) : 3.5)
					.offset(y: _isLandscape ? 0 : 6)
			}
			.frame(maxWidth: .infinity, alignment: .center)
			// Only the dots strip itself takes touches (its
			// contentShape); the spacer column above it has no
			// content, so card taps/swipes pass through.
			.accessibilityHidden(true)

		}
		.frame(width: _heroStyle == .card ? _contentWidth : pageWidth)
		.frame(height: _heroHeight)
		.padding(.top, _heroTopPad)
		// Style switch is a layout swap, not a motion:
		// no implicit animation on the frame/margin/
		// spacing changes (the sections Group below
		// already opts out; the pinned hero did not, so
		// it sprang between shapes while the page
		// under it snapped).
		.animation(nil, value: _heroStyleRaw)
		// Pull the hero up behind the status bar: the ScrollView
		// keeps its content inset, so offset by the measured
		// inset and reclaim the space below, leaving the hero
		// bottom (and everything after it) exactly where it was.
		.offset(y: extendsIntoStatusBar ? -_topSafeInset : 0)
		.padding(.bottom, extendsIntoStatusBar ? -_topSafeInset : 0)
		.onChange(of: _hero.count) { count in
			if _heroPage >= count { _heroPage = max(0, count - 1) }
		}
		// Constantly changing hero: auto-advance on the
		// Settings duration (45s default, Off disables);
		// a manual swipe restarts the timer (page is in the key).
		.task(id: _heroAutoAdvanceKey) { await _autoAdvanceHero() }
		// Settled page for the non-live background path:
		// immediate, no 120ms chase delay. The live path
		// ignores this and follows scroll geometry exactly.
		.onChange(of: _heroPage) { _heroBackgroundPage = $0 }
		.onChange(of: _heroStyleRaw) { _ in _heroTransition.invalidate() }
		// Rotation: page stride changed under the pager, so
		// the stored fractional page was measured against
		// the old width — invalidate like a style change
		// and let the geometry feed (new pageWidth) re-
		// measure. _heroPage/_heroScrollID are untouched,
		// so the settled page survives rotation.
		.onChange(of: _viewportWidth) { _ in _heroTransition.invalidate() }
		// Precompute palettes for current +/- neighbours
		// BEFORE any swipe, so no icon fetch or extraction
		// ever happens during the gesture.
		.task(id: _heroPrewarmKey) { await _prewarmHeroPalettes() }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(String.localized("Featured"))
	}


	/// Page dots with press/drag scrubbing: touching the dots
	/// and sliding moves the hero page-to-page under the
	/// finger, the active pill stretches and morphs between
	/// dots 1:1 with the drag, and releasing snaps to the
	/// nearest page. Light by construction — one fractional
	/// state, flat capsules, no blur; the pager follows via
	/// the existing _heroPage sync (tighter spring while
	/// scrubbing, see _heroPager).
	@ViewBuilder private func _heroDots(count: Int) -> some View {
		if count > 1 {
			let fractional = _dotsScrub ?? Double(_heroPage)
			let track = CGFloat(count) * 14 + 8
			HStack(spacing: 7) {
				ForEach(0..<count, id: \.self) { index in
					let proximity = max(0, 1 - abs(fractional - Double(index)))
					Capsule()
						.fill(.white.opacity(0.35 + 0.60 * proximity))
						.frame(
							width: 7 + (_dotsScrub == nil ? 15 : 21) * proximity,
							height: _dotsScrub == nil ? 7 : 9)
				}
			}
			// Slow, smooth pill morph on page change; the
			// scrub itself stays 1:1 with the finger (no
			// animation on the fractional value), only the
			// press grow/shrink eases.
			.animation(_reduceMotion ? nil : .spring(response: 0.60, dampingFraction: 0.88), value: _heroPage)
			.animation(_reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.90), value: _dotsScrub == nil)
			.frame(width: track + 32, height: 36)
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { value in
						let x = min(max(value.location.x - 16, 0), track)
						var fraction = Double(x / track) * Double(count - 1)
						if _layoutDirection == .rightToLeft {
							fraction = Double(count - 1) - fraction
						}
						if _dotsScrub == nil { Self._dotsHaptic.prepare() }
						_touch.touching = true
						_dotsScrub = fraction
						let target = Int(fraction.rounded())
						// One light tick per page crossed:
						// _heroPage only changes on a crossing,
						// so holding/sliding inside one page
						// never re-fires.
						if target != _heroPage {
							_heroPage = target
							Self._dotsHaptic.selectionChanged()
							Self._dotsHaptic.prepare()
						}
					}
					.onEnded { _ in
						_touch.touching = false
						let target = min(max(Int((_dotsScrub ?? Double(_heroPage)).rounded()), 0), count - 1)
						// Snap landing on a new page ticks once;
						// landing back on the page the scrub
						// already crossed into does not.
						if target != _heroPage { Self._dotsHaptic.selectionChanged() }
						withAnimation(_reduceMotion ? nil : .spring(response: 0.60, dampingFraction: 0.88)) {
							_heroPage = target
							_dotsScrub = nil
						}
					}
			)
		} else if count == 1 {
			Capsule()
				.fill(.white.opacity(0.95))
				.frame(width: 22, height: 7)
				.frame(height: 36)
		}
	}

	private var _heroPrewarmKey: String {
		"\(_heroPage)-" + _hero.map(\.id).joined(separator: ",")
	}

	/// Warm memory+disk palettes for the current page and
	/// its neighbours (the only fields a swipe can blend
	/// between), off the gesture path. Already-cached
	/// palettes return instantly inside prewarm.
	private func _prewarmHeroPalettes() async {
		guard !_hero.isEmpty else { return }
		// Priority order: current, next (auto-advance /
		// forward swipe), previous, then further neighbours
		// a fast consecutive swipe can reach. Palettes for
		// ALL of them first, in parallel — the old serial
		// loop awaited each neighbour's original-resolution
		// artwork download before warming the next palette,
		// so a fast swipe outran the prewarm and the field
		// landed slate-then-pop. Artwork warms after, in
		// the same priority order, and can never block a
		// palette again. Identical in all four shapes;
		// artwork only matters in Full Artwork styles.
		let offsets = [0, 1, -1]
		let indices = offsets.map { _heroPage + $0 }
			.filter { _hero.indices.contains($0) }
		let entries = indices.map { _hero[$0] }
		// Palettes for EVERY page in the batch, not only
		// neighbours: dots scrubbing can jump straight to
		// a far page, and an unwarmed field mounts on the
		// slate placeholder then pops to colour mid-turn
		// — a background glitch. Palette prewarm is a
		// 128px icon + 32x32 extraction, cached to disk;
		// artwork predecode below stays neighbour-only.
		await withTaskGroup(of: Void.self) { group in
			for entry in _hero {
				let iconURL = entry.app.iconURL
				let bundleID = entry.app.id
				group.addTask {
					await _HeroColourField.prewarm(
						iconURL: iconURL, bundleID: bundleID)
				}
			}
		}
		guard !Task.isCancelled else { return }
		// Artwork/icon predecode in parallel too, with the
		// exact requests the pages themselves make (2560px
		// artwork cap, 560px icon tile) so a neighbour page
		// built mid-swipe hits memory cache — no decode or
		// texture upload on the gesture path. The old serial
		// loop let a fast swipe outrun it and hitch.
		let artwork = _heroArtworkStyle == .fullArtwork
		// Resolve candidate URLs here (sync, main actor);
		// only URLs/ids cross into the parallel tasks.
		// Arcade pages prewarm artwork in either style.
		let jobs: [(artwork: URL?, bundleID: String?, icon: URL?, wantsArtwork: Bool, decodeWidth: CGFloat)] =
			entries.map { entry in
				let isArcade = entry.sourceID == BuiltInSources.gamesIdentifier
				let wants = artwork || isArcade
				return (wants ? _heroArtworkCandidates(entry).first : nil,
					 entry.app.id, entry.app.iconURL, wants,
					 // Every hero poster (game or app, Card
					 // or Full Screen) decodes at the same
					 // high-res cap: prewarm at that cap so
					 // the page itself is a cache hit.
					 2560)
			}
		await withTaskGroup(of: Void.self) { group in
			for job in jobs {
				group.addTask {
					var first = job.artwork
					if job.wantsArtwork, first == nil, let bundleID = job.bundleID {
						first = await AppStoreHelper.bannerURL(for: bundleID)
					}
					if let first {
						_ = try? await ImagePipeline.shared.image(
							for: ImageRequest(url: first,
											  processors: [.resize(width: job.decodeWidth)]))
					}
					if let iconURL = job.icon {
						_ = try? await ImagePipeline.shared.image(
							for: ImageRequest(url: iconURL,
											  processors: [.resize(width: 560)]))
					}
				}
			}
		}
	}

	/// Restart key for the auto-advance timer: any page change
	/// (auto or manual swipe), hero refresh, or sheet
	/// opening/closing resets the countdown.
	private var _heroAutoAdvanceKey: String {
		"\(_heroPage)-\(_hero.count)-\(_heroAutoAdvanceRaw)-"
			+ "\(_hero.first?.id ?? "")-\(_showProfileSettings)-\(_showSelfUpdate)"
		+ "-\(_selfUpdatePromptKey)"
	}

	/// Advance one card; at the end of the newest ten,
	/// wrap back to the first card. The hero never rotates
	/// into older apps. Paused for Reduce Motion, while a
	/// sheet / What's New covers Home (the restart key
	/// cancels this task when one opens, and the guard
	/// refuses to start under one), and while the user's
	/// finger is on Home — interaction time does not count
	/// toward the duration.
	private func _autoAdvanceHero() async {
		let interval = _heroAutoAdvanceInterval.rawValue
		guard interval > 0, !_reduceMotion, !_showProfileSettings,
			!_showSelfUpdate,
			_selfUpdate.prompted == nil, _selfUpdate.postUpdate == nil,
			_hero.count > 1 else { return }
		var remaining = Double(interval)
		while remaining > 0 {
			try? await Task.sleep(nanoseconds: 500_000_000)
			guard !Task.isCancelled else { return }
			if !_touch.touching { remaining -= 0.5 }
		}
		guard !Task.isCancelled else { return }
		// No withAnimation here: the pager springs the scroll
		// position itself when _heroPage changes (TabView on
		// iOS 16 animates its own selection).
		do {
			if _heroPage >= _hero.count - 1 {
				_heroWrapSnap = true
				_heroPage = 0
			} else {
				_heroPage += 1
			}
		}
	}

	// MARK: - Instant Home snapshot (first frame)

	/// Cold launch: restore the persisted sections (hero +
	/// every shelf, in order) synchronously for the first
	/// frame. Empty only on first install / cleared cache.
	private static func _restoredSections() -> Sections {
		guard let snap = HomeSectionsSnapshotStore.load() else { return Sections() }
		let repos: [ASRepository] = snap.repos.map { repo in
			ASRepository(
				id: repo.id, name: repo.name, subtitle: repo.subtitle,
				description: repo.description,
				website: repo.website.flatMap(URL.init(string:)),
				iconURL: repo.iconURL.flatMap(URL.init(string:)),
				headerURL: repo.headerURL.flatMap(URL.init(string:)),
				featuredApps: repo.featuredApps)
		}
		// Relative-date text cached by hour bucket: formatting
		// it per entry (hundreds, main thread, before first
		// paint) was pure cold-start cost for identical text.
		var dateTextCache: [Int: String] = [:]
		func dateText(_ seconds: Double?) -> String? {
			guard let seconds else { return nil }
			let bucket = Int(seconds / 3600)
			if let hit = dateTextCache[bucket] { return hit }
			let text = Date(timeIntervalSince1970: seconds)
				.formatted(.relative(presentation: .named))
			dateTextCache[bucket] = text
			return text
		}
		var stableIDCounts: [String: Int] = [:]
		func entry(_ dto: HomeSnapshotEntry) -> Entry? {
			guard repos.indices.contains(dto.repo) else { return nil }
			let app = ASRepository.App(
				id: dto.app.id, name: dto.app.name,
				subtitle: dto.app.subtitle, description: dto.app.description,
				developer: dto.app.developer, version: dto.app.version,
				versionDate: dto.app.date.map { DateParsed(date: Date(timeIntervalSince1970: $0)) },
				downloadURL: dto.app.downloadURL.flatMap(URL.init(string:)),
				localizedDescription: dto.app.localizedDescription,
				iconURL: dto.app.iconURL.flatMap(URL.init(string:)),
				bannerURL: dto.app.bannerURL.flatMap(URL.init(string:)),
				size: dto.app.size, category: dto.app.category,
				beta: dto.app.beta,
				screenshotURLs: dto.app.screenshots.compactMap(URL.init(string:)),
				downloadCount: dto.app.downloadCount)
			var repo = repos[dto.repo]
			repo.apps = [app]
			let stableBase = _stableEntryID(sourceKey: dto.sourceKey, app: app)
			let stableCount = stableIDCounts[stableBase, default: 0]
			stableIDCounts[stableBase] = stableCount + 1
			return Entry(
				source: repo, app: app, sourceID: dto.sourceID,
				isGitHub: dto.isGitHub,
				id: stableCount == 0 ? stableBase : stableBase + "#\(stableCount + 1)",
				sourceKey: dto.sourceKey, appKey: dto.appKey,
				date: dto.app.date.map { Date(timeIntervalSince1970: $0) } ?? .distantPast,
				hasScreenshots: dto.hasScreenshots,
				isFeatured: dto.isFeatured,
				nameLower: dto.name.lowercased(),
				sourceLower: (repo.name ?? "").lowercased(),
				name: dto.name, subtitle: dto.subtitle,
				version: dto.version,
				dateText: dateText(dto.app.date),
				fromGamesSource: HomeView._isGamesSource(
					name: repo.name, id: repo.id, subtitle: repo.subtitle),
				downloads: dto.downloads,
				normalizedName: Entry.normalizedName(
					forNameLower: dto.name.lowercased()),
			originSourceKeys: dto.originSourceKeys ?? [])
		}
		let table = snap.entries.map(entry)
		func list(_ indices: [Int]) -> [Entry] {
			indices.compactMap { table.indices.contains($0) ? table[$0] : nil }
		}
		var out = Sections()
		out.entries = table.compactMap { $0 }
		out.hero = list(snap.hero)
		out.suggested = list(snap.suggested)
		out.gitHub = list(snap.gitHub)
		out.recent = list(snap.recent)
		out.gamesToTry = list(snap.gamesToTry)
		out.topAll = list(snap.topAll)
		out.top10 = list(snap.top10)
		out.top10Games = list(snap.top10Games ?? [])
		out.topByCategory = snap.topByCategory.mapValues(list)
		out.categories = snap.categories.compactMap {
			$0.count == 2 ? (name: $0[0], count: Int($0[1]) ?? 0) : nil
		}
		out.topRows = snap.topRows.compactMap { row in
			guard repos.indices.contains(row.repo) else { return nil }
			let apps = list(row.apps)
			return apps.isEmpty ? nil
				: SourceRow(source: repos[row.repo], sourceKey: row.sourceKey, apps: apps)
		}
		out.news = snap.news.compactMap { item in
			guard repos.indices.contains(item.repo) else { return nil }
			return (repos[item.repo], item.sourceKey, ASRepository.News(
				id: item.id, title: item.title, caption: item.caption,
				imageURL: item.imageURL.flatMap(URL.init(string:)),
				url: item.url.flatMap(URL.init(string:)),
				appID: item.appID,
				date: item.date.map { DateParsed(date: Date(timeIntervalSince1970: $0)) },
				notify: item.notify,
				darkImageURL: item.darkImageURL.flatMap(URL.init(string:)),
				imageURLs: item.imageURLs.compactMap(URL.init(string:)),
				pinned: item.pinned))
		}
		// v2 persists browse tiles ready-made; deriving them
		// here text-split every entry before first paint.
		// v1 payloads still derive (one launch, then v2 saves).
		if let savedBrowse = snap.browseCategories {
			out.browseCategories = savedBrowse.compactMap { tile in
				let apps = list(tile.entries)
				return apps.isEmpty ? nil : BrowseCategory(
					name: tile.name, count: tile.count, entries: apps,
					colorA: tile.colorA, colorB: tile.colorB)
			}
		} else {
			out.browseCategories = _makeBrowseCategories(
				byDate: out.entries.sorted { $0.date > $1.date },
				categories: out.categories,
				topByCategory: out.topByCategory)
		}
		out.sourceCount = snap.sourceCount
		out.totalCount = snap.totalCount
		out.isSnapshot = true
		return out.entries.isEmpty ? Sections() : out
	}

	/// Persist the live sections (shelf-sized union, deduped)
	/// so the next cold launch paints this exact Home first
	/// and refreshes behind it. Runs after every accepted
	/// rebuild; the store skips identical writes.
	private func _persistSectionsSnapshot() {
		let sections = _sections
		guard !sections.entries.isEmpty, !sections.isSnapshot else { return }
		Task.detached(priority: .utility) {
			var repos: [HomeSnapshotRepo] = []
			var repoIndex: [String: Int] = [:]
			var entries: [HomeSnapshotEntry] = []
			var entryIndex: [String: Int] = [:]
			func repoIdx(_ entry: Entry) -> Int {
				if let hit = repoIndex[entry.sourceKey] { return hit }
				let repo = entry.source
				repos.append(HomeSnapshotRepo(
					id: repo.id, name: repo.name,
					subtitle: repo.subtitle.map { String($0.prefix(300)) },
					description: repo.description.map { String($0.prefix(500)) },
					website: repo.website?.absoluteString,
					iconURL: repo.iconURL?.absoluteString,
					headerURL: repo.headerURL?.absoluteString,
					featuredApps: Array((repo.featuredApps ?? []).compactMap { $0 }.prefix(60))))
				repoIndex[entry.sourceKey] = repos.count - 1
				return repos.count - 1
			}
			func idx(_ entry: Entry) -> Int {
				if let hit = entryIndex[entry.id] { return hit }
				let app = entry.app
				entries.append(HomeSnapshotEntry(
					repo: repoIdx(entry),
					app: HomeSnapshotApp(
						id: app.id, name: app.name,
						subtitle: app.subtitle.map { String($0.prefix(300)) },
						// First-frame metadata only: full descriptions
						// (often multi-KB markdown x hundreds of apps)
						// dominated snapshot size/decode. The live
						// catalog replaces this behind the paint.
						description: app.description.map { String($0.prefix(900)) },
						developer: app.developer,
						version: app.currentVersion,
						date: entry.date == .distantPast
							? nil : entry.date.timeIntervalSince1970,
						downloadURL: app.currentDownloadUrl?.absoluteString,
						localizedDescription: app.localizedDescription.map { String($0.prefix(900)) },
						iconURL: app.iconURL?.absoluteString,
						// Banner rides along: dropping it left
						// restored Arcade hero/Today cards
						// with no artwork until (unless) the
						// live rebuild replaced the snapshot.
						bannerURL: app.bannerURL?.absoluteString,
						size: app.currentAppVersion?.size.map(Int64.init) ?? app.size,
						category: app.category, beta: app.beta,
						screenshots: Array(app.currentScreenshotURLs.prefix(3))
							.map(\.absoluteString),
						downloadCount: app.currentDownloadCount),
					sourceID: entry.sourceID, isGitHub: entry.isGitHub,
					id: entry.id, sourceKey: entry.sourceKey,
					appKey: entry.appKey,
					hasScreenshots: entry.hasScreenshots,
					isFeatured: entry.isFeatured, name: entry.name,
					subtitle: entry.subtitle, version: entry.version,
					downloads: entry.downloads,
					originSourceKeys: entry.originSourceKeys.isEmpty
						? nil : entry.originSourceKeys))
				entryIndex[entry.id] = entries.count - 1
				return entries.count - 1
			}
			func indices(_ list: [Entry], cap: Int) -> [Int] {
				var out: [Int] = []
				for entry in list.prefix(cap) { out.append(idx(entry)) }
				return out
			}
			// Shelf-sized caps: shelves show 10-12, so 18
			// persisted covers the first frame + See All
			// headroom until the live rebuild lands. The old
			// 30-60 caps (and EVERY category at 30) made the
			// snapshot union several hundred fat entries.
			let hero = indices(sections.hero, cap: 30)
			let suggested = indices(sections.suggested, cap: 18)
			let gitHub = indices(sections.gitHub, cap: 18)
			let recent = indices(sections.recent, cap: 24)
			let games = indices(sections.gamesToTry, cap: 18)
			let topAll = indices(sections.topAll, cap: 18)
			let top10 = indices(sections.top10, cap: 18)
			let top10Games = indices(sections.top10Games, cap: 18)
			// Only the categories the chip row can select.
			var byCategory: [String: [Int]] = [:]
			for category in sections.categories {
				if let list = sections.topByCategory[category.name] {
					byCategory[category.name] = indices(list, cap: 18)
				}
			}
			// Browse tiles persist ready-made (v2) so restore
			// never re-derives them on the main thread.
			let browse = sections.browseCategories.map { category in
				HomeSnapshotBrowseCategory(
					name: category.name, count: category.count,
					entries: indices(category.entries, cap: 18),
					colorA: category.colorA, colorB: category.colorB)
			}
			let rows = sections.topRows.map { row in
				HomeSnapshotRow(
					sourceKey: row.sourceKey,
					repo: row.apps.first.map(repoIdx) ?? 0,
					apps: indices(row.apps, cap: 18))
			}
			func repoIdx(source: ASRepository, key: String) -> Int {
				if let hit = repoIndex[key] { return hit }
				repos.append(HomeSnapshotRepo(
					id: source.id, name: source.name,
					subtitle: source.subtitle.map { String($0.prefix(300)) },
					description: source.description.map { String($0.prefix(500)) },
					website: source.website?.absoluteString,
					iconURL: source.iconURL?.absoluteString,
					headerURL: source.headerURL?.absoluteString,
					featuredApps: Array((source.featuredApps ?? []).compactMap { $0 }.prefix(60))))
				repoIndex[key] = repos.count - 1
				return repos.count - 1
			}
			let news = sections.news.map { item in
				HomeSnapshotNews(
					repo: repoIdx(source: item.source, key: item.sourceKey),
					sourceKey: item.sourceKey, id: item.item.id,
					title: item.item.title, caption: item.item.caption,
					imageURL: item.item.imageURL?.absoluteString,
					darkImageURL: item.item.darkImageURL?.absoluteString,
					imageURLs: item.item.imageURLs.map(\.absoluteString),
					url: item.item.url?.absoluteString,
					appID: item.item.appID ?? nil,
					date: item.item.date.map { $0.date.timeIntervalSince1970 },
					notify: item.item.notify, pinned: item.item.pinned)
			}
			HomeSectionsSnapshotStore.save(HomeSectionsSnapshot(
				savedAt: Date().timeIntervalSince1970,
				sourceCount: sections.sourceCount,
				totalCount: max(sections.totalCount, sections.entries.count),
				repos: repos, entries: entries, hero: hero,
				suggested: suggested, news: news, gitHub: gitHub,
				recent: recent, topRows: rows,
				categories: sections.categories.map { [$0.name, String($0.count)] },
				gamesToTry: games, topByCategory: byCategory,
				topAll: topAll, top10: top10, top10Games: top10Games,
				browseCategories: browse))
		}
	}

	/// Save the visible hero (the newest ten) for the next
	/// cold launch and prefetch its artwork, so the hero is
	/// finished on the first frame and swiping never waits
	/// on the network.
	private func _persistHeroSnapshot() {
		let window = _hero
		guard !window.isEmpty else { return }
		// Every rebuild called this, rewriting the snapshot
		// and re-prefetching artwork even when the visible
		// window hadn't changed at all.
		// Artwork in the key: same ids with newly merged
		// Arcade banner/screenshots must rewrite the
		// snapshot, not keep serving the icon-only copy.
		let snapshotKey = window.map {
				$0.id + "@" + (_heroArtworkURL($0)?.absoluteString ?? "")
			}.joined(separator: "|")
			+ "#\(_heroPage)#\(_heroArtworkStyleRaw)"
		guard snapshotKey != _lastSnapshotKey else { return }
		_lastSnapshotKey = snapshotKey
		let items = window.map { entry -> HomeHeroSnapshotItem in
			var red: CGFloat = 0.35, green: CGFloat = 0.3, blue: CGFloat = 0.9, alpha: CGFloat = 1
			UIColor(_heroFallbackColor(entry)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
			let artwork = _heroArtworkURL(entry)
			return HomeHeroSnapshotItem(
				id: entry.id, name: entry.name, subtitle: entry.subtitle,
				// Legacy field kept for snapshot decode compat;
				// the hero shows title + description only now.
				meta: "",
				artworkURL: artwork?.absoluteString,
				isIconArtwork: artwork != nil
					&& (artwork == entry.app.iconURL
						|| (_heroArtworkStyle == .icons
							&& entry.sourceID != BuiltInSources.gamesIdentifier)),
				artworkFile: nil,
				tintRed: Double(red), tintGreen: Double(green), tintBlue: Double(blue),
				iconURL: entry.app.iconURL?.absoluteString,
				palette: entry.app.iconURL.flatMap {
					_HeroColourField.cachedComponents(iconURL: $0)
				},
				isArcadeGame: entry.sourceID == BuiltInSources.gamesIdentifier)
		}
		// Prefetch only the visible newest ten: there is no
		// next older batch to warm.
		let prefetch = window.compactMap { _heroArtworkURL($0) }
		HomeHeroSnapshotStore.save(items: items, page: _heroPage,
								   prefetchURLs: prefetch,
								   iconStyle: _heroArtworkStyle == .icons)
	}

	/// The restored hero: same layout as the live carousel,
	/// painted from local files on the first frame while the
	/// catalog loads behind it.
	private func _snapshotCarousel(_ snapshot: HomeHeroSnapshot, pageWidth: CGFloat) -> some View {
		_heroPager(ids: snapshot.items.map(\.id), pageWidth: pageWidth) { index in
			_snapshotCard(snapshot.items[index],
					  image: snapshot.images[index]
						?? HomeHeroSnapshotStore.image(for: snapshot.items[index]),
					  pageWidth: pageWidth)
		}
		.onAppear { _heroPage = min(max(snapshot.page, 0), snapshot.items.count - 1) }
	}

	/// Hero headline block at an EXACT finite width: title and
	/// description ONLY — no meta line (category/version/size/
	/// date), the hero stays clean. Each gets `textWidth` (page
	/// width minus padding) as a hard frame — never
	/// maxWidth:.infinity, which under an unbounded proposal
	/// resolves to the text's ideal single-line width and clips
	/// off both screen edges. Long titles scale down then
	/// truncate; descriptions wrap to two lines then truncate.
	/// Nothing can exceed the page.
	private func _heroTextStack<GET: View>(
		name: String, subtitle: String, pageWidth: CGFloat,
		@ViewBuilder get: () -> GET
	) -> some View {
		// Landscape text may use more of the wide page but
		// stays capped so lines don't run edge to edge.
		// Landscape hero is side-by-side: icon/artwork
		// zone on the leading ~38%, this text block in
		// the trailing ~54% (offset in the card), so the
		// title can never overlap the icon tile.
		let textWidth = _isLandscape
			? min(pageWidth * 0.54, 520)
			: max(0, pageWidth - 48)
		let compact = _isLandscape
		// One clean bottom zone in both styles: title (max
		// 2 lines), description (max 2 lines), GET — sized
		// so the whole block always ends clear above the
		// page dots (16pt + 7pt) with a real gap, and never
		// grows up into the greeting header / icon tile.
		return VStack(alignment: .center, spacing: compact ? 4 : 8) {
			Text(name.uppercased())
				// Steps down by length, then shrinks to fit
				// two full lines — a hero title is never
				// truncated to one line with an ellipsis.
				.font(.wasm(size: compact
					? (name.count <= 10 ? 30
						: name.count <= 18 ? 26
						: name.count <= 30 ? 22
						: name.count <= 45 ? 19
						: name.count <= 60 ? 16 : 15)
					: (name.count <= 10 ? 44
						: name.count <= 18 ? 37
						: name.count <= 30 ? 29
						: name.count <= 45 ? 24
						: name.count <= 60 ? 20 : 18), weight: .heavy))
				.kerning(-0.5)
				.lineSpacing(-3)
				.foregroundStyle(.white)
				.multilineTextAlignment(.center)
				.lineLimit(2)
				.minimumScaleFactor(0.45)
				.fixedSize(horizontal: false, vertical: true)
				.frame(width: textWidth)
				.shadow(color: .black.opacity(0.35), radius: 3, y: 2)
				.allowsHitTesting(false)
			if !subtitle.isEmpty {
				Text(subtitle)
					.font(.wasm(size: compact ? 13 : 18, weight: .semibold))
					.foregroundStyle(.white.opacity(0.92))
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.minimumScaleFactor(0.7)
					.fixedSize(horizontal: false, vertical: true)
					.frame(width: textWidth)
					.shadow(color: .black.opacity(0.35), radius: 2, y: 1)
					.allowsHitTesting(false)
			}
			get()
				.padding(.top, compact ? 6 : 12)
		}
		.frame(width: textWidth)
		// GET ends well above the dots capsule (12pt
		// visual inset + 7pt tall portrait, ~16 + 7
		// landscape) with a calm gap under GET in every
		// shape: 18pt portrait, ~27pt landscape Full
		// Screen, ~19pt landscape Cards.
		.padding(.bottom, compact ? 40 : 0)
	}


	private func _snapshotCard(_ item: HomeHeroSnapshotItem, image: UIImage?, pageWidth: CGFloat) -> some View {
		ZStack(alignment: .bottom) {
			Group {
				ZStack {
					if _heroStyle == .card {
						_snapshotColourField(item, image: image,
											 light: _colorScheme != .dark)
							.equatable()
							.id(item.id)
							.frame(width: pageWidth, height: _heroHeight)
							.clipped()
					}
					if let image {
						if !item.isIconArtwork,
						   !_HeroArtworkImage.isIconLike(image),
						   item.isArcadeGame == true
							|| _heroArtworkStyle == .fullArtwork {
							// Every game/app poster, restored
							// frame included: the artwork
							// itself fills the card/screen
							// edge-to-edge, sharp, minimal
							// crop — Card and Full Screen.
							_HeroPosterFillImage(image: image,
													 pageWidth: pageWidth,
													 height: _heroHeight,
													 fullScreen: _heroStyle != .card,
													 landscape: _isLandscape)
						} else if item.isIconArtwork
								|| _HeroArtworkImage.isIconLike(image) {
							// Icon (or icon in disguise): a tile
							// on the tint field, never blown up.
							_HeroIconTileImage(image: image,
											   pageWidth: pageWidth,
											   height: _heroHeight,
											   fullScreen: _heroStyle != .card,
											   landscape: _isLandscape)
						} else {
							// Icons style with a saved screenshot:
							// never tile that; letter tile until
							// the live icon lands.
							_HeroLetterTile(name: item.name,
											pageWidth: pageWidth,
											height: _heroHeight,
											fullScreen: _heroStyle != .card,
											landscape: _isLandscape)
						}
					} else {
						// No saved picture at all: letter tile in
						// BOTH styles — a snapshot page is never
						// an empty gradient with a title.
						_HeroLetterTile(name: item.name,
										pageWidth: pageWidth,
										height: _heroHeight,
										fullScreen: _heroStyle != .card,
											   landscape: _isLandscape)
					}
				}
				.frame(width: pageWidth, height: _heroHeight)
				.clipped()
			}
			// No outer drawingGroup: the colour field
			// already flattens itself; nesting another
			// offscreen raster per page taxed the swipe.
			.allowsHitTesting(false)

			_heroTextStack(name: item.name,
						   subtitle: item.subtitle, pageWidth: pageWidth) {
				// Visual twin of the live GET pill; the real,
				// tappable button replaces it with the catalog.
				Text(verbatim: "GET")
					.font(.wasm(size: _isLandscape ? 13 : 15, weight: .bold))
					.foregroundStyle(.white)
					.frame(minWidth: _isLandscape ? 76 : 82,
						   minHeight: _isLandscape ? 34 : 40)
					.wasmGlassButton(tone: .onDark)
					.allowsHitTesting(false)
			}
			// Bottom-anchored portrait: GET ends 37pt
			// above the hero edge (lowered a little at
			// the owner's word), dots capsule 12pt
			// above it — a calm 18pt gap right below
			// GET in every style, never stranded at
			// the hero bottom far from GET.
			.padding(.bottom, _isLandscape ? 0 : 37)
			.frame(width: pageWidth, height: _heroHeight,
				   alignment: .bottom)
			.offset(x: _isLandscape
				? pageWidth * 0.20 * (_layoutDirection == .rightToLeft ? -1 : 1) : 0)
			.allowsHitTesting(false)
		}
		.frame(width: pageWidth, height: _heroHeight)
		.clipShape(RoundedRectangle(cornerRadius: _heroStyle == .card ? 28 : 0, style: .continuous))
		.overlay {
			if _heroStyle == .card {
				RoundedRectangle(cornerRadius: 28, style: .continuous)
					.strokeBorder(.white.opacity(0.16), lineWidth: 0.7)
			}
		}
	}

	/// One hero page, Cards or Full Screen: real artwork
	/// filling the page (Full Artwork) or the app icon as a
	/// tile on its own colours (Icons), scrim, headline and
	/// description only, GET pinned below the dots gap.
	private func _heroCard(_ entry: Entry, pageWidth: CGFloat) -> some View {
		ZStack(alignment: .bottom) {
			// Artwork + scrim fade out at the bottom so the hero
			// melts into the ambient page background below it —
			// no black slab, no shadow edge, no rounded cut.
			Group {
				if _heroStyle == .card {
					// Per-entry identity + equatable, same
					// as the page field: a card slot reused
					// by batch rotation must re-seed from
					// the prewarmed palette in the same
					// frame, never paint the previous
					// app's colour inside the new card.
					_heroColourField(entry, light: _colorScheme != .dark)
						.equatable()
						.id(entry.id)
						.frame(width: pageWidth, height: _heroHeight)
						.clipped()
				}
				// LazyHStack only builds the visible page and its
				// neighbours, so artwork is always live here — the
				// old artworkLive toggle swapped gradient->image
				// mid-swipe as pages crossed the neighbour line,
				// which read as a weak, stuttering transition.
				_heroArtwork(entry, pageWidth: pageWidth)
			}
			// No outer drawingGroup: the colour field
			// already flattens itself; nesting another
			// offscreen raster per page taxed the swipe.
			.allowsHitTesting(false)

			// Tap the hero artwork/title area opens the app.
			// Above artwork, below the text/GET VStack, so GET
			// keeps its own tap and paging swipe still works.
			NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
				Color.clear.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(entry.name)

			// Clean Nuvio layout: huge centred title and a
			// two-line centred description only, GET under it;
			// page dots sit below in the carousel overlay.
			_heroTextStack(name: entry.name,
						   subtitle: entry.subtitle, pageWidth: pageWidth) {
				_getButton(entry, style: .onImage)
			}
			// Bottom-anchored portrait: GET ends 37pt
			// above the hero edge (lowered a little at
			// the owner's word), dots capsule 12pt
			// above it — a calm 18pt gap right below
			// GET in every style, never stranded at
			// the hero bottom far from GET.
			.padding(.bottom, _isLandscape ? 0 : 37)
			.frame(width: pageWidth, height: _heroHeight,
				   alignment: .bottom)
			.offset(x: _isLandscape
				? pageWidth * 0.20 * (_layoutDirection == .rightToLeft ? -1 : 1) : 0)
		}
		.frame(width: pageWidth, height: _heroHeight)
		.clipShape(RoundedRectangle(cornerRadius: _heroStyle == .card ? 28 : 0, style: .continuous))
		.overlay {
			if _heroStyle == .card {
				RoundedRectangle(cornerRadius: 28, style: .continuous)
					.strokeBorder(.white.opacity(0.16), lineWidth: 0.7)
			}
		}
	}

	/// The hero picture, in the chosen Full Hero style —
	/// strictly distinct: Full Artwork is the real artwork
	/// image (screenshot / source header) filling the whole
	/// page, with the tint field alone when there is none;
	/// Icons is the app icon as a tile on a harmonious
	/// field of its own colours. Neither style ever borrows
	/// the other's picture.
	@ViewBuilder
	private func _heroArtwork(_ entry: Entry, pageWidth: CGFloat) -> some View {
		// Transparent over the ONE icon-colour field (page
		// background in Full Screen, card field in Cards):
		// no second gradient, scrim or mask to seam against it.
		if _heroArtworkStyle == .icons,
		   entry.sourceID != BuiltInSources.gamesIdentifier {
			_HeroIcon(entry: entry, pageWidth: pageWidth, height: _heroHeight,
					  fullScreen: _heroStyle != .card, landscape: _isLandscape)
				.frame(width: pageWidth, height: _heroHeight)
				.clipped()
				.allowsHitTesting(false)
		} else {
			// Full Artwork: real screenshot/header fills the
			// hero; a square icon-as-screenshot becomes the
			// tile over the field, never a giant icon/void.
			_HeroArtworkImage(
				candidates: _heroArtworkCandidates(entry),
				iconURL: entry.app.iconURL,
				name: entry.name, bundleID: entry.app.id,
				pageWidth: pageWidth, height: _heroHeight,
				fullScreen: _heroStyle != .card, landscape: _isLandscape)
				.frame(width: pageWidth, height: _heroHeight)
				.clipped()
				.allowsHitTesting(false)
		}
	}


	/// App Store-style card shared by Suggested and Updates:
	/// artwork on top, then one compact bottom row with the
	/// icon, name, subtitle and GET. Fixed reasonable size
	/// (302 wide, 150 artwork + 72 bottom row) — no empty
	/// space, nothing stretched.
	private func _appStoreCard(source: ASRepository, app: ASRepository.App,
							   name: String, subtitle: String,
							   getButton: @escaping () -> HomeGetButton) -> some View {
		let width: CGFloat = _isLandscape ? 340 : 302
		return VStack(alignment: .leading, spacing: 0) {
			NavigationLink {
				SourceAppsDetailView(source: source, app: app)
			} label: {
				ZStack {
					Color.white.opacity(_showsHero ? 0.10 : 0.35)
					if let art = app.bannerURL ?? app.firstScreenshotURL {
						LazyImage(url: art) { state in
							if let image = state.image {
								image.resizable().scaledToFill()
							} else {
								HomeAppIcon(url: app.iconURL, size: 72)
							}
						}
						.processors([.resize(width: 640)])
					} else {
						HomeAppIcon(url: app.iconURL, size: 72)
					}
				}
				.frame(width: width, height: 150)
				.clipped()
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			HStack(spacing: 10) {
				NavigationLink {
					SourceAppsDetailView(source: source, app: app)
				} label: {
					HStack(spacing: 10) {
						HomeAppIcon(url: app.iconURL, size: 48)
						VStack(alignment: .leading, spacing: 1) {
							Text(name)
								.font(.wasm(.subheadline).weight(.semibold))
								.foregroundStyle(_fieldInk)
								.lineLimit(2).minimumScaleFactor(0.75)
								.fixedSize(horizontal: false, vertical: true)
							Text(subtitle)
								.font(.wasm(.caption))
								.foregroundStyle(_fieldInkSecondary)
								.lineLimit(2).minimumScaleFactor(0.8)
								.fixedSize(horizontal: false, vertical: true)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				getButton().fixedSize(horizontal: true, vertical: false)
			}
			.padding(.horizontal, 12)
			.frame(width: width, height: 72)
		}
		.frame(width: width)
		.homeGlass(corner: 20, tone: _showsHero ? .onDarkSurface : .adaptiveSurface)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		// Whole card opens the app page inside WasmSign —
		// never an external store/browser. Behind the card
		// so the GET pill keeps its own tap.
		.background {
			NavigationLink {
				SourceAppsDetailView(source: source, app: app)
			} label: { Color.clear }
			.buttonStyle(.plain)
		}
	}

	// MARK: - Updates shelf

	private var _updatesSection: some View {
		// Read directly; _HomeUpdatesGate observes the
		// models and re-renders this shelf when they change.
		let updates = AppUpdateChecker.shared.updates
		let newVersions = GeneralUpdatesModel.shared.newVersions
		return _shelf(
			HomeSectionID.updates.title,
			subtitle: updates.isEmpty
				? String(format: .localized("%d new versions"), newVersions.count)
				: String(format: .localized("%d installed updates"), updates.count),
			section: .updates,
			seeAll: { AnyView(HomeUpdatesView()) }
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(alignment: .top, spacing: 14) {
					ForEach(updates) { update in
						_updateCard(update)
					}
					ForEach(newVersions.prefix(updates.isEmpty ? 10 : 6)) { item in
						_newVersionCard(item)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _updateCard(_ update: AppUpdate) -> some View {
		_appStoreCard(
			source: update.best.repository, app: update.best.app,
			name: update.name,
			subtitle: "\(update.installedVersion) → \(update.best.version) · \(update.best.sourceName)"
		) {
			HomeGetButton(app: update.best.app, source: update.best.repository,
						  sourceID: update.best.sourceID,
						  style: _showsHero ? .onField : .standard)
		}
	}

	private func _newVersionCard(_ item: GeneralUpdatesModel.NewVersion) -> some View {
		_appStoreCard(
			source: item.source, app: item.app,
			name: item.app.currentName,
			subtitle: [
				item.isGitHub ? String.localized("GITHUB") : String.localized("NEW"),
				item.app.currentVersion.map { "v\($0)" },
				item.sourceName
			].compactMap { $0 }.joined(separator: " · ")
		) {
			HomeGetButton(app: item.app, source: item.source, sourceID: item.sourceID,
						  style: _showsHero ? .onField : .standard)
		}
	}

	// MARK: - Games to Try (AresSign-style dense rows)

	/// Editorial game shelf in the shape AresSign uses: dense
	/// rows with icon, one-line pitch, version/size and
	/// developer/category beside a clear-glass GET pill. Three
	/// rows per column scrolling sideways, next column peeking;
	/// plain rows (no per-row glass/blur) so it stays smooth.
	private var _gamesToTrySection: some View {
		_shelf(
			HomeSectionID.gamesToTry.title,
			subtitle: _gamesToTry.contains { $0.fromGamesSource }
				? .localized("From your games sources")
				: .localized("The most important games in your sources"),
			section: .gamesToTry,
			seeAll: { AnyView(_seeAllPage(title: HomeSectionID.gamesToTry.title,
										entries: _visible(_sections.gamesToTry))) }
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHGrid(rows: [GridItem(.fixed(112), spacing: 0),
								 GridItem(.fixed(112), spacing: 0),
								 GridItem(.fixed(112), spacing: 0)],
						  spacing: 18) {
					ForEach(_gamesToTry) { entry in
						_gameRow(entry)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 2)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _gameRow(_ entry: Entry) -> some View {
		HStack(spacing: 12) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				HStack(spacing: 12) {
					HomeAppIcon(url: entry.app.iconURL, size: 62)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
							.font(.wasm(.body).weight(.semibold))
							.foregroundStyle(_fieldInk)
							.lineLimit(2).minimumScaleFactor(0.8)
							.fixedSize(horizontal: false, vertical: true)
						if !entry.subtitle.isEmpty {
							Text(entry.subtitle)
								.font(.wasm(.footnote)).foregroundStyle(_fieldInkSecondary)
								.lineLimit(2).minimumScaleFactor(0.85)
								.fixedSize(horizontal: false, vertical: true)
						}
						Text(_gameMeta(entry))
							.font(.wasm(.caption)).foregroundStyle(_fieldInkSecondary)
							.lineLimit(2).minimumScaleFactor(0.85)
							.fixedSize(horizontal: false, vertical: true)
							.environment(\.layoutDirection, .leftToRight)
					}
					// Bounded column: long names/versions
					// truncate inside the row instead of
					// widening it past the screen edge.
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			_getButton(entry)
				.fixedSize(horizontal: true, vertical: false)
		}
		.frame(width: _isLandscape ? 380 : 340, height: 112)
		.overlay(alignment: .bottom) { Divider().opacity(0.5) }
		.contextMenu { _rowMenu(entry) }
	}

	/// vVersion · Size · Developer · Category, only the fields
	/// the source really provides — nothing invented.
	private func _gameMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if let size = entry.app.size { parts.append(size.formattedByteCount) }
		if let developer = entry.app.developer?
			.trimmingCharacters(in: .whitespaces), !developer.isEmpty {
			parts.append(developer)
		}
		if let category = entry.app.category?
			.trimmingCharacters(in: .whitespaces), !category.isEmpty {
			parts.append(category.capitalized)
		}
		return parts.isEmpty ? (entry.source.name ?? "") : parts.joined(separator: " · ")
	}

	// MARK: - Suggested

	private var _suggestedSection: some View {
		_shelf(
			HomeSectionID.suggested.title,
			subtitle: .localized("Featured and newest from your sources"),
			section: .suggested,
			seeAll: { AnyView(_seeAllPage(title: HomeSectionID.suggested.title,
										entries: _visible(_sections.suggested))) }
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(alignment: .top, spacing: 14) {
					ForEach(_suggested) { entry in
						_suggestedCard(entry)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _suggestedCard(_ entry: Entry) -> some View {
		_appStoreCard(
			source: entry.source, app: entry.app,
			name: entry.name,
			subtitle: entry.subtitle.isEmpty ? _tileMeta(entry) : entry.subtitle
		) {
			HomeGetButton(app: entry.app, source: entry.source, sourceID: entry.sourceID,
						  style: _showsHero ? .onField : .standard)
		}
		.contextMenu { _rowMenu(entry) }
	}

	// MARK: - Recently Added

	private var _recentlyAddedSection: some View {
		_shelf(
			HomeSectionID.recentlyAdded.title,
			subtitle: .localized("Newest across your sources"),
			section: .recentlyAdded,
			seeAll: { AnyView(_seeAllPage(title: HomeSectionID.recentlyAdded.title,
										entries: _visible(_sections.recent))) }
		) {
			// App Store style: 3 rows stacked, scrolling sideways,
			// next column peeking.
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHGrid(rows: [GridItem(.fixed(108), spacing: 0),
								 GridItem(.fixed(108), spacing: 0),
								 GridItem(.fixed(108), spacing: 0)],
						  spacing: 18) {
					ForEach(_recentlyAdded) { entry in
						_appStoreRow(entry)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 2)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _tileMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if entry.date != .distantPast, let dateText = entry.dateText { parts.append(dateText) }
		return parts.isEmpty ? " " : parts.joined(separator: " · ")
	}

	/// Small App Store-style row: icon, name, version/date, working pill.
	/// Plain (no per-row glass) so 3-row shelves stay light to scroll.
	private func _appStoreRow(_ entry: Entry) -> some View {
		HStack(spacing: 12) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				HStack(spacing: 12) {
					// No per-row shadow (offscreen pass per cell).
					HomeAppIcon(url: entry.app.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 3) {
						Text(entry.name)
							.font(.wasm(.body).weight(.semibold))
							.foregroundStyle(_fieldInk)
							.lineLimit(2).minimumScaleFactor(0.8)
							.fixedSize(horizontal: false, vertical: true)
						_metaChips(entry, includeCategory: false)
					}
					// The text column takes exactly the space
					// left between icon and pill and truncates
					// inside it. Without this its ideal width
					// (long version chip) pushed the row past
					// its 320pt frame and off the screen edge.
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			_getButton(entry)
				.fixedSize(horizontal: true, vertical: false)
		}
		.frame(width: _isLandscape ? 360 : 320, height: 108)
		.overlay(alignment: .bottom) { Divider().opacity(0.5) }
		.contextMenu { _rowMenu(entry) }
	}

	// MARK: - Newest from your top sources

	private var _topSourcesSection: some View {
		_shelf(
			HomeSectionID.topSources.title,
			subtitle: .localized("Your biggest sources, newest apps first"),
			section: .topSources
		) {
			VStack(alignment: .leading, spacing: 22) {
				ForEach(_topSourceRows) { row in
					VStack(alignment: .leading, spacing: 10) {
						HStack(spacing: 10) {
							HomeAppIcon(url: row.source.iconURL, size: 32)
							Text(row.source.name ?? "").font(.wasm(.headline)).foregroundStyle(_fieldInk)
								.lineLimit(2).minimumScaleFactor(0.8)
								.fixedSize(horizontal: false, vertical: true)
								.frame(maxWidth: .infinity, alignment: .leading)
							Text(String(format: .localized("%d apps"), row.source.apps.count))
								.font(.wasm(.caption)).foregroundStyle(_fieldInkSecondary)
								.lineLimit(1).fixedSize(horizontal: true, vertical: false)
							NavigationLink {
								_seeAllPage(title: row.source.name ?? String.localized("Source"),
											entries: _visible(
												_sections.topRows.first { $0.sourceKey == row.sourceKey }?.apps ?? row.apps))
							} label: {
								Text(verbatim: .localized("See All"))
									.font(.wasm(.subheadline).weight(.semibold))
									.foregroundStyle(_seeAllInk)
							}
						}
						.contextMenu {
							Button(String.localized("Hide Source from Home"), systemImage: "eye.slash") {
								_prefs.hideSource(sourceKey: row.sourceKey, name: row.source.name ?? "")
							}
						}
						ScrollView(.horizontal, showsIndicators: false) {
							LazyHGrid(rows: [GridItem(.fixed(108), spacing: 0),
											 GridItem(.fixed(108), spacing: 0),
											 GridItem(.fixed(108), spacing: 0)],
									  spacing: 18) {
								ForEach(row.apps) { entry in
									_appStoreRow(entry)
								}
							}
							.padding(.horizontal, 20)
							.padding(.vertical, 2)
						}
						.padding(.horizontal, -20)
					}
				}
			}
		}
	}

	// MARK: - GitHub releases

	private var _gitHubSection: some View {
		_shelf(
			HomeSectionID.gitHub.title,
			subtitle: .localized("Newest first"),
			section: .gitHub,
			seeAll: { AnyView(_seeAllPage(title: HomeSectionID.gitHub.title,
										entries: _visible(_sections.gitHub))) }
		) {
			_entryList(_gitHubReleases, badge: { $0.app.beta == true ? "BETA" : nil })
		}
	}

	// MARK: - Telegram channels

	private var _telegramSection: some View {
		_shelf(
			HomeSectionID.telegram.title,
			subtitle: .localized("Important channels — pinned first"),
			section: .telegram,
			seeAll: { AnyView(TelegramFilesView()) }
		) {
			// Isolated: Telegram download-progress/chat updates
			// re-render only this strip, never the whole Home.
			HomeTelegramContent(onField: _showsHero)
		}
	}

	// MARK: - Today (source news)

	/// Drops that fill Today to exactly 7 cards beside
	/// whatever source news exists. Freshest first: last
	/// 7 days from `recent`, then the rest of `recent`,
	/// then the other shelves (Suggested / Games / Top /
	/// hero) — all shelf-sized and snapshot-persisted, so
	/// this stays a cheap filter, never a catalog rescan.
	/// The old pool was ONLY last-7-days `recent`: sparse
	/// news + a stale/duplicated/hidden recent list left
	/// Today at 2-4 cards (or gone) on a full catalog.
	/// One copy per app, hidden excluded, and an app a
	/// news card already names is not repeated as a drop.
	private var _todayDrops: [Entry] {
		let news = Array(_news.prefix(7))
		let needed = max(0, 7 - news.count)
		guard needed > 0 else { return [] }
		let newsTitles = news.map {
			$0.item.title.lowercased().filter { $0.isLetter || $0.isNumber }
		}
		let cutoff = Date.now.addingTimeInterval(-7 * 24 * 3600)
		let futureLimit = Date.now.addingTimeInterval(24 * 3600)
		var seen = Set<String>()
		var out: [Entry] = []
		func take(_ entries: [Entry], freshOnly: Bool) {
			for entry in _visible(entries) where out.count < needed {
				guard entry.date <= futureLimit,
					  !freshOnly || entry.date > cutoff,
					  !entry.normalizedName.isEmpty,
					  entry.normalizedName.count < 3
						  || !newsTitles.contains(where: {
							  $0.contains(entry.normalizedName)
						  }),
					  seen.insert(entry.normalizedName).inserted
				else { continue }
				out.append(entry)
			}
		}
		take(_sections.recent, freshOnly: true)
		take(_sections.recent, freshOnly: false)
		take(_sections.suggested, freshOnly: false)
		take(_sections.gamesToTry, freshOnly: false)
		take(_sections.topAll, freshOnly: false)
		take(_sections.hero, freshOnly: false)
		take(_sections.top10, freshOnly: false)
		take(_sections.top10Games, freshOnly: false)
		return out
	}

	private var _todaySection: some View {
		let news = Array(_news.prefix(7))
		let drops = _todayDrops
		let total = news.count + drops.count
		let newest = news.compactMap { $0.item.date?.date }.max()
		let subtitle: String = {
			var parts = ["\(total) " + String.localized(total == 1 ? "fresh story" : "fresh stories")]
			if let newest {
				parts.append(String.localized("updated")
					+ " " + newest.formatted(.relative(presentation: .named)))
			}
			return parts.joined(separator: " · ")
		}()
		return _shelf(
			HomeSectionID.todayNews.title,
			subtitle: subtitle,
			section: .todayNews
		) {
			VStack(spacing: 14) {
				if let lead = news.first {
					_todayCard(source: lead.source, item: lead.item)
				}
				let compactNews = Array(news.dropFirst())
				if !compactNews.isEmpty || !drops.isEmpty {
					LazyVGrid(
						columns: [GridItem(.flexible(), spacing: 14),
								  GridItem(.flexible(), spacing: 14)],
						alignment: .leading, spacing: 14
					) {
						ForEach(Array(compactNews.enumerated()), id: \.offset) { _, pair in
							_todayCompactCard(source: pair.source, item: pair.item)
						}
						ForEach(drops) { entry in
							_todayDropCard(entry)
						}
					}
				}
			}
		}
	}

	/// Shared Today-card app resolution (memoized): exact
	/// appID, then case-insensitive ID, then the news
	/// title naming the app. Tapping always opens the
	/// app page inside WasmSign, never a browser/store.
	private func _todayLinked(source: ASRepository,
							  item: ASRepository.News)
		-> (app: ASRepository.App?, source: ASRepository, entry: Entry?) {
		let linkKey = "\(item.title)|\((item.appID ?? nil) ?? "")|\(source.name ?? "")|\(_lastBuiltRevision)|\(_entries.count)"
		if let cached = _todayLinkCache.values[linkKey] {
			return (cached.app, cached.entry?.source ?? source, cached.entry)
		}
		// Index once per sections revision (dictionary
		// inserts over the catalog, first copy wins — the
		// same winner the old linear scan picked), then
		// every card resolves in O(1). The old per-card
		// scan ran localizedCaseInsensitiveContains over
		// every catalog entry on the main thread, seven
		// times after every rebuild: a visible Home hang
		// whenever Today scrolled into view.
		let indexKey = "\(_lastBuiltRevision)|\(_entries.count)"
		if _todayLinkCache.indexKey != indexKey {
			var byBundle: [String: Entry] = [:]
			var byName: [String: Entry] = [:]
			byBundle.reserveCapacity(_entries.count)
			byName.reserveCapacity(_entries.count)
			for entry in _entries {
				if let id = entry.app.id?.lowercased(), !id.isEmpty,
				   byBundle[id] == nil {
					byBundle[id] = entry
				}
				if !entry.normalizedName.isEmpty,
				   byName[entry.normalizedName] == nil {
					byName[entry.normalizedName] = entry
				}
			}
			_todayLinkCache.indexKey = indexKey
			_todayLinkCache.byBundle = byBundle
			_todayLinkCache.byName = byName
			_todayLinkCache.values.removeAll()
		}
		var linkedEntry: Entry?
		if let id = (item.appID ?? nil)?.lowercased(), !id.isEmpty {
			linkedEntry = _todayLinkCache.byBundle[id]
		}
		if linkedEntry == nil {
			// Title names the app: longest normalized name
			// contained in the normalized title wins, so
			// "Delta" never steals a "Delta Force" story.
			// Distinct names only, plain substring on
			// precomputed strings — no localized compares.
			let title = item.title.lowercased()
				.filter { $0.isLetter || $0.isNumber }
			var bestLength = 2
			for (name, entry) in _todayLinkCache.byName
			where name.count > bestLength && title.contains(name) {
				bestLength = name.count
				linkedEntry = entry
			}
		}
		// Prefer the news source's own copy when the index
		// landed on the same app from another source.
		let ownApp = linkedEntry.flatMap { entry -> ASRepository.App? in
			guard let target = entry.app.id?.lowercased(), !target.isEmpty,
				  source.apps.count <= 3000 else { return nil }
			return source.apps.first { $0.id?.lowercased() == target }
		}
		if _todayLinkCache.values.count > 64 { _todayLinkCache.values.removeAll() }
		_todayLinkCache.values[linkKey] = (ownApp ?? linkedEntry?.app, linkedEntry)
		return (ownApp ?? linkedEntry?.app,
				linkedEntry?.source ?? source, linkedEntry)
	}

	private func _todayBadge(_ item: ASRepository.News) -> String {
		if item.pinned { return String.localized("PINNED") }
		if let date = item.date?.date,
		   date > Date.now.addingTimeInterval(-24 * 3600) {
			return String.localized("NEW TODAY")
		}
		return String.localized("HAPPENING NOW")
	}

	/// Compact Today card for the 2-column grid under the
	/// lead story: artwork, source + relative date, title,
	/// caption, then the linked app row with GET.
	@ViewBuilder
	private func _todayCompactCard(source: ASRepository,
								   item: ASRepository.News) -> some View {
		let base = Color(red: 0.05, green: 0.12, blue: 0.22)
		let linked = _todayLinked(source: source, item: item)
		let artwork = item.allImageURLs.first
			?? linked.app?.bannerURL
			?? linked.app?.screenshotURLs?.first
		let card = VStack(alignment: .leading, spacing: 0) {
			ZStack(alignment: .topLeading) {
				Color.clear.frame(height: 88).overlay {
					if let artwork {
						LazyImage(url: artwork) { state in
							if let img = state.image { img.resizable().scaledToFill() }
							else { LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing) }
						}.processors([.resize(width: 480)])
					} else {
						LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
					}
				}.clipped()
				Text(verbatim: _todayBadge(item))
					.font(.wasm(size: 10, weight: .bold)).foregroundStyle(.white)
					.padding(.horizontal, 10).padding(.vertical, 5)
					.background(base.opacity(0.92),
						in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 0, bottomTrailingRadius: 12, topTrailingRadius: 0, style: .continuous))
			}
			VStack(alignment: .leading, spacing: 4) {
				Text([(source.name ?? "").uppercased(),
					  item.date?.date.formatted(.relative(presentation: .named)) ?? ""]
					.filter { !$0.isEmpty }.joined(separator: " · "))
					.font(.wasm(size: 10, weight: .bold))
					.foregroundStyle(.white.opacity(0.65)).lineLimit(1)
				Text(item.title)
					.font(.wasm(size: 16, weight: .bold)).foregroundStyle(.white)
					.lineLimit(2).minimumScaleFactor(0.75)
					.fixedSize(horizontal: false, vertical: true)
				if !item.caption.isEmpty {
					Text(item.caption).font(.wasm(size: 12))
						.foregroundStyle(.white.opacity(0.75)).lineLimit(1)
				}
				Spacer(minLength: 6)
				HStack(spacing: 8) {
					HomeAppIcon(url: linked.app?.iconURL ?? source.iconURL, size: 34)
					Text(linked.app?.currentName ?? source.name ?? "")
						.font(.wasm(size: 13, weight: .semibold))
						.foregroundStyle(.white).lineLimit(1)
					Spacer(minLength: 4)
					if let app = linked.app {
						HomeGetButton(app: app, source: linked.source,
									  sourceID: linked.entry?.sourceID,
									  style: .onImage, compact: true)
					}
				}
			}
			.padding(14)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(base)
		}
		.frame(height: 268)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		if let app = linked.app {
			card.background {
				NavigationLink { SourceAppsDetailView(source: linked.source, app: app) } label: { Color.clear }
					.buttonStyle(.plain)
			}
		} else {
			card.background {
				NavigationLink { SourceNewsCardInfoView(new: item) } label: { Color.clear }
					.buttonStyle(.plain)
			}
		}
	}

	/// Fresh-drop filler card: a real newest catalog entry
	/// (last 7 days) in the same compact shape, so Today
	/// stays full and current even when sources post no
	/// news. Artwork is the app's own banner/screenshot.
	private func _todayDropCard(_ entry: Entry) -> some View {
		let base = Color(red: 0.05, green: 0.12, blue: 0.22)
		let artwork = entry.app.bannerURL ?? entry.app.screenshotURLs?.first
		let card = VStack(alignment: .leading, spacing: 0) {
			ZStack(alignment: .topLeading) {
				Color.clear.frame(height: 88).overlay {
					if let artwork {
						LazyImage(url: artwork) { state in
							if let img = state.image { img.resizable().scaledToFill() }
							else { LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing) }
						}.processors([.resize(width: 480)])
					} else {
						LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
					}
				}.clipped()
				Text(verbatim: String.localized("JUST DROPPED"))
					.font(.wasm(size: 10, weight: .bold)).foregroundStyle(.white)
					.padding(.horizontal, 10).padding(.vertical, 5)
					.background(base.opacity(0.92),
						in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 0, bottomTrailingRadius: 12, topTrailingRadius: 0, style: .continuous))
			}
			VStack(alignment: .leading, spacing: 4) {
				Text([(entry.source.name ?? "").uppercased(),
					  entry.dateText ?? ""]
					.filter { !$0.isEmpty }.joined(separator: " · "))
					.font(.wasm(size: 10, weight: .bold))
					.foregroundStyle(.white.opacity(0.65)).lineLimit(1)
				Text(entry.name)
					.font(.wasm(size: 16, weight: .bold)).foregroundStyle(.white)
					.lineLimit(2).minimumScaleFactor(0.75)
					.fixedSize(horizontal: false, vertical: true)
				if !entry.subtitle.isEmpty {
					Text(entry.subtitle).font(.wasm(size: 12))
						.foregroundStyle(.white.opacity(0.75)).lineLimit(1)
				}
				Spacer(minLength: 6)
				HStack(spacing: 8) {
					HomeAppIcon(url: entry.app.iconURL, size: 34)
					Text(entry.version.map { "v\($0)" } ?? "")
						.font(.wasm(size: 13, weight: .semibold))
						.foregroundStyle(.white.opacity(0.85)).lineLimit(1)
					Spacer(minLength: 4)
					_getButton(entry, style: .onImage)
				}
			}
			.padding(14)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(base)
		}
		.frame(height: 268)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		return card.background {
			NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: { Color.clear }
				.buttonStyle(.plain)
		}
	}

	@ViewBuilder
	private func _todayCard(source: ASRepository, item: ASRepository.News) -> some View {
		let base = Color(red: 0.05, green: 0.12, blue: 0.22)
		let linked = _todayLinked(source: source, item: item)
		let linkedApp = linked.app
		let linkedSource = linked.source
		let linkedEntry = linked.entry
		let card = ZStack(alignment: .topLeading) {
			VStack(spacing: 0) {
				ZStack(alignment: .bottomLeading) {
					if let image = item.allImageURLs.first ?? linkedApp?.bannerURL ?? linkedApp?.screenshotURLs?.first {
						Color.clear.frame(height: 220).overlay {
							LazyImage(url: image) { state in
								if let img = state.image { img.resizable().scaledToFill() }
								else { LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing) }
							}.processors([.resize(width: 720)])
						}.clipped()
					} else {
						LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing).frame(height: 220)
					}
					LinearGradient(colors: [.clear, base], startPoint: .center, endPoint: .bottom)
					VStack(alignment: .leading, spacing: 6) {
						Text((source.name ?? "").uppercased())
							.font(.wasm(.caption).weight(.bold)).foregroundStyle(.white.opacity(0.75))
						Text(item.title)
							.font(.wasm(size: 24, weight: .bold)).foregroundStyle(.white).lineLimit(4).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
						if !item.caption.isEmpty {
							Text(item.caption).font(.wasm(.body)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
						}
					}.padding(20)
				}
				HStack(spacing: 14) {
					HomeAppIcon(url: linkedApp?.iconURL ?? source.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 2) {
						Text(linkedApp?.currentName ?? source.name ?? "").font(.wasm(.headline)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
						Text(linkedApp?.subtitle ?? item.date?.date.formatted(.relative(presentation: .named)) ?? "")
							.font(.wasm(.subheadline)).foregroundStyle(.white.opacity(0.85)).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
					}
					Spacer(minLength: 8)
					if let linkedApp {
						HomeGetButton(app: linkedApp, source: linkedSource, sourceID: linkedEntry?.sourceID, style: .onImage)
					}
				}
				.padding(20).background(base)
			}
			Text(verbatim: _todayBadge(item))
				.font(.wasm(.caption).weight(.bold)).foregroundStyle(.white)
				.padding(.horizontal, 14).padding(.vertical, 8)
				.background(base, in: UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 16, topTrailingRadius: 0, style: .continuous))
		}
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
		// Link sits behind the card so the Get pill stays tappable.
		if let linkedApp {
			card.background {
				NavigationLink { SourceAppsDetailView(source: linkedSource, app: linkedApp) } label: { Color.clear }
					.buttonStyle(.plain)
			}
		} else {
			// No matching app in the source: open the news
			// inside WasmSign instead of leaving to a
			// browser/external store link.
			card.background {
				NavigationLink {
					SourceNewsCardInfoView(new: item)
				} label: { Color.clear }
				.buttonStyle(.plain)
			}
		}
	}

	// MARK: - Top 10 rank cards (bttrposter-style)

	/// Horizontal bttrposter-style rich poster cards: big
	/// artwork (or the app's big icon) over the app's own
	/// colour gradient, a big rank, and the complete title
	/// on two lines with meta + GET inside the same card —
	/// never a black/blank poster (see _Top10Poster).
	private var _top10Section: some View {
		_shelf(
			HomeSectionID.top10.title,
			subtitle: .localized("Newest from your sources"),
			section: .top10,
			seeAll: { AnyView(_seeAllPage(title: HomeSectionID.top10.title,
										entries: _top10, ranked: true)) }
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(alignment: .top, spacing: 14) {
					ForEach(Array(_top10.enumerated()), id: \.element.id) { index, entry in
						_top10Card(entry, rank: index + 1)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
			}
			.padding(.horizontal, -20)
		}
	}

	/// Top 10 Games, directly under Top 10 Apps: same
	/// poster/rank/GET cards, the best-rated recent
	/// strict Arcade games (real App Store rating +
	/// recency, ranked in _applyTopChartsIfNeeded).
	private var _top10GamesSection: some View {
		_shelf(
			HomeSectionID.top10Games.title,
			subtitle: .localized("Best rated recent games"),
			section: .top10Games,
			seeAll: { AnyView(_seeAllPage(
				title: HomeSectionID.top10Games.title,
				entries: _top10GamesAll,
				ranked: true)) }
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(alignment: .top, spacing: 14) {
					ForEach(Array(_top10Games.enumerated()), id: \.element.id) { index, entry in
						_top10Card(entry, rank: index + 1)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _top10Card(_ entry: Entry, rank: Int) -> some View {
		let colors = _Top10Poster.gradientColors(for: entry)
		// Approved style: huge outlined rank behind the
		// poster's bottom-leading edge, partly occluded by
		// the poster; the 42pt leading reserve is the gap
		// the number lives in, so posters never touch.
		return ZStack(alignment: .bottomLeading) {
			_OutlinedRank(rank: rank)
				.frame(width: 104, height: 104, alignment: .bottomLeading)
				.offset(x: rank >= 10 ? -34 : -6, y: 6)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
			_top10PosterCard(entry, colors: colors)
				.offset(x: 42)
		}
		.frame(width: 182, height: 252, alignment: .bottomLeading)
		.contextMenu { _rowMenu(entry) }
		.accessibilityElement(children: .contain)
		.accessibilityLabel("\(rank). \(entry.name)")
	}

	private func _top10PosterMeta(_ entry: Entry) -> String {
		let genre = entry.app.category?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let left = (genre?.isEmpty == false) ? genre!.capitalized : "App"
		if entry.date != .distantPast {
			let year = Calendar.current.component(.year, from: entry.date)
			if year >= 2000 { return "\(left) | \(year)" }
		}
		if let version = entry.version, !version.isEmpty {
			return "\(left) | v\(version)"
		}
		return left
	}

	private func _top10PosterCard(_ entry: Entry,
								  colors: [Color]) -> some View {
		// Exact reference poster shape: the card itself
		// is the poster, artwork filled edge-to-edge
		// (see _Top10Poster), category sash flush with
		// the top-centre edge, deep bottom gradient in
		// the app's own colours carrying centred
		// title/meta, then GET. Rank remains
		// outside/behind, separated.
		ZStack(alignment: .bottom) {
			LinearGradient(colors: colors,
						   startPoint: .topLeading,
						   endPoint: .bottomTrailing)
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				_Top10Poster(entry: entry)
			}
			.buttonStyle(PressableStyle(scale: 0.97))
			.frame(width: 140, height: 252)
			// Reference bottom melt: transparent through the
			// artwork, then a deep app-colour/black floor.
			LinearGradient(
				colors: [.clear, colors[1].opacity(0.38),
						 colors[1].opacity(0.92), .black.opacity(0.88)],
				startPoint: .top, endPoint: .bottom)
			.frame(height: 158)
			.frame(maxHeight: .infinity, alignment: .bottom)
			.allowsHitTesting(false)
			VStack(alignment: .center, spacing: 5) {
				NavigationLink {
					SourceAppsDetailView(source: entry.source, app: entry.app)
				} label: {
					VStack(alignment: .center, spacing: 4) {
						HStack(alignment: .center, spacing: 7) {
							HomeAppIcon(url: entry.app.iconURL, size: 28)
								.overlay(RoundedRectangle(cornerRadius: 8,
														  style: .continuous)
									.strokeBorder(.white.opacity(0.38),
												  lineWidth: 0.7))
							Text(entry.name)
								.font(.wasm(
									size: entry.name.count <= 18 ? 17
										: entry.name.count <= 34 ? 14 : 12,
									weight: .bold).italic())
								.foregroundStyle(.white)
								.shadow(color: .black.opacity(0.45),
										radius: 3, y: 1)
								.lineLimit(2).lineSpacing(-2)
								.minimumScaleFactor(0.62)
								.multilineTextAlignment(.center)
								.fixedSize(horizontal: false, vertical: true)
						}
						.frame(maxWidth: .infinity, alignment: .center)
						Text(_top10PosterMeta(entry))
							.font(.wasm(size: 12, weight: .semibold))
							.foregroundStyle(.white.opacity(0.94))
							.lineLimit(1)
							.minimumScaleFactor(0.68)
							.multilineTextAlignment(.center)
							.frame(maxWidth: .infinity, alignment: .center)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				_getButton(entry, style: .onImage)
					.frame(maxWidth: .infinity, alignment: .center)
			}
			.padding(.horizontal, 10)
			.padding(.bottom, 10)
		}
		.frame(width: 140, height: 252)
		.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
			.strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
	}

	// MARK: - Browse Categories (AresSign tiles)

	/// AresSign's Browse Categories shape, copied exactly:
	/// a two-column grid of rounded gradient cards, the
	/// white bold category title bottom-leading, and two
	/// tilted, overlapping, shadowed app icons top-trailing
	/// — the icons are real apps from the user's sources
	/// that match the category, never symbols or stock art.
	/// The named eight (Switch Ports … RPG) lead in
	/// AresSign order/colours, existing source categories
	/// follow; See All shows every tile in the same grid.
	/// Tapping a tile is unchanged: it opens that section's
	/// apps as the ranked See All list.
	private var _categoriesSection: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				Text(_prefs.title(for: .categories).uppercased())
					.font(.wasm(size: 24, weight: .bold))
					.foregroundStyle(_fieldInk)
					.lineLimit(2).lineSpacing(-2)
					.minimumScaleFactor(0.7)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 0)
				NavigationLink {
					_categoriesAllPage
				} label: {
					Text(verbatim: .localized("See All"))
						.font(.wasm(.subheadline).weight(.semibold))
						.foregroundStyle(_seeAllInk)
				}
			}
			.contentShape(Rectangle())
			.contextMenu {
				Button(String.localized("Rename Section"), systemImage: "pencil") {
					_renameText = _prefs.title(for: .categories)
					_renameSection = .categories
				}
				if _prefs.customTitles[.categories] != nil {
					Button(String.localized("Reset Title"), systemImage: "arrow.counterclockwise") {
						_prefs.setCustomTitle("", for: .categories)
					}
				}
				Button(String.localized("Hide Section"), systemImage: "eye.slash") {
					_prefs.setSection(.categories, hidden: true)
				}
			}
			_categoryTileGrid(Array(_browseCategories.prefix(8)))
		}
		.padding(.top, 30)
	}

	/// See All: every category, same AresSign tiles.
	private var _categoriesAllPage: some View {
		ScrollView {
			_categoryTileGrid(_browseCategories)
				.padding(.horizontal, 20)
				.padding(.top, 8)
				.padding(.bottom, _isLandscape ? 104 : 150)
		}
		.navigationTitle(HomeSectionID.categories.title)
		.navigationBarTitleDisplayMode(.large)
	}

	private func _categoryTileGrid(
		_ categories: [BrowseCategory]
	) -> some View {
		LazyVGrid(
			// Landscape uses the width: 4 tile columns
			// (the 8 home categories become two rows)
			// instead of two stretched tiles.
			columns: Array(repeating: GridItem(.flexible(), spacing: 12),
						   count: _isLandscape ? 4 : 2),
			spacing: 12
		) {
			ForEach(categories) { category in
				_categoryTile(category)
			}
		}
	}

	private func _categoryTile(_ category: BrowseCategory) -> some View {
		let entries = _visible(category.entries)
		// Tile icons: the first two distinct real matching
		// apps that actually carry an icon.
		var iconEntries: [Entry] = []
		var seenIcons = Set<String>()
		for entry in entries where entry.app.iconURL != nil {
			guard seenIcons.insert(entry.normalizedName).inserted
			else { continue }
			iconEntries.append(entry)
			if iconEntries.count == 2 { break }
		}
		if iconEntries.isEmpty, let first = entries.first {
			iconEntries = [first]
		}
		return NavigationLink {
			_seeAllPage(title: category.name, entries: entries, ranked: true)
		} label: {
			ZStack {
				LinearGradient(
					colors: [Color(hex: category.colorA),
							 Color(hex: category.colorB)],
					startPoint: .topLeading, endPoint: .bottomTrailing)
				// Soft light pools so the flat gradient reads
				// rich, not printed: one behind the icons,
				// one low-leading under the title.
				Circle()
					.fill(.white.opacity(0.16))
					.frame(width: 120, height: 120)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .topTrailing)
					.offset(x: 34, y: -44)
				Circle()
					.fill(.black.opacity(0.10))
					.frame(width: 110, height: 110)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .bottomLeading)
					.offset(x: -42, y: 52)
				// Two tilted overlapping shadowed icons,
				// top-trailing (AresSign): back icon higher
				// and counter-tilted, front icon lower.
				ZStack {
					if iconEntries.count > 1 {
						_categoryIcon(iconEntries[1], size: 46)
							.rotationEffect(.degrees(-11))
							.offset(x: -38, y: -4)
					}
					if let front = iconEntries.first {
						_categoryIcon(front, size: 54)
							.rotationEffect(.degrees(8))
							.offset(x: 0, y: 8)
					}
				}
				.padding(.top, 12)
				.padding(.trailing, 14)
				.frame(maxWidth: .infinity, maxHeight: .infinity,
					   alignment: .topTrailing)
				.accessibilityHidden(true)
				// White bold title, bottom-leading, complete
				// on up to two lines (long names step down,
				// never truncate).
				Text(category.name)
					.font(.wasm(size: category.name.count <= 16 ? 18 : 16,
								weight: .bold))
					.foregroundStyle(.white)
					.lineLimit(2).lineSpacing(-1)
					.minimumScaleFactor(0.6)
					.fixedSize(horizontal: false, vertical: true)
					.multilineTextAlignment(.leading)
					.shadow(color: .black.opacity(0.22), radius: 4, y: 1)
					.padding(.leading, 14)
					.padding(.bottom, 13)
					.padding(.trailing, 64)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .bottomLeading)
			}
			.frame(height: 112)
			.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
				.strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
			.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		}
		.buttonStyle(PressableStyle(scale: 0.97))
		.accessibilityLabel("\(category.name), \(category.count)")
	}

	/// One real matching app's icon on a category tile,
	/// shadowed like AresSign's; an app with no (or a
	/// failed) icon shows its letter on a white wash, so a
	/// tile never carries a grey placeholder box. Loads
	/// through HomeAppIcon's canonical cached request, so
	/// the tile shares the shelf icon's cache entry instead
	/// of decoding its own size.
	private func _categoryIcon(_ entry: Entry, size: CGFloat) -> some View {
		HomeAppIcon(
			url: entry.app.iconURL, size: size,
			fallbackLetter: String(entry.name.prefix(1)).uppercased())
			.overlay(RoundedRectangle(cornerRadius: size * 0.24,
										  style: .continuous)
				.strokeBorder(.white.opacity(0.55), lineWidth: 0.8))
			.shadow(color: .black.opacity(0.25), radius: 3, y: 2)
	}

	// MARK: - Categories + top apps

	private var _topSection: some View {
		_shelf(
			_category ?? HomeSectionID.topApps.title,
			subtitle: .localized("Newest from your sources"),
			section: .topApps,
			seeAll: { AnyView(_seeAllPage(
				title: _category ?? HomeSectionID.topApps.title,
				entries: _visible(_category.flatMap { _sections.topByCategory[$0] } ?? _sections.topAll),
				ranked: true)) }
		) {
			VStack(alignment: .leading, spacing: 12) {
				if !_categories.isEmpty { _categoriesRow }
				// Instant swap: animating ten lazy rows on every
				// category tap read as lag, not polish.
				_entryList(_topApps, ranked: true)
			}
		}
	}

	private var _categoriesRow: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			LazyHStack(spacing: 10) {
				_chip(title: .localized("All"), count: max(_sections.totalCount, _entries.count), selected: _category == nil) {
					_category = nil
				}
				ForEach(_categories, id: \.name) { category in
					_chip(title: category.name, count: category.count,
						  selected: _category == category.name) {
						_category = _category == category.name ? nil : category.name
					}
				}
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 8)
		}
		.frame(height: 54)
		.padding(.horizontal, -20)
	}

	private func _chip(title: String, count: Int, selected: Bool,
					   action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 6) {
				Text(title).font(.wasm(.subheadline).weight(.semibold))
					.foregroundStyle(_fieldInk)
					.fixedSize(horizontal: true, vertical: false)
				Text("\(count)")
					.font(.wasm(.caption).weight(.bold))
					.foregroundStyle(_showsHero ? Color.white : Color.wasmAction.opacity(selected ? 0.65 : 0.55))
			}
			.padding(.horizontal, 16).frame(minHeight: 40)
			.wasmGlassButton(corner: 15, emphasized: selected,
							tone: _showsHero ? .onDarkSurface : .adaptive, flat: true)
			.foregroundStyle(_fieldInk)
		}
		.buttonStyle(PressableStyle(scale: 0.94))
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	// MARK: - Shared pieces

	/// App Store shelf: hairline, bold title + gray subtitle, See All
	/// on the right. Long-pressing the header hides/edits the section.
	private func _shelf<Content: View>(
		_ title: String,
		subtitle: String?,
		section: HomeSectionID? = nil,
		seeAll: (() -> AnyView)? = nil, // lazy: destination page built only on tap, not every Home render
		@ViewBuilder content: () -> Content
	) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				VStack(alignment: .leading, spacing: 1) {
					let displayTitle = section.map { _prefs.title(for: $0) } ?? title
					// Section titles are never truncated:
					// long ones step down and wrap chicly
					// onto two lines, See All keeps its place.
					Text(displayTitle.uppercased())
						.font(.wasm(size: displayTitle.count <= 22 ? 24 : 20, weight: .bold))
						.foregroundStyle(_fieldInk)
						.lineLimit(2).lineSpacing(-2)
						.minimumScaleFactor(0.6)
						.fixedSize(horizontal: false, vertical: true)
					if let subtitle {
						Text(subtitle).font(.wasm(.footnote)).foregroundStyle(_fieldInkSecondary)
							.lineLimit(2).minimumScaleFactor(0.85)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				if let seeAll {
					NavigationLink {
						seeAll()
					} label: {
						Text(verbatim: .localized("See All"))
							.font(.wasm(.subheadline).weight(.semibold))
							.foregroundStyle(_seeAllInk)
					}
				}
			}
			.contentShape(Rectangle())
			.contextMenu {
				if let section {
					Button(String.localized("Rename Section"), systemImage: "pencil") {
						_renameText = _prefs.title(for: section)
						_renameSection = section
					}
					if _prefs.customTitles[section] != nil {
						Button(String.localized("Reset Title"), systemImage: "arrow.counterclockwise") {
							_prefs.setCustomTitle("", for: section)
						}
					}
					Button(String.localized("Hide Section"), systemImage: "eye.slash") {
						_prefs.setSection(section, hidden: true)
					}
				}
			}
			content()
		}
		.padding(.top, 30)
	}

	@ViewBuilder
	private func _entryList(
		_ entries: [Entry],
		ranked: Bool = false,
		badge: ((Entry) -> String?)? = nil,
		onField: Bool? = nil
	) -> some View {
		// Clean App Store rows: no collection box, hairlines only.
		// onField: white ink on the Home colour field; See
		// All pages pass false (plain page, adaptive ink).
		// Landscape: two row columns side by side so the
		// wide viewport shows twice the entries per screen;
		// portrait keeps the single hairlined list exactly.
		if _isLandscape {
			LazyVGrid(
				columns: [GridItem(.flexible(), spacing: 28, alignment: .topLeading),
						  GridItem(.flexible(), spacing: 28, alignment: .topLeading)],
				alignment: .leading, spacing: 0
			) {
				ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
					_appRow(entry, rank: ranked ? index + 1 : nil, badge: badge?(entry),
							onField: onField ?? _showsHero)
				}
			}
			.padding(.vertical, 2)
		} else {
		LazyVStack(spacing: 0) {
			ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
				_appRow(entry, rank: ranked ? index + 1 : nil, badge: badge?(entry),
						onField: onField ?? _showsHero)
				if index < entries.count - 1 {
					Divider().padding(.leading, ranked ? 104 : 74)
				}
			}
		}
		.padding(.vertical, 2)
		}
	}

	private func _appRow(_ entry: Entry, rank: Int? = nil, badge: String? = nil, onField: Bool = true) -> some View {
		HStack(spacing: 14) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				HStack(spacing: 14) {
					if let rank {
						Text("\(rank)")
							.font(.wasm(.title3).weight(.bold))
							.foregroundStyle(onField ? Color.white : (rank <= 3 ? Color.accentColor : Color.secondary))
							.frame(width: 30)
					}
					HomeAppIcon(url: entry.app.iconURL, size: 60)
					VStack(alignment: .leading, spacing: 3) {
						HStack(spacing: 6) {
							Text(entry.name)
								.font(.wasm(.body).weight(.semibold))
								.foregroundStyle(onField ? Color.white : Color.primary)
								.lineLimit(3).minimumScaleFactor(0.8)
								.fixedSize(horizontal: false, vertical: true)
							if let badge {
								// Never wrap "BETA" onto two lines
								// when the name is long: the badge
								// keeps its full width, the name
								// truncates instead.
								Text(badge)
									.font(.wasm(.caption2).weight(.bold))
									.lineLimit(1)
									.fixedSize(horizontal: true, vertical: false)
									.padding(.horizontal, 6).padding(.vertical, 2)
									.background(.orange.opacity(0.2), in: Capsule())
									.foregroundStyle(onField ? Color.white : Color.orange)
							}
						}
						if !entry.subtitle.isEmpty {
							Text(entry.subtitle)
								.font(.wasm(.footnote))
								.foregroundStyle(onField ? Color.white.opacity(0.85) : Color.secondary)
								.lineLimit(2).minimumScaleFactor(0.85)
								.fixedSize(horizontal: false, vertical: true)
						}
						_metaChips(entry, includeCategory: true, onField: onField)
					}
					// Bounded text column (see _appStoreRow):
					// long version chips truncate inside the
					// row instead of widening it past both
					// screen edges.
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			_getButton(entry, style: onField ? .onField : .standard)
				.fixedSize(horizontal: true, vertical: false)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 11)
		.contextMenu { _rowMenu(entry) }
	}

	/// Version · date · category on one LTR-isolated line so RTL
	/// layout never splits "v9.39.2" or the relative time.
	private func _rowMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if entry.date != .distantPast, let dateText = entry.dateText, !dateText.isEmpty {
			parts.append(dateText)
		}
		if let category = entry.app.category, !category.isEmpty { parts.append(category) }
		return parts.joined(separator: " · ")
	}

	/// Option C chips for Home rows: flat-filled, equatable,
	/// no glass/material/shadow per chip, so shelves and lists
	/// stay smooth on iPhone 12. Category truncates first.
	@ViewBuilder
	private func _metaChips(_ entry: Entry, includeCategory: Bool, onField: Bool? = nil) -> some View {
		HStack(spacing: 5) {
			// No fixedSize: a GitHub version like
			// "vios-v1.1.0-beta.10-build244" as an unbreakable
			// fixed chip widened the whole row past the screen.
			// Version truncates first, then category; the date
			// chip keeps its width.
			if let version = entry.version {
				AppMetaChip(text: "v\(version)", onDark: onField ?? _showsHero).equatable()
					.layoutPriority(-1)
			}
			if entry.date != .distantPast, let dateText = entry.dateText, !dateText.isEmpty {
				AppMetaChip(text: dateText, onDark: onField ?? _showsHero).equatable()
					.fixedSize(horizontal: true, vertical: false)
			}
			if includeCategory, let category = entry.app.category, !category.isEmpty {
				AppMetaChip(text: category, onDark: onField ?? _showsHero).equatable()
					.layoutPriority(-2)
			}
		}
		.environment(\.layoutDirection, .leftToRight)
	}

	private func _getButton(_ entry: Entry, style: HomeGetButton.Style? = nil) -> some View {
		HomeGetButton(
			app: entry.app, source: entry.source, sourceID: entry.sourceID,
			style: style ?? (_showsHero ? .onField : .standard),
			compact: _isLandscape && style == .onImage,
			onHideFromHome: { _prefs.hideApp(appKey: entry.appKey, name: entry.name) },
			onHideSourceFromHome: {
				_prefs.hideSource(sourceKey: entry.sourceKey, name: entry.source.name ?? "")
			}
		)
	}

	@ViewBuilder
	private func _rowMenu(_ entry: Entry) -> some View {
		SourceAppMenu(app: entry.app, repository: entry.source, sourceID: entry.sourceID)
		Divider()
		Button(String.localized("Hide from Home"), systemImage: "eye.slash") {
			_prefs.hideApp(appKey: entry.appKey, name: entry.name)
		}
		Button(String.localized("Hide Source from Home"), systemImage: "eye.slash.circle") {
			_prefs.hideSource(sourceKey: entry.sourceKey, name: entry.source.name ?? "")
		}
	}

	/// See All page for a shelf: the same rows, longer list.
	private func _seeAllPage(title: String, entries: [Entry], ranked: Bool = false) -> some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				// In-page title on two chic lines — the
				// large navigation title truncated long
				// section/source names.
				Text(title.uppercased())
					.font(.wasm(size: title.count <= 22 ? 28 : 23, weight: .bold))
					.lineLimit(3).lineSpacing(-2)
					.minimumScaleFactor(0.6)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.top, 8).padding(.bottom, 6)
				_entryList(entries, ranked: ranked, onField: false)
			}
			.padding(.horizontal, 20)
			.padding(.bottom, _isLandscape ? 104 : 150)
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
	}

	private var _emptyState: some View {
		VStack(spacing: 10) {
			Image(systemName: "square.stack.3d.up.slash")
				.font(.wasm(.largeTitle)).foregroundStyle(_fieldInkSecondary)
			Text(verbatim: .localized("No sources yet")).font(.wasm(.headline))
				.foregroundStyle(_fieldInk)
				.lineLimit(2).minimumScaleFactor(0.85)
				.fixedSize(horizontal: false, vertical: true)
			Text(verbatim: .localized("Add a source and its apps, news and releases will fill this page."))
				.font(.wasm(.subheadline)).foregroundStyle(_fieldInkSecondary)
				.multilineTextAlignment(.center)
			Button(String.localized("Go to Sources")) {
				TabSelectionObserver.shared.selectedTab = .sources
			}
			.buttonStyle(.wasmGlass(emphasized: true))
		}
		.frame(maxWidth: .infinity)
		.padding(28)
		.homeGlass(corner: 24, tone: _showsHero ? .onDarkSurface : .adaptiveSurface)
		.padding(.top, 22)
	}
}

/// Telegram strip content, isolated from HomeView so the
/// model's frequent publishes (chat sync, download progress)
/// never re-render the hero/shelves while scrolling.
private struct HomeTelegramContent: View {
	var onField: Bool = false
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@ObservedObject private var _prefs = HomePreferences.shared
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""

	private var _pinnedIds: [Int64] {
		TelegramFilesModel.parsePinnedIds(_pinnedRaw)
	}

	/// Important channels: pinned first (in pin order), then the
	/// rest by most files, minus channels hidden from Home.
	private var _importantChannels: [TelegramChatSummary] {
		let pinnedIds = _pinnedIds
		let pinnedSet = Set(pinnedIds)
		let byId = Dictionary(_telegram.chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let pinned = pinnedIds.compactMap { byId[$0] }
		let rest = _telegram.chats
			.filter { !pinnedSet.contains($0.id) }
			.sorted { $0.fileCount > $1.fileCount }
		return Array((pinned + rest)
			.filter { !_prefs.hiddenChannels.contains($0.id) }
			.prefix(10))
	}

	var body: some View {
		let channels = _importantChannels
		let pinnedSet = Set(_pinnedIds)
		if channels.isEmpty {
			NavigationLink {
				TelegramFilesView()
			} label: {
				HStack(spacing: 12) {
					Image(systemName: "paperplane.circle.fill")
						.font(.wasm(.largeTitle))
						.foregroundStyle(onField ? Color.white : Color.blue)
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: .localized("IPAs from Telegram")).font(.wasm(.headline))
							.foregroundStyle(onField ? Color.white : Color.primary)
							.lineLimit(2).minimumScaleFactor(0.85)
							.fixedSize(horizontal: false, vertical: true)
						Text(_telegram.isRestoring
							 ? String.localized("Loading channels…")
							 : _telegram.isConnected
							 ? String.localized("Pin channels to see them here")
							 : String.localized("Connect to browse channel files"))
							.font(.wasm(.subheadline))
							.foregroundStyle(onField ? Color.white.opacity(0.85) : Color.secondary)
							.lineLimit(2).minimumScaleFactor(0.85)
							.fixedSize(horizontal: false, vertical: true)
					}
					Spacer()
					Image(systemName: "chevron.right")
						.foregroundStyle(onField ? Color.white.opacity(0.85) : Color.secondary)
				}
				.padding(16)
				.homeGlass(corner: 20, tone: onField ? .onDarkSurface : .adaptiveSurface)
			}
			.buttonStyle(PressableStyle())
		} else {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 14) {
					ForEach(channels) { chat in
						// Straight into the channel, not the list.
						NavigationLink {
							TelegramChatFilesView(chat: chat)
						} label: {
							VStack(spacing: 8) {
								ZStack(alignment: .topTrailing) {
									ChannelAvatar(chat: chat, size: 58)
									if pinnedSet.contains(chat.id) {
										Image(systemName: "pin.fill")
											.font(.wasm(.caption2).weight(.bold))
											.foregroundStyle(.white)
											.padding(4)
											.background(Color.orange, in: Circle())
											.offset(x: 4, y: -4)
									}
								}
								Text(chat.title)
									.font(.wasm(.caption).weight(.semibold))
									.foregroundStyle(onField ? Color.white : Color.primary)
									.lineLimit(2).minimumScaleFactor(0.75)
									.fixedSize(horizontal: false, vertical: true)
									.frame(width: 76, height: 30, alignment: .top)
								Text(String(format: .localized("%d files"), chat.fileCount))
									.font(.wasm(.caption2))
									.foregroundStyle(onField ? Color.white.opacity(0.85) : Color.secondary)
							}
							.padding(12)
							.homeGlass(corner: 20, tone: onField ? .onDarkSurface : .adaptiveSurface)
						}
						.buttonStyle(PressableStyle())
						.contextMenu {
							Button(String.localized("Hide from Home"), systemImage: "eye.slash") {
								_prefs.hideChannel(id: chat.id, title: chat.title)
							}
						}
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
			}
			.padding(.horizontal, -20)
		}
	}
}

// MARK: - Edit Home

/// Reorder/hide Home sections and unhide apps, sources and channels.
struct EditHomeView: View {
	@ObservedObject private var _prefs = HomePreferences.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@Environment(\.dismiss) private var _dismiss
	@State private var _editMode: EditMode = .active

	var body: some View {
		NavigationStack {
			List {
				Section {
					ForEach(_prefs.order) { section in
						Toggle(isOn: Binding(
							get: { !_prefs.isSectionHidden(section) },
							set: { _prefs.setSection(section, hidden: !$0) }
						)) {
							HStack(spacing: 8) {
								Label(section.title, systemImage: section.systemImage)
								if section == .certificates {
									NewTag(setting: "home.certificatesSection")
								}
							}
						}
					}
					.onMove { source, destination in
						_prefs.moveSections(from: source, to: destination)
					}
				} header: {
					Text(verbatim: .localized("Sections"))
				} footer: {
					Text(verbatim: .localized("Drag to reorder. Turn a section off to hide it from Home."))
				}

				if !_prefs.hiddenApps.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenApps).sorted(), id: \.self) { appKey in
							_hiddenRow(title: appKey.split(separator: "|").last.map(String.init) ?? appKey) {
								_prefs.unhideApp(appKey: appKey)
							}
						}
					} header: {
						Text(verbatim: .localized("Hidden Apps"))
					}
				}
				if !_prefs.hiddenSources.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenSources).sorted(), id: \.self) { sourceKey in
							_hiddenRow(title: sourceKey) {
								_prefs.unhideSource(sourceKey: sourceKey)
							}
						}
					} header: {
						Text(verbatim: .localized("Hidden Sources"))
					}
				}
				if !_prefs.hiddenChannels.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenChannels).sorted(), id: \.self) { channelID in
							_hiddenRow(title: _telegram.chats.first { $0.id == channelID }?.title
									   ?? "\(channelID)") {
								_prefs.unhideChannel(id: channelID)
							}
						}
					} header: {
						Text(verbatim: .localized("Hidden Channels"))
					}
				}

				Section {
					Button(String.localized("Reset Home"), systemImage: "arrow.counterclockwise") {
						withAnimation { _prefs.reset() }
					}
					.disabled(_prefs.isDefault)
				}
			}
			.navigationTitle(String.localized("Edit Home"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(String.localized("Done")) { _dismiss() }
						.fontWeight(.semibold)
				}
				ToolbarItem(placement: .topBarLeading) {
					EditButton()
				}
			}
			.environment(\.editMode, $_editMode)
		}
	}

	private func _hiddenRow(title: String, unhide: @escaping () -> Void) -> some View {
		HStack {
			Text(title).lineLimit(1)
			Spacer()
			Button(String.localized("Unhide")) { unhide() }
				.font(.wasm(.subheadline).weight(.semibold))
		}
	}
}

// Isolated so download progress ticks re-render only this strip,
// never the whole Home page.
private struct HomeDownloadingSection: View {
	var onField: Bool = false
	@ObservedObject private var _downloads = DownloadManager.shared
	var body: some View {
		let active = _downloads.downloads.filter { $0.phase != .completed }
		if !active.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
				Divider()
				Text(verbatim: .localized("Downloading")).font(.wasm(.title2).weight(.bold))
					.foregroundStyle(onField ? Color.white : Color.primary)
				ForEach(active) { d in
					Button { TabSelectionObserver.shared.selectedTab = .downloads } label: {
						HStack(spacing: 12) {
							Image(systemName: "arrow.down.circle.fill").font(.wasm(.title))
								.foregroundStyle(onField ? Color.white : Color.accentColor)
							VStack(alignment: .leading, spacing: 4) {
								Text(d.fileName).font(.wasm(.headline))
									.foregroundStyle(onField ? Color.white : Color.primary)
									.lineLimit(2).minimumScaleFactor(0.8)
									.fixedSize(horizontal: false, vertical: true)
								ProgressView(value: d.phaseProgress)
									.tint(onField ? Color.white : Color.accentColor)
							}
							Text("\(Int(d.phaseProgress * 100))%").font(.wasm(.subheadline).weight(.bold))
								.foregroundStyle(onField ? Color.white : Color.accentColor)
						}.padding(14)
						.homeGlass(corner: 20, tone: onField ? .onDarkSurface : .adaptiveSurface)
					}.buttonStyle(PressableStyle())
				}
			}
			.padding(.top, 22)
		}
	}
}

// MARK: - Profile picture (avatar button, Settings header, editor)

/// Storage for the user's profile picture. The image itself lives as
/// a file in Documents; UserDefaults only keeps where it came from:
/// `wasm.profileImagePath` (file name in Documents — the container
/// path itself can change, the name can't) and `wasm.profileImageURL`
/// (the external link it was downloaded from, when there is one).
/// Every save writes a fresh file name so `@AppStorage` observers
/// always see a change and repaint the avatar.
enum WasmProfileStore {
	static let pathKey = "wasm.profileImagePath"
	static let urlKey = "wasm.profileImageURL"
	static let nameKey = "wasm.profileName"

	/// The user's chosen profile name, trimmed; empty when unset.
	static var displayName: String {
		(UserDefaults.standard.string(forKey: nameKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// Up to two initials for the avatar placeholder.
	static func initials(for name: String) -> String {
		name.split(separator: " ").prefix(2)
			.compactMap { $0.first }.map(String.init).joined().uppercased()
	}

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

	/// Center-crops to a square, caps at 512px and stores as JPEG.
	/// `sourceURL` is remembered for link imports, cleared for Photos.
	@discardableResult
	static func save(_ image: UIImage, sourceURL: String? = nil) -> Bool {
		guard let data = _squareJPEG(image) else { return false }
		let name = "wasm-profile-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
		let file = URL.documentsDirectory.appendingPathComponent(name)
		guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
		let defaults = UserDefaults.standard
		if let old = defaults.string(forKey: pathKey), !old.isEmpty, old != name {
			try? FileManager.default.removeItem(
				at: URL.documentsDirectory.appendingPathComponent((old as NSString).lastPathComponent))
		}
		defaults.set(name, forKey: pathKey)
		defaults.set(sourceURL ?? "", forKey: urlKey)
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
	}

	/// Downloads an external image link (not saved yet — the editor
	/// lets the user crop/adjust it first). Only http(s),
	/// size-capped, must really decode as an image.
	static func fetchImage(from link: String) async -> UIImage? {
		let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed),
			  ["http", "https"].contains(url.scheme?.lowercased() ?? "")
		else { return nil }
		guard let (data, response) = try? await URLSession.shared.data(from: url),
			  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
			  data.count <= 15 * 1024 * 1024,
			  let image = UIImage(data: data)
		else { return nil }
		return image
	}

	/// Downloads an external image link and caches it as the profile
	/// picture (used to cache a previously saved link on launch).
	static func download(from link: String) async -> Bool {
		guard let image = await fetchImage(from: link) else { return false }
		let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
		// Render/encode/write off main, like the background store.
		return await Task.detached(priority: .userInitiated) {
			save(image, sourceURL: trimmed)
		}.value
	}

	private static func _squareJPEG(_ image: UIImage) -> Data? {
		let side = min(image.size.width, image.size.height)
		guard side > 0 else { return nil }
		let target = min(side, 512)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		let rendered = UIGraphicsImageRenderer(
			size: CGSize(width: target, height: target), format: format
		).image { _ in
			let scale = target / side
			let size = CGSize(width: image.size.width * scale,
							  height: image.size.height * scale)
			image.draw(in: CGRect(x: (target - size.width) / 2,
								  y: (target - size.height) / 2,
								  width: size.width, height: size.height))
		}
		return rendered.jpegData(compressionQuality: 0.85)
	}
}

/// The circular avatar itself, App Store style: the user's picture
/// when set, a gradient person glyph otherwise. Observes the stored
/// path/URL so it repaints the moment the picture changes anywhere.
struct WasmProfileAvatarView: View {
	var size: CGFloat = 42
	@AppStorage(WasmProfileStore.pathKey) private var _path = ""
	@AppStorage(WasmProfileStore.urlKey) private var _url = ""
	@AppStorage(WasmProfileStore.nameKey) private var _name = ""
	@State private var _image: UIImage?

	var body: some View {
		ZStack {
			if let _image {
				Image(uiImage: _image).resizable().scaledToFill()
			} else if let url = URL(string: _url), !_url.isEmpty {
				// Link set but file not cached yet: show it live while
				// the task below downloads it into Documents.
				AsyncImage(url: url) { phase in
					if let image = phase.image {
						image.resizable().scaledToFill()
					} else {
						_placeholder
					}
				}
			} else {
				_placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(Circle())
		.overlay(Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 0.7))
		.shadow(color: .black.opacity(0.14), radius: 6, y: 3)
		.task(id: _path + "|" + _url) {
			_image = WasmProfileStore.loadImage(path: _path)
			if _image == nil, !_url.isEmpty {
				// Cache the external link locally for next time.
				if await WasmProfileStore.download(from: _url) {
					_image = WasmProfileStore.loadImage(
						path: UserDefaults.standard.string(forKey: WasmProfileStore.pathKey) ?? "")
				}
			}
		}
	}

	private var _placeholder: some View {
		ZStack {
			LinearGradient(colors: [Color(red: 0.05, green: 0.65, blue: 0.6),
									Color(red: 0.25, green: 0.35, blue: 0.9)],
						   startPoint: .topLeading, endPoint: .bottomTrailing)
			if WasmProfileStore.initials(for: _name).isEmpty {
				Image(systemName: "person.fill")
					.font(.wasm(size: size * 0.5, weight: .medium))
					.foregroundStyle(.white.opacity(0.95))
					.offset(y: size * 0.06)
			} else {
				Text(verbatim: WasmProfileStore.initials(for: _name))
					.font(.wasm(size: size * 0.38, weight: .semibold))
					.foregroundStyle(.white.opacity(0.95))
			}
		}
	}
}

/// Change the profile picture: from Photos, or from an external
/// image link (downloaded and cached). Shown from the Home avatar's
/// long-press menu, the Settings profile header and the sheet
/// Settings header picture.
struct WasmProfileEditorView: View {
	@Environment(\.dismiss) private var _dismiss
	@AppStorage(WasmProfileStore.pathKey) private var _path = ""
	@AppStorage(WasmProfileStore.urlKey) private var _url = ""
	@AppStorage(WasmProfileStore.nameKey) private var _name = ""
	@State private var _pickerItem: PhotosPickerItem?
	@State private var _showPicker = false
	@State private var _link = ""
	@State private var _isDownloading = false
	@State private var _showError = false
	/// Picked/downloaded image waiting in the crop editor; nothing
	/// is saved until the user confirms the crop there.
	@State private var _cropImage: UIImage?
	@State private var _cropSourceURL: String?

	var body: some View {
		NavigationStack {
			List {
				Section {
					VStack(spacing: 12) {
						WasmProfileAvatarView(size: 104)
						if !_url.isEmpty {
							Text(_url)
								.font(.wasm(.caption)).foregroundStyle(.secondary)
								.lineLimit(1).truncationMode(.middle)
						}
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 10)
					.listRowBackground(Color.clear)
				}

				Section {
					HStack(spacing: 10) {
						Image(systemName: "person.text.rectangle").foregroundStyle(.secondary)
						TextField(String.localized("Profile Name"), text: $_name)
							.textContentType(.name)
							.autocorrectionDisabled()
							.submitLabel(.done)
							.onSubmit { _name = WasmProfileStore.displayName }
					}
				} header: {
					Text(verbatim: .localized("Profile Name"))
				} footer: {
					Text(verbatim: .localized("Shown with your profile picture in Settings and on Home."))
				}

				Section {
					Button {
						_showPicker = true
					} label: {
						Label(String.localized("Choose from Photos"), systemImage: "photo.on.rectangle")
					}
				} footer: {
					Text(verbatim: .localized("Your picture is stored on this device and shown next to the notifications bell on Home."))
				}

				Section {
					HStack(spacing: 10) {
						Image(systemName: "link").foregroundStyle(.secondary)
						TextField(String.localized("Paste image link"), text: $_link)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
							.keyboardType(.URL)
							.submitLabel(.done)
							.onSubmit { _useLink() }
					}
					Button {
						_useLink()
					} label: {
						HStack {
							Label(String.localized("Use Image Link"), systemImage: "arrow.down.circle")
							if _isDownloading {
								Spacer()
								ProgressView()
							}
						}
					}
					.disabled(_link.trimmingCharacters(in: .whitespaces).isEmpty || _isDownloading)
				} header: {
					Text(verbatim: .localized("Image Link"))
				} footer: {
					Text(verbatim: .localized("The image is downloaded once and cached on this device."))
				}

				if WasmProfileStore.hasImage {
					Section {
						Button(role: .destructive) {
							WasmProfileStore.remove()
							_link = ""
							TelegramHaptics.success()
						} label: {
							Label(String.localized("Remove Profile Picture"), systemImage: "trash")
						}
					}
				}
			}
			.navigationTitle(String.localized("Profile"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(String.localized("Done")) { _dismiss() }
						.fontWeight(.semibold)
				}
			}
			.photosPicker(isPresented: $_showPicker, selection: $_pickerItem, matching: .images)
			.sheet(isPresented: Binding(
				get: { _cropImage != nil },
				set: { if !$0 { _cropImage = nil; _cropSourceURL = nil } }
			)) {
				if let image = _cropImage {
					WasmProfileCropView(image: image) { cropped in
						if WasmProfileStore.save(cropped, sourceURL: _cropSourceURL) {
							_link = ""
							TelegramHaptics.success()
						} else {
							_showError = true
						}
						_cropImage = nil
						_cropSourceURL = nil
					}
				}
			}
			.onChange(of: _pickerItem) { item in
				guard let item else { return }
				Task {
					if let data = try? await item.loadTransferable(type: Data.self),
					   let image = UIImage(data: data) {
						_cropSourceURL = nil
						_cropImage = image
					} else {
						_showError = true
					}
					_pickerItem = nil
				}
			}
			.alert(String.localized("Couldn't load that image"), isPresented: $_showError) {
				Button(String.localized("OK"), role: .cancel) {}
			} message: {
				Text(verbatim: .localized("Check the link points straight to an image and try again."))
			}
		}
		.presentationDetents([.medium, .large])
	}

	private func _useLink() {
		let link = _link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !link.isEmpty, !_isDownloading else { return }
		_isDownloading = true
		Task {
			let image = await WasmProfileStore.fetchImage(from: link)
			_isDownloading = false
			if let image {
				_cropSourceURL = link
				_cropImage = image
			} else {
				_showError = true
			}
		}
	}
}


/// Crop/adjust step shown right after picking a profile picture
/// (Photos or image link): drag to position, pinch or slider to
/// zoom, rotate in 90° steps, reset — inside a circular guide
/// matching how the avatar is displayed. Confirming renders the
/// visible square at 512px and hands it back for saving; Cancel
/// saves nothing.
struct WasmProfileCropView: View {
	let image: UIImage
	let onConfirm: (UIImage) -> Void
	@Environment(\.dismiss) private var _dismiss
	@State private var _working: UIImage
	@State private var _zoom: CGFloat = 1
	@State private var _offset: CGSize = .zero
	@GestureState private var _drag: CGSize = .zero
	@GestureState private var _pinch: CGFloat = 1
	@State private var _side: CGFloat = 320

	init(image: UIImage, onConfirm: @escaping (UIImage) -> Void) {
		self.image = image
		self.onConfirm = onConfirm
		__working = State(initialValue: image)
	}

	var body: some View {
		NavigationStack {
			VStack(spacing: 22) {
				GeometryReader { geo in
					let side = min(geo.size.width, geo.size.height)
					_cropArea(side: side)
						.onAppear { _side = side }
						.onChange(of: side) { _side = $0 }
						.frame(width: side, height: side)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
				.aspectRatio(1, contentMode: .fit)
				.padding(.horizontal, 24)

				Text(verbatim: .localized("Drag to position, pinch to zoom"))
					.font(.wasm(.footnote))
					.foregroundStyle(.secondary)

				HStack(spacing: 14) {
					Image(systemName: "minus.magnifyingglass")
						.foregroundStyle(.secondary)
					Slider(value: $_zoom, in: 1...4)
						.onChange(of: _zoom) { _ in _offset = _clamped(_offset) }
					Image(systemName: "plus.magnifyingglass")
						.foregroundStyle(.secondary)
				}
				.padding(.horizontal, 28)

				HStack(spacing: 12) {
					Button {
						_working = _rotated(_working)
						_offset = .zero
					} label: {
						Label(String.localized("Rotate"), systemImage: "rotate.right")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)

					Button {
						_working = image
						_zoom = 1
						_offset = .zero
					} label: {
						Label(String.localized("Reset"), systemImage: "arrow.counterclockwise")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
				}
				.padding(.horizontal, 24)

				Spacer(minLength: 0)
			}
			.padding(.top, 20)
			.navigationTitle(String.localized("Adjust Photo"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(String.localized("Use Photo")) {
						onConfirm(_rendered())
						_dismiss()
					}
					.fontWeight(.semibold)
				}
			}
		}
		.presentationDetents([.large])
	}

	// MARK: Crop area

	private func _cropArea(side: CGFloat) -> some View {
		let display = _displaySize(side: side, zoom: _zoom * _pinch)
		let liveOffset = CGSize(width: _offset.width + _drag.width,
								height: _offset.height + _drag.height)
		return ZStack {
			Color.black.opacity(0.85)
			Image(uiImage: _working)
				.resizable()
				.frame(width: display.width, height: display.height)
				.offset(liveOffset)
			// Dim everything outside the circular avatar guide.
			Rectangle()
				.fill(.black.opacity(0.45))
				.mask {
					ZStack {
						Rectangle().fill(.white)
						Circle().fill(.black)
							.frame(width: side, height: side)
					}
					.compositingGroup()
					.luminanceToAlpha()
				}
				.allowsHitTesting(false)
			Circle()
				.strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
				.allowsHitTesting(false)
		}
		.frame(width: side, height: side)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		.contentShape(Rectangle())
		.gesture(
			DragGesture()
				.updating($_drag) { value, state, _ in state = value.translation }
				.onEnded { value in
					_offset = _clamped(CGSize(
						width: _offset.width + value.translation.width,
						height: _offset.height + value.translation.height),
						side: side)
				}
		)
		.simultaneousGesture(
			MagnificationGesture()
				.updating($_pinch) { value, state, _ in state = value }
				.onEnded { value in
					_zoom = min(max(_zoom * value, 1), 4)
					_offset = _clamped(_offset, side: side)
				}
		)
		.accessibilityLabel(String.localized("Adjust Photo"))
	}

	/// Image size on screen at a given zoom: zoom 1 exactly fills
	/// the square guide (aspect-fill), higher zooms crop tighter.
	private func _displaySize(side: CGFloat, zoom: CGFloat) -> CGSize {
		let base = side / max(min(_working.size.width, _working.size.height), 1)
		return CGSize(width: _working.size.width * base * zoom,
					  height: _working.size.height * base * zoom)
	}

	/// Keeps the guide covered: the image edge never enters it.
	private func _clamped(_ offset: CGSize, side: CGFloat? = nil) -> CGSize {
		let side = side ?? _side
		let display = _displaySize(side: side, zoom: _zoom)
		let maxX = max((display.width - side) / 2, 0)
		let maxY = max((display.height - side) / 2, 0)
		return CGSize(width: min(max(offset.width, -maxX), maxX),
					  height: min(max(offset.height, -maxY), maxY))
	}

	// MARK: Rendering

	/// Renders exactly what the guide shows, at 512×512.
	private func _rendered() -> UIImage {
		let side = _side
		let target: CGFloat = 512
		let display = _displaySize(side: side, zoom: _zoom)
		let offset = _clamped(_offset, side: side)
		let scale = target / side
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		return UIGraphicsImageRenderer(
			size: CGSize(width: target, height: target), format: format
		).image { _ in
			let size = CGSize(width: display.width * scale,
							  height: display.height * scale)
			_working.draw(in: CGRect(
				x: (target - size.width) / 2 + offset.width * scale,
				y: (target - size.height) / 2 + offset.height * scale,
				width: size.width, height: size.height))
		}
	}

	private func _rotated(_ source: UIImage) -> UIImage {
		let size = CGSize(width: source.size.height, height: source.size.width)
		let format = UIGraphicsImageRendererFormat()
		format.scale = source.scale
		return UIGraphicsImageRenderer(size: size, format: format).image { context in
			let cg = context.cgContext
			cg.translateBy(x: size.width / 2, y: size.height / 2)
			cg.rotate(by: .pi / 2)
			source.draw(in: CGRect(x: -source.size.width / 2,
								   y: -source.size.height / 2,
								   width: source.size.width,
								   height: source.size.height))
		}
	}
}


/// Every hero poster — game or app, Card or Full
/// Screen, live or restored snapshot — IS the hero:
/// the artwork itself fills the card / screen
/// edge-to-edge in the Poster+ shape. No poster
/// floating inside the card, no blurred backdrop,
/// no colour void, no border inset. Aspect-fill
/// with the least crop the shape allows: a taller
/// picture anchors to the top (its title art stays),
/// a wider one centres; and the load walk prefers
/// the candidate whose aspect is closest to the
/// hero, so the crop itself is minimal. Decode is
/// capped high (2560px, see _HeroArtworkImage) and
/// the walk prefers candidates that cover the hero
/// at native pixels, so the fill stays sharp at
/// @3x in both styles and both orientations. The
/// deep Poster+ bottom melt carries
/// title/description/GET/dots.
private struct _HeroPosterFillImage: View {
	let image: UIImage
	let pageWidth: CGFloat
	let height: CGFloat
	var fullScreen: Bool = false
	var landscape: Bool = false

	var body: some View {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		let imageAspect = nativeH > 0 ? nativeW / nativeH : 1
		let heroAspect = height > 0 ? pageWidth / height : 1
		// Taller than the hero: fill crops top/bottom —
		// anchor top so poster title art survives.
		// Wider: fill crops the sides — centre the
		// subject. Either way the picture itself is
		// the whole card/screen, edge to edge.
		let alignment: Alignment = imageAspect < heroAspect ? .top : .center
		return ZStack {
			Image(uiImage: image).resizable()
				.interpolation(.high)
				.scaledToFill()
				.frame(width: pageWidth, height: height,
					   alignment: alignment)
				.clipped()
			// Poster+ bottom melt: clear through the
			// artwork, deepening to near-black where
			// the headline block and dots sit.
			LinearGradient(
				stops: [
					.init(color: .clear, location: 0.38),
					.init(color: .black.opacity(0.45), location: 0.68),
					.init(color: .black.opacity(0.88), location: 1),
				],
				startPoint: .top, endPoint: .bottom)
			.frame(width: pageWidth, height: height)
		}
		.frame(width: pageWidth, height: height)
		.clipped()
		.allowsHitTesting(false)
	}
}

/// Full Artwork picture for EVERY hero page — game or
/// app, Card or Full Screen: the real artwork whole
/// and sharp in the Poster+ shape (see
/// _HeroPosterFillImage), with one cheap opacity
/// crossfade when it lands.
///
/// Quality walk: candidates are tried best-first, but
/// a candidate that cannot FILL the hero at native
/// pixels (it would have to upscale = pixelate), or
/// whose aspect is far from the hero's (filling
/// would crop most of it away — a landscape banner
/// in the tall card), does not end the walk — it
/// shows as the placeholder while later candidates,
/// the App Store banner and App Store screenshots
/// get their chance, and only a sharper, closer-
/// aspect picture replaces it. App Store thumbnail
/// URLs are upgraded to original resolution first
/// (original kept as fallback).
///
/// The shape check is the artwork fix: sources routinely
/// list the app icon as a "screenshot" (sometimes the
/// icon URL itself — filtered earlier — sometimes the
/// same square image hosted elsewhere). Filling the hero
/// with it gave a giant icon over a huge void. A square
/// decode is therefore treated as the icon: shown as a
/// tile on the tint field while the next candidate is
/// tried, and kept as the tile if no real artwork
/// exists. Real screenshots are portrait (~0.46) and
/// header banners landscape, so the square band does
/// not catch them.
private struct _HeroArtworkImage: View {
	let candidates: [URL]
	let iconURL: URL?
	var name: String = ""
	var bundleID: String?
	let pageWidth: CGFloat
	let height: CGFloat
	var fullScreen: Bool = false
	var landscape: Bool = false

	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@State private var _image: UIImage?
	@State private var _isIconLike = false
	/// Which candidate set the stored image belongs to:
	/// identity reuse must never show the previous app's
	/// artwork/banner while the new one loads.
	@State private var _imageKey: String?
	private var _key: String {
		candidates.map(\.absoluteString).joined(separator: "|")
			+ "#" + (iconURL?.absoluteString ?? "")
			+ "#" + (bundleID ?? "")
	}

	/// Square-ish decode = icon/logo, not artwork.
	static func isIconLike(_ image: UIImage) -> Bool {
		let size = image.size
		guard size.width > 0, size.height > 0 else { return false }
		let aspect = size.width / size.height
		return aspect > 0.8 && aspect < 1.25
	}

	var body: some View {
		Group {
			if let _image, _imageKey == _key {
				if _isIconLike {
					_HeroIconTileImage(image: _image,
									   pageWidth: pageWidth, height: height,
									   fullScreen: fullScreen,
									   landscape: landscape)
						.transition(.opacity)
				} else {
					_HeroPosterFillImage(image: _image,
										 pageWidth: pageWidth,
										 height: height,
										 fullScreen: fullScreen,
										 landscape: landscape)
						.transition(.opacity)
				}
			} else {
				// NEVER an empty gradient: while artwork
				// loads — and forever if every candidate
				// and the icon fail/are absent — the big
				// letter tile holds the hero, exactly
				// like Icons mode's last resort.
				_HeroLetterTile(name: name,
								pageWidth: pageWidth, height: height,
								fullScreen: fullScreen,
								landscape: landscape)
			}
		}
		.frame(width: pageWidth, height: height)
		.clipped()
		.allowsHitTesting(false)
		.animation(_reduceMotion ? nil : .easeOut(duration: 0.25),
				   value: _image != nil && _imageKey == _key)
		.task(id: _key) { await _load() }
	}

	/// One image with a hard deadline. The pipeline's
	/// request timeout is 30s and candidates were tried
	/// serially, so one dead/slow banner URL held the
	/// hero on its letter/icon tile for half a minute
	/// (x several candidates) while real artwork sat
	/// later in the queue — Arcade games, whose sources
	/// ship the flakiest artwork URLs, hit this hardest.
	/// 5s is ample for a cached/CDN image; past it the
	/// next candidate (then App Store screenshots) wins.
	private func _loadImage(_ url: URL, width: CGFloat) async -> UIImage? {
		await withTaskGroup(of: UIImage?.self) { group in
			group.addTask {
				try? await ImagePipeline.shared.image(
					for: ImageRequest(url: url,
									  processors: [.resize(width: width)]))
			}
			group.addTask {
				try? await Task.sleep(nanoseconds: 5_000_000_000)
				return nil
			}
			let first = await group.next() ?? nil
			group.cancelAll()
			return first
		}
	}

	/// Native pixel area — the sharpness currency when
	/// several candidates decode.
	private func _pixelArea(_ image: UIImage) -> CGFloat {
		CGFloat(image.cgImage?.width ?? Int(image.size.width))
			* CGFloat(image.cgImage?.height ?? Int(image.size.height))
	}

	/// True when the image FILLS this hero at native
	/// pixels — aspect-fill needs no upscale, so it
	/// cannot pixelate. Fill scale is the MAX of the
	/// two axes (the binding one), not the min the
	/// old whole-artwork fit used. A small original
	/// (a 392px thumbnail that refused its high-res
	/// variant, a tiny source banner) fails this and
	/// the walk keeps looking for sharper.
	private func _isSharpEnough(_ image: UIImage) -> Bool {
		_fillScale(image) <= 1.02
	}

	/// Upscale factor aspect-fill would need (>1 =
	/// pixelation); 0 for a degenerate image.
	private func _fillScale(_ image: UIImage) -> CGFloat {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		guard nativeW > 0, nativeH > 0 else { return 0 }
		let scale = max(UIScreen.main.scale, 1)
		return max(pageWidth * scale / nativeW,
				   height * scale / nativeH)
	}

	/// Fraction of the picture still visible after
	/// aspect-fill crops it to the hero shape: 1 when
	/// the aspects match, ~0.37 for a 16:9 banner in
	/// the tall portrait card. The walk prefers the
	/// candidate that loses the least to the crop.
	private func _visibleFraction(_ image: UIImage) -> CGFloat {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		guard nativeW > 0, nativeH > 0, height > 0 else { return 0 }
		let imageAspect = nativeW / nativeH
		let heroAspect = pageWidth / height
		return min(imageAspect, heroAspect)
			/ max(imageAspect, heroAspect)
	}

	/// One score for "sharp fill, minimal crop":
	/// visible fraction, discounted when filling
	/// would upscale. Higher wins; the walk stops
	/// early only on a sharp picture that keeps most
	/// of itself (see _load).
	private func _fillScore(_ image: UIImage) -> CGFloat {
		let fill = _fillScale(image)
		guard fill > 0 else { return 0 }
		return _visibleFraction(image)
			* (0.5 + 0.5 * min(1, 1 / fill))
	}

	private func _load() async {
		// Every hero poster decodes at 2560px wide —
		// game or app, Card or Full Screen: it covers
		// the landscape Full Screen width at @3x
		// (~2532px) and a portrait App Store screenshot
		// (1242-1290px native) is never downscaled.
		// Resize only downsamples — originals smaller
		// than the cap pass through untouched; the
		// walk below then prefers a candidate that
		// fills at native pixels over upscaling one.
		// (The old 1200px non-Arcade cap upscaled ~2x
		// in landscape Full Screen: visibly pixelated.)
		// Icon tile decodes at 560px (140pt at 4x).
		let artworkWidth: CGFloat = 2560
		var queue: [(url: URL, width: CGFloat)] =
			candidates.map { ($0, artworkWidth) }
		if let iconURL, !candidates.contains(iconURL) {
			queue.append((iconURL, 560))
		}
		// Best artwork shown so far this walk, by
		// fill score (sharp + minimal crop). A sharp
		// picture that keeps most of itself ends the
		// walk; a small or far-aspect one (landscape
		// banner in the tall card) is only a
		// placeholder until a closer, sharper one
		// lands — never replaced by a worse score.
		var bestArea: CGFloat = 0
		var bestScore: CGFloat = 0
		var bestSharp = false
		if let current = _image, _imageKey == _key, !_isIconLike {
			bestArea = _pixelArea(current)
			bestScore = _fillScore(current)
			bestSharp = _isSharpEnough(current)
			if bestSharp, _visibleFraction(current) >= 0.62 { return }
		}
		func consider(_ image: UIImage) -> Bool {
			// Returns true when the walk can stop.
			let score = _fillScore(image)
			guard score > bestScore + 0.02 else { return false }
			_image = image
			_isIconLike = false
			_imageKey = _key
			bestArea = _pixelArea(image)
			bestScore = score
			bestSharp = _isSharpEnough(image)
			return bestSharp && _visibleFraction(image) >= 0.62
		}
		for item in queue {
			guard let image = await _loadImage(item.url,
											   width: item.width)
			else { continue }
			guard !Task.isCancelled else { return }
			if Self.isIconLike(image) {
				// Icon in disguise: tile for now (only
				// when no artwork placeholder is up),
				// keep walking — a later candidate may
				// be real artwork.
				if bestArea == 0,
				   _image == nil || _imageKey != _key {
					_image = image
					_isIconLike = true
					_imageKey = _key
				}
				continue
			}
			if consider(image) { return }
		}
		guard let bundleID, !bundleID.isEmpty else { return }
		// Banner: if no banner was cached/known when
		// the queue was built, resolve the App Store
		// banner now and let it compete on fill score
		// like everything else — in landscape it is
		// the designed hero picture and wins; in the
		// tall portrait card its crop loses to a
		// portrait screenshot already up.
		if AppStoreHelper.cachedBannerURL(for: bundleID) == nil,
		   let banner = await AppStoreHelper.bannerURL(for: bundleID) {
			for variant in AppStoreHelper.highResolutionVariants(banner)
			where !queue.contains(where: { $0.url == variant }) {
				guard !Task.isCancelled else { return }
				if let image = await _loadImage(variant,
												width: artworkWidth),
				   !Self.isIconLike(image), consider(image) {
					return
				}
			}
		}
		// Still no sharp artwork: the real App Store
		// screenshots (cached 7 days by AppStoreHelper,
		// upgraded to original resolution) become the
		// hero picture — sources routinely ship none,
		// or only small ones.
		if !bestSharp {
			// Metadata screenshots first: Top 10 Games
			// ranking already batch-caches them for Arcade
			// games, so this is usually a cache hit, not a
			// second lookup round-trip.
			var shots = await AppMetadataLookup.metadata(for: bundleID)
				.screenshotURLs ?? []
			if shots.isEmpty {
				shots = await AppStoreHelper.screenshots(for: bundleID)
			}
			for shot in shots.prefix(3) {
				for variant in AppStoreHelper.highResolutionVariants(shot)
				where !queue.contains(where: { $0.url == variant }) {
					guard !Task.isCancelled else { return }
					if let image = await _loadImage(variant,
													width: artworkWidth),
					   !Self.isIconLike(image), consider(image) {
						return
					}
				}
			}
		}
		// Every candidate and the source icon failed (or
		// none existed): the real App Store icon for the
		// bundle ID becomes the tile before the letter
		// tile has to carry the page alone.
		if bestArea == 0, _image == nil || _imageKey != _key,
		   let artwork = await AppMetadataLookup.metadata(for: bundleID).artworkURL,
		   !queue.contains(where: { $0.url == artwork }) {
			let request = ImageRequest(url: artwork, processors: [.resize(width: 560)])
			if let image = try? await ImagePipeline.shared.image(for: request),
			   !Task.isCancelled {
				_image = image
				_isIconLike = true
				_imageKey = _key
			}
		}
	}
}

/// Icons style only: the app icon as a tile on a
/// harmonious field of its own colours, centred in the
/// zone above the title block. Source icon first; if the
/// source ships none (or it fails to load), the real App
/// Store icon for the bundle ID; a letter tile is the last
/// resort. The icon is never enlarged into artwork — that
/// is what Full Artwork's real screenshot is for.
private struct _HeroIcon: View {
	let entry: HomeView.Entry
	let pageWidth: CGFloat
	let height: CGFloat
	var fullScreen: Bool = false
	var landscape: Bool = false
	@State private var _image: UIImage?
	@State private var _failed = false
	/// Owner of the stored icon (entry + icon URL):
	/// identity reuse never shows the previous app's icon.
	@State private var _imageKey: String?
	private var _key: String {
		entry.id + "#" + (entry.app.iconURL?.absoluteString ?? "")
	}

	var body: some View {
		Group {
			if let _image, _imageKey == _key {
				_HeroIconTileImage(image: _image,
								   pageWidth: pageWidth, height: height,
								   fullScreen: fullScreen,
								   landscape: landscape)
					.transition(.opacity)
			} else {
				_HeroLetterTile(name: entry.name,
								pageWidth: pageWidth, height: height,
								fullScreen: fullScreen,
								landscape: landscape)
			}
		}
		.animation(.easeOut(duration: 0.35),
				   value: _image != nil && _imageKey == _key)
		.task(id: _key) { await _load() }
	}

	private func _load() async {
		var urls: [URL] = []
		if let icon = entry.app.iconURL { urls.append(icon) }
		if let bundleID = entry.app.id, !bundleID.isEmpty,
		   let artwork = await AppMetadataLookup.metadata(for: bundleID).artworkURL,
		   !urls.contains(artwork) {
			urls.append(artwork)
		}
		for url in urls {
			// Tile is 140pt: 560px is 4x, plenty crisp, and
			// far cheaper to decode than the old 1280px.
			let request = ImageRequest(url: url, processors: [.resize(width: 560)])
			if let image = try? await ImagePipeline.shared.image(for: request) {
				guard !Task.isCancelled else { return }
				_image = image
				_imageKey = _key
				return
			}
		}
		_failed = true
	}
}

/// Letter tile in the icon's place (Icons style, no icon
/// available), centred in the same zone as the icon tile.
private struct _HeroLetterTile: View {
	let name: String
	let pageWidth: CGFloat
	let height: CGFloat
	var fullScreen: Bool = false
	var landscape: Bool = false
	@Environment(\.layoutDirection) private var _layoutDirection

	var body: some View {
		// Same seat as the icon tile (see
		// _HeroIconTileImage): just above the
		// title/description/GET zone, grouped with it,
		// clear of the greeting header — no empty void
		// between tile and title.
		// Tile scales with hero height: portrait Full 140 /
		// Cards 120; landscape (~343-440pt hero) ~24% of
		// height so tile + compact title/GET + greeting all
		// fit without overlap. Orientation is passed in
		// (landscape), never inferred from dimensions.
		// Full Screen landscape: greeting header overlays
		// the hero top, so the tile is smaller and seated
		// higher — clear of the header above and the
		// title block below, never overlapping either.
		// Landscape side-by-side: tile ~44% of hero
		// height (98pt at 224), centred in the leading
		// zone (22% of page width), slightly above
		// centre so it clears the dots strip.
		let tile: CGFloat = landscape
			? max(72, min(104, height * 0.44))
			: (height < 560 ? 120 : 140)
		let centerOffset: CGFloat = landscape
			? -height * 0.06
			: (height - 261 - tile / 2) - height / 2
		return Text(String(name.prefix(1)).uppercased())
			.font(.wasm(size: tile * 0.46, weight: .heavy))
			.foregroundStyle(.white.opacity(0.92))
			.frame(width: tile, height: tile)
			.background(.white.opacity(0.14),
						in: RoundedRectangle(cornerRadius: tile * 0.24, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: tile * 0.24, style: .continuous)
				.strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
			.shadow(color: .black.opacity(0.3), radius: 8, y: 4)
			.frame(width: pageWidth, height: height, alignment: .center)
			.offset(x: landscape
				? -pageWidth * 0.28 * (_layoutDirection == .rightToLeft ? -1 : 1) : 0,
					y: centerOffset)
			.allowsHitTesting(false)
	}
}

/// The icon treatment shared by Icons style, the Full
/// Artwork icon fallback, and the restored snapshot: the
/// app icon as a huge tile on its own colour field
/// underneath (the caller paints that field), centred in
/// the generous gradient space above the title block,
/// exactly as the reference screenshots. No enlarged
/// ghost icon behind the tile: the soft colour field
/// comes from the ambient layer, not a scaled-up icon.
private struct _HeroIconTileImage: View {
	let image: UIImage
	let pageWidth: CGFloat
	let height: CGFloat
	var fullScreen: Bool = false
	var landscape: Bool = false
	@Environment(\.layoutDirection) private var _layoutDirection

	var body: some View {
		// Same height-scaled tile as _HeroLetterTile:
		// landscape ~24% of the
		// short hero height, seated above the compact
		// title/GET zone and clear of the greeting.
		// Full Screen landscape: smaller, higher tile —
		// clear of the overlaid greeting header and the
		// title block (see _HeroLetterTile).
		let tile: CGFloat = landscape
			? max(72, min(104, height * 0.44))
			: (height < 560 ? 120 : 140)
		let radius: CGFloat = landscape ? tile * 0.24 : (height < 560 ? 28 : 34)
		return Image(uiImage: image).resizable().scaledToFit()
			.frame(width: tile, height: tile)
			.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
				.strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
			.shadow(color: .black.opacity(0.3), radius: 8, y: 4)
			// Full Screen (700pt): 140pt tile (36% of a
			// 390pt page, as pictured), centre ~54% down
			// the page with clear gradient space between
			// tile and title. Cards (500pt): 120pt tile
			// (36% of the card), centre ~41% down, same
			// composition inside the peek card.
			.offset(x: landscape
				? -pageWidth * 0.28 * (_layoutDirection == .rightToLeft ? -1 : 1) : 0,
					y: landscape ? -height * 0.06 : (height - 261 - tile / 2) - height / 2)
			.frame(width: pageWidth, height: height, alignment: .center)
			.clipped()
			.allowsHitTesting(false)
	}
}


/// The reference hero background, one idea in every mode:
/// a smooth full-bleed colour field derived from the app
/// ICON itself (spatial palette: top-leading / top-trailing /
/// centre / bottom), bright at the top and deepening to a
/// near-black version of itself at the bottom in dark mode,
/// a lighter harmonious version in light mode. Vector
/// gradients only — no enlarged icon/artwork image, so no
/// ghost icon, no pixelation, no black void, no seam.
/// Palette is extracted once per icon (32x32 sample) and
/// cached; page blends crossfade two fields by opacity.
private struct _HeroColourPalette: Equatable {
	var topLeading: Color
	var topTrailing: Color
	var center: Color
	var bottom: Color
	var saturation: Double
}

private final class _HeroPaletteBox: NSObject {
	let palette: _HeroColourPalette
	init(_ palette: _HeroColourPalette) { self.palette = palette }
}

private struct _HeroColourField: View, Equatable {
	// Equatable so the background host can re-render at
	// scroll-geometry rate while SwiftUI skips rebuilding
	// these gradient stacks — only the opacity modifier
	// outside changes per frame.
	static func == (lhs: _HeroColourField, rhs: _HeroColourField) -> Bool {
		lhs.iconURL == rhs.iconURL && lhs.bundleID == rhs.bundleID
			&& lhs.light == rhs.light && lhs.fallback == rhs.fallback
			&& lhs.seedPalette == rhs.seedPalette
	}

	let iconURL: URL?
	let bundleID: String?
	let fallback: Color
	let light: Bool
	let seedPalette: [Double]?
	@State private var _palette: _HeroColourPalette?
	/// Which icon the stored palette belongs to. A field
	/// whose identity is reused for a different entry (slot
	/// reuse in the background stack, batch rotation under
	/// a card) must never paint the previous app's palette:
	/// _active only honours a palette owned by the current
	/// icon, and _load re-runs on owner mismatch instead
	/// of bailing on any non-nil palette.
	@State private var _paletteKey: String?
	@State private var _failed = false

	private static let cache = NSCache<NSString, _HeroPaletteBox>()

	init(iconURL: URL?, bundleID: String?, fallback: Color, light: Bool,
		 seedImage: UIImage? = nil, seedPalette: [Double]? = nil) {
		self.iconURL = iconURL
		self.bundleID = bundleID
		self.fallback = fallback
		self.light = light
		self.seedPalette = seedPalette
		// Synchronous cache hit: the page field and the card
		// field are separate instances of this view for the
		// same app — both must start from the SAME palette
		// in the same frame, never one grey and one blue.
		// Memory cache, then persisted palette (disk), then
		// the snapshot's own palette, then extraction — the
		// first frame already has the finished field, with
		// no icon fetch and no slate placeholder.
		let cached = iconURL.flatMap { url in
			Self.cache.object(forKey: url.absoluteString as NSString)?.palette
				?? HeroPaletteDiskCache.components(for: url.absoluteString)
					.flatMap(Self.palette(fromComponents:))
		}
		let seeded = cached
			?? seedPalette.flatMap(Self.palette(fromComponents:))
			?? seedImage.flatMap(Self.extract)
		// Only a freshly seeded palette needs storing. This
		// init runs on every background-host render during a
		// swipe; re-storing an already-cached palette each
		// tick was pure per-frame waste.
		if cached == nil, let seeded, let iconURL {
			Self.cache.setObject(_HeroPaletteBox(seeded),
								 forKey: iconURL.absoluteString as NSString)
			HeroPaletteDiskCache.store(Self.components(of: seeded),
									   for: iconURL.absoluteString)
		}
		__palette = State(initialValue: seeded)
		__paletteKey = State(initialValue: seeded == nil
			? nil : (iconURL?.absoluteString ?? bundleID))
	}

	/// Persisted-palette components for the hero snapshot
	/// (memory or disk), nil when never extracted.
	static func cachedComponents(iconURL: URL) -> [Double]? {
		if let cached = cache.object(forKey: iconURL.absoluteString as NSString) {
			return components(of: cached.palette)
		}
		return HeroPaletteDiskCache.components(for: iconURL.absoluteString)
	}

	/// Load + extract + persist one palette ahead of time
	/// (current/neighbour hero pages), so a swipe never
	/// waits on an icon fetch or extraction mid-gesture.
	/// No-op when memory or disk already has it.
	static func prewarm(iconURL: URL?, bundleID: String?) async {
		var urls: [URL] = []
		if let iconURL { urls.append(iconURL) }
		for url in urls {
			let key = url.absoluteString as NSString
			if cache.object(forKey: key) != nil { return }
			if let persisted = HeroPaletteDiskCache
				.components(for: url.absoluteString)
				.flatMap(palette(fromComponents:)) {
				cache.setObject(_HeroPaletteBox(persisted), forKey: key)
				return
			}
		}
		if let bundleID, !bundleID.isEmpty,
		   let artwork = await AppMetadataLookup.metadata(for: bundleID).artworkURL,
		   !urls.contains(artwork) {
			urls.append(artwork)
		}
		for url in urls {
			let key = url.absoluteString as NSString
			if cache.object(forKey: key) != nil { return }
			let request = ImageRequest(url: url, processors: [.resize(width: 128)])
			guard let image = try? await ImagePipeline.shared.image(for: request)
			else { continue }
			// Extraction off the main actor: prewarm must
			// never hitch the scroll it is preparing for.
			let palette = await Task.detached(priority: .utility) {
				_HeroColourField.extract(image)
			}.value
			guard let palette else { continue }
			cache.setObject(_HeroPaletteBox(palette), forKey: key)
			// Also under the owner key (icon URL, else
			// bundle ID) so _active can find it
			// synchronously even when the palette came
			// from the App Store artwork URL.
			if let owner = iconURL?.absoluteString ?? bundleID {
				cache.setObject(_HeroPaletteBox(palette),
								forKey: owner as NSString)
			}
			if let iconURL {
				HeroPaletteDiskCache.store(components(of: palette),
										  for: iconURL.absoluteString)
			}
			return
		}
	}

	static func components(of palette: _HeroColourPalette) -> [Double] {
		func rgb(_ color: Color) -> [Double] {
			var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
			UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
			return [Double(r), Double(g), Double(b)]
		}
		return rgb(palette.topLeading) + rgb(palette.topTrailing)
			+ rgb(palette.center) + rgb(palette.bottom)
			+ [palette.saturation]
	}

	static func palette(fromComponents values: [Double]) -> _HeroColourPalette? {
		guard values.count == 13, values.allSatisfy({ $0.isFinite }) else { return nil }
		func color(_ index: Int) -> Color {
			Color(red: min(max(values[index], 0), 1),
				  green: min(max(values[index + 1], 0), 1),
				  blue: min(max(values[index + 2], 0), 1))
		}
		return _HeroColourPalette(
			topLeading: color(0), topTrailing: color(3),
			center: color(6), bottom: color(9),
			saturation: min(max(values[12], 0), 1))
	}

	private var _active: _HeroColourPalette {
		if let _palette,
		   _paletteKey == (iconURL?.absoluteString ?? bundleID) {
			return _palette
		}
		// Synchronous cache hit for the CURRENT icon even
		// when @State still holds another app's palette
		// (identity reuse): exact colour this frame, no
		// waiting on the async load.
		if let owner = iconURL?.absoluteString ?? bundleID,
		   let cached = Self.cache.object(
			forKey: owner as NSString)?.palette {
			return cached
		}
		// Persisted palette synchronously too (in-memory
		// dictionary after first load): an identity-reused
		// or memory-evicted field paints the exact colour
		// this frame in every shape, never slate-then-pop.
		if let iconURL,
		   let persisted = HeroPaletteDiskCache
			.components(for: iconURL.absoluteString)
			.flatMap(Self.palette(fromComponents:)) {
			return persisted
		}
		if let seedPalette,
		   let seeded = Self.palette(fromComponents: seedPalette) {
			return seeded
		}
		// Neutral slate while loading AND on failure — never
		// the source tint (Telegram flashed magenta; a tint
		// failure fallback also made the page saturated blue
		// behind a grey monochrome card when only one of the
		// two field instances failed its icon load).
		_ = _failed
		let base = Color(red: 0.16, green: 0.23, blue: 0.32)
		return _HeroColourPalette(topLeading: base, topTrailing: base,
								  center: base, bottom: base, saturation: 0.4)
	}

	var body: some View {
		let palette = _active
		// Light ranges stay rich/deep enough for white
		// ink everywhere on the field (header, titles,
		// rows) — the old near-0.90 top washed white
		// text out and forced harsh black instead.
		let topLeading = _adjusted(palette.topLeading, palette: palette,
								   dark: (0.52, 0.76), lightRange: (0.50, 0.72))
		let topTrailing = _adjusted(palette.topTrailing, palette: palette,
									dark: (0.50, 0.74), lightRange: (0.48, 0.70))
		let center = _adjusted(palette.center, palette: palette,
							   dark: (0.34, 0.58), lightRange: (0.40, 0.60))
		let bottom = _adjusted(palette.bottom, palette: palette,
							   dark: (0.30, 0.48), lightRange: (0.34, 0.52))
		return ZStack {
			LinearGradient(stops: [
				.init(color: topLeading, location: 0),
				.init(color: center, location: 0.48),
				.init(color: bottom, location: 1),
			], startPoint: .topLeading, endPoint: .bottomTrailing)
			// Spatial colour from the icon: OVERDROP reads
			// teal/green top-leading into blue top-trailing.
			RadialGradient(colors: [topTrailing.opacity(0.90), .clear],
						   center: .topTrailing, startRadius: 0, endRadius: 560)
			RadialGradient(colors: [topLeading.opacity(0.55), .clear],
						   center: .topLeading, startRadius: 0, endRadius: 480)
			// Gentle top deepening behind date/greeting/
			// bell so white header ink holds even on a
			// pale/yellow icon colour — gradual, no seam.
			LinearGradient(stops: [
				.init(color: .black.opacity(0.26), location: 0),
				.init(color: .clear, location: 0.34),
			], startPoint: .top, endPoint: .bottom)
			// NO bottom deepening/shadow band: the field
			// stays one even colour family from hero into
			// chips/sections, no dark slab at hero bottom.
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
		// Flatten the five gradients into one texture:
		// the swipe crossfade then moves opacity only,
		// never re-renders gradient stacks per frame.
		.drawingGroup()
		// No palette-change animation: the swipe crossfade
		// already blends by exact finger fraction, and a
		// 0.35s ease on a palette landing mid-swipe read
		// as the background lagging behind the hero.
		.task(id: iconURL?.absoluteString ?? bundleID ?? "none") { await _load() }
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private func _adjusted(_ color: Color, palette: _HeroColourPalette,
						   dark: (Double, Double),
						   lightRange: (Double, Double),
						   borrowCenter: Bool = true) -> Color {
		var hue: CGFloat = 0, saturation: CGFloat = 0
		var brightness: CGFloat = 0, alpha: CGFloat = 1
		UIColor(color).getHue(&hue, saturation: &saturation,
							  brightness: &brightness, alpha: &alpha)
		// Near-white icon regions borrow the centre colour
		// instead of washing the field out.
		if brightness > 0.93, saturation < 0.12, borrowCenter {
			return _adjusted(palette.center, palette: palette,
							 dark: dark, lightRange: lightRange,
							 borrowCenter: false)
		}
		// Monochrome icon (X black/white): a rich graphite
		// slate field — same family on card and page. Never
		// borrow the source tint's hue: that painted the
		// page saturated blue behind a grey card. A fixed
		// cool hue at low saturation keeps it elegant, not
		// a dull grey slab, and both field instances agree.
		if palette.saturation < 0.16 {
			hue = 0.62
			saturation = max(saturation, 0.20)
		} else if saturation > 0.05 {
			saturation = min(0.92, saturation * 1.2 + 0.06)
		}
		let range = light ? lightRange : dark
		let clamped = min(max(Double(brightness), range.0), range.1)
		return Color(hue: Double(hue), saturation: Double(saturation),
					 brightness: clamped)
	}

	private func _load() async {
		// Re-run when the stored palette belongs to a
		// different icon (identity reuse); only a palette
		// owned by the current icon counts as loaded.
		guard _palette == nil
			|| _paletteKey != (iconURL?.absoluteString ?? bundleID)
		else { return }
		let ownerKey = iconURL?.absoluteString ?? bundleID
		var urls: [URL] = []
		if let iconURL { urls.append(iconURL) }
		if let bundleID, !bundleID.isEmpty,
		   let artwork = await AppMetadataLookup.metadata(for: bundleID).artworkURL,
		   !urls.contains(artwork) {
			urls.append(artwork)
		}
		for url in urls {
			let key = url.absoluteString as NSString
			if let cached = Self.cache.object(forKey: key) {
				_palette = cached.palette
				_paletteKey = ownerKey
				return
			}
			if let persisted = HeroPaletteDiskCache
				.components(for: url.absoluteString)
				.flatMap(Self.palette(fromComponents:)) {
				Self.cache.setObject(_HeroPaletteBox(persisted), forKey: key)
				_palette = persisted
				_paletteKey = ownerKey
				return
			}
			let request = ImageRequest(url: url, processors: [.resize(width: 128)])
			guard let image = try? await ImagePipeline.shared.image(for: request)
			else { continue }
			// Extraction off the main actor, same as
			// prewarm: several card fields landing at
			// once must never hitch the swipe.
			let palette = await Task.detached(priority: .utility) {
				_HeroColourField.extract(image)
			}.value
			guard let palette, !Task.isCancelled else { continue }
			Self.cache.setObject(_HeroPaletteBox(palette), forKey: key)
			if let ownerKey {
				Self.cache.setObject(_HeroPaletteBox(palette),
									 forKey: ownerKey as NSString)
			}
			HeroPaletteDiskCache.store(Self.components(of: palette),
									   for: url.absoluteString)
			_palette = palette
			_paletteKey = ownerKey
			return
		}
		_failed = true
	}

	/// Spatial palette from a 32x32 sample, saturated pixels
	/// weighted up and near-white/near-black down, so a white
	/// icon background never washes out its own colours.
	static func extract(_ image: UIImage) -> _HeroColourPalette? {
		let side = 32
		guard let cgImage = image.cgImage else { return nil }
		var pixels = [UInt8](repeating: 0, count: side * side * 4)
		guard let context = CGContext(
			data: &pixels, width: side, height: side,
			bitsPerComponent: 8, bytesPerRow: side * 4,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
		else { return nil }
		context.translateBy(x: 0, y: CGFloat(side))
		context.scaleBy(x: 1, y: -1)
		context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

		struct Accumulator {
			var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0
			mutating func add(_ r: Double, _ g: Double, _ b: Double, _ w: Double) {
				red += r * w; green += g * w; blue += b * w; weight += w
			}
			func color(fallback: Color) -> Color {
				guard weight > 0.001 else { return fallback }
				return Color(red: red / weight, green: green / weight,
							 blue: blue / weight)
			}
		}
		var topLeading = Accumulator(), topTrailing = Accumulator()
		var center = Accumulator(), bottom = Accumulator(), overall = Accumulator()
		var saturationSum = 0.0, saturationWeight = 0.0
		for y in 0..<side {
			for x in 0..<side {
				let i = (y * side + x) * 4
				let alpha = Double(pixels[i + 3]) / 255
				guard alpha > 0.5 else { continue }
				let r = min(Double(pixels[i]) / 255 / alpha, 1)
				let g = min(Double(pixels[i + 1]) / 255 / alpha, 1)
				let b = min(Double(pixels[i + 2]) / 255 / alpha, 1)
				let maxC = max(r, g, b), minC = min(r, g, b)
				let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
				var weight = alpha * (0.3 + saturation * 2.2)
				if maxC > 0.96, saturation < 0.08 { weight *= 0.04 }
				if maxC < 0.05 { weight *= 0.15 }
				overall.add(r, g, b, weight)
				saturationSum += saturation * weight
				saturationWeight += weight
				if y < side / 2, x < side / 2 { topLeading.add(r, g, b, weight) }
				if y < side / 2, x >= side / 2 { topTrailing.add(r, g, b, weight) }
				if x >= 8, x < 24, y >= 8, y < 24 { center.add(r, g, b, weight) }
				if y >= 20 { bottom.add(r, g, b, weight) }
			}
		}
		let base = overall.color(fallback: Color(red: 0.16, green: 0.23, blue: 0.32))
		return _HeroColourPalette(
			topLeading: topLeading.color(fallback: base),
			topTrailing: topTrailing.color(fallback: base),
			center: center.color(fallback: base),
			bottom: bottom.color(fallback: base),
			saturation: saturationWeight > 0 ? saturationSum / saturationWeight : 0)
	}
}




private extension Color {
	/// 0xRRGGBB literal (Browse Categories gradient pairs).
	init(hex: UInt) {
		self.init(
			red: Double((hex >> 16) & 0xFF) / 255,
			green: Double((hex >> 8) & 0xFF) / 255,
			blue: Double(hex & 0xFF) / 255)
	}
}

/// Top 10 poster artwork: the game's ORIGINAL poster —
/// its banner, then source screenshots, then its App
/// Store listing screenshots — shown whole (aspect-fit,
/// no crop) and never upscaled past native pixels, so
/// no pixelation. Underneath, ALWAYS, is the rich
/// fallback: the app's own colour gradient (sanitised so a
/// black/grey tint can never leave a black/blank card)
/// with its big icon centred on it. A failed or
/// icon-like poster advances the chain instead of
/// settling on an empty image. Decode capped at 480px
/// so ten posters scroll smooth on iPhone 12.

/// Huge outlined rank numeral (approved Top 10 style):
/// the glyph outline stroked, centre left transparent so
/// the Home field shows through — a flat path, no blur,
/// no per-frame work.
private struct _OutlinedRank: View {
	let rank: Int
	var body: some View {
		Canvas { context, size in
			let text = "\(rank)" as NSString
			let font = CTFontCreateWithFontDescriptor(
				UIFont.systemFont(ofSize: 104, weight: .black)
					.fontDescriptor as CTFontDescriptor, 104, nil)
			var x: CGFloat = 0
			for i in 0..<text.length {
				var glyph = CGGlyph()
				var ch = text.character(at: i)
				CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1)
				var advance = CGSize.zero
				CTFontGetAdvancesForGlyphs(
					font, .horizontal, &glyph, &advance, 1)
				if let cg = CTFontCreatePathForGlyph(
					font, glyph, nil) {
					let path = Path(cg).applying(
						CGAffineTransform(translationX: x,
										  y: size.height - 8)
							.scaledBy(x: 1, y: -1))
					context.stroke(
						path,
						with: .color(.white.opacity(0.92)),
						lineWidth: 2.2)
				}
				x += advance.width
			}
		}
	}
}

private struct _Top10Poster: View {
	let entry: HomeView.Entry
	/// Decoded original poster (banner/screenshot). Like
	/// the hero, the card IS the poster: the artwork
	/// fills the whole 140x252 card edge-to-edge in the
	/// Poster+ shape — no poster floating inside the
	/// card, no colour void around it. The load walk
	/// prefers the candidate that fills sharp at native
	/// pixels with the least crop (see _load), so the
	/// fill is high-resolution, never pixelated.
	@State private var _image: UIImage?
	/// Owner of the stored image: identity reuse must never
	/// show the previous app's poster.
	@State private var _imageKey: String?
	@State private var _iconFailed = false
	/// App Store icon, only when the source ships no icon for
	/// the colour + icon fallback.
	@State private var _artwork: URL?

	/// Original poster candidates, best first: the game's
	/// own banner, then its source screenshots. The App
	/// Store listing screenshot joins in _load when these
	/// are absent/fail/icon-like. The icon URL itself is
	/// never a poster.
	private var _candidates: [URL] {
		var seen = Set<String>()
		return ([entry.app.bannerURL].compactMap { $0 }
			+ Array(entry.app.currentScreenshotURLs.prefix(3)))
			.filter { $0 != entry.app.iconURL
				&& seen.insert($0.absoluteString).inserted }
	}
	private var _key: String {
		entry.id + "#" + _candidates.map(\.absoluteString).joined(separator: "|")
	}

	/// The app's own colour as a rich two-stop gradient.
	/// A near-black, near-white or desaturated tint would
	/// read as a black/blank card, so those (and a missing
	/// tint) fall back to a vivid colour hashed from the
	/// app's identity — stable per app, never black.
	static func gradientColors(for entry: HomeView.Entry) -> [Color] {
		var hue: CGFloat = 0, saturation: CGFloat = 0
		var brightness: CGFloat = 0, alpha: CGFloat = 1
		if let tint = entry.app.tintColor {
			UIColor(tint).getHue(&hue, saturation: &saturation,
								 brightness: &brightness, alpha: &alpha)
		}
		if saturation < 0.22 || brightness < 0.34 || brightness > 0.97 {
			var hash = 0
			for scalar in (entry.app.id ?? entry.name).unicodeScalars {
				hash = hash &* 31 &+ Int(scalar.value)
			}
			hue = CGFloat(abs(hash) % 360) / 360
			saturation = 0.72
			brightness = 0.82
		}
		let top = Color(hue: Double(hue),
						saturation: Double(min(saturation, 0.92)),
						brightness: Double(max(brightness, 0.52)))
		// Deep stop: same family, hue nudged, darker but
		// still coloured — the info block sits on this.
		let bottom = Color(
			hue: Double((hue + 0.045).truncatingRemainder(dividingBy: 1)),
			saturation: Double(min(saturation + 0.08, 0.95)),
			brightness: Double(max(brightness * 0.52, 0.30)))
		return [top, bottom]
	}

	var body: some View {
		ZStack {
			LinearGradient(colors: Self.gradientColors(for: entry),
						   startPoint: .topLeading,
						   endPoint: .bottomTrailing)
			// Light pools + big icon: the rich fallback that
			// is always underneath the poster image.
			Circle()
				.fill(.white.opacity(0.18))
				.frame(width: 175, height: 175)
				.offset(x: 57, y: -109)
			Circle()
				.fill(.white.opacity(0.10))
				.frame(width: 120, height: 120)
				.offset(x: -70, y: -33)
			_fallback
				.offset(y: -48)
			if let _image, _imageKey == _key {
				_fillPoster(_image)
					.transition(.opacity)
			}
		}
		.frame(width: 140, height: 252)
		.clipped()
		// Reference sash: category pill centred and flush
		// with the poster's top edge, square top corners,
		// rounded lower corners, inside the poster clip.
		.overlay(alignment: .top) {
			if let category = entry.app.category?
				.trimmingCharacters(in: .whitespacesAndNewlines),
			   !category.isEmpty {
				Text(category.capitalized)
					.font(.wasm(size: 11, weight: .semibold))
					.minimumScaleFactor(0.62)
					.foregroundStyle(.white)
					.lineLimit(1)
					.truncationMode(.tail)
					.multilineTextAlignment(.center)
					.padding(.horizontal, 12)
					.frame(minWidth: 76, maxWidth: 118, minHeight: 25)
					.background(
						Color.black.opacity(0.58),
						in: UnevenRoundedRectangle(
							topLeadingRadius: 0, bottomLeadingRadius: 10,
							bottomTrailingRadius: 10, topTrailingRadius: 0,
							style: .continuous))
					.overlay(
						UnevenRoundedRectangle(
							topLeadingRadius: 0, bottomLeadingRadius: 10,
							bottomTrailingRadius: 10, topTrailingRadius: 0,
							style: .continuous)
						.strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
					.allowsHitTesting(false)
			}
		}
		.animation(.easeInOut(duration: 0.25),
				   value: _image != nil && _imageKey == _key)
		.accessibilityHidden(true)
		.task(id: _key) { await _load() }
	}

	/// The card itself is the poster: artwork fills the
	/// whole 140x252 card edge-to-edge, aspect-fill with
	/// the least crop its shape allows — taller than the
	/// card anchors to the top (poster title art stays,
	/// crop falls at the bottom under the melt), wider
	/// centres. Same treatment as the hero poster
	/// (_HeroPosterFillImage); the Poster+ sash stays
	/// flush with the top edge (overlay above) and the
	/// deep same-colour bottom melt + title/meta/GET
	/// sit over it in _top10PosterCard.
	private func _fillPoster(_ image: UIImage) -> some View {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		let imageAspect = nativeH > 0 ? nativeW / nativeH : 1
		let cardAspect: CGFloat = 140 / 252
		let alignment: Alignment = imageAspect < cardAspect ? .top : .center
		return Image(uiImage: image).resizable()
			.interpolation(.high)
			.scaledToFill()
			.frame(width: 140, height: 252, alignment: alignment)
			.clipped()
	}

	/// Upscale factor aspect-fill would need (>1 =
	/// pixelation) at this screen's scale; 0 for a
	/// degenerate image. Fill scale is the MAX of the
	/// two axes — the binding one.
	private func _fillScale(_ image: UIImage) -> CGFloat {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		guard nativeW > 0, nativeH > 0 else { return 0 }
		let scale = max(UIScreen.main.scale, 1)
		return max(140 * scale / nativeW, 252 * scale / nativeH)
	}

	/// Fraction of the picture still visible after
	/// aspect-fill crops it to the card shape: 1 when
	/// aspects match, ~0.31 for a 16:9 banner in this
	/// tall card, ~0.83 for a portrait screenshot.
	private func _visibleFraction(_ image: UIImage) -> CGFloat {
		let nativeW = CGFloat(image.cgImage?.width ?? Int(image.size.width))
		let nativeH = CGFloat(image.cgImage?.height ?? Int(image.size.height))
		guard nativeW > 0, nativeH > 0 else { return 0 }
		let imageAspect = nativeW / nativeH
		let cardAspect: CGFloat = 140 / 252
		return min(imageAspect, cardAspect)
			/ max(imageAspect, cardAspect)
	}

	/// One score for "sharp fill, minimal crop", same
	/// as the hero walk: visible fraction discounted
	/// when filling would upscale. Higher wins; a
	/// sharp picture keeping most of itself ends the
	/// walk, anything else is only a placeholder while
	/// sharper / closer-aspect candidates compete.
	private func _fillScore(_ image: UIImage) -> CGFloat {
		let fill = _fillScale(image)
		guard fill > 0 else { return 0 }
		return _visibleFraction(image)
			* (0.5 + 0.5 * min(1, 1 / fill))
	}

	private func _isSharpEnough(_ image: UIImage) -> Bool {
		_fillScale(image) <= 1.02
	}

	private func _load() async {
		// Decode cap 1080px wide: the card is 420x756
		// at @3x, so a portrait screenshot decodes far
		// above display size on both axes and the fill
		// cannot pixelate; a landscape banner keeps
		// 1080px of width for its centre crop. Resize
		// only downsamples — smaller originals pass
		// through untouched and simply score lower in
		// the walk below. (The old 480px cap + whole-
		// poster fit left the picture small inside the
		// card on a colour void.)
		let decodeWidth: CGFloat = 1080
		var bestScore: CGFloat = 0
		var bestSharp = false
		if let current = _image, _imageKey == _key {
			bestScore = _fillScore(current)
			bestSharp = _isSharpEnough(current)
			if bestSharp, _visibleFraction(current) >= 0.62 { return }
		}
		func consider(_ image: UIImage) -> Bool {
			// Returns true when the walk can stop.
			let score = _fillScore(image)
			guard score > bestScore + 0.02 else { return false }
			_image = image
			_imageKey = _key
			bestScore = score
			bestSharp = _isSharpEnough(image)
			return bestSharp && _visibleFraction(image) >= 0.62
		}
		var tried = Set<String>()
		func walk(_ urls: [URL]) async -> Bool {
			// Returns true when a sharp, close-aspect
			// poster ended the walk. App Store thumbnail
			// URLs are upgraded to original resolution
			// first (original kept as fallback).
			for url in urls {
				for variant in AppStoreHelper.highResolutionVariants(url)
				where tried.insert(variant.absoluteString).inserted {
					guard let image = try? await ImagePipeline.shared.image(
						for: ImageRequest(url: variant,
										  processors: [.resize(width: decodeWidth)]))
					else { continue }
					guard !Task.isCancelled else { return true }
					// Square decode = the icon listed as a
					// "screenshot": not a poster, keep walking.
					if _HeroArtworkImage.isIconLike(image) { continue }
					if consider(image) { return true }
				}
			}
			return false
		}
		if await walk(_candidates) { return }
		guard !Task.isCancelled else { return }
		// No sharp close-aspect source poster (only a
		// landscape banner, small artwork, or none): the
		// game's original App Store screenshots compete
		// on the same fill score — a portrait screenshot
		// fills this tall card sharp with far less crop
		// than a banner. Metadata screenshots first
		// (Top 10 Games ranking already batch-caches
		// them), then the helper's cached lookup.
		guard let bundleID = entry.app.id, !bundleID.isEmpty else { return }
		let meta = await AppMetadataLookup.metadata(for: bundleID)
		_artwork = meta.artworkURL
		var shots = meta.screenshotURLs ?? []
		if shots.isEmpty {
			shots = await AppStoreHelper.screenshots(for: bundleID)
		}
		_ = await walk(Array(shots.prefix(3)))
	}

	/// No decent poster image: the app's colour gradient
	/// (behind) with its own big icon centred on it. The
	/// letter is only for an app with no icon either.
	private var _fallback: some View {
		Group {
			if let iconURL = (!_iconFailed ? entry.app.iconURL : nil) ?? _artwork {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						_letter
					}
				}
				.processors([.resize(width: 256)])
				.frame(width: 92, height: 92)
				.clipShape(RoundedRectangle(cornerRadius: 26,
											style: .continuous))
				.overlay(RoundedRectangle(cornerRadius: 26,
										  style: .continuous)
					.strokeBorder(.white.opacity(0.35), lineWidth: 0.8))
				.shadow(color: .black.opacity(0.35), radius: 14, y: 7)
				.background {
					_PosterFailureProbe(url: iconURL, width: 256) { _ in
						// Only the source icon failing should
						// advance to the App Store artwork;
						// if that fails too, the letter shows.
						if iconURL == entry.app.iconURL {
							_iconFailed = true
						} else {
							_artwork = nil
						}
					}
				}
			} else {
				_letter
			}
		}
	}

	private var _letter: some View {
		Text(String(entry.name.prefix(1)).uppercased())
			.font(.wasm(size: 72, weight: .heavy))
			.foregroundStyle(.white.opacity(0.92))
			.frame(width: 92, height: 92)
			.background(.white.opacity(0.16),
						in: RoundedRectangle(cornerRadius: 26,
											 style: .continuous))
	}
}

/// Watches one LazyImage URL and reports a load failure
/// once, so poster/icon chains can advance. Isolated tiny
/// view: only it re-renders when its image settles.
private struct _PosterFailureProbe: View {
	let url: URL
	var width: CGFloat = 380
	let onFailure: (URL) -> Void
	var body: some View {
		LazyImage(url: url) { state in
			Color.clear
				// task (not onChange) so an already-cached
				// failure on the first frame still reports.
				.task(id: state.error != nil) {
					if state.error != nil { onFailure(url) }
				}
		}
		.processors([.resize(width: width)])
		.frame(width: 1, height: 1)
		.opacity(0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}


/// Reports whether a scroll view is actively scrolling,
/// without a competing drag gesture (iOS 17 scroll phases;
/// iOS 16 falls back to the simultaneous drag).
private extension View {
	@ViewBuilder
	func wasmScrollTouchTracking(_ setTouching: @escaping (Bool) -> Void) -> some View {
		if #available(iOS 18.0, *) {
			onScrollPhaseChange { _, phase in
				setTouching(phase.isScrolling)
			}
		} else {
			simultaneousGesture(
				DragGesture(minimumDistance: 12)
					.onChanged { _ in setTouching(true) }
					.onEnded { _ in setTouching(false) }
			)
		}
	}
}

/// Long-press section rename alert, extracted so the huge
/// Home body stays type-checkable.
private struct _RenameSectionAlert: ViewModifier {
	@Binding var section: HomeSectionID?
	@Binding var text: String
	let prefs: HomePreferences
	func body(content: Content) -> some View {
		content.alert(
			String.localized("Rename Section"),
			isPresented: Binding(
				get: { section != nil },
				set: { if !$0 { section = nil } })
		) {
			TextField(String.localized("Section title"), text: $text)
			Button(String.localized("Save")) {
				if let section { prefs.setCustomTitle(text, for: section) }
				section = nil
			}
			Button(String.localized("Cancel"), role: .cancel) { section = nil }
		}
	}
}
