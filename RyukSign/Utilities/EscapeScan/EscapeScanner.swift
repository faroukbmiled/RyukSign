//
//  EscapeScanner.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import CryptoKit

enum EscapeScanner {
	struct Target {
		let url: URL
		let label: String
	}

	struct Progress {
		let done: Int
		let total: Int
	}

	enum Scope: String, CaseIterable, LocalizedDescribable {
		case all, libraries, apps

		var localizedDescription: String {
			switch self {
			case .all: .localized("All Binaries")
			case .libraries: .localized("Libraries Only")
			case .apps: .localized("App Only")
			}
		}
	}

	private static let _maxLocations = 3
	/// iOS compiles these itself, apps only ship one to feed the Neural Engine by hand
	private static let _engineModelMagic: UInt32 = 0xbeefface

	/// Trusted slices are skipped, an all-trusted binary counts as allowed
	static func scan(
		_ targets: [Target],
		scope: Scope,
		rawSyscalls: Bool,
		trusted: Set<EscapeFingerprint> = [],
		progress: @escaping @Sendable (Progress) -> Void = { _ in }
	) throws -> EscapeReport {
		guard targets.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) }) else { throw CocoaError(.fileNoSuchFile) }
		let binaries = targets.flatMap { target in
			_binaries(under: target.url).compactMap { url -> (URL, String, EscapeBinaryReport.Kind)? in
				let kind = _kind(of: url)
				let isApp = kind == .app || kind == .appExtension
				guard scope == .all || (scope == .apps) == isApp else { return nil }
				return (url, _label(for: url, in: target), kind)
			}
		}

		let trustedSizes = Set(trusted.map(\.size))
		var reports: [EscapeBinaryReport] = []
		var allowed = 0

		for (index, (url, path, kind)) in binaries.enumerated() {
			try Task.checkCancellation()
			progress(Progress(done: index, total: binaries.count))

			switch _scanBinary(url, path: path, kind: kind, rawSyscalls: rawSyscalls, trusted: trusted, trustedSizes: trustedSizes) {
			case .allowed: allowed += 1
			case .report(let report): reports.append(report)
			case .clean: break
			}
		}
		progress(Progress(done: binaries.count, total: binaries.count))

		return EscapeReport(scanned: binaries.count, allowed: allowed, binaries: reports)
	}

	static func fingerprints(of url: URL) -> [EscapeFingerprint] {
		guard let file = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
		return file.withUnsafeBytes { _fingerprints($0) }
	}

	// MARK: Discovery

	private static func _binaries(under root: URL) -> [URL] {
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else { return [] }
		guard isDirectory.boolValue else { return _isScannable(root) ? [root] : [] }

		let keys: [URLResourceKey] = [.isRegularFileKey]
		guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }

		return walker.compactMap { item in
			guard
				let url = item as? URL,
				(try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true,
				_isScannable(url)
			else { return nil }
			return url
		}
	}

	// Magic bytes, not extensions: code loads from any file name
	private static func _isScannable(_ url: URL) -> Bool {
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
		let magic = head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
		return [0xfeedfacf, 0xbebafeca, 0xbfbafeca, _engineModelMagic].contains(magic)
	}

	private static func _kind(of url: URL) -> EscapeBinaryReport.Kind {
		let bundle = url.deletingLastPathComponent()
		let bundleType = bundle.pathExtension.lowercased()

		if ["app", "appex"].contains(bundleType),
		   NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist"))?["CFBundleExecutable"] as? String == url.lastPathComponent {
			return bundleType == "appex" ? .appExtension : .app
		}
		if bundleType == "framework" { return .framework }

		switch url.pathExtension.lowercased() {
		case "dylib", "so": return .library
		case "": return .helper
		default: return .disguised
		}
	}

	private static func _label(for url: URL, in target: Target) -> String {
		let root = target.url.standardizedFileURL.path
		let path = url.standardizedFileURL.path
		let relative = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : url.lastPathComponent
		guard !target.label.isEmpty else { return relative }
		return relative.isEmpty || path == root ? target.label : "\(target.label)/\(relative)"
	}

	// MARK: Binary

	private enum _Outcome {
		case clean, allowed
		case report(EscapeBinaryReport)
	}

	private static func _scanBinary(
		_ url: URL,
		path: String,
		kind: EscapeBinaryReport.Kind,
		rawSyscalls: Bool,
		trusted: Set<EscapeFingerprint>,
		trustedSizes: Set<Int>
	) -> _Outcome {
		guard let file = try? Data(contentsOf: url, options: .alwaysMapped) else { return .clean }

		return file.withUnsafeBytes { bytes -> _Outcome in
			if bytes.count >= 4, bytes.loadUnaligned(as: UInt32.self) == _engineModelMagic {
				let finding = EscapeFinding(rule: .kernel, details: [.localized("Ready made Neural Engine model")])
				return .report(EscapeBinaryReport(path: path, kind: .engineModel, findings: [finding], encrypted: false, fingerprints: []))
			}

			var details: [EscapeRule: [String]] = [:]
			var encrypted = false
			var scannedSlices = 0
			var trustedSlices = 0

			for slice in MachOImage.slices(in: bytes) {
				guard let image = MachOImage(bytes: bytes, slice: slice) else { continue }
				scannedSlices += 1

				if let ranges = _contentRanges(image, bytes: bytes), trustedSizes.contains(_size(ranges)) {
					let fingerprint = _fingerprint(ranges, of: image, bytes: bytes)
					if trusted.contains(fingerprint) || trusted.contains(.init(size: fingerprint.size, digest: fingerprint.digest)) {
						trustedSlices += 1
						continue
					}
				}
				encrypted = encrypted || image.encrypted

				// Whole slice so nothing hides outside declared sections
				let matches = _needles.matches(in: bytes, range: slice, place: image.place(of:))
				for match in matches.sorted(by: { $0.place == "__LINKEDIT" && $1.place != "__LINKEDIT" }) {
					let line: String = match.place == "__LINKEDIT"
						? .localized("Imports %@", arguments: match.needle)
						: .localized("Mentions %@ in %@", arguments: match.needle, match.place)
					details[match.rule, default: []].append(line)
				}
				// Slices share code, one summary is enough
				if rawSyscalls, !image.encrypted, Set(details.keys).isDisjoint(with: [.sandboxSyscalls, .hiddenSyscalls, .rawSyscalls]) {
					for (rule, summary) in _syscalls(in: image, bytes: bytes) { details[rule] = [summary] }
				}
			}

			if scannedSlices > 0, trustedSlices == scannedSlices { return .allowed }

			let findings = (EscapeRule.all + [.sandboxSyscalls, .hiddenSyscalls, .rawSyscalls]).compactMap { rule in
				details[rule].map { lines in
					EscapeFinding(rule: rule, details: lines.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
				}
			}
			guard !findings.isEmpty || encrypted else { return .clean }

			return .report(EscapeBinaryReport(
				path: path,
				kind: kind,
				findings: findings,
				encrypted: encrypted,
				fingerprints: findings.isEmpty ? [] : _fingerprints(bytes)
			))
		}
	}

	private static let _svcMask: UInt32 = 0xffe0001f
	private static let _svc: UInt32 = 0xd4000001
	private static let _svc80: UInt32 = 0xd4001001

	/// All executable bytes, code can sit outside code sections
	private static func _syscalls(in image: MachOImage, bytes: UnsafeRawBufferPointer) -> [EscapeRule: String] {
		var counts: [EscapeRule: Int] = [:]
		var locations: [EscapeRule: [String]] = [:]

		for segment in image.segments where segment.executable {
			let start = max(segment.range.lowerBound, image.commandsEnd)
			let first = start + (4 - (start - image.slice.lowerBound) % 4) % 4
			guard first < segment.range.upperBound else { continue }

			let offsets = stride(from: first, to: segment.range.upperBound - 3, by: 4).filter { offset in
				let word = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
				// The kernel ignores the immediate, outside code only svc #0x80 counts so data can't match
				guard word & _svcMask == _svc else { return false }
				return image.isCode(offset) || (word == _svc80 && !_isInData(offset, bytes: bytes, segment: segment.range))
			}
			guard !offsets.isEmpty else { continue }

			let calls = SyscallTracer(bytes: bytes, code: first..<segment.range.upperBound).trace(offsets)
			for (offset, call) in calls.sorted(by: { $0.key < $1.key }).flatMap({ entry in entry.value.map { (entry.key, $0) } }) {
				var name: String?
				if case .number(let number) = call { name = EscapeRule.sandboxSyscallNumbers[number] }
				let rule: EscapeRule = name != nil ? .sandboxSyscalls : call == .hidden ? .hiddenSyscalls : .rawSyscalls

				counts[rule, default: 0] += 1
				guard locations[rule, default: []].count < _maxLocations, let address = image.address(of: offset) else { continue }
				let hex = "0x" + String(address, radix: 16)
				let label = [name, image.symbol(at: address, in: bytes)].compactMap { $0 }.joined(separator: " in ")
				locations[rule, default: []].append(label.isEmpty ? hex : "\(hex) (\(label))")
			}
		}

		return counts.reduce(into: [:]) { result, entry in
			result[entry.key] = .localized("%lld found: %@", arguments: entry.value, locations[entry.key, default: []].joined(separator: ", "))
		}
	}

	/// The kernel would return to an undefined instruction, so these bytes never run
	private static func _isInData(_ offset: Int, bytes: UnsafeRawBufferPointer, segment: Range<Int>) -> Bool {
		guard offset - 4 >= segment.lowerBound, offset + 8 <= segment.upperBound else { return false }
		let previous = bytes.loadUnaligned(fromByteOffset: offset - 4, as: UInt32.self)
		let next = bytes.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self)
		// Newer chips run the vector instructions that share the first group
		let isUndefined = next >> 25 & 0xd == 1 || next >> 25 & 0xf == 0 && next >> 31 == 0
		return isUndefined && previous >> 27 & 3 == 0
	}

	// MARK: Fingerprints

	private static func _fingerprints(_ bytes: UnsafeRawBufferPointer) -> [EscapeFingerprint] {
		var fingerprints: [EscapeFingerprint] = []
		for slice in MachOImage.slices(in: bytes) {
			guard
				let image = MachOImage(bytes: bytes, slice: slice),
				let ranges = _contentRanges(image, bytes: bytes)
			else { return [] }
			fingerprints.append(_fingerprint(ranges, of: image, bytes: bytes))
		}
		return fingerprints
	}

	/// Without the header and `__LINKEDIT`, signing rewrites both. nil if the header padding isn't empty
	private static func _contentRanges(_ image: MachOImage, bytes: UnsafeRawBufferPointer) -> [Range<Int>]? {
		guard let firstSection = image.sections.map(\.range.lowerBound).min(), firstSection >= image.commandsEnd else { return nil }
		guard bytes[image.commandsEnd..<firstSection].allSatisfy({ $0 == 0 }) else { return nil }

		return image.segments.filter { $0.name != "__LINKEDIT" }.map { segment in
			segment.range.contains(firstSection) ? firstSection..<segment.range.upperBound : segment.range
		}
	}

	private static func _size(_ ranges: [Range<Int>]) -> Int {
		ranges.reduce(0) { $0 + $1.count }
	}

	private static func _fingerprint(_ ranges: [Range<Int>], of image: MachOImage, bytes: UnsafeRawBufferPointer) -> EscapeFingerprint {
		var links = image.links ?? 0..<0
		// Signing can pad the end
		while let last = links.last, bytes[last] == 0 { links = links.dropLast() }
		return EscapeFingerprint(size: _size(ranges), digest: _digest(ranges, bytes: bytes), links: _digest([links], bytes: bytes))
	}

	private static func _digest(_ ranges: [Range<Int>], bytes: UnsafeRawBufferPointer) -> String {
		var hasher = SHA256()
		for range in ranges {
			hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[range]))
		}
		return hasher.finalize().map { String(format: "%02x", $0) }.joined()
	}

	// MARK: Needles

	private static let _needles = NeedleSet(rules: EscapeRule.all)
}

