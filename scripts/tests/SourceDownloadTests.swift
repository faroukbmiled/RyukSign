import Foundation

// Production Download, startDownload, source-app lookup, history and navigation run with inert
// sessions. No network or global preferences; staging is in the harness's temp dir.
typealias URLSessionDownloadTask = TestTask
final class TestTask {
	var priority: Float = 0
	var resumeCount = 0
	func resume() { resumeCount += 1 }
}
final class TestSession {
	var requests: [URLRequest] = []
	func downloadTask(with request: URLRequest) -> TestTask {
		requests.append(request)
		return TestTask()
	}
}
extension FileManager {
	var downloadStaging: URL { URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) }
}
enum DownloadPhase { case queued, downloading, paused, importing, signing, completed }
enum AutoSignManager { enum Action { case keep, install } }
enum ASRepository {
	struct App {
		struct Version { let version: String; let downloadURL: URL? }
		let currentUniqueId: String
		let sourceURL: URL?
		let currentDownloadUrl: URL?
		var currentVersion: String? = "2"
		var currentName: String { "Test app" }
		var localizedDescription: String? { "Description" }
	}
}
struct AppUpdate { struct Candidate { let app: ASRepository.App }; let candidates: [Candidate] }
struct AppUpdateChecker {
	static let shared = Self()
	static var omitsOrigins = false
	func origin(for app: ASRepository.App, version: String?) -> AppOrigin? {
		guard !Self.omitsOrigins, let source = app.sourceURL else { return nil }
		return AppOrigin(source: source.absoluteString, appID: nil, name: nil, version: version ?? app.currentVersion)
	}
}
final class AppNavigationManager {
	static let shared = AppNavigationManager()
	struct Target: Equatable {
		let appId: String
		let appName: String
		let sourceIdentifier: String?
	}
	var target: Target?
	func navigateToApp(appId: String, appName: String, sourceIdentifier: String?) {
		target = Target(appId: appId, appName: appName, sourceIdentifier: sourceIdentifier)
	}
}
enum SourceUserAgent {
	static var values: [URL: String] = [:]
	static func value(for url: URL) -> String? { values[url] }
}
enum RyukSignAPI {
	static func applyAuthHeaders(to request: inout URLRequest) {
		request.setValue("test-premium-identity", forHTTPHeaderField: "ryukSignUUID")
	}
}
final class UIApplication {
	static let shared = UIApplication()
	var delegate: AnyObject?
}
final class AppDelegate { func submitContinuedProcessingTask() {} }
struct TestPublisher { func send() {} }
final class DownloadManager {
	static let shared = DownloadManager()
	var downloads: [Download] = []
	var recent: [DownloadRecord] = []
	var objectWillChange = TestPublisher()
	var isAppInBackground = false
	var _backgroundSession: TestSession! = TestSession()
	var _foregroundSession: TestSession! = TestSession()
	var resumed: [Download] = []
	func resumeDownload(_ download: Download) {
		resumed.append(download)
		download.isPaused = false
	}
	func pauseDownload(_ download: Download) { download.isPaused = true }
	@discardableResult
	func startArchive(from url: URL, id: String, appName: String?) -> Download {
		Download(id: id, url: url, onlyArchiving: true, appName: appName)
	}
	func startProgressTimer() {}
	func ensureKeepAlive() {}
	func startLiveActivityIfNeeded() {}
}

@main
struct SourceDownloadTests {
	@MainActor
	static func testHistoryIDCollisions() {
		let manager = DownloadManager()
		let url = URL(string: "https://example.com/history.ipa")!
		let source = URL(string: "https://example.com/history-source")!
		let app = ASRepository.App(currentUniqueId: "history-app", sourceURL: source, currentDownloadUrl: url)
		defer { SourceUserAgent.values = [:] }
		SourceUserAgent.values[source] = "Feather/1.0"
		let first = manager.startDownload(for: app, then: .keep)!
		manager.record(first, error: NSError(domain: "SourceDownloadTests", code: 1))
		manager.downloads.removeAll()
		let failed = manager.recent[0]

		SourceUserAgent.values[source] = "AltStore/2.0"
		let second = manager.startDownload(for: app)!
		assert(second.id != first.id && manager.recent[0].canRetry)
		manager.record(second, error: nil)
		manager.downloads.removeAll()
		assert(manager.recent.map(\.id) == [second.id, first.id])

		SourceUserAgent.values[source] = "FixtureClient/1.0"
		let third = manager.startDownload(for: app)!
		manager.record(third, error: NSError(domain: "SourceDownloadTests", code: 2))
		manager.downloads.removeAll()
		assert(manager.recent.count == 3 && Set(manager.recent.map(\.id)).count == 3)
		assert(manager.failedDownloads.map(\.id) == [third.id, first.id])
		manager.retry(failed)
		let retried = manager.downloads[0]
		assert(retried.userAgent == first.userAgent && retried.origin == first.origin)
		assert(retried.requestedVersion == first.requestedVersion && retried.action == .keep)
		assert(retried.hasSourceAppOwner && retried.sourceAppID == app.currentUniqueId)
		assert(manager.recent.map(\.id) == [third.id, second.id])
	}

