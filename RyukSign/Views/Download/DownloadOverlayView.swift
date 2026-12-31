//
//  DownloadOverlayView.swift
//  RyukSign
//
//  Created by Ryuk on 13.10.2025.
//

import SwiftUI
import NimbleViews

/// What the floating download button opens: one chic
/// clear-glass card floating over the app (no opaque grey
/// sheet), header actions and row buttons inverted
/// white/black glass like everywhere else.
struct DownloadMenu: View {
	@Binding var isPresented: Bool
	/// Navigating while the card is still up gets lost
	@Binding var afterClose: (() -> Void)?

	@ObservedObject private var _manager = DownloadManager.shared
	@StateObject private var _model = DownloadsSummaryModel()
	@AppStorage("Feather.dynamicOverlaySize") private var _fitsContent = true
	@Environment(\.glassClarity) private var _clarity
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }

	@State private var _headerHeight: CGFloat = 78
	@ScaledMetric private var _rowHeight: CGFloat = 68
	@ScaledMetric private var _sectionHeight: CGFloat = 36

	/// Extra clearance under the card, past what the
	/// presenter already adds (safe area + 12). 52 lifts
	/// the card a little above the floating tab bar so
	/// the two glass surfaces never touch or overlap —
	/// a small breathing gap, not a float. Reported in
	/// `cardHeight` below.
	private var _tabBarClearance: CGFloat {
		// The landscape bar is shorter and height is scarce,
		// so it gets a smaller lift: 24 vs portrait's 52.
		guard UIDevice.current.userInterfaceIdiom == .phone else { return 0 }
		return _isLandscape ? 24 : 52
	}

	/// Readability floor under the card glass. The shared
	/// surface frost is only ~13% at the default clarity
	/// (flat fill, no blur), so over a text-heavy page
	/// the rows behind read straight through the card
	/// and collided with its own title and rows. This
	/// card is modal, so it keeps a floor: the slider
	/// still moves it (frostier towards Frosted), but
	/// even at Clear the page behind stays a faint
	/// shape, never readable text. Plain fill, no blur
	/// pass, so scrolling the list stays free.
	private var _readabilityFloor: Double {
		// Strong frost (reported unreadable 2026-12-31:
		// page text showed straight through at the old
		// 0.42 base / 0.80 cap, and 0.88 still let the
		// saturated Home field tint the card and wash
		// out the secondary row text). Floor is now
		// 0.94 even at Clear, up to 0.99 towards
		// Frosted: this is a modal card, so the page
		// behind is at most a faint colour wash and
		// never readable text, in light or dark. The
		// glass rim + top sheen (under the text, see
		// body) keep the glass look; plain fill, no
		// blur pass, so scrolling stays free.
		min(1.0, 0.985 + GlassTransparency.surfaceFrost(_clarity) * 0.30)
	}

	private var _summary: DownloadProgressSummary { _model.summary }
	private var _isPaused: Bool { _summary.phase == .paused }
	private var _isIdle: Bool { _manager.downloads.isEmpty && _manager.failedDownloads.isEmpty }

	private var _height: CGFloat {
		let screen = UIScreen.main.bounds.height
		// Landscape: 0.68 of ~390pt starves the list; the
		// presenter already clamps to the safe area, so
		// allow 0.84 there. Portrait keeps 0.68.
		let cap = _isLandscape ? max(220, screen - _tabBarClearance - 58) : screen * 0.68
		guard _fitsContent else { return cap }
		let recent = _manager.recent.isEmpty ? 0 : _sectionHeight + _rowHeight * CGFloat(_manager.recent.count)
		let fitted = _headerHeight + _rowHeight * CGFloat(_manager.downloads.count) + recent
		// Never shorter than header + one row, never taller
		// than the screen leaves above the safe area; the
		// list scrolls for anything beyond that.
		// Capped well under the screen so card + top pad +
		// tab-bar clearance always fit the presented frame;
		// a taller report was clipped by the frame and the
		// fixed-height card overflowed over the tab bar.
		return min(max(fitted, _headerHeight + _rowHeight), cap)
	}

	private var _status: String {
		guard !_manager.downloads.isEmpty else { return .localized("%lld failed", arguments: _manager.failedDownloads.count) }
		guard _summary.phase == .downloading, _model.speed > 0 else { return _summary.detail }
		let left = Double(_model.bytesExpected - _model.bytesDownloaded) / Double(_model.speed)
		return "\(_model.speed.formattedByteCount)/s" + (left > 0 ? " · \(DownloadTime.left(left))" : "")
	}

	var body: some View {
		VStack(spacing: 0) {
			_header.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _headerHeight = $0 }
			_list
		}
		.frame(height: _height)
		.background {
			ZStack {
				RoundedRectangle(cornerRadius: 32, style: .continuous)
					.fill(Color(.systemBackground).opacity(_readabilityFloor))
				// A whisper of light across the top of
				// the glass — static gradient, no live
				// blur of our own, so scrolling stays
				// free. In the background, UNDER the
				// text: as an overlay it sat on top of
				// the title and first rows and washed
				// them out, worst in light mode.
				LinearGradient(
					colors: [.white.opacity(0.05), .white.opacity(0.01), .clear],
					startPoint: .top, endPoint: .center
				)
				.clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
			}
		}
		.clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
		.wasmGlassSurface(corner: 32)
		.overlay(alignment: .top) {
			Capsule().fill(Color.primary.opacity(0.22)).frame(width: 38, height: 5).padding(.top, 8)
		}
		.shadow(color: .black.opacity(0.22), radius: 24, y: 10)
		.padding(.horizontal, 12)
		.padding(.top, 10)
		.padding(.bottom, _tabBarClearance)
		// Exactly the reported height, anchored to the top
		// of the presented frame. The old maxHeight +
		// ignoresSafeArea let the card overflow below the
		// frame (and the screen) when the frame was stale.
		.frame(maxWidth: .infinity, alignment: .top)
		.modifier(DownloadSheetClearBackground())
		.cardHeight(_height + 10 + _tabBarClearance)
		.task(id: _manager.downloads.map(\.id)) { _model.bind(to: _manager.downloads) }
		.onChange(of: _isIdle) { if $0 { isPresented = false } }
	}

	private var _header: some View {
		VStack(spacing: 14) {
			HStack(spacing: 8) {
				Button(action: _openPage) {
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 5) {
							Text(verbatim: .localized("Downloads")).font(.wasm(.title3).bold())
							Image(systemName: "chevron.forward").font(.wasm(.footnote).bold()).foregroundStyle(.secondary)
						}
						Text(_status)
							.font(.wasm(.subheadline).weight(.medium))
							.foregroundStyle(Color.primary.opacity(0.85))
							.monospacedDigit()
					}
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.layoutPriority(1)
				.accessibilityHint(String.localized("Show All"))

				Spacer(minLength: 0)

				// One download already has pause/resume on its
				// row; a second pause-all here only crowded the
				// title into the buttons. Keep it for many.
				if _manager.downloads.count > 1, _summary.downloadingCount + _summary.pausedCount > 0 {
					RoundButton(title: _isPaused ? String.localized("Resume All") : String.localized("Pause All"), systemImage: _isPaused ? "play.fill" : "pause.fill") {
						_isPaused ? _manager.resumeAllDownloads() : _manager.pauseAllDownloads()
					}
				}
				Menu { _menu } label: {
					RoundButton.Face(title: .localized("Options"), systemImage: "ellipsis", tint: .wasmAction)
				}
				RoundButton(title: .localized("Close"), systemImage: "xmark", tint: .wasmAction) { isPresented = false }
			}

			if _manager.downloads.count > 1 {
				DownloadPhaseBar(phase: _summary.phase, progress: _summary.progress, height: 5)
			}
		}
		.padding(.horizontal, 16)
		.padding(.top, 20)
		.padding(.bottom, 6)
	}

	@ViewBuilder
	private var _menu: some View {
		Button(String.localized("Show All"), systemImage: "list.bullet", action: _openPage)
		if !_manager.recent.isEmpty {
			Button(String.localized("Clear Recent"), systemImage: "checkmark.circle") { _manager.clearRecent() }
		}
		if _manager.downloads.contains(where: \.canCancel) {
			Button(String.localized("Cancel All"), systemImage: "xmark.circle", role: .destructive) {
				Confirmation.cancelDownloads.ask(String.localized("Cancel All"), button: .localized("Proceed")) {
					_manager.downloads.filter(\.canCancel).forEach(_manager.cancelDownload)
				}
			}
		}
	}

	private var _list: some View {
		let library = Storage.shared.libraryUUIDs
		return List {
			ForEach(_manager.downloads) { download in
				ActiveDownloadRow(download: download, showsCancel: true, leave: _leave)
					.modifier(MenuRow(height: _rowHeight))
			}

			if !_manager.recent.isEmpty {
				Text(verbatim: .localized("Recent"))
					.font(.wasm(.subheadline).weight(.semibold))
					.foregroundStyle(Color.primary.opacity(0.85))
					.frame(maxWidth: .infinity, alignment: .leading)
					.modifier(MenuRow(height: _sectionHeight))
				ForEach(_manager.recent) { record in
					DownloadHistoryRow(record: record, isInLibrary: library.contains(record.libraryUUID ?? ""), leave: _leave) { _manager.dismissRecent([record]) }
						.modifier(MenuRow(height: _rowHeight))
				}
			}
		}
		.listStyle(.plain)
		.scrollContentBackground(.hidden)
		.safeAreaInset(edge: .bottom) { Color.clear.frame(height: 10) }
		.environment(\.defaultMinListRowHeight, 0)
	}

	private func _openPage() { _leave(DownloadsNavigator.shared.open) }

	private func _leave(_ action: @escaping () -> Void) {
		afterClose = action
		isPresented = false
	}
}

private struct MenuRow: ViewModifier {
	let height: CGFloat

	func body(content: Content) -> some View {
		content
			.frame(minHeight: height)
			.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
			.listRowBackground(Color.clear)
			.listRowSeparator(.visible, edges: .bottom)
			.listRowSeparatorTint(Color.primary.opacity(0.08))
	}
}

/// The downloads card is its own floating glass surface, so
/// the sheet behind it must be transparent — no grey sheet
/// box around the glass (iOS 16.4+; older keeps the sheet).
private struct DownloadSheetClearBackground: ViewModifier {
	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			content
				.presentationBackground(.clear)
				.presentationDragIndicator(.hidden)
		} else {
			content.presentationDragIndicator(.hidden)
		}
	}
}
