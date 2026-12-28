//
//  AppLanguage.swift
//  RyukSign
//
//  In-app language: English by default, Egyptian Arabic on request.
//  String.localized (NimbleKit) reads the same defaults key and resolves
//  against the chosen .lproj bundle, and the app root feeds SwiftUI the
//  matching locale + layout direction, so switching applies live.
//  AppleLanguages is written too, so the next launch, system dialogs and
//  other Bundle.main surfaces agree with the choice.
//

import SwiftUI
import UIKit
import NimbleExtensions

enum AppLanguage: String, CaseIterable {
	case english = "en"
	case arabic = "ar"
	/// Only reachable as a migrated state: an existing user whose language
	/// was neither English nor Arabic keeps following the system until they
	/// pick one in Settings. Never offered to new installs.
	case system

	static var storageKey: String { String.appLanguageDefaultsKey }

	/// The stored choice. Before `prepareAtLaunch()` has run (or in an
	/// extension, which has its own defaults) this reads as English, the
	/// product default.
	static var current: AppLanguage {
		UserDefaults.standard.string(forKey: storageKey)
			.flatMap(AppLanguage.init(rawValue:)) ?? .english
	}

	var isRightToLeft: Bool {
		switch self {
		case .arabic: true
		case .english: false
		case .system: Locale.characterDirection(forLanguage: Locale.current.languageCode ?? "en") == .rightToLeft
		}
	}

	var layoutDirection: LayoutDirection {
		isRightToLeft ? .rightToLeft : .leftToRight
	}

	/// Locale for SwiftUI's environment (LocalizedStringKey resolution,
	/// dates and numbers in SwiftUI views). Arabic uses Western digits.
	var locale: Locale {
		switch self {
		case .english: Locale(identifier: "en_US")
		case .arabic: Locale(identifier: "ar_EG@numbers=latn")
		case .system: .current
		}
	}

	/// Name in its own language, as language pickers conventionally show.
	var nativeName: String {
		switch self {
		case .english: "English"
		case .arabic: "العربية (مصري)"
		case .system: .localized("System")
		}
	}

	// MARK: - Applying

	/// Persist a user pick and apply it everywhere that can change live.
	/// SwiftUI follows through @AppStorage on the same key at the app root.
	func apply() {
		let defaults = UserDefaults.standard
		defaults.set(rawValue, forKey: Self.storageKey)
		switch self {
		case .english, .arabic:
			defaults.set([rawValue], forKey: "AppleLanguages")
		case .system:
			defaults.removeObject(forKey: "AppleLanguages")
		}
		Self.applyUIKitDirection(self)
	}

	/// UIKit surfaces (alerts, hosted lists) follow the semantic content
	/// attribute; already-presented views keep theirs until recreated.
	static func applyUIKitDirection(_ language: AppLanguage) {
		let attribute: UISemanticContentAttribute = language.isRightToLeft ? .forceRightToLeft : .forceLeftToRight
		// Every UIKit surface, not just bars: hosted tables/lists,
		// alerts, search, text fields and controls all flip with
		// the language instead of keeping the launch direction.
		UIView.appearance().semanticContentAttribute = attribute
		UINavigationBar.appearance().semanticContentAttribute = attribute
		UITabBar.appearance().semanticContentAttribute = attribute
		UITableView.appearance().semanticContentAttribute = attribute
		UICollectionView.appearance().semanticContentAttribute = attribute
		UISearchBar.appearance().semanticContentAttribute = attribute
		UITextField.appearance().semanticContentAttribute = attribute
		UITextView.appearance().semanticContentAttribute = attribute
		UILabel.appearance().semanticContentAttribute = attribute
		UIButton.appearance().semanticContentAttribute = attribute
		// Appearance proxies only affect views created later, so
		// flip the windows already on screen and force a relayout.
		for scene in UIApplication.shared.connectedScenes {
			guard let windowScene = scene as? UIWindowScene else { continue }
			for window in windowScene.windows {
				window.semanticContentAttribute = attribute
				window.rootViewController?.view.semanticContentAttribute = attribute
				window.setNeedsLayout()
				window.layoutIfNeeded()
			}
		}
	}

	// MARK: - First launch / migration

	/// Decide the language once, before any UI is built.
	///
	/// - Fresh install: English, even on an Arabic device, until the user
	///   picks Arabic in Settings.
	/// - Existing install: keep what they already see — Arabic stays
	///   Arabic, English stays English, any other language keeps following
	///   the system (`.system`) until they pick English or Arabic.
	/// - A per-app language set in iOS Settings (AppleLanguages) that
	///   disagrees with the stored choice wins, so changing it there is
	///   honoured on the next launch.
	static func prepareAtLaunch() {
		let defaults = UserDefaults.standard
		let appleLanguage = ((Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }?["AppleLanguages"] as? [String])?.first)
			.flatMap { AppLanguage(rawValue: String($0.prefix(2))) }
			.flatMap { $0 == .system ? nil : $0 }

		if let stored = defaults.string(forKey: storageKey).flatMap(AppLanguage.init(rawValue:)) {
			if let appleLanguage, appleLanguage != stored {
				appleLanguage.apply()
			} else {
				applyUIKitDirection(stored)
			}
			return
		}

		let decided: AppLanguage
		if let appleLanguage {
			decided = appleLanguage
		} else if _isExistingInstall {
			switch Bundle.main.preferredLocalizations.first {
			case "ar": decided = .arabic
			case "en": decided = .english
			default: decided = .system
			}
		} else {
			decided = .english
		}
		decided.apply()
	}

	/// Heuristic: a previous version wrote Feather./RyukSign. defaults, or
	/// the user already has files in the app's folders. A fresh install has
	/// neither at this point (registered defaults do not persist).
	private static var _isExistingInstall: Bool {
		let defaults = UserDefaults.standard
		if let bundleID = Bundle.main.bundleIdentifier,
		   let persisted = defaults.persistentDomain(forName: bundleID),
		   persisted.keys.contains(where: { $0.hasPrefix("Feather.") || $0.hasPrefix("RyukSign.") }) {
			return true
		}

		let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
		guard let documents else { return false }
		for folder in ["Archives", "Certificates", "Signed", "Unsigned", "Tweaks"] {
			let contents = try? FileManager.default.contentsOfDirectory(
				at: documents.appendingPathComponent(folder),
				includingPropertiesForKeys: nil
			)
			if let contents, !contents.isEmpty { return true }
		}
		return false
	}
}
