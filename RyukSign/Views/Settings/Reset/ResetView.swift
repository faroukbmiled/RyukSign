//
//  ResetView.swift
//  RyukSign
//
//  Created by samara on 19.06.2025.
//

import SwiftUI
import NimbleViews
import Nuke
import CoreData

// MARK: - View
struct ResetView: View {
	// MARK: Body
    var body: some View {
		NBList(String.localized("Reset")) {
			_cache()
			_coredata()
			_all()
		}
    }
	
	private func _cacheSize() -> String {
		var totalCacheSize = URLCache.shared.currentDiskUsage
		if let nukeCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			totalCacheSize += nukeCache.totalSize
		}
		return "\(Int64(totalCacheSize).formattedFileSize)"
	}
	
	static func resetAlert(
		title: String,
		message: String = "",
		action: @escaping () -> Void
	) {
		Confirmation.present(title, message: message, choices: [.init(title: .localized("Reset")) {
			action()
			UIApplication.shared.suspendAndReopen()
		}])
	}
}

// MARK: - View extension
extension ResetView {
	/// One reset row in the modern Settings style: outline
	/// SF Symbol in its system colour on a soft tint tile
	/// (SettingsIconTile, adapts to light/dark), then the
	/// title — same look as the rows on every other
	/// Settings page, instead of a bare accent glyph.
	/// The symbol names what gets reset, in the same
	/// colour SettingsPage gives that concept; only the
	/// final, destructive rows go red (tile and title).
	private func _row(
		_ title: String,
		systemImage: String,
		color: Color,
		destructive: Bool = false,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			HStack(spacing: 12) {
				SettingsIconTile(systemImage: systemImage, color: color)
				Text(title)
					.foregroundStyle(destructive ? Color.red : Color.primary)
				Spacer()
			}
			.contentShape(Rectangle())
		}
		.settingsAnchor(title)
	}

	@ViewBuilder
	private func _cache() -> some View {
		Section {
			_row(String.localized("Reset Work Cache"), systemImage: "folder", color: .blue) {
				Self.resetAlert(title: .localized("Reset Work Cache")) {
					Self.clearWorkCache()
				}
			}

			_row(String.localized("Reset Network Cache"), systemImage: "wifi", color: .teal) {
				Self.resetAlert(
					title: .localized("Reset Network Cache"),
					message: _cacheSize()
				) {
					Self.clearNetworkCache()
				}
			}
		}
	}

	@ViewBuilder
	private func _coredata() -> some View {
		Section {
			_row(String.localized("Reset Sources"), systemImage: "square.stack.3d.up", color: .teal) {
				Self.resetAlert(
					title: .localized("Reset Sources"),
					message: Storage.shared.countContent(for: AltSource.self)
				) {
					Self.resetSources()
				}
			}

			_row(String.localized("Reset Signed Apps"), systemImage: "books.vertical", color: .green) {
				Self.resetAlert(
					title: .localized("Reset Signed Apps"),
					message: Storage.shared.countContent(for: Signed.self)
				) {
					Self.deleteSignedApps()
				}
			}

			_row(String.localized("Reset Imported Apps"), systemImage: "tray.and.arrow.down", color: .blue) {
				Self.resetAlert(
					title: .localized("Reset Imported Apps"),
					message: Storage.shared.countContent(for: Imported.self)
				) {
					Self.deleteImportedApps()
				}
			}

			_row(String.localized("Reset Tweaks"), systemImage: "wrench.and.screwdriver", color: .orange) {
				Self.resetAlert(
					title: .localized("Reset Tweaks"),
					message: .localized("%lld tweaks", arguments: TweakManager.shared.tweaks.count)
				) {
					Self.resetTweaks()
				}
			}

			_row(String.localized("Reset Certificates"), systemImage: "checkmark.seal", color: .green) {
				Self.resetAlert(
					title: .localized("Reset Certificates"),
					message: Storage.shared.countContent(for: CertificatePair.self)
				) {
					Self.resetCertificates()
				}
			}
		}
	}

	@ViewBuilder
	private func _all() -> some View {
		Section {
			_row(String.localized("Reset Settings"), systemImage: "gearshape", color: .red, destructive: true) {
				Self.resetAlert(title: .localized("Reset Settings")) {
					// The library stays, so it still has to know which apps are empty
					let offloaded = UserDefaults.standard.stringArray(forKey: AppOffload.key)
					Self.resetUserDefaults()
					UserDefaults.standard.set(offloaded, forKey: AppOffload.key)
				}
			}

			_row(String.localized("Reset All"), systemImage: "trash", color: .red, destructive: true) {
				Self.resetAlert(title: .localized("Reset All")) {
					Self.resetAll()
				}
			}
		}
	}
}

// MARK: - View extension: reset
extension ResetView {
	static func clearWorkCache() {
		StorageManager.purgeTemporary()
	}
	
	static func clearNetworkCache() {
		URLCache.shared.removeAllCachedResponses()
		HTTPCookieStorage.shared.removeCookies(since: Date.distantPast)
		
		if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			dataCache.removeAll()
		}
		
		if let imageCache = ImagePipeline.shared.configuration.imageCache as? Nuke.ImageCache {
			imageCache.removeAll()
		}
	}
	
	static func resetSources() {
		Storage.shared.clearContext(request: AltSource.fetchRequest())
	}
	
	static func deleteSignedApps() {
		Storage.shared.clearContext(request: Signed.fetchRequest())
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.signed)
	}
	
	static func deleteImportedApps() {
		Storage.shared.clearContext(request: Imported.fetchRequest())
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.unsigned)
	}

	static func resetTweaks() {
		TweakManager.shared.resetLibrary()
	}
	
	static func resetCertificates(resetAll: Bool = false) {
		if !resetAll { UserDefaults.standard.removeObject(forKey: Storage.selectedCertificateKey) }
		Storage.shared.clearContext(request: CertificatePair.fetchRequest())
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.certificates)
		CertificateReminders.reschedule()
	}
	
	static func resetUserDefaults() {
		UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
	}
	
	static func resetAll() {
		clearWorkCache()
		clearNetworkCache()
		resetSources()
		deleteSignedApps()
		deleteImportedApps()
		resetTweaks()
		resetCertificates(resetAll: true)
		resetUserDefaults()
	}
}
