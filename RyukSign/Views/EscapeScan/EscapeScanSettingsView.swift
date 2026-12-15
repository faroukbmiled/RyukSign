//
//  EscapeScanSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct EscapeScanSettingsView: View {
	@AppStorage(EscapeScanSettings.scopeKey) private var _scope: EscapeScanner.Scope = .all
	@AppStorage(EscapeScanSettings.rawSyscallsKey) private var _rawSyscalls = true
	@AppStorage(EscapeScanSettings.actionKey) private var _action: EscapeScanSettings.Action = .ask
	@ObservedObject private var _allowList = EscapeAllowList.shared

	var body: some View {
		NBList(.localized("Escape Scan")) {
			NBSection(.localized("Scan")) {
				SigningOptionsView.picker(
					.localized("Binaries"),
					systemImage: "square.stack.3d.up",
					selection: $_scope,
					values: EscapeScanner.Scope.allCases
				)

				Toggle(isOn: $_rawSyscalls) {
					Label(.localized("Raw Syscalls"), systemImage: "cpu")
				}
				.settingsAnchor(.localized("Raw Syscalls"))
			} footer: {
				Text(.localized("Raw syscalls can bypass the guard, but anti-debugging code uses them too."))
			}

			NBSection(.localized("Before Signing")) {
				SigningOptionsView.picker(
					.localized("When Found"),
					systemImage: "exclamationmark.shield",
					selection: $_action,
					values: EscapeScanSettings.Action.allCases
				)
			} footer: {
				Text(.localized("Batches and auto sign hold flagged apps for review instead of asking. Turn on Scan Before Signing in Signing Options."))
			}

			NBSection(.localized("Allowed"), secondary: "\(_allowList.entries.count)") {
				ForEach(_allowList.entries) { entry in
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
						Text(verbatim: String(entry.id.prefix(16)))
							.font(.caption.monospaced())
							.foregroundStyle(.secondary)
					}
				}
				.onDelete(perform: _allowList.remove(atOffsets:))
			} footer: {
				Text(.localized("Matched by contents, so a fake with the same name is still scanned. RyukSign's guard and ElleKit are always allowed. Hold a binary in a scan to add it."))
			}
		}
	}
}
