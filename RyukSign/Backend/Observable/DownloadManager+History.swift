//
//  DownloadManager+History.swift
//  RyukSign
//
//  Created by Ryuk on 01.12.2026.
//

import Foundation

struct DownloadRecord: Identifiable {
	let id: String
	let sourceAppID: String
	let hasSourceAppOwner: Bool
	let sourceURL: URL?
	let url: URL
	let fileName: String
	let appDescription: String?
	let userAgent: String?
	let requestedVersion: String?
	let origin: AppOrigin?
	let action: AutoSignManager.Action?
	let onlyArchiving: Bool
	let error: String?

	var failed: Bool { error != nil }

	// Local imports can only be retried while the staged file is still around.
	var canRetry: Bool {
		failed && (!onlyArchiving || FileManager.default.fileExists(atPath: url.path))
	}
}

extension DownloadManager {
	static let recentLimit = 10

	var failedDownloads: [DownloadRecord] {
		recent.filter(\.failed)
	}

	func record(_ download: Download, error: Error?) {
		let record = DownloadRecord(
			id: download.id,
			sourceAppID: download.sourceAppID,
			hasSourceAppOwner: download.hasSourceAppOwner,
			sourceURL: download.sourceURL,
			url: download.url,
			fileName: download.fileName,
			appDescription: download.appDescription,
			userAgent: download.userAgent,
			requestedVersion: download.requestedVersion,
			origin: download.origin,
			action: download.action,
			onlyArchiving: download.onlyArchiving,
			error: error?.localizedDescription
		)
		recent = [record] + recent.filter { $0.id != record.id }.prefix(Self.recentLimit - 1)
	}

	@MainActor
	func retry(_ record: DownloadRecord) {
		removeRecord(record)

		if record.onlyArchiving {
			startArchive(from: record.url, id: record.id, appName: record.fileName)
		} else {
			_ = startDownload(
				from: record.url, id: record.id, appName: record.fileName,
				appDescription: record.appDescription, userAgent: record.userAgent,
				sourceAppID: record.hasSourceAppOwner ? record.sourceAppID : nil, sourceURL: record.sourceURL,
				requestedVersion: record.requestedVersion,
				origin: record.origin, action: record.action
			)
		}
	}

	func removeRecord(_ record: DownloadRecord) {
		recent.removeAll { $0.id == record.id }
	}

	func clearRecent() {
		recent.removeAll()
	}
}
