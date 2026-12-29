//
//  AppOffload.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import NimbleExtensions

/// Frees an app's files but leaves enough behind for its row, icon, expiration and updates
@MainActor
final class AppOffload: ObservableObject {
	static let shared = AppOffload()

	nonisolated static let key = "RyukSign.offloadedApps"
	private static let _iconName = "OffloadedIcon"

	@Published private var _uuids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])

	private init() {}

	func contains(_ app: AppInfoPresentable) -> Bool {
		app.uuid.map(_uuids.contains) ?? false
	}

	nonisolated static func requireFiles(of app: AppInfoPresentable) throws {
		guard let uuid = app.uuid, UserDefaults.standard.stringArray(forKey: key)?.contains(uuid) == true else { return }
		throw OffloadedError()
	}

	// MARK: Offloading

	func offload(_ apps: [AppInfoPresentable]) {
		let targets = apps.filter { !contains($0) }.compactMap { app in
			Storage.shared.getAppDirectory(for: app).map { (uuid: app.uuid ?? "", bundle: $0) }
		}
		guard !targets.isEmpty else { return }

		// Remembered first, a half emptied app must never look usable
		_uuids.formUnion(targets.map(\.uuid))
		_save()

		Task {
			let freed = await Task.detached(priority: .userInitiated) {
				targets.reduce(Int64(0)) { $0 + Self._empty($1.bundle) }
			}.value
			Toast.success(String.localized("Freed %@", arguments: freed.formattedFileSize), systemImage: "externaldrive.badge.checkmark")
		}
	}

	nonisolated private static func _empty(_ bundle: URL) -> Int64 {
		let fm = FileManager.default
		let before = fm.allocatedSize(at: bundle)
		let icon = AppIconVariant.load(from: bundle).first?.fullImage() ?? iconTest(bundle)
		var info = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
		let kept = ["Info.plist", "embedded.mobileprovision"]

		for file in (try? fm.contentsOfDirectory(at: bundle, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(file.lastPathComponent) {
			try? fm.removeItem(at: file)
		}

		if let data = icon?.preparingThumbnail(of: CGSize(width: 180, height: 180))?.pngData() {
			try? data.write(to: _icon(in: bundle))
			info["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": [_iconName]]]
			info["CFBundleIcons~ipad"] = nil
			(info as NSDictionary).write(to: bundle.appendingPathComponent("Info.plist"), atomically: true)
		}
		return max(before - fm.allocatedSize(at: bundle), 0)
	}

	// MARK: Downloading

	func canDownload(_ app: AppInfoPresentable) -> Bool { _origin(of: app)?.downloadURL != nil }

	func download(_ app: AppInfoPresentable) {
		guard let origin = _origin(of: app), let url = origin.downloadURL else {
			return Toast.error(OffloadedError().localizedDescription)
		}
		let download = DownloadManager.shared.startDownload(from: url, appName: app.name, origin: origin)
		download.iconURL = Storage.shared.getAppDirectory(for: app).map(Self._icon)
	}

	nonisolated private static func _icon(in bundle: URL) -> URL {
		bundle.appendingPathComponent("\(_iconName)@3x.png")
	}

	private func _origin(of app: AppInfoPresentable) -> AppOrigin? {
		app.uuid.flatMap { AppOrigins.shared.all[$0] }
	}

	func prune(keeping library: Set<String>) {
		guard !_uuids.isSubset(of: library) else { return }
		_uuids.formIntersection(library)
		_save()
	}

	private func _save() {
		UserDefaults.standard.set(Array(_uuids), forKey: Self.key)
	}
}

struct OffloadedError: LocalizedError {
	var errorDescription: String? { .localized("This app is offloaded. Download or import it again first.") }
}
