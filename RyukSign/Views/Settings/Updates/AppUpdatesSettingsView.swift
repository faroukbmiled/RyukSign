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
	@State private var _checkingNow = false
	@State private var _checkResult: String?
	@State private var _pullRefresh = HomePullRefreshModel()

	var body: some View {
		NBList(String.localized("App Updates")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmAppUpdatesSettingsScroll")
			Section {
				Toggle(String.localized("Check on Launch"), isOn: $_checksOnLaunch)
					.settingsAnchor(String.localized("Check on Launch"))
				Toggle(String.localized("Show in Library"), isOn: $_libraryShowsUpdates)
					.settingsAnchor(String.localized("Show in Library"))
				Toggle(String.localized("Show Updates as Tab"), isOn: $_showsUpdatesAsTab)
					.settingsAnchor(String.localized("Show Updates as Tab"))
				if _showsUpdatesAsTab {
					Toggle(isOn: $_pinsTabs) {
						HStack(spacing: 8) {
							Text(verbatim: .localized("Keep Updates Tab on Top"))
							NewTag(setting: SourceTabBarView.pinsKey)
						}
					}
					.settingsAnchor(String.localized("Keep Updates Tab on Top"))
				}
				Toggle(String.localized("Update Count Badge"), isOn: $_showsUpdateBadge)
					.settingsAnchor(String.localized("Update Count Badge"))
			} footer: {
				Text(verbatim: .localized("Check on Launch refreshes your sources at startup to find updates."))
			}

			NBSection(String.localized("Options")) {
				Picker(String.localized("Update From"), selection: $_updateToNewest) {
					Text(verbatim: .localized("Ask Each Time")).tag(false)
					Text(verbatim: .localized("Newest Version")).tag(true)
				}
				.settingsAnchor(String.localized("Update From"))
				Toggle(String.localized("Skip Choice for One Source"), isOn: $_singleSourceDirectly)
					.settingsAnchor(String.localized("Skip Choice for One Source"))
				Toggle(String.localized("Group by App"), isOn: $_groupsByApp)
					.settingsAnchor(String.localized("Group by App"))
				Toggle(String.localized("Show Update All"), isOn: $_showsUpdateAll)
					.settingsAnchor(String.localized("Show Update All"))
			} footer: {
				Text(verbatim: .localized("Pinned sources and apps found in only one source update right away."))
			}

			NBSection(String.localized("Notifications")) {
				Toggle(isOn: $_notifyEnabled) {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Update Notifications"))
						NewTag(setting: "notifications.essentialOnly")
					}
				}
				.settingsAnchor(String.localized("Update Notifications"))
				if _notifyEnabled {
					Toggle(String.localized("Library App Updates"), isOn: $_notifyLibrary)
						.settingsAnchor(String.localized("Library App Updates"))
					Toggle(String.localized("New Source Releases"), isOn: $_notifyReleases)
						.settingsAnchor(String.localized("New Source Releases"))
					Toggle(String.localized("GitHub Source Releases"), isOn: $_notifyGitHub)
						.settingsAnchor(String.localized("GitHub Source Releases"))
					Toggle(String.localized("Background Notifications"), isOn: $_notifyBackground)
						.settingsAnchor(String.localized("Background Notifications"))
					if _notifyStatus == .denied {
						Button(String.localized("Allow Notifications in Settings")) {
							if let url = URL(string: UIApplication.openSettingsURLString) {
								UIApplication.shared.open(url)
							}
						}
					}
					Button {
						guard !_checkingNow else { return }
						_checkingNow = true
						_checkResult = nil
						Task {
							let summary = await UpdateNotifications.checkNow()
							_notifyStatus = await UpdateNotifications.authorizationStatus()
							_checkingNow = false
							if !summary.ran {
								_checkResult = .localized("Check could not run. Try again.")
							} else if !summary.authorized {
								_checkResult = .localized("Checked, but notifications are not allowed.")
							} else if summary.libraryUpdates > 0 {
								_checkResult = .localized("%lld app updates found.", arguments: summary.libraryUpdates)
							} else {
								_checkResult = .localized("Checked just now — everything is up to date.")
							}
						}
					} label: {
						HStack(spacing: 8) {
							if _checkingNow {
								ProgressView()
							}
							Text(verbatim: .localized(_checkingNow ? "Checking…" : "Check Now"))
							NewTag(setting: "notifications.checkNow")
						}
					}
					.disabled(_checkingNow)
					if let _checkResult {
						Text(verbatim: _checkResult)
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				}
			} footer: {
				Text(verbatim: .localized("Checked when you open WasmSign. With Background Notifications on, iOS also wakes WasmSign in the background to check (timing is up to iOS); off means checks only happen while you use the app. Only new releases, app updates and certificate revocation notify — never duplicates or news; a big batch collapses into one summary. Revocation follows the toggle in Certificates."))
			}

			if _notifyEnabled, _notifyReleases {
				NBSection(String.localized("Notify Per Source")) {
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
					Text(verbatim: .localized("Ignored Updates"))
				}
				.badge(_skipped.bundleIDs.count)
				.settingsAnchor(String.localized("Ignored Updates"))
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmAppUpdatesSettingsScroll") {
			guard !_checkingNow else { return }
			_checkingNow = true
			_ = await UpdateNotifications.checkNow()
			_notifyStatus = await UpdateNotifications.authorizationStatus()
			_checkingNow = false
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
