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
	@ObservedObject private var _repoMaker = RepoMakerStore.shared
	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage("RyukSign.sourcesCombinedNews") private var _combinedNews = true
	@AppStorage("wasm.hero.sources") private var _heroSourcesRaw = ""
	@AppStorage("wasm.top10.sources") private var _top10SourcesRaw = ""
	@AppStorage("wasm.top10Games.sources") private var _top10GamesSourcesRaw = ""

	@State private var _cacheSize: Int64 = 0
	@State private var _pullRefresh = HomePullRefreshModel()

	var body: some View {
		NBList(String.localized("Sources")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmSourcesSettingsScroll")
			NBSection(String.localized("Create")) {
				NavigationLink {
					RepoMakerView()
				} label: {
					LabeledContent {
						Text(_repoMaker.drafts.isEmpty
							? String.localized("New")
							: String.localized("%lld drafts", arguments: _repoMaker.drafts.count))
							.foregroundColor(.secondary)
					} label: {
						HStack(spacing: 8) {
							Label(String.localized("Repo Maker"), systemImage: "shippingbox")
							NewTag(setting: "sources.repoMaker")
						}
					}
				}
				.settingsAnchor(String.localized("Repo Maker"))
			} footer: {
				Text(verbatim: .localized("Build your own AltStore source: add apps and news, validate, then export the JSON and host it anywhere."))
			}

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

			NBSection(String.localized("Home")) {
				NavigationLink {
					MaxThreeSourcesPicker(
						title: .localized("Hero Sources"),
						footerFormat: .localized("%d/3 selected. Choose up to 3 sources for the hero. None chosen means every source."),
						raw: $_heroSourcesRaw)
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Hero Sources"))
						NewTag(setting: "heroSources")
						Spacer()
						Text(_heroSourcesRaw.isEmpty ? .localized("All") : "\(min(_heroSourcesRaw.split(separator: ",").count, 3))/3")
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("Hero Sources"))

				NavigationLink {
					MaxThreeSourcesPicker(
						title: .localized("Top 10 Apps Sources"),
						footerFormat: .localized("%d/3 selected. Choose up to 3 sources for Top 10 Apps. None chosen means every source."),
						raw: $_top10SourcesRaw)
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Top 10 Apps Sources"))
						NewTag(setting: "top10AppsSources")
						Spacer()
						Text(_top10SourcesRaw.isEmpty ? .localized("All") : "\(min(_top10SourcesRaw.split(separator: ",").count, 3))/3")
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("Top 10 Apps Sources"))

				NavigationLink {
					MaxThreeSourcesPicker(
						title: .localized("Top 10 Games Sources"),
						footerFormat: .localized("%d/3 selected. Choose up to 3 sources for Top 10 Games. None chosen means every source."),
						raw: $_top10GamesSourcesRaw)
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Top 10 Games Sources"))
						NewTag(setting: "top10GamesSources")
						Spacer()
						Text(_top10GamesSourcesRaw.isEmpty ? .localized("All") : "\(min(_top10GamesSourcesRaw.split(separator: ",").count, 3))/3")
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("Top 10 Games Sources"))
			} footer: {
				Text(verbatim: .localized("Which sources feed the Home hero, Top 10 Apps, and Top 10 Games. Choose up to 3 each; none chosen means every source."))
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
					HomeHeroSnapshotStore.clear()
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
				Text(verbatim: .localized("App and jailbreak sources share one cache: both open instantly from the last copy and refresh in the background. Clear Cache clears both."))
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmSourcesSettingsScroll") {
			_repoMaker.reload()
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
		.task {
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
	}
}

/// Pick up to 3 sources (empty = all), shared by Hero
/// Sources, Top 10 Apps Sources, and Top 10 Games
/// Sources. At 3 chosen, every
/// unchosen source is locked (disabled, lock shown,
/// faded) until one is deselected — never silently
/// swapped out.
struct MaxThreeSourcesPicker: View {
	let title: String
	let footerFormat: String
	@Binding var raw: String
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared

	private var _picked: [String] {
		Array(raw.split(separator: ",").prefix(3).map(String.init))
	}

	private var _options: [(key: String, name: String)] {
		var seen = Set<String>()
		return _sourcesVM.sources.values.compactMap { repo in
			let key = [repo.id, repo.name].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
				.first { !$0.isEmpty }
			guard let key, seen.insert(key).inserted else { return nil }
			return (key, repo.name ?? key)
		}.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	var body: some View {
		NBList(title) {
			NBSection(title) {
				ForEach(_options, id: \.key) { option in
					let isPicked = _picked.contains(option.key)
					let isLocked = !isPicked && _picked.count >= 3
					Button {
						_toggle(option.key)
					} label: {
						HStack {
							Text(option.name)
								.foregroundStyle(isLocked ? .secondary : .primary)
							Spacer()
							if isPicked {
								Image(systemName: "checkmark").foregroundStyle(Color.wasmSeeAll)
							} else if isLocked {
								Image(systemName: "lock.fill")
									.font(.wasm(.footnote))
									.foregroundStyle(.secondary)
							}
						}
						.opacity(isLocked ? 0.55 : 1)
					}
					.disabled(isLocked)
					.accessibilityAddTraits(isPicked ? .isSelected : [])
				}
			} footer: {
				Text(verbatim: String(
					format: footerFormat,
					min(_picked.count, 3)))
			}
		}
	}

	private func _toggle(_ key: String) {
		var picked = _picked
		if picked.contains(key) {
			picked.removeAll { $0 == key }
		} else if picked.count < 3 {
			picked.append(key)
		} else {
			// Full: locked rows are disabled, and a tap that
			// somehow lands changes nothing.
			return
		}
		raw = picked.joined(separator: ",")
	}
}
