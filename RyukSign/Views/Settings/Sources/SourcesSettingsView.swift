//
//  SourcesSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SourcesSettingsView: View {
	@AppStorage(SourceCache.enabledKey) private var _cacheEnabled = true
	@AppStorage(SourceCache.refreshKey) private var _refresh = SourceCache.Refresh.halfHour.rawValue

	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage("RyukSign.sourcesCombinedNews") private var _combinedNews = true

	@State private var _cacheSize: Int64 = 0

	var body: some View {
		NBList(.localized("Sources")) {
			NBSection(.localized("Display")) {
				Toggle(.localized("Show App Counts"), isOn: $_showsAppCount)
					.settingsAnchor(.localized("Show App Counts"))
				Toggle(.localized("News in All Repositories"), isOn: $_combinedNews)
					.settingsAnchor(.localized("News in All Repositories"))
			}

			NBSection(.localized("Cache")) {
				Toggle(.localized("Keep Sources Offline"), isOn: $_cacheEnabled)
					.settingsAnchor(.localized("Keep Sources Offline"))

				if _cacheEnabled {
					Picker(.localized("Refresh"), selection: $_refresh) {
						ForEach(SourceCache.Refresh.allCases, id: \.rawValue) { option in
							Text(option.title).tag(option.rawValue)
						}
					}
					.settingsAnchor(.localized("Refresh"))
				}

				Button(role: .destructive) {
					SourceCache.clear()
					_cacheSize = 0
				} label: {
					HStack {
						Text(.localized("Clear Cache"))
						Spacer()
						Text(_cacheSize.formattedFileSize)
							.foregroundStyle(.secondary)
					}
				}
				.disabled(_cacheSize == 0)
			} footer: {
				Text(.localized("Sources open instantly from the last copy and refresh in the background."))
			}
		}
		.task(id: _cacheEnabled) {
			if !_cacheEnabled { SourceCache.clear() }
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
	}
}
