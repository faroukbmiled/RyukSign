//
//  LibraryCellView.swift
//  RyukSign
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import Combine
import NimbleExtensions
import NimbleViews

/// The three Library row shapes: A clean (native rows, one
/// meta line + inline days status), B boxed cards, C chips. Clean
/// is the default (new storage key again for the clean
/// Library, so a saved boxed/chips choice resets to clean
/// once — Cards/Chips stay selectable in Settings);
/// the Settings picker (Appearance > Library) switches live.
enum LibraryRowStyle: String, CaseIterable {
	case clean
	case cards
	case chips

	static let key = "WasmSign.libraryRowStyle.clean"

	var title: String {
		switch self {
		case .clean: .localized("Clean")
		case .cards: .localized("Cards")
		case .chips: .localized("Chips")
		}
	}
}

// MARK: - View
struct LibraryCellView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Environment(\.verticalSizeClass) private var verticalSizeClass
	@Environment(\.editMode) private var editMode
	@AppStorage("RyukSign.libraryShowsBundleID") private var _showsBundleID = true

	/// Fetched once per render and passed to the chip: the old
	/// certInfo/certRevoked pair hit storage twice per cell.
	private var _certificate: CertificatePair? {
		app.isSigned ? Storage.shared.getCertificate(from: app) : nil
	}

	@ObservedObject private var _offload = AppOffload.shared
	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	@Binding var selectedAppUUIDs: Set<String>
	var isHighlighted: Bool = false
	var update: AppUpdate?
	var onUpdate: ((AppUpdate) -> Void)?
	var onSelectMore: (() -> Void)?
	var size: Int64?
	@State private var _openFailure: String?
	/// OPEN only when iOS says a copy is actually installed
	/// (signed ID or original ID); otherwise Sign/Install stays.
	/// Resolved into state (not computed in body): the check
	/// asks LSApplicationProxy too, because
	/// `applicationIsInstalled:` alone no longer answers on
	/// current iOS — that is why installed apps showed
	/// Install here while app detail showed OPEN. Refreshed
	/// on appear and on return to foreground, so installing
	/// flips Install to OPEN without relaunching.
	@State private var _isInstalled = false
	/// True only when this app actually carries `.dylib`s
	/// (root / Frameworks flat scan, cached, off-main) —
	/// gates the Extract Dylibs menu item.
	@State private var _hasDylibs = false
	@State private var _showExtractPrompt = false
	private func _scanDylibs() {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else {
			_hasDylibs = false
			return
		}
		let uuid = app.uuid
		Task.detached(priority: .utility) {
			let found = !TweakExtractor.dylibs(inApp: appURL).isEmpty
			await MainActor.run {
				if app.uuid == uuid { _hasDylibs = found }
			}
		}
	}
	/// Extract Dylibs: copy every dylib (+ companion filter
	/// plist) out of the app, detached so the Library never
	/// hangs; the prompt chooses Saved Tweaks (one tweak per
	/// dylib) or Files (export picker).
	private enum _ExtractDestination { case tweaks, files }
	private func _extractDylibs(to destination: _ExtractDestination) {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else {
			Toast.error(String.localized("Couldn't open that app"))
			return
		}
		Task.detached(priority: .utility) {
			let result = try? TweakExtractor.stageDylibs(inApp: appURL)
			await MainActor.run {
				guard let result, !result.staged.isEmpty else {
					if let result { try? FileManager.default.removeItem(at: result.workDir) }
					Toast.error(String.localized("No dylibs were found inside this app"))
					return
				}
				if destination == .files {
					// Export picker copies out (asCopy);
					// clean the staged folder when it ends.
					let workDir = result.workDir
					DocumentPicker.export(result.staged.flatMap { $0.files }) {
						try? FileManager.default.removeItem(at: workDir)
					}
					return
				}
				var added = 0
				for item in result.staged
				where TweakManager.shared.addTweak(name: item.name, fromFiles: item.files) != nil {
					added += 1
				}
				try? FileManager.default.removeItem(at: result.workDir)
				if added == 0 {
					Toast.error(String.localized("Couldn't import tweak"))
				} else if added == 1 {
					Toast.success(String.localized("Extracted %@ to Saved Tweaks", arguments: result.staged[0].name),
								  systemImage: "wrench.and.screwdriver.fill")
				} else {
					Toast.success(String.localized("Extracted %lld dylibs to Saved Tweaks", arguments: added),
								  systemImage: "wrench.and.screwdriver.fill")
				}
			}
		}
	}
	/// In-flight download of this row's update, so the
	/// UPDATE pill shows live progress like Home's GET
	/// instead of staying tappable-looking UPDATE.
	@State private var _updateDownload: Download?
	private func _syncUpdateDownload() {
		let found = update.flatMap { DownloadManager.shared.download(for: $0) }
		if found?.id != _updateDownload?.id { _updateDownload = found }
	}
	@AppStorage(LibraryRowStyle.key)
	private var _rowStyleRaw = LibraryRowStyle.clean.rawValue
	private var _rowStyle: LibraryRowStyle {
		LibraryRowStyle(rawValue: _rowStyleRaw) ?? .clean
	}

	private func _refreshInstalled() {
		// Off-main, coalesced: asking LaunchServices here
		// synchronously from every visible cell on
		// didBecomeActive was the resume hang. Last state
		// stays on screen until the answer lands.
		let uuid = app.uuid
		AppOpener.refreshInstalled(
			anyOf: [app.identifier, app.originalIdentifier].compactMap { $0 }
		) { installed in
			if app.uuid == uuid { _isInstalled = installed }
		}
	}
	
	// MARK: Selections
	private var _isSelected: Bool {
		guard let uuid = app.uuid else { return false }
		return selectedAppUUIDs.contains(uuid)
	}
	
	private func _toggleSelection() {
		guard let uuid = app.uuid else { return }
		NBHaptic.selection()
		if selectedAppUUIDs.contains(uuid) {
			selectedAppUUIDs.remove(uuid)
		} else {
			selectedAppUUIDs.insert(uuid)
		}
	}
	
	// MARK: Body
	var body: some View {
		// Landscape phones grid like regular width (see
		// NBListAdaptable), so cells take the card padding
		// and background there too; portrait unchanged.
		let isRegular = horizontalSizeClass != .compact
			|| verticalSizeClass == .compact
		let isEditing = editMode?.wrappedValue == .active
		let certificate = _certificate
		
		HStack(spacing: NBSpacing.row) {
			if isEditing {
				Button {
					_toggleSelection()
				} label: {
					Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
						.foregroundColor(_isSelected ? .accentColor : .secondary)
						.scaleEffect(_isSelected ? 1.12 : 1)
						.wasmAnimated(_isSelected)
						.font(.wasm(.title2))
						.frame(width: 36, height: 44)
						.contentShape(Rectangle())
				}
				.buttonStyle(.wasmPress(scale: 0.85))
				.accessibilityLabel(app.name ?? String.localized("Unknown"))
				.accessibilityAddTraits(_isSelected ? .isSelected : [])
			}
			
			// No per-row shadow: it forces an offscreen pass for
			// every visible cell while scrolling.
			FRAppIconView(app: app, size: 52)
				.id(_offload.contains(app))
				.fixedSize()
				.layoutPriority(1)
			
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: app.name ?? String.localized("Unknown"))
					.font(.wasm(.body).weight(.semibold))
					.lineLimit(1)
					.truncationMode(.tail)
					.minimumScaleFactor(0.8)

				// Meta in the chosen shape; no empty row while
				// size is still measuring.
				if app.version != nil || (size ?? 0) > 0 || certificate != nil {
					_meta(certificate)
				}

				if let bundleID = _bundleID {
					Text(verbatim: bundleID)
						.font(.wasm(.caption2))
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.minimumScaleFactor(0.75)
						.truncationMode(.middle)
						.environment(\.layoutDirection, .leftToRight)
						.accessibilityLabel("\(String.localized("Bundle ID")): \(bundleID)")
				}

			}
			// Text column takes all spare width so the
			// action pill is pinned to the same right
			// edge in every row, whatever the name/meta
			// length (it used to drift with the text).
			// minWidth 0 + no fixed-size children: the
			// column yields and its text truncates/shrinks
			// instead of widening the row past the screen
			// edge (v6.4 Updates rows clipped icon+button).
			.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
			.layoutPriority(0)

			if !isEditing {
				_buttonActions(for: app)
					.fixedSize(horizontal: true, vertical: false)
					// Button wins its width first, always
					// fully on screen; the text column
					// absorbs the squeeze.
					.layoutPriority(1)
					// Slightly eased off the right edge,
					// still one aligned column. The list
					// row inset already pads the edge, so
					// only a few points extra — the old 18
					// starved the text column.
					.padding(.trailing, _rowStyle == .cards ? 4 : 6)
			}
		}
		.padding(_rowStyle == .cards ? 12 : (isRegular ? NBSpacing.cellPadding : 0))
		.background(_cellBackground(isRegular: isRegular, isEditing: isEditing))
		.contentShape(Rectangle())
		.onTapGesture {
			if isEditing {
				_toggleSelection()
			}
		}
		.alert(String.localized("Couldn't open that app"), isPresented: Binding(get: { _openFailure != nil }, set: { if !$0 { _openFailure = nil } })) {
			Button(String.localized("OK"), role: .cancel) {}
		} message: {
			Text(_openFailure ?? "")
		}
		.confirmationDialog(String.localized("Extract Dylibs"),
							isPresented: $_showExtractPrompt,
							titleVisibility: .visible) {
			Button(String.localized("Save to Tweaks")) { _extractDylibs(to: .tweaks) }
			Button(String.localized("Save to Files")) { _extractDylibs(to: .files) }
			Button(String.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(verbatim: .localized("Where should the extracted dylibs go?"))
		}
		.onAppear { _refreshInstalled(); _syncUpdateDownload(); _scanDylibs() }
		.onChange(of: app.uuid) { _ in _refreshInstalled(); _syncUpdateDownload(); _scanDylibs() }
		.onChange(of: update?.id) { _ in _syncUpdateDownload() }
		.onReceive(DownloadManager.shared.$downloads.dropFirst()) { _ in _syncUpdateDownload() }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			_refreshInstalled()
		}
		.swipeActions(edge: .trailing) {
			if !isEditing {
				Button(String.localized("Delete"), systemImage: "trash", role: Confirmation.deleteApps.swipeRole(forOne: true)) {
					Confirmation.delete([app])
				}
				.tint(.red)
			}
		}
		.swipeActions(edge: .leading, allowsFullSwipe: false) {
			if !isEditing {
				_actions(for: app)
			}
		}
		.contextMenu {
			if !isEditing {
				LibraryAppMenu(
					app: app,
					selectedInfoAppPresenting: $selectedInfoAppPresenting,
					selectedSigningAppPresenting: $selectedSigningAppPresenting,
					onUpdate: onUpdate,
					onSelectMore: onSelectMore
				)
			}
		}
	}

	// Single row background so highlight and card share one shape/radius.
	@ViewBuilder
	private func _cellBackground(isRegular: Bool, isEditing: Bool) -> some View {
		let radius = (_rowStyle == .cards || isRegular) ? NBRadius.card : NBRadius.medium
		let fill: Color = {
			if isHighlighted { return Color.accentColor.opacity(0.3) }
			if _isSelected && isEditing { return Color.accentColor.opacity(0.1) }
			// B: every row its own flat boxed card (no shadow,
			// blur or glass per row, so scrolling stays light).
			if _rowStyle == .cards { return Color.primary.opacity(0.06) }
			return .clear // clean: no grey box behind the row, any size class
		}()

		RoundedRectangle(cornerRadius: radius, style: .continuous)
			.fill(fill)
			.overlay {
				if _rowStyle == .cards {
					RoundedRectangle(cornerRadius: radius, style: .continuous)
						.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
				}
			}
			.animation(.easeInOut(duration: 0.3), value: isHighlighted)
	}
	
	@ViewBuilder
	private func _meta(_ certificate: CertificatePair?) -> some View {
		switch _rowStyle {
		case .clean, .cards:
			// A/B: one quiet meta line, certificate state as a
			// coloured dot + text — no chip boxes. Nothing is
			// fixed-size: the version old -> new stays complete
			// (highest priority, shrinks a little if it must),
			// the size truncates first, certificate text
			// shrinks next — the row never exceeds its width.
			HStack(spacing: 5) {
				if let version = app.version {
					Text(update.map { "v\(version) \u{2192} v\($0.best.version)" } ?? "v\(version)")
						.font(.wasm(.footnote)).foregroundStyle(.secondary)
						.lineLimit(1)
						.minimumScaleFactor(0.7)
						.layoutPriority(2)
						.environment(\.layoutDirection, .leftToRight)
				}
				if let size, size > 0 {
					Text((app.version == nil ? "" : "\u{00B7} ") + size.formattedFileSize)
						.font(.wasm(.footnote)).foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.tail)
						.minimumScaleFactor(0.75)
						.layoutPriority(0)
						.environment(\.layoutDirection, .leftToRight)
				}
				if let certificate {
					_certStatus(certificate)
						.layoutPriority(1)
				}
			}
			.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
		case .chips:
			// C: flat-filled equatable chips (version / size /
			// certificate), kept cheap to scroll.
			HStack(spacing: 5) {
				if let version = app.version {
					// Version old -> new stays complete:
					// highest priority, chip text shrinks
					// before anything truncates it. Size
					// chip gives way first.
					AppMetaChip(text: update.map { "v\(version) \u{2192} v\($0.best.version)" } ?? "v\(version)")
						.equatable()
						.layoutPriority(2)
				}
				if let size, size > 0 {
					AppMetaChip(text: size.formattedFileSize)
						.equatable()
						.layoutPriority(0)
				}
				if let certificate {
					_certChip(certificate)
						.layoutPriority(1)
				}
			}
			.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
			.environment(\.layoutDirection, .leftToRight)
		}
	}

	/// Bundle ID of this Library copy (the signed ID when
	/// signed), falling back to the original ID.
	private var _bundleID: String? {
		guard _showsBundleID else { return nil }
		for candidate in [app.identifier, app.originalIdentifier] {
			if let candidate {
				let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmed.isEmpty { return trimmed }
			}
		}
		return nil
	}

	/// Certificate time left as a quiet inline status, the
	/// Apple way: a small coloured dot + caption text on the
	/// meta line itself. No capsule, no padding, no extra
	/// height — it reads as part of the meta line, not a
	/// badge stuck onto the row. The dot carries the health
	/// colour; the text stays secondary unless the state
	/// actually needs attention (revoked, expired, or under
	/// 30 days), when it takes the warning colour.
	@ViewBuilder
	private func _certStatus(_ certificate: CertificatePair) -> some View {
		if certificate.revoked {
			_daysIndicator(String.localized("Revoked"), color: .red, emphasized: true)
		} else if let expiration = certificate.expiration {
			let certInfo = expiration.expirationInfo()
			let daysLeft = expiration.timeIntervalSinceNow / 86400
			_daysIndicator(certInfo.formatted, color: certInfo.color,
						   emphasized: daysLeft < 30)
		}
	}

	private func _daysIndicator(_ text: String, color: Color, emphasized: Bool) -> some View {
		HStack(spacing: 4) {
			Circle()
				.fill(color)
				.frame(width: 5, height: 5)
			Text(text)
				.font(.wasm(.caption).weight(emphasized ? .semibold : .medium))
				.monospacedDigit()
				.foregroundStyle(emphasized ? color : .secondary)
				.lineLimit(1)
				.minimumScaleFactor(0.75)
				.truncationMode(.tail)
		}
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private func _certChip(_ certificate: CertificatePair) -> some View {
		if certificate.revoked {
			AppMetaChip(text: .localized("Revoked"), style: .tinted(.red))
				.equatable()
		} else if let certInfo = certificate.expiration?.expirationInfo() {
			AppMetaChip(text: certInfo.formatted, style: .tinted(certInfo.color))
				.equatable()
		}
	}

}

