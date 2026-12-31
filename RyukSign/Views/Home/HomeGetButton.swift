//
//  HomeGetButton.swift
//  RyukSign
//
//  The working App Store-style pill used across Home and the Updates
//  page: GET downloads, UPDATE downloads the newer build, OPEN opens
//  the installed app, and an in-flight download shows its progress.
//  Long-pressing offers the same quick actions as the row itself.
//

import SwiftUI
import Combine
import AltSourceKit
import Nuke
import NukeUI
import NimbleExtensions


// MARK: - Odysseus midnight theme (adapted, GPL-3.0; see README credits)
/// Pure black page, very dark navy cards, hairline borders — the
/// Odysseus Discover look, adapted to iOS 16 and WasmSign features.
/// Install / OPEN / GET / UPDATE label colour: adaptive
/// primary ink (black in light mode, white in dark), so it
/// stays readable on clear glass that takes its colour
/// from whatever is behind it. Over dark hero artwork the
/// pill switches to the `onDark` tone (white ink) instead.
extension Color {
    static let wasmAction = Color(UIColor.label)
    /// Page-matching ground (white in light mode, black in
    /// dark) — the counterpart ink sits on in the few solid
    /// badges that pair the two (download bubble count).
    static let wasmGlassSurface = Color(UIColor.systemBackground)
    /// Static containers (cards, bars, info surfaces) match
    /// the page the same way, with primary text.
    static let wasmGlassContainerSurface = Color(UIColor.systemBackground)
}

/// Which page a glass button sits on. Every tone is clear
/// glass harmonious with the background behind it — never
/// a solid white/black slab: `adaptive` / `adaptiveSurface`
/// carry only a whisper of primary-ink wash with primary
/// text (black ink in light mode, white in dark, following
/// `colorScheme` through the system colours); `onDark`
/// pins a button over dark artwork to a white wash + white
/// text, `onDarkSurface` a container over artwork to a
/// translucent black wash + white content. UPDATE green
/// and the Library yellow card keep their strong tinted
/// glass on purpose.
enum WasmGlassTone {
    case adaptive, adaptiveSurface, onDark, onDarkSurface, updateGreen, updateYellow

    /// Translucent wash laid under the clear glass. Low
    /// opacity for the clear tones so the background shows
    /// through; strong only for the green/yellow signals.
    var wash: Color {
        switch self {
        case .adaptive: Color.primary.opacity(0.08)
        case .adaptiveSurface: Color.primary.opacity(0.05)
        case .onDark: Color.white.opacity(0.16)
        case .onDarkSurface: Color.black.opacity(0.28)
        case .updateGreen: Color(red: 0.16, green: 0.78, blue: 0.42).opacity(0.82)
        case .updateYellow: Color(red: 1.0, green: 0.84, blue: 0.20).opacity(0.85)
        }
    }

    var foreground: Color {
        switch self {
        case .adaptive, .adaptiveSurface: .primary
        case .onDark, .onDarkSurface: .white
        case .updateGreen: .white
        case .updateYellow: .black
        }
    }

    var edge: Color {
        switch self {
        case .adaptive, .adaptiveSurface: Color.primary.opacity(0.16)
        case .onDark: Color.white.opacity(0.35)
        case .onDarkSurface: Color.white.opacity(0.25)
        case .updateGreen: Color.green.opacity(0.45)
        case .updateYellow: Color.orange.opacity(0.55)
        }
    }

    /// UPDATE green / Library yellow are signals, not
    /// decoration: the clarity slider thins them too, but
    /// never past the point where the signal disappears.
    var isSignal: Bool {
        self == .updateGreen || self == .updateYellow
    }

    /// Wash at a glass clarity (see GlassTransparency):
    /// identical to `wash` at the default clarity, gone at
    /// fully clear, stronger towards frosted.
    func wash(clarity: Double) -> Color {
        let scale = GlassTransparency.washScale(clarity)
        return wash.opacity(isSignal ? max(scale, 0.45) : scale)
    }

    func edge(clarity: Double) -> Color {
        edge.opacity(GlassTransparency.edgeScale(clarity))
    }
}

