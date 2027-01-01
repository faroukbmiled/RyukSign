//
//  FilesView.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 16.12.2026
//

import SwiftUI
import NimbleViews

// MARK: - View
struct FilesView: View {
	@StateObject private var _model: FilesModel

	@AppStorage(FilesModel.sortKey) private var _sortRaw = ItemSortOption.nameAZ.rawValue
	@AppStorage("RyukSign.filesGrid") private var _isGrid = false
	@State private var _query = ""
	@State private var _isEditing = false
	@State private var _selection: Set<String> = []
	@State private var _revealed: String?

	private let _name: String?

	init(directory: URL = .documentsDirectory, name: String? = nil, revealing revealed: String? = nil) {
		__model = StateObject(wrappedValue: FilesModel(directory: directory))
		__revealed = State(initialValue: revealed)
		_name = name
	}

	private var _all: [StorageEntry] { _model.entries ?? [] }
	private var _entries: [StorageEntry] { _model.listed }
	private var _nested: [StorageEntry] { _model.search?.levels.flatMap { $0 } ?? [] }
	private var _trimmedQuery: String { _query.trimmingCharacters(in: .whitespaces) }

	private var _picked: [StorageEntry] {
		(_all + _nested).filter { _selection.contains($0.id) && !_isInsidePicked($0) }
	}

	private func _isInsidePicked(_ entry: StorageEntry) -> Bool {
		var folder = entry.url
		return entry.folders.contains { _ in
			folder.deleteLastPathComponent()
			return _selection.contains(folder.path)
		}
	}

	private var _title: String {
		if _isEditing { return .localized("%lld Selected", arguments: _selection.count) }
		return _model.isRoot ? .localized("Files") : _name ?? _model.directory.lastPathComponent
	}

	// MARK: Body
	var body: some View {
		if _model.isRoot {
			NavigationStack { _content }
		} else {
			_content
		}
	}
}

// MARK: - View extension: content
private extension FilesView {
	var _content: some View {
		ScrollViewReader { proxy in
			Group {
				if _isGrid {
					ScrollView {
						VStack(alignment: .leading, spacing: 8) {
							_gridHeader { _summary }
							_grid(_entries)
							if let search = _visibleSearch {
								_gridHeader { _nestedHeader(search) }
									.padding(.top, 8)
								_grid(_nested)
							}
						}
					}
					.navigationTitle(_title)
				} else {
					NBList(_title, type: .list) {
						Section {
							ForEach(_entries) { entry in
								_row(entry)
							}
						} header: {
							_summary
						}
						if let search = _visibleSearch {
							Section {
								ForEach(_nested) { entry in
									_row(entry)
								}
							} header: {
								_nestedHeader(search)
							}
						}
					}
				}
			}
			.task(id: _model.entries == nil) { await _scrollToRevealed(proxy) }
		}
		.allowsHitTesting(_model.busy == nil)
		.overlay(alignment: .top) { _empty }
		.pinnedSearch(text: $_query, prompt: .localized("Search"))
		.overlay { _busyOverlay }
		.onChange(of: _trimmedQuery) { query in
			_selection.formIntersection(_all.map(\.id))
			_model.find(query)
		}
		.onChange(of: _sortRaw) { _ in _model.sort() }
		.navigationDestination(isPresented: Binding(get: { _model.revealed != nil }, set: { if !$0 { _model.revealed = nil } })) {
			if let entry = _model.revealed {
				FilesView(directory: entry.url.deletingLastPathComponent(), name: entry.folders.last, revealing: entry.id)
			}
		}
		.tabPage(isRoot: _model.isRoot)
		.toolbar { _toolbar }
		.selectionActionBar(isActive: _isEditing && !_selection.isEmpty, actions: _selectionActions)
		.animation(.snappy, value: _isEditing)
		.animation(.snappy, value: _model.busy)
		.alert(_promptTitle, isPresented: _isPrompting, presenting: _model.prompt) { prompt in
			if prompt.isSecure {
				SecureField(.localized("Password"), text: _promptText)
			} else {
				TextField(.localized("Name"), text: _promptText)
			}
			Button(.localized("Cancel"), role: .cancel) {}
			Button(prompt.confirmTitle) { _model.submit(_model.prompt ?? prompt) }
		} message: { prompt in
			if let message = prompt.message { Text(message) }
		}
		.sheet(item: $_model.route, onDismiss: { Task { await _model.reload() } }) { route in
			switch route.kind {
			case .plist: FilePlistEditorView(url: route.url)
			case .text: FileTextEditorView(url: route.url)
			case .hex: FileHexEditorView(url: route.url)
			case .info: FileInfoView(url: route.url)
			case .assets: AssetCatalogView(url: route.url)
			}
		}
		.sheet(item: $_model.transfer) { transfer in
			FileDestinationPicker(transfer: transfer) { destination in
				_model.finish(transfer, to: destination)
				_endEditing()
			}
		}
		.sheet(item: $_model.compression) { selection in
			FileCompressView(entries: selection.entries) { request in
				_model.compress(request)
				_endEditing()
			}
		}
		.task { await _model.reload() }
		.refreshable { await _model.reload() }
	}

