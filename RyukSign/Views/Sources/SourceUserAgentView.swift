import SwiftUI
import NimbleViews

struct SourceUserAgentSection: View {
	@Binding var selection: SourceUserAgent.Selection

	var body: some View {
		Section {
			Picker("User-Agent", selection: $selection.preset) {
				Text(.localized("Default")).tag(SourceUserAgent.Preset.automatic)
				Text("Feather").tag(SourceUserAgent.Preset.feather)
				Text("AltStore").tag(SourceUserAgent.Preset.altStore)
				Text(.localized("Custom")).tag(SourceUserAgent.Preset.custom)
			}
			if selection.preset == .custom {
				TextField("User-Agent", text: $selection.customValue)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				if !selection.isValid && !selection.customValue.isEmpty {
					Text("Enter a User-Agent using printable ASCII characters.")
						.font(.footnote)
						.foregroundStyle(.red)
				}
			}
		} footer: {
			Text("Used for this source's catalog and app downloads. Default uses the app's standard User-Agent.")
		}
	}
}

struct SourceUserAgentView: View {
	@Environment(\.dismiss) private var dismiss
	let source: AltSource
	@State private var selection: SourceUserAgent.Selection

	init(source: AltSource) {
		self.source = source
		_selection = State(initialValue: .init(value: source.sourceURL.flatMap { SourceUserAgent.value(for: $0) }))
	}

	var body: some View {
		NBNavigationView("User-Agent", displayMode: .inline) {
			Form {
				Section {
					Text(source.name ?? .localized("Unknown"))
					if let url = source.sourceURL {
						Text(url.absoluteString)
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				}
				SourceUserAgentSection(selection: $selection)
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) {
						guard let url = source.sourceURL else { return }
						SourceUserAgent.set(selection.value, for: url)
						Task { await SourcesViewModel.shared.reloadSource(source) }
						dismiss()
					}
					.disabled(!selection.isValid || source.sourceURL == nil)
				}
			}
		}
	}
}
