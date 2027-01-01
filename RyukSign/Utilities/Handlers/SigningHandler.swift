//
//  SigningHandler.swift
//  RyukSign
//
//  Created by samara on 17.04.2025.
//

import Foundation
import ZsignC
import UIKit
import OSLog

final class SigningHandler: NSObject {
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _movedAppPath: URL?
	// using uuid string is the best way to find the
	// app we want to sign, it does not matter what
	// type of app it is
	private var _app: AppInfoPresentable
	private var _options: Options
	private let _uniqueWorkDir: URL
	// the options struct is not gonna decode these so
	// we're just going to do this. If appicon is not
	// specified, we're not going to modify the app
	// icon. If the cert pair is not there, fallback
	// to adhoc signing (if the option is on, otherwise
	// throw an error
	var appIcon: UIImage?
	var appCertificate: CertificatePair?
	// Original bundle id, captured before PPQ protection / any modifications.
	private var _originalBundleIdentifier: String?
	private var _appDescription: String?
	private var _didAddToDatabase = false
	private(set) var signedApp: Signed?
	
	private let _escapeReview: EscapeScanGate.Review

	init(app: AppInfoPresentable, options: Options = OptionsManager.shared.options, escapeReview: EscapeScanGate.Review = .ask) {
		self._app = app
		self._options = options
		self._escapeReview = escapeReview
		self._appDescription = app.appDescription
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherSigning_\(_uuid)", isDirectory: true)
		super.init()
	}
	
	func copy() async throws {
		try AppOffload.requireFiles(of: _app)
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}

		try _fileManager.createDirectoryIfNeeded(at: _uniqueWorkDir)

		let movedAppURL = _uniqueWorkDir.appendingPathComponent(appUrl.lastPathComponent)

		try _fileManager.copyItem(at: appUrl, to: movedAppURL)
		_movedAppPath = movedAppURL
		SigningLog.shared.info(String.localized("Copied app bundle"))

		// Capture the original bundle id BEFORE any modifications (PPQ protection, etc.).
		if let bundle = Bundle(url: movedAppURL) {
			_originalBundleIdentifier = _app.originalIdentifier ?? bundle.bundleIdentifier
			Logger.misc.info("[\(self._uuid)] Captured original bundle ID: \(bundle.bundleIdentifier ?? "nil")")
		}

