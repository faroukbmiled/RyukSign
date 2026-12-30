//
//  ConsoleProcessesView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct ConsoleProcessesView: View {
	@ObservedObject var console: DeviceConsole

	@State private var _counts: [String: Int] = [:]
	@State private var _query = ""

	private var _hidden: [String] {
		console.filter.hiddenProcesses.filter { $0.matches(search: _query) }.sorted()
	}

	private var _processes: [String] {
		Set(_counts.keys).union(console.filter.shownProcesses)
			.subtracting(console.filter.hiddenProcesses)
			.filter { $0.matches(search: _query) }
			.sorted { (_counts[$1] ?? 0, $0) < (_counts[$0] ?? 0, $1) }
	}

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Processes"), displayMode: .inline) {
			List {
				if !_hidden.isEmpty {
					NBSection(.localized("Hidden")) {
						ForEach(_hidden, id: \.self) { name in
							Button {
								console.filter.hiddenProcesses.remove(name)
							} label: {
								_row(name, systemImage: "eye.slash")
							}
						}
					}
				}
				Section {
					ForEach(_processes, id: \.self) { name in
						Button {
							console.filter.shownProcesses.formSymmetricDifference([name])
						} label: {
							_row(name, systemImage: console.filter.shownProcesses.contains(name) ? "checkmark" : nil)
						}
						.swipeActions {
							Button(.localized("Hide"), systemImage: "eye.slash") { console.filter.hide(name) }
								.tint(.gray)
						}
					}
				} footer: {
					Text(.localized("Pick the ones to show, or none for all. Swipe to hide one."))
				}
			}
			.noResults(!_query.isEmpty && _hidden.isEmpty && _processes.isEmpty)
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
			.refreshable { _counts = console.processes }
			.onAppear { _counts = console.processes }
			.toolbar { NBToolbarButton(role: .close) }
		}
		.presentationDetents([.medium, .large])
	}

	private func _row(_ name: String, systemImage: String?) -> some View {
		HStack {
			Text(name).foregroundColor(.primary)
			Spacer()
			if let count = _counts[name] {
				Text(count, format: .number)
					.font(.footnote.monospacedDigit())
					.foregroundColor(.secondary)
			}
			if let systemImage { Image(systemName: systemImage) }
		}
	}
}
