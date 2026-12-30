//
//  SyscallTracer.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// Works out which kernel call each `svc` makes, input is untrusted arm64 code
struct SyscallTracer {
	enum Call: Hashable {
		/// Negative for Mach traps
		case number(Int)
		case hidden

		/// Zero only says that the number is in x0
		init(_ number: Int?, indirect: Int? = nil) {
			self = (number == 0 ? indirect : number).flatMap { $0 == 0 ? nil : .number($0) } ?? .hidden
		}
	}

	private struct Wrapper {
		enum Argument {
			case register(UInt32)
			/// Offset from the stack pointer, Go passes everything there
			case stack(UInt32)
		}

		let entry: Int
		let argument: Argument
	}

	private static let _lookback = 16
	private static let _decoyLookback = 64

	/// What compilers never emit but obfuscators do: a function returning its own return address
	private static let _returnsCaller: [UInt32] = [0xd10043ff, 0xa9007bfd, 0xf94007e0, 0xa9407bfd, 0x910043ff, 0xd65f03c0]

	/// How Go functions with a frame start: str x30, [sp, #-16]! / stur x29, [sp, #-8] / sub x29, sp, #8
	private static let _goPrologue: [UInt32] = [0xf81f0ffe, 0xf81f83fd, 0xd10023fd]

	private let _bytes: UnsafeRawBufferPointer
	private let _code: Range<Int>

	/// `code` has to start on an instruction
	init(bytes: UnsafeRawBufferPointer, code: Range<Int>) {
		_bytes = bytes
		_code = code
	}

	/// Calls the code provably jumps over are left out
	func trace(_ offsets: [Int]) -> [Int: Set<Call>] {
		var result: [Int: Set<Call>] = [:]
		var wrappers: [Int: (call: Int, argument: Wrapper.Argument)] = [:]
		var decoys: [Int: Int] = [:]

		for offset in offsets {
			switch _origin(of: offset) {
			case .call(let call): result[offset] = [call]
			case .wrapper(let wrapper): wrappers[wrapper.entry] = (offset, wrapper.argument)
			case .unknown:
				guard let start = _skippedStart(of: offset) else { result[offset] = [.hidden]; continue }
				for position in stride(from: start, through: offset, by: 4) { decoys[position] = offset }
			}
		}
		guard !wrappers.isEmpty || !decoys.isEmpty else { return result }

		for position in stride(from: _code.lowerBound, to: _code.upperBound - 3, by: 4) {
			guard let target = _target(of: _word(position), at: position) else { continue }
			// Something still jumps there, so it isn't dead code
			if let offset = decoys[target] { result[offset] = [.hidden] }
			if let wrapper = wrappers[target] {
				let call = Call(_constant(for: wrapper.argument, before: position))
				result[wrapper.call, default: []].insert(call)
			}
		}
		for (_, wrapper) in wrappers where result[wrapper.call] == nil { result[wrapper.call] = [.hidden] }
		return result
	}

	// MARK: Number

	private enum _Origin {
		case call(Call)
		case wrapper(Wrapper)
		case unknown
	}

	private func _origin(of offset: Int) -> _Origin {
		for step in 1...Self._lookback {
			let position = offset - step * 4
			guard position >= _code.lowerBound else { return .unknown }
			let word = _word(position)

			if let value = _immediate(word, register: 16) { return .call(Call(value, indirect: _constant(in: 0, before: offset))) }
			// mov x16, xN
			if word & 0x7fe0ffff == 0x2a0003f0 {
				let register = word >> 16 & 31
				if let value = _constant(in: register, before: position) { return .call(Call(value, indirect: _constant(in: 0, before: offset))) }
				guard position > _code.lowerBound, _endsFlow(_word(position - 4)) else { return .call(.hidden) }
				return .wrapper(Wrapper(entry: position, argument: .register(register)))
			}
			// ldr x16, [sp, #slot]
			if word & 0xffc003ff == 0xf94003f0 {
				return _goWrapper(loadingAt: position, slot: (word >> 10 & 0xfff) * 8).map(_Origin.wrapper) ?? .call(.hidden)
			}
			if _writes(word, register: 16) { return .call(.hidden) }
			if _endsFlow(word) || word & 0xffe0001f == 0xd4000001 { return .unknown }
		}
		return .unknown
	}

	private func _goWrapper(loadingAt position: Int, slot: UInt32) -> Wrapper? {
		func isStart(_ offset: Int) -> Bool {
			offset > _code.lowerBound && (_word(offset - 4) == 0 || _endsFlow(_word(offset - 4)))
		}
		if isStart(position) { return Wrapper(entry: position, argument: .stack(slot)) }

		// The frame moves the stack by 16, then the scheduler is told about the call
		let entry = position - (Self._goPrologue.count + 1) * 4
		guard
			slot >= 16, isStart(entry), _isCall(_word(position - 4)),
			Self._goPrologue.enumerated().allSatisfy({ _word(entry + $0.offset * 4) == $0.element })
		else { return nil }
		return Wrapper(entry: entry, argument: .stack(slot - 16))
	}

