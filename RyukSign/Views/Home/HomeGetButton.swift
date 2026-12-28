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
/// Install / OPEN / GET / UPDATE label colour: pure black on
/// light pages, pure white on dark pages (Color.primary is
/// exactly that pair), so the clear-glass pill always sits
/// harmoniously on the page behind it in either mode. Over
/// hero artwork the pill stays white — the hero scrim is
/// dark in both modes.
extension Color {
    static let wasmAction = Color.primary
}

enum WasmHomeTheme {
    static let midnight = Color(UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(red:0.949,green:0.957,blue:0.973,alpha:1) })
    static let navy = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red:0.024,green:0.039,blue:0.078,alpha:1) : .white })
    static let navyRaised = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red:0.043,green:0.071,blue:0.133,alpha:1) : UIColor(red:0.910,green:0.929,blue:0.961,alpha:1) })
    static let hairline = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.06) : UIColor.black.withAlphaComponent(0.07) })
    static let cardRadius: CGFloat = 22
    static let chipRadius: CGFloat = 14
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
		guard let bundleID = app.id else { return nil }
		return _checker.updates.first { $0.id == bundleID }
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
					_pill(.localized("UPDATE"))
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
		.alert(.localized("Couldn't open that app"), isPresented: Binding(get: { _openFailure != nil }, set: { if !$0 { _openFailure = nil } })) {
			Button(.localized("OK"), role: .cancel) {}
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
		Text(title)
			.font(.system(style == .onImage ? .subheadline : .footnote,
						  design: .rounded).weight(.bold))
			.lineLimit(1)
			.fixedSize(horizontal: true, vertical: false)
			.foregroundStyle(style == .onImage ? Color.white : Color.wasmAction)
			.padding(.horizontal, style == .onImage ? 20 : 14)
			.frame(minWidth: style == .onImage ? 88 : 72,
				   minHeight: style == .onImage ? 42 : 34)
			.wasmGlassButton()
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
				Button(.localized("Hide from Home"), systemImage: "eye.slash") { onHideFromHome() }
			}
			if let onHideSourceFromHome {
				Button(.localized("Hide Source from Home"), systemImage: "eye.slash.circle") {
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

/// Same glass look as telegramGlass, minus the per-card shadow: Home has
/// dozens of cards on screen and shadow rendering was a scroll cost.
struct HomeGlass: ViewModifier {
	let corner: CGFloat
	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular, in: .rect(cornerRadius: corner))
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}
	private func _material(_ content: Content) -> some View {
		content
			.background(WasmHomeTheme.navy, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(WasmHomeTheme.hairline, lineWidth: 1))
	}
}

extension View {
	func homeGlass(corner: CGFloat) -> some View { modifier(HomeGlass(corner: corner)) }
}

/// Real clear Liquid Glass button: `.clear.interactive()` on
/// iOS 26, clear ultra-thin material before that. No tint, no
/// gradient, no fake highlight — the system glass does the work.
/// `interactive: false` is for static containers (selection bars,
/// chip groups, info pills): clear glass that must not react to
/// touches meant for the real buttons inside it. `emphasized`
/// adds a monochrome ring (black in light mode, white in
/// dark) — with clear glass and no tint fill, ring + adaptive
/// black/white text is the selected/prominent state.
struct WasmGlassButton: ViewModifier {
	var corner: CGFloat = 16
	var interactive: Bool = true
	var emphasized: Bool = false

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content
				.glassEffect(interactive ? Glass.clear.interactive() : Glass.clear,
							 in: .rect(cornerRadius: corner))
				// Adaptive hairline: black edge on light pages,
				// white edge on dark — clear glass alone can
				// vanish into a same-tone page.
				.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
					.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7))
				.overlay(_ring)
				.contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}

	@ViewBuilder
	private var _ring: some View {
		if emphasized {
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(Color.wasmAction.opacity(0.55), lineWidth: 1.5)
		}
	}

	private func _material(_ content: Content) -> some View {
		content
			.background(.ultraThinMaterial,
						in: RoundedRectangle(cornerRadius: corner, style: .continuous))
			// Primary hairline, not white: a white edge is invisible
			// on the light-mode surfaces these buttons mostly sit on.
			.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7))
			.overlay(_ring)
			.contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
	}
}

extension View {
	func wasmGlassButton(corner: CGFloat = 16, emphasized: Bool = false) -> some View {
		modifier(WasmGlassButton(corner: corner, emphasized: emphasized))
	}

	/// Clear glass surface for non-button containers.
	func wasmGlassSurface(corner: CGFloat = 16) -> some View {
		modifier(WasmGlassButton(corner: corner, interactive: false))
	}
}

/// Clear Liquid Glass circle, like the App Store profile button.
/// Pass `interactive: false` when the circle is decoration inside
/// another button (glass-on-glass must not both react).
struct ClearGlassCircle: ViewModifier {
	var interactive: Bool = true

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(interactive ? Glass.clear.interactive() : Glass.clear, in: .circle)
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}
	private func _material(_ content: Content) -> some View {
		content
			.background(.ultraThinMaterial, in: Circle())
			.overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7))
			.shadow(color: .black.opacity(0.12), radius: 8, y: 4)
	}
}