extension Color {
    /// Clear, harmonious See All colour (teal, readable both modes).
    static let wasmSeeAll = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.85, blue: 0.80, alpha: 1)
            : UIColor(red: 0.0, green: 0.55, blue: 0.52, alpha: 1)
    })
}

enum WasmHomeTheme {
    static let midnight = Color(UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(red:0.949,green:0.957,blue:0.973,alpha:1) })
    static let navy = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red:0.024,green:0.039,blue:0.078,alpha:1) : .white })
    static let navyRaised = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red:0.043,green:0.071,blue:0.133,alpha:1) : UIColor(red:0.910,green:0.929,blue:0.961,alpha:1) })
    static let hairline = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.06) : UIColor.black.withAlphaComponent(0.07) })
    static let cardRadius: CGFloat = 22
    static let chipRadius: CGFloat = 14
}

/// One fixed trailing-action pill size for Library rows
/// (Install/OPEN/UPDATE/Sign), so those buttons line up
/// in a single column on the right instead of shifting
/// with the label length. Home pills keep their own
/// label-sized proportions.
enum WasmActionPill {
	static let width: CGFloat = 96
	static let height: CGFloat = 34
}

struct HomeGetButton: View {
	let app: ASRepository.App
	let source: ASRepository
	/// AltSource identifier downloads are attributed to, when known.
	var sourceID: String?
	var style: Style = .standard
	/// Landscape hero only: slightly smaller pill so the
	/// compact title/subtitle/GET stack fits the short
	/// hero. Row pills never pass this.
	var compact: Bool = false
	/// Extra Home-only quick actions (hide app/source from Home).
	var onHideFromHome: (() -> Void)?
	var onHideSourceFromHome: (() -> Void)?

	enum Style {
		/// Clear glass rounded rectangle, primary text
		/// (plain pages: Search, Updates).
		case standard
		/// Clear glass over the Home colour field: white
		/// icon + text, same size as standard. Home rows
		/// sit on the saturated field in BOTH modes, so
		/// primary (black in light) read as a black pill
		/// among white titles.
		case onField
		/// Clear glass over hero artwork, white text.
		case onImage
	}

	// Deliberately NOT @ObservedObject for DownloadManager /
	// AppUpdateChecker: every pill observing both meant any
	// download progress publish or library recount
	// re-rendered every GET pill on Home mid-scroll. The
	// onReceive hooks in body watch only THIS app's
	// signature (its download id/phase, its update, its
	// library membership) and re-render only on a change;
	// live progress is DownloadProgressButton's own job.
	private var _downloads: DownloadManager { DownloadManager.shared }
	private var _checker: AppUpdateChecker { AppUpdateChecker.shared }
	@State private var _signature = ""
	@State private var _downloadKey = ""
	@State private var _openFailure: String?
	/// OPEN-vs-GET, resolved ONCE per appearance/library change
	/// and cached. Computing it in body ran two Core Data
	/// fetches (Storage.getAllApps) plus an installed-check for
	/// EVERY pill on EVERY render — dozens of pills, re-rendered
	/// on every download-progress tick, was Home's scroll hitch.
	@State private var _isInstalled = false

