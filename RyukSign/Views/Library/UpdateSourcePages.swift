//
//  UpdateSourcePages.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct UpdateSourceAppsView: View {
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@State private var _searchText = ""

	let source: AppUpdate.Source
	let key: String
	let origin: AppOrigin?

	private var _apps: [AppUpdate.Candidate] {
		guard _searchText.isEmpty else {
			return source.apps.filter { app in
				[app.app.currentName, app.version].contains { $0.localizedCaseInsensitiveContains(_searchText) }
			}
		}
		return source.apps.filter { $0.isSameMod(as: origin) } + source.apps.filter { !$0.isSameMod(as: origin) }
	}

	var body: some View {
		let pin = _checker.activePin(for: key).flatMap { $0.source == source.id ? $0 : nil }

		Form {
			if _searchText.isEmpty {
				Section {
					UpdateSourceRow(
						title: .localized("All Apps"),
						subtitle: .localized("Newest version, whatever the name"),
						isSelected: pin != nil && pin?.name == nil
					) {
						_checker.pin(source: source.id, appID: source.apps.first?.app.id, for: key)
					}
				}
			}

			Section {
				ForEach(_apps) { app in
					UpdateSourceRow(
						title: app.app.currentName,
						subtitle: _subtitle(app),
						iconURL: app.app.iconURL,
						isSelected: pin?.name != nil && pin.map(app.matches) == true
					) {
						_checker.pin(source: app.sourceID, name: app.app.name, appID: app.app.id, for: key)
					}
				}
			} header: {
				if !_apps.isEmpty { Text(.localized("Only This Name")) }
			} footer: {
				if !_apps.isEmpty { Text(.localized("Version numbers in the name are ignored.")) }
			}
		}
		.noResults(_apps.isEmpty)
		.if(source.apps.count > 8) {
			$0.searchable(text: $_searchText, placement: .navigationBarDrawer(displayMode: .always))
		}
		.navigationTitle(source.name)
		.navigationBarTitleDisplayMode(.inline)
	}

	private func _subtitle(_ app: AppUpdate.Candidate) -> String {
		[app.version, app.isSameMod(as: origin) ? .localized("Downloaded") : app.date?.formatted(date: .abbreviated, time: .omitted)]
			.compactMap { $0 }
			.filter { !$0.isEmpty }
			.joined(separator: " • ")
	}
}

struct UpdateSourceFinderView: View {
	@Environment(\.dismiss) private var _dismiss
	@State private var _searchText: String
	@State private var _results: [AppUpdate.Candidate]?

	let key: String

	init(key: String, name: String) {
		self.key = key
		__searchText = State(initialValue: name)
	}

	var body: some View {
		Form {
			if let _results, !_results.isEmpty {
				Section {
					ForEach(_results) { app in
						UpdateSourceRow(
							title: app.app.currentName,
							subtitle: [app.version, app.sourceName].filter { !$0.isEmpty }.joined(separator: " • "),
							iconURL: app.app.iconURL,
							isSelected: false
						) {
							AppUpdateChecker.shared.pin(source: app.sourceID, name: app.app.name, appID: app.app.id, for: key)
							_dismiss()
						}
					}
				} footer: {
					Text(.localized("Installs as a separate app if its bundle ID is different."))
				}
			}
		}
		.noResults(_results?.isEmpty == true)
		.searchable(text: $_searchText, placement: .navigationBarDrawer(displayMode: .always))
		.navigationTitle(.localized("Find in Sources"))
		.navigationBarTitleDisplayMode(.inline)
		.task(id: _searchText) {
			guard (try? await Task.sleep(nanoseconds: 250_000_000)) != nil else { return }
			let results = await AppUpdateChecker.shared.find(_searchText)
			if !Task.isCancelled { _results = results }
		}
	}
}
