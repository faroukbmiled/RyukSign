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
	@ViewBuilder
	private func _cache() -> some View {
		Section {
			Button(String.localized("Reset Work Cache"), systemImage: "xmark.rectangle.portrait") {
				Self.resetAlert(title: .localized("Reset Work Cache")) {
					Self.clearWorkCache()
				}
			}
			.settingsAnchor(String.localized("Reset Work Cache"))
			
			Button(String.localized("Reset Network Cache"), systemImage: "xmark.rectangle.portrait") {
				Self.resetAlert(
					title: .localized("Reset Network Cache"),
					message: _cacheSize()
				) {
					Self.clearNetworkCache()
				}
			}
			.settingsAnchor(String.localized("Reset Network Cache"))
		}
	}
	
	@ViewBuilder
	private func _coredata() -> some View {
		Section {
			Button(String.localized("Reset Sources"), systemImage: "xmark.circle") {
				Self.resetAlert(
					title: .localized("Reset Sources"),
					message: Storage.shared.countContent(for: AltSource.self)
				) {
					Self.resetSources()
				}
			}
			.settingsAnchor(String.localized("Reset Sources"))
			
			Button(String.localized("Reset Signed Apps"), systemImage: "xmark.circle") {
				Self.resetAlert(
					title: .localized("Reset Signed Apps"),
					message: Storage.shared.countContent(for: Signed.self)
				) {
					Self.deleteSignedApps()
				}
			}
			.settingsAnchor(String.localized("Reset Signed Apps"))
			
			Button(String.localized("Reset Imported Apps"), systemImage: "xmark.circle") {
				Self.resetAlert(
					title: .localized("Reset Imported Apps"),
					message: Storage.shared.countContent(for: Imported.self)
				) {
					Self.deleteImportedApps()
				}
			}
			.settingsAnchor(String.localized("Reset Imported Apps"))

			Button(String.localized("Reset Tweaks"), systemImage: "xmark.circle") {
				Self.resetAlert(
					title: .localized("Reset Tweaks"),
					message: .localized("%lld tweaks", arguments: TweakManager.shared.tweaks.count)
				) {
					Self.resetTweaks()
				}
			}
			.settingsAnchor(String.localized("Reset Tweaks"))

			Button(String.localized("Reset Certificates"), systemImage: "xmark.circle") {
				Self.resetAlert(
					title: .localized("Reset Certificates"),
					message: Storage.shared.countContent(for: CertificatePair.self)
				) {
					Self.resetCertificates()
				}
			}
			.settingsAnchor(String.localized("Reset Certificates"))
		}
	}
	
	@ViewBuilder
	private func _all() -> some View {
		Section {
			Button(String.localized("Reset Settings"), systemImage: "xmark.octagon") {
				Self.resetAlert(title: .localized("Reset Settings")) {
					// The library stays, so it still has to know which apps are empty
					let offloaded = UserDefaults.standard.stringArray(forKey: AppOffload.key)
					Self.resetUserDefaults()
					UserDefaults.standard.set(offloaded, forKey: AppOffload.key)
				}
			}
			.settingsAnchor(String.localized("Reset Settings"))
			
			Button(String.localized("Reset All"), systemImage: "xmark.octagon") {
				Self.resetAlert(title: .localized("Reset All")) {
					Self.resetAll()
				}
			}
			.settingsAnchor(String.localized("Reset All"))
		}
		.foregroundStyle(.red)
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
