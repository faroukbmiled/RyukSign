//
//  VPNControl.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct VPNControl: ControlWidget {
	var body: some ControlWidgetConfiguration {
		StaticControlConfiguration(kind: "vpnControl", provider: Provider()) { isOn in
			ControlWidgetToggle("Built-in VPN", isOn: isOn, action: SetVPNIntent()) { isOn in
				Label(isOn ? "On" : "Off", systemImage: VPNBadge.symbol(isOn))
			}
			.tint(.green)
		}
		.displayName("Built-in VPN")
	}

	struct Provider: ControlValueProvider {
		let previewValue = false

		func currentValue() async throws -> Bool { SnapshotProvider.isVPNOn(WidgetSnapshot.load()) }
	}
}
