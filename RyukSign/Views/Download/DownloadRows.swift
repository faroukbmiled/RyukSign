//
//  DownloadRows.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NukeUI
import NimbleViews

private enum Metrics {
	static let icon: CGFloat = 46
	/// Room for the progress ring, so finished rows line up with running ones
	static let slot: CGFloat = 56
}

// MARK: - Active
struct ActiveDownloadRow: View {
	let download: Download
	var isEditing = false
	var showsCancel = false
	var leave: (@escaping () -> Void) -> Void = { $0() }
	var onSelect: (() -> Void)?

	@StateObject private var _model = DownloadProgressModel()

	private var _status: String {
		let bytes = "\(_model.bytesDownloaded.formattedByteCount) / \(_model.totalBytes.formattedByteCount)"
		switch _model.phase {
		case .downloading where _model.showsByteCount:
			return ["\(Int(_model.phaseProgress * 100))%", bytes, _model.secondsLeft.map(DownloadTime.left)].compactMap { $0 }.joined(separator: " · ")
		case .paused where _model.showsByteCount:
			return "\(_model.phase.title) · \(bytes)"
		case .downloading, .queued:
			return .localized("Starting...")
		default:
			return _model.phase.title
		}
	}

	var body: some View {
		HStack(spacing: 10) {
			ProgressIcon(
				size: Metrics.icon,
				progress: _model.phaseProgress,
				isWaiting: _model.phase == .signing || _model.phase == .importing || _model.phaseProgress == 0,
				tint: _model.phase.tint
			) {
				DownloadIcon(url: download.iconURL, size: Metrics.icon)
			}
			.frame(width: Metrics.slot)

			VStack(alignment: .leading, spacing: 3) {
				Text(download.fileName)
					.font(.wasm(.headline))
					.lineLimit(1)
					.truncationMode(.tail)
				Text(_status)
					.font(.wasm(.subheadline))
					.foregroundStyle(_model.phase == .paused ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
					.monospacedDigit()
					.lineLimit(1)
					.minimumScaleFactor(0.85)
			}
			// Name/status take every point the fixed icon
			// slot and buttons leave, instead of colliding
			// with them or shrinking to unreadable.
			.frame(maxWidth: .infinity, alignment: .leading)
			.layoutPriority(1)
			if !isEditing, _model.phase == .paused || download.canPause {
				RoundButton(
					title: _model.isPaused ? String.localized("Resume") : String.localized("Pause"),
					systemImage: _model.isPaused ? "play.fill" : "pause.fill",
					action: _toggle
				)
			}
			if showsCancel, download.canCancel {
				RoundButton(title: .localized("Cancel"), systemImage: "xmark", tint: .red, action: _cancel)
			}
		}
		.contentShape(Rectangle())
		.contextMenu { _menu }
		.swipeActions(edge: .trailing) {
			if download.canCancel {
				Button(String.localized("Cancel"), systemImage: "xmark", role: .destructive, action: _cancel)
			}
		}
		.swipeActions(edge: .leading) {
			if _model.isPaused || download.canPause {
				Button(_model.isPaused ? String.localized("Resume") : String.localized("Pause"), systemImage: _model.isPaused ? "play" : "pause", action: _toggle)
					.tint(_model.isPaused ? .green : .orange)
			}
		}
		.onAppear { _model.bind(to: download) }
	}

	private func _toggle() { _model.isPaused ? download.resume() : download.pause() }
	private func _cancel() { DownloadManager.shared.cancelDownload(download) }

	@ViewBuilder
	private var _menu: some View {
		if _model.isPaused || download.canPause {
			Button(_model.isPaused ? String.localized("Resume") : String.localized("Pause"), systemImage: _model.isPaused ? "play" : "pause", action: _toggle)
		}
		if !download.url.isFileURL {
			Button(String.localized("Copy Download URL"), systemImage: "link") { UIPasteboard.general.string = download.url.absoluteString }
		}
		if !download.isManual, !download.onlyArchiving {
			Button(String.localized("Show in Sources"), systemImage: TabEnum.sources.icon) {
				leave { AppNavigationManager.shared.navigateToApp(appId: download.id, appName: download.fileName, sourceIdentifier: download.origin?.source) }
			}
		}
		if let onSelect {
			Button(String.localized("Select"), systemImage: "checkmark.circle", action: onSelect)
		}
		if download.canCancel {
			Button(String.localized("Cancel"), systemImage: "xmark", role: .destructive, action: _cancel)
		}
	}
}

// MARK: - History
struct DownloadHistoryRow: View {
	let record: DownloadRecord
	var isEditing = false
	let isInLibrary: Bool
	var leave: (@escaping () -> Void) -> Void = { $0() }
	var onSelect: (() -> Void)?
	let onRemove: () -> Void

	// The icon is saved after the record
	@ObservedObject private var _history = DownloadHistory.shared
	@State private var _showsFullError = false

	private var _subtitle: String {
		if let error = record.error {
			return _showsFullError ? error : error.components(separatedBy: "\n")[0]
		}
		return [
			record.origin?.version,
			record.sourceName ?? (record.url.isFileURL ? String.localized("Imported") : record.url.host),
			record.byteCount > 0 ? record.byteCount.formattedByteCount : nil
		].compactMap { $0 }.joined(separator: " · ")
	}