		Logger.misc.info("[\(self._uuid)] Moved Payload to: \(movedAppURL.path)")
	}
	
	func modify() async throws {
		guard let movedAppPath = _movedAppPath else {
			throw SigningFileHandlerError.appNotFound
		}
		
		guard
			let infoDictionary = NSDictionary(
				contentsOf: movedAppPath.appendingPathComponent("Info.plist")
			)?.mutableCopy() as? NSMutableDictionary
		else {
			throw SigningFileHandlerError.infoPlistNotFound
		}
		
		SigningLog.shared.info(String.localized("Applying modifications"))

		// Ground truth from the bundle itself, not database fields:
		// every route (manual, batch, re-sign, self-update, auto)
		// funnels through here, so WasmSign identity is enforced
		// here even if a caller bypassed FR.signPackageFile or the
		// remembered settings renamed it "Wasm" with a blank icon.
		// iOS takes the notification name/icon from the installed
		// copy, which is exactly what kept showing "Wasm" + grid.
		let bundleIdentifier = infoDictionary["CFBundleIdentifier"] as? String ?? ""
		let executable = infoDictionary["CFBundleExecutable"] as? String ?? ""
		let isSelf = bundleIdentifier == "ryuk2.anoxclan.com"
			|| bundleIdentifier == Bundle.main.bundleIdentifier
			|| _app.originalIdentifier == "ryuk2.anoxclan.com"
			|| _app.identifier == "ryuk2.anoxclan.com"
			|| executable == "RyukSign"
		if isSelf {
			_options.appIdentifier = Bundle.main.bundleIdentifier
			_options.appName = "WasmSign"
			_options.ppqProtection = .disabled
			_options.keychainIsolation = false
			_options.removeAppGroups = false
			_options.removeExtensions = false
			var overrides = _options.infoPlistOverrideDict
			for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIdentifier"] {
				overrides.removeValue(forKey: key)
			}
			_options.infoPlistOverrideDict = overrides
			_options.infoPlistRemovals = (_options.infoPlistRemovals ?? []).filter {
				!["CFBundleName", "CFBundleDisplayName", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIdentifier"].contains($0)
			}
			appIcon = nil
			// Match by file name, not exact path spelling: a
			// remembered "./FilePickerFix.dylib" or
			// "Frameworks//FilePickerFix.dylib" must not strip
			// the bundled fix from our own bundle either. Every
			// declared icon file is protected too — primary and
			// alternate, both sections, whatever base names the
			// incoming IPA declares (RyukSign/Feather/Wing/V0…
			// and icons newer than this build included), plus
			// the known alternates _forceWasmSignIdentity may
			// re-declare and the WasmTeal primary preview.
			let protectedIcons = _protectedIconFileNames(in: infoDictionary)
			_options.removeFiles = _options.removeFiles.filter {
				let fileName = ($0 as NSString).lastPathComponent
				return !["Assets.car", "Info.plist", "FilePickerFix.dylib", "SandboxEscapeBlock.dylib"].contains(fileName)
					&& !protectedIcons.contains(fileName)
					&& !fileName.hasPrefix("AppIcon")
					&& !fileName.hasPrefix("Wasm")
			}
		}

		if
			let identifier = _options.appIdentifier,
			let oldIdentifier = infoDictionary["CFBundleIdentifier"] as? String
		{
			SigningLog.shared.info(String.localized("Changing bundle identifier to %@", arguments: identifier))
			try await _modifyPluginIdentifiers(old: oldIdentifier, new: identifier, for: movedAppPath)
		}

		try await _modifyDict(using: infoDictionary, with: _options, to: movedAppPath)

		// Guarantee OPEN works: declare our unique scheme for
		// the final signed bundle ID, so AppOpener can launch
		// this exact copy through public UIApplication.open
		// even if the app ships no scheme and iOS refuses the
		// private workspace call. This runs on every signing
		// path (manual, library re-sign, batch, auto, held,
		// self-update's non-self apps) because they all funnel
		// through here, and it is NOT skipped for
		// removeURLScheme / a CFBundleURLTypes removal: those
		// strip the app's own schemes in _modifyDict above,
		// and our per-app scheme is unique, so re-adding only
		// it keeps OPEN working without reviving the originals.
		if !isSelf {
			try _ensureOpenScheme(in: infoDictionary, at: movedAppPath)
		}

		if isSelf {
			_forceWasmSignIdentity(infoDictionary, in: movedAppPath)
			try infoDictionary.write(to: movedAppPath.appendingPathComponent("Info.plist"))
		}

		if let version = _options.appVersion {
			SigningLog.shared.info(String.localized("Setting version to %@", arguments: version))
		}

		if let icon = appIcon {
			SigningLog.shared.info(String.localized("Replacing app icon"))
			try await _modifyDict(using: infoDictionary, for: icon, to: movedAppPath)
		}

		if let name = _options.appName {
			SigningLog.shared.info(String.localized("Renaming app to %@", arguments: name))
			try await _modifyLocalesForName(name, for: movedAppPath)
		}

		if !_options.removeFiles.isEmpty {
			SigningLog.shared.info(String.localized("Removing bundled files"))
			try await _removeFiles(for: movedAppPath, from: _options.removeFiles)
		}

		try await _removePresetFiles(for: movedAppPath)
		try await _removeWatchIfNeeded(for: movedAppPath)

		// RyukSign needs its own extensions, the VPN is one
		if _options.removeExtensions, !BuiltInTunnel.isBundled(in: movedAppPath) {
			SigningLog.shared.info(String.localized("Removing app extensions"))
			try await _removeFiles(for: movedAppPath, from: ["PlugIns", "Extensions", "Watch"])
		}

		if _options.experiment_supportLiquidGlass {
			SigningLog.shared.info(String.localized("Patching for Liquid Glass"))
			try await _locateMachosAndChangeToSDK26(for: movedAppPath)
		}

		// Must run after Liquid Glass, which lowers the SDK to 26.0.
		if _options.experiment_supportIPhoneDuo {
			SigningLog.shared.info(String.localized("Patching for iPhone Duo"))
			try await _locateMachosAndChangeForIPhoneDuo(for: movedAppPath)
		}

		// Always run the tweak pass, even with nothing to inject:
		// it also removes bundled fixes (FilePickerFix, sandbox
		// guard) an earlier sign injected when their option has
		// since been turned off. With nothing to do it returns
		// without touching the bundle.
		try await _inject(for: movedAppPath, with: _options, isSelf: isSelf)
		if isSelf {
			_restoreBundledDylibs(in: movedAppPath)
		}
		
		if _options.escapeScan {
			try await EscapeScanGate.review(movedAppPath, appName: _options.appName ?? _app.name ?? movedAppPath.lastPathComponent, bundleIdentifier: _originalBundleIdentifier ?? _app.originalIdentifier ?? _app.identifier, review: _escapeReview)
		}

		// iOS "26" (19) needs special treatment
		try await _locateMachosAndFixupArm64eSlice(for: movedAppPath)

		if _options.mergeEntitlements {
			try _mergeEntitlements(for: movedAppPath)
		}

		if _options.removeAppGroups {
			try _removeAppGroups()
		}

		if _options.keychainIsolation {
			try await _isolateKeychainGroups(for: movedAppPath)
		}

		// Final OPEN guarantee, re-read from disk right before
		// signing: whatever the icon/name/file-removal/tweak
		// steps above did to Info.plist, the copy that gets
		// signed declares the scheme for its on-disk bundle ID.
		if !isSelf,
		   let finalInfo = NSDictionary(
			contentsOf: movedAppPath.appendingPathComponent("Info.plist")
		   )?.mutableCopy() as? NSMutableDictionary {
			try _ensureOpenScheme(in: finalInfo, at: movedAppPath)
		}

		let handler = ZsignHandler(appUrl: movedAppPath, options: _options, cert: appCertificate, isSelfBundle: isSelf)
		try await handler.disinject()
		
		if
			_options.signingOption == .default,
			let cert = appCertificate
		{
			let certName = cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? String.localized("certificate")
			SigningLog.shared.info(String.localized("Signing with %@", arguments: certName))
			try await handler.sign()
		} else if _options.signingOption == .onlyModify {
			SigningLog.shared.info(String.localized("Modifying without signing"))
		} else {
			throw SigningFileHandlerError.missingCertifcate
		}
		
		if isSelf {
			_restoreBundledDylibs(in: movedAppPath)
			for name in ["FilePickerFix.dylib", "SandboxEscapeBlock.dylib"] {
				let root = movedAppPath.appendingPathComponent(name)
				let frameworks = movedAppPath.appendingPathComponent("Frameworks").appendingPathComponent(name)
				guard BundledDylib.isValidBundledDylib(at: root, named: name),
				      BundledDylib.isValidBundledDylib(at: frameworks, named: name),
				      (try? Data(contentsOf: root)) == (try? Data(contentsOf: frameworks)) else {
					throw SigningFileHandlerError.appNotFound
				}
			}
		}
		try await self.move()
		try await self.addToDatabase()
		
		if let error = handler.hadError {
			throw error
		}
	}
	
	func move() async throws {
		guard let movedAppPath = _movedAppPath else {
			throw SigningFileHandlerError.appNotFound
		}
		
		var destinationURL = try await _directory()
		
		try _fileManager.createDirectoryIfNeeded(at: destinationURL)
		
		destinationURL = destinationURL.appendingPathComponent(movedAppPath.lastPathComponent)
		
		try _fileManager.moveItem(at: movedAppPath, to: destinationURL)
		Logger.misc.info("[\(self._uuid)] Moved App to: \(destinationURL.path)")
		
		try? _fileManager.removeItem(at: _uniqueWorkDir)
	}
	
	func addToDatabase() async throws {
		let app = try await _directory()

		guard let appUrl = _fileManager.getPath(in: app, for: "app") else {
			return
		}

		signedApp = await withCheckedContinuation { (continuation: CheckedContinuation<Signed, Never>) in
			let bundle = Bundle(url: appUrl)

			Storage.shared.addSigned(
				uuid: _uuid,
				certificate: _options.signingOption != .default ? nil : appCertificate,
				appName: bundle?.name,
				appIdentifier: bundle?.bundleIdentifier,
				originalAppIdentifier: _originalBundleIdentifier,
				appVersion: bundle?.version,
				appIcon: bundle?.iconFileName,
				appDescription: _appDescription
			) { signed in
				AppOrigins.shared.copy(from: self._app.uuid, to: self._uuid)
				Logger.signing.info("[\(self._uuid)] Added to database (original ID: \(self._originalBundleIdentifier ?? "nil"), current ID: \(bundle?.bundleIdentifier ?? "nil"))")
				continuation.resume(returning: signed)
			}
		}

		_didAddToDatabase = true
	}
	
	private func _directory() async throws -> URL {
		// Documents/Feather/Signed/\(UUID)
		_fileManager.signed(_uuid)
	}
	
	func clean() async throws {
		try _fileManager.removeFileIfNeeded(at: _uniqueWorkDir)
		// A moved-but-unregistered bundle is unreachable from the library, so it would leak forever.
		if !_didAddToDatabase {
			try? _fileManager.removeFileIfNeeded(at: _fileManager.signed(_uuid))
		}
	}
}

