//
//  FileEntryKind.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import Foundation

extension StorageEntry {
	var location: String? { folders.isEmpty ? nil : folders.joined(separator: " › ") }
	var fileExtension: String { url.pathExtension.lowercased() }

	var isAppBundle: Bool { isDirectory && fileExtension == "app" }
	var isPackage: Bool { !isDirectory && ["ipa", "tipa"].contains(fileExtension) }
	var isExtractable: Bool { !isDirectory && ["ipa", "tipa", "zip", "deb"].contains(fileExtension) }
	var isPropertyList: Bool { !isDirectory && fileExtension == "plist" }
	var isTweak: Bool { ["dylib", "deb", "framework", "bundle", "appex"].contains(fileExtension) }
	var isAssetCatalog: Bool { !isDirectory && fileExtension == "car" }
	var isCertificatePart: Bool { !isDirectory && ["p12", "mobileprovision"].contains(fileExtension) }

	var isEditableText: Bool {
		guard !isDirectory else { return false }
		guard size <= FileOperations.textEditLimit else { return false }
		return [
			"txt", "md", "json", "xml", "html", "css", "js", "swift",
			"c", "cpp", "h", "m", "mm", "py", "rb", "sh", "yml", "yaml",
			"log", "cfg", "conf", "entitlements"
		].contains(fileExtension)
	}

	var symbolName: String {
		if isAppBundle { return "app.badge" }
		if isDirectory { return "folder.fill" }
		if isExtractable { return "doc.zipper" }
		if isPropertyList { return "list.bullet.rectangle" }
		switch fileExtension {
		case "p12", "mobileprovision", "pem", "crt": return "key.fill"
		case "dylib", "framework": return "gearshape.2.fill"
		case "png", "jpg", "jpeg", "gif", "heic", "bmp", "tiff": return "photo"
		default: return isEditableText ? "doc.text" : "doc"
		}
	}
}
