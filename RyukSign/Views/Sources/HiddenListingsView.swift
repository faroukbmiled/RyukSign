//
//  HiddenListingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import AltSourceKit
import NimbleViews

struct HiddenListing: Identifiable, Hashable {
	let app: ASRepository.App
	let repository: ASRepository

	var id: UUID { app.uuid }

	static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
	func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct HiddenListingRow: View {
	let listing: HiddenListing

	var body: some View {
		FRIconCellView(
			title: listing.app.currentName,
			subtitle: SourceAppsCellView.appDescription(app: listing.app),
			iconUrl: listing.app.iconURL,
			size: 40
		)
	}
}

struct HiddenListingsView: View {
	let title: String
	let hidden: HiddenApps

	@State private var _sections: [ListingSection]?
	@State private var _query = ""

	private struct ListingSection: Identifiable {
		let id: UUID
		let name: String
		var listings: [HiddenListing]
	}

	private var _visible: [ListingSection] {
		guard let sections = _sections, !_query.isEmpty else { return _sections ?? [] }
		return sections.compactMap { section in
			var section = section
			section.listings.removeAll { listing in
				![listing.app.currentName, listing.app.currentVersion, listing.app.currentDescription, listing.app.id]
					.contains { $0?.matches(search: _query) == true }
			}
			return section.listings.isEmpty ? nil : section
		}
	}

	var body: some View {
		let visible = _visible
		List {
			ForEach(visible) { section in
				NBSection(section.name, secondary: "\(section.listings.count)") {
					ForEach(section.listings) { listing in
						NavigationLink {
							SourceAppsDetailView(source: listing.repository, app: listing.app)
						} label: {
							HiddenListingRow(listing: listing)
						}
					}
				}
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
		.noResults(!_query.isEmpty && visible.isEmpty)
		.overlay {
			if _sections == nil { ProgressView() }
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
		.task {
			guard _sections == nil else { return }
			let hidden = hidden, repositories = Array(SourcesViewModel.shared.sources.values)
			_sections = await Task.detached(priority: .userInitiated) {
				repositories.compactMap { repository -> ListingSection? in
					let listings = repository.apps
						.filter { hidden.contains($0, in: repository) }
						.map { HiddenListing(app: $0, repository: repository) }
					guard !listings.isEmpty else { return nil }
					return ListingSection(id: UUID(), name: repository.name ?? .localized("Unknown"), listings: listings)
				}
				.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
			}.value
		}
	}
}
