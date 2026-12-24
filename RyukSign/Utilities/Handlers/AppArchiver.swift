//
//  AppArchiver.swift
//  RyukSign
//

import Foundation
import Zip

enum AppArchiver {
	// Zip's extension set isn't thread safe; register once.
	static let registerZipExtensions: Void = {
		Zip.addCustomFileExtension("ipa")
		Zip.addCustomFileExtension("tipa")
	}()

	static func unzip(_ archive: URL, to destination: URL, progress: ((Double) -> Void)? = nil) async throws {
		_ = registerZipExtensions
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			DispatchQueue.global(qos: .utility).async {
				continuation.resume(with: Result {
					try ZipListing.requireSafe(archive)
					try Zip.unzipFile(archive, destination: destination, overwrite: true, password: nil, progress: progress)
				})
			}
		}
	}

	static func zip(
		payload: URL,
		to ipaURL: URL,
		compression: ZipCompression,
		progress: ((Double) -> Void)? = nil
	) throws {
		let fm = FileManager.default
		let zipURL = ipaURL.deletingPathExtension().appendingPathExtension("zip")
		try? fm.removeItem(at: zipURL)
		try ArchiveBackend.current.engine.zip(directory: payload, to: zipURL, compression: compression, progress: progress)
		try? fm.removeItem(at: ipaURL)
		try fm.moveItem(at: zipURL, to: ipaURL)
	}

	static func archive(
		appDir: URL,
		to ipaURL: URL,
		compression: ZipCompression,
		progress: ((Double) -> Void)? = nil
	) throws {
		let fm = FileManager.default
		let work = fm.uniqueTemporaryDirectory("FeatherArchive")
		let payload = work.appendingPathComponent("Payload")
		defer { try? fm.removeItem(at: work) }

		try fm.createDirectoryIfNeeded(at: payload)
		try fm.copyItem(at: appDir, to: payload.appendingPathComponent(appDir.lastPathComponent))
		try zip(payload: payload, to: ipaURL, compression: compression, progress: progress)
	}
}
