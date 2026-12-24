//
//  DownloadsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct DownloadsView: View {
	@ObservedObject private var _manager = DownloadManager.shared
	@ObservedObject private var _history = DownloadHistory.shared
	@ObservedObject private var _navigator = DownloadsNavigator.shared

	@State private var _search = ""
	@State private var _filter = Filter.all
	@State private var _editMode = EditMode.inactive
	@State private var _selection = Set<String>()
	@State private var _isAddingURL = false

	private var _isEditing: Bool { _editMode.isEditing }
	private var _isEmpty: Bool { _manager.downloads.isEmpty && _history.records.isEmpty }

	var body: some View {
		NBNavigationView(.localized("Downloads")) {
			NBFlatList(selection: _isEditing ? $_selection : nil) {
				_active
				_failures
				_finished
			}
			.pinnedSearch(text: $_search, prompt: .localized("Search")) {
				if !_isEmpty { DownloadFilterBar(selection: $_filter, count: _count) }
			}
			.overlay { _empty }
			.tabPage()
			.toolbar { _toolbar }
			.environment(\.editMode, $_editMode)
			.selectionActionBar(isActive: _isEditing && !_selection.isEmpty, actions: _selectionActions)
			.animation(.smooth, value: _manager.downloads.map(\.id))
			.animation(.smooth, value: _history.records.map(\.id))
			.animation(.smooth, value: _filter)
			.animation(.smooth, value: _isEditing)
			.urlImportAlert(isPresented: $_isAddingURL)
		}
		.onAppear { _navigator.isPageVisible = true }
		.onDisappear { _navigator.isPageVisible = false }
		.onChange(of: _manager.failedDownloads.isEmpty) { isEmpty in
			if !isEmpty, _navigator.isPageVisible { _navigator.acknowledgeFailures() }
		}
		.onChange(of: _isEmpty) { if $0 { _endEditing() } }
	}
}

// MARK: - Content
private extension DownloadsView {
	enum Filter: CaseIterable {
		case all, active, finished, failed

		var title: String {
			switch self {
			case .all: .localized("All")
			case .active: .localized("Active")
			case .finished: .localized("Completed")
			case .failed: .localized("Failed")
			}
		}
	}

	func _matches(_ name: String, _ source: String? = nil) -> Bool {
		_search.isEmpty || [name, source].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(_search) }
	}

	var _downloads: [Download] {
		guard _filter == .all || _filter == .active else { return [] }
		return _manager.downloads.filter { _matches($0.fileName) }
	}

	var _failedRecords: [DownloadRecord] {
		guard _filter == .all || _filter == .failed else { return [] }
		return _history.records.filter { $0.failed && _matches($0.fileName, $0.sourceName) }
	}

	var _finishedRecords: [DownloadRecord] {
		guard _filter == .all || _filter == .finished else { return [] }
		return _history.records.filter { !$0.failed && _matches($0.fileName, $0.sourceName) }
	}

	func _count(_ filter: Filter) -> Int {
		switch filter {
		case .all: _manager.downloads.count + _history.records.count
		case .active: _manager.downloads.count
		case .finished: _history.records.count { !$0.failed }
		case .failed: _history.records.count(where: \.failed)
		}
	}

	@ViewBuilder
	var _active: some View {
		if !_downloads.isEmpty {
			Section {
				if !_isEditing, _search.isEmpty {
					DownloadsHero(downloads: _manager.downloads)
						.listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
						.listRowSeparator(.hidden)
				}
				ForEach(_downloads) { download in
					ActiveDownloadRow(download: download, isEditing: _isEditing) { _select(download.id) }
						.tag(download.id)
				}
			}
		}
	}

	@ViewBuilder
	var _failures: some View {
		let records = _failedRecords
		if !records.isEmpty {
			NBSection(.localized("Failed"), secondary: records.count.description) {
				_rows(records)
			}
		}
	}

	var _finished: some View {
		let days = Dictionary(grouping: _finishedRecords) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
		return ForEach(days, id: \.key) { day in
			NBSection(Self._dayFormatter.string(from: day.key), secondary: day.value.count.description) {
				_rows(day.value)
			}
		}
	}

	func _rows(_ records: [DownloadRecord]) -> some View {
		let library = Storage.shared.libraryUUIDs
		return ForEach(records) { record in
			DownloadHistoryRow(record: record, isEditing: _isEditing, isInLibrary: library.contains(record.libraryUUID ?? ""), onSelect: { _select(record.id) }) {
				_remove([record])
			}
			.tag(record.id)
		}
	}

	@ViewBuilder
	var _empty: some View {
		if _isEmpty {
			NBContentUnavailable(
				.localized("No Downloads"),
				systemImage: "arrow.down.circle",
				description: .localized("Apps you download or import show up here.")
			) {
				Button { TabSelectionObserver.shared.open(.sources) } label: { RowPill(title: .localized("Browse Sources")) }
					.buttonStyle(.plain)
			}
		} else if _downloads.isEmpty && _failedRecords.isEmpty && _finishedRecords.isEmpty {
			NBContentUnavailable(
				_search.isEmpty ? .localized("Nothing Here") : .localized("No Results"),
				systemImage: _search.isEmpty ? "tray" : "magnifyingglass",
				description: ""
			)
		}
	}

	static let _dayFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.doesRelativeDateFormatting = true
		return formatter
	}()
}