	private var _update: AppUpdate? {
		// Cheap gate: an update can only exist for a Library
		// app, so almost every pill exits here without
		// touching the updates list at all.
		guard let bundleID = app.id,
		      _checker.libraryKeys.contains(bundleID)
		else { return nil }
		return _checker.update(forBundleID: bundleID)
			?? _checker.updates.first { update in
				update.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId }
			}
	}

	/// Cheap gate first: apps with no Library copy (almost
	/// every pill) never touch Core Data at all.
	private func _refreshInstalled() {
		guard let bundleID = app.id, _checker.libraryKeys.contains(bundleID) else {
			_isInstalled = false
			return
		}
		// OPEN only when actually installed; a signed copy sitting
		// in Library alone must show GET, not a failing OPEN.
		// Shared Library index, not a full Core Data fetch of
		// every signed/imported app per pill: on foreground
		// return every visible pill ran getAllApps() in the
		// same frame, which was a large part of the hang.
		let ids = _checker.libraryMatches(bundleID: bundleID, name: app.currentName)
			.flatMap { [$0.entry.identifier, $0.entry.originalIdentifier].compactMap { $0 } } + [bundleID]
		// Off-main/coalesced (see AppOpener.refreshInstalled):
		// synchronous LS asks from every pill on foreground
		// return froze the first frames back.
		let key = app.currentUniqueId
		AppOpener.refreshInstalled(anyOf: ids) { installed in
			if app.currentUniqueId == key { _isInstalled = installed }
		}
	}

	private var _download: Download? {
		_downloads.download(for: app)
			?? _update.flatMap { _downloads.download(for: $0) }
	}

	/// Everything that can change this pill's face, as one
	/// comparable string. Download progress itself is not
	/// in it (the progress button observes its download).
	private func _currentSignature(download: Download?) -> String {
		let inLibrary = app.id.map { _checker.libraryKeys.contains($0) } ?? false
		return "\(app.currentUniqueId)|\(download?.id ?? "-")"
			+ "|\(download.map { String(describing: $0.phase) } ?? "-")"
			+ "|\(_update?.id ?? "-")|\(inLibrary)"
	}

	/// Download progress publishes many times a second;
	/// every pill used to answer each one with a full
	/// signature (update-candidate scan included). Only
	/// this app's download id/phase can change the pill
	/// on that channel, so check just that (dict lookup).
	/// Match against the published list: `$downloads`
	/// fires in willSet, so `_download` (re-reading the
	/// manager) still sees the list WITHOUT the download
	/// that just started, the key never changed, and the
	/// pill stayed on GET for the whole download.
	private func _syncDownloadOnly(in list: [Download]) {
		let download = _downloads.download(for: app, in: list)
			?? _update.flatMap { _downloads.download(for: $0, in: list) }
		let key = "\(download?.id ?? "-")|\(download.map { String(describing: $0.phase) } ?? "-")"
		guard key != _downloadKey else { return }
		_downloadKey = key
		_syncSignature(download: download)
	}

	private func _syncSignature() { _syncSignature(download: _download) }

	private func _syncSignature(download: Download?) {
		let signature = _currentSignature(download: download)
		guard signature != _signature else { return }
		_signature = signature
		_refreshInstalled()
	}

	var body: some View {
		// Read so a signature change re-renders this pill.
		let _ = _signature
		let update = _update
		let download = _download
		let title = update != nil ? String.localized("UPDATE")
			: _isInstalled ? String.localized("OPEN") : String.localized("GET")
		return Group {
			if let download {
				// Clear interactive glass (not flat): only the
				// downloading pill pays for live glass, and it
				// reacts to the pause/resume tap.
				DownloadProgressButton(
					download: download,
					minWidth: style == .onImage ? (compact ? 84 : 96) : 84,
					minHeight: style == .onImage ? (compact ? 38 : 46) : 34,
					ink: style == .standard ? nil : .white)
					.wasmGlassButton(corner: 17, tone: style == .standard ? .adaptive : .onDark)
			} else if let update, !_checker.isAutomatic(update) {
				// Several sources offer it and no rule picks one:
				// UPDATE opens the picker instead of guessing.
				NavigationLink {
					UpdatePickerView(route: UpdateRoute(key: update.id, sourceIDs: nil))
				} label: {
					_pill(String.localized("UPDATE"))
				}
				.buttonStyle(PressableStyle(scale: 0.94))
				.transition(.scale(scale: 0.85).combined(with: .opacity))
			} else {
				Button {
					TelegramHaptics.tap()
					_primaryAction()
				} label: {
					_pill(title)
				}
				.buttonStyle(PressableStyle(scale: 0.94))
				.transition(.scale(scale: 0.85).combined(with: .opacity))
			}
		}
		// GET -> progress -> OPEN/UPDATE morphs with the
		// shared spring (scale/opacity + pill colour only).
		.wasmAnimated(title)
		.wasmAnimated(download != nil)
		.onAppear { _syncSignature() }
		.onReceive(DownloadManager.shared.$downloads.dropFirst()) { _syncDownloadOnly(in: $0) }
		.onReceive(AppUpdateChecker.shared.$updates.dropFirst()) { _ in _syncSignature() }
		.onReceive(AppUpdateChecker.shared.$libraryKeys.dropFirst()) { _ in _syncSignature() }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in _refreshInstalled() }
		.contextMenu { _quickActions }
		.alert(String.localized("Couldn't open that app"), isPresented: Binding(get: { _openFailure != nil }, set: { if !$0 { _openFailure = nil } })) {
			Button(String.localized("OK"), role: .cancel) {}
		} message: {
			Text(_openFailure ?? "")
		}
		.accessibilityLabel(title)
	}

	private var _title: String {
		if _update != nil { return .localized("UPDATE") }
		if _isInstalled { return .localized("OPEN") }
		return .localized("GET")
	}

	private func _pill(_ title: String) -> some View {
		// App Store pill proportions. The old 22pt side padding
		// on a subheadline label made GET ~97pt wide and UPDATE
		// ~110pt — a third of a row, squeezing the name/chips
		// column until rows overflowed the screen edge. Hero
		// (onImage) keeps a slightly larger target.
		HStack(spacing: 6) {
			if _update == nil && !_isInstalled {
				Image(systemName: "arrow.down.circle.fill")
					.font(.wasm(size: style == .onImage ? (compact ? 15 : 17) : 13, weight: .bold))
			}
			Text(title)
				.font(.wasm(size: style == .onImage ? (compact ? 15 : 17) : 13, weight: .bold))
		}
			.lineLimit(1)
			.fixedSize(horizontal: true, vertical: false)
			.foregroundStyle(_update != nil || style != .standard ? Color.white : Color.primary)
			.padding(.horizontal, style == .onImage ? (compact ? 18 : 22) : 14)
			.frame(minWidth: style == .onImage ? (compact ? 84 : 96) : 72,
				   minHeight: style == .onImage ? (compact ? 38 : 46) : 34)
			// Row pills are flat (they scroll by the dozen);
			// the hero pill keeps real clear glass.
			.wasmGlassButton(tone: _update != nil ? .updateGreen : (style == .standard ? .adaptive : .onDark),
							 flat: style != .onImage)
	}

	private func _primaryAction() {
		AppOpener.invalidateInstalledCache()
		_refreshInstalled()
		if let update = _update {
			DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
		} else if _isInstalled {
			_openInstalled()
		} else {
			DownloadManager.shared.startDownload(for: app, from: sourceID)
		}
	}

	/// OPEN via AppOpener (verified private workspace, then
	/// the injected wasmopen- scheme, then the app's own
	/// schemes); failure shows the exact reason. Matches are
	/// the Library entries, so AppOpener tries the signed/PPQ
	/// ID before the source bundleID passed as extra.
	private func _openInstalled() {
		guard let bundleID = app.id else { return }
		let matches = Storage.shared.getAllApps().filter {
			$0.originalIdentifier == bundleID || $0.identifier == bundleID
		}
		AppOpener.open(entries: matches, extraIDs: [bundleID]) { failure in
			guard let failure else { return }
			_openFailure = failure.message
			if let uuid = matches.first?.uuid {
				TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: uuid)
			}
		}
	}

	@ViewBuilder
	private var _quickActions: some View {
		if let download = _download, download.canCancel {
			Button(String.localized("Cancel Download"), systemImage: "xmark.circle", role: .destructive) {
				DownloadManager.shared.cancelDownload(download)
			}
			Divider()
		}
		if _download == nil {
			Button(_title, systemImage: _update != nil ? "arrow.triangle.2.circlepath"
				   : _isInstalled ? "app.badge.checkmark" : "arrow.down.circle") {
				_primaryAction()
			}
			Divider()
		}
		SourceAppMenu(app: app, repository: source, sourceID: sourceID, updateKey: _update?.id)
		if onHideFromHome != nil || onHideSourceFromHome != nil {
			Divider()
			if let onHideFromHome {
				Button(String.localized("Hide from Home"), systemImage: "eye.slash") { onHideFromHome() }
			}
			if let onHideSourceFromHome {
				Button(String.localized("Hide Source from Home"), systemImage: "eye.slash.circle") {
					onHideSourceFromHome()
				}
			}
		}
	}
}

