//
//  SourcesView.swift
//  RyukSign
//
//  Created by samara on 10.04.2025.
//
import CoreData
import AltSourceKit
import SwiftUI
import NimbleViews

// MARK: - View
struct SourcesView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Environment(\.verticalSizeClass) private var verticalSizeClass
	#if !NIGHTLY && !DEBUG
	@AppStorage("Feather.shouldStar") private var _shouldStar: Int = 0
	#endif
	@StateObject var viewModel = SourcesViewModel.shared
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _isAddingPresenting = false
	@State private var _searchText = ""
	@State private var _shouldNavigateToAllRepos = false
	@State private var _activeIndividualSource: AltSource? = nil
	@State private var _showsTelegram = false
	@State private var _telegramChatID: Int64?
	@State private var _isEditMode = false
	@State private var _selectedSources: Set<AltSource> = []
	@State private var _groupEditor: GroupEditor?
	@State private var _isChoosingFavoriteSources = false
	@State private var _isShowingHiddenApps = false
	@State private var _isShowingRepoMaker = false
	@State private var _favorites = SourceCollections.Matches()
	@State private var _collection: Collection?
	@AppStorage(SourcesLayoutPicker.key) private var _isGrid = false
	@AppStorage("RyukSign.sourcesShowAppCount") private var _showsAppCount = true

	@AppStorage("RyukSign.sourcesSort") private var _sort: SourceSort = .name
	@AppStorage("RyukSign.sourcesSortAscending") private var _sortAscending = true
	@ObservedObject private var _collections = SourceCollections.shared

	/// Sources not excluded from "All Repositories"
	private var _nonExcludedSources: [AltSource] {
		_sources.filter { source in
			let id = source.identifier ?? source.sourceURL?.absoluteString ?? ""
			return !RyukSignAPI.isSourceExcluded(id)
		}
	}

	@ObservedObject var appNavigationManager = AppNavigationManager.shared
	@ObservedObject private var _premiumFilter = PremiumFilterPreferences.shared

	private var _filteredSources: [AltSource] {
		_sources.filter { _searchText.isEmpty || ($0.name?.localizedCaseInsensitiveContains(_searchText) ?? false) }
	}

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	// MARK: Body
	var body: some View {
		NBNavigationView(String.localized("Sources")) {
			mainContent
				.background { SourcesReselectSetup() }
				.navigationDestination(isPresented: $_shouldNavigateToAllRepos) {
					_apps(_nonExcludedSources)
				}
				.navigationDestination(isPresented: $_showsTelegram) {
					TelegramFilesView(initialChatID: _telegramChatID)
				}
		}
		.task(id: Array(_sources)) {
			await viewModel.fetchSources(_sources)
		}
		.onAppear {
			handlePendingNavigation(appNavigationManager.pendingAppNavigation)
			_openPendingRoute(appNavigationManager.pendingRoute)
		}
		.onChange(of: appNavigationManager.pendingRoute, perform: _openPendingRoute)
		.onChange(of: appNavigationManager.pendingAppNavigation) { pendingNavigation in
			handlePendingNavigation(pendingNavigation)
		}
		.onChange(of: appNavigationManager.pendingSourceID) { sourceID in
			guard let sourceID,
			      let source = _sources.first(where: { $0.identifier == sourceID })
			else { return }
			appNavigationManager.pendingSourceID = nil
			_collection = nil
			_showsTelegram = false
			_shouldNavigateToAllRepos = false
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { _activeIndividualSource = source }
		}
		.onChange(of: appNavigationManager.pendingTelegramChatID) { chatID in
			guard let chatID else { return }
			appNavigationManager.pendingTelegramChatID = nil
			_telegramChatID = chatID
			_activeIndividualSource = nil
			_collection = nil
			_shouldNavigateToAllRepos = false
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { _showsTelegram = true }
		}
		.onChange(of: _isEditMode) { isEditing in
			if !isEditing {
				_selectedSources.removeAll()
			}
		}
		.onChange(of: _premiumFilter.stamp) { _ in
			Task {
				await viewModel.fetchSources(_sources, refresh: true)
			}
		}
		// No scenePhase refresh here: the app-level resume
		// sequence already refreshes stale sources once,
		// staggered after the first frames. This second
		// trigger fired in the same frame as every other
		// resume check and helped hang the return.
	}

	@ViewBuilder
	private var mainContent: some View {
		switch _sources.isEmpty ? .list : _collections.home {
		case .list:
			sourcesListView
		case .all:
			_homeApps(_nonExcludedSources)
		case .favorites:
			_homeApps(_collections.favoriteSources(_sources), title: .localized("Favorite Apps"), favoritesOnly: true)
		case .group(let id):
			if let group = _collections.group(id) {
				_homeApps(group.resolve(_sources), title: group.name)
			} else {
				sourcesListView
			}
		}
	}

	private func _apps(_ sources: [AltSource], title: String? = nil, favoritesOnly: Bool = false, isRoot: Bool = false) -> SourceAppsView {
		SourceAppsView(
			object: sources,
			viewModel: viewModel,
			onRefresh: {
				await self.viewModel.fetchSources(self._sources, refresh: true)
			},
			isSourcesRoot: isRoot,
			title: title,
			favoritesOnly: favoritesOnly,
			// The Telegram shelf belongs to Sources itself, not
			// to the list layout: every home mode (All /
			// Favorites / group) shows it, not only .list.
			showsTelegramShelf: isRoot,
			onOpenTelegramChannel: { chat in
				_telegramChatID = chat.id
				_showsTelegram = true
			},
			onSeeAllTelegram: {
				_telegramChatID = nil
				_showsTelegram = true
			}
		)
	}

	private func _homeApps(_ sources: [AltSource], title: String? = nil, favoritesOnly: Bool = false) -> some View {
		_apps(sources, title: title, favoritesOnly: favoritesOnly, isRoot: true)
			.id(_collections.home)
			.tabPage()
			.toolbar {
				NBToolbarButton(
					String.localized("Add"),
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing
				) {
					_isAddingPresenting = true
				}
			}
			.sheet(isPresented: $_isAddingPresenting) {
				SourcesAddView()
					.adaptiveSheetSizing()
			}
	}

	@ViewBuilder
	private var sourcesListView: some View {
		Group {
			if _isGrid {
				ScrollView {
					LazyVStack(spacing: 12) { WasmPullMarker(model: _pullRefresh, space: "wasmSourcesScroll"); _sections }
						// 20 to match the shelf/list content inset;
						// the default 16 left grid tiles and the
						// shelf header on different margins.
						.padding(.horizontal, 20)
						.padding(.bottom)
				}
			} else {
				NBListAdaptable { WasmPullMarker(model: _pullRefresh, space: "wasmSourcesScroll"); _sections }
			}
		}
		.pinnedSearch(text: $_searchText, prompt: .localized("Search"))
		// No full-screen empty overlay: it covered the Telegram
		// shelf (and its taps) whenever no source matched. The
		// empty/search states render as rows under the shelf.
		.wasmAnimated(_isEditMode)
		.wasmAnimated(_isGrid)
		.tabPage()
		.toolbar {
			toolbarContent
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmSourcesScroll") {
			await viewModel.fetchSources(_sources, refresh: true)
		}
		.sheet(isPresented: $_isAddingPresenting) {
			SourcesAddView()
				.adaptiveSheetSizing()
		}
		.sheet(item: $_groupEditor) { editor in
			SourceGroupEditorView(group: editor.group, selection: editor.selection)
		}
		.sheet(isPresented: $_isChoosingFavoriteSources) {
			FavoriteSourcesView()
		}
		.navigationDestination(isPresented: $_isShowingHiddenApps) {
			HiddenAppsView()
		}
		.sheet(isPresented: $_isShowingRepoMaker) {
			NBNavigationView(String.localized("Repo Maker")) {
				RepoMakerView()
					.toolbar {
						ToolbarItem(placement: .cancellationAction) {
							Button(String.localized("Done")) { _isShowingRepoMaker = false }
						}
					}
			}
		}
		.navigationDestination(isPresented: Binding(get: { _collection != nil }, set: { if !$0 { _collection = nil } })) {
			_collection.map(_destination)
		}
		.task(id: [_collections.favoriteApps, _collections.favoriteScope, viewModel.sources.count] as [AnyHashable]) {
			let favorites = _collections.favoriteApps
			let repositories = _collections.favoriteSources(_sources).compactMap { viewModel.sources[$0] }
			_favorites = await Task.detached(priority: .utility) {
				SourceCollections.matches(of: favorites, in: repositories)
			}.value
		}
	}

	@ViewBuilder
	private var _sections: some View {
		// Telegram first, same shelf as Home: pinned channels first,
		// photo cards, See All, tap opens the channel directly.
		// Collapsed away in edit mode (with the collections):
		// selection is about the repository rows, and a disabled
		// shelf + collections block pushed them off screen.
		if _searchText.isEmpty && !_isEditMode {
			Section {
				TelegramChannelsShelf()
					// Grid container already pads 20; the shelf
					// pads its own content 20 for list mode, so
					// cancel the double inset in grid mode.
					.padding(.horizontal, _isGrid ? -20 : 0)
					.listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
					.listRowBackground(Color.clear)
					.listRowSeparator(.hidden)
			}
			.transition(.opacity.combined(with: .move(edge: .top)))
		}
		if _filteredSources.isEmpty {
			Section {
				emptyStateView
					.listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
					.listRowBackground(Color.clear)
					.listRowSeparator(.hidden)
			}
		} else {
			if !_isEditMode {
			Section {
				if !_isGrid {
					_allRepositoriesItem()
					_collectionItems
				} else if _fillsRow(_collections.groups.count + (_collections.favoriteApps.isEmpty ? 1 : 2)) {
					CollectionTileGrid {
						_allRepositoriesItem()
						_collectionItems
					}
				} else {
					_allRepositoriesItem(isWide: true)
					CollectionTileGrid { _collectionItems }
				}
			}
			.transition(.opacity.combined(with: .move(edge: .top)))
			}

			repositoriesSection
		}
	}

	/// Portrait phones show two tiles per row, so an odd one
	/// out goes full width instead of leaving a hole.
	/// Landscape fits more columns (adaptive 160pt tiles),
	/// so no wide tile is forced there.
	private func _fillsRow(_ count: Int) -> Bool {
		horizontalSizeClass != .compact || verticalSizeClass == .compact
			|| count.isMultiple(of: 2)
	}

	private func _allRepositoriesItem(isWide: Bool = false) -> some View {
		_collectionItem(
			String.localized("All Repositories"),
			subtitle: .localized("See all apps from your sources"),
			count: _appCount(_nonExcludedSources),
			previews: Array(_nonExcludedSources.filter { viewModel.sources[$0] != nil }.compactMap(\.iconURL).prefix(3)),
			isWide: isWide
		) {
			_activeIndividualSource = nil
			_shouldNavigateToAllRepos = true
		} icon: {
			SymbolTile(systemImage: TabEnum.sources.icon, size: $0)
		}
	}

	@ViewBuilder
	private var _collectionItems: some View {
		if !_collections.favoriteApps.isEmpty {
			_collectionItem(
				String.localized("Favorite Apps"),
				subtitle: _collections.favoriteScope == nil
					? String.localized("From all sources")
					: String.localized("From %lld sources", arguments: _collections.favoriteSources(_sources).count),
				count: _favorites.count
			) {
				_collection = .favorites
			} icon: {
				SourceCollectionIcon(icons: _favorites.icons, systemImage: "star.fill", badge: "star.fill", size: $0)
			}
			.contextMenu { _favoritesMenu }
		}

		ForEach(_collections.groups) { group in
			let sources = group.resolve(_sources)
			_collectionItem(
				group.name,
				subtitle: sources.compactMap(\.name).joined(separator: ", "),
				count: _appCount(sources)
			) {
				_collection = .group(group.id)
			} icon: {
				SourceCollectionIcon(icons: sources.compactMap(\.iconURL), systemImage: "rectangle.stack.fill", size: $0)
			}
			.contextMenu { _groupMenu(group) }
			.swipeActions {
				Button(String.localized("Delete"), systemImage: "trash", role: Confirmation.deleteSourceGroups.swipeRole()) {
					Confirmation.delete(group)
				}
				.tint(.red)
				Button(String.localized("Edit"), systemImage: "pencil") {
					_groupEditor = GroupEditor(group: group)
				}
			}
		}
	}

	@ViewBuilder
	private func _collectionItem(
		_ title: String,
		subtitle: String,
		count: Int?,
		previews: [URL] = [],
		isWide: Bool = false,
		open: @escaping () -> Void,
		@ViewBuilder icon: @escaping (CGFloat) -> some View
	) -> some View {
		let count = _showsAppCount ? count : nil
		if _isGrid {
			Button(action: open) {
				CollectionTile(title: title, caption: count.map(ASRepository.countTitle), previews: previews, isWide: isWide) { icon(44) }
			}
			.buttonStyle(.wasmPress(scale: 0.97))
			.wasmScrollAppear()
		} else {
			CollectionRow(title: title, subtitle: subtitle, count: count, action: open) { icon(54) }
		}
	}

	private func _appCount(_ sources: [AltSource]) -> Int? {
		let loaded = sources.compactMap { viewModel.sources[$0] }
		return loaded.isEmpty ? nil : loaded.reduce(0) { $0 + $1.apps.count }
	}

	@ViewBuilder
	private func _destination(_ collection: Collection) -> some View {
		switch collection {
		case .favorites:
			_apps(_collections.favoriteSources(_sources), title: .localized("Favorite Apps"), favoritesOnly: true)
		case .group(let id):
			if let group = _collections.group(id) { _apps(group.resolve(_sources), title: group.name) }
		}
	}

	@ViewBuilder
	private var _favoritesMenu: some View {
		Button(String.localized("Choose Sources"), systemImage: "line.3.horizontal.decrease") {
			_isChoosingFavoriteSources = true
		}
		_homeToggle(.favorites)
		Divider()
		Button(String.localized("Clear Favorites"), systemImage: "star.slash", role: .destructive) {
			Confirmation.clearFavorites.ask(String.localized("Clear Favorites"), button: .localized("Clear"), then: _collections.clearFavoriteApps)
		}
	}

	@ViewBuilder
	private func _groupMenu(_ group: SourceGroup) -> some View {
		Button(String.localized("Edit"), systemImage: "pencil") {
			_groupEditor = GroupEditor(group: group)
		}
		_homeToggle(.group(group.id))
		Divider()
		Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
			Confirmation.delete(group)
		}
	}

	private func _homeToggle(_ home: SourcesHome) -> some View {
		Toggle(isOn: Binding(
			get: { _collections.home == home },
			set: { _collections.home = $0 ? home : .list }
		)) {
			Label(String.localized("Open by Default"), systemImage: "house")
		}
	}

	private var _sortedSources: [AltSource] {
		let sorted = _filteredSources.sorted { lhs, rhs in
			switch _sort {
			case .name:
				return (lhs.name ?? "").localizedCaseInsensitiveCompare(rhs.name ?? "") == .orderedAscending
			case .apps:
				return (viewModel.sources[lhs]?.apps.count ?? 0) > (viewModel.sources[rhs]?.apps.count ?? 0)
			case .added:
				return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast)
			}
		}
		return _sortAscending ? sorted : sorted.reversed()
	}

	@ViewBuilder
	private var repositoriesSection: some View {
		let sources = _sortedSources
		let favorites = sources.filter(_collections.isFavorite)
		let others = sources.filter { !_collections.isFavorite($0) }

		if !favorites.isEmpty {
			NBSection(String.localized("Favorites"), secondary: "\(favorites.count)") {
				_rows(favorites)
			}
		}

		if !others.isEmpty {
			let sectionTitle = _isEditMode ? String.localized("%lld selected", arguments: _selectedSources.count) : "\(others.count)"
			NBSection(
				String.localized("Repositories"),
				secondary: sectionTitle
			) {
				_rows(others)
			}
		}
	}

	@ViewBuilder
	private func _rows(_ sources: [AltSource]) -> some View {
		if !_isGrid {
			ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
				_row(for: source)
					.wasmRowAppear(index: index)
			}
		} else if sources.count == 1, !_fillsRow(1) {
			_row(for: sources[0], isWide: true)
				.wasmScrollAppear()
		} else {
			CollectionTileGrid {
				ForEach(sources) { _row(for: $0).wasmScrollAppear() }
			}
		}
	}

	@ViewBuilder
	private func _row(for source: AltSource, isWide: Bool = false) -> some View {
		if _isEditMode {
			editModeRow(for: source, isWide: isWide)
		} else {
			normalModeRow(for: source, isWide: isWide)
		}
	}

	@ViewBuilder
	private func editModeRow(for source: AltSource, isWide: Bool) -> some View {
		Group {
			if _isGrid {
				SourcesCellView(source: source, isEditMode: true, isWide: isWide)
					.overlay(alignment: isWide ? .trailing : .topTrailing) {
						selectionButton(for: source).padding(14)
					}
			} else {
				HStack(spacing: 12) {
					selectionButton(for: source)
					SourcesCellView(source: source, isEditMode: true)
				}
			}
		}
		.contentShape(Rectangle())
		.onTapGesture {
			toggleSelection(for: source)
		}
	}

	@ViewBuilder
	private func selectionButton(for source: AltSource) -> some View {
		let isPremium = source.sourceURL.map { RyukSignAPI.isPremiumSource($0) } ?? false
		Button {
			toggleSelection(for: source)
		} label: {
			let isSelected = _selectedSources.contains(source)
			if isPremium {
				Image(systemName: "lock.fill")
					.font(.wasm(.title3))
					.foregroundColor(.secondary.opacity(0.5))
			} else {
				Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
					.font(.wasm(.title3))
					.foregroundColor(isSelected ? .accentColor : .secondary)
					.scaleEffect(isSelected ? 1.12 : 1)
					.wasmAnimated(isSelected)
			}
		}
		.buttonStyle(.wasmPress(scale: 0.85))
		.disabled(isPremium)
	}

	@ViewBuilder
	private func normalModeRow(for source: AltSource, isWide: Bool) -> some View {
		let isActive = Binding(
			get: { _activeIndividualSource == source },
			set: { isActive in
				if isActive {
					_activeIndividualSource = source
					_shouldNavigateToAllRepos = false
				} else if _activeIndividualSource == source {
					_activeIndividualSource = nil
				}
			}
		)

		NavigationLink(isActive: isActive) {
			SourceAppsView(
				object: [source],
				viewModel: viewModel,
				onRefresh: {
					await self.viewModel.fetchSources(self._sources, refresh: true)
				}
			)
		} label: {
			SourcesCellView(source: source, isWide: isWide)
		}
		.buttonStyle(.wasmPress(scale: 0.98))
	}

	@ViewBuilder
	private var emptyStateView: some View {
		if !_searchText.isEmpty {
			// A search with no matches is not "no repositories":
			// say so, and do not offer Add Source for it.
			NBContentUnavailable(
				String.localized("No Results"),
				systemImage: "magnifyingglass",
				description: .localized("No sources match your search.")
			)
			.frame(maxWidth: .infinity)
			.padding(.vertical, 24)
		} else if _sources.isEmpty {
			NoRepositoriesView { _isAddingPresenting = true }
				.frame(maxWidth: .infinity)
				.padding(.vertical, 24)
		}
	}

	@ToolbarContentBuilder
	private var toolbarContent: some ToolbarContent {
		ToolbarItem(placement: .topBarLeading) {
			if _isEditMode {
				HStack(spacing: 12) {
					Button("Done") {
						withAnimation {
							_isEditMode = false
							_selectedSources.removeAll()
						}
					}
					Button(action: selectAllSources) {
						Text("Select All")
					}
				}
			} else {
				if !_filteredSources.isEmpty {
					Button("Edit") {
						withAnimation {
							_isEditMode = true
						}
					}
				}
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if _isEditMode {
				Button {
					_groupEditor = GroupEditor(selection: Array(_selectedSources))
					_isEditMode = false
				} label: {
					Image(systemName: "rectangle.stack.badge.plus")
						.accessibilityLabel(String.localized("New Group"))
				}
				.disabled(_selectedSources.isEmpty)
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if _isEditMode {
				Button(role: .destructive) {
					deleteSelectedSources()
				} label: {
					Image(systemName: "trash")
						.accessibilityLabel(String.localized("Delete"))
				}
				.disabled(_selectedSources.isEmpty)
			} else {
				HStack {
					_sortMenu
					Button {
						_isAddingPresenting = true
					} label: {
						Image(systemName: "plus")
							.accessibilityLabel(String.localized("Add"))
					}
				}
			}
		}
	}

	private var _sortMenu: some View {
		Menu {
			SourcesLayoutPicker()
				.pickerStyle(.inline)

			Menu(String.localized("Sort By"), systemImage: "arrow.up.arrow.down") {
				Picker(String.localized("Sort By"), selection: $_sort) {
					ForEach(SourceSort.allCases, id: \.self) { option in
						Label(option.title, systemImage: option.systemImage).tag(option)
					}
				}
				SortOrderPicker(ascending: $_sortAscending)
			}

			Section {
				SourcesHomePicker(isInMenu: true)
					.pickerStyle(.menu)
				Button(String.localized("New Group"), systemImage: "rectangle.stack.badge.plus") {
					_groupEditor = GroupEditor()
				}
				if !_collections.hiddenApps.isEmpty {
					Button(String.localized("Hidden Apps"), systemImage: "eye.slash") {
						_isShowingHiddenApps = true
					}
				}
				Button(String.localized("Repo Maker"), systemImage: "shippingbox") {
					_isShowingRepoMaker = true
				}
			}
		} label: {
			Image(systemName: "line.3.horizontal.decrease")
				.accessibilityLabel(String.localized("Options"))
		}
	}

	// MARK: - Selection Methods
	private var _deletableSources: [AltSource] {
		_filteredSources.filter { source in
			guard let url = source.sourceURL else { return true }
			return !RyukSignAPI.isPremiumSource(url)
		}
	}

	private func toggleSelection(for source: AltSource) {
		// Don't allow selecting premium sources
		if let url = source.sourceURL, RyukSignAPI.isPremiumSource(url) { return }
		if _selectedSources.contains(source) {
			_selectedSources.remove(source)
		} else {
			_selectedSources.insert(source)
		}
	}

	private var areAllSourcesSelected: Bool {
		let all = Set(_deletableSources)
		return !all.isEmpty && _selectedSources == all
	}

	private func selectAllSources() {
		if areAllSourcesSelected {
			_selectedSources.removeAll()
		} else {
			_selectedSources = Set(_deletableSources)
		}
	}

	private func deleteSelectedSources() {
		// Premium sources can only be removed via Reset Premium.
		let sources = _selectedSources.filter { source in
			source.sourceURL.map { !RyukSignAPI.isPremiumSource($0) } ?? true
		}
		Confirmation.delete(Array(sources), isBulk: true) {
			withAnimation {
				_selectedSources.removeAll()
				_isEditMode = false
			}
		}
	}

	// MARK: - Navigation Handler
	private func _openPendingRoute(_ route: AppRoute?) {
		guard route == .updates else { return }
		let hasOpenPage = _activeIndividualSource != nil || _collection != nil || _isShowingHiddenApps
		_activeIndividualSource = nil
		_collection = nil
		_isShowingHiddenApps = false
		// Pushing during the pop leaves an empty page behind
		DispatchQueue.main.asyncAfter(deadline: .now() + (hasOpenPage ? 0.6 : 0.1)) {
			_openAllRepositories()
		}
	}

	private func _openAllRepositories() {
		if _collections.home != .all { _shouldNavigateToAllRepos = true }
	}

	private func handlePendingNavigation(_ pendingNavigation: AppNavigationManager.PendingAppNavigation?) {
		guard let navigation = pendingNavigation else { return }

		if let activeSource = _activeIndividualSource {
			if let repository = viewModel.sources[activeSource],
			   appExistsInRepository(appId: navigation.appId, repository: repository) {
				// Already in the right source — let it handle scrolling.
				return
			} else {
				_activeIndividualSource = nil

				// Let the source close before opening All Repositories.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
					_openAllRepositories()
				}
				return
			}
		}

		if !_homeShows(navigation) { _openAllRepositories() }
	}

	/// The default view opens apps of its own sources itself
	private func _homeShows(_ navigation: AppNavigationManager.PendingAppNavigation) -> Bool {
		let sources: [AltSource] = switch _collections.home {
		case .list: []
		case .all: _nonExcludedSources
		case .favorites: _collections.favoriteSources(_sources)
		case .group(let id): _collections.group(id)?.resolve(_sources) ?? []
		}
		return sources.contains { navigation.sourceIdentifier == nil || $0.identifier == navigation.sourceIdentifier }
	}

	private func appExistsInRepository(appId: String, repository: ASRepository) -> Bool {
		for app in repository.apps {
			if app.currentUniqueId == appId {
				return true
			}
		}
		return false
	}
}

