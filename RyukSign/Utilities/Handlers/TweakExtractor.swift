//
//  TweakExtractor.swift
//  RyukSign
//

import Foundation
import OSLog

struct TweakCandidate: Identifiable, Equatable {
	let id = UUID()
	/// On-disk location (inside a temp work dir for IPA scans, or inside the app for library scans).
	let url: URL
	/// File/bundle name, e.g. `Reveal.dylib` or `Orion.framework`.
	let name: String
	let type: TweakFileType
	let size: Int64
	let relativePath: String
	/// Containing folder relative to the app/archive root ("" means the root).
	let folder: String

	static func == (lhs: TweakCandidate, rhs: TweakCandidate) -> Bool {
		lhs.id == rhs.id
	}
}

enum TweakExtractorError: Error, LocalizedError {
	case payloadNotFound
	case extractionFailed(String)

	var errorDescription: String? {
		switch self {
		case .payloadNotFound:
			return .localized("No .app was found inside the archive.")
		case .extractionFailed(let message):
			return message
		}
	}
}

enum TweakExtractor {
	private static let _fm = FileManager.default

	/// `.appex` goes in PlugIns, the rest are injected
	private static let _injectableExtensions: Set<String> = ["dylib", "framework", "bundle", "deb", "appex"]

	// MARK: - Public entry points

	static func candidates(inApp appURL: URL) -> [TweakCandidate] {
		_scan(appURL, appRoot: appURL)
	}

	/// Scans any directory tree for injectable artifacts (used for uploaded .zip archives).
	static func candidates(inDirectory directory: URL) -> [TweakCandidate] {
		_scan(directory, appRoot: directory)
	}

	// MARK: - Library Extract Dylibs

	/// One real `.dylib` inside a library app, with its
	/// companion MobileSubstrate filter plist when present
	/// beside it (same basename).
	struct AppDylib {
		let dylib: URL
		let plist: URL?
		var name: String { dylib.deletingPathExtension().lastPathComponent }
	}

	/// Flat scan cache keyed by app path, invalidated by the
	/// newest mtime of the app root / Frameworks folder, so
	/// Library rows never re-enumerate on scroll.
	private static var _dylibCache: [String: (stamp: Date, items: [AppDylib])] = [:]
	private static let _dylibCacheLock = NSLock()

	/// Dylibs actually inside the app: flat scan of the app
	/// root and `Frameworks/` only (where injected tweaks
	/// live) — no recursive walk, symlinks skipped. Empty
	/// when the app carries none, so callers can hide the
	/// Extract Dylibs menu item entirely.
	static func dylibs(inApp appURL: URL) -> [AppDylib] {
		let frameworks = appURL.appendingPathComponent("Frameworks", isDirectory: true)
		let stamp = [appURL, frameworks]
			.compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
			.max() ?? .distantPast

		_dylibCacheLock.lock()
		if let cached = _dylibCache[appURL.path], cached.stamp == stamp {
			_dylibCacheLock.unlock()
			return cached.items
		}
		_dylibCacheLock.unlock()

		var items: [AppDylib] = []
		var seen: Set<String> = []
		for directory in [appURL, frameworks] {
			let contents = (try? _fm.contentsOfDirectory(
				at: directory,
				includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
				options: [.skipsHiddenFiles]
			)) ?? []
			for url in contents where url.pathExtension.lowercased() == "dylib" {
				let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
				guard values?.isSymbolicLink != true, values?.isDirectory != true,
					  seen.insert(url.lastPathComponent.lowercased()).inserted else { continue }
				let plist = url.deletingPathExtension().appendingPathExtension("plist")
				items.append(AppDylib(dylib: url, plist: _fm.fileExists(atPath: plist.path) ? plist : nil))
			}
		}
		items.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		_dylibCacheLock.lock()
		_dylibCache[appURL.path] = (stamp, items)
		_dylibCacheLock.unlock()
		return items
	}

	/// Copies each dylib (+ companion plist) into a fresh
	/// temp folder so Saved Tweaks imports stable files even
	/// if the library app is deleted mid-import. Caller
	/// deletes `workDir` after importing. Run detached.
	static func stageDylibs(inApp appURL: URL) throws -> (workDir: URL, staged: [(name: String, files: [URL])]) {
		let found = dylibs(inApp: appURL)
		let workDir = _fm.temporaryDirectory
			.appendingPathComponent("WasmExtractDylibs_\(UUID().uuidString)", isDirectory: true)
		try _fm.createDirectoryIfNeeded(at: workDir)
		var staged: [(name: String, files: [URL])] = []
		for item in found {
			var files: [URL] = []
			for source in [item.dylib, item.plist].compactMap({ $0 }) {
				let destination = workDir.appendingPathComponent(source.lastPathComponent)
				try? _fm.removeItem(at: destination)
				if (try? _fm.copyItem(at: source, to: destination)) != nil {
					files.append(destination)
				}
			}
			if !files.isEmpty { staged.append((item.name, files)) }
		}
		return (workDir, staged)
	}

