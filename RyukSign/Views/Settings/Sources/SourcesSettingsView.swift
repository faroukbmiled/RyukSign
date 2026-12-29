//
//  SourcesSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SourcesSettingsView: View {
	@AppStorage(SourceCache.refreshKey) private var _refresh = SourceCache.Refresh.halfHour.rawValue

	@AppStorage("Feather.storeCellAppearance") private var _storeCellAppearance = 0
	@ObservedObject private var _collections = SourceCollections.shared
	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage("RyukSign.sourcesCombinedNews") private var _combinedNews = true

	@State private var _cacheSize: Int64 = 0

	var body: some View {
		NBList(String.localized("Sources")) {
			NBSection(String.localized("Store Cell Appearance")) {
				Picker(String.localized("Store Cell Appearance"), selection: $_storeCellAppearance) {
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
				.settingsAnchor(String.localized("Store Cell Appearance"))
				.labelsHidden()
				.pickerStyle(.inline)
			}

			NBSection(String.localized("Display")) {
				SourcesLayoutPicker()
					.settingsAnchor(String.localized("Layout"))
				SourcesHomePicker()
					.settingsAnchor(String.localized("Default View"))
				NavigationLink {
					HiddenAppsView()
				} label: {
					LabeledContent {
						Text(verbatim: "\(_collections.hiddenApps.count)")
					} label: {
						HStack(spacing: 8) {
							Text(verbatim: .localized("Hidden Apps"))
							NewTag(setting: "hiddenApps")
						}
					}
				}
				.settingsAnchor(String.localized("Hidden Apps"))
				Toggle(String.localized("Show App Counts"), isOn: $_showsAppCount)
					.settingsAnchor(String.localized("Show App Counts"))
				Toggle(String.localized("News in All Repositories"), isOn: $_combinedNews)
					.settingsAnchor(String.localized("News in All Repositories"))
			} footer: {
				Text(verbatim: .localized("Default View is what the Sources tab opens to."))
			}

			NBSection(String.localized("Network")) {
				NavigationLink {
					SourceHealthView()
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Source Health"))
						NewTag(setting: "sourceHealth")
					}
				}
				.settingsAnchor(String.localized("Source Health"))
				NavigationLink {
					GitHubTokenView()
				} label: {
					LabeledContent {
						Text(GitHubTokenStore.isConfigured
							? String.localized("Saved") : String.localized("Optional"))
							.foregroundColor(.secondary)
					} label: {
						Text(verbatim: .localized("GitHub Token"))
					}
				}
				.settingsAnchor(String.localized("GitHub Token"))
				NavigationLink(String.localized("User-Agent")) {
					UserAgentView()
				}
				.settingsAnchor(String.localized("User-Agent"))
			}

			NBSection(String.localized("Cache")) {
				// Sources are tied directly to the cache and
				// catalogs are never wiped automatically —
				// only the explicit Clear Cache below does.
				HStack(spacing: 8) {
					Picker(String.localized("Refresh"), selection: $_refresh) {
						ForEach(SourceCache.Refresh.allCases, id: \.rawValue) { option in
							Text(option.title).tag(option.rawValue)
						}
					}
					NewTag(setting: "sources.directCache")
				}
				.settingsAnchor(String.localized("Refresh"))

				Button(role: .destructive) {
					SourceCache.clear()
					HomeSectionsSnapshotStore.clear()
					_cacheSize = 0
				} label: {
					HStack {
						Text(verbatim: .localized("Clear Cache"))
						Spacer()
						Text(_cacheSize.formattedFileSize)
							.foregroundColor(.secondary)
					}
				}
				.disabled(_cacheSize == 0)
			} footer: {
				Text(verbatim: .localized("Sources open instantly from the last copy and refresh in the background."))
			}
		}
		.task {
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
	}
}
