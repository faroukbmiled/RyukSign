//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

// MARK: - Liquid-glass update card
//
// Mockup-approved spectacular glass: app icon + name + version
// chip, UPDATE AVAILABLE eyebrow, What's New feature rows with
// colourful glass tiles, glowing green glass pill with size.
// Small floating center card; the app stays visible around it.

private let _watusiGreen = Color(red: 0.075, green: 0.66, blue: 0.42)
private let _watusiPill = Color(red: 0.145, green: 0.827, blue: 0.4)
private let _mintBottom = Color(red: 0.71, green: 0.933, blue: 0.808)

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
			if features.count >= 5 { break }
		}
		return features
	}
}

private struct _WatusiFeatureRows: View {
	let notes: String
	let maxHeight: CGFloat

	private func _tileColors(_ index: Int) -> [Color] {
		let palette: [[Color]] = [
			[Color(red: 0.1, green: 0.8, blue: 0.55), Color(red: 0.05, green: 0.55, blue: 0.5)],
			[Color(red: 0.72, green: 0.45, blue: 1.0), Color(red: 0.45, green: 0.3, blue: 0.95)],
			[Color(red: 0.25, green: 0.55, blue: 1.0), Color(red: 0.1, green: 0.35, blue: 0.9)],
			[Color(red: 0.15, green: 0.75, blue: 0.7), Color(red: 0.05, green: 0.5, blue: 0.45)],
			[Color(red: 1.0, green: 0.6, blue: 0.3), Color(red: 0.95, green: 0.35, blue: 0.45)],
		]
		return palette[abs(index) % palette.count]
	}

	var body: some View {
		let features = _WatusiFeature.parse(notes)
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 16) {
				if features.isEmpty {
					MarkdownView(text: notes)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					ForEach(features) { feature in
						HStack(alignment: .top, spacing: 13) {
							ZStack {
								RoundedRectangle(cornerRadius: 13, style: .continuous)
									.fill(LinearGradient(
										colors: _tileColors(feature.id).map { $0.opacity(0.85) },
										startPoint: .topLeading, endPoint: .bottomTrailing))
									.frame(width: 42, height: 42)
									.overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
										.strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
									.shadow(color: _tileColors(feature.id)[0].opacity(0.45), radius: 8, y: 3)
								Image(systemName: feature.icon)
									.font(.wasm(.body).weight(.semibold))
									.foregroundStyle(.white)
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

/// Spectacular liquid-glass update card (mockup-approved):
/// app icon + name + version chip on top, "UPDATE AVAILABLE"
/// eyebrow, What's New feature rows with colourful glass tiles,
/// one glowing green glass pill. Small, floating in the exact
/// center, app visible all around — no sheet, no dim page.
private struct _WatusiCard<Footer: View>: View {
	let title: String
	let subtitle: String
	let notes: String
	let notesMaxHeight: CGFloat
	var eyebrow: String? = nil
	var versionChip: String? = nil
	var onClose: (() -> Void)? = nil
	@ViewBuilder let footer: () -> Footer

	@Environment(\.colorScheme) private var _scheme

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			_header
			VStack(alignment: .leading, spacing: 3) {
				if let eyebrow {
					Label(eyebrow, systemImage: "sparkles")
						.font(.wasm(.caption2).weight(.bold))
						.foregroundStyle(_watusiGreen)
				}
				Text(eyebrow != nil && !notes.isEmpty
					? String.localized("What's New") : title)
					.font(.wasm(.title2).bold())
			}
			if !notes.isEmpty {
				_WatusiFeatureRows(notes: notes, maxHeight: notesMaxHeight)
			}
			footer()
		}
		.padding(22)
		.frame(maxWidth: 340)
		.background { _glassBackground }
		.clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 38, style: .continuous)
				.strokeBorder(
					LinearGradient(
						colors: [.white.opacity(0.85), _mintBottom.opacity(0.5),
						         Color(red: 0.72, green: 0.45, blue: 1).opacity(0.45),
						         .white.opacity(0.25)],
						startPoint: .topLeading, endPoint: .bottomTrailing),
					lineWidth: 1.4)
		)
		.shadow(color: _watusiGreen.opacity(0.35), radius: 34, y: 14)
		.shadow(color: .black.opacity(0.3), radius: 22, y: 10)
	}

	private var _header: some View {
		HStack(alignment: .top, spacing: 12) {
			Image.currentAppIcon.appIconStyle(size: 54)
				.shadow(color: .black.opacity(0.25), radius: 10, y: 4)
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: "WasmSign")
					.font(.wasm(.title3).bold())
				Text(verbatim: subtitle)
					.font(.wasm(.footnote))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
			}
			Spacer(minLength: 6)
			if let versionChip {
				Text(verbatim: versionChip)
					.font(.wasm(.footnote).weight(.bold))
					.padding(.horizontal, 11)
					.padding(.vertical, 6)
					.background(.ultraThinMaterial, in: Capsule())
					.overlay(Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 0.8))
			}
			if let onClose {
				Button(action: onClose) {
					Image(systemName: "xmark")
						.font(.wasm(.caption).weight(.bold))
						.frame(width: 30, height: 30)
						.background(.ultraThinMaterial, in: Circle())
						.overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
				}
				.accessibilityLabel(String.localized("Close"))
			}
		}
	}

	/// Real glass: material blur of the app behind, an aurora
	/// tint wash, a specular sheen and a glass bubble — light,
	/// one card only, no per-row live blur.
	private var _glassBackground: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 38, style: .continuous)
				.fill(.ultraThinMaterial)
			RoundedRectangle(cornerRadius: 38, style: .continuous)
				.fill(LinearGradient(
					colors: [
						Color(red: 0.15, green: 0.85, blue: 0.6).opacity(_scheme == .dark ? 0.20 : 0.14),
						Color(red: 0.2, green: 0.6, blue: 0.95).opacity(0.10),
						Color(red: 0.72, green: 0.45, blue: 1).opacity(0.14),
					],
					startPoint: .topLeading, endPoint: .bottomTrailing))
			// Specular sheen sweeping the top edge.
			Ellipse()
				.fill(LinearGradient(colors: [.white.opacity(_scheme == .dark ? 0.28 : 0.55), .clear],
				                     startPoint: .top, endPoint: .bottom))
				.frame(height: 150)
				.offset(y: -95)
				.blur(radius: 18)
			// Glass bubble, top trailing corner.
			Circle()
				.fill(RadialGradient(
					colors: [.white.opacity(0.75), .white.opacity(0.08)],
					center: UnitPoint(x: 0.35, y: 0.3),
					startRadius: 2, endRadius: 26))
				.frame(width: 44, height: 44)
				.overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
				.offset(x: -14, y: 10)
		}
	}
}

