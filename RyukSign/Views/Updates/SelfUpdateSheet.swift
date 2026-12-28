//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

/// Floating glass card on its own: no sheet window and no dim/black
/// backdrop behind it — the app stays fully visible around the card.
/// Icon, version jump, scrolling release notes and the
/// Update / Remind / Ignore actions in one chic card.
struct SelfUpdateSheet: View {
	let release: SelfUpdateRelease
	var offersReminders: Bool = true

	@ObservedObject private var _manager = SelfUpdateManager.shared
	@Environment(\.dismiss) private var dismiss
	@State private var _appeared = false

	private var _isWorking: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing, .installing, .done, .signedReady: true
		case .idle, .failed: false
		}
	}

	private var _isCancellable: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing: true
		default: false
		}
	}

	private var _title: String {
		switch release.change {
		case .update: .localized(_isWorking ? "Updating" : "Update Available")
		case .reinstall: .localized(_isWorking ? "Reinstalling" : "Reinstall")
		case .downgrade: .localized(_isWorking ? "Downgrading" : "Downgrade")
		}
	}

	private var _actionTitle: String {
		switch release.change {
		case .update: .localized("Update to %@", arguments: release.version)
		case .reinstall: .localized("Reinstall %@", arguments: release.version)
		case .downgrade: .localized("Downgrade to %@", arguments: release.version)
		}
	}

	/// Release titles come from GitHub and may still carry the old name.
	private var _releaseTitle: String {
		release.title.replacingOccurrences(of: "RyukSign", with: "WasmSign")
	}

	var body: some View {
		GeometryReader { geometry in
			ZStack {
				// Invisible tap catcher only: no dim, no black window.
				// The card floats directly over the app behind it.
				Color.clear
					.contentShape(Rectangle())
					.ignoresSafeArea()
					.onTapGesture {
						// Tapping outside is "remind me later"; while a
						// cancellable step runs it must not lose the flow.
						if !_isCancellable { dismiss() }
					}

				_card(notesMaxHeight: _notesMaxHeight(containerHeight: geometry.size.height))
					.frame(maxWidth: 460)
					.padding(.horizontal, 20)
					.scaleEffect(_appeared ? 1 : 0.92)
					.opacity(_appeared ? 1 : 0)
			}
			.frame(width: geometry.size.width, height: geometry.size.height)
		}
		.background(Color.clear)
		.presentationDetents([.large])
		.presentationDragIndicator(.hidden)
		.modifier(_ClearPresentationBackground())
		.interactiveDismissDisabled(_isCancellable)
		.onAppear {
			_manager.setShown(true)
			withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
				_appeared = true
			}
		}
		.onDisappear { _manager.setShown(false) }
	}

	private func _notesMaxHeight(containerHeight: CGFloat) -> CGFloat {
		// Compact header frees room: notes get the flexible space.
		let base = min(max(containerHeight - 560, 140), 340)
		return _failure == nil ? base : max(base - 70, 90)
	}

	// MARK: Card

	private func _card(notesMaxHeight: CGFloat) -> some View {
		VStack(spacing: 16) {
			if _isWorking {
				HStack {
					Spacer()
					_closeButton
				}
				SelfUpdateProgressView(release: release)
					.transition(.opacity)
			} else {
				_header
				if !release.notes.isEmpty {
					_notes(maxHeight: notesMaxHeight)
				}
				_footer
			}
		}
		.animation(.easeInOut(duration: 0.3), value: _isWorking)
		.padding(20)
		.modifier(_UpdateCardGlass())
		.overlay {
			RoundedRectangle(cornerRadius: 32, style: .continuous)
				.strokeBorder(
					LinearGradient(
						colors: [Color.white.opacity(0.35), Color.primary.opacity(0.08)],
						startPoint: .top,
						endPoint: .bottom
					),
					lineWidth: 1
				)
		}
		.shadow(color: .black.opacity(0.32), radius: 36, y: 16)
	}

	@ViewBuilder
	private var _closeButton: some View {
		if _isCancellable {
			Button(.localized("Cancel")) { _manager.endFlow() }
				.font(.subheadline.weight(.semibold))
				.padding(.horizontal, 16)
				.frame(minHeight: 36)
				.wasmGlassButton(corner: 13)
		} else {
			Button {
				dismiss()
			} label: {
				Image(systemName: "xmark")
					.font(.footnote.weight(.bold))
					.foregroundStyle(.secondary)
					.frame(width: 34, height: 34)
					.wasmGlassButton(corner: 12)
			}
			.accessibilityLabel(String.localized(_isWorking ? "Hide" : "Close"))
		}
	}

	// MARK: Header

	private var _header: some View {
		// Watusi-style compact header: icon, title and version in one
		// row, close button inside the layout (never clipped), then a
		// wrapping chip row. No tall empty gradient hero.
		VStack(alignment: .leading, spacing: 14) {
			HStack(alignment: .center, spacing: 14) {
				Image.currentAppIcon.appIconStyle(size: 58)
					.overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7))
				VStack(alignment: .leading, spacing: 3) {
					Text(_releaseTitle)
						.font(.title3.bold())
						.lineLimit(1)
						.minimumScaleFactor(0.8)
					Text(_title)
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(Color.accentColor)
				}
				Spacer(minLength: 8)
				_closeButton
			}
			// Chips wrap onto a second row instead of truncating.
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 8) {
					if release.change != .reinstall {
						_chip("v\(Bundle.main.version)", icon: "iphone")
						Image(systemName: "arrow.right")
							.font(.caption2.weight(.bold))
							.foregroundStyle(.secondary)
							.flipsForRightToLeftLayoutDirection(true)
					}
					_chip("v\(release.version)", icon: "sparkles", tinted: true)
					Spacer(minLength: 0)
				}
				if release.assetSize > 0 || release.publishedAt != nil {
					HStack(spacing: 8) {
						if release.assetSize > 0 {
							_chip(ByteCountFormatter.string(fromByteCount: release.assetSize, countStyle: .file), icon: "arrow.down.circle")
						}
						if let date = release.publishedAt {
							_chip(date.formatted(date: .abbreviated, time: .omitted), icon: "calendar")
						}
						Spacer(minLength: 0)
					}
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private func _chip(_ text: String, icon: String, tinted: Bool = false) -> some View {
		Label(text, systemImage: icon)
			.font(.caption.weight(.semibold))
			.monospacedDigit()
			.lineLimit(1)
			.fixedSize(horizontal: true, vertical: false)
			.foregroundStyle(tinted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.secondary))
			.padding(.horizontal, 12)
			.frame(minHeight: 32)
			// Static info chip, not a button.
			.wasmGlassSurface(corner: 12)
	}

	// MARK: Notes

	private func _notes(maxHeight: CGFloat) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Label(.localized(release.change == .update ? "What's New" : "Release Notes"), systemImage: "list.bullet.rectangle")
				.font(.headline)
			ScrollView(showsIndicators: true) {
				MarkdownView(text: release.notes)
					.foregroundStyle(.secondary)
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(maxHeight: maxHeight)
		}
		.padding(14)
		.background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7))
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	// MARK: Footer

	private var _failure: String? {
		if case .failed(let message) = _manager.phase { message } else { nil }
	}

	private var _footer: some View {
		VStack(spacing: 12) {
			if _manager.phase == .signedReady {
				Label(
					.localized("Downloaded and signed with your remembered certificate. It's ready in the Library — set up pairing in Installation settings, then tap Install there. iOS doesn't allow silent self-replacement."),
					systemImage: "checkmark.circle.fill"
				)
				.font(.footnote)
				.foregroundStyle(.green)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			if let cert = _manager.resolvedCertificate() {
				Label(
					String.localized("Signing certificate: %@", arguments: cert.nickname ?? .localized("Selected certificate")),
					systemImage: "checkmark.seal"
				)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			Label(
				_failure ?? .localized("Downloads into Downloads/Library, signs with your remembered certificate and settings, then installs. iOS may ask you to confirm."),
				systemImage: _failure == nil ? "info.circle" : "exclamationmark.triangle.fill"
			)
			.font(.footnote)
			.foregroundStyle(_failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
			.frame(maxWidth: .infinity, alignment: .leading)

			if _failure != nil, _manager.method == .idevice, InstallConnection.current == .localDevVPN {
				_secondaryButton(.localized("Connect to LocalDevVPN"), action: LoopbackVPN.connect)
			}

			Button {
				_manager.beginUpdate(to: release)
			} label: {
				Label(_failure == nil ? _actionTitle : .localized("Try Again"), systemImage: "arrow.down.app.fill")
					.font(.headline)
					.foregroundStyle(Color.accentColor)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.frame(maxWidth: .infinity)
					.frame(height: 58)
					.wasmGlassButton(corner: 20)
			}
			.buttonStyle(PressableStyle(scale: 0.98))

			if offersReminders, _failure == nil {
				HStack(spacing: 10) {
					_secondaryButton(.localized("Remind Me Later")) { dismiss() }
					_secondaryButton(.localized("Ignore This Version"), role: .destructive) {
						_manager.ignore(release.tag)
						dismiss()
					}
				}
			}

			if release.downloadURL != nil || release.releaseURL != nil {
				HStack(spacing: 22) {
					if let url = release.downloadURL {
						Link(destination: url) {
							Label(.localized("Download IPA"), systemImage: "arrow.down.circle")
						}
					}
					if let url = release.releaseURL {
						Link(destination: url) {
							Label(.localized("Open Release"), systemImage: "safari")
						}
					}
				}
				.font(.footnote.weight(.semibold))
			}
		}
	}

	private func _secondaryButton(
		_ title: String,
		role: ButtonRole? = nil,
		action: @escaping () -> Void
	) -> some View {
		Button(role: role, action: action) {
			Text(title)
				.font(.subheadline.weight(.semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(maxWidth: .infinity)
				.frame(height: 50)
				.wasmGlassButton(corner: 17)
		}
		.buttonStyle(.plain)
		.foregroundStyle(role == .destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.primary))
	}
}

/// Real Liquid Glass on iOS 26, material glass before that.
private struct _UpdateCardGlass: ViewModifier {
	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular, in: .rect(cornerRadius: 32))
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}
	private func _material(_ content: Content) -> some View {
		content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
	}
}

/// No sheet window at all: clear presentation background and square
/// presentation corners, so only the floating card is visible and the
/// app shows through everywhere around it.
/// `presentationBackground` is iOS 16.4+; on 16.0–16.3 the sheet keeps
/// its opaque background (no public API to clear it there).
private struct _ClearPresentationBackground: ViewModifier {
	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			content
				.presentationBackground(.clear)
				.presentationCornerRadius(0)
		} else {
			content
		}
	}
}
