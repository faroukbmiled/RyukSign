//
//  FilesView.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import SwiftUI
import UniformTypeIdentifiers
import NimbleViews
import NimbleExtensions

struct FileRoute: Identifiable {
	let url: URL
	var id: String { url.path }
}

// MARK: - View
/// Browses the app's Documents folder: unpack an IPA, walk into `Payload/<app>.app`, edit what is
/// in there and zip it back up. Listing is `StorageScanner`'s, so sizes and dates come for free.
struct FilesView: View {
	@ObservedObject private var _manager = StorageManager.shared

	private let _directory: URL
	private let _isRoot: Bool

	@AppStorage("RyukSign.filesSort") private var _sortRaw = ItemSortOption.nameAZ.rawValue
	@State private var _query = ""
	@State private var _isEditing = false
	@State private var _selection: Set<String> = []
	@State private var _isLoading = true
	@State private var _busy: String?

	@State private var _actionTarget: StorageEntry?
	@State private var _renameTarget: StorageEntry?
	@State private var _renameText = ""
	@State private var _isNewFolderPresenting = false
	@State private var _newFolderText = ""
	@State private var _plistRoute: FileRoute?
	@State private var _textRoute: FileRoute?

	init() {
		_directory = URL.documentsDirectory
		_isRoot = true
	}

	init(directory: URL) {
		_directory = directory
		_isRoot = false
	}

	private var _location: StorageLocation { .directory(_directory) }
	private var _sort: ItemSortOption { ItemSortOption(rawValue: _sortRaw) ?? .nameAZ }
	private var _all: [StorageEntry] { _manager.entries[_location] ?? [] }

	private var _entries: [StorageEntry] {
		let query = _query.trimmingCharacters(in: .whitespaces)
		let matched = query.isEmpty
			? _all
			: _all.filter { $0.name.localizedCaseInsensitiveContains(query) }
		// Folders first, so walking into Payload/ doesn't mean hunting past a hundred files.
		// Partitioned rather than sorted twice: Swift's sort isn't stable, so a second pass
		// would scramble the order the first one just established.
		let sorted = matched.sorted(by: _sort.comparator())
		return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
	}

	private var _title: String {
		if _isEditing { return .localized("%lld Selected", arguments: _selection.count) }
		return _isRoot ? .localized("Files") : _directory.lastPathComponent
	}

	// MARK: Body
	var body: some View {
		if _isRoot {
			NavigationStack { _content }
		} else {
			_content
		}
	}
}

// MARK: - View extension: content
@MainActor
private extension FilesView {
	var _content: some View {
		NBList(_title, type: .list) {
			Section {
				ForEach(_entries) { entry in
					_row(entry)
				}
			} header: {
				if !_all.isEmpty {
					Text(verbatim: .localized("%lld items · %@", arguments: _all.count, _total.formattedFileSize))
				}
			}
		}
		.searchField(text: $_query, isActive: !_isEditing)
		.overlay { _empty }
		.overlay { _busyOverlay }
		.toolbar { _toolbar }
		.selectionActionBar(isActive: _isEditing && !_selection.isEmpty, actions: _selectionActions)
		.animation(.snappy, value: _isEditing)
		.alert(.localized("Rename"), isPresented: Binding(get: { _renameTarget != nil }, set: { if !$0 { _renameTarget = nil } })) {
			TextField(.localized("Name"), text: $_renameText)
			Button(.localized("Cancel"), role: .cancel) { _renameTarget = nil }
			Button(.localized("Rename")) { _rename() }
		}
		.alert(.localized("New Folder"), isPresented: $_isNewFolderPresenting) {
			TextField(.localized("Name"), text: $_newFolderText)
			Button(.localized("Cancel"), role: .cancel) {}
			Button(.localized("Create")) { _createFolder() }
		}
		.sheet(item: $_plistRoute) { route in
			FilePlistEditorView(url: route.url)
		}
		.sheet(item: $_textRoute) { route in
			FileTextEditorView(url: route.url)
		}
		.task { await _reload() }
		.nbRefreshable { await _reload() }
	}

	var _total: Int64 { _all.reduce(0) { $0 + $1.size } }

	var _selectableIds: Set<String> { Set(_all.filter { !$0.isProtected }.map(\.id)) }

