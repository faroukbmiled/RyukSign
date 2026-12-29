//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

// MARK: - Watusi landscape card
//
// طبق الأصل من كارت تحديث Watusi/WhatsApp: pale-mint landscape
// illustration with a phone in the middle on top, then the title,
// one quiet "WasmSign vX • size • date" subtitle, What's New as
// feature rows (mint icon circle + bold title + detail), and one
// big green pill. No grey card, no chips, no tall hero.

private let _watusiGreen = Color(red: 0.075, green: 0.66, blue: 0.42)
private let _watusiPill = Color(red: 0.145, green: 0.827, blue: 0.4)
private let _mintTop = Color(red: 0.875, green: 0.973, blue: 0.914)
private let _mintBottom = Color(red: 0.71, green: 0.933, blue: 0.808)

/// Pale-mint landscape: sun, clouds, rolling hills and a phone
/// showing the WasmSign icon, exactly the Watusi header shape.
private struct _WatusiLandscape: View {
	var body: some View {
		ZStack {
			LinearGradient(colors: [_mintTop, _mintBottom],
			               startPoint: .top, endPoint: .bottom)

			// Sun
			Circle()
				.fill(Color(red: 1.0, green: 0.85, blue: 0.45))
				.frame(width: 54, height: 54)
				.offset(x: 118, y: -52)

			// Clouds
			_cloud.offset(x: -118, y: -58)
			_cloud.scaleEffect(0.7).offset(x: 58, y: -74)

			// Rolling hills
			Ellipse()
				.fill(Color(red: 0.45, green: 0.85, blue: 0.62).opacity(0.75))
				.frame(width: 420, height: 150)
				.offset(x: -120, y: 92)
			Ellipse()
				.fill(Color(red: 0.24, green: 0.74, blue: 0.5).opacity(0.85))
				.frame(width: 460, height: 160)
				.offset(x: 130, y: 104)
			Ellipse()
				.fill(Color(red: 0.13, green: 0.62, blue: 0.42))
				.frame(width: 560, height: 150)
				.offset(y: 128)

			// Phone in the middle of the landscape
			_phone
				.rotationEffect(.degrees(-4))
				.offset(y: 8)
		}
		.frame(height: 196)
		.clipped()
		.accessibilityHidden(true)
	}

	private var _cloud: some View {
		ZStack {
			Capsule().fill(Color.white.opacity(0.9))
				.frame(width: 74, height: 22)
			Circle().fill(Color.white.opacity(0.9))
				.frame(width: 30, height: 30)
				.offset(x: -14, y: -10)
			Circle().fill(Color.white.opacity(0.9))
				.frame(width: 24, height: 24)
				.offset(x: 14, y: -8)
		}
	}

	private var _phone: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 24, style: .continuous)
				.fill(Color.white)
				.frame(width: 88, height: 158)
				.shadow(color: .black.opacity(0.22), radius: 14, y: 8)
			RoundedRectangle(cornerRadius: 19, style: .continuous)
				.fill(LinearGradient(
					colors: [Color(red: 0.16, green: 0.78, blue: 0.72),
					         Color(red: 0.05, green: 0.5, blue: 0.55)],
					startPoint: .topLeading, endPoint: .bottomTrailing))
				.frame(width: 78, height: 148)
			VStack(spacing: 8) {
				Image.currentAppIcon.appIconStyle(size: 46)
				Capsule().fill(Color.white.opacity(0.85))
					.frame(width: 44, height: 6)
				Capsule().fill(Color.white.opacity(0.55))
					.frame(width: 32, height: 6)
				Image(systemName: "checkmark.circle.fill")
					.font(.wasm(.title3))
					.foregroundStyle(.white)
			}
			Capsule().fill(Color.black.opacity(0.85))
				.frame(width: 30, height: 7)
				.offset(y: -66)
		}
	}
}

/// One What's New feature row, Watusi style.
private struct _WatusiFeature: Identifiable {
	let id: Int
	let title: String
	let detail: String

