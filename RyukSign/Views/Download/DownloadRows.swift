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
		if let note = _model.note { return note }
		let bytes = "\(_model.bytesDownloaded.formattedByteCount) / \(_model.totalBytes.formattedByteCount)"
		switch _model.phase {
		case .downloading where _model.showsByteCount:
			return [bytes, _model.secondsLeft.map(DownloadTime.left)].compactMap { $0 }.joined(separator: " · ")
		case .paused where _model.showsByteCount:
			return "\(_model.phase.title) · \(bytes)"
		case .downloading, .queued:
			return .localized("Starting...")
		default:
			return _model.phase.title
		}
	}

	var body: some View {
		HStack(spacing: NBSpacing.row) {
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
				Text(download.fileName).font(.headline).lineLimit(1)
				Text(_status)
					.font(.subheadline)
					.foregroundStyle(_model.phase == .paused ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
					.monospacedDigit()
					.lineLimit(1)
					.minimumScaleFactor(0.7)
			}
			Spacer(minLength: 0)
			if !isEditing, _model.phase == .paused || download.canPause {
				RoundButton(
					title: _model.isPaused ? .localized("Resume") : .localized("Pause"),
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
				Button(.localized("Cancel"), systemImage: "xmark", role: .destructive, action: _cancel)
			}
		}
		.swipeActions(edge: .leading) {
			if _model.isPaused || download.canPause {
				Button(_model.isPaused ? .localized("Resume") : .localized("Pause"), systemImage: _model.isPaused ? "play" : "pause", action: _toggle)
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
			Button(_model.isPaused ? .localized("Resume") : .localized("Pause"), systemImage: _model.isPaused ? "play" : "pause", action: _toggle)
		}
		if !download.url.isFileURL {
			Button(.localized("Copy Download URL"), systemImage: "link") { UIPasteboard.general.string = download.url.absoluteString }
		}
		if !download.isManual, !download.onlyArchiving {
			Button(.localized("Show in Sources"), systemImage: TabEnum.sources.icon) {
				leave { AppNavigationManager.shared.navigateToApp(appId: download.sourceAppID, appName: download.fileName, sourceIdentifier: download.origin?.source) }
			}
		}
		if let onSelect {
			Button(.localized("Select"), systemImage: "checkmark.circle", action: onSelect)
		}
		if download.canCancel {
			Button(.localized("Cancel"), systemImage: "xmark", role: .destructive, action: _cancel)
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
			record.sourceName ?? (record.url.isFileURL ? .localized("Imported") : record.url.host),
			record.byteCount > 0 ? record.byteCount.formattedByteCount : nil
		].compactMap { $0 }.joined(separator: " · ")
	}

	var body: some View {
		HStack(alignment: _showsFullError ? .top : .center, spacing: NBSpacing.row) {
			DownloadIcon(image: UIImage(contentsOfFile: _history.iconURL(for: record).path), url: record.iconURL, size: Metrics.icon)
				.overlay(alignment: .bottomTrailing) { _badge }
				.frame(width: Metrics.slot)

			VStack(alignment: .leading, spacing: 3) {
				Text(record.fileName).font(.headline).lineLimit(1)
				Text(_subtitle)
					.font(.subheadline)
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
							.font(.footnote)
							.foregroundStyle(.secondary)
							.monospacedDigit()
						if isInLibrary {
							Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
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
			Button(.localized("Remove"), systemImage: "trash", role: .destructive, action: onRemove)
		}
		.swipeActions(edge: .leading) {
			if record.canRestart {
				Button(record.failed ? .localized("Retry") : .localized("Download Again"), systemImage: "arrow.clockwise", action: _restart)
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
			.font(.system(size: 9, weight: .heavy))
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
			Button(.localized("Show in Library"), systemImage: TabEnum.library.icon, action: _reveal)
		}
		if record.canRestart {
			Button(record.failed ? .localized("Retry") : .localized("Download Again"), systemImage: "arrow.clockwise", action: _restart)
		}
		if record.isFromSource {
			Button(.localized("Show in Sources"), systemImage: TabEnum.sources.icon) {
				leave { AppNavigationManager.shared.navigateToApp(appId: record.sourceAppID, appName: record.fileName, sourceIdentifier: record.origin?.source) }
			}
		}
		if !record.url.isFileURL {
			Button(.localized("Copy Download URL"), systemImage: "link") { UIPasteboard.general.string = record.url.absoluteString }
		}
		if let error = record.error {
			Button(.localized("Copy Error"), systemImage: "doc.on.doc") { UIPasteboard.general.string = error }
		}
		if let onSelect {
			Button(.localized("Select"), systemImage: "checkmark.circle", action: onSelect)
		}
		Button(.localized("Remove"), systemImage: "trash", role: .destructive, action: onRemove)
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
		}
	}
}

struct RoundButton: View {
	let title: String
	let systemImage: String
	var tint = Color.accentColor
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
				.font(.subheadline.weight(.bold))
				.foregroundStyle(tint)
				.frame(width: 36, height: 36)
				.background(Color(.quaternarySystemFill), in: Circle())
				.contentShape(Circle())
				.accessibilityLabel(title)
		}
	}
}
