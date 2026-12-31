//
//  UpdateNotifications.swift
//  RyukSign
//
//  Local notifications for library app updates, new source/GitHub releases,
//  and revoked certificates. Checked on app open and from BGAppRefresh.
//

import Foundation
import UIKit
import UserNotifications
import AltSourceKit

@MainActor
enum UpdateNotifications {
	static let enabledKey = "RyukSign.updateNotifications"
	static let libraryKey = "RyukSign.updateNotifications.library"
	static let releasesKey = "RyukSign.updateNotifications.releases"
	static let gitHubKey = "RyukSign.updateNotifications.github"
	static let backgroundKey = "RyukSign.updateNotifications.background"

	private static let _perSourceKey = "RyukSign.updateNotifications.perSource"
	private static let _knownReleasesKey = "RyukSign.updateNotifications.knownReleases"
	private static let _seededKey = "RyukSign.updateNotifications.seeded"
	private static let _notifiedUpdatesKey = "RyukSign.updateNotifications.notifiedUpdates"
	private static let _notifiedRevokedKey = "RyukSign.updateNotifications.notifiedRevoked"
	private static let _lastCheckKey = "RyukSign.updateNotifications.lastCheck"
	private static let _seededSourcesKey = "RyukSign.updateNotifications.seededSources"
	private static let _claimedAppVersionsKey = "RyukSign.updateNotifications.claimedAppVersions"
	private static let _stableBaselineKey = "RyukSign.updateNotifications.stableBaseline"
	/// Per check at most this many individual alerts; anything beyond
	/// collapses into ONE summary notification (and is still marked
	/// seen, so it never re-alerts on the next refresh/relaunch).
	private static let _maxIndividual = 3

	private static var _isChecking = false

