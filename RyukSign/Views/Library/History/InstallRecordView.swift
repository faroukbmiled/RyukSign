//
//  InstallRecordView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct InstallRecordView: View {
	@Environment(\.dismiss) private var _dismiss
	let record: InstallRecord
	var onReveal: (String) -> Void

	private var _isInLibrary: Bool {
		Storage.shared.app(withUuid: record.id) != nil
	}

	var body: some View {
		List {
			Section {
				_header
					.listRowBackground(Color.clear)
					.listRowInsets(EdgeInsets())
			}

			if record.downloadURL != nil || _isInLibrary {
				Section { _actions }
			}

			NBSection(String.localized("Details")) {
				_cell(String.localized("Status"), record.event.title)
				_cell(String.localized("Date"), record.date.formatted(date: .abbreviated, time: .shortened))
				_cell(String.localized("Version"), record.version)
				_cell(String.localized("Identifier"), record.identifier)
				if record.originalIdentifier != record.identifier {
					_cell(String.localized("Original Identifier"), record.originalIdentifier)
				}
				_cell(String.localized("Certificate"), record.certificate)
			}

			if record.sourceName != nil || record.downloadURL != nil {
				NBSection(String.localized("Source")) {
					_cell(String.localized("Name"), record.sourceName)
					_cell(String.localized("URL"), record.sourceURL?.absoluteString)
					_cell(String.localized("Download URL"), record.downloadURL?.absoluteString)
				}
			}

			Section {
				Button(role: .destructive) {
					InstallHistory.shared.remove([record.id])
					_dismiss()
				} label: {
					Label(String.localized("Delete"), systemImage: "trash")
						.foregroundStyle(.red)
				}
			}
		}
		.listStyle(.insetGrouped)
		.navigationTitle(record.name)
		.navigationBarTitleDisplayMode(.inline)
	}

	private var _header: some View {
		VStack(spacing: 10) {
			InstallRecordIcon(record: record, size: 80)
			VStack(spacing: 3) {
				Text(record.name)
					.font(.wasm(.title3).weight(.semibold))
					.foregroundStyle(.primary)
				if !record.subtitle.isEmpty {
					Text(record.subtitle)
						.font(.wasm(.subheadline))
						.foregroundStyle(.secondary)
				}
			}
			.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
	}

	@ViewBuilder
	private var _actions: some View {
		if let url = record.downloadURL {
			Button(String.localized("Download Again"), systemImage: "arrow.down.circle") {
				InstallHistory.shared.redownload(record)
			}
			ShareLink(item: url) {
				Label(String.localized("Share"), systemImage: "square.and.arrow.up")
			}
		}
		if _isInLibrary {
			Button(String.localized("Show in Library"), systemImage: "square.grid.2x2") {
				onReveal(record.id)
			}
		}
	}

	@ViewBuilder
	private func _cell(_ title: String, _ value: String?) -> some View {
		if let value, !value.isEmpty {
			LabeledContent(title) {
				Text(value)
					.lineLimit(1)
					.truncationMode(.middle)
			}
			.copyableText(value)
		}
	}
}
