//
//  MachOImage.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// Every range is bounds checked, input is untrusted
struct MachOImage {
	struct Segment {
		let name: String
		let address: UInt64
		let range: Range<Int>
		let executable: Bool
	}

	struct Section {
		let name: String
		let range: Range<Int>
		let isCode: Bool
	}

	let slice: Range<Int>
	private(set) var segments: [Segment] = []
	private(set) var sections: [Section] = []
	private(set) var encrypted = false
	private(set) var commandsEnd = 0
	private var _signature: Int?
	private var _symbols: Range<Int>?
	private var _strings: Range<Int>?

	private static let _arm64: UInt32 = 0x0100000c
	private static let _codeFlags: UInt32 = 0x80000400
	private static let _zerofillTypes: Set<UInt32> = [0x1, 0xc, 0x12]

	static func slices(in bytes: UnsafeRawBufferPointer) -> [Range<Int>] {
		let reader = _Reader(bytes: bytes)
		switch reader.u32be(0) {
		case 0xcafebabe, 0xcafebabf:
			let wide = reader.u32be(0) == 0xcafebabf
			let stride = wide ? 32 : 20
			let count = min(Int(reader.u32be(4) ?? 0), (bytes.count - 8) / stride)
			return (0..<max(count, 0)).compactMap { index in
				let entry = 8 + index * stride
				guard reader.u32be(entry) == _arm64 else { return nil }
				let offset = wide ? reader.u64be(entry + 8).flatMap { Int(exactly: $0) } : reader.u32be(entry + 8).map(Int.init)
				let size = wide ? reader.u64be(entry + 16).flatMap { Int(exactly: $0) } : reader.u32be(entry + 12).map(Int.init)
				guard let offset, let size else { return nil }
				return reader.range(offset, size)
			}
		case 0xcffaedfe:
			return reader.u32(4) == _arm64 ? [0..<bytes.count] : []
		default:
			return []
		}
	}

	init?(bytes: UnsafeRawBufferPointer, slice: Range<Int>) {
		self.slice = slice
		let reader = _Reader(bytes: bytes, base: slice.lowerBound, limit: slice.upperBound)
		guard reader.u32(0) == 0xfeedfacf, let commands = reader.u32(16), let commandsSize = reader.u32(20) else { return nil }
		commandsEnd = min(slice.lowerBound + 32 + Int(commandsSize), slice.upperBound)

		var cursor = 32
		for _ in 0..<min(commands, 4096) {
			guard let command = reader.u32(cursor), let size = reader.u32(cursor + 4).map(Int.init), size >= 8 else { break }

			switch command {
			case 0x19: _readSegment(reader, at: cursor)
			case 0x2:
				if let symoff = reader.u32(cursor + 8), let nsyms = reader.u32(cursor + 12),
				   let stroff = reader.u32(cursor + 16), let strsize = reader.u32(cursor + 20) {
					_symbols = reader.range(Int(symoff), Int(nsyms) * 16)
					_strings = reader.range(Int(stroff), Int(strsize))
				}
			case 0x1d:
				_signature = reader.u32(cursor + 8).map { slice.lowerBound + Int($0) }
			case 0x2c:
				encrypted = (reader.u32(cursor + 16) ?? 0) != 0
			default: break
			}
			cursor += size
		}
	}

	private mutating func _readSegment(_ reader: _Reader, at cursor: Int) {
		let name = reader.name(cursor + 8)
		guard
			let address = reader.u64(cursor + 24),
			let offset = reader.u64(cursor + 40).flatMap({ Int(exactly: $0) }),
			let size = reader.u64(cursor + 48).flatMap({ Int(exactly: $0) }),
			let protection = reader.u32(cursor + 60),
			let range = reader.range(offset, size)
		else { return }

		segments.append(Segment(name: name, address: address, range: range, executable: protection & 0x4 != 0))

		let count = min(Int(reader.u32(cursor + 64) ?? 0), 1024)
		for index in 0..<count {
			let header = cursor + 72 + index * 80
			guard
				let size = reader.u64(header + 40).flatMap({ Int(exactly: $0) }),
				let offset = reader.u32(header + 48),
				let flags = reader.u32(header + 64),
				offset != 0,
				!Self._zerofillTypes.contains(flags & 0xff),
				let range = reader.range(Int(offset), size)
			else { continue }

			sections.append(Section(name: reader.name(header), range: range, isCode: flags & Self._codeFlags != 0))
		}
	}

