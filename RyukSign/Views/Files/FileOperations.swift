//
//  FileOperations.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import Foundation
import Zip
import NimbleExtensions

enum FileOperations {
	static let textEditLimit: Int64 = 2 * 1024 * 1024

	private static var _fm: FileManager { .default }

	static func uniqueURL(_ url: URL) -> URL {
		guard _fm.fileExists(atPath: url.path) else { return url }

		let ext = url.pathExtension
		let base = url.deletingPathExtension().lastPathComponent
		let directory = url.deletingLastPathComponent()

		for suffix in 2...999 {
			var candidate = directory.appendingPathComponent("\(base) (\(suffix))")
			if !ext.isEmpty { candidate = candidate.appendingPathExtension(ext) }
			if !_fm.fileExists(atPath: candidate.path) { return candidate }
		}
		return directory.appendingPathComponent("\(base) \(UUID().uuidString)")
	}

	static func sanitized(_ name: String) -> String? {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let cleaned = trimmed
			.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|"))
			.joined()
		guard !cleaned.isEmpty, !cleaned.hasPrefix(".") else { return nil }
		return cleaned
	}

	static func createFolder(named name: String, in directory: URL) throws -> URL {
		guard let safe = sanitized(name) else { throw FileOperationError.badName }
		let url = uniqueURL(directory.appendingPathComponent(safe, isDirectory: true))
		try _fm.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	static func rename(_ url: URL, to name: String) throws -> URL {
		guard let safe = sanitized(name) else { throw FileOperationError.badName }
		guard safe != url.lastPathComponent else { return url }
		let destination = uniqueURL(url.deletingLastPathComponent().appendingPathComponent(safe))
		try _fm.moveItem(at: url, to: destination)
		return destination
	}

	static func createTextFile(named name: String, in directory: URL) throws -> URL {
		guard let safe = sanitized(name) else { throw FileOperationError.badName }
		let file = URL(fileURLWithPath: safe).pathExtension.isEmpty ? "\(safe).txt" : safe
		let url = uniqueURL(directory.appendingPathComponent(file))
		guard _fm.createFile(atPath: url.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
		return url
	}

	static func duplicate(_ url: URL) async throws {
		try _fm.copyItem(at: url, to: uniqueURL(url))
	}

	static func transfer(_ urls: [URL], to directory: URL, copying: Bool) async throws {
		let target = directory.standardizedFileURL
		for url in urls.map(\.standardizedFileURL) {
			guard target.path != url.path, !target.path.hasPrefix(url.path + "/") else { throw FileOperationError.intoItself }
			guard copying || url.deletingLastPathComponent().path != target.path else { continue }
			let destination = uniqueURL(target.appendingPathComponent(url.lastPathComponent))
			try copying ? _fm.copyItem(at: url, to: destination) : _fm.moveItem(at: url, to: destination)
		}
	}

	static func compress(_ request: FileCompression, into directory: URL, progress: @escaping (Double) -> Void) async throws -> URL {
		guard let name = sanitized(request.name) else { throw FileOperationError.badName }
		let destination = uniqueURL(directory.appendingPathComponent(name.hasSuffix(".zip") ? name : "\(name).zip"))
		let password = request.password.isEmpty ? nil : request.password
		let level = request.level.zlib
		try await Task.detached(priority: .userInitiated) {
			try ZipWriter.write(request.urls, to: destination, password: password, level: level, progress: progress)
		}.value
		return destination
	}

	static func copyIn(_ sources: [URL], to directory: URL) async throws {
		for source in sources {
			let scoped = source.startAccessingSecurityScopedResource()
			defer { if scoped { source.stopAccessingSecurityScopedResource() } }
			try _fm.copyItem(at: source, to: uniqueURL(directory.appendingPathComponent(source.lastPathComponent)))
		}
	}

	static func extract(_ url: URL, into directory: URL, password: String? = nil, progress: @escaping (Double) -> Void = { _ in }) async throws -> URL {
		_ = AppArchiver.registerZipExtensions

		let destination = uniqueURL(
			directory.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
		)
		try _fm.createDirectory(at: destination, withIntermediateDirectories: true)

		do {
			if url.pathExtension.lowercased() == "deb" {
				let workDir = _fm.uniqueTemporaryDirectory("DebExtract")
				defer { try? _fm.removeItem(at: workDir) }
				let roots = try await DebArchive.extractData(from: url, into: workDir)
				guard !roots.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
				for item in try roots.flatMap({ try _fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }) {
					try _fm.moveItem(at: item, to: destination.appendingPathComponent(item.lastPathComponent))
				}
			} else {
				try await Task.detached(priority: .userInitiated) {
					try ZipListing.requireSafe(url)
					do {
						try Zip.unzipFile(url, destination: destination, overwrite: true, password: password, progress: progress)
					} catch where password != nil {
						throw FileOperationError.wrongPassword
					}
				}.value
			}
		} catch {
			try? _fm.removeItem(at: destination)
			throw error
		}
		return destination
	}

	static func packageIPA(appDirectory: URL, into directory: URL) async throws -> URL {
		let name = appDirectory.deletingPathExtension().lastPathComponent
		let destination = uniqueURL(directory.appendingPathComponent("\(name).ipa"))
		let compression = ArchiveHandler.compressionLevel

		try await Task.detached(priority: .userInitiated) {
			try AppArchiver.archive(appDir: appDirectory, to: destination, compression: compression)
		}.value

		return destination
	}
}

enum FileOperationError: LocalizedError {
	case badName
	case intoItself
	case wrongPassword
	case cantShare

	var errorDescription: String? {
		switch self {
		case .badName: .localized("That name can't be used.")
		case .intoItself: .localized("A folder can't be moved into itself.")
		case .wrongPassword: .localized("Wrong password.")
		case .cantShare: .localized("Couldn't prepare these files for sharing.")
		}
	}
}

struct FileCompression {
	enum Level: CaseIterable {
		case none, fast, balanced, best

		var title: String {
			switch self {
			case .none: .localized("None")
			case .fast: .localized("Fast")
			case .balanced: .localized("Balanced")
			case .best: .localized("Smallest")
			}
		}

		var zlib: Int32 {
			switch self {
			case .none: 0
			case .fast: 1
			case .balanced: -1
			case .best: 9
			}
		}
	}

	let urls: [URL]
	var name: String
	var level: Level = .balanced
	var password = ""
}
