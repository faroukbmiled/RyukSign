//
//  ConsoleEntryView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import IDeviceSwift

struct ConsoleEntryView: View {
	@Environment(\.dismiss) private var _dismiss

	let entry: DeviceLogEntry
	@Binding var filter: ConsoleFilter

	private var _details: [(title: String, value: String)] {
		[
			(.localized("Time"), entry.date.formatted(date: .abbreviated, time: .standard)),
			(.localized("Level"), entry.level.title),
			(.localized("Process"), "\(entry.process) (\(entry.pid))"),
			(.localized("Library"), entry.library),
			(.localized("Subsystem"), entry.subsystem),
			(.localized("Category"), entry.category)
		].filter { !$0.1.isEmpty }
	}

	// MARK: Body
	var body: some View {
		NBNavigationView(entry.process, displayMode: .inline) {
			List {
				Section {
					Text(entry.message)
						.font(.footnote.monospaced())
						.textSelection(.enabled)
				}
				Section {
					ForEach(_details, id: \.title) { detail in
						LabeledContent(detail.title) {
							Text(detail.value).textSelection(.enabled)
						}
					}
				}
				Section {
					RowButton(.localized("Copy"), systemImage: "doc.on.doc") {
						UIPasteboard.general.string = entry.exportText
						Toast.success(.localized("Copied"))
					}
					RowButton(.localized("Show Only %@", arguments: entry.process), systemImage: "line.3.horizontal.decrease") {
						filter.showOnly(entry.process)
						_dismiss()
					}
					RowButton(.localized("Hide %@", arguments: entry.process), systemImage: "eye.slash") {
						filter.hide(entry.process)
						_dismiss()
					}
				}
			}
			.toolbar { NBToolbarButton(role: .close) }
		}
		.presentationDetents([.medium, .large])
	}
}