struct NoRepositoriesView: View {
	let onAdd: () -> Void

	var body: some View {
		NBContentUnavailable(
			String.localized("No Repositories"),
			systemImage: TabEnum.sources.icon,
			description: .localized("Get started by adding your first repository.")
		) {
			Button(action: onAdd) {
				NBButton(String.localized("Add Source"), style: .text)
			}
		}
	}
}

// MARK: - Routes
extension SourcesView {
	private enum Collection {
		case favorites
		case group(UUID)
	}

	struct GroupEditor: Identifiable {
		let id = UUID()
		var group: SourceGroup?
		var selection: [AltSource] = []
	}
}

// MARK: - Sort
extension SourcesView {
	enum SourceSort: String, CaseIterable {
		case name, apps, added

		var title: String {
			switch self {
			case .name: .localized("Name")
			case .apps: .localized("App Count")
			case .added: .localized("Date Added")
			}
		}

		var systemImage: String {
			switch self {
			case .name: "textformat"
			case .apps: "number"
			case .added: "calendar"
			}
		}
	}
}

/// Telegram shelf at the top of Sources — same cards as Home:
/// pinned channels first (in pin order), then the rest by most
/// files. Photo, pin badge, name, file count; See All opens the
/// full Telegram page and tapping a card opens that channel.
struct TelegramChannelsShelf: View {
	/// Set when the shelf lives in the apps table header (Sources
	/// home modes), where there is no SwiftUI navigation context
	/// for NavigationLink: taps route through the owner instead.
	var onOpenChannel: ((TelegramChatSummary) -> Void)?
	var onSeeAll: (() -> Void)?
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""

