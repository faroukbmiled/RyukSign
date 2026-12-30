//
//  StorageDetailView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NimbleExtensions

// MARK: - View
struct StorageDetailView: View {
	@ObservedObject private var _manager = StorageManager.shared

	let location: StorageLocation
	let category: StorageCategory

	@AppStorage("Feather.storageSort") private var _sortRaw = ItemSortOption.sizeLargest.rawValue
	@State private var _query = ""
	@State private var _isEditing = false
	@State private var _selection: Set<String> = []
	@State private var _isLoading = true
	@State private var _pullRefresh = HomePullRefreshModel()

	init(category: StorageCategory) {
		self.location = .category(category)
		self.category = category
	}

	init(directory: URL, category: StorageCategory) {
		self.location = .directory(directory)
		self.category = category
	}

	private var _sort: ItemSortOption { ItemSortOption(rawValue: _sortRaw) ?? .sizeLargest }
	private var _all: [StorageEntry] { _manager.entries[location] ?? [] }

	private var _entries: [StorageEntry] {
		let query = _query.trimmingCharacters(in: .whitespaces)
		let matched = query.isEmpty
			? _all
			: _all.filter { $0.name.localizedCaseInsensitiveContains(query) }
		return matched.sorted(by: _sort.comparator())
	}

	private var _title: String {
		_isEditing
		? String.localized("%lld Selected", arguments: _selection.count)
		: location.title
	}

	// MARK: Body
	var body: some View {
		NBList(_title, type: .list) {
			WasmPullMarker(model: _pullRefresh, space: "wasmStorageDetailScroll")
			if let explanation = _explanation, !_isEditing {
				Section {
					Text(explanation)
						.font(.wasm(.footnote))
						.foregroundStyle(.secondary)
				}
			}

			Section {
				ForEach(_entries) { entry in
					_row(entry)
				}
			} header: {
				if !_all.isEmpty {
					Text(verbatim: _all.allSatisfy(\.isMeasured)
						? String.localized("%lld items · %@", arguments: _all.count, _total.formattedFileSize)
						: String.localized("%lld items", arguments: _all.count))
				}
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmStorageDetailScroll") { await _manager.refreshEntries(at: location) }
		.searchable(text: $_query)
		.overlay { _empty }
		.toolbar { _toolbar }
		.safeAreaInset(edge: .bottom) { _deleteBar }
		.animation(.snappy, value: _isEditing)
		.task {
			await _manager.refreshEntries(at: location)
			_isLoading = false
		}
	}
}

// MARK: - View extension
@MainActor
private extension StorageDetailView {
	var _explanation: String? {
		if case .category = location { return category.explanation }
		return nil
	}

	var _total: Int64 {
		_all.reduce(0) { $0 + $1.size }
	}

	var _selectableIds: Set<String> {
		Set(_all.filter { !$0.isProtected }.map(\.id))
	}

	@ViewBuilder
	var _empty: some View {
		if _entries.isEmpty {
			if _isLoading {
				NBSkeletonList()
			} else {
				NBContentUnavailable(
					_query.isEmpty ? String.localized("Empty") : String.localized("No Results"),
					systemImage: "checkmark.circle",
					description: .localized("Nothing to clean up here.")
				)
			}
		}
	}

	@ViewBuilder
	func _row(_ entry: StorageEntry) -> some View {
		if _isEditing {
			Button {
				if _selection.contains(entry.id) { _selection.remove(entry.id) }
				else { _selection.insert(entry.id) }
			} label: {
				HStack(spacing: 12) {
					Image(systemName: _selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
						.foregroundStyle(_selection.contains(entry.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
					StorageEntryLabel(entry: entry)
				}
			}
			.buttonStyle(.plain)
			.disabled(entry.isProtected)
		} else if entry.isDirectory, category.allowsExploring {
			NavigationLink(destination: StorageDetailView(directory: entry.url, category: category)) {
				StorageEntryLabel(entry: entry)
			}
			.swipeActions(edge: .trailing) { _deleteAction(entry) }
		} else {
			StorageEntryLabel(entry: entry)
				.swipeActions(edge: .trailing) { _deleteAction(entry) }
		}
	}

	@ViewBuilder
	func _deleteAction(_ entry: StorageEntry) -> some View {
		if !entry.isProtected {
			Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
				_delete([entry])
			}
		}
	}

	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		if _isEditing {
			ToolbarItem(placement: .topBarLeading) {
				Button(_selection == _selectableIds ? String.localized("Deselect All") : String.localized("Select All")) {
					_selection = (_selection == _selectableIds) ? [] : _selectableIds
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button(String.localized("Done")) { _isEditing = false; _selection.removeAll() }
					.fontWeight(.semibold)
			}
		} else {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					if !_selectableIds.isEmpty {
						Button(String.localized("Select")) { _isEditing = true }
					}
					Picker(String.localized("Sort By"), selection: $_sortRaw) {
						ForEach(ItemSortOption.allCases) { option in
							Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
						}
					}
				} label: {
					Image(systemName: "line.3.horizontal.decrease")
						.accessibilityLabel(String.localized("Options"))
				}
			}
		}
	}

	@ViewBuilder
	var _deleteBar: some View {
		if _isEditing, !_selection.isEmpty {
			Button(role: .destructive) {
				let picked = _all.filter { _selection.contains($0.id) }
				Confirmation.deleteFiles.ask(
					String.localized("Delete %lld", arguments: picked.count),
					message: picked.allSatisfy(\.isMeasured) ? picked.reduce(0) { $0 + $1.size }.formattedFileSize : ""
				) {
					_delete(picked)
					_isEditing = false
				}
			} label: {
				Text(verbatim: .localized("Delete %lld", arguments: _selection.count))
					.fontWeight(.semibold)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 14)
					.background(Color(.secondarySystemGroupedBackground), in: Capsule())
			}
			.padding(.horizontal)
			.padding(.bottom, 8)
			.reportsBottomBarHeight()
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}

	func _delete(_ items: [StorageEntry]) {
		withAnimation {
			_manager.delete(items)
			_selection.subtract(items.map(\.id))
		}
	}
}

// MARK: - View: row
struct StorageEntryLabel: View {
	let entry: StorageEntry

	var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(entry.name)
					.lineLimit(1)
					.truncationMode(.middle)
				if let subtitle = _subtitle {
					Text(subtitle)
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
				}
			}

			Spacer(minLength: 8)

			if entry.isProtected {
				Image(systemName: "lock.fill")
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}

			Text(entry.isMeasured ? entry.size.formattedFileSize : "000 KB")
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
				.redacted(reason: entry.isMeasured ? [] : .placeholder)
				.animation(.easeOut(duration: 0.2), value: entry.isMeasured)
		}
	}

	private var _subtitle: String? {
		var parts: [String] = []
		if let version = entry.version { parts.append(version) }
		if entry.isDirectory, entry.childCount > 0 {
			parts.append(String.localized("%lld items", arguments: entry.childCount))
		}
		if entry.date != .distantPast {
			parts.append(DateFormatter.localizedString(from: entry.date, dateStyle: .medium, timeStyle: .none))
		}
		return parts.isEmpty ? nil : parts.joined(separator: " · ")
	}
}
