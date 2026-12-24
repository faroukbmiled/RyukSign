//
//  ZipWriter.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Minizip

// Zip.zipFiles encrypts with a zero CRC, which every other unzipper rejects as a wrong password
enum ZipWriter {
	struct Failure: LocalizedError {
		var errorDescription: String? { .localized("Couldn't create the archive.") }
	}

	private static let _utf8Names: UInt = 1 << 11

	private struct Entry {
		let url: URL
		let path: String
		let isDirectory: Bool
		let size: Int64
		let date: Date
	}

	static func write(_ urls: [URL], to destination: URL, password: String?, level: Int32, progress: (Double) -> Void) throws {
		var names = Set<String>()
		let entries = urls.flatMap { _entries($0, named: _unique($0, &names)) }
		let total = max(1, entries.reduce(0) { $0 + $1.size })

		guard let zip = zipOpen(destination.path, APPEND_STATUS_CREATE) else { throw Failure() }
		var written: Int64 = 0

		do {
			for entry in entries {
				var info = _info(entry.date)
				let crc = password == nil || entry.isDirectory ? 0 : try _crc(entry.url)
				guard zipOpenNewFileInZip4(
					zip, entry.path, &info, nil, 0, nil, 0, nil,
					Z_DEFLATED, level, 0, -MAX_WBITS, DEF_MEM_LEVEL, Z_DEFAULT_STRATEGY,
					entry.isDirectory ? nil : password, crc, 0, _utf8Names
				) == ZIP_OK else { throw Failure() }

				if !entry.isDirectory {
					try _stream(entry.url) { buffer in
						guard zipWriteInFileInZip(zip, buffer.baseAddress, UInt32(buffer.count)) == ZIP_OK else { throw Failure() }
						written += Int64(buffer.count)
						progress(Double(written) / Double(total))
					}
				}
				guard zipCloseFileInZip(zip) == ZIP_OK else { throw Failure() }
			}
		} catch {
			zipClose(zip, nil)
			try? FileManager.default.removeItem(at: destination)
			throw error
		}
		guard zipClose(zip, nil) == ZIP_OK else {
			try? FileManager.default.removeItem(at: destination)
			throw Failure()
		}
	}

	private static func _unique(_ url: URL, _ names: inout Set<String>) -> String {
		var name = url.lastPathComponent
		var number = 2
		while !names.insert(name).inserted {
			let file = url.lastPathComponent as NSString
			name = "\(file.deletingPathExtension) (\(number))" + (file.pathExtension.isEmpty ? "" : ".\(file.pathExtension)")
			number += 1
		}
		return name
	}

	private static func _entries(_ root: URL, named name: String) -> [Entry] {
		let base = root.standardizedFileURL.path
		let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]

		func entry(_ url: URL) -> Entry? {
			guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
			let isDirectory = values.isDirectory == true
			let relative = name + url.standardizedFileURL.path.dropFirst(base.count)
			return Entry(
				url: url,
				path: isDirectory ? relative + "/" : relative,
				isDirectory: isDirectory,
				size: Int64(values.fileSize ?? 0),
				date: values.contentModificationDate ?? Date()
			)
		}

		guard let rootEntry = entry(root) else { return [] }
		guard rootEntry.isDirectory else { return [rootEntry] }

		let children = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)?
			.compactMap { $0 as? URL }
			.compactMap(entry) ?? []
		return [rootEntry] + children
	}

	private static func _stream(_ url: URL, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
		let handle = try FileHandle(forReadingFrom: url)
		defer { try? handle.close() }
		while let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty {
			try chunk.withUnsafeBytes(body)
		}
	}

	private static func _crc(_ url: URL) throws -> UInt {
		var crc: UInt = 0
		try _stream(url) { buffer in
			crc = crc32(crc, buffer.bindMemory(to: UInt8.self).baseAddress, UInt32(buffer.count))
		}
		return crc
	}

	private static func _info(_ date: Date) -> zip_fileinfo {
		let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
		var info = zip_fileinfo()
		info.tmz_date = tm_zip(
			tm_sec: UInt32(parts.second ?? 0),
			tm_min: UInt32(parts.minute ?? 0),
			tm_hour: UInt32(parts.hour ?? 0),
			tm_mday: UInt32(parts.day ?? 1),
			tm_mon: UInt32((parts.month ?? 1) - 1),
			tm_year: UInt32(parts.year ?? 1980)
		)
		return info
	}
}
