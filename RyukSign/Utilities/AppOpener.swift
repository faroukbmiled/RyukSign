//
//  AppOpener.swift
//  WasmSign
//
//  OPEN that actually opens. LSApplicationWorkspace's private
//  openApplicationWithBundleID: is blocked for sandboxed apps on
//  current iOS (applicationIsInstalled: still answers, which is
//  why OPEN showed but tapping it failed). Fallback chain:
//  1. private workspace open (works where iOS allows it)
//  2. the app's own URL schemes, read from the signed .app's
//     Info.plist in our Library, opened via public UIApplication
//  Failure reports the exact reason instead of failing silently.
//

import UIKit

enum AppOpener {
	/// The one installed-check every surface must use.
	/// `applicationIsInstalled:` alone stopped answering for
	/// sandboxed apps on current iOS, so Library/Home showed
	/// Install/GET for apps that were really on the device,
	/// while app detail (which also asked LSApplicationProxy
	/// via InstalledAppState) correctly showed OPEN. Ask both.
	static func isInstalled(_ bundleID: String) -> Bool {
		!bundleID.isEmpty
			&& (UIApplication.isAppInstalled(with: bundleID)
				|| InstalledAppState.current(for: bundleID) != nil)
	}

	static func isInstalled(anyOf bundleIDs: [String]) -> Bool {
		bundleIDs.contains { isInstalled($0) }
	}

	struct Failure {
		let installedIDs: [String]
		let triedIDs: [String]
		let schemes: [String]
		var message: String {
			if installedIDs.isEmpty {
				return .localized("iOS says this app is not installed under %@. Install it again, then OPEN will work.", arguments: triedIDs.joined(separator: ", "))
			}
			if schemes.isEmpty {
				return .localized("This app is installed (%@) but declares no URL scheme, and iOS blocks opening other apps directly. Open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
			}
			return .localized("This app is installed (%@) but iOS refused to open it. Open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
		}
	}

	/// URL schemes declared by the library copy's Info.plist.
	static func schemes(for entry: AppInfoPresentable) -> [String] {
		guard let dir = Storage.shared.getAppDirectory(for: entry),
		      let plist = NSDictionary(contentsOf: dir.appendingPathComponent("Info.plist")) as? [String: Any],
		      let types = plist["CFBundleURLTypes"] as? [[String: Any]]
		else { return [] }
		var seen: [String] = []
		for type in types {
			for scheme in (type["CFBundleURLSchemes"] as? [String]) ?? [] {
				let s = scheme.lowercased()
				// Skip schemes that would bounce elsewhere or are
				// claimed by system/other apps generically.
				if ["http", "https", "file", "itms-services"].contains(s) { continue }
				if !seen.contains(s) { seen.append(s) }
			}
		}
		return seen
	}

	/// Try every route; completion(nil) on success.
	static func open(entries: [AppInfoPresentable], extraIDs: [String] = [], completion: @escaping (Failure?) -> Void) {
		var ids: [String] = []
		for entry in entries.sorted(by: { $0.isSigned && !$1.isSigned }) {
			for id in [entry.identifier, entry.originalIdentifier] {
				if let id, !id.isEmpty, !ids.contains(id) { ids.append(id) }
			}
		}
		for id in extraIDs where !id.isEmpty && !ids.contains(id) { ids.append(id) }
		let installed = ids.filter { isInstalled($0) }
		let allSchemes = entries.flatMap { schemes(for: $0) }

		// 1. Private workspace open, installed IDs first.
		for id in installed + ids where UIApplication.openApp(with: id) {
			completion(nil); return
		}
		// 2. Public URL-scheme open.
		trySchemes(allSchemes) { opened in
			completion(opened ? nil : Failure(installedIDs: installed, triedIDs: ids, schemes: allSchemes))
		}
	}

	private static func trySchemes(_ schemes: [String], completion: @escaping (Bool) -> Void) {
		guard let scheme = schemes.first, let url = URL(string: "\(scheme)://") else {
			completion(false); return
		}
		UIApplication.shared.open(url, options: [:]) { success in
			if success { completion(true) }
			else { trySchemes(Array(schemes.dropFirst()), completion: completion) }
		}
	}
}