	var body: some View {
		HStack(alignment: _showsFullError ? .top : .center, spacing: NBSpacing.row) {
			DownloadIcon(image: LocalImageCache.image(atPath: _history.iconURL(for: record).path), url: record.iconURL, size: Metrics.icon)
				.overlay(alignment: .bottomTrailing) { _badge }
				.frame(width: Metrics.slot)

			VStack(alignment: .leading, spacing: 3) {
				Text(record.fileName).font(.wasm(.headline)).lineLimit(1)
				Text(_subtitle)
					.font(.wasm(.subheadline))
					.foregroundStyle(record.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
					.lineLimit(_showsFullError ? nil : record.failed ? 2 : 1)
			}
			Spacer(minLength: 0)
			if !isEditing {
				if record.canRetry {
					Button(action: _restart) { RowPill(title: .localized("Retry")) }.buttonStyle(.plain)
				} else {
					VStack(alignment: .trailing, spacing: 4) {
						Text(record.date, format: .dateTime.hour().minute())
							.font(.wasm(.footnote))
							.foregroundStyle(.secondary)
							.monospacedDigit()
						if isInLibrary {
							Image(systemName: "chevron.forward").font(.wasm(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
						}
					}
				}
			}
		}
		.contentShape(Rectangle())
		.if(!isEditing && (isInLibrary || record.error != nil)) { row in
			row.onTapGesture {
				if isInLibrary { _reveal() } else { withAnimation(.smooth) { _showsFullError.toggle() } }
			}
		}
		.contextMenu { _menu }
		.swipeActions(edge: .trailing) {
			Button(String.localized("Remove"), systemImage: "trash", role: .destructive, action: onRemove)
		}
		.swipeActions(edge: .leading) {
			if record.canRestart {
				Button(record.failed ? String.localized("Retry") : String.localized("Download Again"), systemImage: "arrow.clockwise", action: _restart)
					.tint(.accentColor)
			}
		}
	}

	private func _restart() { DownloadManager.shared.restart(record) }

	private func _reveal() {
		guard let uuid = record.libraryUUID else { return }
		leave { TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: uuid) }
	}

	private var _badge: some View {
		let (symbol, tint): (String, Color) = switch record.outcome {
		case .imported: ("checkmark", .green)
		case .signed: ("signature", .green)
		case .failed: ("exclamationmark", .red)
		}
		return Image(systemName: symbol)
			.font(.wasm(size: 9, weight: .heavy))
			.foregroundStyle(.white)
			.frame(width: 18, height: 18)
			.background(tint, in: Circle())
			.overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
			.offset(x: 5, y: 5)
			.accessibilityHidden(true)
	}

	@ViewBuilder
	private var _menu: some View {
		if isInLibrary {
			Button(String.localized("Show in Library"), systemImage: TabEnum.library.icon, action: _reveal)
		}
		if record.canRestart {
			Button(record.failed ? String.localized("Retry") : String.localized("Download Again"), systemImage: "arrow.clockwise", action: _restart)
		}
		if record.isFromSource {
			Button(String.localized("Show in Sources"), systemImage: TabEnum.sources.icon) {
				leave { AppNavigationManager.shared.navigateToApp(appId: record.downloadID, appName: record.fileName, sourceIdentifier: record.origin?.source) }
			}
		}
		if !record.url.isFileURL {
			Button(String.localized("Copy Download URL"), systemImage: "link") { UIPasteboard.general.string = record.url.absoluteString }
		}
		if let error = record.error {
			Button(String.localized("Copy Error"), systemImage: "doc.on.doc") { UIPasteboard.general.string = error }
		}
		if let onSelect {
			Button(String.localized("Select"), systemImage: "checkmark.circle", action: onSelect)
		}
		Button(String.localized("Remove"), systemImage: "trash", role: .destructive, action: onRemove)
	}
}

// MARK: - Parts
struct DownloadIcon: View {
	var image: UIImage?
	let url: URL?
	let size: CGFloat

	var body: some View {
		if let image {
			Image(uiImage: image).appIconStyle(size: size)
		} else {
			LazyImage(url: url) { state in
				(state.image ?? Image("App_Unknown")).appIconStyle(size: size)
			}
			.processors([.resize(width: size * 3)])
		}
	}
}

struct RoundButton: View {
	let title: String
	let systemImage: String
	var tint = Color.wasmAction
	let action: () -> Void

	var body: some View {
		Button(action: action) { Face(title: title, systemImage: systemImage, tint: tint) }
			.buttonStyle(.plain)
	}

	struct Face: View {
		let title: String
		let systemImage: String
		let tint: Color

		var body: some View {
			Image(systemName: systemImage)
				.font(.wasm(.subheadline).weight(.bold))
				.foregroundStyle(tint)
				.frame(width: 36, height: 36)
				.modifier(ClearGlassCircle())
				.contentShape(Circle())
				.accessibilityLabel(title)
		}
	}
}
