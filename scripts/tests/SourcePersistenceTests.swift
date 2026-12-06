import Foundation
import CoreData
import OSLog

// Only UI, repository metadata and preference writes are stubbed. The production
// Storage+Sources extension runs against real CoreData without touching user settings.
struct ASRepository {
	var id: String?
	var name: String? = nil
	var currentIconURL: URL? = nil
}

struct UIImpactFeedbackGenerator {
	enum Style { case light }
	init(style: Style) {}
	func impactOccurred() {}
}

extension Logger {
	static let misc = Logger(subsystem: "SourcePersistenceTests", category: "storage")
}

enum RyukSignAPI {
	static func unregisterPremiumSourceIfNeeded(_ url: URL, remainingSourceURLs: [URL]) {}
}

enum SourceUserAgent {
	struct Selection { var value: String? }
	static var saved: [URL: String] = [:]
	static func set(_ value: String?, for url: URL) { saved[url] = value }
}

@objc(SourcePersistenceTestAltSource)
final class AltSource: NSManagedObject {
	@NSManaged var name: String?
	@NSManaged var date: Date?
	@NSManaged var identifier: String?
	@NSManaged var sourceURL: URL?
	@NSManaged var iconURL: URL?

	@nonobjc class func fetchRequest() -> NSFetchRequest<AltSource> {
		NSFetchRequest(entityName: "AltSource")
	}
}

final class FailingContext: NSManagedObjectContext, @unchecked Sendable {
	var failSaves = false
	override func save() throws {
		if failSaves { throw NSError(domain: "SourcePersistenceTests", code: 1) }
		try super.save()
	}
}

final class Storage {
	let context: FailingContext

	init() throws {
		let source = NSEntityDescription()
		source.name = "AltSource"
		source.managedObjectClassName = NSStringFromClass(AltSource.self)
		source.properties = [
			("name", NSAttributeType.stringAttributeType),
			("date", .dateAttributeType),
			("identifier", .stringAttributeType),
			("sourceURL", .URIAttributeType),
			("iconURL", .URIAttributeType),
		].map { name, type in
			let attribute = NSAttributeDescription()
			attribute.name = name
			attribute.attributeType = type
			attribute.isOptional = true
			return attribute
		}
		let model = NSManagedObjectModel()
		model.entities = [source]
		let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
		try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
		context = FailingContext(concurrencyType: .mainQueueConcurrencyType)
		context.persistentStoreCoordinator = coordinator
	}

	func saveContext() { try! context.save() }
}

@main
struct SourcePersistenceTests {
	static func main() throws {
		let storage = try Storage()
		let first = URL(string: "https://example.com/first")!
		let second = URL(string: "https://example.com/second")!
		let third = URL(string: "https://example.com/third")!
		let feather = SourceUserAgent.Selection(value: "Feather/1.0")
		let altStore = SourceUserAgent.Selection(value: "AltStore/2.0")

		storage.addSource(first, identifier: "first", userAgent: feather) { assert($0 == nil) }
		assert(SourceUserAgent.saved[first] == feather.value)
		assert(storage.sourceExists("different-manifest", url: first))
		storage.addSource(first, identifier: "different-manifest", userAgent: altStore) { assert($0 == nil) }
		storage.addSource(second, identifier: "first", userAgent: altStore) { assert($0 == nil) }
		assert(storage.getSources().count == 1)
		assert(SourceUserAgent.saved[first] == feather.value && SourceUserAgent.saved[second] == nil)

		let existing = storage.getSources()[0]
		existing.name = "Unrelated pending edit"
		storage.context.failSaves = true
		var callbacks = 0
		storage.addSource(second, identifier: "second", userAgent: altStore) { error in
			assert(error != nil)
			callbacks += 1
		}
		assert(callbacks == 1 && !storage.sourceExists("second", url: second))
		assert(existing.name == "Unrelated pending edit" && existing.hasChanges)
		assert(SourceUserAgent.saved[second] == nil)
		storage.context.failSaves = false
		storage.addSource(second, identifier: "second", userAgent: altStore) { assert($0 == nil) }
		assert(storage.getSources().count == 2 && SourceUserAgent.saved[second] == altStore.value)

		// A failed batch must not delete an insertion that predates the batch.
		let unrelated = AltSource(context: storage.context)
		unrelated.identifier = "unrelated"
		storage.context.failSaves = true
		callbacks = 0
		storage.addSources(repos: [third: ASRepository(id: "third")], userAgent: feather) { error in
			assert(error != nil)
			callbacks += 1
		}
		assert(callbacks == 1 && !storage.sourceExists("third", url: third))
		assert(unrelated.isInserted && !unrelated.isDeleted)
		assert(SourceUserAgent.saved[third] == nil)
		storage.context.failSaves = false
		storage.addSources(repos: [first: ASRepository(id: "new-id"), third: ASRepository(id: "third")], userAgent: altStore) {
			assert($0 == nil)
		}
		assert(SourceUserAgent.saved[first] == feather.value)
		assert(SourceUserAgent.saved[third] == altStore.value)
		assert(storage.getSources().count == 4)

		storage.deleteSource(for: storage.getSources().first { $0.sourceURL == second }!)
		storage.addSource(second, identifier: "second", userAgent: .init(value: nil)) { assert($0 == nil) }
		assert(SourceUserAgent.saved[second] == nil)
		print("Source persistence checks passed")
	}
}
