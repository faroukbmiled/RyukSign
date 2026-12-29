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
	@ObservedObject private var _trustedApps = EscapeTrustedApps.shared

	var body: some View {
		NBList(String.localized("Escape Scan")) {
			NBSection(String.localized("Scan")) {
				SigningOptionsView.picker(
					String.localized("Binaries"),
					systemImage: "square.stack.3d.up",
					selection: $_scope,
					values: EscapeScanner.Scope.allCases
				)

				Toggle(isOn: $_rawSyscalls) {
					Label(String.localized("Raw Syscalls"), systemImage: "cpu")
				}
				.settingsAnchor(String.localized("Raw Syscalls"))
			} footer: {
				Text(verbatim: .localized("Raw syscalls can bypass the guard, but anti-debugging code uses them too."))
			}

			NBSection(String.localized("Before Signing")) {
				SigningOptionsView.picker(
					String.localized("When Found"),
					systemImage: "exclamationmark.shield",
					selection: $_action,
					values: EscapeScanSettings.Action.allCases
				)
			} footer: {
				Text(verbatim: .localized("Batches and auto sign hold flagged apps for review instead of asking. Turn on Scan Before Signing in Signing Options."))
			}

			NBSection(String.localized("Trusted Apps"), secondary: "\(_trustedApps.entries.count)") {
				HStack {
					Label(String.localized("Trust This App"), systemImage: "checkmark.shield.fill")
					Spacer()
					NewTag(setting: "escape.trustedApps")
				}
				if _trustedApps.entries.isEmpty {
					Text(verbatim: .localized("No trusted apps yet."))
						.foregroundStyle(.secondary)
				}
				ForEach(_trustedApps.entries) { entry in
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
						Text(verbatim: entry.bundleIdentifier)
							.font(.wasm(.caption).monospaced())
							.foregroundStyle(.secondary)
					}
				}
				.onDelete(perform: _trustedApps.remove(atOffsets:))
			} footer: {
				Text(verbatim: .localized("Trusted apps never show the escape scan warning when you sign or install them again. Swipe to remove one and it will be scanned and warned about again."))
			}

			NBSection(String.localized("Allowed"), secondary: "\(_allowList.entries.count)") {
				ForEach(_allowList.entries) { entry in
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
						Text(verbatim: String(entry.id.prefix(16)))
							.font(.wasm(.caption).monospaced())
							.foregroundStyle(.secondary)
					}
				}
				.onDelete(perform: _allowList.remove(atOffsets:))
			} footer: {
				Text(verbatim: .localized("Matched by contents, so a fake with the same name is still scanned. WasmSign's guard and ElleKit are always allowed. Hold a binary in a scan to add it."))
			}
		}
	}
}