	@ViewBuilder
	var _empty: some View {
		if _entries.isEmpty, _visibleSearch == nil {
			if _model.entries == nil {
				NBSkeletonList()
			} else {
				NBContentUnavailable(
					_query.isEmpty ? .localized("Empty Folder") : .localized("No Results"),
					systemImage: "folder",
					description: _query.isEmpty ? .localized("Import a file or unpack an IPA to get started.") : ""
				)
			}
		}
	}

	var _visibleSearch: FileSearch? {
		_model.search.flatMap { $0.isRunning || $0.count > 0 ? $0 : nil }
	}

	func _nestedHeader(_ search: FileSearch) -> some View {
		HStack {
			Text(.localized("In Subfolders"))
			Spacer()
			if search.isRunning {
				ProgressView().controlSize(.small)
			} else {
				Text(verbatim: search.count < FileSearch.limit ? "\(search.count)" : "\(FileSearch.limit)+")
					.monospacedDigit()
			}
		}
	}

	func _gridHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
		header()
			.font(.footnote)
			.foregroundStyle(.secondary)
			.padding(.horizontal, 20)
	}

	func _grid(_ entries: [StorageEntry]) -> some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 8, alignment: .top)], spacing: 6) {
			ForEach(entries) { entry in
				_gridCell(entry)
			}
		}
		.padding(.horizontal, 12)
	}

	func _scrollToRevealed(_ proxy: ScrollViewProxy) async {
		guard let revealed = _revealed, _model.entries != nil else { return }
		// The list needs a moment to lay out its rows
		try? await Task.sleep(nanoseconds: 100_000_000)
		proxy.scrollTo(revealed, anchor: .center)
		try? await Task.sleep(nanoseconds: 1_500_000_000)
		withAnimation(.easeOut(duration: 0.4)) { _revealed = nil }
	}

	@ViewBuilder
	var _busyOverlay: some View {
		if let busy = _model.busy {
			VStack(spacing: 12) {
				if let progress = busy.progress {
					ProgressView(value: progress)
						.progressViewStyle(.circular)
						.controlSize(.large)
					Text(progress, format: .percent.precision(.fractionLength(0)))
						.font(.caption.monospacedDigit())
						.foregroundStyle(.secondary)
				} else {
					ProgressView().controlSize(.large)
				}
				Text(busy.message)
					.font(.subheadline.weight(.semibold))
			}
			.frame(minWidth: 140)
			.padding(24)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
			.transition(.scale(scale: 0.9).combined(with: .opacity))
		}
	}

	func _row(_ entry: StorageEntry) -> some View {
		FileRow(entry: entry, model: _model, isEditing: _isEditing, isSelected: _selection.contains(entry.id), isRevealed: entry.id == _revealed) {
			_selection.formSymmetricDifference([entry.id])
		}
	}

	func _gridCell(_ entry: StorageEntry) -> some View {
		FileGridCell(entry: entry, model: _model, isEditing: _isEditing, isSelected: _selection.contains(entry.id), isRevealed: entry.id == _revealed) {
			_selection.formSymmetricDifference([entry.id])
		}
	}

	@ViewBuilder
	var _summary: some View {
		if !_all.isEmpty, !_entries.isEmpty || _visibleSearch == nil {
			Text(verbatim: _all.allSatisfy(\.isMeasured)
				? .localized("%lld items · %@", arguments: _all.count, _all.reduce(0) { $0 + $1.size }.formattedFileSize)
				: .localized("%lld items", arguments: _all.count))
		}
	}

	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		if _isEditing {
			ToolbarItem(placement: .topBarLeading) {
				let all = Set((_entries + _nested).map(\.id))
				Button(_selection == all ? .localized("Deselect All") : .localized("Select All")) {
					_selection = _selection == all ? [] : all
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button(.localized("Done"), action: _endEditing)
					.fontWeight(.semibold)
			}
		} else {
			ToolbarItem(placement: .topBarLeading) {
				Button(.localized("Select")) { _isEditing = true }
					.disabled(_all.isEmpty)
			}
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Picker(.localized("View"), selection: $_isGrid.animation()) {
						Label(.localized("List"), systemImage: "list.bullet").tag(false)
						Label(.localized("Grid"), systemImage: "square.grid.2x2").tag(true)
					}
					.pickerStyle(.inline)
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
					Button(.localized("Import from Files"), systemImage: "square.and.arrow.down") { _model.importFiles() }
					Button(.localized("New Folder"), systemImage: "folder.badge.plus") { _model.newFolder() }
					Button(.localized("New Text File"), systemImage: "doc.badge.plus") { _model.newTextFile() }
				} label: {
					Image(systemName: "plus")
						.accessibilityLabel(String.localized("Add"))
				}
				.disabled(!_model.canAddFiles)
			}
		}
	}

	var _selectionActions: [SelectionBarAction] {
		let picked = _picked
		let editable = !picked.contains(where: \.isProtected)
		return [
			SelectionBarAction(title: .localized("Share"), systemImage: "square.and.arrow.up") { _model.share(picked) },
			SelectionBarAction(title: .localized("Copy To"), systemImage: "doc.on.doc") { _model.startTransfer(picked, copying: true) },
			SelectionBarAction(title: .localized("Compress"), systemImage: "archivebox") { _model.compress(picked) },
			SelectionBarAction(title: .localized("Move"), systemImage: "folder", enabled: editable) { _model.startTransfer(picked, copying: false) },
			SelectionBarAction(title: .localized("Delete"), systemImage: "trash", role: .destructive, enabled: editable) {
				_model.delete(picked, completion: _endEditing)
			}
		]
	}

	func _endEditing() {
		_isEditing = false
		_selection.removeAll()
	}

	var _isPrompting: Binding<Bool> {
		Binding(get: { _model.prompt != nil }, set: { if !$0 { _model.prompt = nil } })
	}

	var _promptText: Binding<String> {
		Binding(get: { _model.prompt?.text ?? "" }, set: { _model.prompt?.text = $0 })
	}

	var _promptTitle: String {
		_model.prompt?.title ?? ""
	}
}

private extension FilePrompt {
	var isSecure: Bool {
		switch kind {
		case .archivePassword, .certificatePassword: true
		default: false
		}
	}

	var title: String {
		switch kind {
		case .rename: .localized("Rename")
		case .newFolder: .localized("New Folder")
		case .newTextFile: .localized("New Text File")
		case .archivePassword: .localized("Password Required")
		case .certificatePassword: .localized("Certificate Password")
		}
	}

	var confirmTitle: String {
		switch kind {
		case .rename: .localized("Rename")
		case .newFolder, .newTextFile: .localized("Create")
		case .archivePassword: .localized("Extract")
		case .certificatePassword: .localized("Import")
		}
	}

	var message: String? {
		switch kind {
		case .archivePassword(let entry): .localized("%@ is password protected.", arguments: entry.name)
		case .certificatePassword: .localized("Leave it blank if the certificate has no password.")
		default: nil
		}
	}
}