extension SigningHandler {
	/// Declares AppOpener's unique scheme for the bundle ID
	/// currently in this Info.plist, preserving the app's own
	/// URL types and dropping stale wasmopen- schemes left by
	/// an earlier sign under a different ID (re-sign with a new
	/// PPQ/custom ID would otherwise accumulate them, and the
	/// old one would open this copy under the wrong identity).
	/// Parsed element-wise: the plist bridges to
	/// NSArray/NSDictionary, and a deep cast to
	/// [[String: Any]] failing must not wipe the app's own
	/// schemes by overwriting CFBundleURLTypes with only ours.
	private func _ensureOpenScheme(in infoDictionary: NSMutableDictionary, at app: URL) throws {
		guard let finalID = infoDictionary["CFBundleIdentifier"] as? String, !finalID.isEmpty else {
			SigningLog.shared.error("OPEN scheme not declared: Info.plist has no CFBundleIdentifier")
			return
		}
		let scheme = AppOpener.openScheme(for: finalID)
		var types: [Any] = []
		var declared = false
		var changed = false
		for entry in (infoDictionary["CFBundleURLTypes"] as? [Any]) ?? [] {
			guard let type = entry as? [String: Any] else {
				types.append(entry)
				continue
			}
			let schemes = ((type["CFBundleURLSchemes"] as? [Any]) ?? [])
				.compactMap { $0 as? String }
			let kept = schemes.filter {
				!$0.lowercased().hasPrefix("wasmopen-") || $0.lowercased() == scheme
			}
			if kept.contains(where: { $0.lowercased() == scheme }) { declared = true }
			if kept.count != schemes.count { changed = true }
			if kept.isEmpty { continue }
			if kept.count == schemes.count {
				types.append(entry)
			} else {
				var copy = type
				copy["CFBundleURLSchemes"] = kept
				types.append(copy)
			}
		}
		if !declared {
			types.append([
				"CFBundleTypeRole": "Editor",
				"CFBundleURLName": finalID,
				"CFBundleURLSchemes": [scheme],
			])
			changed = true
		}
		guard changed else { return }
		infoDictionary["CFBundleURLTypes"] = types
		try infoDictionary.write(to: app.appendingPathComponent("Info.plist"))
		SigningLog.shared.info("OPEN scheme \(scheme) declared for \(finalID)")
	}

