//
//  TweakConverter.swift
//  RyukSign
//
//  Real deb <-> dylib conversion, fully on-device:
//  - deb -> dylib extracts the contained .dylib(s) (plus companion filter
//    .plist) out of data.tar and reads the package metadata from control.
//  - dylib -> deb packages the dylib (plus companion/generated filter
//    .plist) into a valid Debian archive: ar(debian-binary,
//    control.tar.gz, data.tar.gz) with ustar payloads.
//

import Foundation
import CryptoKit
import SWCompression
import OSLog

struct DebMetadata: Equatable {
	var package: String?
	var name: String?
	var version: String?
	var architecture: String?
	var description: String?
	var maintainer: String?
	var depends: String?
	var section: String?
}

enum TweakConverterError: Error, LocalizedError {
	case notADeb
	case noDylibInside
	case notADylib(String)
	case packagingFailed(String)

	var errorDescription: String? {
		switch self {
		case .notADeb:
			return "This file is not a valid .deb package."
		case .noDylibInside:
			return "No .dylib was found inside this .deb."
		case .notADylib(let name):
			return "\(name) is not a Mach-O dylib."
		case .packagingFailed(let message):
			return message
		}
	}
}

enum TweakConverter {
	private static let _fm = FileManager.default

	// MARK: - deb -> dylib

	/// Extracts every .dylib in the deb (with its companion filter .plist
	/// when present) into `directory`. Returns the extracted files
	/// (dylibs first, then plists) and the control metadata, if readable.
	static func dylibs(fromDeb deb: URL, into directory: URL) async throws -> (files: [URL], metadata: DebMetadata?) {
		let members = try await AR(with: deb).extract()
		guard members.contains(where: { _memberName($0.name).hasPrefix("data.tar") }) else {
			throw TweakConverterError.notADeb
		}

		let work = _fm.uniqueTemporaryDirectory("DebConvert")
		try _fm.createDirectoryIfNeeded(at: work)
		defer { try? _fm.removeItem(at: work) }
		try _fm.createDirectoryIfNeeded(at: directory)

		var metadata: DebMetadata?
		if let control = members.first(where: { _memberName($0.name).hasPrefix("control.tar") }),
		   let root = try? _extractMember(control, into: work.appendingPathComponent("control")),
		   let controlFile = _findFile(named: "control", in: root),
		   let text = try? String(contentsOf: controlFile, encoding: .utf8) {
			metadata = _parseControl(text)
		}

		guard let data = members.first(where: { _memberName($0.name).hasPrefix("data.tar") }) else {
			throw TweakConverterError.notADeb
		}
		let root = try _extractMember(data, into: work.appendingPathComponent("data"))

		var dylibs: [URL] = []
		var plists: [URL] = []
		var taken = Set<String>()
		for source in _findFiles(pathExtension: "dylib", in: root) {
			let name = _uniqueName(source.lastPathComponent, taken: &taken)
			let dest = directory.appendingPathComponent(name)
			try _fm.copyItem(at: source, to: dest)
			dylibs.append(dest)

			// Companion MobileSubstrate filter plist, same basename.
			let plist = source.deletingPathExtension().appendingPathExtension("plist")
			if _fm.fileExists(atPath: plist.path) {
				let plistName = _uniqueName(plist.lastPathComponent, taken: &taken)
				let plistDest = directory.appendingPathComponent(plistName)
				try _fm.copyItem(at: plist, to: plistDest)
				plists.append(plistDest)
			}
		}
		guard !dylibs.isEmpty else { throw TweakConverterError.noDylibInside }
		return (dylibs + plists, metadata)
	}

	// MARK: - dylib -> deb

