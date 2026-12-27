//
//  SearchTabView.swift
//  RyukSign
//
//  Optional Search tab (off by default, enable in Settings > Tab Bar).
//  Searches every app in every source, plus the sources themselves.
//  Index is built once per sources change, off the main thread.
//

import SwiftUI
import CoreData
import AltSourceKit
import NukeUI

struct SearchTabView: View {
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _query = ""
	@State private var _index: [Entry] = []
	@State private var _results: [Entry] = []
	@State private var _sourceResults: [ASRepository] = []

	private struct Entry: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let id: String
		let name: String
		let nameLower: String
		let sourceLower: String
		let subtitle: String
		let version: String?
	}

	private var _sourcesKey: Int {
		var hasher = Hasher()
		for (alt, repo) in _sourcesVM.sources {
			hasher.combine(alt.sourceURL)
			hasher.combine(repo.apps.count)
		}
		return hasher.finalize()
	}

	var body: some View {
		NavigationStack {
			List {
				if _query.trimmingCharacters(in: .whitespaces).isEmpty {
					Section {
						Label(.localized("Search every app in your sources"), systemImage: "magnifyingglass")
							.foregroundStyle(.secondary)
					}
				} else {
					if !_sourceResults.isEmpty {
						Section(.localized("Sources")) {
							ForEach(Array(_sourceResults.enumerated()), id: \.offset) { _, repo in
								HStack(spacing: 12) {
									_icon(repo.iconURL, size: 40)
									VStack(alignment: .leading, spacing: 2) {
										Text(repo.name ?? "").font(.headline).lineLimit(1)
										Text(String(format: .localized("%d apps"), repo.apps.count))
											.font(.caption).foregroundStyle(.secondary)
									}
								}
							}
						}
					}
					Section(String(format: .localized("%d results"), _results.count)) {
						ForEach(_results) { entry in
							NavigationLink {
								SourceAppsDetailView(source: entry.source, app: entry.app)
							} label: {
								HStack(spacing: 12) {
									_icon(entry.app.iconURL, size: 48)
									VStack(alignment: .leading, spacing: 2) {
										Text(entry.name).font(.headline).lineLimit(1)
										Text(entry.subtitle)
											.font(.caption).foregroundStyle(.secondary).lineLimit(1)
										if let version = entry.version {
											Text("v\(version)")
												.font(.caption2).foregroundStyle(.secondary)
										}
									}
								}
							}
						}
					}
				}
			}
			.navigationTitle(.localized("Search"))
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always),
						prompt: .localized("Apps and sources"))
			.task { await _sourcesVM.fetchSources(Array(_sources)) }
			.task(id: _sourcesKey) { await _rebuildIndex() }
			.onChange(of: _query) { _ in _runSearch() }
		}
	}

	private func _rebuildIndex() async {
		let repos = Array(_sourcesVM.sources.values)
		let built = await Task.detached(priority: .userInitiated) { () -> [Entry] in
			var out: [Entry] = []
			out.reserveCapacity(repos.reduce(0) { $0 + $1.apps.count })
			for repo in repos {
				let sourceLower = (repo.name ?? "").lowercased()
				for app in repo.apps {
					out.append(Entry(
						source: repo, app: app,
						id: (repo.id ?? repo.name ?? "") + "/" + app.currentUniqueId,
						name: app.currentName,
						nameLower: app.currentName.lowercased(),
						sourceLower: sourceLower,
						subtitle: repo.name ?? "",
						version: app.currentVersion))
				}
			}
			return out
		}.value
		guard !Task.isCancelled else { return }
		_index = built
		_runSearch()
	}

	private func _runSearch() {
		let q = _query.trimmingCharacters(in: .whitespaces).lowercased()
		guard !q.isEmpty else { _results = []; _sourceResults = []; return }
		// Name matches first, then source matches; capped for scroll perf.
		var nameHits: [Entry] = []
		var sourceHits: [Entry] = []
		for e in _index {
			if e.nameLower.contains(q) { nameHits.append(e) }
			else if e.sourceLower.contains(q) { sourceHits.append(e) }
			if nameHits.count >= 60 { break }
		}
		_results = Array((nameHits + sourceHits).prefix(60))
		_sourceResults = _sourcesVM.sources.values
			.filter { ($0.name ?? "").lowercased().contains(q) }
			.sorted { ($0.name ?? "") < ($1.name ?? "") }
	}

	@ViewBuilder
	private func _icon(_ url: URL?, size: CGFloat) -> some View {
		if let url {
			LazyImage(url: url) { state in
				if let image = state.image {
					image.resizable().scaledToFill()
				} else {
					_placeholder(size)
				}
			}
			.processors([.resize(width: size * 3)])
			.frame(width: size, height: size)
			.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
		} else {
			_placeholder(size)
		}
	}

	private func _placeholder(_ size: CGFloat) -> some View {
		ZStack {
			RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
				.fill(Color.secondary.opacity(0.18))
			Image(systemName: "app.dashed").foregroundStyle(.secondary)
		}
		.frame(width: size, height: size)
	}
}
