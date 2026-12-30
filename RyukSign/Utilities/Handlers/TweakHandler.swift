//
//  DylibHandler.swift
//  feather
//
//  Created by samara on 8/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//

import Foundation
import Zsign
import OSLog

class TweakHandler {
	private let _fileManager = FileManager.default

	private let _app: URL
	private var _options: Options
	/// Signing WasmSign itself: the bundled fixes in the bundle root /
	/// Frameworks are our resources, not injected tweaks. The removal
	/// pass below used to delete (fix off) or relocate to Frameworks/
	/// (fix on) that root copy, so the installed app could no longer
	/// find FilePickerFix.dylib at all ("Missing file" on every sign).
	/// For self, leave both copies exactly where the build put them.
	private let _isSelfBundle: Bool
	/// Legacy injection files + ellekit when needed.
	private var _urls: [URL]
	/// Placed this sign, so same-named tweaks get numbered instead of replaced
	private var _placedNames: Set<String> = []

	private enum _Replace {
		case keep, sameName
		/// Also clears numbered copies, only safe for files we ship
		case bundled
	}

	private var _tweakReplace: _Replace { _options.replaceExistingTweaks ? .sameName : .keep }

	init(
		app: URL,
		options: Options = OptionsManager.shared.options,
		isSelfBundle: Bool = false
	) {
		self._app = app
		self._options = options
		self._isSelfBundle = isSelfBundle
		self._urls = options.injectionFiles
	}

	/// Enabled tweak specs for this sign.
	private var _enabledSpecs: [TweakInjectionSpec] {
		(_options.tweakInjections ?? []).filter { $0.enabled }
	}

	private var _hasAnyInjection: Bool {
		!_options.injectionFiles.isEmpty || !_enabledSpecs.isEmpty
	}

	/// Bundled dylibs live in the bundle root and Frameworks/; a copy
	/// signed by an older build may only have one of them left, and
	/// Bundle.main.url(forResource:) never looks in Frameworks/.
	private func _bundledDylib(named name: String) throws -> URL {
		guard let url = BundledDylib.url(named: name) else {
			// The user explicitly turned this on: failing the sign is
			// honest, silently signing without the fix is not. Log
			// where we looked so the next report is conclusive.
			let checked = BundledDylib.candidateURLs(named: name)
				.map(\.path).joined(separator: ", ")
			SigningLog.shared.error("Missing bundled \(name); bundle: \(Bundle.main.bundleURL.path); checked: \(checked)")
			throw TweakHandlerError.missingFile(name)
		}
		return url
	}

	/// Bundled document picker fix
	private var _filePickerFixURL: URL? {
		get throws {
			guard _options.fixFilePicker else { return nil }
			return try _bundledDylib(named: "FilePickerFix.dylib")
		}
	}

	/// Guard against bad_query, worse_query and hotd0g
	private var _sandboxEscapeBlockURL: URL? {
		get throws {
			guard _options.blockSandboxEscape else { return nil }
			return try _bundledDylib(named: "SandboxEscapeBlock.dylib")
		}
	}

	private func _stage(_ bundled: URL, in directory: URL) throws -> URL {
		let staged = directory.appendingPathComponent(bundled.lastPathComponent)
		try _fileManager.copyItem(at: bundled, to: staged)
		return staged
	}

	/// `Frameworks/` can be absent from apps, so the parent has to exist before the move.
	private func _place(_ url: URL, at destination: URL) throws {
		try _fileManager.createDirectoryIfNeeded(at: destination.deletingLastPathComponent())
		// The move silently drops a same-named file.
		if _fileManager.fileExists(atPath: destination.path) {
			SigningLog.shared.error(String.localized("Kept the existing %@ — another tweak ships a file with that name", arguments: destination.lastPathComponent))
		}
		try _fileManager.moveFileIfNeeded(from: url, to: destination)
	}

	/// Suffixes `-2`, `-3`… so two tweaks can ship the same dylib name.
	private func _uniqueDylibDestination(_ destination: URL) -> URL {
		guard _fileManager.fileExists(atPath: destination.path) else { return destination }

		let directory = destination.deletingLastPathComponent()
		let base = destination.deletingPathExtension().lastPathComponent
		let ext = destination.pathExtension

		var index = 2
		var candidate = destination
		repeat {
			candidate = directory.appendingPathComponent("\(base)-\(index).\(ext)")
			index += 1
		} while _fileManager.fileExists(atPath: candidate.path)

		SigningLog.shared.info(String.localized("Renamed %1$@ to %2$@ — that name was already taken", arguments: destination.lastPathComponent, candidate.lastPathComponent))
		return candidate
	}

