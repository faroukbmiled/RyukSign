//
//  AllVersionsView.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

struct AllVersionsView: View {
	private enum Filter: Int { case all, stable, beta }

	@ObservedObject private var _manager = SelfUpdateManager.shared

	@State private var _releases: [SelfUpdateRelease] = []
	@State private var _page = 1
	@State private var _canLoadMore = true
	@State private var _isLoadingPage = false
	@State private var _loadError: String?
	@State private var _search = ""
	@State private var _selected: SelfUpdateRelease?
	@State private var _newestFirst = true
	@State private var _filter: Filter = .all
	@State private var _pullRefresh = HomePullRefreshModel()

	private var _filtered: [SelfUpdateRelease] {
		var list = _releases
		switch _filter {
		case .stable: list = list.filter { !$0.isPrerelease }
		case .beta: list = list.filter { $0.isPrerelease }
		case .all: break
		}
		if !_search.isEmpty {
			list = list.filter {
				$0.version.localizedCaseInsensitiveContains(_search) ||
				$0.title.localizedCaseInsensitiveContains(_search)
			}
		}
		if !_newestFirst {
			list = list.sorted { ($0.publishedAt ?? .distantPast) < ($1.publishedAt ?? .distantPast) }
		}
		return list
	}

	var body: some View {
		NBList(String.localized("All Versions"), type: .list) {
			WasmPullMarker(model: _pullRefresh, space: "wasmAllVersionsScroll")
			ForEach(_filtered) { release in
				Button { _selected = release } label: { _row(release) }
					.tint(.primary)
					.listRowBackground(release.change == .reinstall ? Color.accentColor.opacity(0.12) : nil)
					.onAppear {
						if release.id == _filtered.last?.id { Task { await _loadNextPage() } }
					}
			}
			if _isLoadingPage {
				HStack { Spacer(); ProgressView(); Spacer() }
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmAllVersionsScroll") {
			_releases = []
			_page = 1
			_canLoadMore = true
			await _loadNextPage()
		}
		.overlay { _overlay }
		.searchable(text: $_search, placement: .navigationBarDrawer(displayMode: .always))
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Picker(String.localized("Sort"), selection: $_newestFirst) {
						Text(verbatim: .localized("Newest First")).tag(true)
						Text(verbatim: .localized("Oldest First")).tag(false)
					}
					Picker(String.localized("Show"), selection: $_filter) {
						Text(verbatim: .localized("All")).tag(Filter.all)
						Text(verbatim: .localized("Stable")).tag(Filter.stable)
						Text(verbatim: .localized("Beta")).tag(Filter.beta)
					}
				} label: {
					Image(systemName: "line.3.horizontal.decrease")
						.accessibilityLabel(String.localized("Options"))
				}
			}
		}
		.overlay {
			if let release = _selected {
				SelfUpdateSheet(release: release, offersReminders: false, onClose: { _selected = nil })
			}
		}
		.task {
			if _releases.isEmpty { await _loadNextPage() }
		}
	}

	@ViewBuilder
	private var _overlay: some View {
		if _releases.isEmpty {
			if _isLoadingPage {
				ProgressView()
			} else if let error = _loadError {
				NBContentUnavailable(String.localized("Couldn't Load Versions"), systemImage: "wifi.slash", description: error)
			}
		} else if _filtered.isEmpty {
			NBContentUnavailable(String.localized("No Results"), systemImage: "magnifyingglass", description: .localized("No versions match your filters."))
		}
	}

	private func _row(_ release: SelfUpdateRelease) -> some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(release.version).font(.wasm(.body).weight(.medium))
					if release.id == _manager.latest?.id {
						_pill(String.localized("Latest"), color: .accentColor)
					}
					if release.isPrerelease {
						_pill(String.localized("Beta"), color: .orange)
					}
				}
				if let date = release.publishedAt {
					Text(date.formatted(date: .abbreviated, time: .omitted))
						.font(.wasm(.caption)).foregroundStyle(.secondary)
				}
			}
			Spacer()
			_badge(release)
		}
	}

	private func _pill(_ text: String, color: Color) -> some View {
		Text(text)
			.font(.wasm(.caption2).bold())
			.foregroundStyle(color)
			.padding(.horizontal, 5).padding(.vertical, 1)
			.background(color.opacity(0.15)).clipShape(Capsule())
	}

	@ViewBuilder
	private func _badge(_ release: SelfUpdateRelease) -> some View {
		switch release.change {
		case .reinstall:
			Label(String.localized("Installed"), systemImage: "checkmark.circle.fill")
				.labelStyle(.titleAndIcon)
				.font(.wasm(.caption).bold())
				.foregroundStyle(Color.accentColor)
		case .update:
			Image(systemName: "arrow.up.circle.fill").foregroundStyle(Color.accentColor)
		case .downgrade:
			Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
		}
	}

	private func _loadNextPage() async {
		guard _canLoadMore, !_isLoadingPage else { return }
		_isLoadingPage = true
		defer { _isLoadingPage = false }
		do {
			let batch = try await _manager.fetchReleases(page: _page)
			let existing = Set(_releases.map(\.id))
			_releases.append(contentsOf: batch.filter { !existing.contains($0.id) })
			_canLoadMore = !batch.isEmpty
			_page += 1
			_loadError = nil
		} catch {
			_loadError = error.localizedDescription
			_canLoadMore = false
		}
	}
}