// MARK: - Extension: View
extension LibraryCellView {
	@ViewBuilder
	private func _actions(for app: AppInfoPresentable) -> some View {
		if _offload.contains(app) {
			if _offload.canDownload(app) {
				Button(String.localized("Download Again"), systemImage: "arrow.down.circle") { _offload.download(app) }.tint(.blue)
			}
		} else if app.isSigned {
			Button(String.localized("Re-sign"), systemImage: "signature") {
				selectedSigningAppPresenting = AnyApp(base: app)
			}
			.tint(.indigo)
		} else if _isInstalled {
			Button(String.localized("Open"), systemImage: "app.badge.checkmark") {
				AppOpener.open(entries: [app]) { failure in
					if let failure { _openFailure = failure.message }
				}
			}
			.tint(.green)
		} else {
			Button(String.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallQueue.shared.enqueue(app)
			}
			.tint(.blue)
		}

		Button(String.localized("Get Info"), systemImage: "info.circle") {
			selectedInfoAppPresenting = AnyApp(base: app)
		}
		.tint(.gray)
	}
	
	/// One compact clear-glass pill, fixed size, for
	/// every trailing Library action.
	private func _pill(_ title: String, color: Color = .primary, tone: WasmGlassTone = .adaptive,
					   systemImage: String? = nil,
					   action: @escaping () -> Void) -> some View {
		Button {
			NBHaptic.tap()
			action()
		} label: {
			HStack(spacing: 5) {
				if let systemImage {
					Image(systemName: systemImage)
						.font(.wasm(.footnote).weight(.semibold))
						.foregroundStyle(color)
				}
				Text(title)
					.font(.wasm(.subheadline).weight(.bold))
					.foregroundStyle(color)
					.lineLimit(1)
					.minimumScaleFactor(0.7)
			}
			.padding(.horizontal, 6)
			// Fixed size: Install/OPEN/UPDATE/Sign all
			// line up in one column on the right.
			.frame(width: WasmActionPill.width, height: WasmActionPill.height)
			.wasmGlassButton(corner: 16, tone: tone)
		}
	}