	private func _checkEllekit() async throws {
		let frameworksPath = _app.appendingPathComponent("Frameworks").appendingPathComponent("CydiaSubstrate.framework")

		func addEllekit() async throws {
			if let ellekitURL = Bundle.main.url(forResource: "ellekit", withExtension: "deb") {
				self._urls.insert(ellekitURL, at: 0)
			} else {
				Logger.misc.info("ellekit.deb not found in the app bundle")
			}

			try _fileManager.createDirectoryIfNeeded(at: _app.appendingPathComponent("Frameworks"))
		}
		// we should check if CydiaSubstrate.framework exists, if it doesn't
		// just add ellekit
		// experiment_replaceSubstrateWithEllekit:
		// 	for this version, we need to replace CydiaSubstrate.framework with
		//	our own version containing ElleKit
		// other:
		// 	just return if it exists, should work fine
		if _fileManager.fileExists(atPath: frameworksPath.path) {
			if _options.experiment_replaceSubstrateWithEllekit {
				SigningLog.shared.info(String.localized("Replacing Substrate with ElleKit"))
				try _fileManager.removeFileIfNeeded(at: frameworksPath)
				try await addEllekit()
			} else {
				return
			}
		} else {
			guard _hasAnyInjection else { return }
			try await addEllekit()
		}
	}

	public func getInputFiles() async throws {
		// Signing WasmSign itself (self-update): never inject,
		// never remove, never require a bundled dylib. The global
		// signing options (Fix File Picker, user tweaks, ellekit)
		// are for other apps; applying them here is what stripped
		// the bundled copies and then failed every later sign
		// with "Missing file: FilePickerFix.dylib".
		// SigningHandler._restoreBundledDylibs puts back any
		// bundled copy an older build already stripped.
		guard !_isSelfBundle else { return }

		Logger.misc.info("Attempting to inject")

		let filePickerFix = try _filePickerFixURL
		let sandboxEscapeBlock = try _sandboxEscapeBlockURL

		if _hasAnyInjection || filePickerFix != nil || sandboxEscapeBlock != nil
			|| _options.experiment_replaceSubstrateWithEllekit {
			SigningLog.shared.info(String.localized("Injecting tweaks"))
		}

		// Turning a bundled fix off must actually remove the copy an
		// earlier sign injected, otherwise it keeps running forever.
		// A same-named tweak the user injects themselves is re-added
		// by the legacy/spec jobs below, after this cleanup.
		if filePickerFix == nil {
			_ = InjectedDylibs(app: _app).remove(named: "FilePickerFix.dylib", numbered: true)
		}
		if sandboxEscapeBlock == nil {
			_ = InjectedDylibs(app: _app).remove(named: "SandboxEscapeBlock.dylib", numbered: true)
		}

		try await _checkEllekit()

		let baseTmpDir = _fileManager.uniqueTemporaryDirectory("FeatherTweak")
		try _fileManager.createDirectoryIfNeeded(at: baseTmpDir)

		if let filePickerFix {
			// Bundled dylibs always land in Frameworks/ under a fixed
			// @executable_path load command (matching their install
			// name). The user's inject path/folder settings are for
			// their own tweaks: @rpath + root, for example, placed
			// this file where its load command could never find it.
			let names = try await _runJob(
				urls: [try _stage(filePickerFix, in: baseTmpDir)],
				baseTmpDir: baseTmpDir,
				path: .executable_path,
				folder: .frameworks,
				replace: .bundled
			)
			_injectIntoTargets(
				dylibNames: names,
				targeting: _options.injectIntoExtensions ? .all : .mainOnly,
				path: .executable_path,
				folder: .frameworks
			)
			SigningLog.shared.info(String.localized("Injected %@", arguments: filePickerFix.lastPathComponent), category: "inject")
		}

		// Legacy job: injectionFiles + ellekit, extensions only when injectIntoExtensions.
		if !_urls.isEmpty {
			let names = try await _runJob(
				urls: _urls,
				baseTmpDir: baseTmpDir,
				path: _options.injectPath,
				folder: _options.injectFolder,
				replace: _tweakReplace
			)
			_injectIntoTargets(
				dylibNames: names,
				targeting: _options.injectIntoExtensions ? .all : .mainOnly,
				path: _options.injectPath,
				folder: _options.injectFolder
			)
			for name in names {
				SigningLog.shared.info(String.localized("Injected %@", arguments: name), category: "inject")
			}
		}

		// Extensions run their own code, so the guard goes into every executable.
		if let sandboxEscapeBlock {
			let names = try await _runJob(
				urls: [try _stage(sandboxEscapeBlock, in: baseTmpDir)],
				baseTmpDir: baseTmpDir,
				path: .executable_path,
				folder: .frameworks,
				replace: .bundled
			)
			_injectIntoTargets(dylibNames: names, targeting: .all, path: .executable_path, folder: .frameworks)
			SigningLog.shared.info(String.localized("Injected the sandbox escape guard"), category: "inject")
		}

		// Managed specs: each file carries its own config + targeting, processed
		// independently so one bad file doesn't abort the sign.
		for spec in _enabledSpecs {
			for file in spec.files where file.enabled {
				do {
					try await _processSpecFile(file, spec: spec, baseTmpDir: baseTmpDir)
				} catch {
					SigningLog.shared.error(String.localized("Failed to inject %@", arguments: file.fileName), category: "inject")
					SigningLog.shared.info(">>> \(error.localizedDescription)", category: "inject")
				}
			}
		}
	}

