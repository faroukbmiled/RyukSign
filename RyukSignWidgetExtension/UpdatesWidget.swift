//
//  UpdatesWidget.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import SwiftUI
import WidgetKit

struct UpdatesWidget: Widget {
	var body: some WidgetConfiguration {
		StaticConfiguration(kind: "updates", provider: SnapshotProvider()) { entry in
			UpdatesWidgetView(snapshot: entry.snapshot)
				.widgetSurface()
				.widgetURL(WidgetLink.updates)
		}
		.configurationDisplayName("App Updates")
		.description("Apps in your library with a new version.")
		.supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryInline])
	}
}

private struct UpdatesWidgetView: View {
	let snapshot: WidgetSnapshot
	@Environment(\.widgetFamily) private var _family

	private var _count: Int { snapshot.updateCount }

	var body: some View {
		switch _family {
		case .accessoryCircular: _circular
		case .accessoryInline: _inline
		case .systemMedium: _list(rows: 3)
		case .systemLarge: _list(rows: 7)
		default: _small
		}
	}

	private var _small: some View {
		VStack(alignment: .leading, spacing: 0) {
			if _count == 0 {
				Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(.green)
			} else {
				HStack(spacing: -8) {
					ForEach(snapshot.updates.prefix(3)) { WidgetAppIcon(name: $0.name, data: $0.icon, size: 36) }
				}
			}
			Spacer(minLength: 8)
			if _count > 0 {
				Text(verbatim: "\(_count)").font(.system(size: 34, weight: .bold, design: .rounded)).widgetAccentable()
			}
			Text(_count == 0 ? "Up to Date" : "App Updates")
				.font(.footnote.weight(.semibold))
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.minimumScaleFactor(0.8)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
	}

	@ViewBuilder
	private func _list(rows: Int) -> some View {
		if _count == 0 {
			VStack(spacing: 8) {
				Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(.green)
				Text("Up to Date").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else {
			VStack(alignment: .leading, spacing: 8) {
				HStack {
					Text("App Updates")
					Spacer()
					Text(verbatim: "\(_count)").monospacedDigit()
				}
				.font(.footnote.weight(.semibold))
				.foregroundStyle(.secondary)

				ForEach(snapshot.updates.prefix(rows)) { update in
					HStack(spacing: 10) {
						WidgetAppIcon(name: update.name, data: update.icon, size: rows > 3 ? 32 : 26)
						Text(update.name).font(.subheadline.weight(.medium)).lineLimit(1)
						Spacer(minLength: 8)
						Text(update.version).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
					}
				}
				Spacer(minLength: 0)
			}
		}
	}

	private var _circular: some View {
		ZStack {
			AccessoryWidgetBackground()
			VStack(spacing: 0) {
				Image(systemName: _count == 0 ? "checkmark" : "arrow.down").font(.system(size: 13, weight: .bold))
				if _count > 0 {
					Text(verbatim: "\(_count)").font(.system(size: 20, weight: .bold, design: .rounded))
				}
			}
			.widgetAccentable()
		}
	}

	private var _inline: some View {
		Label {
			if _count == 0 { Text("Up to Date") } else { Text("App Updates") + Text(verbatim: ": \(_count)") }
		} icon: {
			Image(systemName: "arrow.down.circle")
		}
	}
}

struct WidgetAppIcon: View {
	let name: String
	let data: Data?
	let size: CGFloat

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
		Group {
			if let image = data.flatMap(UIImage.init) {
				Image(uiImage: image).resizable()
			} else {
				Color.secondary.opacity(0.3)
					.overlay { Text(name.prefix(1)).font(.system(size: size * 0.5, weight: .bold, design: .rounded)) }
			}
		}
		.frame(width: size, height: size)
		.clipShape(shape)
		.overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
	}
}
