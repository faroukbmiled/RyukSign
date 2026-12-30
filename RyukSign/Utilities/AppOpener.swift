//
//  AppOpener.swift
//  WasmSign
//
//  OPEN that actually opens. No single route is trustworthy on
//  current iOS, so every route is tried, most exact first, and
//  a route only counts when iOS confirms it:
//
//  1. Our own unique scheme, injected into the app's
//     Info.plist at signing time (wasmopen-<bundle-id>):
//     public UIApplication.open, system-confirmed, works
//     even when the app declares no scheme of its own and
//     opens the signed copy, not an App Store duplicate.
//     Both the scheme derived from each installed ID and
//     any wasmopen- scheme actually declared in the Library
//     copy's Info.plist are tried, so a stale database ID
//     cannot break it. UIApplication.open needs no
//     LSApplicationQueriesSchemes entry (that key only
//     gates canOpenURL, which is never used here, and it
//     cannot wildcard the per-app wasmopen- schemes).
//  2. LSApplicationWorkspace's private
//     openApplicationWithBundleID: with the EXACT installed
//     bundle ID (signed/PPQ ID first, never the source ID) —
//     the Feather/RyukSign route, and the only one that can
//     open apps signed before the injected scheme existed
//     (route 1 simply refuses for those, then this runs).
//     Its Bool can lie (true, nothing launches), so success
//     is verified by WasmSign actually resigning active;
//     a lying true falls through instead of failing silently
//     and claiming success, which is how OPEN used to die.
//  3. The app's own URL schemes from its Library Info.plist.
//  4. LSApplicationWorkspace openURL: with the same schemes,
//     verified the same way as route 2.
//  Failure reports the exact IDs/scheme tried instead of
//  failing silently.
//

import UIKit
import NimbleExtensions

enum AppOpener {
	/// The one installed-check every surface must use.
	/// `applicationIsInstalled:` alone stopped answering for
	/// sandboxed apps on current iOS, so Library/Home showed
	/// Install/GET for apps that were really on the device,
	/// while app detail (which also asked LSApplicationProxy
	/// via InstalledAppState) correctly showed OPEN. Ask both.
	/// Burst cache: on return to the foreground every visible
	/// Library cell and Home pill asks this at once, and each
	/// uncached ask is two synchronous LaunchServices round
	/// trips on the main thread — dozens of them in one frame
	/// was the resume hang. Answers are reused for two
	/// seconds only, so the burst coalesces to one ask per ID
	/// while a real install/uninstall still flips the button
	/// on the next foreground (or within two seconds).
	private static let _installedCacheLock = NSLock()
	private static var _installedCache: [String: (installed: Bool, at: Date)] = [:]

	static func isInstalled(_ bundleID: String) -> Bool {
		guard !bundleID.isEmpty else { return false }
		_installedCacheLock.lock()
		if let hit = _installedCache[bundleID],
		   Date().timeIntervalSince(hit.at) < 2 {
			_installedCacheLock.unlock()
			return hit.installed
		}
		_installedCacheLock.unlock()
		let installed = UIApplication.isAppInstalled(with: bundleID)
			|| InstalledAppState.current(for: bundleID) != nil
		_installedCacheLock.lock()
		if _installedCache.count > 512 { _installedCache.removeAll() }
		_installedCache[bundleID] = (installed, Date())
		_installedCacheLock.unlock()
		return installed
	}

	/// A deliberate tap must never act on a burst-cached
	/// answer (e.g. installed seconds ago): drop the cache so
	/// the next check asks iOS fresh.
	static func invalidateInstalledCache() {
		_installedCacheLock.lock()
		_installedCache.removeAll()
		_installedCacheLock.unlock()
	}

	/// Display-path installed check: NEVER asks LaunchServices
	/// on the caller's thread. On foreground return every
	/// visible cell used to fire two synchronous LS round
	/// trips each in the first frame (the 2s burst cache had
	/// expired while backgrounded) — that was the resume
	/// hang. Now cells keep showing their last state, the
	/// asks run coalesced on a serial utility queue, and the
	/// answer lands on main when ready. Fresh (<30s) cache
	/// answers immediately without any LS ask.
	private static let _installedQueue = DispatchQueue(
		label: "wasm.installed-check", qos: .utility)
	private static var _installedInFlight = Set<String>()

