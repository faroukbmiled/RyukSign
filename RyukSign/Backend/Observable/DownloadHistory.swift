//
//  DownloadHistory.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct DownloadRecord: Codable, Identifiable, Hashable {
	enum Outcome: String, Codable {
		case imported, signed, failed
	}

	var id = UUID().uuidString
	let downloadID: String
	let url: URL
	let fileName: String
	let appDescription: String?
	let origin: AppOrigin?
	let action: AutoSignManager.Action?
	let onlyArchiving: Bool
	var outcome: Outcome
	var error: String?
	var date = Date()
	var byteCount: Int64 = 0
	var sourceName: String?
	var iconURL: URL?
	var libraryUUID: String?

	var failed: Bool { outcome == .failed }

	/// Local imports only work again while the file they came from is still there
	var canRestart: Bool {
		!url.isFileURL || (failed && FileManager.default.fileExists(atPath: url.path))
	}

	var canRetry: Bool { failed && canRestart }

	/// Only the app that was picked from a source can be shown there again
	var isFromSource: Bool { !onlyArchiving && origin?.source != nil }
}

final class DownloadHistory: ObservableObject {
	static let shared = DownloadHistory()

	private static let _limit = 300

	@Published private(set) var records: [DownloadRecord] = []

	/// What was still running when the app was last closed
	private(set) var interrupted: [DownloadRecord] = []

	private let _directory = URL.applicationSupportDirectory.appendingPathComponent("DownloadHistory")
	private let _io = DispatchQueue(label: "app.ryuksign.downloadhistory")
	private var _icons: RecordIcons { RecordIcons(directory: _directory.appendingPathComponent("Icons"), queue: _io) }
	private var _file: URL { _directory.appendingPathComponent("history.json") }
	private var _unfinishedFile: URL { _directory.appendingPathComponent("unfinished.json") }

	private init() {
		records = Self._read(_file)
		interrupted = Self._read(_unfinishedFile).map {
			var record = $0
			record.error = .localized("Interrupted when WasmSign closed")
			return record
		}
		guard !interrupted.isEmpty else { return }
		interrupted.map(\.downloadID).forEach(settle)
		insert(interrupted)
		saveUnfinished([])
	}

	/// Re-read history from disk (pull-to-refresh); the sync
	/// barrier lets any queued write land first.
	func reload() {
		_io.sync {}
		records = Self._read(_file)
	}

	func iconURL(for record: DownloadRecord) -> URL { _icons.url(for: record.id) }

	func add(_ record: DownloadRecord, icon bundle: URL?) {
		insert([record])
		if let bundle {
			_icons.save(from: bundle, for: record.id) { [weak self] in self?.objectWillChange.send() }
		}
	}

	/// Whatever happens next replaces earlier failures of the same download
	func settle(_ downloadID: String) {
		let failures = records.filter { $0.failed && $0.downloadID == downloadID }
		if !failures.isEmpty { remove(failures) }
	}

	func insert(_ new: [DownloadRecord]) {
		records = (records + new).sorted { $0.date > $1.date }
		if records.count > Self._limit {
			_icons.remove(records[Self._limit...].map(\.id))
			records.removeLast(records.count - Self._limit)
		}
		_write(records, to: _file)
	}

	func remove(_ removed: [DownloadRecord]) {
		let ids = Set(removed.map(\.id))
		records.removeAll { ids.contains($0.id) }
		_icons.remove(removed.map(\.id))
		_write(records, to: _file)
	}

	/// Signing replaces the library copy, so the record has to follow it
	func markSigned(_ libraryUUID: String, as signedUUID: String?) {
		guard let index = records.firstIndex(where: { $0.libraryUUID == libraryUUID }) else { return }
		records[index].outcome = .signed
		records[index].libraryUUID = signedUUID
		_write(records, to: _file)
	}

	func saveUnfinished(_ unfinished: [DownloadRecord]) {
		_write(unfinished, to: _unfinishedFile)
	}

	// MARK: Files

	private static func _read(_ file: URL) -> [DownloadRecord] {
		let records = (try? JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: file))) ?? []
		return records.map {
			var record = $0
			record.iconURL = record.iconURL?.inCurrentContainer
			return record
		}
	}

	private func _write(_ records: [DownloadRecord], to file: URL) {
		let directory = _directory
		_io.async {
			guard let data = try? JSONEncoder().encode(records) else { return }
			try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			try? data.write(to: file, options: .atomic)
		}
	}
}

private extension URL {
	/// iOS moves the app's container with every update, saved file paths still point to the old one
	var inCurrentContainer: URL {
		guard isFileURL, let root = path.range(of: "/Data/Application/[^/]+/", options: .regularExpression) else { return self }
		return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(String(path[root.upperBound...]))
	}
}