	@ViewBuilder
	private var _offloadedPill: some View {
		let canDownload = _offload.canDownload(app)
		if app.isSigned || canDownload {
			_pill(String.localized("Download"),
				  systemImage: canDownload ? "icloud.and.arrow.down" : "icloud.slash") {
				_offload.download(app)
			}
			.accessibilityLabel(String.localized("Download Again"))
		}
	}

	/// Split Install button: one clear-glass pill, Install
	/// as the main segment and a chevron segment beside it
	/// (divider between, same glass). The chevron menu has
	/// Install & Open, Open, Re-sign, Extract Dylibs (only
	/// when the app actually contains dylibs) and Delete;
	/// Install itself is never duplicated in the
	/// menu. Open is EXACTLY the context-menu Open code path
	/// (AppOpener.open); Install & Open installs first,
	/// then launches through that same path. Re-sign is
	/// EXACTLY the context-menu Re-sign code path: it opens
	/// the signing sheet for this app.
	private var _splitInstallPill: some View {
		HStack(spacing: 0) {
			Button {
				NBHaptic.tap()
				InstallQueue.shared.enqueue(app)
			} label: {
				Text(String.localized("Install"))
					.font(.wasm(.subheadline).weight(.bold))
					.foregroundStyle(.primary)
					.lineLimit(1)
					.minimumScaleFactor(0.7)
					.frame(width: WasmActionPill.width - 34,
						   height: WasmActionPill.height)
					.contentShape(Rectangle())
			}
			.accessibilityLabel(String.localized("Install"))

			Rectangle()
				.fill(Color.primary.opacity(0.18))
				.frame(width: 0.7, height: WasmActionPill.height - 14)

			Menu {
				Button {
					NBHaptic.tap()
					InstallQueue.shared.enqueue(app, openAfterInstall: true)
				} label: {
					Label(String.localized("Install & Open"),
						  systemImage: "square.and.arrow.down")
				}
				Button {
					NBHaptic.tap()
					AppOpener.open(entries: [app]) { failure in if let failure { AppOpener.presentFailure(failure) } }
				} label: {
					Label(String.localized("Open"),
						  systemImage: "arrow.up.forward.app")
				}
				Button {
					NBHaptic.tap()
					Presentation.afterDismiss { selectedSigningAppPresenting = AnyApp(base: app) }
				} label: {
					Label(String.localized("Re-sign"),
						  systemImage: "signature")
				}
				// Only when the app actually contains dylibs.
				if _hasDylibs {
					Button {
						NBHaptic.tap()
						_showExtractPrompt = true
					} label: {
						Label(String.localized("Extract Dylibs"),
							  systemImage: "tray.and.arrow.down")
					}
				}
				Divider()
				Button(role: .destructive) {
					NBHaptic.tap()
					Confirmation.delete([app])
				} label: {
					Label(String.localized("Delete"),
						  systemImage: "trash")
				}
			} label: {
				Image(systemName: "chevron.down")
					.font(.wasm(.caption).weight(.bold))
					.foregroundStyle(.primary)
					.frame(width: 33.3, height: WasmActionPill.height)
					.contentShape(Rectangle())
			}
			.accessibilityLabel(String.localized("More install options"))
		}
		.frame(width: WasmActionPill.width, height: WasmActionPill.height)
		.wasmGlassButton(corner: 16)
	}

	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if _offload.contains(app) {
				_offloadedPill
			} else if let update, let onUpdate {
				if let download = _updateDownload {
					// Same fixed pill size as UPDATE, live
					// progress inside it.
					DownloadProgressButton(
						download: download,
						minWidth: WasmActionPill.width,
						minHeight: WasmActionPill.height,
						ink: .white)
						.frame(width: WasmActionPill.width,
							   height: WasmActionPill.height)
						.wasmGlassButton(corner: 16, tone: .updateGreen)
				} else {
					// UPDATE replaces OPEN/Install as the trailing
					// pill (App Store + AltStore); the others stay
					// in the long-press menu and swipe actions.
					_pill(String.localized("UPDATE"), color: .white, tone: .updateGreen) { onUpdate(update) }
						.accessibilityLabel(String.localized("Update to %@", arguments: update.best.version))
				}
			} else if _isInstalled {
				// Clear glass OPEN, App Store style; actually opens
				// via AppOpener (private workspace, then the app's
				// own URL schemes). Install/Sign remain in the
				// long-press menu for reinstalling.
				_pill(String.localized("OPEN")) {
					AppOpener.open(entries: [app]) { failure in
						if let failure { _openFailure = failure.message }
					}
				}
			} else if app.isSigned {
				_splitInstallPill
			} else {
				_pill(String.localized("Sign")) {
					selectedSigningAppPresenting = AnyApp(base: app)
				}
			}
		}
		.buttonStyle(.wasmPress(scale: 0.94))
		// Install -> OPEN / UPDATE pill flips spring.
		.wasmAnimated(_isInstalled)
		.wasmAnimated(update != nil)
	}
}