// MARK: - Shared Home pieces (also used by the Updates page)

/// Stable identity + decoded-image cache for Home shelf
/// icons. Icons used to reload/flash on scroll, rebuild and
/// recycle for three compounding reasons:
///
/// 1. The cache key was the raw icon URL, so the same icon
///    arriving with a cache-busting/token query, a different
///    host casing, a fragment, or an App Store size suffix
///    (256x256bb vs 512x512bb) was a brand-new cache entry.
/// 2. The decode width depended on the display size (96 for
///    small icons, 144 for large, size*2 on category tiles),
///    so one icon held several memory-cache entries and each
///    surface re-decoded its own.
/// 3. Decoded icons shared Nuke's memory cache with hero
///    banners and screenshots; those large entries evicted
///    the small icons, so scrolling back found a memory miss
///    and flashed the placeholder while disk/network caught up.
///
/// Fix: one canonical request for every shelf icon (144px,
/// the old large-icon decode), keyed by a normalized URL via
/// `imageIdKey` (the fetch still uses the original URL, so
/// signed/tokenized links keep working), backed by Nuke's
/// memory + disk caches, plus this small dedicated decoded
/// cache that artwork loads cannot evict. A clean URL
/// normalizes to itself, so existing disk entries are reused.
enum HomeIconCache {
	/// Canonical decode width for every shelf icon: covers
	/// the largest Home icon (72pt) at 2x, downsampled once
	/// and shared by every smaller size.
	static let decodeWidth: CGFloat = 144

