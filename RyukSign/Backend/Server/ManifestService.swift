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
		
		for candidate in candidates {
			if await _serves(candidate) {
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
			let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
			(response as? HTTPURLResponse)?.statusCode == 200
		else {
			return false
		}
		
		return data.starts(with: Array("<?xml".utf8))
	}
}
