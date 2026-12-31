//
//  InstallHistoryView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NimbleExtensions

struct InstallHistoryView: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _history = InstallHistory.shared
	@State private var _search = ""
	@State private var _scope: Scope = .all
	@State private var _pullRefresh = HomePullRefreshModel()

	private var _filtered: [InstallRecord] {
		_history.records.filter { record in
			guard _scope.event.map({ $0 == record.event }) ?? true else { return false }
			guard !_search.isEmpty else { return true }
			return [record.name, record.identifier, record.sourceName]
				.compactMap { $0 }
				.contains { $0.localizedCaseInsensitiveContains(_search) }
		}
	}

	private var _days: [(day: Date, records: [InstallRecord])] {
		Dictionary(grouping: _filtered) { Calendar.current.startOfDay(for: $0.date) }
			.sorted { $0.key > $1.key }
			.map { ($0.key, $0.value) }
	}

	var body: some View {
		List {
			WasmPullMarker(model: _pullRefresh, space: "wasmInstallHistoryScroll")
			ForEach(_days, id: \.day) { day in
				Section(Self._dayFormatter.string(from: day.day)) {
					ForEach(day.records) { record in
						NavigationLink {
							InstallRecordView(record: record, onReveal: _reveal)
						} label: {
							InstallRecordRow(record: record)
						}
						.contextMenu { _actions(for: record) }
						.swipeActions {
							Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
								_history.remove([record.id])
							}
						}
					}
				}
			}
		}
		.listStyle(.insetGrouped)
		.wasmPullRefresh(model: _pullRefresh, space: "wasmInstallHistoryScroll") { _history.reload() }
		.navigationTitle(String.localized("History"))
		.searchable(text: $_search)
		.compatSearchScopes($_scope) {
			ForEach(Scope.allCases, id: \.self) { Text($0.title).tag($0) }
		}
		.overlay {
			if _filtered.isEmpty {
				if _search.isEmpty && _scope == .all {
					NBContentUnavailable(
						String.localized("No History"),
						systemImage: "clock",
						description: .localized("Apps you sign or install show up here.")
					)
				} else {
					NBContentUnavailable(String.localized("No Results"), systemImage: "magnifyingglass", description: "")
				}
			}
		}
		.toolbar {
			if !_history.records.isEmpty {
				NBToolbarMenu(systemImage: "ellipsis", style: .icon, placement: .topBarTrailing) {
					Button(String.localized("Clear History"), systemImage: "trash", role: .destructive) {
						Confirmation.clearHistory.ask(String.localized("Clear History"), button: .localized("Clear")) {
							_history.clear()
						}
					}
				}
			}
		}
	}

	@ViewBuilder
	private func _actions(for record: InstallRecord) -> some View {
		if let url = record.downloadURL {
			Button(String.localized("Download Again"), systemImage: "arrow.down.circle") {
				_history.redownload(record)
			}
			Button(String.localized("Copy Download URL"), systemImage: "link") {
				UIPasteboard.general.string = url.absoluteString
			}
		}
		Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
			_history.remove([record.id])
		}
	}

	private func _reveal(_ uuid: String) {
		_dismiss()
		TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: uuid)
	}

	private static let _dayFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.timeStyle = .none
		formatter.doesRelativeDateFormatting = true
		return formatter
	}()

	enum Scope: CaseIterable {
		case all, installed, signed

		var event: InstallRecord.Event? {
			switch self {
			case .all: nil
			case .installed: .installed
			case .signed: .signed
			}
		}

		var title: String {
			switch self {
			case .all: .localized("All")
			case .installed: .localized("Installed")
			case .signed: .localized("Signed")
			}
		}
	}
}

// MARK: - Row

struct InstallRecordRow: View {
	let record: InstallRecord

	var body: some View {
		HStack(spacing: 12) {
			InstallRecordIcon(record: record, size: 46)

			VStack(alignment: .leading, spacing: 3) {
				Text(record.name)
					.font(.wasm(.body).weight(.semibold))
					.lineLimit(1)
				Text(record.subtitle)
					.font(.wasm(.footnote))
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}

			Spacer(minLength: 8)

			VStack(alignment: .trailing, spacing: 5) {
				Text(record.date.formatted(date: .omitted, time: .shortened))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
					.monospacedDigit()
				Image(systemName: record.event.systemImage)
					.font(.wasm(.caption).weight(.semibold))
					.foregroundStyle(record.event.tint)
					.accessibilityLabel(record.event.title)
			}
		}
		.padding(.vertical, 2)
	}
}

struct InstallRecordIcon: View {
	@ObservedObject private var _history = InstallHistory.shared
	let record: InstallRecord
	let size: CGFloat

	var body: some View {
		let image = LocalImageCache.image(atPath: _history.iconURL(for: record).path)
		Group {
			if let image {
				Image(uiImage: image).appIconStyle(size: size)
			} else {
				Image("App_Unknown").appIconStyle(size: size)
			}
		}
	}
}

extension InstallRecord {
	var subtitle: String {
		[version, sourceName ?? downloadURL?.host].compactMap { $0 }.joined(separator: " · ")
	}
}

extension InstallRecord.Event {
	var title: String {
		switch self {
		case .signed: .localized("Signed")
		case .installed: .localized("Installed")
		}
	}

	var systemImage: String {
		switch self {
		case .signed: "signature"
		case .installed: "checkmark.circle.fill"
		}
	}

	var tint: Color {
		switch self {
		case .signed: .secondary
		case .installed: .green
		}
	}
}