private struct _WatusiGreenPill: View {
	let title: String
	var trailing: String? = nil
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Spacer(minLength: 0)
				Text(title)
					.font(.wasm(.headline))
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				Image(systemName: "arrow.triangle.2.circlepath")
					.font(.wasm(.subheadline).weight(.bold))
					.frame(width: 34, height: 34)
					.background(Color.white.opacity(0.28), in: Circle())
					.overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
				if let trailing {
					Text(verbatim: trailing)
						.font(.wasm(.footnote).weight(.semibold))
						.opacity(0.9)
				}
				Spacer(minLength: 0)
			}
			.foregroundStyle(.white)
			.frame(maxWidth: .infinity)
			.frame(height: 58)
			.background(
				ZStack {
					Capsule().fill(LinearGradient(
						colors: [Color(red: 0.25, green: 0.95, blue: 0.55),
						         Color(red: 0.05, green: 0.72, blue: 0.38)],
						startPoint: .top, endPoint: .bottom))
					Capsule().fill(LinearGradient(
						colors: [.white.opacity(0.45), .clear],
						startPoint: .top, endPoint: .center))
				}
			)
			.overlay(Capsule().strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
			.shadow(color: _watusiPill.opacity(0.65), radius: 18, y: 7)
		}
		.buttonStyle(PressableStyle(scale: 0.98))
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
					.frame(width: min(340, geometry.size.width - 40))
					.frame(maxHeight: min(620, geometry.size.height - 48))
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
	/// Overlay presentation has no sheet to dismiss: the presenter
	/// clears its state here. Falls back to sheet dismiss if a
	/// legacy sheet call site ever returns.
	var onClose: (() -> Void)? = nil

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

	private func _close() {
		if let onClose { onClose() } else { dismiss() }
	}

	/// Hide, don't cancel: browse normally while the update
	/// continues behind the floating pill, tap it to reopen.
	private func _hide() {
		_manager.hideCard(release)
		_close()
	}

	var body: some View {
		_FloatingCard(onTapOutside: {
			if _isWorking { _hide() } else { _close() }
		}) { containerHeight in
			_card(containerHeight: containerHeight)
		}
		.onAppear { _manager.setShown(true) }
		.onDisappear { _manager.setShown(false) }
	}

	@ViewBuilder
	private func _card(containerHeight: CGFloat) -> some View {
		if _isWorking {
			_WatusiCard(title: _title, subtitle: _subtitle, notes: "",
			            notesMaxHeight: 0,
			            versionChip: "v\(release.version)",
			            onClose: _isCancellable ? nil : { _close() }) {
				VStack(spacing: 14) {
					SelfUpdateProgressView(release: release)
					_hideButton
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
			            notesMaxHeight: 196,
			            eyebrow: release.change == .update
			            	? String.localized("Update Available") : nil,
			            versionChip: "v\(release.version)",
			            onClose: { _close() }) {
				_footer
			}
		}
	}

	/// Secondary glass capsule: put the card away, keep the
	/// update (or the offer) alive behind the floating pill.
	private var _hideButton: some View {
		Button(action: _hide) {
			Label(String.localized("Hide"), systemImage: "eye.slash")
				.font(.wasm(.subheadline).weight(.semibold))
				.frame(maxWidth: .infinity)
				.frame(height: 46)
				.background(.ultraThinMaterial, in: Capsule())
				.overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
		}
		.buttonStyle(PressableStyle(scale: 0.98))
		.accessibilityHint(String.localized("Hide the update card and keep browsing. The update continues in the background."))
	}

	private var _footer: some View {
		VStack(spacing: 14) {
			if _manager.phase == .signedReady {
				Label(
					String.localized("Downloaded and signed with your remembered certificate. Set up pairing in Installation settings, then try again. Update files are deleted after use and never stay in the Library."),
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

			_WatusiGreenPill(
				title: _failure == nil ? _actionTitle : String.localized("Try Again"),
				trailing: release.assetSize > 0
					? ByteCountFormatter.string(fromByteCount: release.assetSize, countStyle: .file)
					: nil
			) {
				_manager.beginUpdate(to: release)
			}

			_hideButton

			if offersReminders, _failure == nil {
				HStack(spacing: 28) {
					Button(String.localized("Remind Me Later")) { _close() }
						.foregroundStyle(_watusiGreen)
					Button(String.localized("Ignore This Version"), role: .destructive) {
						_manager.ignore(release.tag)
						_close()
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

/// Same liquid-glass card, shown once on first launch after
/// updating, with that version's What's New as feature rows.
struct PostUpdateSheet: View {
	let info: PostUpdateInfo
	var onClose: (() -> Void)? = nil
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		_FloatingCard(onTapOutside: { _close() }) { containerHeight in
			_WatusiCard(
				title: .localized("You're on the latest version"),
				subtitle: "WasmSign v\(info.version)",
				notes: info.notes,
				notesMaxHeight: 196,
				eyebrow: String.localized("You're on the latest version"),
				versionChip: "v\(info.version)",
				onClose: { _close() }
			) {
				_WatusiGreenPill(title: .localized("Got It")) { _close() }
			}
		}
		.onDisappear { SelfUpdateManager.shared.markPostUpdateSeen() }
	}

	private func _close() {
		SelfUpdateManager.shared.markPostUpdateSeen()
		if let onClose { onClose() } else { dismiss() }
	}
}

// MARK: - Hidden update pill

/// Floating glass pill left behind when the update card is
/// hidden: live status while the update runs in the background,
/// one tap reopens the card exactly as it was.
struct SelfUpdateHiddenPill: View {
	@ObservedObject private var _manager = SelfUpdateManager.shared
	@ObservedObject private var _bottomBar = BottomBarMetrics.shared

	private var _fraction: Double? {
		switch _manager.phase {
		case .downloading(let value): value
		case .installing where _manager.installProgress > 0: _manager.installProgress
		default: nil
		}
	}

	private var _isFailed: Bool {
		if case .failed = _manager.phase { true } else { false }
	}

	private func _label(_ release: SelfUpdateRelease) -> String {
		switch _manager.phase {
		case .idle:
			String.localized("Update to %@", arguments: release.version)
		case .downloading(let value):
			"\(String.localized("Updating")) \(Int((value * 100).rounded()))%"
		case .importing:
			String.localized("Prepare")
		case .signing:
			String.localized("Sign")
		case .installing:
			String.localized("Install")
		case .signedReady:
			String.localized("Update Ready")
		case .failed:
			String.localized("Update Failed")
		case .done:
			String.localized("Updating")
		}
	}

	var body: some View {
		if let release = _manager.hiddenRelease {
			Button { _manager.reopenCard() } label: {
				HStack(spacing: 9) {
					ZStack {
						if let fraction = _fraction {
							Circle()
								.stroke(Color.white.opacity(0.3), lineWidth: 2.5)
							Circle()
								.trim(from: 0, to: min(1, max(0, fraction)))
								.stroke(_watusiPill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
								.rotationEffect(.degrees(-90))
								.animation(.easeInOut(duration: 0.3), value: fraction)
						}
						Image(systemName: _isFailed
							? "exclamationmark.triangle.fill"
							: _manager.phase == .signedReady
								? "checkmark.circle.fill"
								: "arrow.triangle.2.circlepath")
							.font(.wasm(.footnote).weight(.bold))
							.foregroundStyle(_isFailed ? .red : _watusiGreen)
					}
					.frame(width: 26, height: 26)
					Text(verbatim: _label(release))
						.font(.wasm(.subheadline).weight(.semibold))
						.lineLimit(1)
					Image(systemName: "chevron.up")
						.font(.wasm(.caption2).weight(.bold))
						.opacity(0.55)
				}
				.padding(.horizontal, 15)
				.padding(.vertical, 11)
				.background(.ultraThinMaterial, in: Capsule())
				.overlay(Capsule().strokeBorder(
					LinearGradient(colors: [.white.opacity(0.7), _mintBottom.opacity(0.45)],
					               startPoint: .topLeading, endPoint: .bottomTrailing),
					lineWidth: 1))
				.shadow(color: (_isFailed ? Color.red : _watusiGreen).opacity(0.35), radius: 16, y: 6)
			}
			.buttonStyle(PressableStyle(scale: 0.97))
			.accessibilityLabel(String.localized("Show update card"))
			.padding(.leading, 16)
			.padding(.bottom, 60 + _bottomBar.height)
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}
}