	var icon: String {
		let text = (title + " " + detail).lowercased()
		switch true {
		case text.contains("librar"): return "books.vertical.fill"
		case text.contains("categor"): return "square.grid.2x2.fill"
		case text.contains("game"): return "gamecontroller.fill"
		case text.contains("notif"): return "bell.badge.fill"
		case text.contains("icon"): return "app.badge.fill"
		case text.contains("banner") || text.contains("background"): return "photo.fill"
		case text.contains("button") || text.contains("glass"): return "circle.hexagongrid.fill"
		case text.contains("hero") || text.contains("home"): return "house.fill"
		case text.contains("source") || text.contains("cache"): return "tray.full.fill"
		case text.contains("certif") || text.contains("revoke") || text.contains("sign"): return "checkmark.seal.fill"
		case text.contains("telegram"): return "paperplane.fill"
		case text.contains("search"): return "magnifyingglass"
		case text.contains("speed") || text.contains("fast") || text.contains("smooth"): return "bolt.fill"
		default: return "sparkles"
		}
	}

	/// Release notes bullets ("- **Title** — detail") become rows.
	/// Headings and the bilingual duplicate tail are skipped; plain
	/// paragraphs fall back to one row each.
	static func parse(_ notes: String) -> [_WatusiFeature] {
		var features: [_WatusiFeature] = []
		for rawLine in notes.components(separatedBy: .newlines) {
			var line = rawLine.trimmingCharacters(in: .whitespaces)
			if line.isEmpty || line.hasPrefix("#") { continue }
			let lower = line.lowercased()
			if lower.hasPrefix("what's new") || lower.hasPrefix("download") { continue }
			// Stop at the Arabic half of bilingual notes: rows show once.
			if line.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }),
			   !features.isEmpty { break }
			for prefix in ["- ", "• ", "* "] where line.hasPrefix(prefix) {
				line = String(line.dropFirst(prefix.count))
			}
			line = line.replacingOccurrences(of: "**", with: "")
				.trimmingCharacters(in: .whitespaces)
			if line.isEmpty { continue }
			let parts = line.components(separatedBy: " — ")
			if parts.count > 1 {
				features.append(_WatusiFeature(
					id: features.count,
					title: parts[0].trimmingCharacters(in: .whitespaces),
					detail: parts.dropFirst().joined(separator: " — ")
						.trimmingCharacters(in: .whitespaces)))
			} else {
				features.append(_WatusiFeature(id: features.count, title: line, detail: ""))
			}
			if features.count >= 12 { break }
		}
		return features
	}
}

private struct _WatusiFeatureRows: View {
	let notes: String
	let maxHeight: CGFloat

	var body: some View {
		let features = _WatusiFeature.parse(notes)
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 18) {
				if features.isEmpty {
					MarkdownView(text: notes)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					ForEach(features) { feature in
						HStack(alignment: .top, spacing: 14) {
							ZStack {
								Circle().fill(_mintBottom.opacity(0.55))
									.frame(width: 44, height: 44)
								Image(systemName: feature.icon)
									.font(.wasm(.body).weight(.semibold))
									.foregroundStyle(_watusiGreen)
							}
							VStack(alignment: .leading, spacing: 3) {
								Text(verbatim: feature.title)
									.font(.wasm(.body).weight(.semibold))
									.fixedSize(horizontal: false, vertical: true)
								if !feature.detail.isEmpty {
									Text(verbatim: feature.detail)
										.font(.wasm(.subheadline))
										.foregroundStyle(.secondary)
										.fixedSize(horizontal: false, vertical: true)
								}
							}
							.frame(maxWidth: .infinity, alignment: .leading)
						}
					}
				}
			}
			.padding(.vertical, 2)
		}
		.frame(maxHeight: maxHeight)
	}
}

/// The shared Watusi card shell: landscape, title, subtitle, rows.
/// Floating in the exact center of the screen with transparent
/// space all around it — no sheet, no dim, no black window behind.
private struct _WatusiCard<Footer: View>: View {
	let title: String
	let subtitle: String
	let notes: String
	let notesMaxHeight: CGFloat
	var onClose: (() -> Void)? = nil
	@ViewBuilder let footer: () -> Footer

