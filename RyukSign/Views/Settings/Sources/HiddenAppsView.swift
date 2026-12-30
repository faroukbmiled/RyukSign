//
//  HiddenAppsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import AltSourceKit
import NimbleViews

struct HiddenAppsView: View {
	@ObservedObject private var _collections = SourceCollections.shared
	@State private var _apps: [String: ASRepository.App] = [:]
	@State private var _sourceNames: [String: String] = [:]
	@State private var _isAdding = false
	@State private var _bundleID = ""
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _refreshToken = 0

	private struct Entry: Identifiable {
		let key: String
		let bundleID: String
		let source: String?
		var id: String { key }
	}

	private struct SourceSection: Identifiable {
		let id: String
		let title: String
		let entries: [Entry]
	}

	private var _sections: [SourceSection] {
		let entries = _collections.hiddenApps.map { key -> Entry in
			let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
			return parts.count == 2
				? Entry(key: key, bundleID: parts[1], source: parts[0])
				: Entry(key: key, bundleID: key, source: nil)
		}
		let grouped = Dictionary(grouping: entries, by: \.source)
		return grouped
			.map { source, entries in
				SourceSection(
					id: source ?? "",
					title: source.map { _sourceNames[$0] ?? $0 } ?? String.localized("All Sources"),
					entries: entries.sorted { _name($0).localizedCaseInsensitiveCompare(_name($1)) == .orderedAscending }
				)
			}
			.sorted { ($0.id.isEmpty ? 0 : 1, $0.title, $0.id) < ($1.id.isEmpty ? 0 : 1, $1.title, $1.id) }
	}

	var body: some View {
		NBList(String.localized("Hidden Apps")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmHiddenAppsScroll")
			ForEach(_sections) { section in
				NBSection(section.title, secondary: "\(section.entries.count)") {
					ForEach(section.entries) { entry in
						FRIconCellView(
							title: _name(entry),
							subtitle: entry.bundleID,
							iconUrl: _apps[entry.bundleID]?.iconURL,
							size: 40
						)
						.swipeActions {
							_unhide(entry).tint(.accentColor)
						}
						.contextMenu {
							_unhide(entry)
						}
					}
				}
			}
		}
		.overlay {
			if _collections.hiddenApps.isEmpty {
				NBContentUnavailable(
					String.localized("No Hidden Apps"),
					systemImage: "eye.slash",
					description: .localized("Hold an app in a source and choose Hide App, or add a bundle ID.")
				)
			}
		}
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button(String.localized("Hide a Bundle ID"), systemImage: "plus") {
						_bundleID = ""
						_isAdding = true
					}
					if !_collections.hiddenApps.isEmpty {
						Button(String.localized("Unhide All"), systemImage: "eye", role: .destructive) {
							_collections.setHidden(_collections.hiddenApps, hidden: false)
						}
					}
				} label: {
					Image(systemName: "ellipsis")
						.accessibilityLabel(String.localized("Options"))
				}
			}
		}
		.alert(String.localized("Hide a Bundle ID"), isPresented: $_isAdding) {
			TextField("com.example.app", text: $_bundleID)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(String.localized("Hide")) {
				let id = _bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
				if !id.isEmpty { _collections.setHidden([id], hidden: true) }
			}
		} message: {
			Text(verbatim: .localized("Hidden in every source."))
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmHiddenAppsScroll") {
			await SourcesViewModel.shared.fetchSources(Storage.shared.getSources(), refresh: true)
			_refreshToken += 1
		}
		.task(id: _collections.hiddenApps.sorted().joined(separator: ",") + "-\(_refreshToken)") {
			let bundleIDs = Set(_collections.hiddenApps.map { $0.split(separator: "|").last.map(String.init) ?? $0 })
			let repositories = Array(SourcesViewModel.shared.sources.values)
			let found = await Task.detached(priority: .userInitiated) {
				var apps: [String: ASRepository.App] = [:]
				var names: [String: String] = [:]
				for repository in repositories {
					names[repository.id ?? repository.name ?? ""] = repository.name
					for app in repository.apps {
						guard let id = app.id, bundleIDs.contains(id), apps[id] == nil else { continue }
						apps[id] = app
					}
				}
				return (apps, names)
			}.value
			_apps = found.0
			_sourceNames = found.1
		}
	}

	private func _name(_ entry: Entry) -> String {
		_apps[entry.bundleID]?.currentName ?? entry.bundleID
	}

	private func _unhide(_ entry: Entry) -> some View {
		Button(String.localized("Unhide"), systemImage: "eye") {
			_collections.setHidden([entry.key], hidden: false)
		}
	}
}
