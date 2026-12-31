//
//  LogsHistoryView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

// MARK: - View
struct LogsHistoryView: View {
	@State private var _entries: [LogEntry] = []
	@State private var _search = ""
	@State private var _loadGeneration = 0

	private var _shown: [LogEntry] { LogParser.filter(_entries, matching: _search) }

	// MARK: Body
	var body: some View {
		let shown = _shown
		LogConsoleView(entries: shown, showCategory: true, onRefresh: _load)
			.background(Color(uiColor: LogConsoleView.consoleBackgroundColor))
			.ignoresSafeArea(edges: .bottom)
			.overlay {
				if shown.isEmpty {
					Text(verbatim: _entries.isEmpty ? String.localized("No logs yet") : String.localized("No Results"))
						.font(.wasm(.footnote))
						.foregroundStyle(.white.opacity(0.35))
				}
			}
			.searchable(text: $_search, placement: .navigationBarDrawer(displayMode: .always))
			.toolbar {
				NBToolbarMenu(systemImage: "ellipsis", style: .icon, placement: .topBarTrailing) {
					Button(String.localized("Share"), systemImage: "square.and.arrow.up") {
						if let url = FileLogger.exportSnapshotURL() { UIActivityViewController.show(activityItems: [url]) }
					}
					.disabled(_entries.isEmpty)
					Button(String.localized("Refresh"), systemImage: "arrow.clockwise") { _load() }
					Divider()
					Button(String.localized("Clear"), systemImage: "trash", role: .destructive) {
						Confirmation.clearHistory.ask(String.localized("Activity Logs"), button: .localized("Clear")) {
							_loadGeneration += 1
							_entries = []
							FileLogger.clear { _load() }
						}
					}
				}
			}
			.onAppear(perform: _load)
			.onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in _load() }
			.toolbarBackground(Color(uiColor: LogConsoleView.consoleBackgroundColor), for: .navigationBar)
			.toolbarBackground(.visible, for: .navigationBar)
			.toolbarColorScheme(.dark, for: .navigationBar)
			.navigationTitle(String.localized("Activity Logs"))
			.navigationBarTitleDisplayMode(.inline)
	}

	private func _load() {
		_loadGeneration += 1
		let generation = _loadGeneration
		DispatchQueue.global(qos: .userInitiated).async {
			let entries = LogParser.parseFile(FileLogger.readAll(), limit: 2000)
			DispatchQueue.main.async {
				guard generation == _loadGeneration else { return }
				// Every parse mints fresh entry IDs, so assigning
				// an unchanged history rebuilt every row (and
				// reset scroll) on each 3s refresh tick.
				let unchanged = entries.count == _entries.count
					&& zip(entries, _entries).allSatisfy {
						$0.date == $1.date && $0.category == $1.category
							&& $0.message == $1.message && $0.kind == $1.kind
					}
				if !unchanged { _entries = entries }
			}
		}
	}
}
