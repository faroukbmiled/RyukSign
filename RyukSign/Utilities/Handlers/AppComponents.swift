//
//  AppComponents.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Zsign

struct AppComponent: Equatable {
	let url: URL
	let executable: URL

	var name: String { url.lastPathComponent }

	func contains(_ text: String) -> Bool {
		guard let data = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return false }
		return data.withUnsafeBytes { bytes in
			bytes.baseAddress.map { memmem($0, bytes.count, text, text.utf8.count) != nil } ?? false
		}
	}

	func loads(_ other: AppComponent) -> Bool {
		MachOReader.dylibs(forExecutableAt: executable).contains(where: other.isLoaded)
	}

	func isLoaded(by path: String) -> Bool {
		path.hasPrefix("@") && path.split(separator: "/").contains(Substring(name))
	}
}

struct AppComponents {
	let app: URL

	var libraries: [AppComponent] { _components(in: [app.appendingPathComponent("Frameworks"), app], ["dylib", "framework"]) }

	var extensions: [AppComponent] { AppExtensionEnumerator.appexBundles(in: app).compactMap(_component) }

	func remove(matching patterns: [String]) throws -> [String] {
		guard !patterns.isEmpty else { return [] }
		let removable = libraries + (BuiltInTunnel.isBundled(in: app) ? [] : extensions)
		let matched = removable.filter { patterns.matches(fileName: $0.name) }
		try remove(matched)
		return matched.map(\.name)
	}

	func remove(_ components: [AppComponent]) throws {
		guard !components.isEmpty else { return }

		let left = (libraries + extensions).filter { !components.contains($0) } + [_component(app)].compactMap { $0 }
		for executable in left.map(\.executable) {
			let stale = Zsign.listDylibs(appExecutable: executable.path).filter { load in components.contains { $0.isLoaded(by: load) } }
			guard stale.isEmpty || Zsign.removeDylibs(appExecutable: executable.path, using: stale) else {
				throw SigningFileHandlerError.disinjectFailed
			}
		}
		for component in components {
			try FileManager.default.removeItem(at: component.url)
		}
	}

	private func _components(in directories: [URL], _ types: Set<String>) -> [AppComponent] {
		directories
			.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
			.filter { types.contains($0.pathExtension.lowercased()) }
			.compactMap(_component)
	}

	private func _component(_ url: URL) -> AppComponent? {
		guard url.pathExtension.lowercased() != "dylib" else { return AppComponent(url: url, executable: url) }
		return Bundle(url: url)?.executableURL.map { AppComponent(url: url, executable: $0) }
	}
}

extension [String] {
	func matches(fileName: String) -> Bool {
		contains { $0 == fileName || fnmatch($0, fileName, FNM_CASEFOLD) == 0 }
	}
}