	@MainActor
	static func testSharedURLVersions() {
		let manager = DownloadManager()
		let url = URL(string: "https://example.com/shared.ipa")!
		let source = URL(string: "https://example.com/version-source")!
		let app = ASRepository.App(currentUniqueId: "version-app", sourceURL: source, currentDownloadUrl: url)
		let first = manager.startDownload(for: app, then: .keep)!
		let oldVersion = ASRepository.App.Version(version: "1", downloadURL: url)
		let old = manager.startDownload(for: app, version: oldVersion, then: .install)!
		assert(old !== first && old.id != first.id && manager.downloads.count == 2)
		assert(first.requestedVersion == "2" && old.requestedVersion == "1")
		assert(first.origin?.version == "2" && old.origin?.version == "1")
		assert(manager.startDownload(for: app, version: oldVersion, then: .keep) === old)
		assert(first.action == .keep && old.action == .install)

		// Origin can be unavailable while the update checker is still computing.
		AppUpdateChecker.omitsOrigins = true
		defer { AppUpdateChecker.omitsOrigins = false }
		let withoutOrigin = DownloadManager()
		let latest = withoutOrigin.startDownload(for: app)!
		let previous = withoutOrigin.startDownload(for: app, version: oldVersion)!
		assert(latest.origin == nil && previous.origin == nil && latest !== previous)
		withoutOrigin.record(previous, error: NSError(domain: "SourceDownloadTests", code: 1))
		withoutOrigin.downloads.removeAll { $0 === previous }
		withoutOrigin.retry(withoutOrigin.recent[0])
		let retried = withoutOrigin.downloads.first { $0 !== latest }!
		assert(retried.requestedVersion == "1" && retried.origin == nil)
		assert(withoutOrigin.startDownload(for: app, version: oldVersion) === retried)

		let differentOrigin = AppOrigin(source: "another-captured-source", appID: nil, name: nil, version: "2")
		let distinct = manager.startDownload(from: url, id: app.currentUniqueId,
			sourceAppID: app.currentUniqueId, sourceURL: source, requestedVersion: "2", origin: differentOrigin)
		assert(distinct !== first && distinct.origin == differentOrigin)
	}

	@MainActor
	static func testDefaultCallerDedup() {
		let manager = DownloadManager()
		let url = URL(string: "https://example.com/manual.ipa")!
		let source = URL(string: "https://example.com/manual-source")!
		let first = manager.startDownload(from: url)
		assert(manager.startDownload(from: url) === first)
		assert(manager.startDownload(from: url, id: "FeatherManualDownload_\(UUID().uuidString)") === first)
		let changed = manager.startDownload(from: url, userAgent: "Feather/1.0")
		changed.isPaused = true
		assert(manager.startDownload(from: url, userAgent: "Feather/1.0") === changed)
		assert(manager.resumed.count == 1 && manager._foregroundSession.requests.count == 2)

		// Explicit source owners stay isolated from generic requests and one another.
		let owned = manager.startDownload(from: url, sourceAppID: "owner-a", sourceURL: source)
		assert(owned !== first)
		assert(manager.startDownload(from: url, sourceAppID: "owner-a", sourceURL: source) === owned)
		assert(manager.startDownload(from: url, sourceAppID: "owner-b", sourceURL: source) !== owned)
		let unlocatedOwner = manager.startDownload(from: url, sourceAppID: "owner-a")
		assert(unlocatedOwner !== first && manager.startDownload(from: url) === first)
		let sourceFirst = DownloadManager()
		let sourceDownload = sourceFirst.startDownload(from: url, sourceAppID: "owner-a")
		assert(sourceFirst.startDownload(from: url) !== sourceDownload)

		manager.record(first, error: NSError(domain: "SourceDownloadTests", code: 1))
		manager.downloads.removeAll { $0 === first }
		manager.retry(manager.recent[0])
		let retried = manager.downloads.last!
		assert(!retried.hasSourceAppOwner && manager.startDownload(from: url) === retried)
	}

