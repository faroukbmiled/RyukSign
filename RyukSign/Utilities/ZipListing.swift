//
//  ZipListing.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Minizip

/// What a zip says it contains, without unpacking it
enum ZipListing {
	struct Unsafe: LocalizedError {
		var errorDescription: String? { .localized("This archive tries to write outside its folder.") }
	}

	static func isEncrypted(_ url: URL) -> Bool {
		_contains(url) { info, _ in info.flag & 1 == 1 }
	}

	/// True for a zip around apps, like a GitHub Actions artifact
	static func wrapsApps(_ url: URL) -> Bool {
		!_contains(url) { _, name in name.hasPrefix("Payload/") }
			&& _contains(url) { _, name in isApp(URL(fileURLWithPath: name)) }
	}

	static func isApp(_ url: URL) -> Bool {
		["ipa", "tipa"].contains(url.pathExtension.lowercased()) && !url.lastPathComponent.hasPrefix("._")
	}

	/// Zip.unzipFile follows `..` in entry names
	static func requireSafe(_ url: URL) throws {
		let isUnsafe = _contains(url) { _, name in name.split(whereSeparator: { "/\\".contains($0) }).contains("..") }
		if isUnsafe { throw Unsafe() }
	}

	private static func _contains(_ url: URL, where matches: (unz_file_info64, String) -> Bool) -> Bool {
		guard let zip = unzOpen64(url.path) else { return false }
		defer { unzClose(zip) }

		var status = unzGoToFirstFile(zip)
		while status == UNZ_OK {
			var info = unz_file_info64()
			var name = [CChar](repeating: 0, count: 4096)
			guard unzGetCurrentFileInfo64(zip, &info, &name, UInt(name.count - 1), nil, 0, nil, 0) == UNZ_OK else { return false }
			if matches(info, String(cString: name)) { return true }
			status = unzGoToNextFile(zip)
		}
		return false
	}
}
