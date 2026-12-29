import SwiftUI
import NimbleViews

struct LibrarySettingsView: View {
	@AppStorage(LibraryRowStyle.key) private var _styleRaw: String = LibraryRowStyle.clean.rawValue
	@AppStorage("RyukSign.librarySort") private var _sortRaw = ""
	@AppStorage("RyukSign.libraryShowsUpdates") private var _showsUpdates = true
	@AppStorage("RyukSign.libraryShowsBundleID") private var _showsBundleID = true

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
				NavigationLink(String.localized("History"), destination: InstallHistoryView())
					.settingsAnchor(String.localized("History"))
			}
		}
	}
}
