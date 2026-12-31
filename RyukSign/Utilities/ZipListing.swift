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

	/// Structural IPA check without unpacking: the central
	/// directory must parse to the end, no entry may be
	/// encrypted, entry names must stay inside the archive
	/// (no absolute paths, no `..` in either separator), and
	/// Payload must hold exactly one .app whose Info.plist is
	/// present and non-empty. Byte-level corruption is caught
	/// separately by the release asset size/digest check in
	/// SelfUpdateManager.
	static func isValidIPA(_ url: URL) -> Bool {
		guard let zip = unzOpen64(url.path) else { return false }
		defer { unzClose(zip) }

		var apps: Set<String> = []
		var foundInfoPlist = false
		var status = unzGoToFirstFile(zip)
		while status == UNZ_OK {
			var info = unz_file_info64()
			var name = [CChar](repeating: 0, count: 4096)
			guard unzGetCurrentFileInfo64(zip, &info, &name, UInt(name.count - 1), nil, 0, nil, 0) == UNZ_OK else { return false }
			// General-purpose bit 0: encrypted entries cannot be
			// unpacked by the installer, however sound the rest is.
			guard info.flag & 1 == 0 else { return false }
			let path = String(cString: name)
			guard !path.hasPrefix("/"), !path.hasPrefix("\\"),
			      !path.split(whereSeparator: { "/\\".contains($0) }).contains("..")
			else { return false }
			let parts = path.split(separator: "/")
			if parts.first == "Payload", parts.count >= 2 {
				// Everything under Payload belongs to the one
				// app; a second .app (or a loose file beside it)
				// is not a valid single-app IPA.
				guard parts[1].hasSuffix(".app"), parts[1].count > 4 else { return false }
				apps.insert(String(parts[1]))
				guard apps.count == 1 else { return false }
				if parts.count == 3, parts[2] == "Info.plist" {
					guard info.uncompressed_size > 0 else { return false }
					foundInfoPlist = true
				}
			}
			status = unzGoToNextFile(zip)
		}
		return status == UNZ_END_OF_LIST_OF_FILE && apps.count == 1 && foundInfoPlist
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
