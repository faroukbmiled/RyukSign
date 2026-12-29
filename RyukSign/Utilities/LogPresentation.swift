//
//  LogPresentation.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

enum LogKind {
	case info, success, error, detail
}

struct LogEntry: Identifiable {
	let id: UUID
	let date: Date?
	let category: String?
	let message: String
	let kind: LogKind

	init(id: UUID = UUID(), date: Date?, category: String?, message: String, kind: LogKind) {
		self.id = id
		self.date = date
		self.category = category
		self.message = message
		self.kind = kind
	}
}

enum LogParser {
	private static let _iso: ISO8601DateFormatter = {
		let f = ISO8601DateFormatter()
		f.formatOptions = [.withInternetDateTime]
		return f
	}()

	static func sanitize(_ raw: String) -> String {
		guard raw.contains("\u{1B}") else { return raw }
		return raw.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
	}

	static func classify(_ raw: String, level: LogKind? = nil) -> (kind: LogKind, text: String) {
		let message = sanitize(raw)
		if level == .error || message.hasPrefix("ERROR:") {
			let text = message.hasPrefix("ERROR:")
				? String(message.dropFirst(6)).trimmingCharacters(in: .whitespaces)
				: message
			return (.error, text)
		}

		var text = message
		var detail = false
		if text.hasPrefix(">>>") {
			text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
			detail = true
		}

		if level == .success || text.range(of: "success", options: .caseInsensitive) != nil && text.range(of: "unsuccess", options: .caseInsensitive) == nil {
			return (.success, text)
		}
		return (detail ? .detail : .info, text)
	}

	/// Newest first, matching the console.
	static func parseFile(_ raw: String, limit: Int? = nil) -> [LogEntry] {
		var lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
		if let limit, lines.count > limit { lines = Array(lines.suffix(limit)) }
		var seen: [String: Int] = [:]
		return lines.reversed().compactMap { line in
			let occurrence = seen[String(line), default: 0]
			seen[String(line)] = occurrence + 1
			let stableID = _stableID(for: String(line), occurrence: occurrence)
			let line = String(line)
			guard
				let firstSpace = line.firstIndex(of: " "),
				let date = _iso.date(from: String(line[..<firstSpace]))
			else {
				let c = classify(line)
				guard !c.text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
				return LogEntry(id: stableID, date: nil, category: nil, message: c.text, kind: c.kind)
			}

			var rest = String(line[line.index(after: firstSpace)...])
			var category: String?
			if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
				category = String(rest[rest.index(after: rest.startIndex)..<close])
				rest = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
			}

			let c = classify(rest)
			guard !c.text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
			return LogEntry(id: stableID, date: date, category: category, message: c.text, kind: c.kind)
		}
	}

	private static func _stableID(for line: String, occurrence: Int) -> UUID {
		// FNV-1a over line + occurrence-from-end: same line keeps same
		// identity across reloads, so console prepend/scroll works.
		var hash: UInt64 = 0xcbf29ce484222325
		for byte in line.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
		hash ^= UInt64(occurrence) &* 0x9e3779b97f4a7c15
		var bytes = [UInt8](repeating: 0, count: 16)
		for i in 0..<8 {
			bytes[i] = UInt8(truncatingIfNeeded: hash >> (i * 8))
			bytes[8 + i] = UInt8(truncatingIfNeeded: (hash ^ 0xa5a5a5a55a5a5a5a) >> (i * 8))
		}
		bytes[6] = (bytes[6] & 0x0f) | 0x40
		bytes[8] = (bytes[8] & 0x3f) | 0x80
		return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
	}

	static func filter(_ entries: [LogEntry], matching query: String) -> [LogEntry] {
		let query = query.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else { return entries }

		var result: [LogEntry] = []
		var group: [LogEntry] = []
		func flush() {
			if group.contains(where: { $0.message.localizedCaseInsensitiveContains(query) || $0.category?.localizedCaseInsensitiveContains(query) == true }) {
				result += group
			}
			group.removeAll(keepingCapacity: true)
		}
		for entry in entries {
			group.append(entry)
			// Newest-first: detail lines come before their parent,
			// so a group closes when the parent (non-detail) arrives.
			if entry.kind != .detail { flush() }
		}
		flush()
		return result
	}
}

enum LogFormat {
	private static let _stamp: DateFormatter = {
		let f = DateFormatter()
		f.locale = Locale(identifier: "en_US_POSIX")
		f.dateFormat = "HH:mm:ss"
		return f
	}()

	static func string(_ date: Date) -> String {
		_stamp.string(from: date)
	}

	static func color(forCategory category: String) -> UIColor {
		switch category.lowercased() {
		case "sign": UIColor(red: 0.40, green: 0.64, blue: 1.00, alpha: 1)
		case "analyze": UIColor(red: 1.00, green: 0.69, blue: 0.30, alpha: 1)
		case "inject": UIColor(red: 0.78, green: 0.58, blue: 1.00, alpha: 1)
		case "install": UIColor(red: 0.35, green: 0.80, blue: 0.76, alpha: 1)
		case "update": UIColor(red: 1.00, green: 0.55, blue: 0.72, alpha: 1)
		default: UIColor(red: 0.65, green: 0.65, blue: 0.70, alpha: 1)
		}
	}
}
