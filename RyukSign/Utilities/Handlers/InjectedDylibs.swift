//
//  InjectedDylibs.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Zsign

struct InjectedDylibs {
	let app: URL

	private static let _injectPrefixes = [
		"@executable_path/", "@executable_path/Frameworks/",
		"@executable_path/../../", "@executable_path/../../Frameworks/",
		"@loader_path/../", "@loader_path/../../",
		"@rpath/"
	]

	/// `numbered` also takes old `name-2` copies, only safe for names we ship
	@discardableResult
	func remove(named name: String, numbered: Bool) -> Bool {
		let fileManager = FileManager.default
		let directories = [app, app.appendingPathComponent("Frameworks")]
		let names = Set(directories.flatMap { directory in
			((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0 == name || (numbered && _isNumberedCopy($0, of: name)) }
		})
		guard !names.isEmpty else { return false }

		let loadPaths = Set(names.flatMap { name in Self._injectPrefixes.map { $0 + name } })
		for executable in _executables() {
			let stale = Zsign.listDylibs(appExecutable: executable.path).filter(loadPaths.contains)
			// A load command to a deleted file breaks launch, keep files on failure
			guard stale.isEmpty || Zsign.removeDylibs(appExecutable: executable.path, using: stale) else { return false }
		}

		for directory in directories {
			for name in names {
				try? fileManager.removeItem(at: directory.appendingPathComponent(name))
			}
		}
		return true
	}

	private func _isNumberedCopy(_ item: String, of name: String) -> Bool {
		let base = (name as NSString).deletingPathExtension
		guard item.hasPrefix(base + "-"), (item as NSString).pathExtension == (name as NSString).pathExtension else { return false }
		let suffix = (item as NSString).deletingPathExtension.dropFirst(base.count + 1)
		return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
	}

	private func _executables() -> [URL] {
		([app] + AppExtensionEnumerator.appexBundles(in: app) + AppExtensionEnumerator.frameworks(in: app)).compactMap { bundle in
			(NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist"))?["CFBundleExecutable"] as? String)
				.map { bundle.appendingPathComponent($0) }
				.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
		}
	}
}
