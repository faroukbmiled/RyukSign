import SwiftUI
import NimbleViews

struct LibrarySettingsView: View {
	@AppStorage(LibraryRowStyle.key) private var _styleRaw: String = LibraryRowStyle.clean.rawValue
	@AppStorage("RyukSign.librarySort") private var _sortRaw = ""
	@AppStorage("RyukSign.libraryShowsUpdates") private var _showsUpdates = true
	@AppStorage("RyukSign.libraryShowsBundleID") private var _showsBundleID = true
	// Same underlying setting as Signing Options > Auto Sign,
	// duplicated here so it can be flipped from Library settings;
	// both toggles stay in sync through this one key.
	@AppStorage(AutoSignManager.enabledKey) private var _autoSign: Bool = false

	var body: some View {
		NBList(String.localized("Library")) {
			NBSection(String.localized("Library Rows")) {
				Picker(selection: $_styleRaw) {
					ForEach(LibraryRowStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Library Rows"))
						NewTag(setting: "library.settingsPage")
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(String.localized("Library Rows"))
				Toggle(String.localized("Show Bundle ID"), isOn: $_showsBundleID)
					.settingsAnchor(String.localized("Show Bundle ID"))
			} footer: {
				Text(verbatim: .localized("Clean is one quiet line, Cards boxes every app, Chips shows version, size and certificate as pills. Applies to the Library right away."))
			}
			NBSection(String.localized("Library")) {
				Picker(String.localized("Sorted by"), selection: $_sortRaw) {
					Text(verbatim: .localized("Default")).tag("")
					ForEach(ItemSortOption.allCases) { option in
						Text(option.label).tag(option.rawValue)
					}
				}
				.settingsAnchor(String.localized("Sorted by"))
				Toggle(String.localized("Show in Library"), isOn: $_showsUpdates)
					.settingsAnchor(String.localized("Show in Library"))
				Toggle(isOn: $_autoSign) {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Auto Sign"))
						NewTag(setting: "library.autoSign")
					}
				}
				.settingsAnchor(String.localized("Auto Sign"))
				NavigationLink(String.localized("History"), destination: InstallHistoryView())
					.settingsAnchor(String.localized("History"))
			} footer: {
				VStack(alignment: .leading, spacing: 6) {
					Text(verbatim: .localized("Auto Sign signs every downloaded or imported app the moment it lands, using your signing options and selected certificate. Same switch as in Signing Options."))
					if _autoSign, !AutoSignManager.canSign {
						Text(verbatim: .localized("No certificate is selected. Import one in Settings, otherwise auto sign will fail."))
							.foregroundStyle(.orange)
					}
				}
			}
		}
	}
}
