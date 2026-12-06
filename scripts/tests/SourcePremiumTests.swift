import Foundation
import OSLog

// Run the production premium workflow with intercepted API requests, recorded
// catalog requests, and a private preference suite. No external network or identity vault.
enum TestPreferences {
	static let suite = "SourcePremiumTests.\(UUID().uuidString)"
	static let defaults = UserDefaults(suiteName: suite)!
}
extension String {
	static func localized(_ key: String, arguments: CVarArg...) -> String { key }
}
extension Logger {
	static let misc = Logger(subsystem: "SourcePremiumTests", category: "premium")
}
struct ASRepository {}
struct AltSource { let sourceURL: URL? }

enum RyukSignAPI {
	static let apiValidateEndpoint = "https://example.com/api/validate"
	static let apiURLsEndpoint = "https://example.com/api/urls"
	static let deviceUUID: String? = "test-device"
	static var premiumSourceHosts: Set<String> = []
	static var isPremium = false
	static var savedURLs: [URL]?
	static func getSavedPremiumURLs() -> [URL]? { savedURLs }
	static func savePremiumURLs(_ urls: [URL]) { savedURLs = urls }
	static func clearPremiumIdentity() { isPremium = false; savedURLs = nil }
	static func registerPremiumSources(_ urls: [URL]) {
		premiumSourceHosts.formUnion(urls.compactMap(\.host))
	}
	static func isPremiumSource(_ url: URL) -> Bool { premiumSourceHosts.contains(url.host ?? "") }
	struct URLsResponse: Decodable { struct Item: Decodable { let url: String }; let urls: [Item]? }
	struct ErrorResponse: Decodable { let detail: String }
}

enum FR {
	static var catalogRequests: [URLRequest] = []
	static func fetchRepositories(from urls: [URL], userAgent: SourceUserAgent.Selection? = nil) async -> [(url: URL, data: ASRepository)] {
		urls.map { url in
			assert(RyukSignAPI.isPremiumSource(url))
			var request = URLRequest(url: url)
			request.setValue(RyukSignAPI.deviceUUID, forHTTPHeaderField: "ryukSignUUID")
			request.setValue(SourceUserAgent.value(for: url, selection: userAgent, defaults: TestPreferences.defaults), forHTTPHeaderField: "User-Agent")
			catalogRequests.append(request)
			return (url, ASRepository())
		}
	}
}

final class Storage {
	static let shared = Storage()
	var sources: [AltSource] = []
	func getSources() -> [AltSource] { sources }
	func deleteSource(for source: AltSource) { sources.removeAll { $0.sourceURL == source.sourceURL } }
	func addSources(repos: [URL: ASRepository], userAgent: SourceUserAgent.Selection? = nil, completion: (Error?) -> Void) {
		for url in repos.keys {
			sources.append(AltSource(sourceURL: url))
			if let userAgent { SourceUserAgent.set(userAgent.value, for: url, defaults: TestPreferences.defaults) }
		}
		completion(nil)
	}
}

final class APIProtocol: URLProtocol, @unchecked Sendable {
	private static let lock = NSLock()
	private static var recorded: [URLRequest] = []
	static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func startLoading() {
		guard let url = request.url, url.host == "example.com" else {
			client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
			return
		}
		Self.lock.lock()
		Self.recorded.append(request)
		Self.lock.unlock()
		let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: Data(#"{"urls":[{"url":"https://example.com/premium.json"}]}"#.utf8))
		client?.urlProtocolDidFinishLoading(self)
	}
	override func stopLoading() {}
}

enum TestNetwork {
	static let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.urlCache = nil
		configuration.protocolClasses = [APIProtocol.self]
		return URLSession(configuration: configuration)
	}()
}

@main
struct SourcePremiumTests {
	@MainActor
	static func main() async throws {
		defer {
			TestNetwork.session.invalidateAndCancel()
			TestPreferences.defaults.removePersistentDomain(forName: TestPreferences.suite)
		}
		let manager = PremiumManager.shared
		let source = URL(string: "https://example.com/premium.json")!
		let count = try await manager.redeem(key: "RYK-EXAMPLE-TEST-KEY", userAgent: .init(value: "Feather/1.0"))
		assert(count == 1 && manager.sourceCount == 1 && manager.isActive)
		let validation = APIProtocol.requests.last!
		assert(validation.url?.path == "/api/validate" && validation.httpMethod == "POST")
		assert(validation.value(forHTTPHeaderField: "X-API-Key") == "RYK-EXAMPLE-TEST-KEY")
		assert(validation.value(forHTTPHeaderField: "Content-Type") == "application/json")
		assert(validation.value(forHTTPHeaderField: "User-Agent") == nil)
		assert(validation.value(forHTTPHeaderField: "ryukSignUUID") == nil)
		assert(SourceUserAgent.value(for: source, defaults: TestPreferences.defaults) == "Feather/1.0")
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "User-Agent") == "Feather/1.0")
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "ryukSignUUID") == "test-device")

		Storage.shared.sources = []
		let requestsBeforeRestore = APIProtocol.requests.count
		let restored = try await manager.restore(userAgent: .init(value: "CustomClient/1.2"))
		assert(restored == 1 && APIProtocol.requests.count == requestsBeforeRestore)
		assert(SourceUserAgent.value(for: source, defaults: TestPreferences.defaults) == "CustomClient/1.2")
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "User-Agent") == "CustomClient/1.2")

		Storage.shared.sources = []
		RyukSignAPI.savedURLs = nil
		let recovered = try await manager.restore(userAgent: .init(value: "AltStore/2.0"))
		assert(recovered == 1)
		let recovery = APIProtocol.requests.last!
		assert(recovery.url?.path == "/api/urls" && recovery.httpMethod == "GET")
		assert(recovery.value(forHTTPHeaderField: "ryukSignUUID") == "test-device")
		assert(recovery.value(forHTTPHeaderField: "X-API-Key") == nil)
		assert(recovery.value(forHTTPHeaderField: "User-Agent") == nil)
		assert(SourceUserAgent.value(for: source, defaults: TestPreferences.defaults) == "AltStore/2.0")

		Storage.shared.sources = []
		_ = try await manager.restore(userAgent: .init())
		assert(SourceUserAgent.value(for: source, defaults: TestPreferences.defaults) == nil)
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "User-Agent") == nil)
		Storage.shared.sources = []
		_ = try await manager.restore()
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "User-Agent") == nil)
		Storage.shared.sources = []
		_ = try await manager.recoverFromServer()
		assert(FR.catalogRequests.last?.value(forHTTPHeaderField: "ryukSignUUID") == "test-device")
		print("Premium creation selection, persistence, default callers and auth checks passed")
	}
}
