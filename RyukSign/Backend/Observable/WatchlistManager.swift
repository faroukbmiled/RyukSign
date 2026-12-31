//
//  WatchlistManager.swift
//  RyukSign
//
//  "Notify me when this app updates" watchlist (app detail page).
//  Entries persist in UserDefaults with the version seen when the watch
//  started (or last notified about). Whenever SourcesViewModel publishes
//  fresh catalogs — launch load, pull-to-refresh, and the refresh inside
//  UpdateNotifications.check() — watched apps are diffed and a local
//  notification is posted for a newer version, honoring the master
//  update-notifications toggle and authorization in UpdateNotifications.
//
//  Integration note for the coordinator: this manager starts observing as
//  soon as `shared` is first touched (the app detail page does). To also
//  cover a cold launch where no detail page is opened, touch
//  `WatchlistManager.shared` at app start or call
//  `await WatchlistManager.shared.checkNow()` from
//  UpdateNotifications.check() after AppUpdateChecker.recompute().
//

import Foundation
import Combine
import UserNotifications
import AltSourceKit
import NimbleExtensions

@MainActor
final class WatchlistManager: ObservableObject {
	static let shared = WatchlistManager()

	struct Entry: Codable, Identifiable, Hashable, Sendable {
		/// Bundle ID when the source provides one, else "name|sourceID".
		let id: String
		let bundleID: String?
		let name: String
		/// AltSource.identifier of the source the watch started from.
		/// nil = match the app in any source.
		let sourceID: String?
		let sourceName: String?
		/// Version the user has already been told about (baseline at watch
		/// start, advanced only after a notification is posted).
		var lastSeenVersion: String?
		let addedAt: Date
	}

	@Published private(set) var entries: [Entry] = []

	private static let _defaultsKey = "RyukSign.watchlist"
	private static let _maxIndividual = 3
	private var _cancellables = Set<AnyCancellable>()
	private var _isChecking = false

	private init() {
		if let data = UserDefaults.standard.data(forKey: Self._defaultsKey),
		   let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
			entries = decoded
		}

