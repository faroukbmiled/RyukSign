//
//  SkippedUpdatesManager.swift
//  RyukSign
//

import Foundation
import Combine

final class SkippedUpdatesManager: ObservableObject {
	static let shared = SkippedUpdatesManager()

	static let defaultsKey = "Feather.skippedUpdateBundleIDs"

	/// Main thread only, it drives UI
	@Published private(set) var bundleIDs: Set<String>

	private init() {
		bundleIDs = Self.persisted
	}

	/// Read from UserDefaults, so it's safe off the main thread
	static var persisted: Set<String> {
		Set(UserDefaults.standard.stringArray(forKey: defaultsKey) ?? [])
	}

	var sortedBundleIDs: [String] {
		bundleIDs.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
	}

	/// Re-read from defaults (pull-to-refresh).
	func reload() { bundleIDs = Self.persisted }

	func isIgnored(_ bundleID: String?) -> Bool {
		guard let bundleID, !bundleID.isEmpty else { return false }
		return bundleIDs.contains(bundleID)
	}

	func ignore(_ bundleID: String?) {
		guard let bundleID, !bundleID.isEmpty else { return }
		bundleIDs.insert(bundleID)
		_persist()
	}

	func resume(_ bundleID: String?) {
		guard let bundleID else { return }
		bundleIDs.remove(bundleID)
		_persist()
	}

	func toggle(_ bundleID: String?) {
		guard let bundleID, !bundleID.isEmpty else { return }
		if bundleIDs.contains(bundleID) {
			bundleIDs.remove(bundleID)
		} else {
			bundleIDs.insert(bundleID)
		}
		_persist()
	}

	private func _persist() {
		UserDefaults.standard.set(Array(bundleIDs), forKey: Self.defaultsKey)
		NotificationCenter.default.post(name: .skippedUpdatesChanged, object: nil)
	}
}

extension Notification.Name {
	static let skippedUpdatesChanged = Notification.Name("Feather.skippedUpdatesChanged")
}
