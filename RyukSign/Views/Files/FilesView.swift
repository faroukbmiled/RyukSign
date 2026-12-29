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
	@ObservedObject private var _manager = StorageManager.shared
	@StateObject private var _model: FilesModel

	@AppStorage("RyukSign.filesSort") private var _sortRaw = ItemSortOption.nameAZ.rawValue
	@AppStorage("RyukSign.filesGrid") private var _isGrid = false
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _query = ""
	@State private var _isEditing = false
	@State private var _selection: Set<String> = []

	private let _name: String?

	init(directory: URL = .documentsDirectory, name: String? = nil) {
		__model = StateObject(wrappedValue: FilesModel(directory: directory))
		_name = name
	}

	private var _sort: ItemSortOption { ItemSortOption(rawValue: _sortRaw) ?? .nameAZ }
	private var _all: [StorageEntry] { _model.entries ?? [] }

	private var _entries: [StorageEntry] {
		let query = _query.trimmingCharacters(in: .whitespaces)
		let matched = query.isEmpty ? _all : _all.filter { $0.name.localizedCaseInsensitiveContains(query) }
		let sorted = matched.sorted(by: _sort.comparator())
		return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
	}

	private var _picked: [StorageEntry] { _all.filter { _selection.contains($0.id) } }

	private var _title: String {
		if _isEditing { return .localized("%lld Selected", arguments: _selection.count) }
		return _model.isRoot ? String.localized("Files") : _name ?? _model.directory.lastPathComponent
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
		Group {
			if _isGrid {
				ScrollView {
					VStack(alignment: .leading, spacing: 8) {
						WasmPullMarker(model: _pullRefresh, space: "wasmFilesScroll")
						_summary
							.font(.wasm(.footnote))
							.foregroundStyle(.secondary)
							.padding(.horizontal, 20)
						LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 8, alignment: .top)], spacing: 6) {
							ForEach(_entries) { entry in
								_gridCell(entry)
							}
						}
						.padding(.horizontal, 12)
					}
				}
				.navigationTitle(_title)
			} else {
				NBList(_title, type: .list) {
					WasmPullMarker(model: _pullRefresh, space: "wasmFilesScroll")
					Section {
						ForEach(_entries) { entry in
							_row(entry)
						}
					} header: {
						_summary
					}
				}
			}
		}
		.allowsHitTesting(_model.busy == nil)
		.overlay { _empty }
		.pinnedSearch(text: $_query, prompt: .localized("Search"))
		.overlay { _busyOverlay }
		.tabPage(isRoot: _model.isRoot)
		.toolbar { _toolbar }
		.selectionActionBar(isActive: _isEditing && !_selection.isEmpty, actions: _selectionActions)
		.animation(.snappy, value: _isEditing)
		.animation(.snappy, value: _model.busy)
		.alert(_promptTitle, isPresented: _isPrompting, presenting: _model.prompt) { prompt in
			if prompt.isSecure {
				SecureField(String.localized("Password"), text: _promptText)
			} else {
				TextField(String.localized("Name"), text: _promptText)
			}
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(prompt.confirmTitle) { _model.submit(_model.prompt ?? prompt) }
		} message: { prompt in
			if let message = prompt.message { Text(message) }
		}
		.sheet(item: $_model.route, onDismiss: { Task { await _model.reload() } }) { route in
			switch route.kind {
			case .plist: FilePlistEditorView(url: route.url)
			case .text: FileTextEditorView(url: route.url)
			case .hex: FileHexEditorView(url: route.url)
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
		.wasmPullRefresh(model: _pullRefresh, space: "wasmFilesScroll") { await _model.reload() }
	}

	@ViewBuilder
	var _empty: some View {
		if _entries.isEmpty {
			if _model.entries == nil {
				NBSkeletonList()
			} else {
				NBContentUnavailable(
					_query.isEmpty ? String.localized("Empty Folder") : String.localized("No Results"),
					systemImage: "folder",
					description: _query.isEmpty ? String.localized("Import a file or unpack an IPA to get started.") : ""
				)
			}
		}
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
						.font(.wasm(.caption).monospacedDigit())
						.foregroundStyle(.secondary)
				} else {
					ProgressView().controlSize(.large)
				}
				Text(busy.message)
					.font(.wasm(.subheadline).weight(.semibold))
			}
			.frame(minWidth: 140)
			.padding(24)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
			.transition(.scale(scale: 0.9).combined(with: .opacity))
		}
	}

	func _label(_ entry: StorageEntry) -> some View {
		HStack(spacing: 12) {
			FileThumbnail(entry: entry)
			StorageEntryLabel(entry: entry)
		}
		.contentShape(Rectangle())
	}

	@ViewBuilder
	func _row(_ entry: StorageEntry) -> some View {
		_item(entry) {
			HStack(spacing: 12) {
				if _isEditing { _checkmark(entry) }
				_label(entry)
			}
		}
		.swipeActions(edge: .trailing) {
			if !_isEditing {
				if !entry.isProtected {
					Button(String.localized("Delete"), systemImage: "trash", role: Confirmation.deleteFiles.swipeRole()) { _model.delete([entry]) }
						.tint(.red)
				}
				Button(String.localized("Share"), systemImage: "square.and.arrow.up") { _model.share([entry]) }
					.tint(.accentColor)
			}
		}
	}

	func _gridCell(_ entry: StorageEntry) -> some View {
		_item(entry) {
			VStack(spacing: 6) {
				FileThumbnail(entry: entry, size: 54)
					.frame(height: 60)
					.overlay(alignment: .topTrailing) {
						if _isEditing {
							_checkmark(entry)
								.background(Circle().fill(Color(.systemBackground)))
								.offset(x: 8, y: -4)
						}
					}
				Text(entry.name)
					.font(.wasm(.caption).weight(.medium))
					.lineLimit(2)
					.multilineTextAlignment(.center)
				Text(verbatim: entry.version ?? (entry.isDirectory ? String.localized("%lld items", arguments: entry.childCount) : (entry.isMeasured ? entry.size.formattedFileSize : "")))
					.font(.wasm(.caption2))
					.foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, alignment: .top)
			.padding(.vertical, 10)
			.padding(.horizontal, 4)
			.background(
				RoundedRectangle(cornerRadius: 16, style: .continuous)
					.fill(_selection.contains(entry.id) ? Color.accentColor.opacity(0.14) : Color.clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		}
	}

	@ViewBuilder
	func _item<Label: View>(_ entry: StorageEntry, @ViewBuilder label: () -> Label) -> some View {
		if _isEditing {
			Button {
				_selection.formSymmetricDifference([entry.id])
			} label: {
				label()
			}
			.buttonStyle(.plain)
		} else {
			Group {
				if entry.isDirectory {
					NavigationLink(destination: FilesView(directory: entry.url, name: entry.name)) { label() }
				} else if let open = _model.defaultAction(for: entry) {
					Button(action: open) { label() }
				} else {
					Menu {
						FileActions(entry: entry, model: _model)
					} label: {
						label()
					}
				}
			}
			.buttonStyle(.plain)
			.contextMenu { FileActions(entry: entry, model: _model) }
		}
	}

	func _checkmark(_ entry: StorageEntry) -> some View {
		let isSelected = _selection.contains(entry.id)
		return Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
			.font(.wasm(.title3))
			.foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
	}

	@ViewBuilder
	var _summary: some View {
		if !_all.isEmpty {
			Text(verbatim: _all.allSatisfy(\.isMeasured)
				? String.localized("%lld items · %@", arguments: _all.count, _all.reduce(0) { $0 + $1.size }.formattedFileSize)
				: String.localized("%lld items", arguments: _all.count))
		}
	}

	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		if _isEditing {
			ToolbarItem(placement: .topBarLeading) {
				let all = Set(_entries.map(\.id))
				Button(_selection == all ? String.localized("Deselect All") : String.localized("Select All")) {
					_selection = _selection == all ? [] : all
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button(String.localized("Done"), action: _endEditing)
					.fontWeight(.semibold)
			}
		} else {
			ToolbarItem(placement: .topBarLeading) {
				Button(String.localized("Select")) { _isEditing = true }
					.disabled(_all.isEmpty)
			}
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Picker(String.localized("View"), selection: $_isGrid.animation()) {
						Label(String.localized("List"), systemImage: "list.bullet").tag(false)
						Label(String.localized("Grid"), systemImage: "square.grid.2x2").tag(true)
					}
					.pickerStyle(.inline)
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
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button(String.localized("Import from Files"), systemImage: "square.and.arrow.down") { _model.importFiles() }
					Button(String.localized("New Folder"), systemImage: "folder.badge.plus") { _model.newFolder() }
					Button(String.localized("New Text File"), systemImage: "doc.badge.plus") { _model.newTextFile() }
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
