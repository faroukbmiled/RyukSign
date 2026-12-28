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
import AltSourceKit
import NukeUI
import NimbleExtensions


// MARK: - Odysseus midnight theme (adapted, GPL-3.0; see README credits)
/// Pure black page, very dark navy cards, hairline borders — the
/// Odysseus Discover look, adapted to iOS 16 and WasmSign features.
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
		/// Gray capsule with accent text, like the App Store.
		case standard
		/// White capsule for use over hero artwork.
		case onImage
	}

	@ObservedObject private var _downloads = DownloadManager.shared
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@State private var _openFailed = false

	private var _update: AppUpdate? {
		guard let bundleID = app.id else { return nil }
		return _checker.updates.first { $0.id == bundleID }
			?? _checker.updates.first { update in
				update.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId }
			}
	}

	private var _isInLibrary: Bool {
		guard let bundleID = app.id, _checker.libraryKeys.contains(bundleID) else { return false }
		// OPEN only when actually installed; a signed copy sitting
		// in Library alone must show GET, not a failing OPEN.
		let ids = Storage.shared.getAllApps()
			.filter { $0.originalIdentifier == bundleID || $0.identifier == bundleID }
			.flatMap { [$0.identifier, $0.originalIdentifier].compactMap { $0 } } + [bundleID]
		return ids.contains { UIApplication.isAppInstalled(with: $0) }
	}

	private var _download: Download? {
		_downloads.getDownload(by: app.currentUniqueId)
			?? _update.flatMap { _downloads.download(for: $0) }
	}

	var body: some View {
		Group {
			if let download = _download {
				DownloadProgressButton(download: download)
					.frame(minWidth: 82, minHeight: 40)
					.background(
						style == .onImage ? Color.white : WasmHomeTheme.navyRaised,
						in: Capsule()
					)
			} else if let update = _update, !_checker.isAutomatic(update) {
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
					_pill(_title)
				}
				.buttonStyle(PressableStyle(scale: 0.94))
			}
		}
		.contextMenu { _quickActions }
		.alert(.localized("Couldn't open that app"), isPresented: $_openFailed) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(.localized("It may not be installed anymore. Showing it in your Library instead."))
		}
		.accessibilityLabel(_title)
	}

	private var _title: String {
		if _update != nil { return .localized("UPDATE") }
		if _isInLibrary { return .localized("OPEN") }
		return .localized("GET")
	}

	private func _pill(_ title: String) -> some View {
		Text(title)
			.font(.system(.subheadline, design: .rounded).weight(.bold))
			.foregroundStyle(style == .onImage ? Color.black : Color.accentColor)
			.padding(.horizontal, 22)
			.frame(minWidth: 82, minHeight: 40)
			.background(
				style == .onImage ? Color.white : WasmHomeTheme.navyRaised,
				in: Capsule()
			)
			.contentShape(Capsule())
	}

	private func _primaryAction() {
		if let update = _update {
			DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
		} else if _isInLibrary {
			_openInstalled()
		} else {
			DownloadManager.shared.startDownload(for: app, from: sourceID)
		}
	}

	/// OPEN: launch the signed copy when there is one; otherwise show
	/// the library entry (an imported IPA can't be launched).
	private func _openInstalled() {
		guard let bundleID = app.id else { _openFailed = true; return }
		let matches = Storage.shared.getAllApps().filter {
			$0.originalIdentifier == bundleID || $0.identifier == bundleID
		}
		// Signed copy first; try every identifier it may be installed
		// under (signed id, original id, source bundle id).
		var candidates: [String] = []
		for entry in matches.sorted(by: { $0.isSigned && !$1.isSigned }) {
			for id in [entry.identifier, entry.originalIdentifier] {
				if let id, !id.isEmpty, !candidates.contains(id) { candidates.append(id) }
			}
		}
		if !candidates.contains(bundleID) { candidates.append(bundleID) }
		for id in candidates where UIApplication.openApp(with: id) { return }
		// Never fail silently: say so and show the Library entry.
		_openFailed = true
		if let uuid = matches.first?.uuid {
			TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: uuid)
		}
	}

	@ViewBuilder
	private var _quickActions: some View {
		if _download == nil {
			Button(_title, systemImage: _update != nil ? "arrow.triangle.2.circlepath"
				   : _isInLibrary ? "app.badge.checkmark" : "arrow.down.circle") {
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

/// Clear Liquid Glass circle, like the App Store profile button.
struct ClearGlassCircle: ViewModifier {
	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.clear.interactive(), in: .circle)
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}
	private func _material(_ content: Content) -> some View {
		content
			.background(.ultraThinMaterial, in: Circle())
			.overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7))
			.shadow(color: .black.opacity(0.12), radius: 8, y: 4)
	}
}
