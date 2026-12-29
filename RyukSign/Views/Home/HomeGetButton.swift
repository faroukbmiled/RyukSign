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
import NukeUI
import NimbleExtensions


// MARK: - Odysseus midnight theme (adapted, GPL-3.0; see README credits)
/// Pure black page, very dark navy cards, hairline borders — the
/// Odysseus Discover look, adapted to iOS 16 and WasmSign features.
/// Install / OPEN / GET / UPDATE label colour, inverted
/// against the page: pure black text on the light glass in
/// dark mode, pure white text on the dark glass in light
/// mode. Over hero artwork the pill is light glass with
/// black text — the hero scrim is dark in both modes.
extension Color {
    static let wasmAction = Color(UIColor {
        $0.userInterfaceStyle == .dark ? .black : .white
    })
    /// The button glass itself, inverted against the page:
    /// white in dark mode, black in light mode. Clear glass
    /// alone took on whatever grey/colour sat behind it, so
    /// the pill never actually read as the agreed
    /// white/black glass.
    static let wasmGlassSurface = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 1)
            : UIColor(white: 0.04, alpha: 1)
    })
    /// Static containers (cards, bars, info surfaces) are
    /// not buttons: they keep matching the page — black in
    /// dark mode, white in light — with primary text, so
    /// only the buttons on them invert.
    static let wasmGlassContainerSurface = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(white: 0.04, alpha: 1)
            : UIColor(white: 1, alpha: 1)
    })
}

/// Which page a glass button sits on. `adaptive` is the
/// button pair, inverted against the system mode (black
/// glass + white text in light, white glass + black text
/// in dark); `adaptiveSurface` is the container pair that
/// matches the page; `onDark` pins a button over dark
/// artwork to light glass + black text, while
/// `onDarkSurface` keeps a container over dark artwork
/// black with white content.
enum WasmGlassTone {
    case adaptive, adaptiveSurface, onDark, onDarkSurface, updateGreen, updateYellow

    var surface: Color {
        switch self {
        case .adaptive: .wasmGlassSurface
        case .adaptiveSurface: .wasmGlassContainerSurface
        case .onDark: .white
        case .onDarkSurface: .black
        case .updateGreen: Color(red: 0.16, green: 0.78, blue: 0.42)
        case .updateYellow: Color(red: 1.0, green: 0.84, blue: 0.20)
        }
    }

    var foreground: Color {
        switch self {
        case .adaptive: .wasmAction
        case .adaptiveSurface: .primary
        case .onDark: .black
        case .onDarkSurface: .white
        case .updateGreen: .white
        case .updateYellow: .black
        }
    }

    var edge: Color {
        switch self {
        case .adaptive: Color.wasmAction.opacity(0.14)
        case .adaptiveSurface: Color.primary.opacity(0.14)
        case .onDark: Color.black.opacity(0.14)
        case .onDarkSurface: Color.white.opacity(0.30)
        case .updateGreen: Color.green.opacity(0.45)
        case .updateYellow: Color.orange.opacity(0.55)
        }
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
	/// Extra Home-only quick actions (hide app/source from Home).
	var onHideFromHome: (() -> Void)?
	var onHideSourceFromHome: (() -> Void)?

	enum Style {
		/// Clear glass rounded rectangle, primary text.
		case standard
		/// Clear glass over hero artwork, white text.
		case onImage
	}

	@ObservedObject private var _downloads = DownloadManager.shared
	@ObservedObject private var _checker = AppUpdateChecker.shared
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
		let ids = Storage.shared.getAllApps()
			.filter { $0.originalIdentifier == bundleID || $0.identifier == bundleID }
			.flatMap { [$0.identifier, $0.originalIdentifier].compactMap { $0 } } + [bundleID]
		_isInstalled = AppOpener.isInstalled(anyOf: ids)
	}

	private var _download: Download? {
		_downloads.getDownload(by: app.currentUniqueId)
			?? _update.flatMap { _downloads.download(for: $0) }
	}

