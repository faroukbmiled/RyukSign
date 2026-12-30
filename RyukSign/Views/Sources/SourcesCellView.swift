//
//  SourcesCellView.swift
//  RyukSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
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
	@State private var _isAddingToken = false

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
		.sheet(isPresented: $_isAddingToken) {
			NBNavigationView("") {
				GitHubTokensView()
					.toolbar { NBToolbarButton(role: .close) }
			}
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
					if let _gitHub {
						Button(.localized("Open in GitHub"), systemImage: "arrow.up.forward.app") {
							UIApplication.shared.open(_gitHub.page())
						}
						_toggle(.localized("Pre-releases"), systemImage: "testtube.2", \.prereleases, of: _gitHub)
						_toggle(.localized("Nightly Builds"), systemImage: "moon.stars", \.nightlies, of: _gitHub)
						GitHubTokenPicker(source: _gitHub.id) {
							Task { await _viewModel.reload([source]) }
						} title: {
							Label(.localized("GitHub Token"), systemImage: "key")
						}
					}
					Button(.localized("User-Agent"), systemImage: "network") {
						_isEditingUserAgent = true
					}
				}
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	private var _repository: ASRepository? { _viewModel.sources[source] }
	private var _gitHub: GitHubSource? { source.sourceURL.flatMap(GitHubSource.init) }
	private var _host: String { _gitHub?.name ?? source.sourceURL?.host ?? source.sourceURL?.absoluteString ?? "" }
	private var _count: Int? { _showsAppCount ? _repository?.apps.count : nil }
	private var _badge: String? { _isExcluded ? "eye.slash" : _isPremiumSource ? "crown.fill" : nil }

	@ViewBuilder
	private var _content: some View {
		if _isGrid {
			CollectionTile(
				title: source.name ?? .localized("Unknown"),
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
					title: source.name ?? .localized("Unknown"),
					subtitle: _host,
					iconUrl: source.iconURL
				)
				if let _badge {
					Image(systemName: _badge)
						.font(.caption)
						.foregroundStyle(_isExcluded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.yellow))
				}
				RowCount(count: _count)
			}
			.adaptiveCard()
		}
	}

	private var _icon: some View {
		LazyImage(url: source.iconURL) { state in
			(state.image ?? Image("App_Unknown")).appIconStyle(size: 44)
		}
	}

	private func _favoriteAction() -> some View {
		let isFavorite = _collections.isFavorite(source)
		return Button {
			_collections.toggleFavorite(source)
		} label: {
			Label(
				isFavorite ? .localized("Unfavorite") : .localized("Favorite"),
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
			Button(.localized("New Group"), systemImage: "plus") {
				_isCreatingGroup = true
			}
		} label: {
			Label(.localized("Add to Group"), systemImage: "rectangle.stack")
		}
	}

	private func _toggle(_ title: String, systemImage: String, _ option: WritableKeyPath<GitHubSource, Bool>, of gitHub: GitHubSource) -> some View {
		Toggle(title, systemImage: systemImage, isOn: Binding(
			get: { gitHub[keyPath: option] },
			set: { isOn in
				if option == \.nightlies, isOn, GitHubTokens.shared.all.isEmpty { _isAddingToken = true }
				var gitHub = gitHub
				gitHub[keyPath: option] = isOn
				source.sourceURL = gitHub.url
				Storage.shared.saveContext()
				Task { await _viewModel.reload([source]) }
			}
		))
	}

	private func _deleteAction(role: ButtonRole? = .destructive) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: role) {
			Confirmation.delete([source])
		}
	}

	private func _copyAction() -> some View {
		Button(.localized("Copy"), systemImage: "doc.on.clipboard") {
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
				_isExcluded ? .localized("Show in All") : .localized("Hide from All"),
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
			? .localized("%lld Apps", arguments: count)
			: .localized("%@ Apps", arguments: count.formatted(.number.notation(.compactName)))
	}
}
