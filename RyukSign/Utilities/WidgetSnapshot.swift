//
//  WidgetSnapshot.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct WidgetSnapshot: Codable, Equatable {
	struct Certificate: Codable, Equatable {
		var name: String
		var expiration: Date
		var isRevoked: Bool

		func daysLeft(at date: Date) -> Int {
			max(0, Calendar.current.dateComponents([.day], from: date, to: expiration).day ?? 0)
		}
	}

	struct Update: Codable, Equatable, Identifiable {
		var id: String
		var name: String
		var version: String
		var icon: Data?
	}

	struct Download: Codable, Equatable, Identifiable {
		enum State: String, Codable {
			case running, paused, processing, finished, failed
		}

		var id: String
		var name: String
		var icon: Data?
		var state: State
		var start: Date?
		var end: Date?

		var isActive: Bool { state != .finished && state != .failed }
	}

	struct VPN: Codable, Equatable {
		var interface: String
		/// iOS has to ask for permission in the app before a widget can turn it on
		var isReady: Bool
	}

	var certificate: Certificate?
	var updates: [Update] = []
	var updateCount = 0
	var downloads: [Download] = []
	var vpn: VPN?

	/// Every certificate allows different groups, so read them from the signature
	private static let _files: [URL] = {
		let entitlements = Bundle.main.executableURL.flatMap(MachOEntitlements.read(forExecutableAt:))
		let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
		return groups
			.compactMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))
			.map { $0.appendingPathComponent("widget.json") }
	}()

	static func load() -> WidgetSnapshot? {
		_files.lazy.compactMap { try? Data(contentsOf: $0) }.first.flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
	}

	func save() {
		guard let data = try? JSONEncoder().encode(self) else { return }
		Self._files.forEach { try? data.write(to: $0, options: .atomic) }
	}
}