		// Ride the existing source-refresh pipeline: every catalog reload
		// (including the one UpdateNotifications.check() performs on open
		// and from BGAppRefresh) re-diffs the watchlist.
		SourcesViewModel.shared.$sources
			.debounce(for: .milliseconds(800), scheduler: RunLoop.main)
			.sink { [weak self] _ in
				Task { @MainActor in await self?.checkNow() }
			}
			.store(in: &_cancellables)
	}

	// MARK: - Queries

	static func key(bundleID: String?, name: String, sourceID: String?) -> String {
		if let bundleID, !bundleID.isEmpty { return bundleID }
		return name + "|" + (sourceID ?? "")
	}

	func isWatching(_ app: ASRepository.App, in source: ASRepository) -> Bool {
		let sourceID = SourcesViewModel.shared.sourceID(for: source) ?? source.id
		let key = Self.key(bundleID: app.id, name: app.currentName, sourceID: sourceID)
		return entries.contains { $0.id == key }
	}

	// MARK: - Actions

	/// Toggles the watch for an app. Returns notification authorization
	/// when a watch was added (false = added, but notifications are off
	/// for RyukSign, so nothing will be delivered until they're enabled),
	/// and nil when the watch was removed.
	@discardableResult
	func toggle(_ app: ASRepository.App, in source: ASRepository) async -> Bool? {
		let sourceID = SourcesViewModel.shared.sourceID(for: source) ?? source.id
		let key = Self.key(bundleID: app.id, name: app.currentName, sourceID: sourceID)

		if entries.contains(where: { $0.id == key }) {
			entries.removeAll { $0.id == key }
			_save()
			return nil
		}

		entries.append(Entry(
			id: key,
			bundleID: app.id,
			name: app.currentName,
			sourceID: sourceID,
			sourceName: source.name,
			lastSeenVersion: app.currentVersion,
			addedAt: Date()
		))
		_save()
		return await UpdateNotifications.ensureAuthorization()
	}

	func remove(_ entry: Entry) {
		entries.removeAll { $0.id == entry.id }
		_save()
	}

	// MARK: - Checking

	/// Diffs every watched app against the currently loaded catalogs and
	/// posts a notification for each newer version. Safe to call often:
	/// baselines only advance after a notification is posted, so repeat
	/// calls never re-notify the same version.
	/// Returns overflow past the individual cap. Callers running a
	/// combined check pass postSummary: false and fold the count
	/// into their single summary instead of a second banner.
	@discardableResult
	func checkNow(postSummary: Bool = true) async -> Int {
		guard !_isChecking, !entries.isEmpty, UpdateNotifications.isEnabled else { return 0 }
		_isChecking = true
		defer { _isChecking = false }

		guard await UpdateNotifications.ensureAuthorization() else { return 0 }

		// Snapshot (source identifier, catalog) pairs on the main actor;
		// ASRepository values are Sendable, AltSource objects are not read
		// beyond their identifier here.
		let catalogs: [(sourceID: String?, sourceName: String?, repository: ASRepository)] =
			SourcesViewModel.shared.sources.map { alt, repo in
				(alt.identifier, alt.name ?? repo.name, repo)
			}
		guard !catalogs.isEmpty else { return 0 }

		var posted = 0
		var overflow = 0
		var changed = false

		for index in entries.indices {
			let entry = entries[index]
			guard let match = _newestMatch(for: entry, in: catalogs),
				  let version = match.app.currentVersion, !version.isEmpty
			else { continue }

			guard let lastSeen = entry.lastSeenVersion, !lastSeen.isEmpty else {
				// No baseline yet (watched before any version was known):
				// record it silently instead of notifying about the
				// version that was already there.
				entries[index].lastSeenVersion = version
				changed = true
				continue
			}

			guard AppUpdateChecker.isNewerVersion(version, than: lastSeen) else { continue }
			// Library/source alerts for this exact version already went
			// out: advance silently instead of posting a duplicate.
			guard UpdateNotifications.claimAppVersion(bundleID: entry.bundleID, version: version, fallbackName: entry.name) else {
				entries[index].lastSeenVersion = version
				changed = true
				continue
			}

			// Baseline advances for every newer version in this check;
			// beyond the cap they collapse into one summary instead of
			// staying pending and flooding the next refresh.
			entries[index].lastSeenVersion = version
			changed = true
			if posted < Self._maxIndividual {
				_post(entry: entry, version: version, sourceName: match.sourceName ?? entry.sourceName ?? "", appID: match.app.currentUniqueId, sourceID: match.sourceID ?? entry.sourceID, iconURL: match.app.iconURL)
				posted += 1
			} else {
				overflow += 1
			}
		}

		if overflow > 0, postSummary {
			let content = UNMutableNotificationContent()
			content.title = "WasmSign"
			content.body = "\(overflow) more updates available"
			content.sound = .default
			content.badge = NSNumber(value: GeneralUpdatesModel.shared.badgeCount)
			NotificationRouter.configure(content, kind: .watchlist, route: .updates)
			Task { try? await UNUserNotificationCenter.current().add(
				UNNotificationRequest(identifier: "update.summary", content: content, trigger: nil)) }
		}

		if changed { _save() }
		return overflow
	}

	private func _newestMatch(
		for entry: Entry,
		in catalogs: [(sourceID: String?, sourceName: String?, repository: ASRepository)]
	) -> (app: ASRepository.App, sourceID: String?, sourceName: String?)? {
		var best: (app: ASRepository.App, sourceID: String?, sourceName: String?)?
		for catalog in catalogs {
			// A watch pinned to one source only matches that source
			// (identifier, or the catalog's own id for filtered copies).
			if let wanted = entry.sourceID,
			   catalog.sourceID != wanted,
			   catalog.repository.id != wanted {
				continue
			}
			for app in catalog.repository.apps {
				let matches: Bool
				if let bundleID = entry.bundleID {
					matches = app.id == bundleID
				} else {
					matches = app.currentName == entry.name
				}
				guard matches else { continue }
				if let current = best,
				   !AppUpdateChecker.isNewerVersion(
						app.currentVersion ?? "", than: current.app.currentVersion ?? "") {
					continue
				}
				best = (app, catalog.sourceID ?? catalog.repository.id, catalog.sourceName)
			}
		}
		return best
	}

	private func _post(entry: Entry, version: String, sourceName: String, appID: String, sourceID: String?, iconURL: URL?) {
		let content = UNMutableNotificationContent()
		content.title = entry.name
		content.body = "Update \(version) available"
		content.sound = .default
		content.badge = NSNumber(value: GeneralUpdatesModel.shared.badgeCount)
		NotificationRouter.configure(content, kind: .watchlist, route: .app(appID: appID, appName: entry.name, sourceID: sourceID))
		Task {
			let decorated = await NotificationAppIcon.decorate(
				content, appName: entry.name,
				bundleID: entry.bundleID, iconURL: iconURL)
			try? await UNUserNotificationCenter.current().add(
				UNNotificationRequest(
					identifier: UpdateNotifications.appVersionNotificationID(bundleID: entry.bundleID, version: version, fallbackName: entry.name),
					content: decorated,
					trigger: nil
				))
		}
	}

	private func _save() {
		UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self._defaultsKey)
	}
}
