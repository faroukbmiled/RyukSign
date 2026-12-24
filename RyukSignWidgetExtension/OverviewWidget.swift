//
//  OverviewWidget.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import SwiftUI
import WidgetKit

struct OverviewWidget: Widget {
	var body: some WidgetConfiguration {
		StaticConfiguration(kind: "overview", provider: SnapshotProvider()) { entry in
			OverviewWidgetView(entry: entry).widgetSurface()
		}
		.configurationDisplayName("Overview")
		.description("Certificate, app updates and VPN in one place.")
		.supportedFamilies([.systemMedium])
	}
}

private struct OverviewWidgetView: View {
	let entry: SnapshotEntry

	private var _status: CertificateStatus { CertificateStatus(entry) }

	var body: some View {
		HStack(spacing: 16) {
			Link(destination: WidgetLink.certificates) {
				VStack(spacing: 8) {
					CertificateRing(status: _status).aspectRatio(1, contentMode: .fit)
					Text(_status.title)
						.font(.caption.weight(.semibold))
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.minimumScaleFactor(0.8)
				}
			}
			VStack(spacing: 8) {
				Link(destination: WidgetLink.updates) {
					_tile("App Updates") {
						Text(verbatim: "\(entry.snapshot.updateCount)")
							.font(.system(size: 20, weight: .bold, design: .rounded))
							.widgetAccentable()
					}
				}
				VPNButton(entry: entry) { isOn in
					_tile("Built-in VPN") { VPNBadge(isOn: isOn, size: 34) }
				}
			}
		}
	}

	private func _tile<Value: View>(_ title: LocalizedStringKey, @ViewBuilder value: () -> Value) -> some View {
		HStack {
			Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
			Spacer(minLength: 8)
			value()
		}
		.widgetTile()
	}
}
