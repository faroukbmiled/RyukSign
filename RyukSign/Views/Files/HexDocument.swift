//
//  HexDocument.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

@MainActor
final class HexDocument: ObservableObject {
	enum SearchMode: Hashable { case hex, text }

	let url: URL

	@Published private(set) var data: Data?
	@Published private(set) var error: String?
	@Published private(set) var edits: [Int: UInt8] = [:]
	@Published private(set) var match: Range<Int>?
	@Published private(set) var isSearching = false
	@Published var selection: Int?
	@Published var scrollTarget: Int?

	private var _search: Task<Void, Never>?

	init(url: URL) {
		self.url = url
	}

	var isDirty: Bool { !edits.isEmpty }

	func load() {
		do {
			data = try Data(contentsOf: url, options: .alwaysMapped)
		} catch {
			self.error = error.localizedDescription
		}
	}

	func bytes(at offset: Int, count: Int) -> [UInt8] {
		guard let data, offset < data.count else { return [] }
		return (offset..<min(offset + count, data.count)).map { edits[$0] ?? data[data.startIndex + $0] }
	}

	// MARK: Editing

	func write(_ bytes: [UInt8], at offset: Int) {
		guard let data else { return }
		for (position, byte) in zip(offset..., bytes) {
			edits[position] = byte == data[data.startIndex + position] ? nil : byte
		}
	}

	func revert() {
		edits.removeAll()
	}

	func save() throws {
		let handle = try FileHandle(forWritingTo: url)
		defer { try? handle.close() }
		for (offset, byte) in edits.sorted(by: { $0.key < $1.key }) {
			try handle.seek(toOffset: UInt64(offset))
			try handle.write(contentsOf: [byte])
		}
		edits.removeAll()
		load()
	}

	// MARK: Searching

	static func bytes(fromHex text: String) -> [UInt8]? {
		let digits = text.filter(\.isHexDigit).compactMap(\.hexDigitValue)
		guard !digits.isEmpty, digits.count.isMultiple(of: 2) else { return nil }
		return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
	}

	func clearMatch() {
		_search?.cancel()
		isSearching = false
		match = nil
	}

	func find(_ needle: Data, forward: Bool, onMissing: @escaping @MainActor () -> Void) {
		guard let data, !needle.isEmpty else { return }
		let current = match?.lowerBound
		_search?.cancel()
		isSearching = true

		_search = Task.detached(priority: .userInitiated) { [weak self] in
			let found = forward
				? Self._first(needle, in: data, from: current.map { $0 + 1 } ?? 0) ?? Self._first(needle, in: data, from: 0)
				: Self._last(needle, in: data, before: current ?? data.count) ?? Self._last(needle, in: data, before: data.count)
			guard !Task.isCancelled else { return }
			await self?._finish(found.map { $0..<($0 + needle.count) }, onMissing: onMissing)
		}
	}

	private func _finish(_ found: Range<Int>?, onMissing: @MainActor () -> Void) {
		isSearching = false
		match = found
		if let found { scrollTarget = found.lowerBound } else { onMissing() }
	}

	// Data.range(of:) takes half a minute on a few hundred megabytes, memmem a fraction of a second
	nonisolated private static let _chunk = 1 << 22

	nonisolated private static func _first(_ needle: Data, in data: Data, from start: Int) -> Int? {
		var low = start
		while low < data.count, !Task.isCancelled {
			if let found = _match(needle, in: data, low..<min(low + _chunk, data.count)) { return found }
			low += _chunk
		}
		return nil
	}

	nonisolated private static func _last(_ needle: Data, in data: Data, before end: Int) -> Int? {
		var high = end
		while high > 0, !Task.isCancelled {
			let low = max(0, high - _chunk)
			var last: Int?
			while let found = _match(needle, in: data, (last.map { $0 + 1 } ?? low)..<high) { last = found }
			if let last { return last }
			high = low
		}
		return nil
	}

	/// First match that starts inside `starts`, it may run past the end of the range
	nonisolated private static func _match(_ needle: Data, in data: Data, _ starts: Range<Int>) -> Int? {
		let end = min(starts.upperBound + needle.count - 1, data.count)
		guard starts.lowerBound < end else { return nil }
		return data.withUnsafeBytes { haystack in
			needle.withUnsafeBytes { pattern in
				guard let base = haystack.baseAddress, let bytes = pattern.baseAddress else { return nil }
				return memmem(base + starts.lowerBound, end - starts.lowerBound, bytes, pattern.count).map { UnsafeRawPointer($0) - base }
			}
		}
	}
}
