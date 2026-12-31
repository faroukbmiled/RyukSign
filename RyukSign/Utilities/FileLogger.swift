//
//  FileLogger.swift
//  RyukSign
//

import Foundation
import OSLog

enum FileLogger {
	private static let _queue = DispatchQueue(label: "app.ryuksign.filelogger")
	private static let _fm = FileManager.default
	private static let _maxBytes: UInt64 = 2 * 1024 * 1024 // rotate at ~2 MB

	static var logFileURL: URL {
		_fm.logs.appendingPathComponent("ryuksign.log")
	}

	private static var _rotatedFileURL: URL {
		logFileURL.deletingPathExtension().appendingPathExtension("1.log")
	}

	static func log(_ message: String, category: String = "general", synchronous: Bool = false) {
		Logger.misc.info("[\(category, privacy: .public)] \(message, privacy: .public)")
		// One physical line per entry: embedded newlines/brackets scramble parsing.
		let flatMessage = message.replacingOccurrences(of: "\r\n", with: " ⏎ ")
			.replacingOccurrences(of: "\n", with: " ⏎ ")
			.replacingOccurrences(of: "\r", with: " ⏎ ")
		let flatCategory = category.replacingOccurrences(of: "]", with: "")
			.replacingOccurrences(of: "\n", with: " ")
		let line = "\(_timestamp()) [\(flatCategory)] \(flatMessage)\n"
		let work = {
			let url = logFileURL
			do {
				try _fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
				_rotateIfNeeded(url)
				if let handle = try? FileHandle(forWritingTo: url) {
					defer { try? handle.close() }
					try handle.seekToEnd()
					try handle.write(contentsOf: Data(line.utf8))
				} else {
					try Data(line.utf8).write(to: url, options: .atomic)
				}
			} catch {
				Logger.misc.error("FileLogger write failed: \(error.localizedDescription)")
			}
		}
		if synchronous { _queue.sync(execute: work) } else { _queue.async(execute: work) }
	}

	static func error(_ message: String, category: String = "general") {
		log("ERROR: \(message)", category: category, synchronous: true)
	}

	private static func _readLossy(_ url: URL) -> String {
		guard let data = try? Data(contentsOf: url) else { return "" }
		return String(decoding: data, as: UTF8.self)
	}

	static func read() -> String {
		_queue.sync { _readLossy(logFileURL) }
	}

	/// Full history including the rotated file, oldest first.
	/// Serialized with writes/rotation/clear so a mid-append or
	/// mid-rotation read can never blank or drop the history.
	static func readAll() -> String {
		_queue.sync { _readLossy(_rotatedFileURL) + _readLossy(logFileURL) }
	}

	static func clear(completion: (() -> Void)? = nil) {
		_queue.async {
			try? _fm.removeItem(at: logFileURL)
			try? _fm.removeItem(at: _rotatedFileURL)
			if let completion { DispatchQueue.main.async(execute: completion) }
		}
	}

	/// Stable snapshot of rotated + current history for sharing.
	static func exportSnapshotURL() -> URL? {
		let text = readAll()
		guard !text.isEmpty else { return nil }
		let url = _fm.temporaryDirectory.appendingPathComponent("WasmSign-Activity-Logs.log")
		do {
			try Data(text.utf8).write(to: url, options: .atomic)
			return url
		} catch { return nil }
	}

	// MARK: Internal

	private static func _rotateIfNeeded(_ url: URL) {
		guard
			let attrs = try? _fm.attributesOfItem(atPath: url.path),
			let bytes = attrs[.size] as? UInt64,
			bytes > _maxBytes
		else { return }
		let rotated = url.deletingPathExtension().appendingPathExtension("1.log")
		try? _fm.removeItem(at: rotated)
		try? _fm.moveItem(at: url, to: rotated)
	}

	private static let _formatter: ISO8601DateFormatter = {
		let f = ISO8601DateFormatter()
		f.formatOptions = [.withInternetDateTime]
		return f
	}()

	private static func _timestamp() -> String {
		_formatter.string(from: Date())
	}
}