	/// Stages one tweak file, then places (.appex) or injects it.
	private func _processSpecFile(_ file: TweakInjectionFile, spec: TweakInjectionSpec, baseTmpDir: URL) async throws {
		let path = file.config.resolvedPath(global: _options.injectPath)
		let folder = file.config.resolvedFolder(global: _options.injectFolder)

		// Copy into temp first so the persistent library file isn't moved away.
		let staged = baseTmpDir.appendingPathComponent(UUID().uuidString)
		try _fileManager.createDirectoryIfNeeded(at: staged)
		let stagedFile = staged.appendingPathComponent(file.fileURL.lastPathComponent)
		try _fileManager.copyItem(at: file.fileURL, to: stagedFile)

		// App extensions are placed in PlugIns/ and signed with the app, not injected.
		if file.fileType == .appex || stagedFile.pathExtension.lowercased() == "appex" {
			try _handleAppex(at: stagedFile)
			SigningLog.shared.info(String.localized("Placed extension %@", arguments: file.fileName), category: "inject")
			return
		}

		let names = try await _runJob(urls: [stagedFile], baseTmpDir: baseTmpDir, path: path, folder: folder, replace: _tweakReplace)
		_injectIntoTargets(dylibNames: names, targeting: file.config.targeting, path: path, folder: folder)
		SigningLog.shared.info(String.localized("Injected %@", arguments: file.fileName), category: "inject")
	}

	// MARK: - App extensions (.appex)

