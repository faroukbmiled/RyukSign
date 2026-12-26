//
//  DownloadManager+History.swift
//  RyukSign
//
//  Created by Ryuk on 01.12.2026.
//

import Foundation

extension DownloadManager {
	static let recentLimit = 10
	static let keepRecentKey = "Feather.keepRecentDownloads"

	var failedDownloads: [DownloadRecord] {
		recent.filter(\.failed)
	}

	func record(_ download: Download, outcome: DownloadRecord.Outcome, error: Error? = nil, app: AppInfoPresentable? = nil) {
		DownloadHistory.shared.settle(download.id)
		recent.removeAll { $0.downloadID == download.id }
		guard outcome == .failed || UserDefaults.standard.bool(forKey: Self.keepRecentKey) else { return }

		var record = _record(of: download, outcome: outcome, app: app)
		record.error = error?.localizedDescription
		record.libraryUUID = app?.uuid
		recent = [record] + recent.prefix(Self.recentLimit - 1)
		DownloadHistory.shared.add(record, icon: app.flatMap(Storage.shared.getAppDirectory(for:)))
	}

	/// Kept on disk, so downloads that were cut off show up as interrupted next time
	func saveUnfinished() {
		DownloadHistory.shared.saveUnfinished(downloads.filter { !$0.onlyArchiving && !$0.isExternal }.map { _record(of: $0, outcome: .failed) })
	}

	private func _record(of download: Download, outcome: DownloadRecord.Outcome, app: AppInfoPresentable? = nil) -> DownloadRecord {
		DownloadRecord(
			downloadID: download.id,
			url: download.url,
			fileName: app?.name ?? download.fileName,
			appDescription: download.appDescription,
			origin: download.origin,
			action: download.action,
			onlyArchiving: download.onlyArchiving,
			outcome: outcome,
			byteCount: max(download.totalBytes, download.bytesDownloaded),
			sourceName: download.origin?.source.flatMap { id in Storage.shared.getSources().first { $0.identifier == id }?.name },
			iconURL: download.iconURL
		)
	}

	/// Retries a failed download or downloads a finished one again
	func restart(_ record: DownloadRecord) {
		if record.failed { removeRecord(record) }

		if record.onlyArchiving {
			startArchive(from: record.url, id: record.downloadID, appName: record.fileName)
		} else {
			let download = startDownload(from: record.url, id: record.downloadID, appName: record.fileName, appDescription: record.appDescription, origin: record.origin, resumes: record.failed)
			download.action = record.action
			download.iconURL = record.iconURL
		}
	}

	/// Only failed downloads can still continue
	func removeUnusedResumeData() {
		let used = Set(DownloadHistory.shared.records.filter(\.failed).map { Self.resumeDataURL(for: $0.downloadID).lastPathComponent })
		let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
		for file in files where file.lastPathComponent.hasPrefix("ResumeData_") && !used.contains(file.lastPathComponent) {
			try? FileManager.default.removeItem(at: file)
		}
	}

	func removeRecord(_ record: DownloadRecord) {
		dismissRecent([record])
		DownloadHistory.shared.remove([record])
	}

	/// Takes them off the floating list only, the history keeps them
	func dismissRecent(_ records: [DownloadRecord]) {
		let ids = Set(records.map(\.id))
		recent.removeAll { ids.contains($0.id) }
	}

	func clearRecent() {
		recent.removeAll()
	}

	func clearFinished() {
		recent.removeAll { !$0.failed }
		DownloadHistory.shared.remove(DownloadHistory.shared.records.filter { !$0.failed })
	}
}
