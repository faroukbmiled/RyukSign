//
//  Storage+Shared.swift
//  RyukSign
//
//  Created by samara on 17.04.2025.
//

import CoreData

// MARK: - Class extension: Apps (Shared)
extension Storage {
	func getUuidDirectory(for app: AppInfoPresentable) -> URL? {
		guard let uuid = app.uuid else { return nil }
		return app.isSigned
		? FileManager.default.signed(uuid)
		: FileManager.default.unsigned(uuid)
	}
	
	func getAppDirectory(for app: AppInfoPresentable) -> URL? {
		guard let url = getUuidDirectory(for: app) else { return nil }
		return FileManager.default.getPath(in: url, for: "app")
	}
	
	func deleteApp(for app: AppInfoPresentable) {
		deleteApps([app])
	}

	/// One save for the whole batch: saving per item mid-edit blows up the SwiftUI list diff.
	func deleteApps(_ apps: [AppInfoPresentable]) {
		guard !apps.isEmpty else { return }

		let directories = apps.compactMap(getUuidDirectory(for:))
		for case let object as NSManagedObject in apps {
			context.delete(object)
		}

		// Records first, so a kill can only leave stray files, never entries without files.
		saveContext()
		guard !context.hasChanges else { return }
		DispatchQueue.global(qos: .utility).async {
			directories.forEach { try? FileManager.default.removeItem(at: $0) }
		}
	}
	
	func getCertificate(from app: AppInfoPresentable) -> CertificatePair? {
		if let signed = app as? Signed {
			return signed.certificate
		}
		return nil
	}

	func getAllApps() -> [AppInfoPresentable] {
		let signed = (try? context.fetch(Signed.fetchRequest())) ?? []
		let imported = (try? context.fetch(Imported.fetchRequest())) ?? []
		return signed.map { $0 as AppInfoPresentable } + imported.map { $0 as AppInfoPresentable }
	}

	var libraryUUIDs: Set<String> { Set(getAllApps().compactMap(\.uuid)) }

	func app(withUuid uuid: String) -> AppInfoPresentable? {
		// Predicate fetch, not a full Library scan: this runs
		// inside update-row bodies on every render.
		let signed = Signed.fetchRequest()
		signed.predicate = NSPredicate(format: "uuid == %@", uuid)
		signed.fetchLimit = 1
		if let hit = try? context.fetch(signed).first { return hit }
		let imported = Imported.fetchRequest()
		imported.predicate = NSPredicate(format: "uuid == %@", uuid)
		imported.fetchLimit = 1
		return try? context.fetch(imported).first
	}

	func updateDescription(for app: AppInfoPresentable, description: String?) {
		if let imported = app as? Imported {
			imported.appDescription = description
			saveContext()
		} else if let signed = app as? Signed {
			signed.appDescription = description
			saveContext()
		}
	}
}

// MARK: - Helpers
struct AnyApp: Identifiable {
	let base: AppInfoPresentable
	var archive: Bool = false
	/// Split Install button's Install & Open: launch the
	/// verified installed copy once the queue finishes.
	var openAfterInstall: Bool = false
	
	var id: String {
		base.uuid ?? UUID().uuidString
	}
}

protocol AppInfoPresentable {
	var name: String? { get }
	var version: String? { get }
	var identifier: String? { get }
	var originalIdentifier: String? { get }
	var date: Date? { get }
	var icon: String? { get }
	var uuid: String? { get }
	var isSigned: Bool { get }
	var appDescription: String? { get set }
}

extension Signed: AppInfoPresentable {
	var isSigned: Bool { true }
}

extension Imported: AppInfoPresentable {
	var isSigned: Bool { false }
}
