//
//  Storage+Trash.swift
//  RyukSign
//
//  Created by Ryuk
//

import CoreData

// MARK: - Class extension: Undoable deletes
extension Storage {
	func trashApps(_ apps: [AppInfoPresentable]) {
		let objects = apps.compactMap { $0 as? NSManagedObject }
		guard !objects.isEmpty else { return }

		let snapshots = objects.map(ManagedSnapshot.init)
		let directories = apps.compactMap(getUuidDirectory(for:))
		let message: String = apps.count == 1
			? String.localized("Deleted %@", arguments: apps[0].name ?? String.localized("Unknown"))
			: String.localized("Deleted %lld apps", arguments: apps.count)

		objects.forEach(context.delete)
		saveContext()
		guard !context.hasChanges else {
			context.rollback()
			Toast.error(String.localized("Couldn't delete. Try again."))
			return
		}

		let trash = Trash(directories)
		Toast.undo(message, restore: { [self] in
			trash.restore()
			snapshots.forEach { $0.restore(in: context) }
			saveContext()
		}, commit: trash.empty)
	}

	func trashSources(_ sources: [AltSource]) {
		guard !sources.isEmpty else { return }

		let snapshots = sources.map(ManagedSnapshot.init)
		let urls = sources.compactMap(\.sourceURL)
		let message: String = sources.count == 1
			? String.localized("Deleted %@", arguments: sources[0].name ?? String.localized("Unknown"))
			: String.localized("Deleted %lld repositories", arguments: sources.count)

		sources.forEach(context.delete)
		saveContext()

		Toast.undo(message, restore: { [self] in
			snapshots
				.filter { !sourceExists($0.values["identifier"] as? String ?? "") }
				.forEach { $0.restore(in: context) }
			saveContext()
		}, commit: { [self] in
			let remaining = getSources().compactMap(\.sourceURL)
			urls.forEach { RyukSignAPI.unregisterPremiumSourceIfNeeded($0, remainingSourceURLs: remaining) }
		})
	}
}

struct ManagedSnapshot {
	let values: [String: Any]
	private let _entityName: String
	private let _relations: [String: NSManagedObjectID]

	init(_ object: NSManagedObject) {
		let entity = object.entity
		values = object.dictionaryWithValues(forKeys: Array(entity.attributesByName.keys))
		_entityName = entity.name ?? ""
		_relations = entity.relationshipsByName.compactMapValues { relation in
			relation.isToMany ? nil : (object.value(forKey: relation.name) as? NSManagedObject)?.objectID
		}
	}

	func restore(in context: NSManagedObjectContext) {
		let object = NSEntityDescription.insertNewObject(forEntityName: _entityName, into: context)
		object.setValuesForKeys(values)
		for (key, id) in _relations {
			if let target = try? context.existingObject(with: id), !target.isDeleted {
				object.setValue(target, forKey: key)
			}
		}
	}
}
