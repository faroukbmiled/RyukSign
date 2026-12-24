//
//  SetVPNIntent.swift
//  RyukSign
//
//  Created by Ryuk
//

import AppIntents

enum VPNSwitch {
	@MainActor static var set: ((Bool) async throws -> Void)?
}

/// Being a Live Activity intent makes iOS run it in the app, the widget may not control a VPN
@available(iOS 17.0, *)
struct SetVPNIntent: SetValueIntent, LiveActivityIntent {
	static var title: LocalizedStringResource = "Built-in VPN"
	static var isDiscoverable = false

	@Parameter(title: "Built-in VPN")
	var value: Bool

	init() {}

	init(value: Bool) { self.value = value }

	@MainActor
	func perform() async throws -> some IntentResult {
		try await VPNSwitch.set?(value)
		return .result()
	}
}
