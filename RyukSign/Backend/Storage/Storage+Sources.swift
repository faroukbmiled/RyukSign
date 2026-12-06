//
//  Storage+Sources.swift
//  RyukSign
//
//  Created by samara on 12.04.2025.
//

import CoreData
import AltSourceKit
import OSLog
import UIKit.UIImpactFeedbackGenerator

// MARK: - Class extension: Sources
extension Storage {
	/// Retrieve sources in an array, we don't normally need this in swiftUI but we have it for the copy sources action
	func getSources() -> [AltSource] {
		let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
		return (try? context.fetch(request)) ?? []
	}
	
	func addSource(
		_ url: URL,
		name: String? = "Unknown",
		identifier: String,
		iconURL: URL? = nil,
		deferSave: Bool = false,
		userAgent: SourceUserAgent.Selection? = nil,
		completion: @escaping (Error?) -> Void
	) {
		if sourceExists(identifier, url: url) {
			completion(nil)
			Logger.misc.debug("ignoring \(identifier)")
			return
		}
		
		let generator = UIImpactFeedbackGenerator(style: .light)
		
		let new = AltSource(context: context)
		new.name = name
		new.date = Date()
		new.identifier = identifier
		new.sourceURL = url
		new.iconURL = iconURL
		
		do {
			if !deferSave {
				try context.save()
				if let userAgent { SourceUserAgent.set(userAgent.value, for: url) }
				generator.impactOccurred()
			}
			completion(nil)
		} catch {
			context.delete(new)
			completion(error)
		}
	}
	
	func addSource(
		_ url: URL,
		repository: ASRepository,
		id: String = "",
		deferSave: Bool = false,
		userAgent: SourceUserAgent.Selection? = nil,
		completion: @escaping (Error?) -> Void
	) {
		addSource(
			url,
			name: repository.name,
			identifier: !id.isEmpty
						? id
						: (repository.id ?? url.absoluteString),
			iconURL: repository.currentIconURL,
			deferSave: deferSave,
			userAgent: userAgent,
			completion: completion
		)
	}

	func addSources(
		repos: [URL: ASRepository],
		userAgent: SourceUserAgent.Selection? = nil,
		completion: @escaping (Error?) -> Void
	) {
		let generator = UIImpactFeedbackGenerator(style: .light)
		let previouslyInserted = context.insertedObjects
		
		for (url, repo) in repos {
			addSource(
				url,
				repository: repo,
				deferSave: true,
				completion: { error in
					if let error {
						completion(error)
					}
				}
			)
		}
		
		let added = context.insertedObjects.subtracting(previouslyInserted).compactMap { $0 as? AltSource }
		do {
			try context.save()
			if let userAgent {
				for source in added {
					if let url = source.sourceURL { SourceUserAgent.set(userAgent.value, for: url) }
				}
			}
			generator.impactOccurred()
			completion(nil)
		} catch {
			added.forEach(context.delete)
			completion(error)
		}
	}

	func deleteSource(for source: AltSource) {
		if let url = source.sourceURL {
			let remainingURLs = getSources()
				.filter { $0 != source }
				.compactMap { $0.sourceURL }
			RyukSignAPI.unregisterPremiumSourceIfNeeded(url, remainingSourceURLs: remainingURLs)
		}
		context.delete(source)
		saveContext()
	}

	func sourceExists(_ identifier: String, url: URL? = nil) -> Bool {
		let fetchRequest: NSFetchRequest<AltSource> = AltSource.fetchRequest()
		if let url {
			fetchRequest.predicate = NSPredicate(format: "identifier == %@ OR sourceURL == %@", identifier, url as NSURL)
		} else {
			fetchRequest.predicate = NSPredicate(format: "identifier == %@", identifier)
		}

		do {
			let count = try context.count(for: fetchRequest)
			return count > 0
		} catch {
			Logger.misc.error("Error checking if repository exists: \(error)")
			return false
		}
	}
}