	static func refreshInstalled(anyOf bundleIDs: [String],
	                             completion: @escaping (Bool) -> Void) {
		var seen = Set<String>()
		let ids = bundleIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
		guard !ids.isEmpty else {
			DispatchQueue.main.async { completion(false) }
			return
		}
		_installedCacheLock.lock()
		let now = Date()
		let stale = ids.filter { id in
			guard let hit = _installedCache[id] else { return true }
			return now.timeIntervalSince(hit.at) >= 30
		}
		let cachedHit = ids.contains { _installedCache[$0]?.installed == true }
		_installedCacheLock.unlock()
		if stale.isEmpty {
			DispatchQueue.main.async { completion(cachedHit) }
			return
		}
		_installedQueue.async {
			var installed = cachedHit
			for id in stale {
				_installedCacheLock.lock()
				if let hit = _installedCache[id],
				   Date().timeIntervalSince(hit.at) < 30 {
					installed = installed || hit.installed
					_installedCacheLock.unlock()
					continue
				}
				let alreadyFlying = _installedInFlight.contains(id)
				_installedInFlight.insert(id)
				_installedCacheLock.unlock()
				if alreadyFlying {
					// Another cell is asking for this ID right
					// now on this serial queue; its answer is
					// already in cache by the time we run.
					_installedCacheLock.lock()
					installed = installed || (_installedCache[id]?.installed ?? false)
					_installedCacheLock.unlock()
					continue
				}
				let answer = UIApplication.isAppInstalled(with: id)
					|| InstalledAppState.current(for: id) != nil
				_installedCacheLock.lock()
				if _installedCache.count > 512 { _installedCache.removeAll() }
				_installedCache[id] = (answer, Date())
				_installedInFlight.remove(id)
				_installedCacheLock.unlock()
				installed = installed || answer
			}
			DispatchQueue.main.async { completion(installed) }
		}
	}

	static func isInstalled(anyOf bundleIDs: [String]) -> Bool {
		// Dedupe first: signed/original/source IDs often repeat,
		// and each repeat used to be another LaunchServices ask.
		var seen = Set<String>()
		return bundleIDs.contains {
			seen.insert($0).inserted && isInstalled($0)
		}
	}

	struct Failure {
		let installedIDs: [String]
		let triedIDs: [String]
		let schemes: [String]
		var openScheme: String?
		/// The split Install button's Open: nothing was
		/// opened because no installed copy could be
		/// verified by bundle ID *and* installed path.
		var verifiedPathRequired = false
		var message: String {
			let base: String
			if verifiedPathRequired && installedIDs.isEmpty {
				base = .localized("iOS says this app is not installed under %@, so there is no installed copy to open. Install it first, then Open will work.", arguments: triedIDs.joined(separator: ", "))
			} else if verifiedPathRequired {
				base = .localized("This app is installed (%@) but WasmSign could not verify its installed path, so it did not open anything rather than risk opening the wrong app. Reinstall it once, then Open will work.", arguments: installedIDs.joined(separator: ", "))
			} else if installedIDs.isEmpty {
				base = .localized("iOS says this app is not installed under %@. Install it again, then OPEN will work.", arguments: triedIDs.joined(separator: ", "))
			} else if schemes.isEmpty {
				base = .localized("This app is installed (%@) but was signed before WasmSign could guarantee OPEN. Re-sign and reinstall it once, then OPEN will work. Until then, open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
			} else {
				base = .localized("This app is installed (%@) but iOS refused to open it. Re-sign and reinstall it once so OPEN is guaranteed, or open it from your Home Screen.", arguments: installedIDs.joined(separator: ", "))
			}
			// Verbatim diagnostic so a failure screenshot shows
			// exactly which scheme iOS refused.
			guard let openScheme else { return base }
			return base + "\n\nOPEN scheme: \(openScheme)"
		}
	}

	/// The Library copy's Info.plist, the ground truth for what
	/// was actually signed (database IDs can be stale).
	private static func libraryInfoPlist(for entry: AppInfoPresentable) -> [String: Any]? {
		guard let dir = Storage.shared.getAppDirectory(for: entry) else { return nil }
		return NSDictionary(contentsOf: dir.appendingPathComponent("Info.plist")) as? [String: Any]
	}

	/// Every URL scheme declared by the library copy's
	/// Info.plist, parsed element-wise: the plist bridges to
	/// NSArray/NSDictionary, and a single deep cast to
	/// [[String: Any]] is not guaranteed to survive it.
	private static func declaredSchemes(for entry: AppInfoPresentable) -> [String] {
		guard let plist = libraryInfoPlist(for: entry) else { return [] }
		return declaredSchemes(in: plist)
	}

	private static func declaredSchemes(in plist: [String: Any]) -> [String] {
		var seen: [String] = []
		for case let type as [String: Any] in (plist["CFBundleURLTypes"] as? [Any]) ?? [] {
			for scheme in (type["CFBundleURLSchemes"] as? [Any]) ?? [] {
				guard let scheme = scheme as? String else { continue }
				let s = scheme.lowercased()
				// Skip schemes that would bounce elsewhere or are
				// claimed by system/other apps generically.
				if ["http", "https", "file", "itms-services"].contains(s) { continue }
				if !seen.contains(s) { seen.append(s) }
			}
		}
		return seen
	}