	@ViewBuilder
	private func _link<Label: View>(
		chat: TelegramChatSummary?,
		@ViewBuilder content: () -> Label
	) -> some View {
		if let chat, let onOpenChannel {
			Button { onOpenChannel(chat) } label: { content() }
		} else if chat == nil, let onSeeAll {
			Button { onSeeAll() } label: { content() }
		} else {
			NavigationLink {
				if let chat {
					TelegramChatFilesView(chat: chat)
				} else {
					TelegramFilesView()
				}
			} label: { content() }
		}
	}

	private var _pinnedIds: [Int64] {
		TelegramFilesModel.parsePinnedIds(_pinnedRaw)
	}

	private var _channels: [TelegramChatSummary] {
		let byId = Dictionary(_telegram.chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let pinned = _pinnedIds.compactMap { byId[$0] }
		let rest = _telegram.chats
			.filter { !_pinnedIds.contains($0.id) }
			.sorted { $0.fileCount > $1.fileCount }
		return Array((pinned + rest).prefix(10))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(alignment: .firstTextBaseline) {
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: .localized("Telegram"))
						.font(.wasm(.title2).weight(.bold))
					Text(verbatim: .localized("Important channels — pinned first"))
						.font(.wasm(.subheadline))
						.foregroundStyle(.secondary)
				}
				Spacer()
				_link(chat: nil) {
					Text(verbatim: .localized("See All"))
						.font(.wasm(.subheadline).weight(.semibold))
						.foregroundStyle(Color.wasmSeeAll)
				}
			}
			.padding(.horizontal, 20)