	@ViewBuilder
	var _empty: some View {
		if _entries.isEmpty {
			NBContentUnavailable(
				_isLoading ? .localized("Loading") : (_query.isEmpty ? .localized("Empty Folder") : .localized("No Results")),
				systemImage: _isLoading ? "hourglass" : "folder",
				description: _isLoading || !_query.isEmpty ? "" : .localized("Import a file or unpack an IPA to get started.")
			)
		}
	}

	@ViewBuilder
	var _busyOverlay: some View {
		if let _busy {
			VStack(spacing: 10) {
				ProgressView()
				Text(_busy).font(.footnote).foregroundStyle(.secondary)
			}
			.padding(22)
			.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		}
	}

	@ViewBuilder
	func _label(_ entry: StorageEntry) -> some View {
		HStack(spacing: 12) {
			Image(systemName: entry.symbolName)
				.font(.title3)
				.foregroundStyle(.tint)
				.frame(width: 26)
			StorageEntryLabel(entry: entry)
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
					_label(entry)
				}
			}
			.disabled(entry.isProtected)
		} else if entry.isDirectory {
			NavigationLink(destination: FilesView(directory: entry.url)) {
				_label(entry)
			}
			.contextMenu { _actions(entry) }
			.swipeActions(edge: .trailing) { _deleteAction(entry) }
		} else {
			Button {
				_actionTarget = entry
			} label: {
				_label(entry)
			}
			.buttonStyle(.plain)
			// Attached to the row, not the list, so the popover points at the file you tapped.
			.confirmationDialog(
				entry.name,
				isPresented: Binding(get: { _actionTarget?.id == entry.id }, set: { if !$0 { _actionTarget = nil } }),
				titleVisibility: .visible
			) {
				_actions(entry)
			}
			.contextMenu { _actions(entry) }
			.swipeActions(edge: .trailing) { _deleteAction(entry) }
		}
	}

	@ViewBuilder
	func _deleteAction(_ entry: StorageEntry) -> some View {
		if !entry.isProtected {
			Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
				_confirmDelete([entry])
			}
		}
	}

	/// One action set for the tap sheet and the long press.
	@ViewBuilder
	func _actions(_ entry: StorageEntry) -> some View {
		if entry.isPropertyList {
			Button(.localized("Edit Property List"), systemImage: "list.bullet.rectangle") {
				Presentation.afterDismiss { _plistRoute = FileRoute(url: entry.url) }
			}
		}
		if entry.isEditableText {
			Button(.localized("Edit Text"), systemImage: "doc.text") {
				Presentation.afterDismiss { _textRoute = FileRoute(url: entry.url) }
			}
		}
		if entry.isExtractable {
			Button(.localized("Extract"), systemImage: "doc.zipper") { _extract(entry) }
		}
		if entry.isPackage {
			Button(.localized("Import to Library"), systemImage: "square.and.arrow.down") { _importToLibrary(entry) }
		}
		if entry.isAppBundle {
			Button(.localized("Package as IPA"), systemImage: "shippingbox") { _package(entry) }
		}
		Button(.localized("Rename"), systemImage: "pencil") {
			Presentation.afterDismiss {
				_renameText = entry.name
				_renameTarget = entry
			}
		}
		Button(.localized("Share"), systemImage: "square.and.arrow.up") { _share([entry]) }
		if !entry.isProtected {
			Button(.localized("Delete"), systemImage: "trash", role: .destructive) { _confirmDelete([entry]) }
		}
	}

	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		if _isEditing {
			ToolbarItem(placement: .topBarLeading) {
				Button(_selection == _selectableIds ? .localized("Deselect All") : .localized("Select All")) {
					_selection = (_selection == _selectableIds) ? [] : _selectableIds
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button(.localized("Done")) {
					_isEditing = false
					_selection.removeAll()
				}
				.fontWeight(.semibold)
			}
		} else {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					if !_selectableIds.isEmpty {
						Button(.localized("Select")) { _isEditing = true }
					}
					Picker(.localized("Sort By"), selection: $_sortRaw) {
						ForEach(ItemSortOption.allCases) { option in
							Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
						}
					}
				} label: {
					Image(systemName: "line.3.horizontal.decrease")
						.accessibilityLabel(String.localized("Options"))
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button(.localized("Import from Files"), systemImage: "folder.badge.plus") { _importFiles() }
					Button(.localized("New Folder"), systemImage: "folder.badge.plus") {
						Presentation.afterDismiss {
							_newFolderText = .localized("New Folder")
							_isNewFolderPresenting = true
						}
					}
				} label: {
					Image(systemName: "plus")
						.accessibilityLabel(String.localized("Add"))
				}
			}
		}
	}

	var _selectionActions: [SelectionBarAction] {
		let picked = _all.filter { _selection.contains($0.id) }
		return [
			SelectionBarAction(title: .localized("Share"), systemImage: "square.and.arrow.up") {
				_share(picked)
			},
			SelectionBarAction(title: .localized("Delete"), systemImage: "trash", role: .destructive) {
				_confirmDelete(picked)
			}
		]
	}
}

