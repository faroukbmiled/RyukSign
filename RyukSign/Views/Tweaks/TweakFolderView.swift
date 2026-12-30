//
//  TweakFolderView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import UIKit
import NimbleViews
import NimbleExtensions

struct TweakFolderView: View {
	@Environment(\.dismiss) private var dismiss
	@ObservedObject var manager = TweakManager.shared

	let folderId: UUID

	@State private var _query = ""
	@AppStorage("Feather.tweakSort") private var _sortRaw = ItemSortOption.dateNewest.rawValue
	@State private var _isEditing = false
	@State private var _selection: Set<UUID> = []
	@State private var _sheet: Sheet?
	@State private var _isRenaming = false
	@State private var _renameText = ""
	@State private var _pullRefresh = HomePullRefreshModel()

	private func _show(_ sheet: Sheet) { Presentation.afterDismiss { _sheet = sheet } }

	enum Sheet: Identifiable {
		case move(Set<UUID>)
		var id: String { "move" }
	}

	private var _sort: ItemSortOption { ItemSortOption(rawValue: _sortRaw) ?? .dateNewest }
	private var _folderName: String { manager.folder(folderId)?.name ?? String.localized("Folder") }
	private var _navTitle: String {
		_isEditing ? String.localized("%lld Selected", arguments: _selection.count) : _folderName
	}

	private func _matches(_ tweak: ManagedTweak) -> Bool {
		let q = _query.trimmingCharacters(in: .whitespaces)
		guard !q.isEmpty else { return true }
		return tweak.name.localizedCaseInsensitiveContains(q)
			|| (tweak.notes ?? "").localizedCaseInsensitiveContains(q)
			|| tweak.autoInjectBundleIds.contains { $0.localizedCaseInsensitiveContains(q) }
	}

	private var _tweaks: [ManagedTweak] {
		manager.tweaks(inFolder: folderId).filter(_matches).sorted(by: _sort.comparator())
	}
	private var _allIds: Set<UUID> { Set(manager.tweaks(inFolder: folderId).map { $0.id }) }

