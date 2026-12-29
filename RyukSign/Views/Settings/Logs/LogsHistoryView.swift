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
						UIActivityViewController.show(activityItems: [FileLogger.logFileURL])
					}
					.disabled(_entries.isEmpty)
					Button(String.localized("Refresh"), systemImage: "arrow.clockwise") { _load() }
					Divider()
					Button(String.localized("Clear"), systemImage: "trash", role: .destructive) {
						Confirmation.clearHistory.ask(String.localized("Activity Logs"), button: .localized("Clear")) {
							FileLogger.clear()
							_entries = []
						}
					}
				}
			}
			.onAppear(perform: _load)
			.toolbarBackground(Color(uiColor: LogConsoleView.consoleBackgroundColor), for: .navigationBar)
			.toolbarBackground(.visible, for: .navigationBar)
			.toolbarColorScheme(.dark, for: .navigationBar)
			.navigationTitle(String.localized("Activity Logs"))
			.navigationBarTitleDisplayMode(.inline)
	}

	private func _load() {
		DispatchQueue.global(qos: .userInitiated).async {
			let entries = LogParser.parseFile(FileLogger.readAll(), limit: 2000)
			DispatchQueue.main.async { _entries = entries }
		}
	}
}