	/// `__LINKEDIT` up to the signature, which is all signing touches there
	var links: Range<Int>? {
		guard let range = segments.first(where: { $0.name == "__LINKEDIT" })?.range else { return nil }
		return range.lowerBound..<min(max(_signature ?? range.upperBound, range.lowerBound), range.upperBound)
	}

	func place(of offset: Int) -> String {
		sections.first { $0.range.contains(offset) }?.name
			?? segments.first { $0.range.contains(offset) }?.name
			?? "header"
	}

	func isCode(_ offset: Int) -> Bool {
		sections.contains { $0.isCode && $0.range.contains(offset) }
	}

	func address(of offset: Int) -> UInt64? {
		segments.first { $0.range.contains(offset) }.flatMap { segment in
			let sum = segment.address.addingReportingOverflow(UInt64(offset - segment.range.lowerBound))
			return sum.overflow ? nil : sum.partialValue
		}
	}

	func symbol(at address: UInt64, in bytes: UnsafeRawBufferPointer) -> String? {
		guard let symbols = _symbols, let strings = _strings else { return nil }
		let reader = _Reader(bytes: bytes)

		var best: (value: UInt64, index: UInt32)?
		for entry in stride(from: symbols.lowerBound, to: symbols.upperBound - 15, by: 16) {
			guard
				let type = reader.u8(entry + 4), type & 0xe0 == 0, type & 0x0e == 0x0e,
				let value = reader.u64(entry + 8), value <= address, value > (best?.value ?? 0),
				let index = reader.u32(entry)
			else { continue }
			best = (value, index)
		}

		guard let best, Int(best.index) < strings.count else { return nil }
		return reader.cString(strings.lowerBound + Int(best.index), limit: strings.upperBound)
			.map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }
	}
}

private struct _Reader {
	let bytes: UnsafeRawBufferPointer
	var base = 0
	var limit: Int

	init(bytes: UnsafeRawBufferPointer, base: Int = 0, limit: Int? = nil) {
		self.bytes = bytes
		self.base = base
		self.limit = min(limit ?? bytes.count, bytes.count)
	}

	func range(_ offset: Int, _ size: Int) -> Range<Int>? {
		guard offset >= 0, size > 0, offset < limit - base, size <= limit - base - offset else { return nil }
		return (base + offset)..<(base + offset + size)
	}

	func u8(_ offset: Int) -> UInt8? {
		range(offset, 1).map { bytes[$0.lowerBound] }
	}

	func u32(_ offset: Int) -> UInt32? {
		range(offset, 4).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0.lowerBound, as: UInt32.self)) }
	}

	func u64(_ offset: Int) -> UInt64? {
		range(offset, 8).map { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: $0.lowerBound, as: UInt64.self)) }
	}

	func u32be(_ offset: Int) -> UInt32? { u32(offset).map(\.byteSwapped) }
	func u64be(_ offset: Int) -> UInt64? { u64(offset).map(\.byteSwapped) }

	func name(_ offset: Int) -> String {
		cString(base + offset, limit: base + offset + 16) ?? ""
	}

	/// Absolute file offsets
	func cString(_ start: Int, limit: Int) -> String? {
		let end = min(limit, self.limit)
		guard start >= base, start < end else { return nil }
		var cursor = start
		while cursor < end, bytes[cursor] != 0 { cursor += 1 }
		return String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<cursor]), as: UTF8.self)
	}
}
