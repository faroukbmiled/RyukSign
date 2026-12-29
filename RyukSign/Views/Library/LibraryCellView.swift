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
	@AppStorage(LibraryRowStyle.key)
	private var _rowStyleRaw = LibraryRowStyle.clean.rawValue
	private var _rowStyle: LibraryRowStyle {
		LibraryRowStyle(rawValue: _rowStyleRaw) ?? .clean
	}

	private func _refreshInstalled() {
		_isInstalled = AppOpener.isInstalled(anyOf: [app.identifier, app.originalIdentifier].compactMap { $0 })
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
		let isRegular = horizontalSizeClass != .compact
		let isEditing = editMode?.wrappedValue == .active
		let certificate = _certificate
		
		HStack(spacing: NBSpacing.row) {
			if isEditing {
				Button {
					_toggleSelection()
				} label: {
					Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
						.foregroundColor(_isSelected ? .accentColor : .secondary)
						.font(.wasm(.title2))
						.frame(width: 36, height: 44)
						.contentShape(Rectangle())
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(app.name ?? String.localized("Unknown"))
				.accessibilityAddTraits(_isSelected ? .isSelected : [])
			}
			
			// No per-row shadow: it forces an offscreen pass for
			// every visible cell while scrolling.
			FRAppIconView(app: app, size: 52)
				.id(_offload.contains(app))
			
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: app.name ?? String.localized("Unknown"))
					.font(.wasm(.body).weight(.semibold))
					.lineLimit(1)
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
						.truncationMode(.middle)
						.environment(\.layoutDirection, .leftToRight)
						.accessibilityLabel("\(String.localized("Bundle ID")): \(bundleID)")
				}

			}
			// Text column takes all spare width so the
			// action pill is pinned to the same right
			// edge in every row, whatever the name/meta
			// length (it used to drift with the text).
			.frame(maxWidth: .infinity, alignment: .leading)

			if !isEditing {
				_buttonActions(for: app)
					.fixedSize(horizontal: true, vertical: false)
					// Eased off the right edge: still one
					// aligned column, but with a comfortable
					// inset instead of hugging the edge.
					// Cards already pad 12 inside, so they
					// need less extra to land in the same place.
					.padding(.trailing, _rowStyle == .cards ? 10 : 18)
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
		.onAppear { _refreshInstalled() }
		.onChange(of: app.uuid) { _ in _refreshInstalled() }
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
			// coloured dot + text — no chip boxes.
			HStack(spacing: 5) {
				if !_metaLine.isEmpty {
					Text(_metaLine)
						.font(.wasm(.footnote)).foregroundStyle(.secondary)
						.lineLimit(1)
						.minimumScaleFactor(0.75)
						.fixedSize(horizontal: true, vertical: false)
						.environment(\.layoutDirection, .leftToRight)
				}
				if let certificate {
					_certStatus(certificate)
				}
			}
		case .chips:
			// C: flat-filled equatable chips (version / size /
			// certificate), kept cheap to scroll.
			HStack(spacing: 5) {
				if let version = app.version {
					// Version truncates first; size and
					// certificate state stay whole.
					AppMetaChip(text: update.map { "v\(version) → v\($0.best.version)" } ?? "v\(version)")
						.equatable()
						.fixedSize(horizontal: true, vertical: false)
				}
				if let size, size > 0 {
					AppMetaChip(text: size.formattedFileSize)
						.equatable()
						.fixedSize(horizontal: true, vertical: false)
				}
				if let certificate {
					_certChip(certificate)
						.fixedSize(horizontal: true, vertical: false)
				}
			}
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

	private var _metaLine: String {
		var parts: [String] = []
		if let version = app.version {
			if let update { parts.append("v\(version) → v\(update.best.version)") }
			else { parts.append("v\(version)") }
		}
		if let size, size > 0 { parts.append(size.formattedFileSize) }
		return parts.joined(separator: " · ")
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
		}
		.fixedSize()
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
	private func _pill(_ title: String, color: Color = .wasmAction, tone: WasmGlassTone = .adaptive,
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

	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if _offload.contains(app) {
				_offloadedPill
			} else if let update, let onUpdate {
				// UPDATE replaces OPEN/Install as the trailing
				// pill (App Store + AltStore); the others stay
				// in the long-press menu and swipe actions.
				_pill(String.localized("UPDATE"), color: .white, tone: .updateGreen) { onUpdate(update) }
					.accessibilityLabel(String.localized("Update to %@", arguments: update.best.version))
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
				_pill(String.localized("Install")) {
					InstallQueue.shared.enqueue(app)
				}
			} else {
				_pill(String.localized("Sign")) {
					selectedSigningAppPresenting = AnyApp(base: app)
				}
			}
		}
		.buttonStyle(.borderless)
	}
}
