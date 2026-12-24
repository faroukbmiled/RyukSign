//
//  VPNWidget.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import AppIntents
import SwiftUI
import WidgetKit

struct VPNWidget: Widget {
	var body: some WidgetConfiguration {
		StaticConfiguration(kind: "vpn", provider: SnapshotProvider()) { entry in
			VPNWidgetView(entry: entry)
				.widgetSurface()
				.widgetURL(WidgetLink.vpn)
		}
		.configurationDisplayName("Built-in VPN")
		.description("Turn RyukSign's VPN on and off.")
		.supportedFamilies([.systemSmall, .accessoryCircular])
	}
}

private struct VPNWidgetView: View {
	let entry: SnapshotEntry
	@Environment(\.widgetFamily) private var _family

	var body: some View {
		VPNButton(entry: entry) { isOn in
			if _family == .accessoryCircular {
				ZStack {
					AccessoryWidgetBackground()
					Image(systemName: VPNBadge.symbol(isOn)).font(.system(size: 24, weight: .semibold)).widgetAccentable()
				}
			} else {
				VStack(alignment: .leading, spacing: 0) {
					VPNBadge(isOn: isOn, size: 48)
					Spacer(minLength: 8)
					Text(verbatim: "VPN").font(.headline)
					Text(entry.snapshot.vpn == nil ? "Set Up" : isOn ? "On" : "Off")
						.font(.footnote.weight(.semibold))
						.foregroundStyle(isOn ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
				.contentShape(Rectangle())
			}
		}
	}
}

struct VPNBadge: View {
	let isOn: Bool
	let size: CGFloat

	static func symbol(_ isOn: Bool) -> String { isOn ? "lock.shield.fill" : "lock.shield" }

	var body: some View {
		Image(systemName: Self.symbol(isOn))
			.font(.system(size: size * 0.46, weight: .semibold))
			.foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
			.frame(width: size, height: size)
			.background(isOn ? AnyShapeStyle(.green) : AnyShapeStyle(Color.primary.opacity(0.1)), in: Circle())
			.widgetAccentable()
	}
}

/// Switches in place once iOS allows it, before that a tap opens RyukSign
struct VPNButton<Content: View>: View {
	let entry: SnapshotEntry
	@ViewBuilder let content: (Bool) -> Content

	var body: some View {
		if #available(iOS 17.0, *), entry.snapshot.vpn?.isReady == true {
			Toggle(isOn: entry.isVPNOn, intent: SetVPNIntent(value: !entry.isVPNOn)) { EmptyView() }
				.toggleStyle(_Style(content: content))
		} else {
			Link(destination: WidgetLink.vpn) { content(entry.isVPNOn) }
		}
	}

	private struct _Style: ToggleStyle {
		let content: (Bool) -> Content

		func makeBody(configuration: Configuration) -> some View { content(configuration.isOn) }
	}
}