			if _channels.isEmpty {
				// Loading is its own state: while the saved
				// session restores, the shelf used to claim
				// "Connect to browse" at a connected user.
				_link(chat: nil) {
					HStack(spacing: 12) {
						if _telegram.isRestoring {
							ProgressView()
								.frame(width: 40, height: 40)
						} else {
							Image(systemName: "paperplane.circle.fill")
								.font(.wasm(.largeTitle)).foregroundStyle(.blue)
						}
						VStack(alignment: .leading, spacing: 2) {
							Text(verbatim: .localized("IPAs from Telegram")).font(.wasm(.headline))
							Text(_telegram.isRestoring
							     ? String.localized("Loading channels…")
							     : _telegram.isConnected
							     ? String.localized("Pin channels to see them here")
							     : String.localized("Connect to browse channel files"))
								.font(.wasm(.subheadline)).foregroundStyle(.secondary)
						}
						Spacer()
						Image(systemName: "chevron.right").foregroundStyle(.secondary)
					}
					.padding(16)
					.homeGlass(corner: 24)
				}
				.buttonStyle(PressableStyle())
				.padding(.horizontal, 20)
			} else {
				ScrollView(.horizontal, showsIndicators: false) {
					LazyHStack(spacing: 14) {
						ForEach(_channels) { chat in
							_link(chat: chat) {
								VStack(spacing: 10) {
									ZStack(alignment: .topTrailing) {
										ChannelAvatar(chat: chat, size: 72)
										if _pinnedIds.contains(chat.id) {
											Image(systemName: "pin.fill")
												.font(.wasm(.footnote).weight(.bold))
												.foregroundStyle(.white)
												.padding(7)
												.background(Color.orange, in: Circle())
												.offset(x: 6, y: -6)
										}
									}
									Text(chat.title)
										.font(.wasm(.subheadline).weight(.semibold))
										.foregroundStyle(.primary)
										.lineLimit(1)
									Text(String(format: .localized("%d files"), chat.fileCount))
										.font(.wasm(.subheadline))
										.foregroundStyle(.secondary)
								}
								.frame(width: 132)
								.padding(.vertical, 14)
								.padding(.horizontal, 10)
								.homeGlass(corner: 28)
							}
							.buttonStyle(PressableStyle())
						}
					}
					.padding(.horizontal, 20)
					.padding(.vertical, 4)
				}
			}
		}
		.padding(.vertical, 6)
	}
}

private struct SymbolTile: View {
	let systemImage: String
	let size: CGFloat

	var body: some View {
		Image(systemName: systemImage)
			.symbolVariant(.fill)
			.font(.wasm(size: size * 0.44, weight: .medium))
			.foregroundStyle(.white)
			.frame(width: size, height: size)
			.background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: Image.appIconCornerRadius(size), style: .continuous))
	}
}