	var body: some View {
		Group {
			if manager.folder(folderId) == nil {
				Color.clear.onAppear { dismiss() }	// folder deleted while open
			} else if manager.tweakCount(inFolder: folderId) == 0 {
				NBContentUnavailable(
					String.localized("Empty Folder"),
					systemImage: "folder",
					description: .localized("Move tweaks here from the library, or with “Move to Folder”.")
				)
			} else {
				TweakList {
					WasmPullMarker(model: _pullRefresh, space: "wasmTweakFolderScroll")
					NBSection(String.localized("Tweaks"), secondary: "\(_tweaks.count)") {
						ForEach(_tweaks) { _row($0) }
						if _tweaks.isEmpty {
							Text(verbatim: .localized("No matches."))
								.font(.wasm(.footnote))
								.foregroundColor(.disabled())
						}
					}
				}
				.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(verbatim: .localized("Search tweaks")))
				.wasmPullRefresh(model: _pullRefresh, space: "wasmTweakFolderScroll") { manager.reload() }
			}
		}
		.navigationTitle(_navTitle)
		.toolbar { _toolbar }
		.selectionActionBar(isActive: _isEditing, actions: _selectionActions)
		.sheet(item: $_sheet) { sheet in _sheetView(sheet) }
		.alert(String.localized("Rename Folder"), isPresented: $_isRenaming) {
			TextField(String.localized("Folder Name"), text: $_renameText)
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(String.localized("Save")) { manager.renameFolder(folderId, to: _renameText) }
		}
		.animation(.smooth, value: manager.tweaks)
		.animation(.smooth, value: _isEditing)
		.animation(.smooth, value: _selection)
	}

	// MARK: Toolbar

	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		if _isEditing {
			ToolbarItem(placement: .topBarLeading) {
				Button(_selection == _allIds ? String.localized("Deselect All") : String.localized("Select All")) {
					_selection = (_selection == _allIds) ? [] : _allIds
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button(String.localized("Done")) { _isEditing = false; _selection.removeAll() }
					.fontWeight(.semibold)
			}
		} else {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					if manager.tweakCount(inFolder: folderId) > 0 {
						Button(String.localized("Select")) { _isEditing = true }
					}
					Picker(String.localized("Sort By"), selection: $_sortRaw) {
						ForEach(ItemSortOption.allCases) { option in
							Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
						}
					}
					Divider()
					Button { _shareFolder() } label: { Label(String.localized("Share Folder"), systemImage: "square.and.arrow.up") }
					Button { _saveFolder() } label: { Label(String.localized("Save Folder to Files"), systemImage: "arrow.down.doc") }
					Button {
						_renameText = _folderName
						Presentation.afterDismiss { _isRenaming = true }
					} label: { Label(String.localized("Rename Folder"), systemImage: "pencil") }
					Button(role: .destructive) {
						if let folder = manager.folder(folderId) { Confirmation.delete(folder) { dismiss() } }
					} label: { Label(String.localized("Delete Folder"), systemImage: "trash") }
				} label: {
					Image(systemName: "ellipsis")
						.accessibilityLabel(String.localized("More"))
				}
			}
		}
	}

	// MARK: Rows

	@ViewBuilder
	private func _row(_ tweak: ManagedTweak) -> some View {
		if _isEditing {
			Button {
				if _selection.contains(tweak.id) { _selection.remove(tweak.id) }
				else { _selection.insert(tweak.id) }
			} label: {
				HStack(spacing: 12) {
					Image(systemName: _selection.contains(tweak.id) ? "checkmark.circle.fill" : "circle")
						.foregroundStyle(_selection.contains(tweak.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
					TweakRowLabel(tweak: tweak)
				}
			}
		} else {
			TweakLibraryRow(
				tweak: tweak,
				onShare: { _share(tweak) },
				onExport: { _exportToFiles(tweak) },
				onMove: { _show(.move([tweak.id])) },
				onDelete: { Confirmation.delete([tweak.id]) }
			)
		}
	}

	// MARK: Sheets

	@ViewBuilder
	private func _sheetView(_ sheet: Sheet) -> some View {
		switch sheet {
		case .move(let ids):
			TweakFolderPickerView(currentFolderId: folderId) { target in
				manager.moveTweaks(ids, toFolder: target)
				_isEditing = false
				_selection.removeAll()
			}
		}
	}

	// MARK: Selection actions

	private var _selectionActions: [SelectionBarAction] {
		[
			SelectionBarAction(title: .localized("Move"), systemImage: "folder", enabled: !_selection.isEmpty) {
				_show(.move(_selection))
			},
			SelectionBarAction(title: .localized("Share"), systemImage: "square.and.arrow.up", enabled: !_selection.isEmpty) {
				let urls = manager.exportableURLs(forTweakIds: _selection)
				if urls.isEmpty { Toast.error(String.localized("Couldn't prepare the files"), duration: .long) }
				else { UIActivityViewController.show(activityItems: urls) }
			},
			SelectionBarAction(title: .localized("Save"), systemImage: "arrow.down.doc", enabled: !_selection.isEmpty) {
				let urls = manager.exportableURLs(forTweakIds: _selection)
				if urls.isEmpty { Toast.error(String.localized("Couldn't prepare the files"), duration: .long) }
				else { DocumentPicker.export(urls) }
			},
			SelectionBarAction(title: .localized("Delete"), systemImage: "trash", role: .destructive, enabled: !_selection.isEmpty) {
				Confirmation.delete(_selection, isBulk: true) {
					_selection.removeAll()
					_isEditing = false
				}
			}
		]
	}

	// MARK: Export helpers

	private func _exportable(_ tweak: ManagedTweak) -> URL? {
		guard let version = tweak.activeVersion,
			  let url = manager.exportableURL(for: tweak, version: version) else {
			Toast.error(String.localized("Couldn't prepare the file"), duration: .long)
			return nil
		}
		return url
	}

	private func _share(_ tweak: ManagedTweak) {
		guard let url = _exportable(tweak) else { return }
		UIActivityViewController.show(activityItems: [url])
	}

	private func _exportToFiles(_ tweak: ManagedTweak) {
		guard let url = _exportable(tweak) else { return }
		DocumentPicker.export([url])
	}

	private func _shareFolder() {
		guard let url = manager.exportFolder(folderId) else {
			Toast.error(String.localized("This folder is empty"), duration: .long); return
		}
		UIActivityViewController.show(activityItems: [url])
	}

	private func _saveFolder() {
		guard let url = manager.exportFolder(folderId) else {
			Toast.error(String.localized("This folder is empty"), duration: .long); return
		}
		DocumentPicker.export([url])
	}
}