	private static let _decoded: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		// ~290 icons at 144x144x4; bounded so the pinned
		// shelf working set never pressures the app.
		cache.totalCostLimit = 24 * 1024 * 1024
		cache.countLimit = 320
		return cache
	}()

	/// Query keys that never change the picture: cache
	/// busters and short-lived auth. Size/format keys are
	/// kept — they do change the bytes.
	private static let _volatileQueryKeys: Set<String> = [
		"v", "ver", "version", "t", "ts", "timestamp", "time",
		"cache", "cachebust", "cache_bust", "cb", "_", "rand",
		"random", "token", "access_token", "signature", "sig",
		"expires", "auth",
	]

	/// Memoized normalized keys: key(for:) runs in every
	/// icon's body, and body re-evaluates for every visible
	/// icon on any Home invalidation — URLComponents parsing
	/// plus a regex range scan per icon per render was
	/// steady main-thread tax while scrolling. Bounded;
	/// cleared whole when full (keys re-derive on demand).
	private static let _keyLock = NSLock()
	private static var _keyMemo: [String: String] = [:]

	/// Normalized cache key for an icon URL.
	static func key(for url: URL) -> String {
		let raw = url.absoluteString
		_keyLock.lock()
		if let hit = _keyMemo[raw] {
			_keyLock.unlock()
			return hit
		}
		_keyLock.unlock()
		let key = _normalizedKey(for: url)
		_keyLock.lock()
		if _keyMemo.count >= 1024 { _keyMemo.removeAll() }
		_keyMemo[raw] = key
		_keyLock.unlock()
		return key
	}

	private static func _normalizedKey(for url: URL) -> String {
		guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
		      let host = components.host, !host.isEmpty
		else { return url.absoluteString }
		components.scheme = components.scheme?.lowercased()
		components.host = host.lowercased()
		if (components.scheme == "https" && components.port == 443)
			|| (components.scheme == "http" && components.port == 80) {
			components.port = nil
		}
		components.fragment = nil
		var path = components.percentEncodedPath
		while path.contains("//") {
			path = path.replacingOccurrences(of: "//", with: "/")
		}
		if path.count > 1, path.hasSuffix("/") { path.removeLast() }
		// App Store artwork: .../512x512bb.jpg and
		// .../256x256bb.jpg are the same icon at two sizes;
		// the canonical decode makes them one entry.
		if let range = path.range(
			of: #"/[0-9]+x[0-9]+(bb)?\.(jpg|jpeg|png)$"#,
			options: [.regularExpression, .caseInsensitive]) {
			let ext = path[range].split(separator: ".").last.map(String.init) ?? "jpg"
			path.replaceSubrange(range, with: "/sizebb.\(ext.lowercased())")
		}
		components.percentEncodedPath = path
		let query = (components.queryItems ?? [])
			.filter { !_volatileQueryKeys.contains($0.name.lowercased()) }
			.sorted {
				$0.name == $1.name
					? ($0.value ?? "") < ($1.value ?? "")
					: $0.name < $1.name
			}
		components.queryItems = query.isEmpty ? nil : query
		return components.string ?? url.absoluteString
	}

	/// The one request every shelf icon loads through, so
	/// memory cache, disk cache and task coalescing all see
	/// a single identity per icon.
	static func request(for url: URL, key: String) -> ImageRequest {
		ImageRequest(
			url: url,
			processors: [.resize(width: decodeWidth)],
			userInfo: [.imageIdKey: key])
	}

	/// Synchronous hit for the first frame: dedicated cache
	/// first, then Nuke's memory cache (promoted, so the
	/// next recycle survives artwork-driven eviction).
	static func cachedImage(for url: URL, key: String) -> UIImage? {
		if let hit = _decoded.object(forKey: key as NSString) {
			return hit
		}
		guard let hit = ImagePipeline.shared.cache[request(for: url, key: key)]?.image
		else { return nil }
		store(hit, forKey: key)
		return hit
	}

	static func store(_ image: UIImage, forKey key: String) {
		let width = image.cgImage?.width ?? Int(image.size.width * image.scale)
		let height = image.cgImage?.height ?? Int(image.size.height * image.scale)
		_decoded.setObject(image, forKey: key as NSString,
						   cost: max(1, width * height * 4))
	}
}

