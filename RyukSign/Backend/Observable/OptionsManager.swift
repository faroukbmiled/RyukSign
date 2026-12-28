//
//  OptionsManager.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import Foundation
import UIKit
import NimbleExtensions

// MARK: - OptionsManager
class OptionsManager: ObservableObject {
	static let shared = OptionsManager()
	
	@Published var options: Options
	private let _key = "signing_options"
	
	init() {
		if
			let data = UserDefaults.standard.data(forKey: _key),
			let savedOptions = try? JSONDecoder().decode(Options.self, from: data)
		{
			self.options = savedOptions
		} else {
			self.options = Options.defaultOptions
			self.saveOptions()
		}
	}
	
	/// Saves options
	func saveOptions() {
		if let encoded = try? JSONEncoder().encode(options) {
			UserDefaults.standard.set(encoded, forKey: _key)
			objectWillChange.send()
		}
	}
	
	/// Resets options to default
	func resetToDefaults() {
		options = Options.defaultOptions
		saveOptions()
	}
}

// MARK: - Options
struct Options: Codable, Equatable {
	
	// MARK: Pre Modifications
	
	/// App name
	var appName: String?
	/// App version
	var appVersion: String?
	/// App bundle identifer
	var appIdentifier: String?
	/// App entitlements
	var appEntitlementsFile: URL?
	/// App apparence (i.e. Light/Dark/Default)
	var appAppearance: AppAppearance
	/// App minimum iOS requirement (i.e. iOS 11.0)
	var minimumAppRequirement: MinimumAppRequirement
	/// Signing options
	var signingOption: SigningOption
	
	// MARK: Options
	
	/// Inject path (i.e. `@rpath`)
	var injectPath: InjectPath
	/// Inject folder (i.e. `Frameworks/`)
	var injectFolder: InjectFolder
	/// Random string appended to the app identifier
	var ppqString: String
	/// Protection mode against PPQ
	var ppqProtection: PPQProtection
	/// (Better) protection against PPQ
	var dynamicProtection: Bool
	/// App identifiers list which matches and replaces
	var identifiers: [String: String]
	/// App name list which matches and replaces
	var displayNames: [String: String]
	/// Array of files (`.dylib`, `.deb` ) to extract and inject
	var injectionFiles: [URL]
	/// Mach-o load paths to remove (i.e. `@executable_path/demo1.dylib`)
	var disInjectionFiles: [String]
	/// App files to remove from (i.e. `Frameworks/CydiaSubstrate.framework`)
	var removeFiles: [String]
	/// If app should have filesharing forcefully enabled
	var fileSharing: Bool
	/// If app should have iTunes filesharing forcefully enabled
	var itunesFileSharing: Bool
	/// If app should have Pro Motion enabled (may not be needed)
	var proMotion: Bool
	/// If app should have Game Mode enabled
	var gameMode: Bool
	/// If app should use fullscreen (iPad mainly)
	var ipadFullscreen: Bool
	/// If app shouldn't have URL Schemes
	var removeURLScheme: Bool
	/// If app should not include a `embedded.mobileprovision` (useful for JB detection)
	var removeProvisioning: Bool
	var removeExtensions: Bool
	/// Forcefully rename string files for App name
	var changeLanguageFilesForCustomDisplayName: Bool
	/// If tweaks should be injected into all app extensions (PlugIns and Extensions)
	var injectIntoExtensions: Bool
	/// Swap a same-named dylib from an earlier sign instead of numbering a copy
	var replaceExistingTweaks: Bool
	/// Gives each signed app a keychain group derived from its bundle id so apps can't read each other's entries
	var keychainIsolation: Bool
	/// Keeps the app's own keychain groups and fills the profile's wildcards with the bundle identifier
	var mergeEntitlements: Bool
	/// Injects the bundled fix that makes the document picker import files into the app's own container
	var fixFilePicker: Bool
	/// Injects the guard against bad_query, worse_query and hotd0g, App Groups keep working
	var blockSandboxEscape: Bool
	/// Signs without App Group entitlements, which the worse_query sandbox escape can't work without
	var removeAppGroups: Bool
	/// Scan binaries for escape code before signing
	var escapeScan: Bool
	/// Resolved managed-tweak injections for this sign; per-sign working copy only. Optional so old saved options decode.
	var tweakInjections: [TweakInjectionSpec]? = nil
	/// Raw Info.plist overrides for this sign, kept as an XML plist blob so any value type survives.
	var infoPlistOverrides: Data? = nil
	/// Info.plist keys stripped from the bundle for this sign.
	var infoPlistRemovals: [String]? = nil

	// MARK: Experiments
	
	/// Modifies app to support liquid glass
	var experiment_supportLiquidGlass: Bool
	/// Modifies app to disable liquid glass
	var experiment_disableLiquidGlass: Bool
	/// Modifies app to run full screen on the unfolded iPhone Duo
	var experiment_supportIPhoneDuo: Bool
	/// Modifies application to use ElleKit instead of CydiaSubstrate
	var experiment_replaceSubstrateWithEllekit: Bool
	