	nonisolated static var isEnabled: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}

	/// Whether update checks may also run in the background (BGAppRefresh),
	/// not only when RyukSign is opened.
	nonisolated static var backgroundEnabled: Bool {
		UserDefaults.standard.object(forKey: backgroundKey) as? Bool ?? true
	}

	/// Background checks need both the master toggle and the background toggle.
	nonisolated static var backgroundChecksEnabled: Bool {
		isEnabled && backgroundEnabled
	}

	static var libraryEnabled: Bool {
		UserDefaults.standard.object(forKey: libraryKey) as? Bool ?? true
	}

	static var releasesEnabled: Bool {
		UserDefaults.standard.object(forKey: releasesKey) as? Bool ?? true
	}

	static var gitHubEnabled: Bool {
		UserDefaults.standard.object(forKey: gitHubKey) as? Bool ?? true
	}

	static func isSourceEnabled(_ sourceID: String) -> Bool {
		_perSource()[sourceID] ?? true
	}

	static func setSourceEnabled(_ enabled: Bool, sourceID: String) {
		var map = _perSource()
		map[sourceID] = enabled
		UserDefaults.standard.set(map, forKey: _perSourceKey)
	}

	/// "v1.2", " 1.2 " and "1.2" are the same release; sources
	/// disagree on the spelling, so the ledger normalizes it.
	static func normalizedVersion(_ version: String) -> String {
		var v = version.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if v.hasPrefix("v"), v.dropFirst().first?.isNumber == true {
			v = String(v.dropFirst())
		}
		return v
	}

	private static func _claimKeys(bundleID: String?, version: String, fallbackName: String?) -> [String] {
		let version = normalizedVersion(version)
		guard !version.isEmpty else { return [] }
		var keys: [String] = []
		if let bundleID, !bundleID.isEmpty {
			keys.append(bundleID.lowercased() + "|" + version)
		}
		if let fallbackName {
			let name = fallbackName
				.trimmingCharacters(in: .whitespacesAndNewlines)
				.lowercased()
			if !name.isEmpty {
				keys.append("name:" + name + "|" + version)
			}
		}
		return keys
	}

	/// One notification per app version across library updates, source
	/// releases and the watchlist: whoever claims it first posts, the
	/// other paths stay silent instead of duplicating the same alert.
	/// BOTH identities are claimed (bundle ID and name): one catalog
	/// may carry the bundle ID while another only has the name, and
	/// claiming just one let the other path re-notify the same app.
	static func claimAppVersion(bundleID: String?, version: String, fallbackName: String? = nil) -> Bool {
		let keys = _claimKeys(bundleID: bundleID, version: version, fallbackName: fallbackName)
		guard !keys.isEmpty else { return true }
		var claimed = UserDefaults.standard.stringArray(forKey: _claimedAppVersionsKey) ?? []
		let claimedSet = Set(claimed)
		guard keys.allSatisfy({ !claimedSet.contains($0) }) else { return false }
		claimed.append(contentsOf: keys)
		UserDefaults.standard.set(Array(claimed.suffix(1000)), forKey: _claimedAppVersionsKey)
		return true
	}

	/// The same deterministic identifier on every path, so even if a
	/// claim ever raced, iOS replaces the delivered notification
	/// instead of stacking a second banner for the same app version.
	static func appVersionNotificationID(bundleID: String?, version: String, fallbackName: String? = nil) -> String {
		let key = _claimKeys(bundleID: bundleID, version: version, fallbackName: fallbackName).first
			?? "unknown|" + normalizedVersion(version)
		return "app-update." + key
	}

	private static func _perSource() -> [String: Bool] {
		UserDefaults.standard.dictionary(forKey: _perSourceKey) as? [String: Bool] ?? [:]
	}

	/// Asks for notification permission if it was never decided.
	@discardableResult
	static func ensureAuthorization() async -> Bool {
		let center = UNUserNotificationCenter.current()
		let settings = await center.notificationSettings()
		switch settings.authorizationStatus {
		case .authorized, .provisional, .ephemeral:
			return true
		case .notDetermined:
			return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
		default:
			return false
		}
	}

	static func authorizationStatus() async -> UNAuthorizationStatus {
		await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
	}

	/// On-open check, throttled so switching apps doesn't
	/// refetch everything: 5 minutes, matching the resume
	/// gate — at 60s every return after a minute away paid
	/// a stale refresh + full-catalog diff on the main
	/// actor seconds after resume (the heaviness). A long
	/// absence still checks immediately on return.
	static func checkOnOpen() async {
		let last = UserDefaults.standard.double(forKey: _lastCheckKey)
		guard Date().timeIntervalSince1970 - last > 300 else { return }
		await check()
	}

	struct CheckSummary {
		let ran: Bool
		let authorized: Bool
		let libraryUpdates: Int
	}

	/// Manual "Check Now": never silently dropped. If a launch or
	/// background check is already running, wait for it to finish,
	/// then run a fresh forced check and report what was found.
	static func checkNow() async -> CheckSummary {
		while _isChecking {
			try? await Task.sleep(nanoseconds: 300_000_000)
		}
		return await check(forceRefresh: true)
	}

	/// Full check: refresh sources, then diff library updates, source
	/// releases (GitHub included) and certificate revocation.
	/// Background wakes get ~30s (refresh) to a few minutes (processing),
	/// so they only refetch stale sources instead of forcing every catalog.
	@discardableResult
	static func check(background: Bool = false, forceRefresh: Bool = false) async -> CheckSummary {
		guard isEnabled, !_isChecking else {
			return CheckSummary(ran: false, authorized: false, libraryUpdates: AppUpdateChecker.shared.updates.count)
		}
		_isChecking = true
		defer { _isChecking = false }
		UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: _lastCheckKey)

		let authorized = await ensureAuthorization()

		// WasmSign's own update goes FIRST: it is one small
		// conditional request, and its notification/card must not
		// wait behind refreshing every source catalog (which can
		// take most of a background wake). Baseline/dedupe
		// semantics below are untouched — the self-update path
		// claims nothing in the app-version ledger.
		// A "background" check that happens to run while the app
		// is actually in the foreground (keep-alive's timer)
		// prompts with the card instead of posting a banner over
		// the app the user is looking at.
		if background, UIApplication.shared.applicationState != .active {
			await SelfUpdateManager.shared.checkInBackground()
		} else if SelfUpdateManager.shared.isAutoCheckEnabled {
			await SelfUpdateManager.shared.check(autoPrompt: true)
		}

		// On-open/background checks refresh stale sources only.
		// Forcing every catalog here meant each return to the
		// app (after the 60s throttle) re-fetched and
		// re-decoded all sources on top of the launch load —
		// the resume hang. Manual Check Now still forces all
		// via forceRefresh.
		if !forceRefresh {
			await SourcesViewModel.shared.refreshStale(Storage.shared.getSources())
		} else {
			await SourcesViewModel.shared.fetchSources(Storage.shared.getSources(), refresh: true)
		}
		await AppUpdateChecker.shared.recompute()
		// Baselines advance even while a category is toggled off, so
		// turning it back on never floods alerts for everything that
		// landed meanwhile.
		// ONE summary for the whole check: library, releases and
		// watchlist overflow used to post up to three near-identical
		// "more updates available" banners back to back.
		var overflow = _notifyLibraryUpdates(notify: libraryEnabled && authorized)
		overflow += _notifyNewReleases(notify: releasesEnabled && authorized)
		_checkCertificates()
		overflow += await WatchlistManager.shared.checkNow(postSummary: false)
		if overflow > 0, authorized {
			_post(
				id: "update.summary",
				title: "WasmSign",
				body: "\(overflow) more updates available",
				kind: .appUpdate, route: .updates
			)
		}
		await TelegramFilesModel.shared.checkPinnedChannelsForNewFiles()
		return CheckSummary(ran: true, authorized: authorized, libraryUpdates: AppUpdateChecker.shared.updates.count)
	}

	// MARK: - Library updates

	/// Returns how many eligible updates overflowed the individual
	/// cap; the caller folds them into the check's single summary.
	@discardableResult
	private static func _notifyLibraryUpdates(notify: Bool) -> Int {
		// Ordered ledger: truncating a Set drops arbitrary entries,
		// which could forget a recent update and re-notify it while
		// it is still sitting in the updates list.
		var notified = UserDefaults.standard.stringArray(forKey: _notifiedUpdatesKey) ?? []
		let notifiedSet = Set(notified)
		var fresh: [AppUpdate] = []
		for update in AppUpdateChecker.shared.updates {
			let key = update.id.lowercased() + "|" + normalizedVersion(update.best.version)
			guard !notifiedSet.contains(key) else { continue }
			fresh.append(update)
		}
		// Every fresh update is marked notified in this same check:
		// overflow goes into one summary instead of staying
		// pending and flooding the next refresh/relaunch.
		for update in fresh {
			notified.append(update.id.lowercased() + "|" + normalizedVersion(update.best.version))
		}
		UserDefaults.standard.set(Array(notified.suffix(500)), forKey: _notifiedUpdatesKey)

		guard notify else { return 0 }
		let eligible = fresh.filter {
			claimAppVersion(bundleID: $0.id, version: $0.best.version, fallbackName: $0.name)
		}
		for update in eligible.prefix(_maxIndividual) {
			_post(
				id: appVersionNotificationID(bundleID: update.id, version: update.best.version, fallbackName: update.name),
				title: update.name,
				body: "Update \(update.best.version) available",
				iconURL: update.best.app.iconURL,
				bundleID: update.id,
				kind: .appUpdate,
				route: .app(appID: update.best.app.currentUniqueId, appName: update.name, sourceID: update.best.sourceID)
			)
		}
		return max(0, eligible.count - _maxIndividual)
	}

	// MARK: - Source / GitHub releases

	private struct _Release {
		let key: String
		let sourceID: String
		let appID: String
		let sourceName: String
		let appName: String
		let bundleID: String?
		let version: String
		let notifyEnabled: Bool
		let iconURL: URL?
	}

	/// Pure diff, kept separate so the logic is easy to verify:
	/// a release is new when the app was unseen or its version got newer.
	nonisolated static func newReleaseKeys(known: [String: String], current: [String: String]) -> [String] {
		current.compactMap { key, version in
			guard let old = known[key] else { return key }
			return AppUpdateChecker.isNewerVersion(version, than: old) ? key : nil
		}
	}

	/// Returns overflow past the individual cap for the single summary.
	@discardableResult
	private static func _notifyNewReleases(notify: Bool) -> Int {
		var current: [String: String] = [:]
		var details: [String: _Release] = [:]

		for (source, repo) in SourcesViewModel.shared.sources {
			guard let sourceID = source.identifier,
				  sourceID != BuiltInSources.gamesIdentifier else { continue }
			// Disabled sources still feed the baseline (seen = seen);
			// they just never post. Re-enabling one stays quiet about
			// everything that landed while it was off.
			let isGitHub = source.sourceURL.flatMap { GitHubSource.parse($0) } != nil
			let notifyEnabled = notify && isSourceEnabled(sourceID)
				&& !(isGitHub && !gitHubEnabled)
			let sourceName = source.name ?? repo.name ?? sourceID
			for app in repo.apps {
				guard let version = app.currentVersion, !version.isEmpty else { continue }
				// STABLE identity only: bundle ID, else normalized name.
				// currentUniqueId embeds the download URL — or a fresh
				// per-decode UUID for versions[] catalogs — so keying the
				// baseline on it made every old release look unseen on
				// every refresh and re-notify in batches.
				let identity = app.id?.lowercased()
					?? "name:" + app.currentName.lowercased()
				let key = sourceID + "|" + identity
				if let existing = current[key],
				   !AppUpdateChecker.isNewerVersion(version, than: existing) {
					continue
				}
				current[key] = version
				details[key] = _Release(key: key, sourceID: sourceID, appID: app.currentUniqueId, sourceName: sourceName, appName: app.currentName, bundleID: app.id, version: version, notifyEnabled: notifyEnabled, iconURL: app.iconURL)
			}
		}
		guard !current.isEmpty else { return 0 }

		let defaults = UserDefaults.standard
		let presentSources = Set(details.values.map(\.sourceID))

		// First run on the stable-key baseline (fresh install, or the
		// upgrade from the unstable-key baseline): record everything
		// currently in the sources SILENTLY. Only releases that appear
		// or get newer after this point may notify.
		guard defaults.bool(forKey: _stableBaselineKey) else {
			defaults.set(current, forKey: _knownReleasesKey)
			defaults.set(Array(presentSources), forKey: _seededSourcesKey)
			defaults.set(true, forKey: _seededKey)
			defaults.set(true, forKey: _stableBaselineKey)
			return 0
		}

		let known = defaults.dictionary(forKey: _knownReleasesKey) as? [String: String] ?? [:]
		var seededSources = Set(defaults.stringArray(forKey: _seededSourcesKey) ?? [])
		// A source seen for the first time only records its baseline:
		// adding a source must not flood alerts for its whole catalog.
		let freshSources = presentSources.subtracting(seededSources)
		seededSources.formUnion(presentSources)
		defaults.set(Array(seededSources), forKey: _seededSourcesKey)

		// Truly new since last seen: unseen app in a known source, or a
		// version newer than the recorded baseline. Deduped across
		// sources by app identity + version, persistently claimed so
		// library/watchlist alerts for the same version stay silent.
		var seenIdentities: Set<String> = []
		let fresh = Self.newReleaseKeys(known: known, current: current)
			.compactMap { details[$0] }
			.filter { $0.notifyEnabled && !freshSources.contains($0.sourceID) }
			.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
			.filter {
				let identity = ($0.bundleID?.lowercased() ?? "name:" + $0.appName.lowercased())
					+ "|" + normalizedVersion($0.version)
				return seenIdentities.insert(identity).inserted
			}
			.filter {
				claimAppVersion(bundleID: $0.bundleID, version: $0.version, fallbackName: $0.appName)
			}

		for release in fresh.prefix(_maxIndividual) {
			_post(
				id: appVersionNotificationID(bundleID: release.bundleID, version: release.version, fallbackName: release.appName),
				title: release.appName,
				body: "Update \(release.version) available",
				iconURL: release.iconURL,
				bundleID: release.bundleID,
				kind: .sourceRelease,
				route: .app(appID: release.appID, appName: release.appName, sourceID: release.sourceID)
			)
		}

		// Baseline advances for EVERYTHING seen in this check —
		// posted, summarized, or from a brand-new source — so no
		// refresh or relaunch can ever re-notify it. Entries for
		// sources/apps absent this check are kept, so a source that
		// temporarily fails to load does not re-alert when it returns.
		var merged = known
		for (key, version) in current { merged[key] = version }
		if merged != known { defaults.set(merged, forKey: _knownReleasesKey) }
		if !defaults.bool(forKey: _seededKey) { defaults.set(true, forKey: _seededKey) }
		return max(0, fresh.count - _maxIndividual)
	}

	// MARK: - Certificates

	private static func _checkCertificates() {
		// Kick off revocation (OCSP) checks; results land in cert.revoked
		// and are picked up here on this or the next pass.
		for cert in Storage.shared.getAllCertificates() where !cert.revoked {
			Storage.shared.revokagedCertificate(for: cert)
		}

		guard CertificateReminders.isEnabled else { return }
		let revokedUUIDs = Set(Storage.shared.getAllCertificates().filter(\.revoked).compactMap(\.uuid))
		var notified = Set(UserDefaults.standard.stringArray(forKey: _notifiedRevokedKey) ?? []).intersection(revokedUUIDs)
		for cert in Storage.shared.getAllCertificates() where cert.revoked {
			guard let uuid = cert.uuid, !notified.contains(uuid) else { continue }
			notified.insert(uuid)
			let name = cert.nickname
				?? Storage.shared.getFile(.provision, from: cert).flatMap { CertificateReader($0).decoded?.Name }
				?? .localized("Your certificate")
			_post(
				id: "certificate-revoked.\(uuid)",
				title: "WasmSign",
				body: "Certificate revoked: \(name)",
				kind: .certificate, route: .certificates
			)
		}
		UserDefaults.standard.set(Array(notified), forKey: _notifiedRevokedKey)
		CertificateReminders.reschedule()
	}

	// MARK: - Posting

	private static func _post(id: String, title: String, body: String,
							  iconURL: URL? = nil, bundleID: String? = nil,
							  kind: NotificationRouter.Kind, route: NotificationRouter.Route) {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		NotificationRouter.configure(content, kind: kind, route: route)
		// Icon badge always equals the Home bell count.
		content.badge = NSNumber(value: GeneralUpdatesModel.shared.badgeCount)
		Task {
			let decorated = await NotificationAppIcon.decorate(
				content, appName: title, bundleID: bundleID, iconURL: iconURL)
			try? await UNUserNotificationCenter.current().add(
				UNNotificationRequest(identifier: id, content: decorated, trigger: nil))
		}
	}
}

/// App icon as a side thumbnail attachment on the
/// notification, when the app is installed. Title stays
/// the app name; no main-icon replacement.
enum NotificationAppIcon {
	static func decorate(_ content: UNMutableNotificationContent,
						 appName: String, bundleID: String?,
						 iconURL: URL?) async -> UNNotificationContent {
		guard let bundleID, !bundleID.isEmpty,
			  AppOpener.isInstalled(bundleID),
			  let iconURL,
			  let (data, _) = try? await URLSession.shared.data(from: iconURL),
			  let image = UIImage(data: data),
			  // Re-encode as PNG: source icons are often JPEG
			  // bytes, and JPEG data in a .png file made
			  // UNNotificationAttachment reject/blank it.
			  let png = image.pngData()
		else { return content }
		// Unique per notification: a shared path let a
		// second alert overwrite the first's thumbnail
		// before iOS copied it.
		let file = FileManager.default.temporaryDirectory
			.appendingPathComponent("notif-icon-\(UUID().uuidString).png")
		let pngData = png
		if (try? pngData.write(to: file)) != nil,
		   let attachment = try? UNNotificationAttachment(
			identifier: "app-icon", url: file) {
			content.attachments = [attachment]
		}
		return content
	}
}
