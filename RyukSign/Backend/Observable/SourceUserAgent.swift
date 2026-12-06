import Foundation
import CryptoKit

enum SourceUserAgent {
	static let settingsKey = "RyukSign.sourceUserAgents"

	enum Preset: String, CaseIterable, Sendable {
		case automatic, feather, altStore, custom
	}

	struct Selection: Equatable, Sendable {
		var preset: Preset
		var customValue: String

		init(value: String? = nil) {
			customValue = value ?? ""
			switch value {
			case nil, "": preset = .automatic
			case "Feather/1.0": preset = .feather
			case "AltStore/2.0": preset = .altStore
			default: preset = .custom
			}
		}

		var value: String? {
			switch preset {
			case .automatic: nil
			case .feather: "Feather/1.0"
			case .altStore: "AltStore/2.0"
			case .custom: customValue.trimmingCharacters(in: .whitespacesAndNewlines)
			}
		}

		var isValid: Bool {
			guard let value else { return true }
			return SourceUserAgent.isValid(value)
		}
	}

	static func isValid(_ value: String) -> Bool {
		!value.isEmpty && value.utf8.allSatisfy { (32...126).contains($0) }
	}

	static func value(for url: URL, selection: Selection? = nil, defaults: UserDefaults = .standard) -> String? {
		if let selection { return selection.isValid ? selection.value : nil }
		guard let value = defaults.dictionary(forKey: settingsKey)?[url.absoluteString] as? String,
			isValid(value) else { return nil }
		return value
	}

	static func set(_ value: String?, for url: URL, defaults: UserDefaults = .standard) {
		if let value, !isValid(value) { return }
		var values = defaults.dictionary(forKey: settingsKey) as? [String: String] ?? [:]
		values[url.absoluteString] = value
		defaults.set(values, forKey: settingsKey)
	}

	static func headers(for url: URL, selection: Selection? = nil) -> [String: String] {
		value(for: url, selection: selection).map { ["User-Agent": $0] } ?? [:]
	}

	static func resumeDataKey(for id: String, userAgent: String?, url: URL? = nil, sourceURL: URL? = nil) -> String {
		if let url {
			let context = url.absoluteString + "\n" + (sourceURL?.absoluteString ?? "") + "\n" + (userAgent ?? "")
			let hash = SHA256.hash(data: Data(context.utf8)).map { String(format: "%02x", $0) }.joined()
			return id + "_Request_" + hash
		}
		guard let userAgent else { return id }
		let hash = SHA256.hash(data: Data(userAgent.utf8)).map { String(format: "%02x", $0) }.joined()
		return id + "_UA_" + hash
	}
}