	// MARK: Post Modifications
	
	var post_installAppAfterSigned: Bool
	/// This will delete your imported application after signing, to save on using unneeded space.
	var post_deleteAppAfterSigned: Bool

	// MARK: - Defaults
	static let defaultOptions = Options(
		
		// MARK: Pre Modifications
		
		appAppearance: .default,
		minimumAppRequirement: .default,
		signingOption: .default,
		
		// MARK: Options
		
		injectPath: .executable_path,
		injectFolder: .frameworks,
		ppqString: "AN0X1",
		ppqProtection: .disabled,
		dynamicProtection: false,
		identifiers: [:],
		displayNames: [:],
		injectionFiles: [],
		disInjectionFiles: [],
		removeFiles: [],
		fileSharing: false,
		itunesFileSharing: false,
		proMotion: false,
		gameMode: false,
		ipadFullscreen: false,
		removeURLScheme: false,
		removeProvisioning: true,
		removeExtensions: false,
		changeLanguageFilesForCustomDisplayName: false,
		injectIntoExtensions: false,
		replaceExistingTweaks: false,
		keychainIsolation: false,
		mergeEntitlements: false,
		fixFilePicker: false,
		blockSandboxEscape: false,
		removeAppGroups: false,
		escapeScan: false,

		// MARK: Experiments
		
		experiment_supportLiquidGlass: false,
		experiment_disableLiquidGlass: false,
		experiment_supportIPhoneDuo: false,
		experiment_replaceSubstrateWithEllekit: false,
		
		// MARK: Post Modifications
		
		post_installAppAfterSigned: true,
		post_deleteAppAfterSigned: false
	)
	
	// MARK: duplicate values are not recommended!

	enum AppAppearance: String, Codable, CaseIterable, LocalizedDescribable {
		case `default`
		case light = "Light"
		case dark = "Dark"

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .light: .localized("Light")
			case .dark: .localized("Dark")
			}
		}
	}

	enum MinimumAppRequirement: String, Codable, CaseIterable, LocalizedDescribable {
		case `default`
		case v16 = "16.0"
		case v15 = "15.0"
		case v14 = "14.0"
		case v13 = "13.0"
		case v12 = "12.0"

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .v16: "16.0"
			case .v15: "15.0"
			case .v14: "14.0"
			case .v13: "13.0"
			case .v12: "12.0"
			}
		}
	}
	
	enum SigningOption: String, Codable, CaseIterable, LocalizedDescribable {
		case `default`
		case onlyModify

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .onlyModify: .localized("Modify")
			}
		}
	}
	
	enum InjectPath: String, Codable, CaseIterable, LocalizedDescribable {
		case executable_path = "@executable_path"
		case rpath = "@rpath"
	}
	
	enum InjectFolder: String, Codable, CaseIterable, LocalizedDescribable {
		case root = "/"
		case frameworks = "/Frameworks/"
	}

	enum PPQProtection: String, Codable, CaseIterable, LocalizedDescribable {
		case disabled
		/// Feather method: append ppqString to the untouched identifier
		case `default`
		/// Ryuk method: prefix with "ryuk", replace known keywords, append ppqString
		case ryuk = "Ryuk"

		var localizedDescription: String {
			switch self {
			case .disabled: .localized("Disabled")
			case .default: "Feather"
			case .ryuk: "Ryuk"
			}
		}
	}
	
	/// Default random value for `ppqString`
	static func randomString() -> String {
		String((0..<6).compactMap { _ in UUID().uuidString.randomElement() })
	}
}

// MARK: - Tolerant decoding
// A field missing from older saved data defaults on its own instead of failing the whole decode.
extension Options {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = Options.defaultOptions

