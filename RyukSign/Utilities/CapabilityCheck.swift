//
//  CapabilityCheck.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct CapabilityCheck {
	enum Status: Equatable {
		case supported
		/// Allowed, but not for these identifiers
		case limited([String])
		case unsupported
	}

	struct Item: Identifiable {
		let capability: Capability
		let bundles: [String]
		let status: Status

		var id: String { capability.id }
	}

	let items: [Item]
	let entitlements: [String: Any]

	var problemCount: Int { items.filter { $0.status != .supported }.count }

	init(app: URL, identifier: String?, profiles: [ProvisioningProfile]) {
		let bundles = [app] + AppExtensionEnumerator.appexBundles(in: app)
		let original = Bundle(url: app)?.bundleIdentifier ?? ""

		var requests: [String: [(bundle: String, status: Status)]] = [:]
		var main: [String: Any] = [:]
		for url in bundles {
			guard
				let bundle = Bundle(url: url),
				let entitlements = bundle.executableURL.flatMap(MachOEntitlements.read(forExecutableAt:))
			else { continue }
			if url == app { main = entitlements }

			var bundleID = bundle.bundleIdentifier ?? original
			if let identifier, !original.isEmpty, bundleID.hasPrefix(original) { bundleID = identifier + bundleID.dropFirst(original.count) }
			let granted = profiles.closest(to: bundleID)?.entitlements ?? [:]

			for (key, value) in entitlements where !CapabilityGroup.isIdentifier(key) && CapabilityGroup.isGranted(value) {
				requests[key, default: []].append((url.deletingPathExtension().lastPathComponent, Self._status(of: value, granted: granted[key])))
			}
		}

		entitlements = main
		items = requests.map { key, requests in
			let limits = requests.flatMap { request -> [String] in
				if case .limited(let values) = request.status { values } else { [] }
			}
			let status: Status = requests.contains { $0.status == .unsupported } ? .unsupported
				: limits.isEmpty ? .supported : .limited(Array(Set(limits)).sorted())
			return Item(capability: CapabilityGroup.capability(for: key), bundles: requests.map(\.bundle), status: status)
		}
		.sorted { $0.capability.name.localizedStandardCompare($1.capability.name) == .orderedAscending }
	}

	private static func _status(of value: Any, granted: Any?) -> Status {
		guard CapabilityGroup.isGranted(granted) else { return .unsupported }
		guard let wanted = value as? [String] else { return .supported }

		let allowed = (granted as? [String] ?? [granted as? String].compactMap { $0 }).map(_withoutTeam)
		let missing = wanted.filter { value in
			!allowed.contains { $0.hasSuffix("*") ? _withoutTeam(value).hasPrefix($0.dropLast()) : $0 == _withoutTeam(value) }
		}
		return missing.isEmpty ? .supported : .limited(missing)
	}

	/// Signing swaps the team in front of keychain groups
	private static func _withoutTeam(_ value: String) -> String {
		value.replacingOccurrences(of: #"^[A-Z0-9]{10}\."#, with: "", options: .regularExpression)
	}
}