	private func _mergeEntitlements(for app: URL) throws {
		guard
			_options.appEntitlementsFile == nil,
			let bundleId = _options.appIdentifier ?? _app.identifier, !bundleId.isEmpty,
			let entitlements = _baseEntitlements(),
			let teamId = _teamIdentifier(from: entitlements)
		else {
			return
		}

		let merged = NSMutableDictionary()
		for case let (key as String, value) in entitlements {
			merged[key] = key == "com.apple.developer.associated-domains" ? value : _replacingWildcards(in: value, with: bundleId)
		}

		let appGroups = Bundle(url: app)?.executableURL.map(MachOEntitlements.keychainAccessGroups(forExecutableAt:)) ?? []
		let rehomed = _uniqued(appGroups.compactMap { _rehomed($0, teamId: teamId, bundleId: bundleId) })
		if !rehomed.isEmpty {
			merged["keychain-access-groups"] = rehomed
		}

		try _useEntitlements(merged)

		SigningLog.shared.info(String.localized("Merged the app's entitlements"))
	}

	private func _replacingWildcards(in value: Any, with bundleId: String) -> Any {
		switch value {
		case let string as String: string.replacingOccurrences(of: "*", with: bundleId)
		case let array as [Any]: array.map { _replacingWildcards(in: $0, with: bundleId) }
		case let dictionary as [String: Any]: dictionary.mapValues { _replacingWildcards(in: $0, with: bundleId) }
		default: value
		}
	}

	private func _isolateKeychainGroups(for app: URL) async throws {
		guard
			let bundleId = _options.appIdentifier ?? _app.identifier, !bundleId.isEmpty,
			let entitlements = _baseEntitlements(),
			let teamId = _teamIdentifier(from: entitlements)
		else {
			return
		}

		var groups = entitlements["keychain-access-groups"] as? [String] ?? []
		if let executable = Bundle(url: app)?.executableURL {
			groups += MachOEntitlements.keychainAccessGroups(forExecutableAt: executable)
		}

		let isolated = _isolatedGroups(groups, teamId: teamId, bundleId: bundleId)
		guard !isolated.isEmpty else { return }

		entitlements["keychain-access-groups"] = isolated
		try _useEntitlements(entitlements)

		SigningLog.shared.info(String.localized("Isolating keychain to %@", arguments: isolated.joined(separator: ", ")))
	}

	private func _removeAppGroups() throws {
		let key = "com.apple.security.application-groups"
		guard let entitlements = _baseEntitlements(), entitlements[key] != nil else { return }

		entitlements.removeObject(forKey: key)
		try _useEntitlements(entitlements)

		SigningLog.shared.info(String.localized("Removed App Group entitlements"))
	}

	private func _useEntitlements(_ entitlements: NSDictionary) throws {
		let entitlementsURL = _uniqueWorkDir.appendingPathComponent("entitlements.plist")
		let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
		try data.write(to: entitlementsURL)
		_options.appEntitlementsFile = entitlementsURL
	}

	private func _baseEntitlements() -> NSMutableDictionary? {
		if let file = _options.appEntitlementsFile, let dict = NSMutableDictionary(contentsOf: file) {
			return dict
		}
		guard
			let cert = appCertificate,
			let entitlements = Storage.shared.getProvisionFileDecoded(for: cert)?.Entitlements
		else {
			return nil
		}
		return NSMutableDictionary(dictionary: entitlements.mapValues { $0.value })
	}

	private func _teamIdentifier(from entitlements: NSDictionary) -> String? {
		if
			let appId = entitlements["application-identifier"] as? String,
			let team = appId.split(separator: ".").first.map(String.init),
			_isTeamIdentifier(team)
		{
			return team
		}
		for group in entitlements["keychain-access-groups"] as? [String] ?? [] {
			if let team = group.split(separator: ".").first.map(String.init), _isTeamIdentifier(team) {
				return team
			}
		}
		return nil
	}

	// Give the app a unique default group ahead of the rest.
	private func _isolatedGroups(_ groups: [String], teamId: String, bundleId: String) -> [String] {
		_uniqued(["\(teamId).\(bundleId)"] + groups.compactMap { _rehomed($0, teamId: teamId, bundleId: bundleId) })
	}

	// Re-prefix with our team so the profile's wildcard authorizes it; Apple-managed groups (e.g. com.apple.token) are dropped since the cert can't claim them.
	private func _rehomed(_ group: String, teamId: String, bundleId: String) -> String? {
		let expanded = group.replacingOccurrences(of: "*", with: bundleId)
		guard
			let dot = expanded.firstIndex(of: "."),
			_isTeamIdentifier(String(expanded[..<dot]))
		else {
			return nil
		}
		let suffix = String(expanded[expanded.index(after: dot)...])
		return suffix.isEmpty ? nil : "\(teamId).\(suffix)"
	}

