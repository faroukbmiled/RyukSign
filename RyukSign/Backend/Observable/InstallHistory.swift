//
//  InstallHistory.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

struct InstallRecord: Codable, Identifiable, Hashable {
	enum Event: Int, Codable, Comparable {
		case signed, installed

		static func < (lhs: Event, rhs: Event) -> Bool { lhs.rawValue < rhs.rawValue }
	}

	let id: String
	var event: Event
	var date: Date
	let name: String
	let identifier: String?
	let originalIdentifier: String?
	let version: String?
	let certificate: String?
	let sourceID: String?
	let sourceName: String?
	let sourceURL: URL?
	let appID: String?
	let downloadURL: URL?
}

@MainActor
final class InstallHistory: ObservableObject {
	static let shared = InstallHistory()
	private static let _limit = 500

	@Published private(set) var records: [InstallRecord] = []

	private let _directory = URL.applicationSupportDirectory.appendingPathComponent("InstallHistory")
	private var _file: URL { _directory.appendingPathComponent("history.json") }
	private var _icons: RecordIcons { RecordIcons(directory: _directory.appendingPathComponent("Icons"), queue: _io) }
	private let _io = DispatchQueue(label: "app.ryuksign.installhistory")

	private init() {
		records = (try? JSONDecoder().decode([InstallRecord].self, from: Data(contentsOf: _file))) ?? []
	}

	/// Re-read history from disk (pull-to-refresh); the sync
	/// barrier lets any queued save land first.
	func reload() {
		_io.sync {}
		records = (try? JSONDecoder().decode([InstallRecord].self, from: Data(contentsOf: _file))) ?? records
	}

	func iconURL(for record: InstallRecord) -> URL {
		_icons.url(for: record.id)
	}

	/// One row per build: installing a build that was signed earlier upgrades its row.
	func record(_ app: AppInfoPresentable, _ event: InstallRecord.Event) {
		guard let uuid = app.uuid else { return }

		if let index = records.firstIndex(where: { $0.id == uuid }) {
			var existing = records.remove(at: index)
			existing.event = max(existing.event, event)
			existing.date = Date()
			records.insert(existing, at: 0)
		} else {
			let origin = AppOrigins.shared.all[uuid]
			let source = origin?.source.flatMap { id in Storage.shared.getSources().first { $0.identifier == id } }
			let record = InstallRecord(
				id: uuid,
				event: event,
				date: Date(),
				name: app.name ?? origin?.name ?? String.localized("Unknown"),
				identifier: app.identifier,
				originalIdentifier: app.originalIdentifier,
				version: app.version,
				certificate: Storage.shared.getCertificate(from: app)?.nickname,
				sourceID: origin?.source,
				sourceName: source?.name,
				sourceURL: source?.sourceURL,
				appID: origin?.appID,
				downloadURL: origin?.downloadURL
			)
			records.insert(record, at: 0)
			if let bundle = Storage.shared.getAppDirectory(for: app) {
				_icons.save(from: bundle, for: uuid) { [weak self] in self?.objectWillChange.send() }
			}
		}

		if records.count > Self._limit {
			_icons.remove(records[Self._limit...].map(\.id))
			records.removeLast(records.count - Self._limit)
		}
		_save()
	}

	func remove(_ ids: Set<String>) {
		_icons.remove(Array(ids))
		records.removeAll { ids.contains($0.id) }
		_save()
	}

	func clear() {
		records.removeAll()
		_icons.removeAll()
		_save()
	}

	func redownload(_ record: InstallRecord) {
		guard let url = record.downloadURL else { return }
		let origin = AppOrigin(source: record.sourceID, appID: record.appID, name: record.name, version: record.version, downloadURL: url)
		DownloadManager.shared.startDownload(from: url, appName: record.name, origin: origin).iconURL = iconURL(for: record)
	}

	private func _save() {
		let records = records
		let file = _file
		_io.async {
			guard let data = try? JSONEncoder().encode(records) else { return }
			try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
			try? data.write(to: file, options: .atomic)
		}
	}
}