// MARK: - Toolbar
private extension DownloadsView {
	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		ToolbarItem(placement: .topBarLeading) {
			if _isEditing {
				HStack(spacing: 12) {
					Button(.localized("Done"), action: _endEditing)
					Button(_isAllSelected ? .localized("Deselect All") : .localized("Select All")) {
						_selection = _isAllSelected ? [] : _visibleIDs
					}
				}
			} else if !_isEmpty {
				Button(.localized("Edit")) { _editMode = .active }
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if !_isEditing {
				Menu {
					Button(.localized("Import from Files"), systemImage: "folder") { FR.importAppsFromFiles() }
					Button(.localized("Import from URL"), systemImage: "globe") { _isAddingURL = true }
				} label: {
					Image(systemName: "plus").accessibilityLabel(String.localized("Add"))
				}
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if !_isEditing {
				Menu { _menu } label: {
					Image(systemName: "ellipsis").accessibilityLabel(String.localized("Options"))
				}
			}
		}
	}

	@ViewBuilder
	var _menu: some View {
		let failed = _history.records.filter(\.failed)
		let finished = _history.records.filter { !$0.failed }

		Section {
			if failed.contains(where: \.canRetry) {
				Button(.localized("Retry All Failed"), systemImage: "arrow.clockwise") {
					failed.filter(\.canRetry).forEach(_manager.restart)
				}
			}
		}
		Section {
			if !finished.isEmpty {
				Button(.localized("Clear Completed"), systemImage: "checkmark.circle") { _remove(finished) }
			}
			if !failed.isEmpty {
				Button(.localized("Clear Failed"), systemImage: "exclamationmark.circle") { _remove(failed) }
			}
			if !finished.isEmpty, !failed.isEmpty {
				Button(.localized("Clear History"), systemImage: "trash", role: .destructive) {
					Confirmation.clearHistory.ask(.localized("Clear History"), button: .localized("Clear")) { _remove(_history.records) }
				}
			}
		}
		Section {
			Button(.localized("Settings"), systemImage: "gearshape") {
				Presentation.afterDismiss { AppNavigationManager.shared.open(.downloadSettings, in: .settings) }
			}
		}
	}
}

// MARK: - Selection
private extension DownloadsView {
	var _visibleIDs: Set<String> {
		Set(_downloads.map(\.id) + (_failedRecords + _finishedRecords).map(\.id))
	}

	var _isAllSelected: Bool { !_visibleIDs.isEmpty && _selection.isSuperset(of: _visibleIDs) }

	var _selectionActions: [SelectionBarAction] {
		let downloads = _manager.downloads.filter { _selection.contains($0.id) }
		let records = _history.records.filter { _selection.contains($0.id) }
		let paused = downloads.filter { $0.phase == .paused }
		let pausable = downloads.filter(\.canPause)
		let restartable = records.filter(\.canRestart)
		var actions: [SelectionBarAction] = []

		if !pausable.isEmpty {
			actions.append(.init(title: .localized("Pause"), systemImage: "pause") {
				_finish { pausable.forEach { $0.pause() } }
			})
		} else if !paused.isEmpty {
			actions.append(.init(title: .localized("Resume"), systemImage: "play") {
				_finish { paused.forEach { $0.resume() } }
			})
		}
		actions.append(.init(
			title: records.allSatisfy(\.failed) ? .localized("Retry") : .localized("Download Again"),
			systemImage: "arrow.clockwise",
			enabled: !restartable.isEmpty
		) {
			_finish { restartable.forEach(_manager.restart) }
		})
		let canCancel = downloads.contains(where: \.canCancel)
		actions.append(.init(title: .localized("Remove"), systemImage: "trash", role: .destructive, enabled: canCancel || !records.isEmpty) {
			let confirmation: Confirmation = canCancel ? .cancelDownloads : .clearHistory
			confirmation.ask(.localized("Remove %lld Downloads?", arguments: _selection.count), button: .localized("Remove")) {
				_finish {
					downloads.filter(\.canCancel).forEach(_manager.cancelDownload)
					if !records.isEmpty { _remove(records) }
				}
			}
		})
		return actions
	}

	func _finish(_ work: () -> Void) {
		work()
		_endEditing()
	}

	func _endEditing() {
		_editMode = .inactive
		_selection = []
	}

	func _select(_ id: String) {
		_editMode = .active
		_selection = [id]
	}

	func _remove(_ records: [DownloadRecord]) {
		_manager.dismissRecent(records)
		_history.remove(records)
	}
}

// MARK: - Filter
private struct DownloadFilterBar: View {
	@Binding var selection: DownloadsView.Filter
	let count: (DownloadsView.Filter) -> Int

	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) {
				ForEach(DownloadsView.Filter.allCases.filter { $0 == .all || $0 == selection || count($0) > 0 }, id: \.self) { filter in
					let isSelected = filter == selection
					Button { selection = filter } label: {
						HStack(spacing: 6) {
							Text(filter.title)
							Text(verbatim: "\(count(filter))")
								.monospacedDigit()
								.foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.secondary))
						}
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(isSelected ? .white : .primary)
						.padding(.horizontal, 14)
						.frame(height: 34)
						.background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(.secondarySystemFill)), in: Capsule())
						.contentShape(Capsule())
					}
					.buttonStyle(.plain)
					.accessibilityAddTraits(isSelected ? .isSelected : [])
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 8)
		}
	}
}