/// Downscaled, cached app icon with the App Store corner
/// radius. The image is seeded synchronously from cache on
/// every (re)creation — scroll recycle, section rebuild,
/// snapshot-to-live swap — so a known icon never flashes
/// its placeholder; only a genuinely new icon loads, once,
/// through the shared pipeline (memory + disk).
struct HomeAppIcon: View {
	let url: URL?
	var size: CGFloat = 54
	/// Category tiles: letter on white instead of the grey
	/// placeholder while (or if) the icon cannot load.
	var fallbackLetter: String?

	/// Last loaded image, tagged with its cache key so a
	/// recycled view can never paint the previous app's
	/// icon, and a rebuild with a URL variant of the same
	/// icon (same key) keeps painting without a reload.
	@State private var _loaded: (key: String, image: UIImage)?

	var body: some View {
		let key = url.map(HomeIconCache.key(for:))
		let image = _loaded.flatMap { $0.key == key ? $0.image : nil }
			?? url.flatMap { cached in
				key.flatMap { HomeIconCache.cachedImage(for: cached, key: $0) }
			}
		Group {
			if let image {
				Image(uiImage: image).resizable().scaledToFill()
			} else {
				_placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
		.task(id: key) {
			guard let url, let key, image == nil else { return }
			// Unstructured on purpose: scrolling past must not
			// cancel the load before it reaches the caches,
			// or fast scrolls leave every icon uncached and
			// the next pass reloads them all again. Nuke
			// coalesces duplicates and bounds concurrency;
			// the result lands in the dedicated cache even
			// if this view is already gone.
			let request = HomeIconCache.request(for: url, key: key)
			let load = Task { try? await ImagePipeline.shared.image(for: request) }
			guard let loaded = await load.value else { return }
			HomeIconCache.store(loaded, forKey: key)
			_loaded = (key, loaded)
		}
	}

	private var _placeholder: some View {
		ZStack {
			if let fallbackLetter {
				Color.white.opacity(0.92)
				Text(fallbackLetter)
					.font(.wasm(size: size * 0.44, weight: .heavy))
					.foregroundStyle(.black.opacity(0.55))
			} else {
				Color.secondary.opacity(0.18)
				Image(systemName: "app.dashed")
					.foregroundStyle(.secondary)
			}
		}
	}
}

/// Home cards are containers, not buttons: clear glass
/// harmonious with the page (surface only: cards contain
/// real buttons, so the glass itself must not react to
/// touches).
struct HomeGlass: ViewModifier {
	let corner: CGFloat
	var tone: WasmGlassTone = .adaptiveSurface
	func body(content: Content) -> some View {
		content.modifier(WasmGlassButton(corner: corner, interactive: false,
										 tone: tone))
	}
}

extension View {
	func homeGlass(corner: CGFloat, tone: WasmGlassTone = .adaptiveSurface) -> some View {
		modifier(HomeGlass(corner: corner, tone: tone))
	}
}

/// Clear interactive Liquid Glass button — the standing
/// button style for the whole app, harmonious with the
/// background behind it, never solid white/black.
/// `.clear.interactive()` on iOS 26, clear ultra-thin
/// material before that, over only the tone's translucent
/// wash (see `WasmGlassTone.wash`). Text/icon colour is
/// adaptive primary ink, or white over dark artwork.
/// `interactive: false` is for static containers
/// (selection bars, chip groups, info pills).
/// `emphasized` adds a monochrome ring — with no tint fill,
/// ring + adaptive text is the selected/prominent state.
struct WasmGlassButton: ViewModifier {
	var corner: CGFloat = 16
	var interactive: Bool = true
	var emphasized: Bool = false
	var tone: WasmGlassTone = .adaptive
	/// Flat surface instead of live glass/material, for
	/// buttons that scroll in rows/shelves (GET pills,
	/// chips): a glassEffect/material per visible row is a
	/// backdrop blur pass per row, which hitches scrolling.
	var flat: Bool = false

	/// Glass Transparency slider (Settings > Appearance):
	/// 0 frosted, 1 fully clear. Injected at the root, so
	/// every glass button/container restyles live.
	@Environment(\.glassClarity) private var _clarity

	private var _shape: RoundedRectangle {
		RoundedRectangle(cornerRadius: corner, style: .continuous)
	}

	func body(content: Content) -> some View {
		if flat || !interactive {
			// Scrolling containers (cards/rows) get a flat
			// translucent surface, not live glass: a
			// glassEffect/material per card is a backdrop
			// blur+refraction pass for every visible row,
			// which is what made browsing hitch on
			// iPhone 12. Buttons (interactive) keep the
			// real clear Liquid Glass below. The frost
			// layer is a plain fill, so the slider's
			// frosted end costs no blur pass either; at
			// fully clear only the rim remains.
			content
				.foregroundStyle(tone.foreground)
				.background {
					ZStack {
						_shape.fill(Color(.systemBackground)
							.opacity(GlassTransparency.frostOpacity(_clarity)))
						_shape.fill(tone.wash(clarity: _clarity))
					}
				}
				.overlay(_shape.strokeBorder(tone.edge(clarity: _clarity), lineWidth: 0.7))
				.overlay(_ring)
				.contentShape(_shape)
		} else {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			// Real Liquid Glass, driven continuously by
			// the slider: `.regular` tinted towards the
			// page colour on the frosted half, `.clear`
			// on the clear half, and the continuous
			// surface frost underneath either way (plain
			// fill, no extra blur pass), so every step
			// of the slider visibly changes the button —
			// `.clear` alone is constant and read as a
			// dead slider.
			let glass: Glass = _clarity < 0.5
				? .regular.tint(Color(.systemBackground)
					.opacity((0.5 - _clarity) * 0.9))
				: .clear
			content
				.foregroundStyle(tone.foreground)
				.background {
					ZStack {
						_shape.fill(Color(.systemBackground)
							.opacity(tone.isSignal ? 0 : GlassTransparency.surfaceFrost(_clarity)))
						_shape.fill(tone.wash(clarity: _clarity))
					}
				}
				.glassEffect(interactive ? glass.interactive() : glass,
							 in: .rect(cornerRadius: corner))
				.overlay(_shape.strokeBorder(tone.edge(clarity: _clarity), lineWidth: 0.7))
				.overlay(_ring)
				.contentShape(_shape)
		} else { _material(content) }
		#else
		_material(content)
		#endif
		}
	}

	@ViewBuilder
	private var _ring: some View {
		if emphasized {
			_shape.strokeBorder(tone.foreground.opacity(0.55), lineWidth: 1.5)
		}
	}

	private func _material(_ content: Content) -> some View {
		content
			.foregroundStyle(tone.foreground)
			.background {
				ZStack {
					if let material = GlassTransparency.material(_clarity) {
						_shape.fill(material)
					}
					_shape.fill(tone.wash(clarity: _clarity))
				}
			}
			.overlay(_shape.strokeBorder(tone.edge(clarity: _clarity), lineWidth: 0.7))
			.overlay(_ring)
			.contentShape(_shape)
	}
}

extension View {
	func wasmGlassButton(corner: CGFloat = 16, emphasized: Bool = false,
						 tone: WasmGlassTone = .adaptive,
						 flat: Bool = false) -> some View {
		modifier(WasmGlassButton(corner: corner, emphasized: emphasized,
								 tone: tone, flat: flat))
	}

