//
//  UpdateSourceView.swift
//  RyukSign
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

/// Picks which source a library app updates from, without downloading anything
struct UpdateSourceView: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _checker = AppUpdateChecker.shared

	let app: AppInfoPresentable

	private var _key: String { app.originalIdentifier ?? app.identifier ?? "" }

	var body: some View {
		let listings = _checker.listings[_key] ?? []
		let pin = _checker.pins[_key]
		let isStale = pin != nil && !listings.contains { _checker.isPinned($0.newest, for: _key) }

		NBNavigationView(.localized("Update Source"), displayMode: .inline) {
			NBFlatList {
				Section {
					_row(isSelected: pin == nil) {
						_checker.pin(nil, for: _key)
					} label: {
						NBTitleWithSubtitleView(
							title: .localized("Automatic"),
							subtitle: .localized("Checks all your sources for updates."),
							linelimit: 0
						)
					}
				} footer: {
					if isStale {
						Text(.localized("The pinned source is unavailable, so all sources are checked. Choose Automatic to remove the pin."))
							.padding(.bottom, 8)
					}
				}

				if !listings.isEmpty {
					Section {
						ForEach(listings) { listing in
							_row(isSelected: _checker.isPinned(listing.newest, for: _key)) {
								_checker.pin(listing.newest, for: _key)
							} label: {
								FRIconCellView(
									title: listing.newest.app.currentName,
									subtitle: _subtitle(listing),
									iconUrl: listing.newest.app.iconURL
								)
							}
						}
					} header: {
						Text(.localized("Sources"))
							.font(.headline)
					}
				}
			}
			.compactTopMargin()
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Done")) { _dismiss() }
				}
			}
		}
	}

	// Source first, so a long version list can't push it off the row
	private func _subtitle(_ listing: AppUpdate.Listing) -> String {
		[listing.newest.sourceName, listing.versions.joined(separator: ", ")]
			.filter { !$0.isEmpty }
			.joined(separator: " • ")
	}

	private func _row<Label: View>(
		isSelected: Bool,
		action: @escaping () -> Void,
		@ViewBuilder label: () -> Label
	) -> some View {
		Button {
			NBHaptic.selection()
			action()
		} label: {
			HStack(spacing: NBSpacing.row) {
				label()
				Spacer(minLength: 8)
				Image(systemName: "checkmark")
					.font(.body.weight(.semibold))
					.foregroundStyle(Color.accentColor)
					.opacity(isSelected ? 1 : 0)
					.accessibilityHidden(!isSelected)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}
