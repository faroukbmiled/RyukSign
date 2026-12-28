//
//  UpdateNotifications.swift
//  RyukSign
//
//  Local notifications for library app updates, new source/GitHub releases,
//  and revoked certificates. Checked on app open and from BGAppRefresh.
//

import Foundation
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
	private static let _knownNewsKey = "RyukSign.updateNotifications.knownNews"
	private static let _maxIndividual = 8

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

	/// On-open check, throttled so switching apps doesn't refetch everything.
	static func checkOnOpen() async {
		let last = UserDefaults.standard.double(forKey: _lastCheckKey)
		guard Date().timeIntervalSince1970 - last > 10 * 60 else { return }
		await check()
	}

	/// Full check: refresh sources, then diff library updates, source
	/// releases (GitHub included) and certificate revocation.
	/// Background wakes get ~30s (refresh) to a few minutes (processing),
	/// so they only refetch stale sources instead of forcing every catalog.
	static func check(background: Bool = false) async {
		guard isEnabled, !_isChecking else { return }
		_isChecking = true
		defer { _isChecking = false }
		UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: _lastCheckKey)

		guard await ensureAuthorization() else { return }

		if background || !(UserDefaults.standard.object(forKey: AppUpdateChecker.launchCheckKey) as? Bool ?? true) {
			await SourcesViewModel.shared.refreshStale(Storage.shared.getSources())
		} else {
			await SourcesViewModel.shared.fetchSources(Storage.shared.getSources(), refresh: true)
		}
		await AppUpdateChecker.shared.recompute()

		// RyukSign's own fork releases ride the same check/settings.
		if background {
			await SelfUpdateManager.shared.checkInBackground()
		} else if SelfUpdateManager.shared.isAutoCheckEnabled {
			await SelfUpdateManager.shared.check()
		}
		if libraryEnabled { _notifyLibraryUpdates() }
		if releasesEnabled { _notifyNewReleases(); _notifySourceNews() }
		_checkCertificates()
		await WatchlistManager.shared.checkNow()
		await TelegramFilesModel.shared.checkPinnedChannelsForNewFiles()
	}

	// MARK: - Library updates

	private static func _notifyLibraryUpdates() {
		var notified = Set(UserDefaults.standard.stringArray(forKey: _notifiedUpdatesKey) ?? [])
		var fresh: [AppUpdate] = []
		for update in AppUpdateChecker.shared.updates {
			let key = update.id + "|" + update.best.version
			guard !notified.contains(key) else { continue }
			notified.insert(key)
			fresh.append(update)
		}
		UserDefaults.standard.set(Array(notified.suffix(500)), forKey: _notifiedUpdatesKey)

		for update in fresh.prefix(_maxIndividual) {
			_post(
				id: "update.\(update.id).\(update.best.version)",
				title: .localized("Update Available"),
				body: .localized(
					"%@ %@ is available in %@ (you have %@).",
					arguments: update.name, update.best.version, update.best.sourceName, update.installedVersion
				),
				kind: .appUpdate,
				route: .app(appID: update.best.app.currentUniqueId, appName: update.name, sourceID: update.best.sourceID)
			)
		}
		if fresh.count > _maxIndividual {
			_post(
				id: "update.summary.\(Int(Date().timeIntervalSince1970))",
				title: .localized("Updates Available"),
				body: .localized("%lld more apps have updates waiting.", arguments: fresh.count - _maxIndividual),
				kind: .appUpdate, route: .updates
			)
		}
	}

	// MARK: - Source / GitHub releases

	private struct _Release {
		let key: String
		let sourceID: String
		let appID: String
		let sourceName: String
		let appName: String
		let version: String
	}

	/// Pure diff, kept separate so the logic is easy to verify:
	/// a release is new when the app was unseen or its version got newer.
	nonisolated static func newReleaseKeys(known: [String: String], current: [String: String]) -> [String] {
		current.compactMap { key, version in
			guard let old = known[key] else { return key }
			return AppUpdateChecker.isNewerVersion(version, than: old) ? key : nil
		}
	}

	private static func _notifyNewReleases() {
		var current: [String: String] = [:]
		var details: [String: _Release] = [:]

		for (source, repo) in SourcesViewModel.shared.sources {
			guard let sourceID = source.identifier, isSourceEnabled(sourceID) else { continue }
			let isGitHub = source.sourceURL.flatMap { GitHubSource.parse($0) } != nil
			if isGitHub, !gitHubEnabled { continue }
			let sourceName = source.name ?? repo.name ?? sourceID
			for app in repo.apps {
				guard let version = app.currentVersion, !version.isEmpty else { continue }
				let key = sourceID + "|" + app.currentUniqueId
				current[key] = version
				details[key] = _Release(key: key, sourceID: sourceID, appID: app.currentUniqueId, sourceName: sourceName, appName: app.currentName, version: version)
			}
		}
		guard !current.isEmpty else { return }

		let defaults = UserDefaults.standard
		let known = defaults.dictionary(forKey: _knownReleasesKey) as? [String: String] ?? [:]
		let seeded = defaults.bool(forKey: _seededKey)

		// First run only records the baseline, so enabling notifications
		// doesn't flood the user with every existing release.
		if seeded {
			let fresh = Self.newReleaseKeys(known: known, current: current)
				.compactMap { details[$0] }
				.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
			for release in fresh.prefix(_maxIndividual) {
				_post(
					id: "release.\(release.key).\(release.version)",
					title: .localized("New Release"),
					body: .localized(
						"%@ %@ just landed in %@.",
						arguments: release.appName, release.version, release.sourceName
					),
					kind: .sourceRelease,
					route: .app(appID: release.appID, appName: release.appName, sourceID: release.sourceID)
				)
			}
			if fresh.count > _maxIndividual {
				_post(
					id: "release.summary.\(Int(Date().timeIntervalSince1970))",
					title: .localized("New Releases"),
					body: .localized("%lld more new releases in your sources.", arguments: fresh.count - _maxIndividual),
					kind: .sourceRelease, route: .updates
				)
			}
		}

		var merged = known
		for (key, version) in current { merged[key] = version }
		defaults.set(merged, forKey: _knownReleasesKey)
		defaults.set(true, forKey: _seededKey)
	}

	// MARK: - Source news

	private static func _notifySourceNews() {
		var current: [String: String] = [:]
		for (source, repo) in SourcesViewModel.shared.sources {
			guard let sourceID = source.identifier, isSourceEnabled(sourceID) else { continue }
			for item in repo.news ?? [] {
				let key = sourceID + "|" + item.id
				current[key] = item.title
			}
		}
		guard !current.isEmpty else { return }
		let defaults = UserDefaults.standard
		let known = defaults.dictionary(forKey: _knownNewsKey) as? [String: String]
		if let known {
			for (key, title) in current where known[key] == nil {
				_post(
					id: "news.\(key)",
					title: .localized("Source News"),
					body: title,
					kind: .sourceNews,
					route: .source(sourceID: String(key.split(separator: "|", maxSplits: 1).first ?? ""))
				)
			}
		}
		var merged = known ?? [:]
		for (key, title) in current { merged[key] = title }
		defaults.set(merged, forKey: _knownNewsKey)
	}

	// MARK: - Certificates

	private static func _checkCertificates() {
		// Kick off revocation (OCSP) checks; results land in cert.revoked
		// and are picked up here on this or the next pass.
		for cert in Storage.shared.getAllCertificates() where !cert.revoked {
			Storage.shared.revokagedCertificate(for: cert)
		}

		guard CertificateReminders.isEnabled else { return }
		var notified = Set(UserDefaults.standard.stringArray(forKey: _notifiedRevokedKey) ?? [])
		for cert in Storage.shared.getAllCertificates() where cert.revoked {
			guard let uuid = cert.uuid, !notified.contains(uuid) else { continue }
			notified.insert(uuid)
			let name = cert.nickname
				?? Storage.shared.getFile(.provision, from: cert).flatMap { CertificateReader($0).decoded?.Name }
				?? .localized("Your certificate")
			_post(
				id: "certificate-revoked.\(uuid)",
				title: .localized("Certificate Revoked"),
				body: .localized("%@ was revoked. Import a new certificate to keep signing.", arguments: name),
				kind: .certificate, route: .certificates
			)
		}
		UserDefaults.standard.set(Array(notified), forKey: _notifiedRevokedKey)
		CertificateReminders.reschedule()
	}

	// MARK: - Posting

	private static func _post(id: String, title: String, body: String, kind: NotificationRouter.Kind, route: NotificationRouter.Route) {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		NotificationRouter.configure(content, kind: kind, route: route)
		content.badge = NSNumber(value: max(1, AppUpdateChecker.shared.updateCount))
		UNUserNotificationCenter.current().add(
			UNNotificationRequest(identifier: id, content: content, trigger: nil)
		)
	}
}
