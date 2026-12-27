//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

/// Floating glass card centered over a dimmed backdrop, instead of a
/// plain sheet: icon, version jump, scrolling release notes and the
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
				Color.black
					.opacity(_appeared ? 0.45 : 0)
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
		// Keep the whole card on screen on small phones: the notes area
		// is the flexible part, and a failure adds footer rows.
		let base = min(max(containerHeight - 580, 90), 260)
		return _failure == nil ? base : max(base - 70, 60)
	}

	// MARK: Card

	private func _card(notesMaxHeight: CGFloat) -> some View {
		ZStack(alignment: .topTrailing) {
			VStack(spacing: 18) {
				if _isWorking {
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
			.padding(24)

			_closeButton
				.padding(14)
		}
		.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: 28, style: .continuous)
				.strokeBorder(
					LinearGradient(
						colors: [Color.white.opacity(0.35), Color.primary.opacity(0.08)],
						startPoint: .top,
						endPoint: .bottom
					),
					lineWidth: 1
				)
		}
		.shadow(color: .black.opacity(0.28), radius: 32, y: 14)
	}

	@ViewBuilder
	private var _closeButton: some View {
		if _isCancellable {
			Button(.localized("Cancel")) { _manager.endFlow() }
				.font(.subheadline.weight(.semibold))
				.padding(.horizontal, 14)
				.padding(.vertical, 7)
				.background(.ultraThinMaterial, in: Capsule())
		} else {
			Button {
				dismiss()
			} label: {
				Image(systemName: "xmark")
					.font(.footnote.weight(.bold))
					.foregroundStyle(.secondary)
					.frame(width: 30, height: 30)
					.background(Color.primary.opacity(0.08), in: Circle())
			}
			.accessibilityLabel(String.localized(_isWorking ? "Hide" : "Close"))
		}
	}

	// MARK: Header

	private var _header: some View {
		VStack(spacing: 10) {
			Text(_title.uppercased())
				.font(.caption.weight(.bold))
				.foregroundStyle(Color.accentColor)
				.padding(.horizontal, 12)
				.padding(.vertical, 5)
				.background(Color.accentColor.opacity(0.14), in: Capsule())

			Image.currentAppIcon.appIconStyle(size: 72)
				.shadow(color: .black.opacity(0.18), radius: 12, y: 6)

			Text(_releaseTitle)
				.font(.title3.bold())
				.multilineTextAlignment(.center)
				.lineLimit(2)

			HStack(spacing: 8) {
				if release.change != .reinstall {
					Text(Bundle.main.version)
						.foregroundStyle(.secondary)
					Image(systemName: "arrow.right")
						.font(.caption2.weight(.bold))
						.foregroundStyle(.secondary)
				}
				Text(release.version)
					.fontWeight(.semibold)
					.foregroundStyle(Color.accentColor)
				if let date = release.publishedAt {
					Text(verbatim: "·")
						.foregroundStyle(.secondary)
					Text(date.formatted(date: .abbreviated, time: .omitted))
						.foregroundStyle(.secondary)
				}
			}
			.font(.subheadline)
			.monospacedDigit()
			.padding(.horizontal, 14)
			.padding(.vertical, 7)
			.background(Color.primary.opacity(0.06), in: Capsule())
		}
		.frame(maxWidth: .infinity)
	}

	// MARK: Notes

	private func _notes(maxHeight: CGFloat) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(.localized(release.change == .update ? "What's New" : "Release Notes"))
				.font(.headline)
			ScrollView {
				MarkdownView(text: release.notes)
					.foregroundStyle(.secondary)
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(maxHeight: maxHeight)
			.mask {
				// Fade the last line only when the notes actually scroll.
				if release.notes.count > 280 {
					LinearGradient(
						stops: [
							.init(color: .black, location: 0),
							.init(color: .black, location: 0.86),
							.init(color: .clear, location: 1),
						],
						startPoint: .top,
						endPoint: .bottom
					)
				} else {
					Color.black
				}
			}
		}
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
				Text(_failure == nil ? _actionTitle : .localized("Try Again"))
					.font(.headline)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.frame(maxWidth: .infinity)
					.frame(height: 52)
			}
			.buttonStyle(.borderedProminent)
			.buttonBorderShape(.capsule)
			.controlSize(.large)
			.shadow(color: Color.accentColor.opacity(0.35), radius: 14, y: 6)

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
				.frame(height: 46)
				.background(Color.primary.opacity(0.07), in: Capsule())
		}
		.buttonStyle(.plain)
		.foregroundStyle(role == .destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.primary))
	}
}

/// Lets the dimmed backdrop show the app behind the card.
/// `presentationBackground` is iOS 16.4+; on 16.0–16.3 the sheet keeps
/// its opaque background and the card floats on the dim color instead.
private struct _ClearPresentationBackground: ViewModifier {
	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			content.presentationBackground(.clear)
		} else {
			content
		}
	}
}