	var body: some View {
		let update = _update
		let download = _download
		let title = update != nil ? String.localized("UPDATE")
			: _isInstalled ? String.localized("OPEN") : String.localized("GET")
		return Group {
			if let download {
				DownloadProgressButton(download: download)
					.frame(minWidth: 72, minHeight: 34)
					.wasmGlassButton()
			} else if let update, !_checker.isAutomatic(update) {
				// Several sources offer it and no rule picks one:
				// UPDATE opens the picker instead of guessing.
				NavigationLink {
					UpdatePickerView(route: UpdateRoute(key: update.id, sourceIDs: nil))
				} label: {
					_pill(String.localized("UPDATE"))
				}
				.buttonStyle(PressableStyle(scale: 0.94))
			} else {
				Button {
					TelegramHaptics.tap()
					_primaryAction()
				} label: {
					_pill(title)
				}
				.buttonStyle(PressableStyle(scale: 0.94))
			}
		}
		.onAppear { _refreshInstalled() }
		.onChange(of: _checker.libraryKeys) { _ in _refreshInstalled() }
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
					.font(.wasm(style == .onImage ? .subheadline : .footnote).weight(.bold))
			}
			Text(title)
				.font(.wasm(style == .onImage ? .subheadline : .footnote).weight(.bold))
		}
			.lineLimit(1)
			.fixedSize(horizontal: true, vertical: false)
			.foregroundStyle(_update != nil ? Color.white : (style == .onImage ? Color.black : Color.wasmAction))
			.padding(.horizontal, style == .onImage ? 20 : 14)
			.frame(minWidth: style == .onImage ? 88 : 72,
				   minHeight: style == .onImage ? 42 : 34)
			.wasmGlassButton(tone: _update != nil ? .updateGreen : (style == .onImage ? .onDark : .adaptive))
	}

	private func _primaryAction() {
		_refreshInstalled()
		if let update = _update {
			DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
		} else if _isInstalled {
			_openInstalled()
		} else {
			DownloadManager.shared.startDownload(for: app, from: sourceID)
		}
	}

	/// OPEN: private workspace first, then the app's URL schemes;
	/// failure shows the exact reason.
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

/// Downscaled, cached app icon with the App Store corner radius.
struct HomeAppIcon: View {
	let url: URL?
	var size: CGFloat = 54

	var body: some View {
		Group {
			if let url {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						_placeholder
					}
				}
				.processors([.resize(width: size * 3)])
			} else {
				_placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
				.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
		)
	}

	private var _placeholder: some View {
		ZStack {
			Color.secondary.opacity(0.18)
			Image(systemName: "app.dashed")
				.foregroundStyle(.secondary)
		}
	}
}

/// Home cards are containers, not buttons: page-matching
/// white/black clear glass (surface only: cards contain
/// real buttons, so the glass itself must not react to
/// touches), while the buttons on them invert.
struct HomeGlass: ViewModifier {
	let corner: CGFloat
	func body(content: Content) -> some View {
		content.modifier(WasmGlassButton(corner: corner, interactive: false,
										 tone: .adaptiveSurface))
	}
}

extension View {
	func homeGlass(corner: CGFloat) -> some View { modifier(HomeGlass(corner: corner)) }
}

/// White/black clear Liquid Glass button — the standing
/// button style for the whole app, inverted against the
/// page. `.clear.interactive()` on iOS 26, clear
/// ultra-thin material before that, over a translucent
/// black (light mode) / white (dark mode) ground so the
/// button itself is black/white glass on any page instead
/// of borrowing the grey/colour behind it. Text is the
/// opposite monochrome: white on the black glass, black
/// on the white glass. `interactive: false` is for static
/// containers (selection bars, chip groups, info pills),
/// which use the page-matching surface tone instead.
/// `emphasized` adds a monochrome ring — with no tint fill,
/// ring + black/white text is the selected/prominent state.
struct WasmGlassButton: ViewModifier {
	var corner: CGFloat = 16
	var interactive: Bool = true
	var emphasized: Bool = false
	var tone: WasmGlassTone = .adaptive