// MARK: - View extension: operations
@MainActor
private extension FilesView {
	func _reload() async {
		await _manager.refreshEntries(at: _location)
		_isLoading = false
	}

	func _run(_ message: String, _ work: @escaping () async throws -> String) {
		_busy = message
		Task {
			do {
				let done = try await work()
				await _reload()
				Toast.success(done)
			} catch {
				Toast.error(error.localizedDescription)
			}
			_busy = nil
		}
	}

	func _extract(_ entry: StorageEntry) {
		_run(.localized("Extracting…")) {
			let url = try await FileOperations.extract(entry.url, into: _directory)
			return .localized("Extracted to %@", arguments: url.lastPathComponent)
		}
	}

	func _package(_ entry: StorageEntry) {
		_run(.localized("Packaging…")) {
			let url = try await FileOperations.packageIPA(appDirectory: entry.url, into: _directory)
			return .localized("Created %@", arguments: url.lastPathComponent)
		}
	}

	func _importToLibrary(_ entry: StorageEntry) {
		DownloadManager.shared.startArchive(from: entry.url, appName: entry.name)
		Toast.info(.localized("Importing %@", arguments: entry.name), systemImage: "square.and.arrow.down")
	}

	func _importFiles() {
		DocumentPicker.open([.item], multiple: true) { urls in
			do {
				try FileOperations.copyIn(urls, to: _directory)
				Task { await _reload() }
			} catch {
				Toast.error(error.localizedDescription)
			}
		}
	}

	func _createFolder() {
		do {
			_ = try FileOperations.createFolder(named: _newFolderText, in: _directory)
			Task { await _reload() }
		} catch {
			Toast.error(error.localizedDescription)
		}
	}

	func _rename() {
		guard let entry = _renameTarget else { return }
		_renameTarget = nil
		do {
			_ = try FileOperations.rename(entry.url, to: _renameText)
			Task { await _reload() }
		} catch {
			Toast.error(error.localizedDescription)
		}
	}

	func _share(_ entries: [StorageEntry]) {
		let urls = entries.compactMap { FileExporter.shareableURL(for: $0.url) }
		guard !urls.isEmpty else {
			Toast.error(.localized("Couldn't prepare these files for sharing."))
			return
		}
		Presentation.afterDismiss { UIActivityViewController.show(activityItems: urls) }
	}

	func _confirmDelete(_ entries: [StorageEntry]) {
		let deletable = entries.filter { !$0.isProtected }
		guard !deletable.isEmpty else { return }

		DestructiveConfirm.present(
			title: .localized("Delete %lld", arguments: deletable.count),
			message: (deletable.reduce(0) { $0 + $1.size }).formattedFileSize
		) {
			_delete(deletable)
		}
	}

	func _delete(_ entries: [StorageEntry]) {
		// A library app's folder carries a database row; drop both so the Library keeps no dead entry.
		let uuids = Set(entries.compactMap(\.appUuid))
		if !uuids.isEmpty {
			Storage.shared.trashApps(Storage.shared.getAllApps().filter { uuids.contains($0.uuid ?? "") })
		}

		let plain = entries.filter { $0.appUuid == nil }
		if !plain.isEmpty {
			let trash = Trash(plain.map(\.url))
			let message: String = plain.count == 1
				? .localized("Deleted %@", arguments: plain[0].name)
				: .localized("Deleted %lld items", arguments: plain.count)

			Toast.undo(message, restore: {
				trash.restore()
				Task { await _reload() }
			}, commit: trash.empty)
		}

		_selection.subtract(entries.map(\.id))
		_isEditing = false
		Task { await _reload() }
	}
}
