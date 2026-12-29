//
//  FileHexEditorView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine
import NimbleViews

struct FileHexEditorView: View {
	@Environment(\.horizontalSizeClass) private var _sizeClass

	@StateObject private var _document: HexDocument
	@State private var _editingRow: Int?
	@State private var _editText = ""
	@State private var _isJumping = false
	@State private var _jumpText = ""
	@State private var _query = ""
	@State private var _searchMode = HexDocument.SearchMode.hex

	private var _width: Int { _sizeClass == .regular ? 16 : 8 }

	init(url: URL) {
		__document = StateObject(wrappedValue: HexDocument(url: url))
	}

	var body: some View {
		NavigationStack {
			Group {
				if let data = _document.data {
					HexRows(document: _document, count: data.count, width: _width, onEdit: _beginEdit)
						.safeAreaInset(edge: .bottom, spacing: 0) { _statusBar(data) }
				} else if let error = _document.error {
					NBContentUnavailable(String.localized("Can't Open"), systemImage: "exclamationmark.triangle", description: error)
				}
			}
			.navigationTitle(_document.url.lastPathComponent)
			.navigationBarTitleDisplayMode(.inline)
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(verbatim: _searchMode == .hex ? "CA FE BA BE" : String.localized("Text")))
			.searchScopes($_searchMode) {
				Text(verbatim: "Hex").tag(HexDocument.SearchMode.hex)
				Text(verbatim: .localized("Text")).tag(HexDocument.SearchMode.text)
			}
			.onSubmit(of: .search) { _find(forward: true) }
			.onChange(of: _query) { _ in _document.clearMatch() }
			.onChange(of: _searchMode) { _ in _document.clearMatch() }
			.toolbar { _toolbar }
			.alert(String.localized("Edit Bytes"), isPresented: Binding(get: { _editingRow != nil }, set: { if !$0 { _editingRow = nil } })) {
				TextField("00 11 22", text: $_editText)
					.textInputAutocapitalization(.characters)
					.autocorrectionDisabled()
				Button(String.localized("Cancel"), role: .cancel) {}
				Button(String.localized("Apply")) { _applyEdit() }
			} message: {
				Text(verbatim: _editingRow.map { HexRow.label($0 * _width) } ?? "")
			}
			.alert(String.localized("Go to Offset"), isPresented: $_isJumping) {
				TextField("0x1F40", text: $_jumpText)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button(String.localized("Cancel"), role: .cancel) {}
				Button(String.localized("Go")) { _jump() }
			}
		}
		.interactiveDismissDisabled(_document.isDirty)
		.task { _document.load() }
	}

	// MARK: Chrome

	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		ToolbarItem(placement: .cancellationAction) {
			EditorCancelButton(isDirty: _document.isDirty)
		}
		ToolbarItem(placement: .topBarTrailing) {
			Menu {
				Button(String.localized("Go to Offset"), systemImage: "arrow.down.to.line") {
					_jumpText = ""
					_isJumping = true
				}
				Button(String.localized("Revert Changes"), systemImage: "arrow.uturn.backward", role: .destructive) {
					_document.revert()
				}
				.disabled(!_document.isDirty)
			} label: {
				Image(systemName: "ellipsis")
					.accessibilityLabel(String.localized("Options"))
			}
			.disabled(_document.data == nil)
		}
		ToolbarItem(placement: .confirmationAction) {
			Button(String.localized("Save")) { _save() }
				.fontWeight(.semibold)
				.disabled(!_document.isDirty)
		}
	}

	private func _statusBar(_ data: Data) -> some View {
		VStack(spacing: 8) {
			if !_query.isEmpty {
				HStack(spacing: 12) {
					if _document.isSearching {
						ProgressView()
					} else {
						Text(verbatim: _document.match.map { .localized("Found at %@", arguments: HexRow.label($0.lowerBound)) } ?? String.localized("Press Search to find"))
							.foregroundStyle(.secondary)
					}
					Spacer()
					Button { _find(forward: false) } label: { Image(systemName: "chevron.up") }
					Button { _find(forward: true) } label: { Image(systemName: "chevron.down") }
				}
				.font(.wasm(.footnote))
			}
			if let row = _document.selection {
				HStack(alignment: .center, spacing: 12) {
					_inspector(at: row * _width)
					Button(String.localized("Edit")) { _beginEdit(row) }
						.buttonStyle(.wasmGlass(corner: 14))
				}
			}
			HStack {
				Text(Int64(data.count).formattedFileSize)
				Spacer()
				if _document.isDirty {
					Text(verbatim: .localized("%lld bytes changed", arguments: _document.edits.count))
						.foregroundStyle(.tint)
				}
			}
			.font(.wasm(.caption))
			.foregroundStyle(.secondary)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 10)
		.background(.bar)
	}

	private func _inspector(at offset: Int) -> some View {
		let bytes = _document.bytes(at: offset, count: 8)
		func value<T: FixedWidthInteger>(_: T.Type) -> String {
			guard bytes.count >= MemoryLayout<T>.size else { return "–" }
			let raw = bytes.prefix(MemoryLayout<T>.size).enumerated().reduce(T.zero) { $0 | T(truncatingIfNeeded: $1.element) << ($1.offset * 8) }
			return "\(raw)"
		}

		return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
			GridRow {
				_field("Int8", value(Int8.self))
				_field("UInt16", value(UInt16.self))
				_field("UInt32", value(UInt32.self))
			}
			GridRow {
				_field("Int16", value(Int16.self))
				_field("Int32", value(Int32.self))
				_field("UInt64", value(UInt64.self))
			}
		}
		.font(.system(.caption2, design: .monospaced))
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private func _field(_ title: String, _ value: String) -> some View {
		VStack(alignment: .leading, spacing: 1) {
			Text(verbatim: title).foregroundStyle(.secondary)
			Text(verbatim: value).lineLimit(1).minimumScaleFactor(0.6)
		}
	}

	// MARK: Actions

	private func _find(forward: Bool) {
		let needle = _searchMode == .text ? Data(_query.utf8) : HexDocument.bytes(fromHex: _query).map { Data($0) }
		guard let needle else {
			Toast.error(String.localized("Enter whole bytes, like CA FE."))
			return
		}
		_document.find(needle, forward: forward) { Toast.info(String.localized("No matches")) }
	}

	private func _beginEdit(_ row: Int) {
		_editText = _document.bytes(at: row * _width, count: _width).hexString
		_editingRow = row
	}

	private func _applyEdit() {
		guard let row = _editingRow else { return }
		_editingRow = nil

		let expected = _document.bytes(at: row * _width, count: _width).count
		guard let bytes = HexDocument.bytes(fromHex: _editText), bytes.count == expected else {
			Toast.error(String.localized("Enter exactly %lld bytes in hex.", arguments: expected))
			return
		}
		_document.write(bytes, at: row * _width)
	}

	private func _jump() {
		let text = _jumpText.trimmingCharacters(in: .whitespaces).lowercased()
		let digits = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
		guard let offset = Int(digits, radix: 16), (0..<(_document.data?.count ?? 0)).contains(offset) else {
			Toast.error(String.localized("That offset is outside the file."))
			return
		}
		_document.scrollTarget = offset
	}

	private func _save() {
		do {
			try _document.save()
			Toast.success(String.localized("Saved %@", arguments: _document.url.lastPathComponent))
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}

// MARK: - Rows

// List walks every row to diff or scroll, which hangs on files with millions of them
private struct HexRows: UIViewRepresentable {
	let document: HexDocument
	let count: Int
	let width: Int
	let onEdit: (Int) -> Void

	func makeUIView(context: Context) -> UITableView {
		let table = UITableView(frame: .zero, style: .plain)
		table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
		table.dataSource = context.coordinator
		table.rowHeight = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 21)
		table.estimatedRowHeight = 0
		table.separatorStyle = .none
		table.allowsSelection = false
		table.backgroundColor = .clear
		table.keyboardDismissMode = .onDrag
		context.coordinator.follow(table)
		return table
	}

	func updateUIView(_ table: UITableView, context: Context) {
		let old = context.coordinator.rows
		context.coordinator.rows = self
		if old.count != count || old.width != width { table.reloadData() }
	}

	func makeCoordinator() -> Coordinator { Coordinator(rows: self) }

	final class Coordinator: NSObject, UITableViewDataSource {
		var rows: HexRows
		private var _scroll: AnyCancellable?

		init(rows: HexRows) {
			self.rows = rows
		}

		func follow(_ table: UITableView) {
			_scroll = rows.document.$scrollTarget.compactMap { $0 }.sink { [weak self, weak table] offset in
				guard let self else { return }
				let row = offset / self.rows.width
				self.rows.document.selection = row
				// Selecting opens the inspector, so scroll once it has taken its space
				DispatchQueue.main.async {
					table?.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: false)
				}
			}
		}

		func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
			(rows.count + rows.width - 1) / rows.width
		}

		func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
			let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
			cell.backgroundColor = .clear
			cell.contentConfiguration = UIHostingConfiguration {
				HexRow(document: rows.document, row: indexPath.row, width: rows.width, onEdit: rows.onEdit)
			}
			.minSize(width: 0, height: 0)
			.margins(.all, 0)
			return cell
		}
	}
}