/// One pass for all needles, indexed by their first two bytes
private struct NeedleSet {
	struct Match {
		let rule: EscapeRule
		let needle: String
		let place: String
	}

	private let _entries: [(rule: EscapeRule, needle: String, bytes: [UInt8])]
	private let _buckets: [UInt16: [Int]]
	private let _bitmap: [UInt64]

	init(rules: [EscapeRule]) {
		let entries = rules.flatMap { rule in rule.needles.map { (rule, $0, Array($0.utf8)) } }
		var buckets: [UInt16: [Int]] = [:]
		var bitmap = [UInt64](repeating: 0, count: 1024)
		for (index, entry) in entries.enumerated() {
			let key = UInt16(entry.2[0]) | UInt16(entry.2[1]) << 8
			buckets[key, default: []].append(index)
			bitmap[Int(key >> 6)] |= 1 << (key & 63)
		}
		_entries = entries
		_buckets = buckets
		_bitmap = bitmap
	}

	func matches(in bytes: UnsafeRawBufferPointer, range: Range<Int>, place: (Int) -> String) -> [Match] {
		guard range.count > 1, let base = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return [] }

		var found: [Match] = []
		var seen = Set<String>()
		var position = range.lowerBound
		let end = range.upperBound - 1

		while position < end {
			let key = UInt16(base[position]) | UInt16(base[position + 1]) << 8
			if _bitmap[Int(key >> 6)] & (1 << (key & 63)) != 0, let candidates = _buckets[key] {
				for index in candidates {
					let entry = _entries[index]
					guard
						entry.bytes.count <= range.upperBound - position,
						memcmp(base + position, entry.bytes, entry.bytes.count) == 0
					else { continue }

					let location = place(position)
					if seen.insert("\(index)|\(location)").inserted {
						found.append(Match(rule: entry.rule, needle: entry.needle, place: location))
					}
				}
			}
			position += 1
		}

		return found
	}
}
