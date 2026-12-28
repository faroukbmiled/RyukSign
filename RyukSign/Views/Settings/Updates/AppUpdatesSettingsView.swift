//
//  AppUpdatesSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import UserNotifications

struct AppUpdatesSettingsView: View {
	@AppStorage(AppUpdateChecker.newestKey) private var _updateToNewest = false
	@AppStorage("RyukSign.libraryShowsUpdates") private var _libraryShowsUpdates = true
	@AppStorage(AppUpdateChecker.singleSourceKey) private var _singleSourceDirectly = true
	@AppStorage(AppUpdateChecker.groupKey) private var _groupsByApp = true
	@AppStorage(AppUpdateChecker.updateAllKey) private var _showsUpdateAll = true
	@AppStorage(AppUpdateChecker.launchCheckKey) private var _checksOnLaunch = true
	@AppStorage("Feather.sourcesShowUpdatesAsTab") private var _showsUpdatesAsTab = false
	@AppStorage(SourceTabBarView.pinsKey) private var _pinsTabs = false
	@AppStorage("Feather.showSourcesUpdateBadge") private var _showsUpdateBadge = true
	@ObservedObject private var _skipped = SkippedUpdatesManager.shared
	@AppStorage(UpdateNotifications.enabledKey) private var _notifyEnabled = true
	@AppStorage(UpdateNotifications.libraryKey) private var _notifyLibrary = true
	@AppStorage(UpdateNotifications.releasesKey) private var _notifyReleases = true
	@AppStorage(UpdateNotifications.gitHubKey) private var _notifyGitHub = true
	@AppStorage(UpdateNotifications.backgroundKey) private var _notifyBackground = true
	@State private var _notifyStatus: UNAuthorizationStatus = .notDetermined
	@State private var _sourceToggles: [String: Bool] = [:]

	var body: some View {
		NBList(.localized("App Updates")) {
			Section {
				Toggle(.localized("Check on Launch"), isOn: $_checksOnLaunch)
					.settingsAnchor(.localized("Check on Launch"))
				Toggle(.localized("Show in Library"), isOn: $_libraryShowsUpdates)
					.settingsAnchor(.localized("Show in Library"))
				Toggle(.localized("Show Updates as Tab"), isOn: $_showsUpdatesAsTab)
					.settingsAnchor(.localized("Show Updates as Tab"))
				if _showsUpdatesAsTab {
					Toggle(isOn: $_pinsTabs) {
						HStack(spacing: 8) {
							Text(.localized("Keep Updates Tab on Top"))
							NewTag(setting: SourceTabBarView.pinsKey)
						}
					}
					.settingsAnchor(.localized("Keep Updates Tab on Top"))
				}
				Toggle(.localized("Update Count Badge"), isOn: $_showsUpdateBadge)
					.settingsAnchor(.localized("Update Count Badge"))
			} footer: {
				Text(.localized("Check on Launch refreshes your sources at startup to find updates."))
			}

			NBSection(.localized("Options")) {
				Picker(.localized("Update From"), selection: $_updateToNewest) {
					Text(.localized("Ask Each Time")).tag(false)
					Text(.localized("Newest Version")).tag(true)
				}
				.settingsAnchor(.localized("Update From"))
				Toggle(.localized("Skip Choice for One Source"), isOn: $_singleSourceDirectly)
					.settingsAnchor(.localized("Skip Choice for One Source"))
				Toggle(.localized("Group by App"), isOn: $_groupsByApp)
					.settingsAnchor(.localized("Group by App"))
				Toggle(.localized("Show Update All"), isOn: $_showsUpdateAll)
					.settingsAnchor(.localized("Show Update All"))
			} footer: {
				Text(.localized("Pinned sources and apps found in only one source update right away."))
			}

			NBSection(.localized("Notifications")) {
				Toggle(isOn: $_notifyEnabled) {
					HStack(spacing: 8) {
						Text(.localized("Update Notifications"))
						NewTag(setting: "notifications.essentialOnly")
					}
				}
				.settingsAnchor(.localized("Update Notifications"))
				if _notifyEnabled {
					Toggle(.localized("Library App Updates"), isOn: $_notifyLibrary)
						.settingsAnchor(.localized("Library App Updates"))
					Toggle(.localized("New Source Releases"), isOn: $_notifyReleases)
						.settingsAnchor(.localized("New Source Releases"))
					Toggle(.localized("GitHub Source Releases"), isOn: $_notifyGitHub)
						.settingsAnchor(.localized("GitHub Source Releases"))
					Toggle(.localized("Background Notifications"), isOn: $_notifyBackground)
						.settingsAnchor(.localized("Background Notifications"))
					if _notifyStatus == .denied {
						Button(.localized("Allow Notifications in Settings")) {
							if let url = URL(string: UIApplication.openSettingsURLString) {
								UIApplication.shared.open(url)
							}
						}
					}
					Button(.localized("Check Now")) {
						Task { await UpdateNotifications.check() }
					}
				}
			} footer: {
				Text(.localized("Checked when you open RyukSign. With Background Notifications on, iOS also wakes RyukSign in the background to check (timing is up to iOS); off means checks only happen while you use the app. Only new releases, app updates and certificate revocation notify — never duplicates, news or summaries. Revocation follows the toggle in Certificates."))
			}

			if _notifyEnabled, _notifyReleases {
				NBSection(.localized("Notify Per Source")) {
					ForEach(Storage.shared.getSources(), id: \.identifier) { source in
						if let sourceID = source.identifier {
							Toggle(source.name ?? sourceID, isOn: Binding(
								get: { _sourceToggles[sourceID] ?? UpdateNotifications.isSourceEnabled(sourceID) },
								set: { value in
									_sourceToggles[sourceID] = value
									UpdateNotifications.setSourceEnabled(value, sourceID: sourceID)
								}
							))
						}
					}
				}
			}

			Section {
				NavigationLink(destination: IgnoredUpdatesView()) {
					Text(.localized("Ignored Updates"))
				}
				.badge(_skipped.bundleIDs.count)
				.settingsAnchor(.localized("Ignored Updates"))
			}
		}
		.task { _notifyStatus = await UpdateNotifications.authorizationStatus() }
		.onChange(of: _notifyEnabled) { enabled in
			// Apply right away: schedule or cancel the background refresh.
			WidgetManager.scheduleRefresh()
			guard enabled else { return }
			Task {
				await UpdateNotifications.ensureAuthorization()
				_notifyStatus = await UpdateNotifications.authorizationStatus()
				await UpdateNotifications.check()
			}
		}
		.onChange(of: _notifyBackground) { enabled in
			// Apply right away: schedule or cancel the background refresh.
			WidgetManager.scheduleRefresh()
			guard enabled else { return }
			Task {
				await UpdateNotifications.ensureAuthorization()
				_notifyStatus = await UpdateNotifications.authorizationStatus()
			}
		}
	}
}