	/// Packages `dylib` into a valid .deb in `directory` and returns it.
	/// `companionPlist` is used verbatim as the filter plist when given,
	/// otherwise a default UIKit filter is generated. Metadata fields are
	/// preserved into the control file when provided.
	static func deb(
		fromDylib dylib: URL,
		companionPlist: URL? = nil,
		metadata: DebMetadata? = nil,
		name: String,
		version: String = "1.0",
		into directory: URL
	) throws -> URL {
		let dylibData = try Data(contentsOf: dylib)
		guard _isMachO(dylibData) else {
			throw TweakConverterError.notADylib(dylib.lastPathComponent)
		}
		try _fm.createDirectoryIfNeeded(at: directory)

		let baseName = dylib.deletingPathExtension().lastPathComponent
		let displayName = metadata?.name ?? (name.isEmpty ? baseName : name)
		let package = metadata?.package ?? "com.wasmsign.\(_sanitizedPackageComponent(baseName))"
		let version = _sanitizedVersion(metadata?.version ?? version)
		let architecture = metadata?.architecture ?? "iphoneos-arm64"
		// Rootless layout for modern arm64 packages, classic layout otherwise.
		let prefix = architecture == "iphoneos-arm" ? "" : "var/jb/"
		let dynamicLibraries = "\(prefix)Library/MobileSubstrate/DynamicLibraries"

		let plistData: Data
		if let companionPlist, let data = try? Data(contentsOf: companionPlist) {
			plistData = data
		} else {
			plistData = _defaultFilterPlist()
		}

		let dataEntries: [(path: String, data: Data, mode: Int)] = [
			("./\(dynamicLibraries)/\(baseName).dylib", dylibData, 0o755),
			("./\(dynamicLibraries)/\(baseName).plist", plistData, 0o644),
		]
		let dataTar = _tar(entries: dataEntries)

		let installedSize = max(1, (dylibData.count + plistData.count + 1023) / 1024)
		var control = """
		Package: \(package)
		Name: \(displayName)
		Version: \(version)
		Architecture: \(architecture)
		Description: \(metadata?.description ?? "\(displayName) tweak")
		Maintainer: \(metadata?.maintainer ?? "WasmSign")
		Section: \(metadata?.section ?? "Tweaks")
		Depends: \(metadata?.depends ?? "mobilesubstrate")
		Installed-Size: \(installedSize)

		"""
		if !control.hasSuffix("\n") { control += "\n" }

		let md5sums = dataEntries.map { entry in
			let digest = Insecure.MD5.hash(data: entry.data)
				.map { String(format: "%02x", $0) }.joined()
			return "\(digest)  \(String(entry.path.dropFirst(2)))"
		}.joined(separator: "\n") + "\n"

		let controlTar = _tar(entries: [
			("./control", Data(control.utf8), 0o644),
			("./md5sums", Data(md5sums.utf8), 0o644),
		])

		let archive = _ar(members: [
			("debian-binary", Data("2.0\n".utf8)),
			("control.tar.gz", try GzipArchive.archive(data: controlTar)),
			("data.tar.gz", try GzipArchive.archive(data: dataTar)),
		])

		let fileName = "\(package)_\(version)_\(architecture).deb"
		let dest = directory.appendingPathComponent(fileName)
		try archive.write(to: dest, options: .atomic)
		return dest
	}

	// MARK: - deb member extraction

	private static func _memberName(_ raw: String) -> String {
		raw.hasSuffix("/") ? String(raw.dropLast()) : raw
	}

