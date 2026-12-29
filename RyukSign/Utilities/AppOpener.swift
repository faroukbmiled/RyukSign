//
//  AppOpener.swift
//  WasmSign
//
//  OPEN that actually opens — the same mechanism Feather /
//  RyukSign use: LSApplicationWorkspace's private
//  openApplicationWithBundleID: with the EXACT installed
//  bundle ID (signed/PPQ ID first, never the source ID).
//  That call is not guaranteed on current iOS and can report
//  success without launching, so it is not trusted alone.
//  Fallback chain, most reliable first:
//  1. our own unique scheme, injected into the app's
//     Info.plist at signing time (wasmopen-<bundle-id>):
//     public UIApplication.open, system-confirmed, works
//     even when the app declares no scheme of its own and
//     opens the signed copy, not an App Store duplicate
//  2. private workspace open by exact installed ID
//  3. the app's own URL schemes from its Library Info.plist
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
				return .localized("This app is installed (%@) but was signed before WasmSign could guarantee OPEN. Re-sign and reinstall it once, then OPEN will work. Until then, open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
			}
			return .localized("This app is installed (%@) but iOS refused to open it. Re-sign and reinstall it once so OPEN is guaranteed, or open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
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

	/// Menu surfaces have no alert state; never fail silently.
	static func presentFailure(_ failure: Failure) {
		let alert = UIAlertController(
			title: .localized("Couldn't open that app"),
			message: failure.message,
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))
		guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
		      let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
		      ?? scene.windows.first?.rootViewController
		else { return }
		var top = root
		while let presented = top.presentedViewController { top = presented }
		top.present(alert, animated: true)
	}

	/// Unique scheme SigningHandler injects into every app it
	/// signs, derived from the final signed bundle ID so Open
	/// can rebuild it from the ID alone — no stored mapping.
	static func openScheme(for bundleID: String) -> String {
		let slug = bundleID.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
		return "wasmopen-" + String(slug)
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
		let ordered = installed + ids.filter { !installed.contains($0) }
		var allSchemes: [String] = []
		for scheme in entries.flatMap({ schemes(for: $0) }) where !allSchemes.contains(scheme) {
			allSchemes.append(scheme)
		}

		// 1. Our injected scheme: system-confirmed public open,
		// exact signed copy. Older installs signed before this
		// existed simply fail here and fall through.
		trySchemes(ordered.map { openScheme(for: $0) }) { opened in
			if opened { completion(nil); return }
			// 2. Private workspace open, installed IDs first —
			// the Feather/RyukSign route.
			for id in ordered where UIApplication.openApp(with: id) {
				completion(nil); return
			}
			// 3. The app's own declared schemes.
			trySchemes(allSchemes) { opened in
				completion(opened ? nil : Failure(installedIDs: installed, triedIDs: ids, schemes: allSchemes))
			}
		}
	}

	private static func trySchemes(_ schemes: [String], completion: @escaping (Bool) -> Void) {
		guard let scheme = schemes.first else {
			completion(false); return
		}
		// Some apps only answer the bare "scheme:" form.
		let urls = ["\(scheme)://", "\(scheme):"].compactMap(URL.init(string:))
		tryURLs(urls) { opened in
			if opened { completion(true) }
			else { trySchemes(Array(schemes.dropFirst()), completion: completion) }
		}
	}

	private static func tryURLs(_ urls: [URL], completion: @escaping (Bool) -> Void) {
		guard let url = urls.first else {
			completion(false); return
		}
		UIApplication.shared.open(url, options: [:]) { success in
			if success { completion(true) }
			else { tryURLs(Array(urls.dropFirst()), completion: completion) }
		}
	}
}
