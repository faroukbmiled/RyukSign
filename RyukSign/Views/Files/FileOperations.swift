//
//  FileOperations.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import Foundation
import Zip
import NimbleExtensions

/// Filesystem work behind the Files tab, kept free of SwiftUI so the views stay thin.
enum FileOperations {
	/// Above this a TextEditor stops being usable, so the text editor isn't offered.
	static let textEditLimit: Int64 = 2 * 1024 * 1024

	private static var _fm: FileManager { .default }

	/// `name (2).ipa` instead of silently merging into or overwriting what is already there.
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

	/// Keeps a typed name inside its own directory: no separators, no `..`, nothing hidden.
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
		let destination = uniqueURL(url.deletingLastPathComponent().appendingPathComponent(safe))
		try _fm.moveItem(at: url, to: destination)
		return destination
	}

	static func copyIn(_ sources: [URL], to directory: URL) throws {
		for source in sources {
			let scoped = source.startAccessingSecurityScopedResource()
			defer { if scoped { source.stopAccessingSecurityScopedResource() } }
			try _fm.copyItem(at: source, to: uniqueURL(directory.appendingPathComponent(source.lastPathComponent)))
		}
	}

	/// Unpacks into a fresh sibling folder; a failure leaves nothing half written behind.
	static func extract(_ url: URL, into directory: URL) async throws -> URL {
		_ = AppFileHandler.registerZipExtensions

		let destination = uniqueURL(
			directory.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
		)
		try _fm.createDirectory(at: destination, withIntermediateDirectories: true)

		do {
			if url.pathExtension.lowercased() == "deb" {
				_ = try await DebArchive.extractData(from: url, into: destination)
			} else {
				try await Task.detached(priority: .userInitiated) {
					try Zip.unzipFile(url, destination: destination, overwrite: true, password: nil)
				}.value
			}
		} catch {
			try? _fm.removeItem(at: destination)
			throw error
		}
		return destination
	}

	/// Wraps a `.app` back into `Payload/` and zips it, the same way the installer exports.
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

	var errorDescription: String? {
		switch self {
		case .badName: .localized("That name can't be used.")
		}
	}
}
