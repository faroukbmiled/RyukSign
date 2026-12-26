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

	/// Network drops resume on their own, this one waits for the user
	var isPausedByUser = false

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
		case .signing, .installing, .completed: return 1
		}
	}

	var task: URLSessionDownloadTask?
	/// Downloads driven outside URLSession (e.g. Telegram/TDLib): the owner
	/// supplies pause/resume/cancel, DownloadManager drives the UI state.
	var externalPause: (() -> Void)?
	var externalResume: (() -> Void)?
	var externalCancel: (() -> Void)?
	var isExternal: Bool { externalCancel != nil }
	var resumeData: Data?
	var pendingFileURL: URL?
	
	let id: String
	let url: URL
	let fileName: String
	let onlyArchiving: Bool
	let appDescription: String?
	var origin: AppOrigin?
	var action: AutoSignManager.Action?
	var iconURL: URL?

	var canPause: Bool {
		!onlyArchiving && (phase == .downloading || phase == .queued)
	}

	var isManual: Bool {
		id.contains("FeatherManualDownload")
	}

	var libraryOrigin: AppOrigin? {
		guard !onlyArchiving, !url.isFileURL else { return origin }
		var resolved = origin ?? AppOrigin(source: nil, appID: nil, name: nil, version: nil)
		resolved.downloadURL = url
		return resolved
	}

	init(
		id: String,
		url: URL,
		onlyArchiving: Bool = false,
		appName: String? = nil,
		appDescription: String? = nil
	) {
		self.id = id
		self.url = url
		self.onlyArchiving = onlyArchiving
		let name = appName ?? url.lastPathComponent
		self.fileName = [".ipa", ".tipa"].first(where: name.lowercased().hasSuffix).map { String(name.dropLast($0.count)) } ?? name
		self.appDescription = appDescription
	}

	func beginImport() {
		isImporting = true
		unpackageProgress = 0.05
	}

	func endImport() {
		isImporting = false
		pendingFileURL = nil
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
	/// Only files from the device, nothing is downloaded
	let isLocal: Bool

	init(_ downloads: [Download]) {
		let byPhase = Dictionary(grouping: downloads, by: \.phase)
		let pending = (byPhase[.downloading] ?? []) + (byPhase[.queued] ?? []) + (byPhase[.paused] ?? [])
		let importing = byPhase[.importing] ?? []
		let signing = byPhase[.signing] ?? []

		downloadingCount = byPhase[.downloading]?.count ?? 0
		pausedCount = byPhase[.paused]?.count ?? 0
		importingCount = importing.count
		signingCount = signing.count
		isLocal = downloads.allSatisfy(\.onlyArchiving)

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
