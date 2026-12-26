//
//  Decompression.swift
//  feather
//
//  Created by samara on 21.08.2024.
//  Copyright (c) 2024 Samara M (khcrysalis)
//

import Foundation
import SWCompression
import Compression
import libzstd

/// Decompresses or untars `fileURL` in place (the URL is updated to point at the result).
///
/// Compression is detected by **magic bytes**, not the file extension — `.deb` payloads are
/// routinely mislabelled (e.g. a `data.tar.lzma` that is actually XZ), which used to throw
/// `LZMAError` and silently drop the tweak. XZ is decoded via Apple's `Compression` framework
/// first (fast + robust), falling back to the pure-Swift SWCompression decoder.
func extractFile(at fileURL: inout URL) throws {
	let fileManager = FileManager.default
	let data = try Data(contentsOf: fileURL)

	// A .tar (already decompressed) → unpack into a directory.
	if fileURL.pathExtension.lowercased() == "tar" || _looksLikeTar(data) {
		let extractionDirectory = fileURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
		try fileManager.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)

		let tarContainer = try TarContainer.open(container: data)
		guard !tarContainer.contains(where: { $0.info.name.split(separator: "/").contains("..") }) else { throw ZipListing.Unsafe() }
		for entry in tarContainer {
			let entryPath = extractionDirectory.appendingPathComponent(entry.info.name)
			if entry.info.type == .directory {
				try fileManager.createDirectory(at: entryPath, withIntermediateDirectories: true)
			} else if entry.info.type == .regular, let entryData = entry.data {
				try fileManager.createDirectory(at: entryPath.deletingLastPathComponent(), withIntermediateDirectories: true)
				try entryData.write(to: entryPath)
			}
		}
		fileURL = extractionDirectory
		return
	}

	let decompressed: Data
	switch _detectCompression(data, extensionHint: fileURL.pathExtension.lowercased()) {
	case .xz:
		// Apple's COMPRESSION_LZMA decodes the XZ container; fall back to SWCompression.
		decompressed = try (_appleDecompress(data, algorithm: COMPRESSION_LZMA) ?? XZArchive.unarchive(archive: data))
	case .lzma:
		decompressed = try LZMA.decompress(data: data)
	case .gzip:
		decompressed = try GzipArchive.unarchive(archive: data)
	case .bzip2:
		decompressed = try BZip2.decompress(data: data)
	case .zstd:
		decompressed = try _zstdDecompress(data)
	case .unknown:
		throw TweakHandlerError.unsupportedFileExtension(fileURL.pathExtension)
	}

	let outputURL = fileURL.deletingPathExtension()
	try decompressed.write(to: outputURL)
	fileURL = outputURL
}

// MARK: - Format detection

private enum _CompressionFormat { case xz, lzma, gzip, bzip2, zstd, unknown }

/// Detects compression by magic bytes, falling back to the extension only when no magic matches.
private func _detectCompression(_ data: Data, extensionHint ext: String) -> _CompressionFormat {
	let m = [UInt8](data.prefix(6))
	if m.count >= 6, m[0] == 0xFD, m[1] == 0x37, m[2] == 0x7A, m[3] == 0x58, m[4] == 0x5A, m[5] == 0x00 {
		return .xz // "\xFD7zXZ\x00"
	}
	if m.count >= 2, m[0] == 0x1F, m[1] == 0x8B { return .gzip }             // gzip
	if m.count >= 3, m[0] == 0x42, m[1] == 0x5A, m[2] == 0x68 { return .bzip2 } // "BZh"

	if m.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) { return .zstd }

	// No recognizable magic — legacy raw `.lzma` has no fixed magic, so trust the extension.
	switch ext {
	case "xz": 		return .xz
	case "lzma": 	return .lzma
	case "gz": 		return .gzip
	case "bz2": 	return .bzip2
	default: 		return .unknown
	}
}

/// Heuristic for an uncompressed tar (the ustar magic sits at offset 257).
private func _looksLikeTar(_ data: Data) -> Bool {
	guard data.count > 262 else { return false }
	let magic = data.subdata(in: 257..<262)
	return magic == Data("ustar".utf8)
}

// MARK: - Zstandard

private func _zstdDecompress(_ data: Data) throws -> Data {
	let stream = ZSTD_createDStream()
	defer { ZSTD_freeDStream(stream) }

	var output = Data()
	var chunk = [UInt8](repeating: 0, count: ZSTD_DStreamOutSize())
	try data.withUnsafeBytes { source in
		var input = ZSTD_inBuffer(src: source.baseAddress, size: source.count, pos: 0)
		var remaining = 0
		repeat {
			let produced = chunk.withUnsafeMutableBytes {
				var buffer = ZSTD_outBuffer(dst: $0.baseAddress, size: $0.count, pos: 0)
				remaining = ZSTD_decompressStream(stream, &buffer, &input)
				return buffer.pos
			}
			let isTruncated = produced == 0 && remaining > 0 && input.pos == input.size
			guard ZSTD_isError(remaining) == 0, !isTruncated else { throw CocoaError(.fileReadCorruptFile) }
			output.append(contentsOf: chunk.prefix(produced))
		} while remaining > 0 || input.pos < input.size
	}
	return output
}

// MARK: - Apple Compression (streaming)

/// Streams `data` through Apple's `Compression` framework. Returns nil on any failure so the
/// caller can fall back to a different decoder.
private func _appleDecompress(_ data: Data, algorithm: compression_algorithm) -> Data? {
	guard !data.isEmpty else { return nil }
	let bufferSize = 1 << 20 // 1 MB scratch
	let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
	defer { dst.deallocate() }

	return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
		guard let srcBase = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }

		var stream = compression_stream(dst_ptr: dst, dst_size: bufferSize, src_ptr: srcBase, src_size: data.count, state: nil)
		guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else { return nil }
		defer { compression_stream_destroy(&stream) }

		var output = Data()
		let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
		while true {
			let status = compression_stream_process(&stream, flags)
			switch status {
			case COMPRESSION_STATUS_OK, COMPRESSION_STATUS_END:
				let produced = bufferSize - stream.dst_size
				if produced > 0 { output.append(dst, count: produced) }
				stream.dst_ptr = dst
				stream.dst_size = bufferSize
				if status == COMPRESSION_STATUS_END { return output }
			default:
				return nil
			}
		}
	}
}
