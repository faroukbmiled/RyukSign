//
//  SourcesSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SourcesSettingsView: View {
	@AppStorage(SourceCache.enabledKey) private var _cacheEnabled = true
	@AppStorage(SourceCache.refreshKey) private var _refresh = SourceCache.Refresh.halfHour.rawValue

	@AppStorage("Feather.storeCellAppearance") private var _storeCellAppearance = 0
	@ObservedObject private var _collections = SourceCollections.shared
	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage("RyukSign.sourcesCombinedNews") private var _combinedNews = true

	@State private var _cacheSize: Int64 = 0

	var body: some View {
		NBList(.localized("Sources")) {
			NBSection(.localized("Store Cell Appearance")) {
				Picker(.localized("Store Cell Appearance"), selection: $_storeCellAppearance) {
					NBTitleWithSubtitleView(
						title: .localized("Standard"),
						subtitle: .localized("Default style for the app, only includes subtitle.")
					)
					.tag(0)
					NBTitleWithSubtitleView(
						title: .localized("Big Description"),
						subtitle: .localized("Adds the localized description of the app.")
					)
					.tag(1)
				}
				.settingsAnchor(.localized("Store Cell Appearance"))
				.labelsHidden()
				.pickerStyle(.inline)
			}

			NBSection(.localized("Display")) {
				SourcesLayoutPicker()
					.settingsAnchor(.localized("Layout"))
				SourcesHomePicker()
					.settingsAnchor(.localized("Default View"))
				NavigationLink {
					HiddenAppsView()
				} label: {
					LabeledContent {
						Text(verbatim: "\(_collections.hiddenApps.count)")
					} label: {
						HStack(spacing: 8) {
							Text(.localized("Hidden Apps"))
							NewTag(setting: "hiddenApps")
						}
					}
				}
				.settingsAnchor(.localized("Hidden Apps"))
				Toggle(.localized("Show App Counts"), isOn: $_showsAppCount)
					.settingsAnchor(.localized("Show App Counts"))
				Toggle(.localized("News in All Repositories"), isOn: $_combinedNews)
					.settingsAnchor(.localized("News in All Repositories"))
			} footer: {
				Text(.localized("Default View is what the Sources tab opens to."))
			}

			NBSection(.localized("Network")) {
				NavigationLink {
					SourceHealthView()
				} label: {
					HStack(spacing: 8) {
						Text(.localized("Source Health"))
						NewTag(setting: "sourceHealth")
					}
				}
				.settingsAnchor(.localized("Source Health"))
				NavigationLink {
					GitHubTokenView()
				} label: {
					LabeledContent {
						Text(GitHubTokenStore.isConfigured
							? .localized("Saved") : .localized("Optional"))
							.foregroundColor(.secondary)
					} label: {
						Text(.localized("GitHub Token"))
					}
				}
				.settingsAnchor(.localized("GitHub Token"))
				NavigationLink(.localized("User-Agent")) {
					UserAgentView()
				}
				.settingsAnchor(.localized("User-Agent"))
			}

			NBSection(.localized("Cache")) {
				Toggle(isOn: $_cacheEnabled) {
					HStack(spacing: 8) {
						Text(.localized("Keep Sources Offline"))
						NewTag(setting: "sources.cache")
					}
				}
					.settingsAnchor(.localized("Keep Sources Offline"))

				if _cacheEnabled {
					Picker(.localized("Refresh"), selection: $_refresh) {
						ForEach(SourceCache.Refresh.allCases, id: \.rawValue) { option in
							Text(option.title).tag(option.rawValue)
						}
					}
					.settingsAnchor(.localized("Refresh"))
				}

				Button(role: .destructive) {
					SourceCache.clear()
					_cacheSize = 0
				} label: {
					HStack {
						Text(.localized("Clear Cache"))
						Spacer()
						Text(_cacheSize.formattedFileSize)
							.foregroundColor(.secondary)
					}
				}
				.disabled(_cacheSize == 0)
			} footer: {
				Text(.localized("Sources open instantly from the last copy and refresh in the background."))
			}
		}
		.task(id: _cacheEnabled) {
			if !_cacheEnabled { SourceCache.clear() }
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
	}
}