	/// Writes an ar member to disk and unpacks it (decompress, then untar),
	/// returning the extracted directory. Plain .tar members unpack in one
	/// step; compressed ones need two.
	private static func _extractMember(_ member: ARFileModel, into directory: URL) throws -> URL {
		try _fm.createDirectoryIfNeeded(at: directory)
		var file = directory.appendingPathComponent(_memberName(member.name))
		try member.content.write(to: file)
		for _ in 0..<2 {
			if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
				return file
			}
			try extractFile(at: &file)
		}
		return file
	}

	private static func _findFile(named name: String, in root: URL) -> URL? {
		_walk(root).first { $0.lastPathComponent == name }
	}

	private static func _findFiles(pathExtension ext: String, in root: URL) -> [URL] {
		_walk(root)
			.filter { $0.pathExtension.lowercased() == ext }
			.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
	}

	private static func _walk(_ root: URL) -> [URL] {
		guard let enumerator = _fm.enumerator(
			at: root,
			includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
			options: []
		) else { return [] }
		var result: [URL] = []
		for case let url as URL in enumerator {
			let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
			if values?.isSymbolicLink == true { continue }
			if values?.isDirectory != true { result.append(url) }
		}
		return result
	}

	private static func _uniqueName(_ desired: String, taken: inout Set<String>) -> String {
		guard taken.contains(desired.lowercased()) else {
			taken.insert(desired.lowercased())
			return desired
		}
		let url = URL(fileURLWithPath: desired)
		let ext = url.pathExtension
		let base = url.deletingPathExtension().lastPathComponent
		var n = 2
		while true {
			let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
			if !taken.contains(candidate.lowercased()) {
				taken.insert(candidate.lowercased())
				return candidate
			}
			n += 1
		}
	}

	// MARK: - control parsing

	private static func _parseControl(_ text: String) -> DebMetadata {
		var fields: [String: String] = [:]
		var currentKey: String?
		for line in text.components(separatedBy: .newlines) {
			if line.hasPrefix(" ") || line.hasPrefix("\t") {
				if let key = currentKey {
					fields[key, default: ""] += "\n" + line.trimmingCharacters(in: .whitespaces)
				}
				continue
			}
			guard let colon = line.firstIndex(of: ":") else { continue }
			let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
			let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
			fields[key] = value
			currentKey = key
		}
		return DebMetadata(
			package: fields["package"],
			name: fields["name"],
			version: fields["version"],
			architecture: fields["architecture"],
			description: fields["description"],
			maintainer: fields["maintainer"],
			depends: fields["depends"],
			section: fields["section"]
		)
	}

	// MARK: - Packaging helpers

	private static func _isMachO(_ data: Data) -> Bool {
		guard data.count >= 4 else { return false }
		let magic = [UInt8](data.prefix(4))
		// 32/64-bit Mach-O both endian orders + fat binaries.
		return magic == [0xFE, 0xED, 0xFA, 0xCE]
			|| magic == [0xCE, 0xFA, 0xED, 0xFE]
			|| magic == [0xFE, 0xED, 0xFA, 0xCF]
			|| magic == [0xCF, 0xFA, 0xED, 0xFE]
			|| magic == [0xCA, 0xFE, 0xBA, 0xBE]
			|| magic == [0xBE, 0xBA, 0xFE, 0xCA]
	}

	private static func _defaultFilterPlist() -> Data {
		let plist: [String: Any] = ["Filter": ["Bundles": ["com.apple.UIKit"]]]
		return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
			?? Data()
	}

	private static func _sanitizedPackageComponent(_ raw: String) -> String {
		let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-+"))
		let cleaned = raw.lowercased().unicodeScalars
			.map { allowed.contains($0) ? Character($0) : "-" }
		let joined = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
		return joined.isEmpty ? "tweak" : joined
	}

	private static func _sanitizedVersion(_ raw: String) -> String {
		let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".+-~:"))
		let cleaned = String(raw.unicodeScalars.filter { allowed.contains($0) })
		return cleaned.isEmpty ? "1.0" : cleaned
	}

	/// Minimal ustar writer (regular files only, parent dirs implicit).
	private static func _tar(entries: [(path: String, data: Data, mode: Int)]) -> Data {
		var archive = Data()
		let mtime = Int(Date().timeIntervalSince1970)
		for entry in entries {
			var header = [UInt8](repeating: 0, count: 512)
			func put(_ string: String, at offset: Int, length: Int) {
				for (i, byte) in Array(string.utf8.prefix(length)).enumerated() {
					header[offset + i] = byte
				}
			}
			func putOctal(_ value: Int, at offset: Int, length: Int) {
				put(String(format: "%0\(length - 1)o", value), at: offset, length: length - 1)
			}
			// ustar name/prefix split for paths over 100 bytes.
			var name = entry.path
			var prefix = ""
			if name.utf8.count > 100, let slash = name.lastIndex(of: "/") {
				prefix = String(name[..<slash])
				name = String(name[name.index(after: slash)...])
			}
			put(name, at: 0, length: 100)
			putOctal(entry.mode, at: 100, length: 8)
			putOctal(0, at: 108, length: 8)          // uid
			putOctal(0, at: 116, length: 8)          // gid
			putOctal(entry.data.count, at: 124, length: 12)
			putOctal(mtime, at: 136, length: 12)
			for i in 148..<156 { header[i] = 0x20 }  // checksum field = spaces
			header[156] = UInt8(ascii: "0")          // regular file
			put("ustar", at: 257, length: 6)
			put("00", at: 263, length: 2)
			put("root", at: 265, length: 32)
			put("root", at: 297, length: 32)
			putOctal(0, at: 329, length: 8)
			putOctal(0, at: 337, length: 8)
			put(prefix, at: 345, length: 155)
			let checksum = header.reduce(0) { $0 + Int($1) }
			put(String(format: "%06o", checksum), at: 148, length: 6)
			header[154] = 0
			header[155] = 0x20

			archive.append(contentsOf: header)
			archive.append(entry.data)
			let padding = (512 - entry.data.count % 512) % 512
			archive.append(Data(count: padding))
		}
		archive.append(Data(count: 1024)) // two zero blocks = end of archive
		return archive
	}

	/// ar archive writer, as used by .deb.
	private static func _ar(members: [(name: String, data: Data)]) -> Data {
		var archive = Data("!<arch>\n".utf8)
		let mtime = Int(Date().timeIntervalSince1970)
		for member in members {
			func field(_ value: String, _ width: Int) -> String {
				String((value + String(repeating: " ", count: width)).prefix(width))
			}
			let header = field(member.name + "/", 16)
				+ field(String(mtime), 12)
				+ field("0", 6)
				+ field("0", 6)
				+ field("100644", 8)
				+ field(String(member.data.count), 10)
				+ "`\n"
			archive.append(Data(header.utf8))
			archive.append(member.data)
			if member.data.count % 2 == 1 { archive.append(Data("\n".utf8)) }
		}
		return archive
	}
}
