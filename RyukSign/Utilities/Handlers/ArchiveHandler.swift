//
//  ArchiveHandler.swift
//  RyukSign
//
//  Created by samara on 22.04.2025.
//

import Foundation
import UIKit.UIApplication
import Zip
import SwiftUI
import IDeviceSwift

final class ArchiveHandler: NSObject {
	let viewModel: InstallerStatusViewModel

	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _payloadUrl: URL?

	private var _app: AppInfoPresentable
	private let _uniqueWorkDir: URL
	private var backgroundTaskManager: BackgroundTaskManager?
	
	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.viewModel = viewModel
		self._app = app
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherInstall_\(_uuid)", isDirectory: true)
		
		super.init()
	}
	
	func move() async throws {
		// Copying the whole bundle must not block the main actor
		// (the update card froze for the duration).
		try await Task.detached(priority: .userInitiated) { [self] in
			try _moveSync()
		}.value
	}

	private func _moveSync() throws {
		try AppOffload.requireFiles(of: _app)
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}
		
		let payloadUrl = _uniqueWorkDir.appendingPathComponent("Payload")
		let movedAppURL = payloadUrl.appendingPathComponent(appUrl.lastPathComponent)

		try _fileManager.createDirectoryIfNeeded(at: payloadUrl)
		
		try _fileManager.copyItem(at: appUrl, to: movedAppURL)
		_payloadUrl = payloadUrl
	}
	
	// Installs go over localhost, so compressing them only costs time.
	func archive(forExport: Bool = false) async throws -> URL {
		let compression = forExport ? Self.compressionLevel : .NoCompression

		// Keep archiving alive in the background.
		await MainActor.run {
			if self.backgroundTaskManager == nil {
				self.backgroundTaskManager = BackgroundTaskManager(
					taskName: "ArchiveHandler",
					expirationTitle: .localized("Archiving continuing"),
					expirationBody: .localized("The archiving will continue when you reopen the app")
				)
				self.backgroundTaskManager?.start()
			}
		}

		return try await Task.detached(priority: .userInitiated) { [self] in
			defer {
				Task { @MainActor in
					self.backgroundTaskManager?.stop()
					self.backgroundTaskManager = nil
				}
			}

			guard let payloadUrl = self._payloadUrl else {
				throw SigningFileHandlerError.appNotFound
			}

			let ipaUrl = self._uniqueWorkDir.appendingPathComponent("Archive.ipa")
			let gate = ProgressGate()

			try AppArchiver.zip(
				payload: payloadUrl,
				to: ipaUrl,
				compression: compression,
				progress: { progress in
					guard gate.admit(progress) else { return }
					Task { @MainActor in
						self.viewModel.packageProgress = progress
					}
				})

			return ipaUrl
		}.value
	}
	
	func moveToArchive(_ package: URL, shouldOpen: Bool = false) async throws -> URL? {
		let appendingString = "\(_app.name!)_\(_app.version!)_\(Int(Date().timeIntervalSince1970)).ipa"
		let dest = _fileManager.archives.appendingPathComponent(appendingString)
		
		try? _fileManager.moveItem(
			at: package,
			to: dest
		)
		
		if shouldOpen {
			await MainActor.run {
				UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
			}
		}
		
		return dest
	}
	
	func cleanup() {
		let workDir = _uniqueWorkDir
		DispatchQueue.global(qos: .utility).async {
			try? FileManager.default.removeItem(at: workDir)
		}
	}

	static let compressionKey = "Feather.compressionLevel"

	static var compressionLevel: ZipCompression {
		let raw = UserDefaults.standard.object(forKey: compressionKey) as? Int
		return raw.flatMap(ZipCompression.init(rawValue:)) ?? .DefaultCompression
	}
}

// MARK: - Coalescing
/// Zip reports once per entry and an app bundle holds thousands of them; hopping to the main
/// actor for every one of them stalls SwiftUI for the whole archive.
final class ProgressGate {
	private let _lock = NSLock()
	private var _last = -1.0
	private let _step: Double

	init(step: Double = 0.01) {
		self._step = step
	}

	func admit(_ value: Double) -> Bool {
		_lock.lock()
		defer { _lock.unlock() }
		guard value >= 1 || value - _last >= _step else { return false }
		_last = value
		return true
	}
}
