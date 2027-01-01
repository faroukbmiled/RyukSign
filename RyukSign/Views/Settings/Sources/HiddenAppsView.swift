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
	@State private var _hits: [String: Hit] = [:]
	@State private var _sourceNames: [String: String] = [:]
	@State private var _counts: [UUID: Int] = [:]
	@State private var _query = ""

	private struct Hit {
		let first: HiddenListing
		var count = 0
	}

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
		let entries = _collections.hidden.keys.map { key -> Entry in
			let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
			return parts.count == 2
				? Entry(key: key, bundleID: parts[1], source: parts[0])
				: Entry(key: key, bundleID: key, source: nil)
		}
		.filter { _name($0).matches(search: _query) || $0.bundleID.matches(search: _query) }
		let grouped = Dictionary(grouping: entries, by: \.source)
		return grouped
			.map { source, entries in
				SourceSection(
					id: source ?? "",
					title: source.map { _sourceNames[$0] ?? $0 } ?? .localized("All Sources"),
					entries: entries.sorted { _name($0).localizedCaseInsensitiveCompare(_name($1)) == .orderedAscending }
				)
			}
			.sorted { ($0.id.isEmpty ? 0 : 1, $0.title, $0.id) < ($1.id.isEmpty ? 0 : 1, $1.title, $1.id) }
	}

	private var _filters: [SourceFilter] {
		_collections.hidden.filters.filter { $0.title.matches(search: _query) }
	}

	var body: some View {
		NBList(.localized("Hidden Apps")) {
			if !_filters.isEmpty {
				NBSection(.localized("Filters"), secondary: "\(_filters.count)") {
					ForEach(_filters) { filter in
						_row(filter)
					}
				}
			}
			ForEach(_sections) { section in
				NBSection(section.title, secondary: "\(section.entries.count)") {
					ForEach(section.entries) { entry in
						_row(entry)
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
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.noResults(!_query.isEmpty && _filters.isEmpty && _sections.isEmpty)
		.overlay {
			if _collections.hidden.count == 0 {
				NBContentUnavailable(
					.localized("No Hidden Apps"),
					systemImage: "eye.slash",
					description: .localized("Hold an app in a source and choose Hide App, or add a filter.")
				)
			}
		}
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button(.localized("New Filter"), systemImage: "text.magnifyingglass") {
						SourceFilterEditorView.present(SourceFilter())
					}
					if _collections.hidden.count > 0 {
						Button(.localized("Unhide All"), systemImage: "eye", role: .destructive) {
							_unhideAll()
						}
					}
				} label: {
					Image(systemName: "ellipsis")
						.accessibilityLabel(String.localized("Options"))
				}
			}
		}
		.task(id: _collections.hidden) {
			let filters = _collections.hidden.filters
			let keys = _collections.hidden.keys
			let repositories = Array(SourcesViewModel.shared.sources.values)
			let found = await Task.detached(priority: .userInitiated) {
				var hits: [String: Hit] = [:]
				var names: [String: String] = [:]
				var counts: [UUID: Int] = [:]
				for repository in repositories {
					names[SourceCollections.key(of: repository)] = repository.name
					for app in repository.apps {
						for filter in filters where filter.matches(app, in: repository) {
							counts[filter.id, default: 0] += 1
						}
						guard !keys.isEmpty, let id = app.id else { continue }
						for key in [id, SourceCollections.appKey(app, in: repository)] where keys.contains(key) {
							hits[key, default: Hit(first: HiddenListing(app: app, repository: repository))].count += 1
						}
					}
				}
				return (hits, names, counts)
			}.value
			guard !Task.isCancelled else { return }
			_hits = found.0
			_sourceNames = found.1
			_counts = found.2
		}
	}

	private func _row(_ filter: SourceFilter) -> some View {
		Button {
			SourceFilterEditorView.present(filter)
		} label: {
			HStack {
				NBTitleWithSubtitleView(
					title: filter.title,
					subtitle: [filter.fieldsTitle, filter.sourcesTitle { _sourceNames[$0] }].joined(separator: " • ")
				)
				Spacer()
				if let count = _counts[filter.id] {
					Text(verbatim: "\(count)")
						.foregroundStyle(.secondary)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.swipeActions {
			Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
				SourceAppActions.delete(filter)
			}
		}
	}

	@ViewBuilder
	private func _row(_ entry: Entry) -> some View {
		let hit = _hits[entry.key]
		let label = FRIconCellView(title: _name(entry), subtitle: entry.bundleID, iconUrl: hit?.first.app.iconURL, size: 40)

		if let hit {
			NavigationLink {
				if hit.count == 1 {
					SourceAppsDetailView(source: hit.first.repository, app: hit.first.app)
				} else {
					HiddenListingsView(title: _name(entry), hidden: HiddenApps(keys: [entry.key]))
				}
			} label: {
				HStack {
					label
					if hit.count > 1 {
						Text(verbatim: "\(hit.count)")
							.foregroundStyle(.secondary)
					}
				}
			}
		} else {
			label
		}
	}

	private func _name(_ entry: Entry) -> String {
		_hits[entry.key]?.first.app.currentName ?? entry.bundleID
	}

	private func _unhideAll() {
		let previous = _collections.hidden
		_collections.hidden = HiddenApps(isCurated: previous.isCurated)
		Toast.undo(.localized("Unhid all apps"), systemImage: "eye", restore: {
			var hidden = _collections.hidden
			hidden.keys.formUnion(previous.keys)
			hidden.filters = previous.filters + hidden.filters
			_collections.hidden = hidden
		}, commit: {})
	}

	private func _unhide(_ entry: Entry) -> some View {
		Button(.localized("Unhide"), systemImage: "eye") {
			_collections.setHidden([entry.key], hidden: false)
		}
	}
}