	var body: some View {
		VStack(spacing: 0) {
			ZStack(alignment: .top) {
				_WatusiLandscape()
				if let onClose {
					HStack {
						Spacer()
						Button(action: onClose) {
							Image(systemName: "xmark")
								.font(.wasm(.footnote).weight(.bold))
								.foregroundStyle(Color.black.opacity(0.55))
								.frame(width: 32, height: 32)
								.background(Color.white.opacity(0.75), in: Circle())
						}
						.accessibilityLabel(String.localized("Close"))
					}
					.padding(.top, 12)
					.padding(.horizontal, 16)
				}
			}

			VStack(spacing: 14) {
				VStack(spacing: 6) {
					Text(title)
						.font(.wasm(.title2).bold())
						.multilineTextAlignment(.center)
					Text(verbatim: subtitle)
						.font(.wasm(.subheadline))
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.center)
				}
				if !notes.isEmpty {
					_WatusiFeatureRows(notes: notes, maxHeight: notesMaxHeight)
				}
				footer()
			}
			.padding(.horizontal, 24)
			.padding(.top, 20)
			.padding(.bottom, 26)
		}
		.frame(maxWidth: 520)
		.background(Color(.systemBackground),
		            in: RoundedRectangle(cornerRadius: 32, style: .continuous))
		.clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 32, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
		)
		.shadow(color: .black.opacity(0.28), radius: 36, y: 14)
	}
}

private struct _WatusiGreenPill: View {
	let title: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.wasm(.headline))
				.foregroundStyle(.white)
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(maxWidth: .infinity)
				.frame(height: 54)
				.background(_watusiPill, in: Capsule())
		}
		.buttonStyle(PressableStyle(scale: 0.98))
	}
}

/// No sheet window at all: clear presentation background and square
/// presentation corners, so only the card is visible over the dim.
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

/// Floating presentation: the card sits in the exact center of the
/// screen, transparent all around it so the page behind stays fully
/// visible. Tapping the transparent area dismisses.
private struct _FloatingCard<Content: View>: View {
	let onTapOutside: () -> Void
	@ViewBuilder let content: (CGFloat) -> Content
	@State private var _appeared = false

	var body: some View {
		GeometryReader { geometry in
			ZStack {
				Color.clear
					.contentShape(Rectangle())
					.ignoresSafeArea()
					.onTapGesture { onTapOutside() }

				content(geometry.size.height)
					.padding(.horizontal, 18)
					.padding(.vertical, 28)
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.scaleEffect(_appeared ? 1 : 0.92)
					.offset(y: _appeared ? 0 : 24)
					.opacity(_appeared ? 1 : 0)
			}
			.frame(width: geometry.size.width, height: geometry.size.height)
		}
		.background(Color.clear)
		.onAppear {
			withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
				_appeared = true
			}
		}
	}
}

// MARK: - Update card

struct SelfUpdateSheet: View {
	let release: SelfUpdateRelease
	var offersReminders: Bool = true

	@ObservedObject private var _manager = SelfUpdateManager.shared
	@Environment(\.dismiss) private var dismiss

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

	private var _subtitle: String {
		var parts = ["WasmSign v\(release.version)"]
		if release.assetSize > 0 {
			parts.append(ByteCountFormatter.string(fromByteCount: release.assetSize, countStyle: .file))
		}
		if let date = release.publishedAt {
			parts.append(date.formatted(date: .abbreviated, time: .omitted))
		}
		return parts.joined(separator: " • ")
	}

	private var _failure: String? {
		if case .failed(let message) = _manager.phase { message } else { nil }
	}

	var body: some View {
		_FloatingCard(onTapOutside: {
			if !_isCancellable { dismiss() }
		}) { containerHeight in
			_card(containerHeight: containerHeight)
		}
		.presentationDetents([.large])
		.presentationDragIndicator(.hidden)
		.modifier(_ClearPresentationBackground())
		.interactiveDismissDisabled(_isCancellable)
		.onAppear { _manager.setShown(true) }
		.onDisappear { _manager.setShown(false) }
	}