	func body(content: Content) -> some View {
		if !interactive {
			// Scrolling containers (cards/rows) get a flat
			// translucent surface, not live glass: a
			// glassEffect/material per card is a backdrop
			// blur+refraction pass for every visible row,
			// which is what made browsing hitch on
			// iPhone 12. Buttons (interactive) keep the
			// real clear Liquid Glass below.
			content
				.foregroundStyle(tone.foreground)
				.background(tone.surface.opacity(0.78),
							in: RoundedRectangle(cornerRadius: corner, style: .continuous))
				.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
					.strokeBorder(tone.edge, lineWidth: 0.7))
				.overlay(_ring)
				.contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
		} else {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content
				.foregroundStyle(tone.foreground)
				.background(tone.surface.opacity(0.55),
							in: RoundedRectangle(cornerRadius: corner, style: .continuous))
				.glassEffect(interactive ? Glass.clear.interactive() : Glass.clear,
							 in: .rect(cornerRadius: corner))
				.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
					.strokeBorder(tone.edge, lineWidth: 0.7))
				.overlay(_ring)
				.contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
		} else { _material(content) }
		#else
		_material(content)
		#endif
		}
	}

	@ViewBuilder
	private var _ring: some View {
		if emphasized {
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(tone.foreground.opacity(0.55), lineWidth: 1.5)
		}
	}

	private func _material(_ content: Content) -> some View {
		content
			.foregroundStyle(tone.foreground)
			.background {
				ZStack {
					RoundedRectangle(cornerRadius: corner, style: .continuous)
						.fill(.ultraThinMaterial)
					RoundedRectangle(cornerRadius: corner, style: .continuous)
						.fill(tone.surface.opacity(0.55))
				}
			}
			.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(tone.edge, lineWidth: 0.7))
			.overlay(_ring)
			.contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
	}
}

extension View {
	func wasmGlassButton(corner: CGFloat = 16, emphasized: Bool = false,
						 tone: WasmGlassTone = .adaptive) -> some View {
		modifier(WasmGlassButton(corner: corner, emphasized: emphasized, tone: tone))
	}

	/// Page-matching clear glass surface for non-button
	/// containers; only the buttons inside them invert.
	func wasmGlassSurface(corner: CGFloat = 16, tone: WasmGlassTone = .adaptiveSurface) -> some View {
		modifier(WasmGlassButton(corner: corner, interactive: false, tone: tone))
	}
}

/// The same white/black glass as a ButtonStyle, replacing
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
			.opacity(_isEnabled ? 1 : 0.35)
			.scaleEffect(configuration.isPressed ? 0.97 : 1)
			.animation(.spring(response: 0.28, dampingFraction: 0.7),
					   value: configuration.isPressed)
	}
}

extension ButtonStyle where Self == WasmGlassActionStyle {
	/// White/black glass action button with standard padding.
	static var wasmGlass: WasmGlassActionStyle { WasmGlassActionStyle() }

	static func wasmGlass(corner: CGFloat = 14, padded: Bool = true,
						  emphasized: Bool = false,
						  tone: WasmGlassTone = .adaptive) -> WasmGlassActionStyle {
		WasmGlassActionStyle(corner: corner, padded: padded,
							 emphasized: emphasized, tone: tone)
	}
}

/// White/black clear Liquid Glass circle, like the App Store
/// profile button. Pass `interactive: false` when the circle
/// is decoration inside another button (glass-on-glass must
/// not both react), and `tone: .onDark` over hero artwork.
struct ClearGlassCircle: ViewModifier {
	var interactive: Bool = true
	var tone: WasmGlassTone = .adaptive

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content
				.foregroundStyle(tone.foreground)
				.background(tone.surface.opacity(0.55), in: Circle())
				.glassEffect(interactive ? Glass.clear.interactive() : Glass.clear, in: .circle)
				.overlay(Circle().strokeBorder(tone.edge, lineWidth: 0.7))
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
					Circle().fill(.ultraThinMaterial)
					Circle().fill(tone.surface.opacity(0.55))
				}
			}
			.overlay(Circle().strokeBorder(tone.edge, lineWidth: 0.7))
			.shadow(color: .black.opacity(0.12), radius: 8, y: 4)
	}
}
