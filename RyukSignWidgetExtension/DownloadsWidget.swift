//
//  DownloadsWidget.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import SwiftUI
import WidgetKit

struct DownloadsWidget: Widget {
	var body: some WidgetConfiguration {
		StaticConfiguration(kind: "downloads", provider: SnapshotProvider()) { entry in
			DownloadsWidgetView(downloads: entry.snapshot.downloads, date: entry.date)
				.widgetSurface()
				.widgetURL(WidgetLink.downloads)
		}
		.configurationDisplayName("Downloads")
		.description("What's downloading and what finished last.")
		.supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
	}
}

private struct DownloadsWidgetView: View {
	let downloads: [WidgetSnapshot.Download]
	let date: Date
	@Environment(\.widgetFamily) private var _family

	private var _active: [WidgetSnapshot.Download] { downloads.filter(\.isActive) }

	var body: some View {
		switch _family {
		case .accessoryCircular: _circular
		case .systemMedium: _medium
		default: _small
		}
	}

	private var _circular: some View {
		ZStack {
			AccessoryWidgetBackground()
			VStack(spacing: 0) {
				Image(systemName: _active.isEmpty ? "checkmark" : "arrow.down").font(.system(size: 13, weight: .bold))
				if !_active.isEmpty {
					Text(verbatim: "\(_active.count)").font(.system(size: 20, weight: .bold, design: .rounded))
				}
			}
			.widgetAccentable()
		}
	}

	@ViewBuilder
	private var _small: some View {
		if let download = downloads.first {
			VStack(alignment: .leading, spacing: 0) {
				HStack(alignment: .top) {
					WidgetAppIcon(name: download.name, data: download.icon, size: 44)
					Spacer()
					if _active.count > 1 {
						Text(verbatim: "+\(_active.count - 1)").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
					}
				}
				Spacer(minLength: 8)
				Text(download.name).font(.headline).lineLimit(1)
				DownloadState(download: download, date: date)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
		} else {
			_empty
		}
	}

	@ViewBuilder
	private var _medium: some View {
		if downloads.isEmpty {
			_empty
		} else {
			VStack(alignment: .leading, spacing: 10) {
				ForEach(downloads.prefix(3)) { download in
					HStack(spacing: 10) {
						WidgetAppIcon(name: download.name, data: download.icon, size: 34)
						VStack(alignment: .leading, spacing: 2) {
							Text(download.name).font(.subheadline.weight(.semibold)).lineLimit(1)
							DownloadState(download: download, date: date)
						}
					}
				}
				Spacer(minLength: 0)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}

	private var _empty: some View {
		VStack(spacing: 8) {
			Image(systemName: "arrow.down.circle").font(.system(size: 34)).foregroundStyle(.secondary)
			Text("No Downloads").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

private struct DownloadState: View {
	let download: WidgetSnapshot.Download
	let date: Date

	var body: some View {
		switch download.state {
		case .running:
			if let start = download.start, let end = download.end, end > date {
				// Moves by itself, widgets only redraw a few times an hour
				ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
					.tint(.green)
			} else {
				_label("Downloading", "arrow.down", .secondary)
			}
		case .paused: _label("Paused", "pause.fill", .orange)
		case .processing: _label("Importing", "shippingbox.fill", .secondary)
		case .finished: _label("Done", "checkmark", .green)
		case .failed: _label("Failed", "exclamationmark", .red)
		}
	}

	private func _label(_ title: LocalizedStringKey, _ symbol: String, _ tint: Color) -> some View {
		Label(title, systemImage: symbol)
			.font(.footnote.weight(.semibold))
			.foregroundStyle(tint)
			.lineLimit(1)
	}
}
