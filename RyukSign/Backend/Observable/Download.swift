//
//  Download.swift
//  RyukSign
//

import Foundation
import Combine
import UIKit
import UserNotifications
import BackgroundTasks
import ActivityKit

class Download: Identifiable, @unchecked Sendable {
	@Published var progress: Double = 0.0
	@Published var bytesDownloaded: Int64 = 0
	@Published var totalBytes: Int64 = 0
	@Published var unpackageProgress: Double = 0.0
	@Published var isActive: Bool = false
	@Published var isPaused: Bool = false
	@Published var isImporting: Bool = false
	@Published var isSigning: Bool = false

	var phase: DownloadPhase {
		if isSigning { return .signing }
		if isImporting { return .importing }
		if unpackageProgress >= 1.0 { return .completed }
		if onlyArchiving || progress >= 1.0 { return .importing }
		if isPaused { return .paused }
		return (isActive || progress > 0) ? .downloading : .queued
	}

	var phaseProgress: Double {
		switch phase {
		case .queued: return 0
		case .downloading, .paused: return progress
		case .importing: return unpackageProgress
		case .signing, .completed: return 1
		}
	}

	var task: URLSessionDownloadTask?
	var resumeData: Data?
	var pendingFileURL: URL?
	
	let id: String
	/// Stable owner for UI lookup and retry, even if a conflicting request changes `id`.
	let sourceAppID: String
	let hasSourceAppOwner: Bool
	let sourceURL: URL?
	let url: URL
	let fileName: String
	let onlyArchiving: Bool
	let appDescription: String?
	let userAgent: String?
	let requestedVersion: String?
	let origin: AppOrigin?
	let action: AutoSignManager.Action?
	let stagingDirectory = FileManager.default.downloadStaging
		.appendingPathComponent(UUID().uuidString, isDirectory: true)

	var isManual: Bool {
		id.contains("FeatherManualDownload")
	}

	init(
		id: String,
		url: URL,
		onlyArchiving: Bool = false,
		appName: String? = nil,
		appDescription: String? = nil,
		userAgent: String? = nil,
		sourceAppID: String? = nil,
		sourceURL: URL? = nil,
		requestedVersion: String? = nil,
		origin: AppOrigin? = nil,
		action: AutoSignManager.Action? = nil
	) {
		self.id = id
		self.sourceAppID = sourceAppID ?? id
		self.hasSourceAppOwner = sourceAppID != nil
		self.sourceURL = sourceURL
		self.url = url
		self.onlyArchiving = onlyArchiving
		self.fileName = appName ?? url.lastPathComponent
		self.appDescription = appDescription
		self.userAgent = userAgent
		self.requestedVersion = requestedVersion
		self.origin = origin
		self.action = action
	}

	func stageFile(at location: URL, suggestedFileName: String?) throws -> URL {
		try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
		let name = ((suggestedFileName ?? fileName) as NSString).lastPathComponent
		let destination = stagingDirectory.appendingPathComponent(name)
		try FileManager.default.moveItem(at: location, to: destination)
		return destination
	}

	func removeStagedFiles() {
		try? FileManager.default.removeItem(at: stagingDirectory)
	}

	func beginImport() {
		isImporting = true
		unpackageProgress = 0.05
	}

	func endImport() {
		isImporting = false
		pendingFileURL = nil
		// Import's asynchronous reader has finished before this is called.
		removeStagedFiles()
	}

	func pause() {
		DownloadManager.shared.pauseDownload(self)
	}

	func resume() {
		DownloadManager.shared.resumeDownload(self)
	}
}

struct DownloadProgressSummary: Equatable {
	let phase: DownloadPhase
	let progress: Double
	let downloadingCount: Int
	let pausedCount: Int
	let importingCount: Int
	let signingCount: Int

	init(_ downloads: [Download]) {
		let byPhase = Dictionary(grouping: downloads, by: \.phase)
		let pending = (byPhase[.downloading] ?? []) + (byPhase[.queued] ?? []) + (byPhase[.paused] ?? [])
		let importing = byPhase[.importing] ?? []
		let signing = byPhase[.signing] ?? []

		downloadingCount = byPhase[.downloading]?.count ?? 0
		pausedCount = byPhase[.paused]?.count ?? 0
		importingCount = importing.count
		signingCount = signing.count

		if !pending.isEmpty {
			phase = downloadingCount == 0 && pausedCount > 0 ? .paused : .downloading
			let expected = pending.reduce(Int64(0)) { $0 + $1.totalBytes }
			if expected > 0 {
				let received = pending.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
				progress = min(1, Double(received) / Double(expected))
			} else {
				progress = Self.average(pending.map(\.phaseProgress))
			}
		} else if !importing.isEmpty || !signing.isEmpty {
			phase = importing.isEmpty ? .signing : .importing
			progress = Self.average((importing + signing).map(\.phaseProgress))
		} else {
			phase = downloads.isEmpty ? .queued : .completed
			progress = downloads.isEmpty ? 0 : 1
		}
	}

	private static func average(_ values: [Double]) -> Double {
		guard !values.isEmpty else { return 0 }
		return values.reduce(0, +) / Double(values.count)
	}
}
