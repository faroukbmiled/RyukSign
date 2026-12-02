//
//  DownloadRecordRow.swift
//  RyukSign
//
//  Created by Ryuk on 01.12.2026.
//

import SwiftUI

struct DownloadRecordRow: View {
	let record: DownloadRecord
	var background: Color = .clear
	var onShowInLibrary: () -> Void = {}

	private var canShowInLibrary: Bool {
		!record.failed && !TabBarPreferences.shared.isHidden(.library)
	}

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: record.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
				.font(.title3)
				.foregroundStyle(record.failed ? .red : .green)

			VStack(alignment: .leading, spacing: 2) {
				Text(record.fileName)
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)

				Text(record.error ?? .localized("Completed"))
					.font(.caption)
					.foregroundColor(.secondary)
					.lineLimit(2)
			}

			Spacer(minLength: 8)

			if record.canRetry {
				_circleButton(.localized("Retry"), systemImage: "arrow.clockwise", tint: .accentColor) {
					DownloadManager.shared.retry(record)
				}
			}

			_circleButton(.localized("Remove"), systemImage: "xmark", tint: .secondary) {
				DownloadManager.shared.removeRecord(record)
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 9)
		.background(background)
		.clipShape(RoundedRectangle(cornerRadius: 12))
		.contentShape(Rectangle())
		.onTapGesture {
			if canShowInLibrary { _showInLibrary() }
		}
		.contextMenu {
			if record.canRetry {
				Button(.localized("Retry"), systemImage: "arrow.clockwise") {
					DownloadManager.shared.retry(record)
				}
			}
			if canShowInLibrary {
				Button(.localized("Show in Library"), systemImage: TabEnum.library.icon, action: _showInLibrary)
			}
			if let error = record.error {
				Button(.localized("Copy"), systemImage: "doc.on.doc") {
					UIPasteboard.general.string = error
				}
			}
			Button(.localized("Remove"), systemImage: "trash", role: .destructive) {
				DownloadManager.shared.removeRecord(record)
			}
		}
	}

	private func _showInLibrary() {
		TabSelectionObserver.shared.selectedTab = .library
		onShowInLibrary()
	}

	private func _circleButton(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: systemImage)
				.accessibilityLabel(title)
				.font(.caption.weight(.semibold))
				.foregroundStyle(tint)
				.frame(width: 28, height: 28)
				.background(tint.opacity(0.15))
				.clipShape(Circle())
		}
		.buttonStyle(.borderless)
	}
}
