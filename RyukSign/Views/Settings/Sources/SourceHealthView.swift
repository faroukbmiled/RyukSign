//
//  SourceHealthView.swift
//  RyukSign
//
//  Settings > Sources > Source Health: every source with its status
//  (working / stale / broken), when it was last fetched successfully,
//  and a per-source force refresh that bypasses the cache.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews
import NukeUI
import NimbleExtensions

struct SourceHealthView: View {
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _items: [SourceHealthItem] = []
	@State private var _refreshingIDs: Set<String> = []
	@State private var _isRefreshingAll = false

	private var _counts: (working: Int, stale: Int, broken: Int) {
		(
			_items.filter { $0.status == .working }.count,
			_items.filter { $0.status == .stale }.count,
			_items.filter { $0.status == .broken }.count
		)
	}

	var body: some View {
		NBList(String.localized("Source Health")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmSourceHealthScroll")
			NBSection(String.localized("Summary")) {
				HStack(spacing: 16) {
					_summaryCount(_counts.working, .localized("Working"), .green)
					_summaryCount(_counts.stale, .localized("Stale"), .orange)
					_summaryCount(_counts.broken, .localized("Broken"), .red)
					Spacer()
					if !_sourcesVM.isFinished || _isRefreshingAll {
						ProgressView()
					}
				}
				Button {
					Task { await _refreshAll() }
				} label: {
					Label(String.localized("Force Refresh All"), systemImage: "arrow.clockwise")
				}
				.disabled(_isRefreshingAll || _sources.isEmpty)
			} footer: {
				Text(verbatim: .localized("Force refresh bypasses the cache and re-downloads every catalog now. A source is stale when its last successful fetch is older than your refresh setting, and broken when it failed to load with no cached copy to show."))
			}

			NBSection(String.localized("Sources")) {
				if _items.isEmpty {
					Text(verbatim: .localized("No sources yet."))
						.foregroundStyle(.secondary)
				}
				ForEach(_items) { item in
					_row(item)
				}
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmSourceHealthScroll") {
			await _sourcesVM.refreshStale(Array(_sources))
			_recompute()
		}
		.task {
			_recompute()
			await _sourcesVM.fetchSources(Array(_sources))
			_recompute()
		}
		.onChange(of: _sourcesVM.isFinished) { _ in _recompute() }
		.onChange(of: _sourcesVM.sources) { _ in _recompute() }
	}

	// MARK: - Rows

	@ViewBuilder
	private func _row(_ item: SourceHealthItem) -> some View {
		HStack(spacing: 12) {
			_icon(item.iconURL)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(item.name)
						.font(.wasm(.headline))
						.lineLimit(1)
					if item.isGitHub {
						Text(verbatim: .localized("GitHub"))
							.font(.wasm(.caption2).bold())
							.padding(.horizontal, 6)
							.padding(.vertical, 2)
							.background(Color.secondary.opacity(0.15), in: Capsule())
							.foregroundStyle(.secondary)
					}
				}
				Text(_detailLine(item))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
					.lineLimit(2)
				if let url = item.url {
					Text(url.host ?? url.absoluteString)
						.font(.wasm(.caption2))
						.foregroundStyle(.tertiary)
						.lineLimit(1)
				}
			}
			Spacer()
			_statusPill(item.status)
			if _refreshingIDs.contains(item.id) {
				ProgressView()
			} else {
				Button {
					Task { await _forceRefresh(item) }
				} label: {
					Image(systemName: "arrow.clockwise")
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(String.localized("Force Refresh"))
			}
		}
		.contextMenu {
			Button {
				Task { await _forceRefresh(item) }
			} label: {
				Label(String.localized("Force Refresh"), systemImage: "arrow.clockwise")
			}
			if let url = item.url {
				Button {
					UIPasteboard.general.string = url.absoluteString
				} label: {
					Label(String.localized("Copy Source URL"), systemImage: "doc.on.doc")
				}
			}
		}
	}

	private func _detailLine(_ item: SourceHealthItem) -> String {
		var parts: [String] = []
		if let count = item.appCount {
			parts.append(String(format: .localized("%d apps"), count))
		}
		if let fetched = item.lastFetched {
			parts.append(String.localized(
				"Updated %@",
				arguments: RelativeDateTimeFormatter().localizedString(for: fetched, relativeTo: Date())
			))
		} else if item.status == .broken {
			parts.append(String.localized("Never loaded"))
		} else if !SourceCache.isEnabled {
			parts.append(String.localized("Caching is off"))
		}
		if let newest = item.newestAppDate {
			parts.append(String.localized(
				"Newest app %@",
				arguments: DateFormatter.localizedString(from: newest, dateStyle: .medium, timeStyle: .none)
			))
		}
		return parts.joined(separator: " · ")
	}

	private func _summaryCount(_ count: Int, _ title: String, _ color: Color) -> some View {
		VStack(spacing: 2) {
			Text(verbatim: "\(count)")
				.font(.wasm(.title3).bold())
				.foregroundStyle(color)
			Text(title)
				.font(.wasm(.caption))
				.foregroundStyle(.secondary)
		}
	}

	private func _statusPill(_ status: SourceHealthItem.Status) -> some View {
		let color: Color = switch status {
		case .working: .green
		case .stale: .orange
		case .broken: .red
		case .checking: .secondary
		}
		return Text(status.title)
			.font(.wasm(.caption).bold())
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.background(color.opacity(0.15), in: Capsule())
			.foregroundStyle(color)
	}

	@ViewBuilder
	private func _icon(_ url: URL?) -> some View {
		if let url {
			LazyImage(url: url) { state in
				if let image = state.image {
					image.resizable().scaledToFill()
				} else {
					_placeholder
				}
			}
			.processors([.resize(width: 120)])
			.frame(width: 40, height: 40)
			.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		} else {
			_placeholder
		}
	}

	private var _placeholder: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color.secondary.opacity(0.18))
			Image(systemName: "shippingbox").foregroundStyle(.secondary)
		}
		.frame(width: 40, height: 40)
	}

	// MARK: - Actions

	private func _recompute() {
		_items = SourceHealth.items(
			sources: Array(_sources),
			loaded: _sourcesVM.sources,
			isLoading: !_sourcesVM.isFinished
		)
	}

	/// Bypasses the cache for one source: reload() deletes its cached
	/// catalog, then refreshes (only stale/missing sources refetch, so
	/// the others aren't re-downloaded).
	private func _forceRefresh(_ item: SourceHealthItem) async {
		guard !_refreshingIDs.contains(item.id) else { return }
		_refreshingIDs.insert(item.id)
		await _sourcesVM.reload([item.source])
		_refreshingIDs.remove(item.id)
		_recompute()
	}

	/// refresh: true forces every catalog to re-download instead of
	/// serving the cached copy until it goes stale.
	private func _refreshAll() async {
		guard !_isRefreshingAll else { return }
		_isRefreshingAll = true
		await _sourcesVM.fetchSources(Array(_sources), refresh: true)
		_isRefreshingAll = false
		_recompute()
	}
}