private struct HexRow: View {
	@ObservedObject var document: HexDocument
	let row: Int
	let width: Int
	let onEdit: (Int) -> Void

	private var _start: Int { row * width }

	static func label(_ offset: Int) -> String {
		String(format: "%08X", offset)
	}

	var body: some View {
		let bytes = document.bytes(at: _start, count: width)
		HStack(spacing: 10) {
			Text(verbatim: Self.label(_start))
				.foregroundStyle(.secondary)
			_hex(bytes)
				.frame(maxWidth: .infinity, alignment: .leading)
			Text(verbatim: String(bytes.map { (0x20..<0x7F).contains($0) ? Character(UnicodeScalar($0)) : "." }))
				.foregroundStyle(.secondary)
		}
		.font(.system(.caption, design: .monospaced))
		.lineLimit(1)
		.padding(.horizontal, 12)
		.frame(maxHeight: .infinity)
		.background(document.selection == row ? Color.accentColor.opacity(0.14) : Color.clear)
		.contentShape(Rectangle())
		.onTapGesture { document.selection = document.selection == row ? nil : row }
		.contextMenu {
			Button(String.localized("Edit Bytes"), systemImage: "pencil") { onEdit(row) }
			Button(String.localized("Copy Hex"), systemImage: "doc.on.doc") { UIPasteboard.general.string = bytes.hexString }
			Button(String.localized("Copy Offset"), systemImage: "number") { UIPasteboard.general.string = "0x" + Self.label(_start) }
		}
	}

	private func _hex(_ bytes: [UInt8]) -> Text {
		bytes.enumerated().reduce(Text(verbatim: "")) { text, item in
			let offset = _start + item.offset
			var byte = Text(verbatim: String(format: "%02X", item.element))
			if document.match?.contains(offset) == true {
				byte = byte.foregroundColor(.orange).bold()
			} else if document.edits[offset] != nil {
				byte = byte.foregroundColor(.accentColor).bold()
			}
			return text + (item.offset == 0 ? byte : Text(verbatim: " ") + byte)
		}
	}
}

private extension [UInt8] {
	var hexString: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