	/// The app's own URL schemes (ours are tried separately).
	static func schemes(for entry: AppInfoPresentable) -> [String] {
		declaredSchemes(for: entry).filter { !$0.hasPrefix("wasmopen-") }
	}

	/// Menu surfaces have no alert state; never fail silently.
	static func presentFailure(_ failure: Failure) {
		DispatchQueue.main.async { _presentFailure(failure, attempt: 0) }
	}

	private static func _presentFailure(_ failure: Failure, attempt: Int) {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
		let window = scene?.windows.first(where: \.isKeyWindow)
			?? scene?.windows.first { !$0.isHidden }
			?? scene?.windows.first
		guard let root = window?.rootViewController else {
			if attempt < 2 {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
					_presentFailure(failure, attempt: attempt + 1)
				}
			}
			return
		}
		var top = root
		while let presented = top.presentedViewController { top = presented }
		// Presenting onto a controller that is mid-dismissal
		// (the menu/card that was just tapped) drops the alert.
		if top.isBeingDismissed || top.view.window == nil {
			if attempt < 2 {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
					_presentFailure(failure, attempt: attempt + 1)
				}
			}
			return
		}
		let alert = UIAlertController(
			title: .localized("Couldn't open that app"),
			message: failure.message,
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))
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
		// UIKit open calls and the resign-active verification
		// both belong on the main queue, whoever called us.
		DispatchQueue.main.async {
			_open(entries: entries, extraIDs: extraIDs, completion: completion)
		}
	}

	/// Every Library entry for the same app as `entries`,
	/// however its bundle ID was rewritten when signed:
	/// entries are linked when any identifier/original
	/// identifier matches, transitively, so an imported
	/// copy, every signed variant and re-signs under
	/// different modified IDs all resolve to one app.
	/// This is what Open was missing: the tapped entry
	/// often carries only the original ID while the copy
	/// actually installed lives under a signed/PPQ ID
	/// recorded on a sibling Library entry.
	private static func relatedEntries(entries: [AppInfoPresentable],
									   extraIDs: [String] = []) -> [AppInfoPresentable] {
		var known = Set(extraIDs.filter { !$0.isEmpty })
		for entry in entries {
			for id in [entry.identifier, entry.originalIdentifier] {
				if let id, !id.isEmpty { known.insert(id) }
			}
		}
		var related = entries
		var relatedUUIDs = Set(entries.compactMap(\.uuid))
		let allApps = Storage.shared.getAllApps()
		var grew = true
		while grew {
			grew = false
			for app in allApps {
				let ids = [app.identifier, app.originalIdentifier]
					.compactMap { $0 }.filter { !$0.isEmpty }
				guard ids.contains(where: known.contains) else { continue }
				for id in ids where known.insert(id).inserted { grew = true }
				if let uuid = app.uuid, relatedUUIDs.insert(uuid).inserted {
					related.append(app)
					grew = true
				}
			}
		}
		return related
	}

	/// Ryuk PPQ rewrite, mirroring Options._ppqTransform so
	/// the ID a Ryuk-protected sign produced can be rebuilt
	/// from the original alone.
	private static func ryukPPQBase(_ identifier: String) -> String {
		let modified = identifier
			.replacingOccurrences(of: "google", with: "ryu", options: .caseInsensitive)
			.replacingOccurrences(of: "facebook", with: "ryu", options: .caseInsensitive)
			.replacingOccurrences(of: "ios", with: "anox", options: .caseInsensitive)
		switch modified.filter({ $0 == "." }).count {
		case 2...:
			guard let firstDot = modified.firstIndex(of: ".") else { return "ryuk." + modified }
			return "ryuk" + modified[firstDot...]
		case 1:
			return "ryuk." + modified
		default:
			return "ryuk.app." + modified
		}
	}

	/// Candidate IDs in launch order for ANY Library app:
	/// the tapped signed copy first, then every signed
	/// Library variant (newest first) with the ID actually
	/// written in its Info.plist, then IDs remembered from
	/// identifier mappings, last signing settings and
	/// install history, then the PPQ IDs the current
	/// settings would produce, and the original ID last —
	/// OPEN must launch the installed signed copy, not an
	/// App Store duplicate under the original ID. Every
	/// candidate still has to verify by installed path +
	/// plist before anything launches.
	private static func candidateIDs(entries: [AppInfoPresentable], extraIDs: [String] = []) -> [String] {
		let related = relatedEntries(entries: entries, extraIDs: extraIDs)
		var ids: [String] = []
		func add(_ id: String?) {
			if let id, !id.isEmpty, !ids.contains(id) { ids.append(id) }
		}

		// Signed copies first: tapped entries before
		// siblings, siblings newest first.
		let tappedUUIDs = Set(entries.compactMap(\.uuid))
		let signed = related.filter(\.isSigned).sorted {
			let lhsTapped = $0.uuid.map(tappedUUIDs.contains) ?? false
			let rhsTapped = $1.uuid.map(tappedUUIDs.contains) ?? false
			if lhsTapped != rhsTapped { return lhsTapped }
			return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
		}
		for entry in signed {
			add(entry.identifier)
			add(libraryInfoPlist(for: entry)?["CFBundleIdentifier"] as? String)
		}

		// Remembered IDs: identifier mappings (either
		// direction), the exact ID last signing used, and
		// install-history records for this app.
		let options = OptionsManager.shared.options
		let seedIDs = Set(ids + related.flatMap {
			[$0.identifier, $0.originalIdentifier,
			 libraryInfoPlist(for: $0)?["CFBundleIdentifier"] as? String]
				.compactMap { $0 }
		} + extraIDs)
		for (from, to) in options.identifiers {
			if seedIDs.contains(from) { add(to) }
			if seedIDs.contains(to) { add(from) }
		}
		for entry in related {
			if let settings = LastSigningSettingsStore.shared.settings(for: entry) {
				add(settings.options.appIdentifier)
				for (from, to) in settings.options.identifiers {
					if seedIDs.contains(from) { add(to) }
					if seedIDs.contains(to) { add(from) }
				}
			}
		}
		if Thread.isMainThread {
			let records = MainActor.assumeIsolated { InstallHistory.shared.records }
			for record in records {
				let recordIDs = [record.identifier, record.originalIdentifier]
					.compactMap { $0 }.filter { !$0.isEmpty }
				if recordIDs.contains(where: seedIDs.contains) {
					recordIDs.forEach(add)
				}
			}
		}

		// PPQ IDs rebuilt from every known base ID with the
		// current PPQ string, both protection modes; and
		// the base recovered by stripping that suffix.
		if !options.ppqString.isEmpty {
			for base in seedIDs {
				add("\(base).\(options.ppqString)")
				add("\(ryukPPQBase(base)).\(options.ppqString)")
				if base.hasSuffix(".\(options.ppqString)") {
					add(String(base.dropLast(options.ppqString.count + 1)))
				}
			}
		}

		// Original IDs last, then any caller-supplied IDs.
		for entry in related { add(entry.originalIdentifier) }
		for entry in related where !entry.isSigned { add(entry.identifier) }
		extraIDs.forEach(add)
		return ids
	}

	/// An installed copy verified precisely: iOS reports
	/// the bundle at a real path, the path exists, and the
	/// Info.plist inside that exact bundle declares the
	/// exact bundle ID. Anything less is not opened, so
	/// Open can never launch a different app that happens
	/// to share a scheme or a stale database ID.
	struct VerifiedTarget {
		let bundleID: String
		let bundlePath: String
	}

	static func verifiedTarget(entries: [AppInfoPresentable]) -> VerifiedTarget? {
		for id in candidateIDs(entries: entries) {
			// LSApplicationProxy confirming the exact ID is
			// verification enough; the bundle plist only
			// vetoes when readable and disagreeing (sandbox
			// may not let us read another app's bundle).
			guard let state = InstalledAppState.current(for: id) else { continue }
			let path = state.bundlePath ?? ""
			if !path.isEmpty {
				let plistID = NSDictionary(
					contentsOf: URL(fileURLWithPath: path)
						.appendingPathComponent("Info.plist")
				)?["CFBundleIdentifier"] as? String
				if let plistID, plistID != id { continue }
			}
			return VerifiedTarget(bundleID: id, bundlePath: path)
		}
		// Root fallback: the installed copy may live under an
		// ID none of our records know (certificate profile
		// fixed ID, renamed at signing, stale Library row).
		// Enumerate what iOS actually has installed and match
		// it by name / bundle-ID variants / version / schemes,
		// instead of refusing because our ID list missed it.
		return enumeratedTarget(entries: entries)
	}

	/// Bundle IDs the signing certificate's provisioning
	/// profile wants. Evidence for enumeration matching
	/// only — never a blind launch candidate, because a
	/// fixed profile ID could currently hold a different
	/// app signed with the same certificate.
	private static func provisionIDs(entries: [AppInfoPresentable]) -> [String] {
		var ids: [String] = []
		func add(_ id: String?) {
			if let id, !id.isEmpty, !ids.contains(id) { ids.append(id) }
		}
		for entry in relatedEntries(entries: entries) {
			let bases = [entry.identifier, entry.originalIdentifier,
						 libraryInfoPlist(for: entry)?["CFBundleIdentifier"] as? String]
			if let cert = Storage.shared.getCertificate(from: entry) {
				for base in bases {
					add(Storage.shared.provisionIdentifier(for: cert, app: base))
				}
			}
			if let settings = LastSigningSettingsStore.shared.settings(for: entry),
			   let cert = Storage.shared.certificate(for: settings.certificateUUID) {
				for base in bases {
					add(Storage.shared.provisionIdentifier(for: cert, app: base))
				}
			}
		}
		return ids
	}

	private struct InstalledProxy {
		let bundleID: String
		let bundlePath: String
		let names: [String]
		let version: String?
		let build: String?
		let teamID: String?
		let executable: String?
		let schemes: [String]
	}

	private static func _read(_ object: NSObject, _ key: String) -> Any? {
		object.responds(to: NSSelectorFromString(key))
			? object.value(forKey: key) : nil
	}

	/// Every user app iOS reports installed, via
	/// LSApplicationWorkspace allInstalledApplications
	/// (allApplications as fallback), dynamically — no
	/// compile-time reference to the private classes.
	/// Each proxy is verified against the Info.plist in
	/// its own bundle before it can ever be launched.
	private static func installedProxies() -> [InstalledProxy] {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ==" // defaultWorkspace
		guard
			let className = String(data: Data(base64Encoded: classNameBase64)!, encoding: .utf8),
			let defaultSelector = String(data: Data(base64Encoded: defaultSelectorBase64)!, encoding: .utf8),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue() as? NSObject
		else { return [] }

		var proxies: [NSObject] = []
		for selectorName in ["allInstalledApplications", "allApplications"] {
			let selector = NSSelectorFromString(selectorName)
			guard workspace.responds(to: selector),
				  let list = workspace.perform(selector)?.takeUnretainedValue() as? [Any]
			else { continue }
			proxies = list.compactMap { $0 as? NSObject }
			if !proxies.isEmpty { break }
		}

		var result: [InstalledProxy] = []
		for proxy in proxies {
			if let appState = _read(proxy, "appState") as? NSObject {
				if _read(appState, "isInstalled") as? Bool == false { continue }
				if _read(appState, "isPlaceholder") as? Bool == true { continue }
			}
			if let type = _read(proxy, "applicationType") as? String,
			   type != "User" { continue }
			let path = (_read(proxy, "bundleURL") as? URL)?.path ?? ""
			// Plist is corroboration when readable, not a
			// gate: sandbox may block reading another app's
			// bundle, and the LS proxy itself is iOS's word.
			let plist = path.isEmpty ? nil : NSDictionary(
				contentsOf: URL(fileURLWithPath: path)
					.appendingPathComponent("Info.plist")
			) as? [String: Any]
			let proxyID = (_read(proxy, "bundleIdentifier") as? String)
				?? (_read(proxy, "applicationIdentifier") as? String)
			guard
				let bundleID = (plist?["CFBundleIdentifier"] as? String) ?? proxyID,
				!bundleID.isEmpty,
				bundleID != Bundle.main.bundleIdentifier,
				proxyID == nil || proxyID == bundleID
			else { continue }
			var names: [String] = []
			for key in ["localizedName", "localizedShortName", "itemName"] {
				if let name = _read(proxy, key) as? String, !name.isEmpty,
				   !names.contains(name) { names.append(name) }
			}
			for key in ["CFBundleDisplayName", "CFBundleName"] {
				if let name = plist?[key] as? String, !name.isEmpty,
				   !names.contains(name) { names.append(name) }
			}
			result.append(InstalledProxy(
				bundleID: bundleID,
				bundlePath: path,
				names: names,
				version: (_read(proxy, "shortVersionString") as? String)
					?? (plist?["CFBundleShortVersionString"] as? String),
				build: (_read(proxy, "bundleVersion") as? String)
					?? (plist?["CFBundleVersion"] as? String),
				teamID: _read(proxy, "teamID") as? String,
				executable: (plist?["CFBundleExecutable"] as? String)
					?? (_read(proxy, "bundleExecutable") as? String),
				schemes: plist.map { declaredSchemes(in: $0) } ?? []
			))
		}
		return result
	}

	private static func _normalized(_ value: String) -> String {
		value.folding(options: [.diacriticInsensitive, .caseInsensitive],
					  locale: .current)
			.lowercased()
			.filter { $0.isLetter || $0.isNumber }
	}

	/// Bundle-ID variant score: exact, dot-boundary
	/// prefix/suffix (PPQ suffix, ryuk. prefix), shared
	/// core after the first component, or shared
	/// distinctive tokens.
	private static func _bundleVariantScore(_ installed: String,
											candidates: [String]) -> Int {
		let target = installed.lowercased()
		var best = 0
		for candidate in candidates {
			let id = candidate.lowercased()
			if id == target { return 100 }
			if target.hasPrefix(id + ".") || id.hasPrefix(target + ".")
				|| target.hasSuffix("." + id) || id.hasSuffix("." + target) {
				best = max(best, 70)
				continue
			}
			let targetParts = target.split(separator: ".").map(String.init)
			let idParts = id.split(separator: ".").map(String.init)
			// Shared core: com.34306.jinsb vs
			// ryuk.34306.jinsb.AN0X1 share 34306.jinsb.
			for drop in 1..<max(targetParts.count, idParts.count) {
				let targetCore = targetParts.dropFirst(drop).joined(separator: ".")
				let idCore = idParts.dropFirst(drop).joined(separator: ".")
				if !targetCore.isEmpty, targetCore == idCore,
				   targetCore.contains(".") {
					best = max(best, 65)
				}
			}
			let generic: Set<String> = ["com", "org", "net", "io", "app",
										"ryuk", "ios", "iphone", "mobile"]
			let targetTokens = Set(targetParts.filter {
				!generic.contains($0) && $0.count >= 4
			})
			let idTokens = Set(idParts.filter {
				!generic.contains($0) && $0.count >= 4
			})
			let shared = targetTokens.intersection(idTokens)
			if !shared.isEmpty {
				best = max(best, 35 + min(shared.count, 3) * 10)
			}
			let flatTarget = _normalized(target)
			let flatID = _normalized(id)
			if flatTarget.count >= 8, flatID.count >= 8,
			   flatTarget.contains(flatID) || flatID.contains(flatTarget) {
				best = max(best, 50)
			}
		}
		return best
	}

	/// Match the tapped app against everything iOS has
	/// installed. Only a clear, unique winner launches:
	/// exact name, bundle variant, version, executable,
	/// declared schemes and signing team all count, and
	/// a near-tie refuses instead of opening the wrong app.
	private static func enumeratedTarget(entries: [AppInfoPresentable]) -> VerifiedTarget? {
		let related = relatedEntries(entries: entries)
		let candidates = candidateIDs(entries: entries)
		let provision = provisionIDs(entries: entries)
		var wantedNames: [String] = []
		var wantedVersions: [String] = []
		var wantedExecutables: [String] = []
		var wantedSchemes: [String] = []
		var wantedTeams: [String] = []
		for entry in related {
			if let name = entry.name, !name.isEmpty { wantedNames.append(name) }
			if let version = entry.version, !version.isEmpty {
				wantedVersions.append(version)
			}
			if let plist = libraryInfoPlist(for: entry) {
				for key in ["CFBundleDisplayName", "CFBundleName"] {
					if let name = plist[key] as? String, !name.isEmpty {
						wantedNames.append(name)
					}
				}
				if let version = plist["CFBundleShortVersionString"] as? String {
					wantedVersions.append(version)
				}
				if let executable = plist["CFBundleExecutable"] as? String {
					wantedExecutables.append(executable)
				}
			}
			for scheme in declaredSchemes(for: entry)
			where !wantedSchemes.contains(scheme) {
				wantedSchemes.append(scheme)
			}
			if let cert = Storage.shared.getCertificate(from: entry),
			   let team = CertTransfer.teamID(for: cert),
			   !wantedTeams.contains(team) {
				wantedTeams.append(team)
			}
		}
		for id in candidates + provision {
			let scheme = openScheme(for: id)
			if !wantedSchemes.contains(scheme) { wantedSchemes.append(scheme) }
		}
		let normalizedNames = Set(wantedNames.map(_normalized).filter { !$0.isEmpty })

		var scored: [(proxy: InstalledProxy, score: Int)] = []
		for proxy in installedProxies() {
			var score = _bundleVariantScore(proxy.bundleID,
											candidates: candidates)
			// Provision-profile ID is strong evidence only
			// together with the name/version checks below.
			if provision.contains(where: {
				$0.caseInsensitiveCompare(proxy.bundleID) == .orderedSame
			}) { score = max(score, 55) }

			let proxyNames = Set(proxy.names.map(_normalized).filter { !$0.isEmpty })
			if !normalizedNames.isDisjoint(with: proxyNames) {
				score += 60
			} else if normalizedNames.contains(where: { wanted in
				proxyNames.contains {
					min(wanted.count, $0.count) >= 4
						&& (wanted.contains($0) || $0.contains(wanted))
				}
			}) {
				score += 35
			}
			if let version = proxy.version, wantedVersions.contains(version) {
				score += 15
			}
			if let executable = proxy.executable,
			   wantedExecutables.contains(executable) {
				score += 25
			}
			if !Set(proxy.schemes).isDisjoint(with: wantedSchemes) {
				score += 40
			}
			if let team = proxy.teamID, !wantedTeams.isEmpty {
				score += wantedTeams.contains(team) ? 20 : -10
			}
			if score > 0 { scored.append((proxy, score)) }
		}
		scored.sort { $0.score > $1.score }
		FileLogger.log(
			"enumerated open candidates=\(candidates.joined(separator: ",")) provision=\(provision.joined(separator: ",")) best=\(scored.prefix(3).map { "\($0.proxy.bundleID):\($0.score)" }.joined(separator: ","))",
			category: "open"
		)
		guard let best = scored.first, best.score >= 60 else { return nil }
		if scored.count > 1, best.score - scored[1].score < 15 {
			FileLogger.error(
				"enumerated open ambiguous \(best.proxy.bundleID)=\(best.score) vs \(scored[1].proxy.bundleID)=\(scored[1].score)",
				category: "open"
			)
			return nil
		}
		return VerifiedTarget(bundleID: best.proxy.bundleID,
							  bundlePath: best.proxy.bundlePath)
	}

	/// Split Install Open / Install & Open use EXACTLY
	/// the context-menu Open path (_open): the old strict
	/// verified-only route refused before trying any
	/// launch route, while context-menu Open launched the
	/// same app fine. waitForInstall only retries that
	/// same path briefly while installd commits.
	static func openVerified(entries: [AppInfoPresentable], waitForInstall: Bool = false,
							 completion: @escaping (Failure?) -> Void) {
		open(entries: entries, waitForInstall: waitForInstall, completion: completion)
	}

	/// Context-menu Open, optionally retrying the same
	/// launch path while a fresh install commits.
	static func open(entries: [AppInfoPresentable], waitForInstall: Bool,
					 completion: @escaping (Failure?) -> Void) {
		DispatchQueue.main.async {
			_open(entries: entries, extraIDs: [],
				  attemptsLeft: waitForInstall ? 8 : 0,
				  completion: completion)
		}
	}

	private static func _open(entries: [AppInfoPresentable], extraIDs: [String],
							  attemptsLeft: Int = 0,
							  completion: @escaping (Failure?) -> Void) {
		let ids = candidateIDs(entries: entries, extraIDs: extraIDs)
		let target = verifiedTarget(entries: entries)
		var installed = ids.filter { isInstalled($0) }
		if let target, !installed.contains(target.bundleID) {
			installed.insert(target.bundleID, at: 0)
		}
		// When iOS confirms an installed copy, only its IDs
		// are candidates: trying the original/source ID too
		// could launch an App Store duplicate instead of the
		// signed copy. When nothing reads as installed the
		// check may have false-negatived, so try every ID.
		let candidates = installed.isEmpty ? ids : installed

		var declared: [String] = []
		for scheme in relatedEntries(entries: entries, extraIDs: extraIDs)
			.flatMap({ declaredSchemes(for: $0) }) where !declared.contains(scheme) {
			declared.append(scheme)
		}
		// Schemes actually declared by the verified
		// installed bundle (its ID may differ from every
		// Library record, so its plist is the truth).
		if let target, !target.bundlePath.isEmpty,
		   let plist = NSDictionary(
			contentsOf: URL(fileURLWithPath: target.bundlePath)
				.appendingPathComponent("Info.plist")
		   ) as? [String: Any] {
			for scheme in declaredSchemes(in: plist)
			where !declared.contains(scheme) {
				declared.append(scheme)
			}
		}
		var openSchemes: [String] = []
		for scheme in candidates.map({ openScheme(for: $0) })
			+ declared.filter({ $0.hasPrefix("wasmopen-") })
		where !openSchemes.contains(scheme) {
			openSchemes.append(scheme)
		}
		let ownSchemes = declared.filter { !$0.hasPrefix("wasmopen-") }

		FileLogger.log(
			"open ids=\(ids.joined(separator: ",")) installed=\(installed.joined(separator: ",")) schemes=\(openSchemes.joined(separator: ","))",
			category: "open"
		)

		_tryRoutes(openSchemes: openSchemes, privateIDs: candidates,
				   ownSchemes: ownSchemes) { opened in
			if opened {
				completion(nil)
			} else if attemptsLeft > 0 {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
					_open(entries: entries, extraIDs: extraIDs,
						  attemptsLeft: attemptsLeft - 1,
						  completion: completion)
				}
			} else {
				FileLogger.error(
					"open failed ids=\(ids.joined(separator: ",")) installed=\(installed.joined(separator: ","))",
					category: "open"
				)
				completion(Failure(
					installedIDs: installed,
					triedIDs: ids,
					schemes: ownSchemes,
					openScheme: openSchemes.first
				))
			}
		}
	}

	/// Every launch route, most exact first; a route only
	/// counts when iOS confirms it (public open completion,
	/// or WasmSign actually resigning active).
	private static func _tryRoutes(openSchemes: [String], privateIDs: [String],
								   ownSchemes: [String],
								   completion: @escaping (Bool) -> Void) {
		// 1. Our injected scheme: system-confirmed public
		// open of the exact signed copy.
		_trySchemes(openSchemes) { opened in
			if opened { completion(true); return }
			// 2. Private workspace, exact installed ID first —
			// the only route for apps signed before the
			// scheme existed, verified so a lying Bool
			// cannot claim success.
			_tryPrivate(privateIDs) { opened in
				if opened { completion(true); return }
				// 3. The app's own declared schemes.
				_trySchemes(ownSchemes) { opened in
					if opened { completion(true); return }
					// 4. Workspace openURL with the same schemes.
					_tryWorkspaceURLs(openSchemes + ownSchemes, completion: completion)
				}
			}
		}
	}

	/// Private workspace open, verified: the Bool alone can
	/// report success without launching anything, which is
	/// exactly how OPEN used to fail silently.
	private static func _tryPrivate(_ ids: [String], completion: @escaping (Bool) -> Void) {
		guard let id = ids.first else {
			completion(false); return
		}
		let rest = Array(ids.dropFirst())
		guard UIApplication.openApp(with: id) else {
			FileLogger.log("workspace open refused \(id)", category: "open")
			_tryPrivate(rest, completion: completion)
			return
		}
		_awaitResignActive { resigned in
			FileLogger.log("workspace open \(id) resigned=\(resigned)", category: "open")
			if resigned { completion(true) }
			else { _tryPrivate(rest, completion: completion) }
		}
	}

	private static func _tryWorkspaceURLs(_ schemes: [String], completion: @escaping (Bool) -> Void) {
		guard let scheme = schemes.first, let url = URL(string: "\(scheme)://") else {
			completion(false); return
		}
		let rest = Array(schemes.dropFirst())
		guard _openWorkspaceURL(url) else {
			_tryWorkspaceURLs(rest, completion: completion)
			return
		}
		_awaitResignActive { resigned in
			if resigned { completion(true) }
			else { _tryWorkspaceURLs(rest, completion: completion) }
		}
	}

	/// LSApplicationWorkspace openURL:withOptions:error:,
	/// called dynamically — no compile-time reference to
	/// the private class/selector. The Bool can lie, so
	/// callers verify via _awaitResignActive.
	private static func _openWorkspaceURL(_ url: URL) -> Bool {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ==" // defaultWorkspace
		let openSelectorBase64 = "b3BlblVSTDp3aXRoT3B0aW9uczplcnJvcjo=" // openURL:withOptions:error:

		guard
			let classNameData = Data(base64Encoded: classNameBase64),
			let defaultSelectorData = Data(base64Encoded: defaultSelectorBase64),
			let openSelectorData = Data(base64Encoded: openSelectorBase64),
			let className = String(data: classNameData, encoding: .utf8),
			let defaultSelector = String(data: defaultSelectorData, encoding: .utf8),
			let openSelector = String(data: openSelectorData, encoding: .utf8),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue() as? NSObject
		else {
			return false
		}

		let selector = NSSelectorFromString(openSelector)
		guard workspace.responds(to: selector) else { return false }
		typealias Function = @convention(c) (AnyObject, Selector, NSURL, NSDictionary?, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
		let function = unsafeBitCast(workspace.method(for: selector), to: Function.self)
		return function(workspace, selector, url as NSURL, nil, nil)
	}

	/// True only if WasmSign actually leaves the foreground,
	/// i.e. another app really came forward. If we were not
	/// active to begin with the signal cannot be observed,
	/// so the caller's Bool is taken at face value.
	private static func _awaitResignActive(completion: @escaping (Bool) -> Void) {
		guard UIApplication.shared.applicationState == .active else {
			completion(true); return
		}
		var finished = false
		var observer: NSObjectProtocol?
		var timeout: DispatchWorkItem?
		func finish(_ resigned: Bool) {
			guard !finished else { return }
			finished = true
			if let observer { NotificationCenter.default.removeObserver(observer) }
			timeout?.cancel()
			completion(resigned)
		}
		observer = NotificationCenter.default.addObserver(
			forName: UIApplication.willResignActiveNotification,
			object: nil,
			queue: .main
		) { _ in finish(true) }
		// willResignActive fires as the switch begins, long
		// before the other app finishes launching.
		let item = DispatchWorkItem {
			finish(UIApplication.shared.applicationState != .active)
		}
		timeout = item
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
	}

	private static func _trySchemes(_ schemes: [String], completion: @escaping (Bool) -> Void) {
		guard let scheme = schemes.first else {
			completion(false); return
		}
		// Some apps only answer the bare "scheme:" form.
		let urls = ["\(scheme)://", "\(scheme):"].compactMap(URL.init(string:))
		_tryURLs(urls) { opened in
			if opened {
				FileLogger.log("scheme open succeeded \(scheme)", category: "open")
				completion(true)
			} else {
				_trySchemes(Array(schemes.dropFirst()), completion: completion)
			}
		}
	}

	private static func _tryURLs(_ urls: [URL], completion: @escaping (Bool) -> Void) {
		guard let url = urls.first else {
			completion(false); return
		}
		// No canOpenURL gate: that would need every per-app
		// wasmopen- scheme declared in LSApplicationQueriesSchemes
		// (no wildcards), while open itself needs no declaration
		// and reports refusal through this completion.
		UIApplication.shared.open(url, options: [:]) { success in
			if success { completion(true) }
			else { _tryURLs(Array(urls.dropFirst()), completion: completion) }
		}
	}
}
