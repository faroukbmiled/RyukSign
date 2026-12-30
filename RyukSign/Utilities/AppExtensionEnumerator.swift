//
//  AppExtensionEnumerator.swift
//  RyukSign
//

import Foundation

enum AppExtensionEnumerator {
	/// Same folders as TweakHandler._discoverAppExtensions
	static func appexNames(in appBundle: URL) -> [String] {
		appexBundles(in: appBundle).map { $0.lastPathComponent }
	}

	static func appexBundles(in appBundle: URL) -> [URL] {
		let fm = FileManager.default
		var result: [URL] = []

		for sub in ["PlugIns", "Extensions"] {
			let directory = appBundle.appendingPathComponent(sub)
			guard fm.fileExists(atPath: directory.path) else { continue }

			guard let contents = try? fm.contentsOfDirectory(
				at: directory,
				includingPropertiesForKeys: nil,
				options: [.skipsHiddenFiles]
			) else { continue }

			result.append(contentsOf: contents.filter {
				$0.pathExtension.lowercased() == "appex" && $0.hasDirectoryPath
			})
		}

		return result
	}

	static func frameworks(in appBundle: URL) -> [URL] {
		let directory = appBundle.appendingPathComponent("Frameworks")
		let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
		return contents.filter { $0.pathExtension.lowercased() == "framework" }
	}

	static func appexNames(for app: AppInfoPresentable) -> [String] {
		guard let appBundle = Storage.shared.getAppDirectory(for: app) else { return [] }
		return appexNames(in: appBundle)
	}
}
