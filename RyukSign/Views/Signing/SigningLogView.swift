//
//  SigningLogView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningLogView: View {
	@ObservedObject private var _log = SigningLog.shared

	// MARK: Body
	var body: some View {
		NBNavigationView(String.localized("Signing Logs"), displayMode: .inline) {
			LogConsoleView(entries: _log.lines, showCategory: true, style: .transparent)
				.background(Color(uiColor: .systemBackground))
				.overlay {
					if _log.lines.isEmpty {
						Text(verbatim: .localized("No logs yet"))
							.font(.wasm(.footnote))
							.foregroundStyle(.secondary)
					}
				}
				.toolbar {
					NBToolbarButton(role: .close)
					NBToolbarButton(
						String.localized("Copy"),
						style: .text,
						placement: .topBarLeading,
						isDisabled: _log.lines.isEmpty
					) {
						UIPasteboard.general.string = _log.exportText()
						Toast.success(String.localized("Copied"))
					}
				}
		}
	}
}
