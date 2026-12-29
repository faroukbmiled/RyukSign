//
//  ManifestService.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import OSLog

// itms-services:// only accepts a manifest from a publicly trusted host
enum ManifestService {
	static func resolve(for app: AppInfoPresentable, payload: URL) async -> URL? {
		let candidates = _candidates(for: app, payload: payload)
		
		// Probe candidates together (each capped at 5s) instead
		// of serially waiting out a dead endpoint first; the
		// primary still wins when it serves.
		let results = await withTaskGroup(of: (Int, Bool).self) { group in
			for (index, candidate) in candidates.enumerated() {
				group.addTask { (index, await _serves(candidate)) }
			}
			var collected: [(Int, Bool)] = []
			for await result in group { collected.append(result) }
			return collected
		}
		for (index, candidate) in candidates.enumerated() {
			if results.first(where: { $0.0 == index })?.1 == true {
				return candidate
			}
			Logger.misc.error("Manifest endpoint unusable: \(candidate.host ?? "?", privacy: .public)")
		}

		return candidates.first
	}
	
	private static func _candidates(for app: AppInfoPresentable, payload: URL) -> [URL] {
		guard
			let identifier = app.identifier,
			let name = app.name,
			let version = app.version
		else {
			return []
		}
		
		let items = [
			URLQueryItem(name: "bundleid", value: identifier),
			URLQueryItem(name: "name", value: name),
			URLQueryItem(name: "version", value: version),
			URLQueryItem(name: "fetchurl", value: payload.absoluteString),
		]
		
		var fallback = URLComponents(string: "https://api.palera.in/genPlist")
		fallback?.setQuery(items)
		return [InstallService.url("/genPlist", items), fallback?.url].compactMap { $0 }
	}
	
	private static func _serves(_ url: URL) async -> Bool {
		guard
			let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
			(response as? HTTPURLResponse)?.statusCode == 200
		else {
			return false
		}
		
		return data.starts(with: Array("<?xml".utf8))
	}
}