	/// Drops an appex into PlugIns/ and rewrites its bundle id under the host app id so iOS
	/// accepts it and zsign signs it with the bundle (same path as an in-IPA appex).
	private func _handleAppex(at url: URL) throws {
		let pluginsDir = _app.appendingPathComponent("PlugIns")
		try _fileManager.createDirectoryIfNeeded(at: pluginsDir)

		var destination = pluginsDir.appendingPathComponent(url.lastPathComponent)
		// Avoid clobbering an extension the app already ships with that exact name.
		if _fileManager.fileExists(atPath: destination.path) {
			let base = url.deletingPathExtension().lastPathComponent
			destination = pluginsDir.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(6)).appex")
		}
		try _fileManager.moveFileIfNeeded(from: url, to: destination)
		_rewriteAppexBundleId(at: destination)
	}

	/// Sets the appex `CFBundleIdentifier` to `<hostId>.<suffix>` (required parent/child);
	/// host id is the app's final Info.plist id, already written by `SigningHandler`.
	private func _rewriteAppexBundleId(at appex: URL) {
		let infoURL = appex.appendingPathComponent("Info.plist")
		guard
			let info = NSDictionary(contentsOf: infoURL)?.mutableCopy() as? NSMutableDictionary
		else { return }

		let hostId = _options.appIdentifier
			?? (NSDictionary(contentsOf: _app.appendingPathComponent("Info.plist"))?["CFBundleIdentifier"] as? String)
		guard let hostId, !hostId.isEmpty else { return }

		let rawSuffix = appex.deletingPathExtension().lastPathComponent
		let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-")
		var suffix = String(rawSuffix.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
		while suffix.contains("--") { suffix = suffix.replacingOccurrences(of: "--", with: "-") }
		suffix = suffix.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
		if suffix.isEmpty { suffix = "extension" }

		info["CFBundleIdentifier"] = "\(hostId).\(suffix)"
		info.write(to: infoURL, atomically: true)
		Logger.misc.info("Placed app extension \(appex.lastPathComponent) as \(hostId).\(suffix)")
	}

	// MARK: - Job pipeline

	/// Injects each input (dylib/deb) into the MAIN binary; returns injected dylib names for targeting.
	private func _runJob(
		urls: [URL],
		baseTmpDir: URL,
		path: Options.InjectPath,
		folder: Options.InjectFolder,
		replace: _Replace
	) async throws -> [String] {
		var collected: [String] = []
		var directoriesToCheck: [URL] = []

		for url in urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				if let name = try await _handleDylib(at: url, path: path, folder: folder, replace: replace) {
					collected.append(name)
				}
			case "deb":
				directoriesToCheck.append(contentsOf: try await _handleDeb(at: url, baseTmpDir: baseTmpDir))
			case "framework":
				// Drop into Frameworks/, add load command; return load name for targeting.
				let destinationURL = _app.appendingPathComponent("Frameworks").appendingPathComponent(url.lastPathComponent)
				try _place(url, at: destinationURL)
				try await _handleDylib(framework: destinationURL)
				if let fexe = Bundle(url: destinationURL)?.executableURL?.lastPathComponent {
					collected.append("\(destinationURL.lastPathComponent)/\(fexe)")
				}
			case "bundle":
				// Resource bundle — copy into the app root, nothing to inject.
				let destinationURL = _app.appendingPathComponent(url.lastPathComponent)
				try _fileManager.moveFileIfNeeded(from: url, to: destinationURL)
			default:
				Logger.misc.warning("Unsupported file type: \(url.lastPathComponent), skipping.")
			}
		}

		if !directoriesToCheck.isEmpty {
			let toInject = try await _collectFromDirectories(directoriesToCheck)
			if !toInject.isEmpty {
				collected.append(contentsOf: try await _handleExtractedContents(at: toInject, path: path, folder: folder, replace: replace))
			}
		}

		return collected
	}

	// MARK: - Inject (main binary)

	// Inject imported dylib into the main binary; returns injected name.
	@discardableResult
	private func _handleDylib(
		at url: URL,
		path: Options.InjectPath,
		folder: Options.InjectFolder,
		replace: _Replace
	) async throws -> String? {
		var destinationURL = _app
		var injectFolder = folder

		// check for "/Frameworks/", then append the destinationUrl
		if folder == .frameworks {
			destinationURL = destinationURL.appendingPathComponent("Frameworks")
		}

		// We check for "@rpath" and "/Frameworks/", if they're both enabled force
		// the inject folder to be root "/" instead, as the @rpath is already in
		// frameworks
		if path == .rpath && folder == .frameworks {
			injectFolder = .root
		}

		let name = url.lastPathComponent
		if replace != .keep, !_placedNames.contains(name), InjectedDylibs(app: _app).remove(named: name, numbered: replace == .bundled) {
			SigningLog.shared.info(String.localized("Replaced the existing %@", arguments: name), category: "inject")
		}
		destinationURL = _uniqueDylibDestination(destinationURL.appendingPathComponent(name))
		_placedNames.insert(destinationURL.lastPathComponent)

		try _place(url, at: destinationURL)

		guard let appexe = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile(_app.lastPathComponent)
		}

		// change paths because some tweaks hardlink, which is not ideal.
		_ = Zsign.changeDylibPath(
			appExecutable: destinationURL.path,
			for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		let loadPath = "\(path.rawValue)\(injectFolder.rawValue)\(destinationURL.lastPathComponent)"
		_ = Zsign.injectDyLib(
			appExecutable: appexe.path,
			with: loadPath
		)
		// injectDyLib can fail (no header room, duplicate, unreadable
		// Mach-O) and used to be ignored, so the sign reported success
		// with the dylib sitting in the bundle but never loaded.
		// The load command list is the ground truth.
		guard Zsign.listDylibs(appExecutable: appexe.path).contains(loadPath) else {
			throw TweakHandlerError.injectionFailed(destinationURL.lastPathComponent)
		}

		return destinationURL.lastPathComponent
	}

	// Inject imported framework dir (main binary only).
	private func _handleDylib(framework: URL) async throws {
		guard
			let fexe = Bundle(url: framework)?.executableURL,
			let appexe = Bundle(url: _app)?.executableURL
		else {
			return
		}

		_ = Zsign.changeDylibPath(
			appExecutable: fexe.path,
			for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		let loadPath = "@executable_path/Frameworks/\(framework.lastPathComponent)/\(fexe.lastPathComponent)"
		_ = Zsign.injectDyLib(
			appExecutable: appexe.path,
			with: loadPath
		)
		guard Zsign.listDylibs(appExecutable: appexe.path).contains(loadPath) else {
			throw TweakHandlerError.injectionFailed(framework.lastPathComponent)
		}
	}

	// Handle extracted deb contents (dylibs, frameworks, bundles). Returns injected dylib names.
	private func _handleExtractedContents(
		at urls: [URL],
		path: Options.InjectPath,
		folder: Options.InjectFolder,
		replace: _Replace
	) async throws -> [String] {
		var collected: [String] = []
		for url in urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				if let name = try await _handleDylib(at: url, path: path, folder: folder, replace: replace) {
					collected.append(name)
				}
			case "framework":
				let destinationURL = _app.appendingPathComponent("Frameworks").appendingPathComponent(url.lastPathComponent)
				try _place(url, at: destinationURL)
				try await _handleDylib(framework: destinationURL)
			case "bundle":
				let destinationURL = _app.appendingPathComponent(url.lastPathComponent)
				try _fileManager.moveFileIfNeeded(from: url, to: destinationURL)
			default:
				Logger.misc.warning("Unsupported file type: \(url.lastPathComponent), skipping.")
			}
		}
		return collected
	}

	// MARK: - deb extraction

	private func _handleDeb(at url: URL, baseTmpDir: URL) async throws -> [URL] {
		try await DebArchive.extractData(from: url, into: baseTmpDir.appendingPathComponent(UUID().uuidString))
	}

	// Read extracted deb directories, locate all necessary contents to copy over to the .app
	private func _collectFromDirectories(_ urls: [URL]) async throws -> [URL] {
		enum DirectoryType: String {
			case frameworks = "Frameworks"
			case dynamicLibraries = "MobileSubstrate/DynamicLibraries"
			case applicationSupport = "Application Support"
		}

		let directoryPaths: [DirectoryType: [String]] = [
			.frameworks: ["Library/Frameworks/", "var/jb/Library/Frameworks/"],
			.dynamicLibraries: ["Library/MobileSubstrate/DynamicLibraries/", "var/jb/Library/MobileSubstrate/DynamicLibraries/"],
			.applicationSupport: ["Library/Application Support/", "var/jb/Library/Application Support/"]
		]

		var result: [URL] = []

		for baseURL in urls {
			for (directoryType, paths) in directoryPaths {
				for path in paths {
					let directoryURL = baseURL.appendingPathComponent(path)

					guard _fileManager.fileExists(atPath: directoryURL.path) else {
						Logger.misc.warning("Directory does not exist: \(directoryURL.path). Skipping.")
						continue
					}

					switch directoryType {
					case .dynamicLibraries:
						result.append(contentsOf: try await _locateDylibFiles(in: directoryURL))
					case .frameworks:
						result.append(contentsOf: try await _locateFrameworkDirectories(in: directoryURL))
					case .applicationSupport:
						result.append(contentsOf: try await _searchForBundles(in: directoryURL))
					}
				}
			}
		}

		return result
	}

	// MARK: - Extension targeting

	// Discovers all .appex bundles in the app's PlugIns and Extensions directories
	private func _discoverAppExtensions() -> [URL] {
		AppExtensionEnumerator.appexBundles(in: _app)
	}

	/// Injects the given dylib names into the targeted extensions.
	private func _injectIntoTargets(
		dylibNames: [String],
		targeting: ExtensionTargeting,
		path: Options.InjectPath,
		folder: Options.InjectFolder
	) {
		guard !dylibNames.isEmpty else { return }

		let targets: [URL]
		switch targeting {
		case .mainOnly:
			return
		case .all:
			targets = _discoverAppExtensions()
		case .selected(let names):
			targets = _discoverAppExtensions().filter { names.contains($0.lastPathComponent) }
		}

		guard !targets.isEmpty else {
			Logger.misc.info("No matching app extensions found for injection")
			return
		}

		Logger.misc.info("Injecting into \(targets.count) app extension(s)")

		for extensionURL in targets {
			for dylibName in dylibNames {
				_injectIntoExtension(extensionURL: extensionURL, dylibName: dylibName, path: path, folder: folder)
			}
		}
	}

	// Injects a dylib into an extension's executable
	private func _injectIntoExtension(
		extensionURL: URL,
		dylibName: String,
		path: Options.InjectPath,
		folder: Options.InjectFolder
	) {
		guard
			let extensionBundle = Bundle(url: extensionURL),
			let extensionExecutable = extensionBundle.executableURL
		else {
			Logger.misc.warning("Skipping \(extensionURL.lastPathComponent): couldn't read bundle")
			return
		}

		// Framework load-names always resolve inside Frameworks/, regardless of inject folder.
		let isFramework = dylibName.contains(".framework/")

		var injectFolder = folder
		if path == .rpath && folder == .frameworks {
			injectFolder = .root
		}

		let injectPath: String
		if path == .rpath {
			injectPath = "@rpath/\(dylibName)"
		} else if isFramework || injectFolder == .frameworks {
			injectPath = "@executable_path/../../Frameworks/\(dylibName)"
		} else {
			injectPath = "@executable_path/../../\(dylibName)"
		}

		let success = Zsign.injectDyLib(
			appExecutable: extensionExecutable.path,
			with: injectPath
		)

		if success {
			Logger.misc.info("Injected \(dylibName) into extension: \(extensionURL.lastPathComponent)")
		} else {
			Logger.misc.warning("Failed to inject into extension: \(extensionURL.lastPathComponent)")
		}
	}
}

