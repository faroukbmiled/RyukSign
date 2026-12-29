//
//  DownloadRecordRow.swift
//  RyukSign
//
//  Created by Ryuk on 01.12.2026.
//

import SwiftUI

struct DownloadRecordRow: View {
	let record: DownloadRecord

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "exclamationmark.circle.fill")
				.font(.wasm(.title3))
				.foregroundStyle(.red)

			VStack(alignment: .leading, spacing: 2) {
				Text(record.fileName)
					.font(.wasm(.subheadline).weight(.semibold))
					.lineLimit(1)

				Text(verbatim: record.error ?? String.localized("Failed"))
					.font(.wasm(.caption))
					.foregroundColor(.secondary)
					.lineLimit(2)
			}

			Spacer(minLength: 8)

			if record.canRetry {
				_circleButton(String.localized("Retry"), systemImage: "arrow.clockwise", tint: .accentColor) {
					DownloadManager.shared.restart(record)
				}
			}

			_circleButton(String.localized("Remove"), systemImage: "xmark", tint: .secondary) {
				DownloadManager.shared.dismissRecent([record])
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 9)
		.clipShape(RoundedRectangle(cornerRadius: 12))
		.contentShape(Rectangle())
		.contextMenu {
			if record.canRetry {
				Button(String.localized("Retry"), systemImage: "arrow.clockwise") {
					DownloadManager.shared.restart(record)
				}
			}
			if let error = record.error {
				Button(String.localized("Copy"), systemImage: "doc.on.doc") {
					UIPasteboard.general.string = error
				}
			}
			Button(String.localized("Remove"), systemImage: "trash", role: .destructive) {
				DownloadManager.shared.dismissRecent([record])
			}
		}
	}

	private func _circleButton(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: systemImage)
				.accessibilityLabel(title)
				.font(.wasm(.caption).weight(.semibold))
				.foregroundStyle(tint)
				.frame(width: 28, height: 28)
				.background(tint.opacity(0.15))
				.clipShape(Circle())
		}
		.buttonStyle(.borderless)
	}
}
