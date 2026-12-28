//
//  LibraryCellView.swift
//  RyukSign
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import NimbleExtensions
import NimbleViews

// MARK: - View
struct LibraryCellView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Environment(\.editMode) private var editMode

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
	private var _isInstalled: Bool {
		[app.identifier, app.originalIdentifier]
			.compactMap { $0 }
			.contains { UIApplication.isAppInstalled(with: $0) }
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
						.font(.title2)
						.frame(width: 36, height: 44)
						.contentShape(Rectangle())
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(app.name ?? .localized("Unknown"))
				.accessibilityAddTraits(_isSelected ? .isSelected : [])
			}
			
			FRAppIconView(app: app, size: 54)
				.id(_offload.contains(app))
			
			VStack(alignment: .leading, spacing: 6) {
				Text(app.name ?? .localized("Unknown"))
					.font(.headline)
					.lineLimit(2)

				// No empty row (and no stray spacing) while the size
				// is still measuring or an imported app has no
				// version/certificate chips yet.
				if app.version != nil || (size ?? 0) > 0 || certificate != nil {
					HStack(spacing: 6) {
						if let version = app.version {
							// Version truncates first; size and
							// certificate state stay whole.
							_chip("v\(version)")
								.layoutPriority(-1)
						}
						if let size, size > 0 {
							_chip(size.formattedFileSize)
								.fixedSize(horizontal: true, vertical: false)
						}
						if let certificate {
							_certChip(certificate)
								.fixedSize(horizontal: true, vertical: false)
						}
					}
				}

				if let update, let onUpdate, !isEditing {
					Button {
						NBHaptic.tap()
						onUpdate(update)
					} label: {
						HStack(spacing: 4) {
							Image(systemName: "arrow.up.circle.fill")
							Text(String.localized("Update to %@", arguments: update.best.version))
						}
						.font(.caption.weight(.bold))
						.foregroundStyle(Color.accentColor)
						.lineLimit(1)
						.padding(.horizontal, 12)
						.padding(.vertical, 9)
						.wasmGlassButton(corner: 12)
					}
					.buttonStyle(.borderless)
				}
			}
			
			if !isEditing {
				_buttonActions(for: app)
			}
		}
		.padding(isRegular ? NBSpacing.cellPadding : 0)
		.background(_cellBackground(isRegular: isRegular, isEditing: isEditing))
		.contentShape(Rectangle())
		.onTapGesture {
			if isEditing {
				_toggleSelection()
			}
		}
		.alert(.localized("Couldn't open that app"), isPresented: Binding(get: { _openFailure != nil }, set: { if !$0 { _openFailure = nil } })) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(_openFailure ?? "")
		}
		.swipeActions(edge: .trailing) {
			if !isEditing {
				Button(.localized("Delete"), systemImage: "trash", role: Confirmation.deleteApps.swipeRole(forOne: true)) {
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
		let radius = isRegular ? NBRadius.card : NBRadius.medium
		let fill: Color = {
			if isHighlighted { return Color.accentColor.opacity(0.3) }
			if _isSelected && isEditing { return Color.accentColor.opacity(0.1) }
			return isRegular ? Color(.quaternarySystemFill) : .clear
		}()

		RoundedRectangle(cornerRadius: radius, style: .continuous)
			.fill(fill)
			.animation(.easeInOut(duration: 0.3), value: isHighlighted)
	}
	
	private func _chip(_ text: String) -> some View {
		Text(text)
			.font(.caption2.weight(.medium))
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.background(Color(.quaternarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
	}

	@ViewBuilder
	private func _certChip(_ certificate: CertificatePair) -> some View {
		if certificate.revoked {
			Text(.localized("Revoked"))
				.font(.caption2.weight(.bold))
				.foregroundStyle(.white)
				.lineLimit(1)
				.padding(.horizontal, 8)
				.padding(.vertical, 4)
				.background(Color.red, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
		} else if let certInfo = certificate.expiration?.expirationInfo() {
			Text(certInfo.formatted)
				.font(.caption2.weight(.semibold))
				.foregroundStyle(.white)
				.lineLimit(1)
				.padding(.horizontal, 8)
				.padding(.vertical, 4)
				.background(certInfo.color.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
	}
}

// MARK: - Extension: View
extension LibraryCellView {
	@ViewBuilder
	private func _actions(for app: AppInfoPresentable) -> some View {
		if _offload.contains(app) {
			if _offload.canDownload(app) {
				Button(.localized("Download Again"), systemImage: "arrow.down.circle") { _offload.download(app) }.tint(.blue)
			}
		} else if app.isSigned {
			Button(.localized("Re-sign"), systemImage: "signature") {
				selectedSigningAppPresenting = AnyApp(base: app)
			}
			.tint(.indigo)
		} else {
			Button(.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallQueue.shared.enqueue(app)
			}
			.tint(.blue)
		}

		Button(.localized("Get Info"), systemImage: "info.circle") {
			selectedInfoAppPresenting = AnyApp(base: app)
		}
		.tint(.gray)
	}
	
	@ViewBuilder
	private var _offloadedPill: some View {
		let canDownload = _offload.canDownload(app)
		if app.isSigned || canDownload {
			Button {
				NBHaptic.tap()
				_offload.download(app)
			} label: {
				// Glass wraps icon + text as one pill; before, the
				// icon floated outside the glass next to the label.
				HStack(spacing: 6) {
					Image(systemName: canDownload ? "icloud.and.arrow.down" : "icloud.slash")
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.secondary)
					Text(.localized("Download"))
						.font(.headline.bold())
						.foregroundStyle(Color.accentColor)
						.lineLimit(1)
				}
				.padding(.horizontal, 14)
				.frame(minHeight: 40)
				.wasmGlassButton(corner: 14)
			}
			.accessibilityLabel(String.localized("Download Again"))
		}
	}

	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if _offload.contains(app) {
				_offloadedPill
			} else if _isInstalled {
				// Clear glass OPEN, App Store style; actually opens
				// via AppOpener (private workspace, then the app's
				// own URL schemes). Install/Sign remain in the
				// long-press menu for reinstalling.
				Button {
					NBHaptic.tap()
					AppOpener.open(entries: [app]) { failure in
						if let failure { _openFailure = failure.message }
					}
				} label: {
					Text(.localized("OPEN"))
						.font(.headline.bold())
						.foregroundStyle(Color.accentColor)
						.lineLimit(1)
						.padding(.horizontal, 14)
						.frame(minHeight: 40)
						.wasmGlassButton(corner: 14)
				}
			} else if app.isSigned {
				Button {
					NBHaptic.tap()
					InstallQueue.shared.enqueue(app)
				} label: {
					Text(.localized("Install"))
						.font(.headline.bold())
						.foregroundStyle(Color.accentColor)
						.lineLimit(1)
						.padding(.horizontal, 14)
						.frame(minHeight: 40)
						.wasmGlassButton(corner: 14)
				}
			} else {
				Button {
					NBHaptic.tap()
					selectedSigningAppPresenting = AnyApp(base: app)
				} label: {
					Text(.localized("Sign"))
						.font(.headline.bold())
						.foregroundStyle(Color.accentColor)
						.lineLimit(1)
						.padding(.horizontal, 14)
						.frame(minHeight: 40)
						.wasmGlassButton(corner: 14)
				}
			}
		}
		.buttonStyle(.borderless)
	}
}