	/// Clear glass surface for non-button containers,
	/// harmonious with the page behind it.
	func wasmGlassSurface(corner: CGFloat = 16, tone: WasmGlassTone = .adaptiveSurface) -> some View {
		modifier(WasmGlassButton(corner: corner, interactive: false, tone: tone))
	}
}

/// The same clear glass as a ButtonStyle, replacing
/// `.bordered` / `.borderedProminent` (accent/grey fills)
/// everywhere. `padded: false` for labels that already carry
/// their own frame/padding (full-width sheet actions).
struct WasmGlassActionStyle: ButtonStyle {
	var corner: CGFloat = 14
	var padded: Bool = true
	var emphasized: Bool = false
	var tone: WasmGlassTone = .adaptive

	@Environment(\.isEnabled) private var _isEnabled

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.foregroundStyle(tone.foreground)
			.padding(.horizontal, padded ? 16 : 0)
			.padding(.vertical, padded ? 10 : 0)
			.wasmGlassButton(corner: corner, emphasized: emphasized, tone: tone)
			// No press scale/opacity animation (post-v6.8:
			// the shared motion pass is off app-wide, see
			// WasmMotion.swift). Disabled dimming stays —
			// it is state, not motion.
			.opacity(_isEnabled ? 1 : 0.35)
	}
}