// MARK: - Find correct files in debs
extension TweakHandler {
	private func _searchForBundles(in directory: URL) async throws -> [URL] {
		let fileManager = FileManager.default
		let allFiles = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])

		let bundleDirectories = allFiles.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "bundle" && url.hasDirectoryPath && !isSymlink
		}

		var result: [URL] = bundleDirectories

		let directoriesToSearch = allFiles.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.hasDirectoryPath && !bundleDirectories.contains(url) && !isSymlink
		}

		for dirURL in directoriesToSearch {
			result.append(contentsOf: try await _searchForBundles(in: dirURL))
		}

		return result
	}

	private func _locateDylibFiles(in directory: URL) async throws -> [URL] {
		let fileManager = FileManager.default
		let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])

		return files.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "dylib" && !isSymlink
		}
	}

	private func _locateFrameworkDirectories(in directory: URL) async throws -> [URL] {
		let fileManager = FileManager.default
		let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])

		return files.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "framework" && url.hasDirectoryPath && !isSymlink
		}
	}
}

enum TweakHandlerError: Error {
	case unsupportedFileExtension(String)
	case decompressionFailed(String)
	case missingFile(String)
	case injectionFailed(String)
	case noAccess
}

extension TweakHandlerError: LocalizedError {
	var errorDescription: String? {
		switch self {
		case .unsupportedFileExtension(let name):
			String.localized("Unsupported file type: %@", arguments: name)
		case .decompressionFailed(let name):
			String.localized("Failed to extract %@", arguments: name)
		case .missingFile(let name):
			String.localized("Missing file: %@", arguments: name)
		case .injectionFailed(let name):
			String.localized("Failed to inject %@", arguments: name)
		case .noAccess:
			String.localized("No access")
		}
	}
}