	@ViewBuilder
	private func _card(containerHeight: CGFloat) -> some View {
		if _isWorking {
			_WatusiCard(title: _title, subtitle: _subtitle, notes: "",
			            notesMaxHeight: 0,
			            onClose: _isCancellable ? nil : { dismiss() }) {
				VStack(spacing: 16) {
					SelfUpdateProgressView(release: release)
					if _isCancellable {
						Button(String.localized("Cancel")) { _manager.endFlow() }
							.font(.wasm(.subheadline).weight(.semibold))
							.foregroundStyle(_watusiGreen)
					}
				}
			}
			.transition(.opacity)
		} else {
			_WatusiCard(title: _title, subtitle: _subtitle, notes: release.notes,
			            notesMaxHeight: min(max(containerHeight - 660, 110), 320),
			            onClose: { dismiss() }) {
				_footer
			}
		}
	}

	private var _footer: some View {
		VStack(spacing: 14) {
			if _manager.phase == .signedReady {
				Label(
					String.localized("Downloaded and signed with your remembered certificate. It's ready in the Library — set up pairing in Installation settings, then tap Install there. iOS doesn't allow silent self-replacement."),
					systemImage: "checkmark.circle.fill"
				)
				.font(.wasm(.footnote))
				.foregroundStyle(.green)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			if let failure = _failure {
				Label(failure, systemImage: "exclamationmark.triangle.fill")
					.font(.wasm(.footnote))
					.foregroundStyle(.red)
					.frame(maxWidth: .infinity, alignment: .leading)
				if _manager.method == .idevice, InstallConnection.current == .localDevVPN {
					Button(String.localized("Connect to LocalDevVPN"), action: LoopbackVPN.connect)
						.font(.wasm(.subheadline).weight(.semibold))
						.foregroundStyle(_watusiGreen)
				}
			} else if let cert = _manager.resolvedCertificate() {
				Text(verbatim: String.localized("Signing certificate: %@", arguments: cert.nickname ?? String.localized("Selected certificate")))
					.font(.wasm(.footnote))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}

			_WatusiGreenPill(title: _failure == nil ? _actionTitle : String.localized("Try Again")) {
				_manager.beginUpdate(to: release)
			}

			if offersReminders, _failure == nil {
				HStack(spacing: 28) {
					Button(String.localized("Remind Me Later")) { dismiss() }
						.foregroundStyle(_watusiGreen)
					Button(String.localized("Ignore This Version"), role: .destructive) {
						_manager.ignore(release.tag)
						dismiss()
					}
				}
				.font(.wasm(.subheadline).weight(.semibold))
			}

			if release.downloadURL != nil || release.releaseURL != nil {
				HStack(spacing: 22) {
					if let url = release.downloadURL {
						Link(destination: url) {
							Label(String.localized("Download IPA"), systemImage: "arrow.down.circle")
						}
					}
					if let url = release.releaseURL {
						Link(destination: url) {
							Label(String.localized("Open Release"), systemImage: "safari")
						}
					}
				}
				.font(.wasm(.footnote).weight(.semibold))
				.foregroundStyle(_watusiGreen)
			}
		}
	}
}

// MARK: - Post-update card

/// Same Watusi landscape card, shown once on first launch after
/// updating, with that version's What's New as feature rows.
struct PostUpdateSheet: View {
	let info: PostUpdateInfo
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		_FloatingCard(onTapOutside: { _close() }) { containerHeight in
			_WatusiCard(
				title: .localized("You're on the latest version"),
				subtitle: "WasmSign v\(info.version)",
				notes: info.notes,
				notesMaxHeight: min(max(containerHeight - 660, 110), 320),
				onClose: { _close() }
			) {
				_WatusiGreenPill(title: .localized("Got It")) { _close() }
			}
		}
		.presentationDetents([.large])
		.presentationDragIndicator(.hidden)
		.modifier(_ClearPresentationBackground())
		.onDisappear { SelfUpdateManager.shared.markPostUpdateSeen() }
	}

	private func _close() {
		SelfUpdateManager.shared.markPostUpdateSeen()
		dismiss()
	}
}
