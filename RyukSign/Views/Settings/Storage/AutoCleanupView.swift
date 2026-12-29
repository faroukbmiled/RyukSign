//
//  AutoCleanupView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NimbleExtensions

// MARK: - View
struct AutoCleanupView: View {
	@ObservedObject private var _optionsManager = OptionsManager.shared

	@AppStorage(InstallCleanup.signedAppKey) private var _signedApp = InstallCleanup.SignedApp.stored
	@AppStorage(InstallCleanup.clearCacheKey) private var _clearCacheAfterInstall: Bool = false
	@AppStorage(InstallCleanup.otherVersionsKey) private var _otherVersions: InstallCleanup.OtherVersions = .keep
	@AppStorage(InstallCleanup.otherVersionsScopeKey) private var _otherVersionsScope: InstallCleanup.OtherVersionsScope = .all
	@State private var _versionsSummary = InstallCleanup.VersionMatch.summary

	// MARK: Body
	var body: some View {
		NBList(String.localized("Automatic Cleanup")) {
			NBSection(String.localized("After Signing")) {
				Toggle(String.localized("Delete Imported Copy"), isOn: $_optionsManager.options.post_deleteAppAfterSigned)
			} footer: {
				Text(verbatim: .localized("Keeps only the signed app. Auto Sign always does this."))
			}

			NBSection(String.localized("After Installing")) {
				Picker(selection: $_signedApp) {
					ForEach(InstallCleanup.SignedApp.allCases, id: \.self) { Text($0.title).tag($0) }
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Signed App"))
						NewTag(setting: "offload")
					}
				}
				Toggle(String.localized("Clear Cache"), isOn: $_clearCacheAfterInstall)
			} footer: {
				Text(verbatim: .localized("Offload frees the files but keeps the app in your Library with its updates and days left. Cache is icons and web data."))
			}

			NBSection(String.localized("Other Versions")) {
				Picker(String.localized("When Installing"), selection: $_otherVersions) {
					ForEach(InstallCleanup.OtherVersions.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				if _otherVersions != .keep {
					NavigationLink(destination: VersionMatchView()) {
						LabeledContent(String.localized("Versions to Delete"), value: _versionsSummary)
					}
					Picker(String.localized("Include"), selection: $_otherVersionsScope) {
						ForEach(InstallCleanup.OtherVersionsScope.allCases, id: \.self) { Text($0.title).tag($0) }
					}
				}
			} footer: {
				Text(verbatim: .localized("Deletes other copies of the app you install from your Library. Only older versions unless you choose more."))
			}
		}
		.animation(.default, value: _otherVersions)
		.onAppear { _versionsSummary = InstallCleanup.VersionMatch.summary }
		.onChange(of: _optionsManager.options.post_deleteAppAfterSigned) { _ in
			_optionsManager.saveOptions()
		}
	}
}

struct VersionMatchView: View {
	var body: some View {
		NBList(String.localized("Versions to Delete")) {
			Section {
				ForEach(InstallCleanup.VersionMatch.allCases) { VersionMatchRow(match: $0) }
			} footer: {
				Text(verbatim: .localized("Older versions are deleted by default. Same and Newer are optional. Compared with the version you just installed."))
			}
		}
	}
}

private struct VersionMatchRow: View {
	@AppStorage private var _isOn: Bool
	let match: InstallCleanup.VersionMatch

	init(match: InstallCleanup.VersionMatch) {
		self.match = match
		__isOn = AppStorage(wrappedValue: match.isOnByDefault, match.key)
	}

	var body: some View {
		Button {
			NBHaptic.selection()
			_isOn.toggle()
		} label: {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text(match.title)
						.foregroundStyle(.primary)
					Text(match.subtitle)
						.font(.wasm(.footnote))
						.foregroundStyle(.secondary)
				}
				Spacer()
				if _isOn {
					Image(systemName: "checkmark")
						.font(.wasm(.body).weight(.semibold))
						.foregroundStyle(.tint)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}