	/// The caller has to delete the returned folder
	static func extract(fromZip archive: URL) async throws -> (workDir: URL, candidates: [TweakCandidate]) {
		let workDir = _fm.temporaryDirectory
			.appendingPathComponent("FeatherZipExtract_\(UUID().uuidString)", isDirectory: true)
		do {
			try _fm.createDirectoryIfNeeded(at: workDir)
			try await AppArchiver.unzip(archive, to: workDir)
		} catch {
			try? _fm.removeItem(at: workDir)
			throw TweakExtractorError.extractionFailed(error.localizedDescription)
		}
		return (workDir, _scan(workDir, appRoot: workDir))
	}

	/// The caller has to delete the returned folder
	static func extract(fromIPA ipaURL: URL, progress: ((Double) -> Void)? = nil) async throws -> (workDir: URL, candidates: [TweakCandidate]) {
		let workDir = _fm.temporaryDirectory
			.appendingPathComponent("FeatherTweakExtract_\(UUID().uuidString)", isDirectory: true)

		let needsScope = ipaURL.startAccessingSecurityScopedResource()
		defer { if needsScope { ipaURL.stopAccessingSecurityScopedResource() } }

		do {
			try _fm.createDirectoryIfNeeded(at: workDir)

			// Copy locally first so we hold a stable, accessible source.
			let localCopy = workDir.appendingPathComponent(ipaURL.lastPathComponent)
			try _fm.copyItem(at: ipaURL, to: localCopy)

			try await AppArchiver.unzip(localCopy, to: workDir, progress: progress)
			try? _fm.removeItem(at: localCopy)
		} catch let error as TweakExtractorError {
			try? _fm.removeItem(at: workDir)
			throw error
		} catch {
			try? _fm.removeItem(at: workDir)
			throw TweakExtractorError.extractionFailed(error.localizedDescription)
		}

		guard let appURL = _firstApp(in: workDir.appendingPathComponent("Payload"))
				?? _firstApp(in: workDir) else {
			try? _fm.removeItem(at: workDir)
			throw TweakExtractorError.payloadNotFound
		}

		return (workDir, _scan(appURL, appRoot: appURL))
	}

	// MARK: - Internal

	private static func _firstApp(in directory: URL) -> URL? {
		guard let contents = try? _fm.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		) else { return nil }
		return contents.first { $0.pathExtension.lowercased() == "app" && $0.hasDirectoryPath }
	}

	/// Frameworks and bundles are taken whole, symlinks are skipped
	private static func _scan(_ root: URL, appRoot: URL) -> [TweakCandidate] {
		var results: [TweakCandidate] = []
		_walk(root, appRoot: appRoot, into: &results)
		return results.sorted {
			$0.type.rawValue == $1.type.rawValue
				? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
				: $0.type.rawValue < $1.type.rawValue
		}
	}

	private static func _walk(_ directory: URL, appRoot: URL, into results: inout [TweakCandidate]) {
		guard let contents = try? _fm.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
			options: []
		) else { return }

		for url in contents {
			let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
			if values?.isSymbolicLink == true { continue }

			let ext = url.pathExtension.lowercased()
			let isDir = values?.isDirectory ?? url.hasDirectoryPath

			if _injectableExtensions.contains(ext) {
				if let candidate = _makeCandidate(url, appRoot: appRoot) {
					results.append(candidate)
				}
				continue
			}

			if isDir {
				_walk(url, appRoot: appRoot, into: &results)
			}
		}
	}

	private static func _makeCandidate(_ url: URL, appRoot: URL) -> TweakCandidate? {
		let type = TweakFileType(fileExtension: url.pathExtension)
		guard type != .other else { return nil }

		let relative = url.path
			.replacingOccurrences(of: appRoot.deletingLastPathComponent().path + "/", with: "")

		// Folder relative to the app/archive root ("" => root).
		let parent = url.deletingLastPathComponent().path
		var folder = parent.hasPrefix(appRoot.path) ? String(parent.dropFirst(appRoot.path.count)) : parent
		if folder.hasPrefix("/") { folder.removeFirst() }

		return TweakCandidate(
			url: url,
			name: url.lastPathComponent,
			type: type,
			size: directorySize(at: url),
			relativePath: relative,
			folder: folder
		)
	}

	static func directorySize(at url: URL) -> Int64 {
		_fm.allocatedSize(at: url)
	}
}
