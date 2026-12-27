//
//  String+localized.swift
//  NimbleKit
//
//  Created by samara on 20.03.2025.
//

import Foundation.NSString
import SwiftUI

/// Cache for the chosen language's `.lproj` bundle, so `.localized` does not
/// rebuild a Bundle on every call in lists.
private final class _AppLanguageBundleCache: @unchecked Sendable {
	static let shared = _AppLanguageBundleCache()

	private let _lock = NSLock()
	private var _cached: (code: String, bundle: Bundle)?

	func bundle(for code: String) -> Bundle {
		_lock.lock()
		defer { _lock.unlock() }

		if let cached = _cached, cached.code == code {
			return cached.bundle
		}
		let bundle = Bundle.main.path(forResource: code, ofType: "lproj")
			.flatMap(Bundle.init(path:)) ?? .main
		_cached = (code, bundle)
		return bundle
	}
}

extension String {
	// from: https://github.com/NSAntoine/Antoine/blob/main/Antoine/Backend/Extensions/Foundation.swift#L43-L55
	// was given permission to use any code from antoine as I like - thank you Serena!~

	/// UserDefaults key holding the in-app language choice ("en", "ar" or
	/// "system"). Written by the app's language settings; read here so every
	/// `.localized` call site follows the choice live, without a restart and
	/// without swizzling Bundle. Missing/"system" keeps the system language,
	/// which is what extensions (own defaults container) and pre-migration
	/// launches get.
	public static var appLanguageDefaultsKey: String { "RyukSign.appLanguage" }

	/// The explicit language code chosen in-app, or nil for system language.
	public static var appLanguageCode: String? {
		switch UserDefaults.standard.string(forKey: appLanguageDefaultsKey) {
		case "en": "en"
		case "ar": "ar"
		default: nil
		}
	}

	/// The `.lproj` bundle for the chosen language.
	/// Falls back to the main bundle (system language) when the choice is
	/// "system" or the localization is not in the app bundle.
	private static func _languageBundle() -> Bundle {
		guard let code = appLanguageCode else { return .main }
		return _AppLanguageBundleCache.shared.bundle(for: code)
	}

	static public func localized(_ name: String) -> String {
		let bundle = _languageBundle()
		let value = bundle.localizedString(forKey: name, value: nil, table: nil)
		// A key missing from the chosen language falls back to English
		// (the source language), never to a third language.
		if value == name, bundle != .main, appLanguageCode != "en",
		   let englishPath = Bundle.main.path(forResource: "en", ofType: "lproj"),
		   let english = Bundle(path: englishPath) {
			let fallback = english.localizedString(forKey: name, value: nil, table: nil)
			if fallback != name { return fallback }
		}
		return value
	}

	static public func localized(_ name: String, arguments: CVarArg...) -> String {
		let format = String.localized(name)
		// Plural variations (%#@…@) need the chosen language's plural rules.
		// "latn" keeps Western digits (123) in Arabic, as Egyptian tech UI
		// expects, instead of Arabic-Indic digits (١٢٣).
		if format.contains("%#@") {
			let locale: Locale = switch appLanguageCode {
			case "ar": Locale(identifier: "ar_EG@numbers=latn")
			case "en": Locale(identifier: "en_US")
			default: Locale.current
			}
			return String(format: format, locale: locale, arguments: arguments)
		}
		return String(format: format, arguments: arguments)
	}
	/// Localizes the current string using the main bundle.
	///
	/// - Returns: The localized string.
	public func localized() -> String {
		String.localized(self)
	}
}

extension LocalizedStringKey {
	/// SwiftUI resolves this against the environment locale, which the app
	/// root sets from the same in-app language choice, so it switches live
	/// together with `String.localized`.
	static public func localized(_ key: String) -> LocalizedStringKey {
		LocalizedStringKey(key)
	}
}
