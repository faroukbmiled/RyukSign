//
//  UserAgentSettings.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

final class UserAgentSettings: ObservableObject {
	static let shared = UserAgentSettings()

	private static let customKey = "RyukSign.userAgent"
	private static let overridesKey = "RyukSign.sourceUserAgents"

	@Published var custom: String? {
		didSet { UserDefaults.standard.set(custom, forKey: Self.customKey) }
	}

	@Published private(set) var overrides: [String: String] {
		didSet { UserDefaults.standard.set(overrides, forKey: Self.overridesKey) }
	}

	private init() {
		custom = UserDefaults.standard.string(forKey: Self.customKey)
		overrides = UserDefaults.standard.dictionary(forKey: Self.overridesKey) as? [String: String] ?? [:]
	}

	func setOverride(_ value: String?, for sourceID: String) {
		overrides[sourceID] = value
	}
}

// MARK: - Resolution
extension UserAgentSettings {
	static let system = "\(Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "RyukSign")/\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1") \(_platform)"

	private static let _platform: String = {
		let network = Bundle(identifier: "com.apple.CFNetwork")?.infoDictionary?["CFBundleVersion"] as? String ?? ""
		var info = utsname()
		uname(&info)
		let darwin = withUnsafeBytes(of: &info.release) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
		return "CFNetwork/\(network) Darwin/\(darwin)"
	}()

	/// Source override first, then the global value; nil keeps the system default.
	static func value(forSource sourceID: String?) -> String? {
		let defaults = UserDefaults.standard
		let override = sourceID.flatMap { (defaults.dictionary(forKey: overridesKey) as? [String: String])?[$0] }
		return validated(override) ?? validated(defaults.string(forKey: customKey))
	}

	static func headers(forSource sourceID: String?) -> [String: String] {
		value(forSource: sourceID).map { ["User-Agent": $0] } ?? [:]
	}

	static func validated(_ value: String?) -> String? {
		guard
			let value = value?.trimmingCharacters(in: .whitespaces),
			!value.isEmpty,
			value.utf8.allSatisfy({ (32...126).contains($0) })
		else {
			return nil
		}
		return value
	}
}

// MARK: - Presets
extension UserAgentSettings {
	enum Preset: String, CaseIterable, Identifiable {
		case safari = "Safari"
		case altStore = "AltStore"
		case sideStore = "SideStore"
		case feather = "Feather"

		var id: Self { self }

		private var _os: OperatingSystemVersion { ProcessInfo.processInfo.operatingSystemVersion }

		var value: String {
			switch self {
			case .safari: "Mozilla/5.0 (iPhone; CPU iPhone OS \(_os.majorVersion)_\(_os.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(_os.majorVersion).\(_os.minorVersion) Mobile/15E148 Safari/604.1"
			case .altStore: "AltStore/2.0 \(UserAgentSettings._platform)"
			case .sideStore: "SideStore/0.6 \(UserAgentSettings._platform)"
			case .feather: "Feather/2.9 \(UserAgentSettings._platform)"
			}
		}
	}
}
