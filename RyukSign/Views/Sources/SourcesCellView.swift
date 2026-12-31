//
//  SourcesCellView.swift
//  RyukSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import UIKit
import AltSourceKit
import NimbleViews
import NukeUI

// MARK: - View
struct SourcesCellView: View {
	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage(SourcesLayoutPicker.key) private var _isGrid = false
	@ObservedObject private var _viewModel = SourcesViewModel.shared
	@ObservedObject private var _collections = SourceCollections.shared

	var source: AltSource
	var isEditMode: Bool = false
	var isWide = false

	@State private var _isExcluded: Bool = false
	@State private var _isEditingUserAgent = false
	@State private var _isCreatingGroup = false

	private var _sourceIdentifier: String {
		source.identifier ?? source.sourceURL?.absoluteString ?? ""
	}

	private var _isPremiumSource: Bool {
		guard let url = source.sourceURL else { return false }
		return RyukSignAPI.isPremiumSource(url)
	}

	// MARK: Body
	var body: some View {
		let cellContent = _content
		.onAppear { _isExcluded = RyukSignAPI.isSourceExcluded(_sourceIdentifier) }
		.sheet(isPresented: $_isEditingUserAgent) {
			SourceUserAgentView(source: source)
				.adaptiveSheetSizing()
		}
		.sheet(isPresented: $_isCreatingGroup) {
			SourceGroupEditorView(selection: [source])
		}

		if isEditMode {
			cellContent
		} else {
			cellContent
				.swipeActions(edge: .leading) {
					_favoriteAction()
						.tint(.yellow)
				}
				.swipeActions {
					if !_isPremiumSource {
						_deleteAction(role: Confirmation.deleteSources.swipeRole(forOne: true))
							.tint(.red)
					}
					_excludeAction()
						.tint(.orange)
					_copyAction()
				}
				.contextMenu {
					_favoriteAction()
					_groupMenu()
					_copyAction()
					_excludeAction()
					if !_isPremiumSource {
						Divider()
						_deleteAction()
					}
					Divider()
					Button(String.localized("User-Agent"), systemImage: "network") {
						_isEditingUserAgent = true
					}
				}
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	private var _repository: ASRepository? { _viewModel.sources[source] }
	private var _host: String { source.sourceURL?.host ?? source.sourceURL?.absoluteString ?? "" }
	private var _count: Int? { _showsAppCount ? _repository?.apps.count : nil }
	private var _badge: String? { _isExcluded ? "eye.slash" : _isPremiumSource ? "crown.fill" : nil }

	@ViewBuilder
	private var _content: some View {
		if _isGrid {
			CollectionTile(
				title: source.name ?? String.localized("Unknown"),
				caption: _count.map(ASRepository.countTitle) ?? _host,
				badge: isEditMode ? nil : _badge,
				previews: isEditMode && isWide ? [] : _repository?.previewIcons ?? [],
				isWide: isWide
			) {
				_icon
			}
		} else {
			HStack {
				FRIconCellView(
					title: source.name ?? String.localized("Unknown"),
					subtitle: _host,
					iconUrl: source.iconURL
				)
				if _sourceIdentifier == BuiltInSources.tryBoxIdentifier {
					NewTag(setting: "sources.tryBox")
				}
				if _sourceIdentifier == BuiltInSources.gamesIdentifier {
					NewTag(setting: "sources.arcadeGames")
				}
				if let _badge {
					Image(systemName: _badge)
						.font(.wasm(.caption))
						.foregroundStyle(_isExcluded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.yellow))
				}
				RowCount(count: _count)
			}
			.adaptiveCard()
		}
	}

	@ViewBuilder
	private var _icon: some View {
		if let iconURL = source.iconURL, iconURL.isFileURL,
		   let bundled = UIImage(contentsOfFile: iconURL.path) {
			// Bundled artwork (Arcade Games): local file,
			// never the network.
			Image(uiImage: bundled).appIconStyle(size: 44)
		} else {
			LazyImage(url: source.iconURL) { state in
				(state.image ?? Image("App_Unknown")).appIconStyle(size: 44)
			}
			.processors([.resize(width: 132)])
		}
	}

	private func _favoriteAction() -> some View {
		let isFavorite = _collections.isFavorite(source)
		return Button {
			_collections.toggleFavorite(source)
		} label: {
			Label(
				isFavorite ? String.localized("Unfavorite") : String.localized("Favorite"),
				systemImage: isFavorite ? "star.slash" : "star"
			)
		}
	}

	private func _groupMenu() -> some View {
		Menu {
			ForEach(_collections.groups) { group in
				Button {
					_collections.toggle(source, in: group)
				} label: {
					if group.sources.contains(_sourceIdentifier) {
						Label(group.name, systemImage: "checkmark")
					} else {
						Text(group.name)
					}
				}
			}
			Button(String.localized("New Group"), systemImage: "plus") {
				_isCreatingGroup = true
			}
		} label: {
			Label(String.localized("Add to Group"), systemImage: "rectangle.stack")
		}
	}

	private func _deleteAction(role: ButtonRole? = .destructive) -> some View {
		Button(String.localized("Delete"), systemImage: "trash", role: role) {
			Confirmation.delete([source])
		}
	}

	private func _copyAction() -> some View {
		Button(String.localized("Copy"), systemImage: "doc.on.clipboard") {
			UIPasteboard.general.string = source.sourceURL?.absoluteString
		}
	}

	private func _excludeAction() -> some View {
		Button {
			let newValue = !_isExcluded
			RyukSignAPI.setSourceExcluded(_sourceIdentifier, excluded: newValue)
			_isExcluded = newValue
		} label: {
			Label(
				_isExcluded ? String.localized("Show in All") : String.localized("Hide from All"),
				systemImage: _isExcluded ? "eye" : "eye.slash"
			)
		}
	}
}

extension ASRepository {
	/// Repos list many versions of the same app in a row, so only take each once
	var previewIcons: [URL] {
		var seen: Set<String> = []
		return Array(apps.prefix(60).filter { seen.insert($0.id ?? $0.currentName).inserted }.compactMap(\.iconURL).prefix(3))
	}

	static func countTitle(_ count: Int) -> String {
		count < 1000
			? String.localized("%lld Apps", arguments: count)
			: String.localized("%@ Apps", arguments: count.formatted(.number.notation(.compactName)))
	}
}
