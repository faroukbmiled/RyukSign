//
//  CapabilityCatalog.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// Apple's own capability names, so they stay in English
struct Capability: Identifiable, Hashable {
	let name: String
	let id: String

	init(_ name: String, _ id: String) {
		self.name = name
		self.id = id
	}
}

struct CapabilityGroup: Identifiable {
	let id: String
	let title: String
	let capabilities: [Capability]
}

extension CapabilityGroup {
	static let all: [CapabilityGroup] = [
		CapabilityGroup(id: "notifications", title: .localized("Notifications"), capabilities: [
			Capability("Push Notifications", "aps-environment"),
			Capability("Time Sensitive Notifications", "com.apple.developer.usernotifications.time-sensitive"),
			Capability("Communication Notifications", "com.apple.developer.usernotifications.communication"),
			Capability("Critical Alerts", "com.apple.developer.usernotifications.critical-alerts"),
			Capability("Notification Filtering", "com.apple.developer.usernotifications.filtering"),
			Capability("Critical Messaging", "com.apple.developer.messages.critical-messaging"),
			Capability("Push to Talk", "com.apple.developer.push-to-talk"),
			Capability("Location Push", "com.apple.developer.location.push")
		]),
		CapabilityGroup(id: "data", title: .localized("Data & Sharing"), capabilities: [
			Capability("App Groups", "com.apple.security.application-groups"),
			Capability("Keychain Sharing", "keychain-access-groups"),
			Capability("iCloud Containers", "com.apple.developer.icloud-container-identifiers"),
			Capability("iCloud Services", "com.apple.developer.icloud-services"),
			Capability("iCloud Documents", "com.apple.developer.ubiquity-container-identifiers"),
			Capability("iCloud Key-Value Store", "com.apple.developer.ubiquity-kvstore-identifier"),
			Capability("Data Protection", "com.apple.developer.default-data-protection"),
			Capability("File Provider Testing Mode", "com.apple.developer.fileprovider.testing-mode")
		]),
		CapabilityGroup(id: "network", title: .localized("Network"), capabilities: [
			Capability("Network Extensions", "com.apple.developer.networking.networkextension"),
			Capability("Personal VPN", "com.apple.developer.networking.vpn.api"),
			Capability("Access Wi-Fi Information", "com.apple.developer.networking.wifi-info"),
			Capability("Hotspot", "com.apple.developer.networking.HotspotConfiguration"),
			Capability("Multicast Networking", "com.apple.developer.networking.multicast"),
			Capability("Multipath", "com.apple.developer.networking.multipath"),
			Capability("Wi-Fi Aware", "com.apple.developer.wifi-aware"),
			Capability("Associated Domains", "com.apple.developer.associated-domains")
		]),
		CapabilityGroup(id: "performance", title: .localized("Performance & Debugging"), capabilities: [
			Capability("Debugging (JIT)", "get-task-allow"),
			Capability("Increased Memory Limit", "com.apple.developer.kernel.increased-memory-limit"),
			Capability("Increased Debugging Memory Limit", "com.apple.developer.kernel.increased-debugging-memory-limit"),
			Capability("Extended Virtual Addressing", "com.apple.developer.kernel.extended-virtual-addressing"),
			Capability("Sustained Execution", "com.apple.developer.sustained-execution")
		]),
		CapabilityGroup(id: "accounts", title: .localized("Accounts & Payments"), capabilities: [
			Capability("Sign in with Apple", "com.apple.developer.applesignin"),
			Capability("AutoFill Credential Provider", "com.apple.developer.authentication-services.autofill-credential-provider"),
			Capability("App Attest", "com.apple.developer.devicecheck.appattest-environment"),
			Capability("Apple Pay", "com.apple.developer.in-app-payments"),
			Capability("Wallet", "com.apple.developer.pass-type-identifiers"),
			Capability("Family Controls", "com.apple.developer.family-controls")
		]),
		CapabilityGroup(id: "services", title: .localized("Apple Services"), capabilities: [
			Capability("Siri", "com.apple.developer.siri"),
			Capability("Game Center", "com.apple.developer.game-center"),
			Capability("HealthKit", "com.apple.developer.healthkit"),
			Capability("HealthKit Background Delivery", "com.apple.developer.healthkit.background-delivery"),
			Capability("Clinical Health Records", "com.apple.developer.healthkit.access"),
			Capability("HomeKit", "com.apple.developer.homekit"),
			Capability("WeatherKit", "com.apple.developer.weatherkit"),
			Capability("ClassKit", "com.apple.developer.ClassKit-environment"),
			Capability("Journaling Suggestions", "com.apple.developer.journal.allow"),
			Capability("Shared with You", "com.apple.developer.shared-with-you"),
			Capability("Group Activities", "com.apple.developer.group-session"),
			Capability("CarPlay Audio", "com.apple.developer.carplay-audio"),
			Capability("CarPlay Navigation", "com.apple.developer.carplay-maps")
		]),
		CapabilityGroup(id: "hardware", title: .localized("Hardware"), capabilities: [
			Capability("NFC Tag Reading", "com.apple.developer.nfc.readersession.formats"),
			Capability("Wireless Accessory Configuration", "com.apple.external-accessory.wireless-configuration"),
			Capability("Multitasking Camera Access", "com.apple.developer.avfoundation.multitasking-camera-access"),
			Capability("Inter-App Audio", "inter-app-audio")
		])
	]

	private static let _known = Dictionary(uniqueKeysWithValues: all.flatMap(\.capabilities).map { ($0.id, $0) })

	static func isIdentifier(_ key: String) -> Bool {
		["application-identifier", "com.apple.developer.team-identifier", "beta-reports-active"].contains(key)
	}

	static func capability(for id: String) -> Capability {
		_known[id] ?? Capability(id, id)
	}

	static func other(in entitlements: [String: Any]) -> CapabilityGroup {
		CapabilityGroup(
			id: "other",
			title: .localized("Other"),
			capabilities: entitlements.keys.filter { _known[$0] == nil && !isIdentifier($0) }.sorted().map { Capability($0, $0) }
		)
	}

	static func isGranted(_ value: Any?) -> Bool {
		switch value {
		case nil, is NSNull: false
		case let bool as Bool: bool
		case let array as [Any]: !array.isEmpty
		default: true
		}
	}
}