	private func _uniqued(_ groups: [String]) -> [String] {
		var seen = Set<String>()
		return groups.filter { seen.insert($0).inserted }
	}

	private func _isTeamIdentifier(_ value: String) -> Bool {
		value.count == 10 && value.allSatisfy { $0.isUppercase && $0.isLetter || $0.isNumber }
	}

	/// Every file name an icon declaration can resolve to: for
	/// each primary/alternate dict in both sections, its
	/// CFBundleIconFiles bases, its CFBundleIconName and the
	/// alternate's own key, expanded over the scale/device
	/// suffixes iOS appends. Known alternates and the WasmTeal
	/// preview are included even when an older incoming IPA
	/// does not declare them yet.
	private func _protectedIconFileNames(in infoDictionary: NSMutableDictionary) -> Set<String> {
		var bases: Set<String> = [
			"WasmTeal", "WasmDark", "WasmPeach", "WasmPastel", "WasmMint",
			"WasmAurora", "WasmSunset", "WasmOcean", "WasmRose", "WasmBubble", "WasmAquaLight", "WasmAquaDark",
			"WasmGlowDark", "WasmGlassLight", "WasmWaveLight", "WasmVioletLight", "WasmMintLight",
			"RyukSign", "RyukSignWhite", "RyukSignBlack", "RyukSignV2",
			"RyukSignClassic", "RyukSignOG", "Feather", "Wing",
			"Donor", "V0", "V1", "V1Mac", "V2Mac"
		]
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			guard let icons = infoDictionary[key] as? [String: Any] else { continue }
			var dicts: [[String: Any]] = []
			if let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
				dicts.append(primary)
			}
			if let alternates = icons["CFBundleAlternateIcons"] as? [String: Any] {
				for (name, value) in alternates {
					bases.insert(name)
					if let dict = value as? [String: Any] { dicts.append(dict) }
				}
			}
			for dict in dicts {
				if let name = dict["CFBundleIconName"] as? String { bases.insert(name) }
				for file in dict["CFBundleIconFiles"] as? [String] ?? [] {
					bases.insert((file as NSString).lastPathComponent)
				}
			}
		}
		var names: Set<String> = []
		for base in bases where !base.isEmpty {
			names.insert(base)
			let stem = base.hasSuffix(".png") ? String(base.dropLast(4)) : base
			for suffix in [".png", "@2x.png", "@3x.png", "~ipad.png", "@2x~ipad.png", "@3x~ipad.png"] {
				names.insert(stem + suffix)
			}
		}
		return names
	}

	/// Installed copy always reads WasmSign with the teal primary
	/// icon. Root cause of the icon-switch refusals (verified in
	/// the v6.0 IPA): every appiconset was single-size 1024 only,
	/// so actool emitted alternates as CFBundleIconName-only with
	/// no home-screen-size renditions, and the primary declared
	/// AppIcon60x60 while only the @2x file existed (@3x missing
	/// on @3x phones). LaunchServices then had no usable icon at
	/// the required size and LSIconAlertManager refused every
	/// change with POSIX 35. The sets now carry 60@2x/@3x and
	/// iPad slots (120/180px loose PNGs bundled at the app root
	/// for every name, Wing included), with the primary
	/// declaring the full file list. Alternate dicts the
	/// incoming IPA already declares are preserved verbatim —
	/// rebuilding them here stripped file lists/keys a newer
	/// build chose; only alternates missing from a section are
	/// synthesized (asset name, plus loose files when present).
	private func _forceWasmSignIdentity(_ infoDictionary: NSMutableDictionary, in app: URL) {
		infoDictionary["CFBundleName"] = "WasmSign"
		infoDictionary["CFBundleDisplayName"] = "WasmSign"

		let alternateNames = [
			"WasmDark", "WasmPeach", "WasmPastel", "WasmMint",
			"WasmAurora", "WasmSunset", "WasmOcean", "WasmRose", "WasmBubble", "WasmAquaLight", "WasmAquaDark",
			"WasmGlowDark", "WasmGlassLight", "WasmWaveLight", "WasmVioletLight", "WasmMintLight",
			"RyukSign", "RyukSignWhite", "RyukSignBlack", "RyukSignV2",
			"RyukSignClassic", "RyukSignOG", "Feather", "Wing",
			"Donor", "V0", "V1", "V1Mac", "V2Mac"
		]
		// CRITICAL: this runs in the OLD installed copy signing a
		// NEWER update. Replacing CFBundleAlternateIcons with only
		// the names this version knows strips every icon added in
		// the update (the recurring "new icons are blank/refused"
		// breakage) — that is exactly why Violet/Mint refused in
		// the installed v6.25, which v6.24's signer had stripped.
		// Each section therefore starts from its incoming dicts,
		// known or not, unioned across sections. But verbatim is
		// not enough either: actool emits name-only alternate
		// dicts (CFBundleIconName, no CFBundleIconFiles) backed by
		// a single-size 1024 Assets.car rendition, and after
		// self-signing LaunchServices on current iOS refuses
		// those. Every alternate is therefore normalized below
		// to also declare its loose @2x/@3x files, which ship at
		// the bundle root for exactly this.
		// Materialize the primary renditions actool/resource-copy
		// drops (AppIcon60x60@3x and the 83.5 iPad file never
		// reach the bundle): a primary declaring AppIcon60x60
		// with no @3x file on an @3x phone poisons the icon set.
		for (source, destination) in [
			("AppIcon@2x.png", "AppIcon60x60@2x.png"),
			("AppIcon@3x.png", "AppIcon60x60@3x.png"),
			("WasmTeal@2x.png", "AppIcon60x60@2x.png"),
			("WasmTeal@3x.png", "AppIcon60x60@3x.png")
		] {
			let destinationURL = app.appendingPathComponent(destination)
			let sourceURL = app.appendingPathComponent(source)
			if !_fileManager.fileExists(atPath: destinationURL.path),
			   _fileManager.fileExists(atPath: sourceURL.path) {
				try? _fileManager.copyItem(at: sourceURL, to: destinationURL)
			}
		}
		let ipadProIcon = app.appendingPathComponent("AppIcon83.5x83.5@2x~ipad.png")
		if !_fileManager.fileExists(atPath: ipadProIcon.path),
		   let primary = UIImage(contentsOfFile: app.appendingPathComponent("AppIcon@3x.png").path) {
			try? primary.resize(167, 167).pngData()?.write(to: ipadProIcon)
		}
		var declaredBySection: [String: [String: Any]] = [:]
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			declaredBySection[key] = ((infoDictionary[key] as? [String: Any])?["CFBundleAlternateIcons"]
				as? [String: Any]) ?? [:]
		}
		func synthesized(_ name: String) -> [String: Any] {
			// Only declare loose files that actually exist in
			// the bundle; a dangling CFBundleIconFiles entry
			// makes LaunchServices refuse the whole set.
			let hasFile = ["@3x.png", "@2x.png", ".png"].contains {
				FileManager.default.fileExists(atPath: app.appendingPathComponent(name + $0).path)
			}
			return hasFile
				? ["CFBundleIconFiles": [name], "CFBundleIconName": name]
				: ["CFBundleIconName": name]
		}
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			var alternates = declaredBySection[key] ?? [:]
			let otherKey = key == "CFBundleIcons" ? "CFBundleIcons~ipad" : "CFBundleIcons"
			for name in alternateNames where !(alternates[name] is [String: Any]) {
				if let declared = declaredBySection[otherKey]?[name] as? [String: Any] {
					alternates[name] = declared
				} else {
					alternates[name] = synthesized(name)
				}
			}
			// A declared name newer than this build, present in
			// only one section, is copied verbatim too — never
			// dropped from the other section.
			for (name, declared) in declaredBySection[otherKey] ?? [:]
			where alternates[name] == nil {
				alternates[name] = declared
			}
			// Normalize EVERY alternate dict (incoming, copied or
			// synthesized): correct asset name, plus the loose
			// file list whenever both phone scales ship. Extra
			// keys a newer build chose are preserved.
			for (name, value) in alternates {
				var dict = (value as? [String: Any]) ?? [:]
				dict["CFBundleIconName"] = name
				let hasLoosePair = ["@2x.png", "@3x.png"].allSatisfy {
					_fileManager.fileExists(atPath: app.appendingPathComponent(name + $0).path)
				}
				if hasLoosePair {
					dict["CFBundleIconFiles"] = [name]
				}
				alternates[name] = dict
			}
			var icons = (infoDictionary[key] as? [String: Any]) ?? [:]
			// Declare only primary files that actually ship (the
			// v6.24 IPA has no AppIcon83.5x83.5 file, so declaring
			// it was a dangling entry).
			let primaryCandidates = key == "CFBundleIcons~ipad"
				? ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"]
				: ["AppIcon60x60"]
			let primaryFiles = primaryCandidates.filter { base in
				["@3x.png", "@2x.png", "@2x~ipad.png", ".png"].contains {
					FileManager.default.fileExists(
						atPath: app.appendingPathComponent(base + $0).path)
				}
			}
			icons["CFBundlePrimaryIcon"] = [
				"CFBundleIconFiles": primaryFiles.isEmpty ? ["AppIcon60x60"] : primaryFiles,
				"CFBundleIconName": "AppIcon"
			]
			icons["CFBundleAlternateIcons"] = alternates
			infoDictionary[key] = icons
		}

		// Stale blank replacement icons from an older signing.
		for file in ["FRIcon60x60@2x.png", "FRIcon60x60@3x.png",
		             "FRIcon76x76@2x~ipad.png", "FRIcon83.5x83.5@2x~ipad.png"] {
			try? _fileManager.removeItem(at: app.appendingPathComponent(file))
		}
	}

	private func _modifyDict(using infoDictionary: NSMutableDictionary, with options: Options, to app: URL) async throws {
		if options.infoPlistChangeCount > 0 {
			SigningLog.shared.info(String.localized("Applying custom Info.plist changes"))
		}

		InfoPlistPlan.apply(options, to: infoDictionary)

		try infoDictionary.write(to: app.appendingPathComponent("Info.plist"))
	}
	
	private func _modifyDict(using infoDictionary: NSMutableDictionary, for image: UIImage, to app: URL) async throws {
		let imageSizes = [
			(width: 120, height: 120, name: "FRIcon60x60@2x.png"),
			(width: 180, height: 180, name: "FRIcon60x60@3x.png"),
			(width: 152, height: 152, name: "FRIcon76x76@2x~ipad.png"),
			(width: 167, height: 167, name: "FRIcon83.5x83.5@2x~ipad.png")
		]
		
		for imageSize in imageSizes {
			let resizedImage = image.resize(imageSize.width, imageSize.height)
			let imageData = resizedImage.pngData()
			let fileURL = app.appendingPathComponent(imageSize.name)
			
			try imageData?.write(to: fileURL)
		}
		
		let cfBundleIcons: [String: Any] = [
			"CFBundlePrimaryIcon": [
				"CFBundleIconFiles": ["FRIcon60x60"],
				"CFBundleIconName": "FRIcon"
			]
		]
		
		let cfBundleIconsIpad: [String: Any] = [
			"CFBundlePrimaryIcon": [
				"CFBundleIconFiles": ["FRIcon60x60", "FRIcon76x76", "FRIcon83.5x83.5"],
				"CFBundleIconName": "FRIcon"
			]
		]
		
		infoDictionary["CFBundleIcons"] = cfBundleIcons
		infoDictionary["CFBundleIcons~ipad"] = cfBundleIconsIpad
		
		try infoDictionary.write(to: app.appendingPathComponent("Info.plist"))
	}
	
	private func _modifyLocalesForName(_ name: String, for app: URL) async throws {
		let localizationBundles = try _fileManager
			.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "lproj" }
		
		localizationBundles.forEach { bundleURL in
			let plistURL = bundleURL.appendingPathComponent("InfoPlist.strings")
			
			guard
				_fileManager.fileExists(atPath: plistURL.path),
				let dictionary = NSMutableDictionary(contentsOf: plistURL)
			else {
				return
			}
			
			dictionary["CFBundleDisplayName"] = name
			dictionary.write(toFile: plistURL.path, atomically: true)
		}
	}
	
	private func _modifyPluginIdentifiers(
		old oldIdentifier: String,
		new newIdentifier: String,
		for app: URL
	) async throws {
		let pluginBundles = _enumerateFiles(at: app) {
			$0.hasSuffix(".app") || $0.hasSuffix(".appex")
		}
		
		for bundleURL in pluginBundles {
			let infoPlistURL = bundleURL.appendingPathComponent("Info.plist")
			
			guard let infoDict = NSDictionary(contentsOf: infoPlistURL)?.mutableCopy() as? NSMutableDictionary else {
				continue
			}
			
			var didChange = false
			
			// CFBundleIdentifier
			if let oldValue = infoDict["CFBundleIdentifier"] as? String {
				let newValue = oldValue.replacingOccurrences(of: oldIdentifier, with: newIdentifier)
				if oldValue != newValue {
					infoDict["CFBundleIdentifier"] = newValue
					didChange = true
				}
			}
			
			// WKCompanionAppBundleIdentifier
			if let oldValue = infoDict["WKCompanionAppBundleIdentifier"] as? String {
				let newValue = oldValue.replacingOccurrences(of: oldIdentifier, with: newIdentifier)
				if oldValue != newValue {
					infoDict["WKCompanionAppBundleIdentifier"] = newValue
					didChange = true
				}
			}
			
			if let extensionDict = (infoDict["NSExtension"] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary {
				// NSExtension → NSExtensionAttributes → WKAppBundleIdentifier
				if
					let attributes = extensionDict["NSExtensionAttributes"] as? NSMutableDictionary,
					let oldValue = attributes["WKAppBundleIdentifier"] as? String
				{
					let newValue = oldValue.replacingOccurrences(of: oldIdentifier, with: newIdentifier)
					if oldValue != newValue {
						attributes["WKAppBundleIdentifier"] = newValue
						didChange = true
					}
				}

				// NSExtension → NSExtensionFileProviderDocumentGroup
				if
					let oldValue = extensionDict["NSExtensionFileProviderDocumentGroup"] as? String
				{
					let newValue = oldValue.replacingOccurrences(of: oldIdentifier, with: newIdentifier)
					if oldValue != newValue {
						extensionDict["NSExtensionFileProviderDocumentGroup"] = newValue
						didChange = true
					}
				}

                infoDict["NSExtension"] = extensionDict
			}
			
			if didChange {
				infoDict.write(to: infoPlistURL, atomically: true)
			}
		}
	}
	
	private func _removePresetFiles(for app: URL) async throws {
		var files = [
			"_CodeSignature", // Fallback for some reason the locate doesnt work
			"embedded.mobileprovision", // Remove this because zsign doesn't replace it
			"com.apple.WatchPlaceholder", // Useless
			"SignedByEsign" // Useless
		].map {
			app.appendingPathComponent($0)
		}
		
		await files += try _locateCodeSignatureDirectories(for: app)
		
		for file in files {
			try _fileManager.removeFileIfNeeded(at: file)
		}
	}
	
	// horrible edge-case
	private func _removeWatchIfNeeded(for app: URL) async throws {
		let watchDir = app.appendingPathComponent("Watch")
		guard _fileManager.fileExists(atPath: watchDir.path) else { return }
		
		let contents = try _fileManager.contentsOfDirectory(at: watchDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
		
		for app in contents where app.pathExtension == "app" {
			let infoPlist = app.appendingPathComponent("Info.plist")
			if !_fileManager.fileExists(atPath: infoPlist.path) {
				try? _fileManager.removeItem(at: app)
			}
		}
	}
	
	private func _removeFiles(for app: URL, from appendingComponent: [String]) async throws {
		let filesToRemove = appendingComponent.map {
			app.appendingPathComponent($0)
		}
		
		for url in filesToRemove {
			try _fileManager.removeFileIfNeeded(at: url)
		}
	}
	
	private func _inject(for app: URL, with options: Options, isSelf: Bool) async throws {
		let handler = TweakHandler(app: app, options: options, isSelfBundle: isSelf)
		try await handler.getInputFiles()
	}

	/// A WasmSign copy signed by an older build may arrive here with
	/// its bundled fixes already stripped from the root (the old
	/// tweak pass deleted/relocated them). Put back any that the
	/// running app still has, in both places the build embeds them,
	/// so the newly signed copy can find them again. The source
	/// falls back to the embedded byte-identical copy, so this
	/// works even when the running bundle lost both of its own.
	private func _restoreBundledDylibs(in app: URL) {
		for name in ["FilePickerFix.dylib", "SandboxEscapeBlock.dylib"] {
			guard let source = BundledDylib.url(named: name) else {
				SigningLog.shared.error("Could not restore bundled \(name): no valid copy available")
				continue
			}
			for directory in [app, app.appendingPathComponent("Frameworks")] {
				let destination = directory.appendingPathComponent(name)
				// Keep only a copy that passes the full identity
				// check for THIS dylib (it may be newer during a
				// self-update). Missing, empty, truncated,
				// garbage-with-a-Mach-O-magic, or wrong-dylib
				// copies are replaced — a magic sniff kept all
				// of those and the signed copy then failed or
				// injected junk.
				guard !BundledDylib.isValidBundledDylib(at: destination, named: name) else { continue }
				do {
					try _fileManager.createDirectoryIfNeeded(at: directory)
					try? _fileManager.removeItem(at: destination)
					try _fileManager.copyItem(at: source, to: destination)
					guard BundledDylib.isValidBundledDylib(at: destination, named: name) else {
						SigningLog.shared.error("Restored bundled \(name) failed validation in \(directory.lastPathComponent)")
						continue
					}
					SigningLog.shared.info("Restored bundled \(name) to \(directory.lastPathComponent == "Frameworks" ? "Frameworks/" : "bundle root")")
				} catch {
					SigningLog.shared.error("Could not restore bundled \(name): \(error.localizedDescription)")
				}
			}
		}
	}
	
	private func _locateMachosAndChangeToSDK26(for app: URL) async throws {
		if let url = Bundle(url: app)?.executableURL {
			LCPatchMachOForSDK26(app.appendingPathComponent(url.relativePath).relativePath)
		}
	}

	private func _locateMachosAndChangeForIPhoneDuo(for app: URL) async throws {
		if let url = Bundle(url: app)?.executableURL {
			SigningLog.shared.info(LCPatchMachOForIPhoneDuo(app.appendingPathComponent(url.relativePath).relativePath))
		}
	}
	
	private func _locateCodeSignatureDirectories(for app: URL) async throws -> [URL] {
		_enumerateFiles(at: app) { $0.hasSuffix("_CodeSignature") }
	}
	
	private func _locateMachosAndFixupArm64eSlice(for app: URL) async throws {
		let machoFiles = _enumerateFiles(at: app) {
			$0.hasSuffix(".dylib") || $0.hasSuffix(".framework")
		}
		
		for fileURL in machoFiles {
			switch fileURL.pathExtension {
			case "dylib":
				LCPatchMachOFixupARM64eSlice(fileURL.path)
			case "framework":
				if
					let bundle = Bundle(url: fileURL),
					let execURL = bundle.executableURL
				{
					LCPatchMachOFixupARM64eSlice(execURL.path)
				}
			default:
				continue
			}
		}
	}
	
	private func _enumerateFiles(at base: URL, where predicate: (String) -> Bool) -> [URL] {
		guard let fileEnum = _fileManager.enumerator(atPath: base.path) else {
			return []
		}
		
		var results: [URL] = []
		
		while let file = fileEnum.nextObject() as? String {
			if predicate(file) {
				results.append(base.appendingPathComponent(file))
			}
		}
		
		return results
	}
}

enum SigningFileHandlerError: Error, LocalizedError {
	case appNotFound
	case infoPlistNotFound
	case missingCertifcate
	case disinjectFailed
	case signFailed
	
	var errorDescription: String? {
		switch self {
		case .appNotFound: .localized("Unable to locate bundle path.")
		case .infoPlistNotFound: .localized("Unable to locate info.plist path.")
		case .missingCertifcate: .localized("No certificate was specified.")
		case .disinjectFailed: .localized("Removing mach-O load paths failed.")
		case .signFailed: .localized("Signing failed.")
		}
	}
}