	@MainActor
	static func testStableNavigation() {
		let manager = DownloadManager()
		let url = URL(string: "https://example.com/navigation.ipa")!
		let source = URL(string: "https://example.com/navigation-source")!
		let origin = AppOrigin(source: "captured-catalog-id", appID: "navigation-app", name: "Fixture", version: "2")
		let first = manager.startDownload(from: url, id: "navigation-app", sourceAppID: "navigation-app",
			sourceURL: source, requestedVersion: "2", origin: origin)
		let changed = manager.startDownload(from: url, id: first.id, userAgent: "Feather/1.0",
			sourceAppID: first.sourceAppID, sourceURL: source, requestedVersion: "2", origin: origin)
		assert(changed.id != first.id && changed.sourceAppID == first.sourceAppID)
		DownloadNavigationHelper.handleAppNameTap(for: changed)
		assert(AppNavigationManager.shared.target == .init(appId: "navigation-app",
			appName: changed.fileName, sourceIdentifier: "captured-catalog-id"))

		let otherOrigin = AppOrigin(source: "other-catalog-id", appID: "navigation-app", name: "Fixture", version: "2")
		let otherSource = URL(string: "https://example.com/other-navigation-source")!
		let other = manager.startDownload(from: url, id: first.id, sourceAppID: first.sourceAppID,
			sourceURL: otherSource, requestedVersion: "2", origin: otherOrigin)
		DownloadNavigationHelper.handleAppNameTap(for: other)
		assert(AppNavigationManager.shared.target?.sourceIdentifier == otherOrigin.source)
		assert(AppNavigationManager.shared.target?.appId == first.sourceAppID)

		manager.record(changed, error: NSError(domain: "SourceDownloadTests", code: 1))
		manager.downloads.removeAll { $0 === changed }
		manager.retry(manager.recent[0])
		let retried = manager.downloads.last!
		assert(retried.id != first.sourceAppID && retried.origin == origin)
		DownloadNavigationHelper.handleAppNameTap(for: retried)
		assert(AppNavigationManager.shared.target == .init(appId: first.sourceAppID,
			appName: retried.fileName, sourceIdentifier: origin.source))
	}

