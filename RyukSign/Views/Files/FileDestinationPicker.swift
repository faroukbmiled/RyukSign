//
//  FileDestinationPicker.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct FileTransfer: Identifiable {
	let id = UUID()
	let urls: [URL]
	let copying: Bool
}

struct FileDestinationPicker: View {
	@Environment(\.dismiss) private var _dismiss

	let transfer: FileTransfer
	let onPick: (URL) -> Void

	var body: some View {
		NavigationStack {
			_Folder(url: URL.documentsDirectory, title: .localized("Files"), transfer: transfer, onCancel: { _dismiss() }) { url in
				_dismiss()
				onPick(url)
			}
		}
	}
}

private struct _Folder: View {
	let url: URL
	let title: String
	let transfer: FileTransfer
	let onCancel: () -> Void
	let onPick: (URL) -> Void

	@State private var _folders: [URL] = []

	var body: some View {
		List(_folders, id: \.self) { folder in
			NavigationLink {
				_Folder(url: folder, title: folder.lastPathComponent, transfer: transfer, onCancel: onCancel, onPick: onPick)
			} label: {
				Label(folder.lastPathComponent, systemImage: folder.pathExtension == "app" ? "app.badge" : "folder.fill")
			}
			.disabled(transfer.urls.contains { $0.standardizedFileURL.path == folder.standardizedFileURL.path })
		}
		.overlay {
			if _folders.isEmpty {
				Text(verbatim: .localized("No Folders"))
					.foregroundStyle(.secondary)
			}
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .cancellationAction) { Button(String.localized("Cancel"), action: onCancel) }
			ToolbarItem(placement: .bottomBar) {
				Button(transfer.copying ? String.localized("Copy Here") : String.localized("Move Here")) {
					onPick(url)
				}
				.fontWeight(.semibold)
				.disabled(!StorageManager.canHoldFiles(url))
			}
		}
		.task {
			let url = url
			_folders = await Task.detached {
				let keys: [URLResourceKey] = [.isDirectoryKey]
				let contents = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
				return contents
					.filter { (try? $0.resourceValues(forKeys: Set(keys)).isDirectory) == true }
					.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
			}.value
		}
	}
}