	private func _constant(for argument: Wrapper.Argument, before offset: Int) -> Int? {
		switch argument {
		case .register(let register): _constant(in: register, before: offset)
		case .stack(let slot): _constant(onStack: slot, before: offset)
		}
	}

	private func _constant(onStack slot: UInt32, before offset: Int) -> Int? {
		for step in 1...Self._lookback {
			let position = offset - step * 4
			guard position >= _code.lowerBound else { return nil }
			let word = _word(position)

			// str xN, [sp, #slot]
			if word & 0xffc003e0 == 0xf90003e0 {
				if (word >> 10 & 0xfff) * 8 == slot { return word & 31 == 31 ? 0 : _constant(in: word & 31, before: position) }
				continue
			}
			let isLoad = word >> 26 & 0xf == 0xe && word >> 24 & 3 == 1 && word >> 22 & 3 != 0
			let isMemory = word >> 27 & 1 == 1 && word >> 25 & 1 == 0
			let movesStack = word & 0x7f00001f == 0x1100001f || word & 0x7f00001f == 0x5100001f
			if (isMemory && !isLoad) || movesStack || _endsFlow(word) || _isCall(word) { return nil }
		}
		return nil
	}

	private func _constant(in register: UInt32, before offset: Int) -> Int? {
		for step in 1...Self._lookback {
			let position = offset - step * 4
			guard position >= _code.lowerBound else { return nil }
			let word = _word(position)
			if let value = _immediate(word, register: register) { return value }
			if _writes(word, register: register) || _endsFlow(word) || _isCall(word) { return nil }
		}
		return nil
	}

	/// movz or movn without a shift
	private func _immediate(_ word: UInt32, register: UInt32) -> Int? {
		switch word & 0x7fe0001f {
		case 0x52800000 | register: Int(word >> 5 & 0xffff)
		case 0x12800000 | register: ~Int(word >> 5 & 0xffff)
		default: nil
		}
	}

	// MARK: Decoys

	/// Where the dead code around `offset` starts, when a computed `br` lands past it
	private func _skippedStart(of offset: Int) -> Int? {
		for step in 1...Self._decoyLookback {
			let jump = offset - step * 4
			guard jump - 16 >= _code.lowerBound else { return nil }
			let branch = _word(jump)
			guard branch & 0xfffffc1f == 0xd61f0000 else { continue }

			let register = branch >> 5 & 31
			guard let add = (1...2).map({ jump - $0 * 4 }).first(where: { _word($0) & 0xffc0001f == 0x91000000 | register }) else { continue }
			guard let call = (1...2).map({ add - $0 * 4 }).first(where: { _isCall(_word($0)) }) else { continue }
			guard let callee = _target(of: _word(call), at: call), _returnsCaller(callee) else { continue }

			let landing = call + 4 + Int(_word(add) >> 10 & 0xfff)
			guard landing > offset else { continue }

			var start = offset
			while start - 4 > jump, !_endsFlow(_word(start - 4)) { start -= 4 }
			return start
		}
		return nil
	}

	private func _returnsCaller(_ offset: Int) -> Bool {
		guard offset >= _code.lowerBound, offset + Self._returnsCaller.count * 4 <= _code.upperBound else { return false }
		return Self._returnsCaller.enumerated().allSatisfy { _word(offset + $0.offset * 4) == $0.element }
	}

	// MARK: Instructions

	private func _word(_ offset: Int) -> UInt32 {
		_bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
	}

	private func _isCall(_ word: UInt32) -> Bool { word >> 26 == 0x25 }

	/// b, br, ret and brk
	private func _endsFlow(_ word: UInt32) -> Bool {
		word >> 26 == 0x05 || word & 0xfffffc1f == 0xd61f0000 || word & 0xfffffc1f == 0xd65f0000 || word & 0xffe0001f == 0xd4200000
	}

	/// Where a direct branch or adr points
	private func _target(of word: UInt32, at offset: Int) -> Int? {
		func signed(_ value: UInt32, _ bits: UInt32) -> Int { Int(Int32(bitPattern: value << (32 - bits)) >> (32 - bits)) }

		if word >> 26 & 0x1f == 0x05 { return offset + signed(word, 26) * 4 }
		if word >> 24 == 0x54 || word >> 25 & 0x3f == 0x1a { return offset + signed(word >> 5 & 0x7ffff, 19) * 4 }
		if word >> 25 & 0x3f == 0x1b { return offset + signed(word >> 5 & 0x3fff, 14) * 4 }
		if word & 0x9f000000 == 0x10000000 { return offset + signed((word >> 5 & 0x7ffff) << 2 | word >> 29 & 3, 21) }
		return nil
	}

	private func _writes(_ word: UInt32, register: UInt32) -> Bool {
		let destination = word & 31
		switch word >> 25 & 0xf {
		case 0x8, 0x9, 0x5, 0xd:
			return destination == register
		case 0x4, 0x6, 0xc, 0xe:
			guard word >> 26 & 1 == 0 else { return false }
			switch word >> 27 & 7 {
			case 3: return destination == register
			case 5: return word >> 22 & 1 == 1 && (destination == register || word >> 10 & 31 == register)
			case 7: return word >> 22 & 3 != 0 && destination == register
			default: return false
			}
		default:
			return false
		}
	}
}
