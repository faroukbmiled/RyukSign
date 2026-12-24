//
//  InstallService.swift
//  RyukSign
//
//  Created by Ryuk
//

import CryptoKit
import Foundation

enum InstallService {
	private struct Config {
		let key: SymmetricKey
		let build: String
		let base: String
	}

	private static let _config: Config? = {
		var bytes = [UInt8](repeating: 0, count: 256)
		let count = Int(InstallServiceConfig(&bytes))
		guard count > 32 else { return nil }

		let fields = String(decoding: bytes[32..<count], as: UTF8.self).split(separator: "\n").map(String.init)
		guard fields.count == 2 else { return nil }
		return Config(key: SymmetricKey(data: bytes[..<32]), build: fields[0], base: fields[1])
	}()

	/// Builds from source have no service, they use the on-device certificate.
	static var isAvailable: Bool { _config != nil }

	// MARK: Requests

	static func url(_ path: String, _ items: [URLQueryItem] = []) -> URL? {
		guard let config = _config, var components = URLComponents(string: config.base + path) else { return nil }

		var items = items + [
			URLQueryItem(name: "v", value: config.build),
			URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970))),
		]
		let message = [path] + items.map { "\($0.name)=\($0.value ?? "")" }
		let signature = HMAC<SHA256>.authenticationCode(for: Data(message.joined(separator: "\n").utf8), using: config.key)
		items.append(URLQueryItem(name: "s", value: signature.map { String(format: "%02x", $0) }.joined()))

		components.setQuery(items)
		return components.url
	}

	// MARK: Certificate

	private static let _legacyKey = "RyukSign.sslCheckedAt"
	private static let _cacheURL = URL.applicationSupportDirectory.appendingPathComponent("InstallService.bin")

	static func pack() -> ServerPack? {
		[_cacheURL, Bundle.main.url(forResource: "InstallService", withExtension: "bin")]
			.compactMap { $0.flatMap(_open) }
			.max { $0.issued < $1.issued }
	}

	private static func _open(_ file: URL) -> ServerPack? {
		(try? Data(contentsOf: file)).flatMap(_open)
	}

	private static func _open(_ sealed: Data) -> ServerPack? {
		guard let config = _config else { return nil }
		let key = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: Data("pack".utf8), using: config.key))
		guard
			let box = try? AES.GCM.SealedBox(combined: sealed),
			let data = try? AES.GCM.open(box, using: key)
		else {
			return nil
		}
		return try? JSONDecoder().decode(ServerPack.self, from: data)
	}

	@discardableResult
	static func refresh() async -> Bool {
		guard let url = url("/pack.json") else { return false }
		do {
			let (data, _) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
			guard let pack = _open(data), pack.expires > Date() else {
				FileLogger.error("certificate refresh was refused", category: "install")
				return false
			}
			try FileManager.default.createDirectoryIfNeeded(at: .applicationSupportDirectory)
			try data.write(to: _cacheURL, options: .atomic)
			return true
		} catch {
			FileLogger.error("certificate refresh failed: \(error.localizedDescription)", category: "install")
			return false
		}
	}

	static func refreshIfStale() {
		guard isAvailable else { return }
		Task.detached(priority: .utility) {
			let checked = (try? FileManager.default.attributesOfItem(atPath: _cacheURL.path)[.modificationDate]) as? Date
			guard
				let checked,
				Date().timeIntervalSince(checked) < 24 * 60 * 60,
				let cached = _open(_cacheURL),
				cached.expires > Date().addingTimeInterval(14 * 24 * 60 * 60)
			else {
				await refresh()
				return
			}
		}
	}

	/// Older versions kept the certificate in Documents.
	static func removeLegacyFiles() {
		guard UserDefaults.standard.object(forKey: _legacyKey) != nil else { return }
		for name in ["server.crt", "server.pem", "commonName.txt"] {
			try? FileManager.default.removeItem(at: URL.documentsDirectory.appendingPathComponent(name))
		}
		UserDefaults.standard.removeObject(forKey: _legacyKey)
	}
}

extension URLComponents {
	// URLQueryItem leaves + alone, servers read that as a space
	mutating func setQuery(_ items: [URLQueryItem]) {
		queryItems = items
		percentEncodedQuery = percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
	}
}