	@MainActor
	static func main() async throws {
		testHistoryIDCollisions()
		testSharedURLVersions()
		testDefaultCallerDedup()
		testStableNavigation()
		let manager = DownloadManager()
		let url = URL(string: "https://example.com/app.ipa")!
		let oldURL = URL(string: "https://example.com/old.ipa")!
		let source = URL(string: "https://example.com/source")!
		let otherSource = URL(string: "https://example.com/other-source")!
		let app = ASRepository.App(currentUniqueId: "app", sourceURL: source, currentDownloadUrl: url)
		SourceUserAgent.values[source] = "Feather/1.0"
		let first = manager.startDownload(for: app, then: .keep)!
		assert(first.origin == AppOrigin(source: source.absoluteString, appID: nil, name: nil, version: "2"))
		assert(first.action == .keep && first.sourceAppID == app.currentUniqueId)

		// Matching requests reuse the task without replacing its initial metadata.
		let repeated = manager.startDownload(for: app, then: .install)!
		assert(repeated === first && first.action == .keep && manager.downloads.count == 1)
		let old = manager.startDownload(for: app, version: .init(version: "1", downloadURL: oldURL), then: .install)!
		assert(old !== first && old.url == oldURL && old.action == .install)
		assert(old.origin?.version == "1" && first.origin?.version == "2")
		assert(old.sourceAppID == first.sourceAppID && old.id != first.id)

		SourceUserAgent.values[source] = "AltStore/2.0"
		let changed = manager.startDownload(for: app, then: .install)!
		assert(changed !== first && changed.userAgent == "AltStore/2.0")
		changed.isPaused = true
		assert(manager.startDownload(for: app, then: .keep) === changed)
		assert(manager.resumed.count == 1 && changed.action == .install)
		assert(first.userAgent == "Feather/1.0" && first.action == .keep)

		// Identical URL, headers and app ID from a different source have a different owner.
		SourceUserAgent.values[otherSource] = "AltStore/2.0"
		let otherApp = ASRepository.App(currentUniqueId: "app", sourceURL: otherSource, currentDownloadUrl: url)
		let other = manager.startDownload(for: otherApp)!
		assert(other !== changed && manager.getDownload(for: otherApp) === other)
		assert(manager.getDownload(for: app) === first)
		assert(manager.download(for: .init(candidates: [.init(app: otherApp)])) === other)
		assert(Set(manager.downloads.map(\.id)).count == manager.downloads.count)
		assert(manager._foregroundSession.requests.map(\.url) == [url, oldURL, url, url])
		assert(manager._foregroundSession.requests.map { $0.value(forHTTPHeaderField: "User-Agent") } ==
			["Feather/1.0", "Feather/1.0", "AltStore/2.0", "AltStore/2.0"])
		assert(manager._foregroundSession.requests.allSatisfy {
			$0.value(forHTTPHeaderField: "ryukSignUUID") == "test-premium-identity"
		})

		// Retry retains owner, URL, UA and metadata, including when its old ID is occupied.
		manager.record(old, error: NSError(domain: "SourceDownloadTests", code: 1))
		let record = manager.recent[0]
		manager.downloads.removeAll { $0 === old }
		manager.removeRecord(record)
		let occupied = manager.startDownload(from: url, id: record.id)
		manager.retry(record)
		let retried = manager.downloads.first { $0.url == oldURL }!
		assert(retried.id != occupied.id && retried.sourceAppID == old.sourceAppID)
		assert(retried.sourceURL == source && retried.userAgent == "Feather/1.0")
		assert(retried.origin == old.origin && retried.action == old.action && manager.recent.isEmpty)
		manager.downloads.removeAll { $0 === first || $0 === changed }
		assert(manager.getDownload(for: app) === retried)
		manager.record(retried, error: NSError(domain: "SourceDownloadTests", code: 2))
		manager.retry(manager.recent[0])
		assert(manager.downloads.filter { $0.url == oldURL }.count == 1)

		// Generic task IDs do not turn identical URL/header requests into different owners.
		let direct = manager.startDownload(from: url, id: "manual")
		let directChanged = manager.startDownload(from: url, id: "manual", userAgent: "Feather/1.0")
		assert(directChanged !== direct && directChanged.id != direct.id)
		assert(manager.startDownload(from: url, id: "manual", userAgent: "Feather/1.0") === directChanged)
		assert(manager.startDownload(from: url, id: "another-task") === direct)

		// Identical filenames remain readable until each download's own async import ends.
		let root = FileManager.default.downloadStaging
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		let inputA = root.appendingPathComponent("input-a")
		let inputB = root.appendingPathComponent("input-b")
		try Data("feather-binary".utf8).write(to: inputA)
		try Data("altstore-binary".utf8).write(to: inputB)
		first.beginImport()
		changed.beginImport()
		let stagedA = try first.stageFile(at: inputA, suggestedFileName: "App.ipa")
		let stagedB = try changed.stageFile(at: inputB, suggestedFileName: "App.ipa")
		assert(stagedA != stagedB && stagedA.lastPathComponent == "App.ipa" && stagedB.lastPathComponent == "App.ipa")
		let bytes = try await Task.detached { try (Data(contentsOf: stagedA), Data(contentsOf: stagedB)) }.value
		assert(bytes.0 == Data("feather-binary".utf8) && bytes.1 == Data("altstore-binary".utf8))
		first.endImport()
		assert(!FileManager.default.fileExists(atPath: first.stagingDirectory.path))
		let remaining = try Data(contentsOf: stagedB)
		assert(remaining == Data("altstore-binary".utf8))
		changed.endImport()
		assert(!FileManager.default.fileExists(atPath: changed.stagingDirectory.path))

		await withCheckedContinuation { continuation in
			DispatchQueue.main.async { continuation.resume() }
		}
		assert(first.task?.resumeCount == 1 && changed.task?.resumeCount == 1)
		print("Source download identity, metadata, retry, headers and staging checks passed")
	}
}
