//
//  DownloadOverlayView.swift
//  RyukSign
//
//  Created by Ryuk on 13.10.2025.
//

import SwiftUI
import NimbleViews

/// What the floating download button opens
struct DownloadMenu: View {
	@Binding var isPresented: Bool
	/// Navigating while the card is still up gets lost
	@Binding var afterClose: (() -> Void)?

	@ObservedObject private var _manager = DownloadManager.shared
	@StateObject private var _model = DownloadsSummaryModel()
	@AppStorage(DownloadMenuColor.key) private var _color = DownloadMenuColor.darkGrey
	@AppStorage("Feather.dynamicOverlaySize") private var _fitsContent = true
	@Environment(\.colorScheme) private var _colorScheme

	@State private var _headerHeight: CGFloat = 72
	@ScaledMetric private var _rowHeight: CGFloat = 74
	@ScaledMetric private var _sectionHeight: CGFloat = 40

	private var _summary: DownloadProgressSummary { _model.summary }
	private var _isPaused: Bool { _summary.phase == .paused }
	private var _isIdle: Bool { _manager.downloads.isEmpty && _manager.recent.isEmpty }

	private var _height: CGFloat {
		let screen = UIScreen.main.bounds.height
		guard _fitsContent else { return screen * 0.8 }
		let recent = _manager.recent.isEmpty ? 0 : _sectionHeight + _rowHeight * CGFloat(_manager.recent.count)
		return min(_headerHeight + _rowHeight * CGFloat(_manager.downloads.count) + recent, screen * 0.7)
	}

	private var _background: Color {
		_colorScheme == .dark ? _color.dark : Color(.systemBackground)
	}

	private var _status: String {
		guard !_manager.downloads.isEmpty else {
			let failures = _manager.failedDownloads.count
			return failures > 0 ? .localized("%lld failed", arguments: failures) : .localized("Completed")
		}
		guard _summary.phase == .downloading, _model.speed > 0 else { return _summary.detail }
		let left = Double(_model.bytesExpected - _model.bytesDownloaded) / Double(_model.speed)
		return "\(_model.speed.formattedByteCount)/s" + (left > 0 ? " · \(DownloadTime.left(left))" : "")
	}

	var body: some View {
		VStack(spacing: 0) {
			_header.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _headerHeight = $0 }
			_list
		}
		.background(_background.ignoresSafeArea())
		.overlay(alignment: .top) {
			Capsule().fill(.tertiary).frame(width: 36, height: 5).padding(.top, 7)
		}
		.cardHeight(_height)
		.task(id: _manager.downloads.map(\.id)) { _model.bind(to: _manager.downloads) }
		.task(id: _isIdle) { if _isIdle { isPresented = false } }
	}

	private var _header: some View {
		VStack(spacing: 14) {
			HStack(spacing: 10) {
				Button(action: _openPage) {
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 5) {
							Text(.localized("Downloads")).font(.title3.bold())
							Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary)
						}
						Text(_status)
							.font(.subheadline)
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityHint(String.localized("Show All"))

				Spacer(minLength: 0)

				if _summary.downloadingCount + _summary.pausedCount > 0 {
					RoundButton(title: _isPaused ? .localized("Resume All") : .localized("Pause All"), systemImage: _isPaused ? "play.fill" : "pause.fill") {
						_isPaused ? _manager.resumeAllDownloads() : _manager.pauseAllDownloads()
					}
				}
				Menu { _menu } label: {
					RoundButton.Face(title: .localized("Options"), systemImage: "ellipsis", tint: .secondary)
				}
				RoundButton(title: .localized("Close"), systemImage: "xmark", tint: .secondary) { isPresented = false }
			}

			if _manager.downloads.count > 1 {
				DownloadPhaseBar(phase: _summary.phase, progress: _summary.progress, height: 5)
			}
		}
		.padding(.horizontal, 20)
		.padding(.top, 24)
		.padding(.bottom, 8)
	}

	@ViewBuilder
	private var _menu: some View {
		Button(.localized("Show All"), systemImage: "list.bullet", action: _openPage)
		if !_manager.recent.isEmpty {
			Button(.localized("Clear Recent"), systemImage: "checkmark.circle") { _manager.clearRecent() }
		}
		if _manager.downloads.contains(where: \.canCancel) {
			Button(.localized("Cancel All"), systemImage: "xmark.circle", role: .destructive) {
				Confirmation.cancelDownloads.ask(.localized("Cancel All"), button: .localized("Proceed")) {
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
				Text(.localized("Recent"))
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.secondary)
					.padding(.leading, 4)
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
		.environment(\.defaultMinListRowHeight, 0)
		.animation(.smooth, value: _manager.downloads.map(\.id))
		.animation(.smooth, value: _manager.recent.map(\.id))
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
			.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 20))
			.listRowBackground(Color.clear)
			.listRowSeparator(.hidden)
	}
}
