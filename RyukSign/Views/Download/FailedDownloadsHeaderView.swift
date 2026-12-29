//
//  FailedDownloadsHeaderView.swift
//  RyukSign
//
//  Created by Ryuk on 01.12.2026.
//

import SwiftUI

struct FailedDownloadsHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager

	var body: some View {
		let failed = downloadManager.failedDownloads

		VStack(spacing: 4) {
			HStack {
				Text(verbatim: .localized("Failed"))
					.font(.wasm(.caption).weight(.semibold))
					.foregroundColor(.secondary)

				Spacer()

				Button(String.localized("Clear")) {
					downloadManager.dismissRecent(failed)
				}
				.font(.wasm(.caption).weight(.semibold))
				.buttonStyle(.borderless)

				Button(String.localized("Show All")) { DownloadsNavigator.shared.open() }
					.font(.wasm(.caption).weight(.semibold))
					.buttonStyle(.borderless)
					.padding(.leading, 10)
			}
			.padding(.horizontal, 12)

			ForEach(failed) { record in
				DownloadRecordRow(record: record)
			}
		}
		.padding(.vertical, 10)
		.background(Color(uiColor: .secondarySystemBackground))
		.clipShape(RoundedRectangle(cornerRadius: 12))
		.padding(.horizontal)
		.padding(.top, 6)
		.animation(.spring(response: 0.3, dampingFraction: 0.8), value: failed.map(\.id))
	}
}