extension ButtonStyle where Self == WasmGlassActionStyle {
	/// Clear glass action button with standard padding.
	static var wasmGlass: WasmGlassActionStyle { WasmGlassActionStyle() }

	static func wasmGlass(corner: CGFloat = 14, padded: Bool = true,
						  emphasized: Bool = false,
						  tone: WasmGlassTone = .adaptive) -> WasmGlassActionStyle {
		WasmGlassActionStyle(corner: corner, padded: padded,
							 emphasized: emphasized, tone: tone)
	}
}

/// Clear interactive Liquid Glass circle, like the App Store
/// profile button. Pass `interactive: false` when the circle
/// is decoration inside another button (glass-on-glass must
/// not both react), and `tone: .onDark` over hero artwork.
struct ClearGlassCircle: ViewModifier {
	var interactive: Bool = true
	var tone: WasmGlassTone = .adaptive

	@Environment(\.glassClarity) private var _clarity

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			let glass: Glass = _clarity < 0.5
				? .regular.tint(Color(.systemBackground)
					.opacity((0.5 - _clarity) * 0.9))
				: .clear
			content
				.foregroundStyle(tone.foreground)
				.background {
					ZStack {
						Circle().fill(Color(.systemBackground)
							.opacity(GlassTransparency.surfaceFrost(_clarity)))
						Circle().fill(tone.wash(clarity: _clarity))
					}
				}
				.glassEffect(interactive ? glass.interactive() : glass, in: .circle)
				.overlay(Circle().strokeBorder(tone.edge(clarity: _clarity), lineWidth: 0.7))
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}
	private func _material(_ content: Content) -> some View {
		content
			.foregroundStyle(tone.foreground)
			.background {
				ZStack {
					if let material = GlassTransparency.material(_clarity) {
						Circle().fill(material)
					}
					Circle().fill(tone.wash(clarity: _clarity))
				}
			}
			.overlay(Circle().strokeBorder(tone.edge(clarity: _clarity), lineWidth: 0.7))
			.shadow(color: .black.opacity(0.12 * GlassTransparency.edgeScale(_clarity)), radius: 8, y: 4)
	}
}
