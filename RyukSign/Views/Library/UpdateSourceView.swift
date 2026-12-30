//
//  UpdateSourceView.swift
//  RyukSign
//

import SwiftUI
import NimbleViews

struct UpdateSourceButton: View {
	@ObservedObject private var _checker = AppUpdateChecker.shared

	let key: String
	var app: AppInfoPresentable?
	var sourceID: String?

	var body: some View {
		Button {
			UpdateSourceView.present(for: key, app: app, openedFrom: sourceID)
		} label: {
			Text(MenuAction.updateSource.title)
			if let source = _checker.pinnedSource(for: key) { Text(source.name) }
			Image(systemName: MenuAction.updateSource.systemImage)
		}
	}
}

struct UpdateSourceView: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@State private var _sources: [AppUpdate.Source] = []
	@State private var _opened: AppUpdate.Source?
	@State private var _isLoaded = false
	@State private var _isFinding = false
	@State private var _searchText = ""

	private let _key: String
	private let _name: String
	private let _origin: AppOrigin?
	// Fixed when opened, or rows would jump around on every tap
	private let _top: [String?]

	static func present(for key: String, app: AppInfoPresentable? = nil, openedFrom sourceID: String? = nil) {
		Presentation.afterDismiss {
			let app = app ?? AppUpdateChecker.shared.libraryApp(for: key)
			let view = Self(key: key, name: app?.name ?? "", origin: app?.uuid.flatMap { AppOrigins.shared.all[$0] }, sourceID: sourceID)
			UIApplication.topViewController()?.present(UIHostingController(rootView: view), animated: true)
		}
	}

	private init(key: String, name: String, origin: AppOrigin?, sourceID: String?) {
		_key = key
		_name = name
		_origin = origin
		_top = [origin?.source, AppUpdateChecker.shared.pins[key]?.source, sourceID]
	}

	private var _isUnknown: Bool { _isLoaded && _sources.isEmpty && SourcesViewModel.shared.isFinished }

	private var _visible: [AppUpdate.Source] {
		guard _searchText.isEmpty else {
			return _sources.filter { source in
				([source.name] + source.apps.map(\.app.currentName)).contains { $0.localizedCaseInsensitiveContains(_searchText) }
			}
		}
		return _sources.filter { _top.contains($0.id) } + _sources.filter { !_top.contains($0.id) }
	}

	var body: some View {
		let pin = _checker.activePin(for: _key)

		NBNavigationView(.localized("Update Source"), displayMode: .inline) {
			Form {
				if _searchText.isEmpty {
					Section {
						UpdateSourceRow(
							title: .localized("All Sources"),
							subtitle: .localized(_allSourcesSubtitle(pin)),
							isSelected: pin == nil
						) {
							_checker.pin(source: nil, for: _key)
						}
					}
				}

				Section {
					ForEach(_visible) { _row($0, pin: pin) }
				} header: {
					if !_visible.isEmpty { Text(.localized("Only From")) }
				}

				if _isUnknown {
					Section {
						RowButton(.localized("Find in Sources"), systemImage: "magnifyingglass", accessory: "chevron.right") {
							_isFinding = true
						}
					} footer: {
						Text(.localized("For apps your sources list under another bundle ID."))
					}
				}
			}
			.noResults(!_searchText.isEmpty && _visible.isEmpty)
			.if(_sources.count > 8) {
				$0.searchable(text: $_searchText, placement: .navigationBarDrawer(displayMode: .always))
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Done")) { _dismiss() }
				}
			}
			.navigationDestinationIfAvailable(item: $_opened) { source in
				UpdateSourceAppsView(source: source, key: _key, origin: _origin)
			}
			.navigationDestination(isPresented: $_isFinding) {
				UpdateSourceFinderView(key: _key, name: _name)
			}
		}
		.onReceive(_checker.$updates) { _ in _load() }
	}

	private func _row(_ source: AppUpdate.Source, pin: AppOrigin?) -> some View {
		let isSelected = pin?.source == source.id
		let app = isSelected && pin?.name != nil ? source.apps.first { pin.map($0.matches) == true } : nil

		return UpdateSourceRow(
			title: source.name,
			subtitle: app?.version ?? _subtitle(source),
			iconURL: source.iconURL,
			isSelected: isSelected
		) {
			if !isSelected { _checker.pin(source: source.id, appID: source.apps.first?.app.id, for: _key) }
		} accessory: {
			if source.apps.count > 1 {
				LinkLabelButton(app?.app.currentName ?? .localized("%lld Apps", arguments: source.apps.count)) {
					_opened = source
				}
			}
		}
	}

	private func _allSourcesSubtitle(_ pin: AppOrigin?) -> String {
		if _isLoaded, pin == nil, _checker.pins[_key] != nil { return "Chosen source not found, checking all sources" }
		return _isUnknown ? "None of your sources has this app" : "Newest version from any source"
	}

	private func _subtitle(_ source: AppUpdate.Source) -> String {
		guard let newest = source.apps.first else { return .localized("Not loaded, updates are paused") }
		return source.id == _origin?.source ? .localized("Downloaded from here") : newest.version
	}

	private func _load() {
		let candidates = _checker.candidates[_key] ?? []
		Task {
			var sources = await Task.detached(priority: .userInitiated) { AppUpdateChecker.sources(from: candidates) }.value
			if let pinned = _checker.pinnedSource(for: _key), !sources.contains(where: { $0.id == pinned.id }) {
				sources.insert(pinned, at: 0)
			}
			_sources = sources
			_isLoaded = true
		}
	}
}
