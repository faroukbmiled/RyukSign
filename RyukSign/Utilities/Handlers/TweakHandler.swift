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
	private var _ellekit: URL?
	/// Placed this sign, so same-named tweaks get numbered instead of replaced
	private var _placedNames: Set<String> = []
	private var _failedNames: Set<String> = []

	private enum _Replace {
		case keep, sameName
		/// Also clears numbered copies, only safe for files we ship
		case bundled
	}

	private var _tweakReplace: _Replace { _options.replaceExistingTweaks ? .sameName : .keep }

	init(
		app: URL,
		options: Options = OptionsManager.shared.options
	) {
		self._app = app
		self._options = options
	}

	/// Enabled tweak specs for this sign.
	private var _enabledSpecs: [TweakInjectionSpec] {
		(_options.tweakInjections ?? []).filter { $0.enabled }
	}

	/// Bundled document picker fix
	private var _filePickerFixURL: URL? {
		guard _options.fixFilePicker else { return nil }
		guard let url = Bundle.main.url(forResource: "FilePickerFix", withExtension: "dylib") else {
			SigningLog.shared.error(.localized("File picker fix is unavailable"))
			return nil
		}
		return url
	}

	/// Guard against bad_query, worse_query and hotd0g
	private var _sandboxEscapeBlockURL: URL? {
		guard _options.blockSandboxEscape else { return nil }
		guard let url = Bundle.main.url(forResource: "SandboxEscapeBlock", withExtension: "dylib") else {
			SigningLog.shared.error(.localized("Sandbox escape block is unavailable"))
			return nil
		}
		return url
	}

	/// Jobs move their files, the originals have to stay
	private func _stage(_ file: URL, in directory: URL) throws -> URL {
		let folder = directory.appendingPathComponent(UUID().uuidString)
		try _fileManager.createDirectoryIfNeeded(at: folder)
		let staged = folder.appendingPathComponent(file.lastPathComponent)
		try _fileManager.copyItem(at: file, to: staged)
		return staged
	}

	/// `Frameworks/` can be absent from apps, so the parent has to exist before the move.
	private func _place(_ url: URL, at destination: URL) throws {
		try _fileManager.createDirectoryIfNeeded(at: destination.deletingLastPathComponent())
		// The move silently drops a same-named file.
		if _fileManager.fileExists(atPath: destination.path) {
			SigningLog.shared.error(.localized("Kept the existing %@ — another tweak ships a file with that name", arguments: destination.lastPathComponent))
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

		SigningLog.shared.info(.localized("Renamed %1$@ to %2$@ — that name was already taken", arguments: destination.lastPathComponent, candidate.lastPathComponent))
		return candidate
	}

	private func _checkEllekit() async throws {
		let frameworksPath = _app.appendingPathComponent("Frameworks").appendingPathComponent("CydiaSubstrate.framework")

		func addEllekit() async throws {
			if let ellekitURL = Bundle.main.url(forResource: "ellekit", withExtension: "deb") {
				_ellekit = ellekitURL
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
				SigningLog.shared.info(.localized("Replacing Substrate with ElleKit"))
				try _fileManager.removeFileIfNeeded(at: frameworksPath)
				try await addEllekit()
			} else {
				return
			}
		} else {
			guard !_enabledSpecs.isEmpty else { return }
			try await addEllekit()
		}
	}

	public func getInputFiles() async throws {
		Logger.misc.info("Attempting to inject")

		let filePickerFix = _filePickerFixURL
		let sandboxEscapeBlock = _sandboxEscapeBlockURL

		if !_options.experiment_replaceSubstrateWithEllekit {
			guard !_enabledSpecs.isEmpty || filePickerFix != nil || sandboxEscapeBlock != nil else { return }
		}

		try await _checkEllekit()

		let baseTmpDir = _fileManager.uniqueTemporaryDirectory("FeatherTweak")
		try _fileManager.createDirectoryIfNeeded(at: baseTmpDir)
		defer { try? _fileManager.removeItem(at: baseTmpDir) }

		if let filePickerFix {
			let names = try await _runJob(
				urls: [try _stage(filePickerFix, in: baseTmpDir)],
				baseTmpDir: baseTmpDir,
				path: .executable_path,
				folder: .frameworks,
				replace: .bundled
			)
			_injectIntoExtensions(names, targeting: _options.injectIntoExtensions ? .all : .mainOnly, path: .executable_path, folder: .frameworks)
			_logInjected(names, as: .localized("Injected %@", arguments: filePickerFix.lastPathComponent))
		}

		if let _ellekit {
			let names = try await _runJob(
				urls: [try _stage(_ellekit, in: baseTmpDir)],
				baseTmpDir: baseTmpDir,
				path: _options.injectPath,
				folder: _options.injectFolder,
				replace: _tweakReplace
			)
			_injectIntoExtensions(names, targeting: _options.injectIntoExtensions ? .all : .mainOnly, path: _options.injectPath, folder: _options.injectFolder)
			for name in names {
				_logInjected([name], as: .localized("Injected %@", arguments: name))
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
			_injectIntoExtensions(names, targeting: .all, path: .executable_path, folder: .frameworks)
			_logInjected(names, as: .localized("Injected the sandbox escape guard"))
		}

		// One bad file doesn't abort the sign
		for spec in _enabledSpecs {
			for file in spec.files where file.enabled {
				do {
					try await _processSpecFile(file, spec: spec, baseTmpDir: baseTmpDir)
				} catch {
					_failedNames.insert(file.fileName)
					SigningLog.shared.error(.localized("Failed to inject %@", arguments: file.fileName), category: "inject")
					SigningLog.shared.info(">>> \(error.localizedDescription)", category: "inject")
				}
			}
		}

		if !_failedNames.isEmpty {
			let names = _failedNames.sorted().joined(separator: ", ")
			await MainActor.run { Toast.error(.localized("Failed to inject %@", arguments: names)) }
		}
	}

	/// Stages one tweak file, then places (.appex) or injects it.
	private func _processSpecFile(_ file: TweakInjectionFile, spec: TweakInjectionSpec, baseTmpDir: URL) async throws {
		let path = file.config.resolvedPath(global: _options.injectPath)
		let folder = file.config.resolvedFolder(global: _options.injectFolder)

		let stagedFile = try _stage(file.fileURL, in: baseTmpDir)

		// App extensions are placed in PlugIns/ and signed with the app, not injected.
		if file.fileType == .appex || stagedFile.pathExtension.lowercased() == "appex" {
			try _handleAppex(at: stagedFile)
			SigningLog.shared.info(.localized("Placed extension %@", arguments: file.fileName), category: "inject")
			return
		}

		let names = try await _runJob(
			urls: [stagedFile],
			baseTmpDir: baseTmpDir,
			path: path,
			folder: folder,
			replace: _tweakReplace,
			intoMainApp: file.config.loadsInMainApp
		)
		_injectIntoExtensions(names, targeting: file.config.targeting, path: path, folder: folder)
		_injectIntoFrameworks(names, frameworks: file.config.frameworks, folder: folder)
		_logInjected(names, as: .localized("Injected %@", arguments: file.fileName))
	}

	private func _logInjected(_ names: [String], as message: String) {
		guard _failedNames.isDisjoint(with: names) else { return }
		SigningLog.shared.info(message, category: "inject")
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

	/// Places each input and injects it into the main binary, returns the dylib names for the other targets
	private func _runJob(
		urls: [URL],
		baseTmpDir: URL,
		path: Options.InjectPath,
		folder: Options.InjectFolder,
		replace: _Replace,
		intoMainApp: Bool = true
	) async throws -> [String] {
		var collected: [String] = []
		var directoriesToCheck: [URL] = []

		for url in urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				if let name = try await _handleDylib(at: url, path: path, folder: folder, replace: replace, intoMainApp: intoMainApp) {
					collected.append(name)
				}
			case "deb":
				directoriesToCheck.append(contentsOf: try await _handleDeb(at: url, baseTmpDir: baseTmpDir))
			case "framework":
				// Drop into Frameworks/, add load command; return load name for targeting.
				let destinationURL = _app.appendingPathComponent("Frameworks").appendingPathComponent(url.lastPathComponent)
				try _place(url, at: destinationURL)
				try await _handleDylib(framework: destinationURL, intoMainApp: intoMainApp)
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
				collected.append(contentsOf: try await _handleExtractedContents(at: toInject, path: path, folder: folder, replace: replace, intoMainApp: intoMainApp))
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
		replace: _Replace,
		intoMainApp: Bool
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
			SigningLog.shared.info(.localized("Replaced the existing %@", arguments: name), category: "inject")
		}
		destinationURL = _uniqueDylibDestination(destinationURL.appendingPathComponent(name))
		_placedNames.insert(destinationURL.lastPathComponent)

		try _place(url, at: destinationURL)

		guard let appexe = Bundle(url: _app)?.executableURL else {
			return nil
		}

		// change paths because some tweaks hardlink, which is not ideal.
		_ = Zsign.changeDylibPath(
			appExecutable: destinationURL.path,
			for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		// inject if there's a valid app main executable
		if intoMainApp, !Zsign.injectDyLib(
			appExecutable: appexe.path,
			with: "\(path.rawValue)\(injectFolder.rawValue)\(destinationURL.lastPathComponent)"
		) {
			_failedNames.insert(destinationURL.lastPathComponent)
			SigningLog.shared.error(.localized("Failed to inject %@", arguments: destinationURL.lastPathComponent), category: "inject")
		}

		return destinationURL.lastPathComponent
	}

	// Inject imported framework dir (main binary only).
	private func _handleDylib(framework: URL, intoMainApp: Bool) async throws {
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
		guard intoMainApp else { return }
		_ = Zsign.injectDyLib(
			appExecutable: appexe.path,
			with: "@executable_path/Frameworks/\(framework.lastPathComponent)/\(fexe.lastPathComponent)"
		)
	}

	// Handle extracted deb contents (dylibs, frameworks, bundles). Returns injected dylib names.
	private func _handleExtractedContents(
		at urls: [URL],
		path: Options.InjectPath,
		folder: Options.InjectFolder,
		replace: _Replace,
		intoMainApp: Bool
	) async throws -> [String] {
		var collected: [String] = []
		for url in urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				if let name = try await _handleDylib(at: url, path: path, folder: folder, replace: replace, intoMainApp: intoMainApp) {
					collected.append(name)
				}
			case "framework":
				let destinationURL = _app.appendingPathComponent("Frameworks").appendingPathComponent(url.lastPathComponent)
				try _place(url, at: destinationURL)
				try await _handleDylib(framework: destinationURL, intoMainApp: intoMainApp)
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

	private func _injectIntoExtensions(
		_ dylibNames: [String],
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
			_reportMissing(names, in: targets, for: dylibNames)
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

		_report(success, dylibName, in: extensionURL)
	}

	private func _injectIntoFrameworks(_ dylibNames: [String], frameworks: [String], folder: Options.InjectFolder) {
		guard !frameworks.isEmpty else { return }

		let targets = AppExtensionEnumerator.frameworks(in: _app).filter { frameworks.contains($0.lastPathComponent) }
		_reportMissing(frameworks, in: targets, for: dylibNames)

		for framework in targets {
			guard let executable = Bundle(url: framework)?.executableURL else { continue }

			for name in dylibNames where !name.hasPrefix(framework.lastPathComponent + "/") {
				let isBeside = folder == .frameworks || name.contains(".framework/")
				// Extensions can load the same framework, where @executable_path is a different folder
				let path = (isBeside ? "@loader_path/../" : "@loader_path/../../") + name
				_report(Zsign.injectDyLib(appExecutable: executable.path, with: path), name, in: framework)
			}
		}
	}

	/// Targets can be removed by other options in the same sign
	private func _reportMissing(_ names: [String], in targets: [URL], for dylibNames: [String]) {
		for name in Set(names).subtracting(targets.map(\.lastPathComponent)) {
			for dylibName in dylibNames { _report(false, dylibName, in: _app.appendingPathComponent(name)) }
		}
	}

	private func _report(_ success: Bool, _ dylibName: String, in target: URL) {
		guard !success else {
			Logger.misc.info("Injected \(dylibName) into \(target.lastPathComponent)")
			return
		}
		_failedNames.insert(dylibName)
		SigningLog.shared.error(.localized("Failed to inject %1$@ into %2$@", arguments: dylibName, target.lastPathComponent), category: "inject")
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
}