		appName = try c.decodeIfPresent(String.self, forKey: .appName)
		appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion)
		appIdentifier = try c.decodeIfPresent(String.self, forKey: .appIdentifier)
		appEntitlementsFile = try c.decodeIfPresent(URL.self, forKey: .appEntitlementsFile)
		appAppearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appAppearance) ?? d.appAppearance
		minimumAppRequirement = try c.decodeIfPresent(MinimumAppRequirement.self, forKey: .minimumAppRequirement) ?? d.minimumAppRequirement
		signingOption = try c.decodeIfPresent(SigningOption.self, forKey: .signingOption) ?? d.signingOption
		injectPath = try c.decodeIfPresent(InjectPath.self, forKey: .injectPath) ?? d.injectPath
		injectFolder = try c.decodeIfPresent(InjectFolder.self, forKey: .injectFolder) ?? d.injectFolder
		ppqString = try c.decodeIfPresent(String.self, forKey: .ppqString) ?? d.ppqString
		dynamicProtection = try c.decodeIfPresent(Bool.self, forKey: .dynamicProtection) ?? d.dynamicProtection
		ppqProtection = (try? c.decode(PPQProtection.self, forKey: .ppqProtection)) ?? (dynamicProtection ? .default : d.ppqProtection)
		identifiers = try c.decodeIfPresent([String: String].self, forKey: .identifiers) ?? d.identifiers
		displayNames = try c.decodeIfPresent([String: String].self, forKey: .displayNames) ?? d.displayNames
		injectionFiles = try c.decodeIfPresent([URL].self, forKey: .injectionFiles) ?? d.injectionFiles
		disInjectionFiles = try c.decodeIfPresent([String].self, forKey: .disInjectionFiles) ?? d.disInjectionFiles
		removeFiles = try c.decodeIfPresent([String].self, forKey: .removeFiles) ?? d.removeFiles
		fileSharing = try c.decodeIfPresent(Bool.self, forKey: .fileSharing) ?? d.fileSharing
		itunesFileSharing = try c.decodeIfPresent(Bool.self, forKey: .itunesFileSharing) ?? d.itunesFileSharing
		proMotion = try c.decodeIfPresent(Bool.self, forKey: .proMotion) ?? d.proMotion
		gameMode = try c.decodeIfPresent(Bool.self, forKey: .gameMode) ?? d.gameMode
		ipadFullscreen = try c.decodeIfPresent(Bool.self, forKey: .ipadFullscreen) ?? d.ipadFullscreen
		removeURLScheme = try c.decodeIfPresent(Bool.self, forKey: .removeURLScheme) ?? d.removeURLScheme
		removeProvisioning = try c.decodeIfPresent(Bool.self, forKey: .removeProvisioning) ?? d.removeProvisioning
		removeExtensions = try c.decodeIfPresent(Bool.self, forKey: .removeExtensions) ?? d.removeExtensions
		changeLanguageFilesForCustomDisplayName = try c.decodeIfPresent(Bool.self, forKey: .changeLanguageFilesForCustomDisplayName) ?? d.changeLanguageFilesForCustomDisplayName
		injectIntoExtensions = try c.decodeIfPresent(Bool.self, forKey: .injectIntoExtensions) ?? d.injectIntoExtensions
		replaceExistingTweaks = try c.decodeIfPresent(Bool.self, forKey: .replaceExistingTweaks) ?? d.replaceExistingTweaks
		keychainIsolation = try c.decodeIfPresent(Bool.self, forKey: .keychainIsolation) ?? d.keychainIsolation
		mergeEntitlements = try c.decodeIfPresent(Bool.self, forKey: .mergeEntitlements) ?? d.mergeEntitlements
		fixFilePicker = try c.decodeIfPresent(Bool.self, forKey: .fixFilePicker) ?? d.fixFilePicker
		blockSandboxEscape = try c.decodeIfPresent(Bool.self, forKey: .blockSandboxEscape) ?? d.blockSandboxEscape
		removeAppGroups = try c.decodeIfPresent(Bool.self, forKey: .removeAppGroups) ?? d.removeAppGroups
		escapeScan = try c.decodeIfPresent(Bool.self, forKey: .escapeScan) ?? d.escapeScan
		// try? so a stale per-sign blob drops instead of resetting the whole struct.
		tweakInjections = try? c.decode([TweakInjectionSpec].self, forKey: .tweakInjections)
		infoPlistOverrides = try? c.decode(Data.self, forKey: .infoPlistOverrides)
		infoPlistRemovals = try? c.decode([String].self, forKey: .infoPlistRemovals)
		experiment_supportLiquidGlass = try c.decodeIfPresent(Bool.self, forKey: .experiment_supportLiquidGlass) ?? d.experiment_supportLiquidGlass
		experiment_disableLiquidGlass = try c.decodeIfPresent(Bool.self, forKey: .experiment_disableLiquidGlass) ?? d.experiment_disableLiquidGlass
		experiment_supportIPhoneDuo = try c.decodeIfPresent(Bool.self, forKey: .experiment_supportIPhoneDuo) ?? d.experiment_supportIPhoneDuo
		experiment_replaceSubstrateWithEllekit = try c.decodeIfPresent(Bool.self, forKey: .experiment_replaceSubstrateWithEllekit) ?? d.experiment_replaceSubstrateWithEllekit
		post_installAppAfterSigned = try c.decodeIfPresent(Bool.self, forKey: .post_installAppAfterSigned) ?? d.post_installAppAfterSigned
		post_deleteAppAfterSigned = try c.decodeIfPresent(Bool.self, forKey: .post_deleteAppAfterSigned) ?? d.post_deleteAppAfterSigned
	}
}

// MARK: - LocalizedDescribable

protocol LocalizedDescribable {
	var localizedDescription: String { get }
}

extension LocalizedDescribable where Self: RawRepresentable, RawValue == String {
	var localizedDescription: String {
		let localized = String.localized(self.rawValue)
		return localized == self.rawValue ? self.rawValue : localized
	}
}
