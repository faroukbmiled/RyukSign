//
//  FileItemViews.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct FileRow: View {
	let entry: StorageEntry
	let model: FilesModel
	let isEditing: Bool
	let isSelected: Bool
	let isRevealed: Bool
	let onSelect: () -> Void

	var body: some View {
		// A single container, or List builds every row to count its cells
		VStack(spacing: 0) {
			FileItem(entry: entry, model: model, isEditing: isEditing, onSelect: onSelect) {
				HStack(spacing: 12) {
					if isEditing { FileCheckmark(isSelected: isSelected) }
					FileThumbnail(entry: entry)
					StorageEntryLabel(entry: entry)
				}
				.contentShape(Rectangle())
			}
		}
		.listRowBackground(isRevealed ? Color(.secondarySystemGroupedBackground).overlay(Color.accentColor.opacity(0.3)) : nil)
		.swipeActions(edge: .trailing) {
			if !isEditing {
				if !entry.isProtected {
					Button(.localized("Delete"), systemImage: "trash", role: Confirmation.deleteFiles.swipeRole()) { model.delete([entry]) }
						.tint(.red)
				}
				Button(.localized("Share"), systemImage: "square.and.arrow.up") { model.share([entry]) }
					.tint(.accentColor)
			}
		}
	}
}

struct FileGridCell: View {
	let entry: StorageEntry
	let model: FilesModel
	let isEditing: Bool
	let isSelected: Bool
	let isRevealed: Bool
	let onSelect: () -> Void

	private var _detail: String {
		if let text = entry.location ?? entry.version { return text }
		if entry.isDirectory { return .localized("%lld items", arguments: entry.childCount) }
		return entry.isMeasured ? entry.size.formattedFileSize : ""
	}

	var body: some View {
		FileItem(entry: entry, model: model, isEditing: isEditing, onSelect: onSelect) {
			VStack(spacing: 6) {
				FileThumbnail(entry: entry, size: 54)
					.frame(height: 60)
					.overlay(alignment: .topTrailing) {
						if isEditing {
							FileCheckmark(isSelected: isSelected)
								.background(Circle().fill(Color(.systemBackground)))
								.offset(x: 8, y: -4)
						}
					}
				Text(entry.name)
					.font(.caption.weight(.medium))
					.lineLimit(2)
					.multilineTextAlignment(.center)
				Text(_detail)
					.font(.caption2)
					.foregroundStyle(.secondary)
					.lineLimit(2)
					.truncationMode(.middle)
					.multilineTextAlignment(.center)
			}
			.frame(maxWidth: .infinity, alignment: .top)
			.padding(.vertical, 10)
			.padding(.horizontal, 4)
			.background(
				RoundedRectangle(cornerRadius: 16, style: .continuous)
					.fill(isSelected || isRevealed ? Color.accentColor.opacity(0.14) : Color.clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		}
	}
}

private struct FileItem<Label: View>: View {
	let entry: StorageEntry
	let model: FilesModel
	let isEditing: Bool
	let onSelect: () -> Void
	@ViewBuilder let label: Label

	var body: some View {
		if isEditing {
			Button(action: onSelect) { label }
				.buttonStyle(.plain)
		} else {
			Group {
				if entry.isDirectory {
					NavigationLink(destination: FilesView(directory: entry.url, name: entry.name)) { label }
				} else if let open = model.defaultAction(for: entry) {
					Button(action: open) { label }
				} else {
					Menu {
						FileActions(entry: entry, model: model)
					} label: {
						label
					}
				}
			}
			.buttonStyle(.plain)
			.contextMenu { FileActions(entry: entry, model: model) }
		}
	}
}

private struct FileCheckmark: View {
	let isSelected: Bool

	var body: some View {
		Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
			.font(.title3)
			.foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
	}
}
