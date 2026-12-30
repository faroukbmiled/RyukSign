//
//  SourceFilterEditorView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import AltSourceKit
import NimbleViews

struct SourceFilterEditorView: View {
	@Environment(\.dismiss) private var _dismiss
	@State private var _filter: SourceFilter
	@State private var _keywords: [Keyword]
	@State private var _matches: Matches?
	@State private var _path: [Page] = []
	@FocusState private var _focused: UUID?

	private let _isNew: Bool
	private let _sources: [SourceFilterSource]

	private enum Page: Hashable {
		case fields, sources, matches
		case app(HiddenListing)
	}

	private struct Keyword: Identifiable, Equatable {
		let id = UUID()
		var text = ""
	}

	private struct Matches {
		var count = 0
		var listings: [HiddenListing] = []
	}

	static func present(_ filter: SourceFilter) {
		Presentation.afterDismiss {
			UIApplication.topViewController()?.present(UIHostingController(rootView: Self(filter: filter)), animated: true)
		}
	}

	private init(filter: SourceFilter) {
		__filter = State(initialValue: filter)
		// The last row is always empty to add another one
		__keywords = State(initialValue: filter.keywords.map { Keyword(text: $0) } + [Keyword()])
		_isNew = !SourceCollections.shared.hidden.filters.contains { $0.id == filter.id }
		_sources = SourceFilterSource.all(including: filter.sources)
	}

	private var _edited: SourceFilter {
		var filter = _filter, seen: Set<String> = []
		filter.keywords = _keywords
			.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
		return filter
	}

	var body: some View {
		NavigationStack(path: _pages) {
			Form {
				NBSection(.localized("Keywords")) {
					ForEach(_keywords) { _row($0) }
				} footer: {
					Text(.localized("Hides apps that match any of them."))
				}

				Section {
					NavigationLink(value: Page.fields) {
						_value(_filter.fieldsTitle, for: .localized("Search In"))
					}
					NavigationLink(value: Page.sources) {
						_value(_filter.sourcesTitle { key in _sources.first { $0.id == key }?.name }, for: .localized("Sources"))
					}
					if _filter.fields.contains(where: \.canBeExact) {
						Toggle(.localized("Exact Match"), isOn: $_filter.isExact)
					}
				}

				if let matches = _matches {
					NBSection(.localized("Hidden Apps"), secondary: "\(matches.count)") {
						if matches.listings.isEmpty {
							Text(.localized("No Apps"))
								.foregroundStyle(.secondary)
						}
						ForEach(matches.listings) { listing in
							NavigationLink(value: Page.app(listing)) { HiddenListingRow(listing: listing) }
						}
						if matches.count > matches.listings.count {
							NavigationLink(.localized("Show All"), value: Page.matches)
						}
					}
				}

				if !_isNew {
					Section {
						Button(.localized("Delete"), role: .destructive) {
							SourceAppActions.delete(_filter)
							_dismiss()
						}
					}
				}
			}
			.navigationTitle(_isNew ? .localized("New Filter") : .localized("Edit Filter"))
			.navigationBarTitleDisplayMode(.inline)
			.navigationDestination(for: Page.self, destination: _destination)
			.toolbar {
				NBToolbarButton(role: .cancel)
				NBToolbarButton(.localized("Save"), style: .text, placement: .confirmationAction, isDisabled: _edited.keywords.isEmpty) {
					SourceCollections.shared.save(_edited)
					_dismiss()
				}
			}
			.onAppear {
				if _edited.keywords.isEmpty { _focused = _keywords.last?.id }
			}
			.onChange(of: _focused) { focused in
				let kept = [focused, _keywords.last?.id]
				_keywords.removeAll { $0.text.isEmpty && !kept.contains($0.id) }
			}
			.task(id: _edited) { await _findMatches() }
		}
		.onReceive(TabSelectionObserver.shared.opened) { _ in _dismiss() }
		// The floating tab can't open over this sheet
		.onReceive(TabSelectionObserver.shared.$highlightedAppUUID.dropFirst()) { uuid in
			if uuid != nil { _dismiss() }
		}
	}

	// A keyboard that's open while a page is pushed comes back when it closes
	private var _pages: Binding<[Page]> {
		Binding { _path } set: {
			UIApplication.shared.endEditing()
			_path = $0
		}
	}

	@ViewBuilder
	private func _destination(_ page: Page) -> some View {
		switch page {
		case .fields: SourceFilterFieldsView(selection: $_filter.fields)
		case .sources: SourceFilterSourcesView(selection: $_filter.sources, sources: _sources)
		case .matches: HiddenListingsView(title: .localized("Hidden Apps"), hidden: HiddenApps(filters: [_edited]))
		case .app(let listing): SourceAppsDetailView(source: listing.repository, app: listing.app)
		}
	}

	private func _row(_ keyword: Keyword) -> some View {
		let isLast = keyword.id == _keywords.last?.id
		// Looked up by id, an index would crash while its row gets deleted
		let text = Binding {
			_keywords.first { $0.id == keyword.id }?.text ?? ""
		} set: { text in
			guard let index = _keywords.firstIndex(where: { $0.id == keyword.id }) else { return }
			_keywords[index].text = text
			if _keywords.last?.text.isEmpty == false { _keywords.append(Keyword()) }
		}

		return TextField(_keywords.count == 1 ? .localized("Keyword") : .localized("Add Keyword"), text: text)
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
			.submitLabel(.next)
			.focused($_focused, equals: keyword.id)
			.onSubmit { _focused = keyword.text.isEmpty ? nil : _keywords.last?.id }
			.swipeActions {
				if !isLast {
					Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
						_keywords.removeAll { $0.id == keyword.id }
					}
				}
			}
	}

	private func _value(_ value: String, for title: String) -> some View {
		LabeledContent {
			Text(value).lineLimit(1)
		} label: {
			Text(title)
		}
	}

	private func _findMatches() async {
		let filter = _edited, repositories = Array(SourcesViewModel.shared.sources.values)
		guard !filter.keywords.isEmpty else { return _matches = nil }
		try? await Task.sleep(nanoseconds: 250_000_000)
		guard !Task.isCancelled else { return }

		let matches = await Task.detached(priority: .userInitiated) {
			var matches = Matches()
			for repository in repositories {
				for app in repository.apps where filter.matches(app, in: repository) {
					matches.count += 1
					if matches.listings.count < 5 { matches.listings.append(HiddenListing(app: app, repository: repository)) }
				}
			}
			return matches
		}.value
		guard !Task.isCancelled else { return }
		_matches = matches
	}
}
