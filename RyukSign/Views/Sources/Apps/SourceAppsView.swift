//
//  SourceAppsView.swift
//  RyukSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import UIKit
import CoreData
import OSLog

// MARK: - Extension: View (Enum)
extension SourceAppsView {
    enum SortOption: String, CaseIterable {
        case `default` = "default"
        case name
        case date
        
        var displayName: String {
            switch self {
            case .default:  .localized("Default")
            case .name:     .localized("Name")
            case .date:     .localized("Date")
            }
        }

        static let rawValueKey = "Feather.sortOptionRawValue"

        static var saved: Self {
            UserDefaults.standard.string(forKey: rawValueKey).flatMap(Self.init) ?? .date
        }

        var systemImage: String {
            switch self {
            case .default:  "list.bullet"
            case .name:     "textformat"
            case .date:     "calendar"
            }
        }
    }
}

// MARK: - View
struct SourceAppsView: View {
    static let sortAscendingKey = "Feather.sortAscending"

    @AppStorage(SortOption.rawValueKey) private var _sortOptionRawValue: String = SortOption.date.rawValue
    @AppStorage(sortAscendingKey) private var _sortAscending: Bool = true
    @AppStorage("Feather.sourcesShowUpdatesAsTab") private var _sourcesShowUpdatesAsTab: Bool = false
    @AppStorage(SourceTabBarView.pinsKey) private var _pinsTabs = false
    @State private var _pinnedTitle = PinnedTitle()
    @AppStorage("RyukSign.showHiddenApps") private var _showsHiddenApps = false

    @State private var _sortOption: SortOption = .default
    @State private var _selectedRoute: SourceAppRoute?
    @State private var _updateRoute: UpdateRoute?
    @State private var _scrollToAppId: String?

    @State var isLoading = true
    @State var hasLoadedOnce = false
    @State private var _searchText = ""
    @State private var _uiReadyForNavigation = false
    @State private var _isProcessingNavigation = false
    @State private var _lastProcessedNavigationId: String?
    @State private var showUpdatesOnly = false
    @State private var _selectedTab: SourceTab = .all

    enum SourceTab {
        case all
        case updates
    }
    
    @ObservedObject var appNavigationManager = AppNavigationManager.shared
    @ObservedObject private var updateChecker = AppUpdateChecker.shared
    @ObservedObject private var _collections = SourceCollections.shared

    private var _navigationTitle: String {
        if let title {
            title
        } else if object.count == 1 {
            object[0].name ?? .localized("Unknown")
        } else {
            .localized("%lld Sources", arguments: object.count)
        }
    }
    
    let object: [AltSource]
    @ObservedObject var viewModel: SourcesViewModel
    @State private var _sources: [ASRepository]?
    // Bumped only on a real repository reload — lets the table detect a data change in O(1) instead of deep-comparing [ASRepository].
    @State private var _sourcesVersion: Int = 0
    @State private var _loadGeneration = 0
    var onRefresh: (() async -> Void)?
    var isSourcesRoot = false
    var title: String?
    var favoritesOnly = false
    
    private var _updates: [AppUpdate] {
        favoritesOnly ? [] : updateChecker.updates(in: Set(object.compactMap(\.identifier)))
    }

    private var _searchedUpdates: [AppUpdate] {
        _searchText.isEmpty ? _updates : _updates.filter { $0.name.localizedCaseInsensitiveContains(_searchText) }
    }

    private var _showsEverySource: Bool {
        viewModel.sources.keys.allSatisfy { object.contains($0) || RyukSignAPI.isSourceExcluded($0.identifier ?? "") }
    }

    private var _hidesEverything: Bool {
        !_showsHiddenApps && !_collections.hidden.isEmpty
            && _sources?.allSatisfy(\.apps.isEmpty) == true
            && object.contains { viewModel.sources[$0]?.apps.isEmpty == false }
    }

    private var _listTabs: SourceTabBarView? { _pinsTabs ? nil : _tabs }

    private var _tabs: SourceTabBarView? {
        guard _sourcesShowUpdatesAsTab, !_updates.isEmpty else { return nil }
        return SourceTabBarView(selectedTab: _selectedTab, updateCount: _updates.count) { _selectedTab = $0 }
    }

    private var _showsUpdates: Bool {
        !_updates.isEmpty && (_sourcesShowUpdatesAsTab ? _selectedTab == .updates : showUpdatesOnly)
    }

    // MARK: - Body
    var body: some View {
        ZStack {
            if let sources = _sources, !sources.isEmpty {
                GeometryReader { proxy in
                    tableView(for: sources, insets: proxy.safeAreaInsets)
                        .ignoresSafeArea(edges: .vertical)
                }
                    .background(Color(.systemBackground))
                    .overlay {
                        if _hidesEverything {
                            NBContentUnavailable(
                                .localized("All Apps Hidden"),
                                systemImage: "eye.slash",
                                description: .localized("Your filters and hidden apps cover everything here.")
                            ) {
                                Button { _showsHiddenApps = true } label: { RowPill(title: .localized("Show Hidden")) }
                            }
                        }
                    }
            } else if favoritesOnly && _sources != nil && !isLoading && viewModel.isFinished {
                NBContentUnavailable(
                    .localized("No Favorite Apps"),
                    systemImage: "star",
                    description: .localized("Hold an app and choose Favorite to pin it here.")
                )
            } else if _sources == nil || isLoading || !viewModel.isFinished {
                // Loading or a load in flight — show skeleton, never the empty/error
                // state, so the mid-load window can't flash "Couldn't load apps".
                // Without a scroll view a pushed page draws under its search bar
                ScrollView { NBSkeletonList() }
                    .scrollDisabled(true)
                    .padding(.top, 16)
            } else {
                _emptyStateView
            }

            // Overlay keeps table state across switches.
            if _showsUpdates {
                SourceUpdatesView(tabs: _listTabs, updates: _searchedUpdates, sort: _sortOption, ascending: _sortAscending) { update in
                    _updateRoute = UpdateRoute(key: update.id, sourceIDs: Set(object.compactMap(\.identifier)))
                } onOpen: { candidate in
                    _selectedRoute = SourceAppRoute(source: candidate.repository, app: candidate.app)
                }
                .background(Color(.systemBackground))
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: _showsUpdates)
        .pinnedSearch(text: $_searchText, prompt: .localized("Search"), hasLargeTitle: false) {
            if _pinsTabs { _tabs }
            if PinnedHeader.isInBar, !_showsUpdates { PinnedTitleView(title: _pinnedTitle) }
        }
        .navigationTitle(_navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .legacyOpaqueNavigationBar()
        .refreshable {
            if let refreshCallback = onRefresh {
                await refreshCallback()
            }
            _load()
        }
        .toolbarTitleMenu {
            toolbarMenuContent
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    _viewMenu
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .accessibilityLabel(String.localized("Options"))
                }
            }
        }
        .onAppear(perform: handleOnAppear)
        .onChange(of: viewModel.isFinished, perform: handleViewModelFinished)
        .onChange(of: _sortOption, perform: handleSortOptionChange)
        .onChange(of: appNavigationManager.pendingAppNavigation, perform: handlePendingNavigation)
        .onChange(of: _sources, perform: handleSourcesChange)
        .onChange(of: _uiReadyForNavigation, perform: handleUIReadyChange)
        .onChange(of: _collections.hidden) { _ in _load() }
        .onChange(of: _showsHiddenApps) { _ in _load() }
        .onChange(of: object.compactMap(\.identifier)) { _ in _load() }
        .onChange(of: _collections.favoriteApps) { _ in
            if favoritesOnly { _load() }
        }
        .onChange(of: _updates.isEmpty) { isEmpty in
            if isEmpty {
                showUpdatesOnly = false
                _selectedTab = .all
            } else {
                _openPendingUpdates()
            }
        }
        .onChange(of: appNavigationManager.pendingRoute) { _ in _openPendingUpdates() }
        .onReceive(NotificationCenter.default.publisher(for: GitHubAppInfo.didLearn)) { _ in
            guard object.count == 1 else { return }
            _sources = _sources?.map(GitHubAppInfo.applyIcons)
            _sourcesVersion += 1
        }
        .onReceive(TabSelectionObserver.shared.$sourcesRetapped.dropFirst()) { _ in
            if _selectedTab != .all {
                _selectedTab = .all
            }
            if showUpdatesOnly {
                showUpdatesOnly = false
            }
        }
        .navigationDestinationIfAvailable(item: $_selectedRoute) { route in
            SourceAppsDetailView(source: route.source, app: route.app)
        }
        .navigationDestinationIfAvailable(item: $_updateRoute) { route in
            UpdatePickerView(route: route)
        }
    }

    @ViewBuilder
    private var _viewMenu: some View {
        SortPicker(selection: $_sortOption)

        if _sortOption != .default {
            SortOrderPicker(ascending: $_sortAscending)
        }

        if _sortOption == .date, !_showsUpdates, _sources?.contains(where: { $0.apps.contains { $0.currentDate != nil } }) == true {
            Button(.localized("Go to Date"), systemImage: "calendar") { _pinnedTitle.pickDate() }
        }

        Section {
            if !_updates.isEmpty && !_sourcesShowUpdatesAsTab {
                Toggle(isOn: $showUpdatesOnly) {
                    Label(.localized("Updates Only"), systemImage: "arrow.down.circle")
                }
            }
            if !_collections.hidden.isEmpty {
                Toggle(isOn: $_showsHiddenApps) {
                    Label(.localized("Show Hidden"), systemImage: "eye.circle")
                }
            }
            Button(.localized("New Filter"), systemImage: "text.magnifyingglass") {
                SourceFilterEditorView.present(SourceFilter(
                    keywords: _searchText.isEmpty ? [] : [_searchText],
                    sources: _showsEverySource ? [] : Set(object.compactMap { viewModel.sources[$0] }.map(SourceCollections.key))
                ))
            }
            if isSourcesRoot {
                SourcesHomePicker(isInMenu: true)
                    .pickerStyle(.menu)
            }
        }
    }

    // MARK: - View Builders
    
    @ViewBuilder
    private func tableView(for sources: [ASRepository], insets: EdgeInsets) -> some View {
        SourceAppsTableRepresentableView(
            tabs: _listTabs,
            pinnedTitle: _pinnedTitle,
            sources: sources,
            sourcesVersion: _sourcesVersion,
            insets: UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0),
            isCovered: _showsUpdates,
            searchText: $_searchText,
            sortOption: $_sortOption,
            sortAscending: $_sortAscending,
            scrollToAppId: $_scrollToAppId,
            onSelect: { route in
                _selectedRoute = route
            },
            onUIReady: {
                _uiReadyForNavigation = true
                handlePendingNavigationWhenReady()
            },
            onRefresh: onRefresh
        )
    }

    @ViewBuilder
    private var toolbarMenuContent: some View {
        if let sources = _sources, sources.count == 1 {
            if let url = sources[0].website {
                Button(.localized("Visit Website"), systemImage: "globe") {
                    UIApplication.open(url)
                }
            }

            if let url = sources[0].patreonURL {
                Button(.localized("Visit Patreon"), systemImage: "dollarsign.circle") {
                    UIApplication.open(url)
                }
            }
        }

        Divider()

        Button(.localized("Copy"), systemImage: "doc.on.doc") {
            guard !object.isEmpty else {
                UIAlertController.showAlertWithOk(
                    title: .localized("Error"),
                    message: .localized("No sources to copy")
                )
                return
            }
            UIPasteboard.general.string = object.map {
                $0.sourceURL!.absoluteString
            }.joined(separator: "\n")
            UIAlertController.showAlertWithOk(
                title: .localized("Success"),
                message: .localized("Sources copied to clipboard")
            )
        }
    }

    // MARK: - Event Handlers
    
    private func handleOnAppear() {
        if !hasLoadedOnce, viewModel.isFinished || object.contains(where: { viewModel.sources[$0] != nil }) {
            _load()
            hasLoadedOnce = true
        }
        _sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .default
        _ = _openPendingDetail()
        _openPendingUpdates()
    }

    private func _openPendingUpdates() {
        let showsEverything = title == nil && (object.count > 1 || viewModel.sources.count <= 1)
        guard appNavigationManager.pendingRoute == .updates, showsEverything else { return }
        guard !_updates.isEmpty else { return _finishWithoutUpdates() }
        appNavigationManager.finish(.updates)
        _selectedRoute = nil
        _updateRoute = nil
        if _sourcesShowUpdatesAsTab { _selectedTab = .updates } else { showUpdatesOnly = true }
    }
    
    private func _finishWithoutUpdates() {
        guard viewModel.isFinished, !viewModel.sources.isEmpty else { return }
        Task {
            await updateChecker.recompute()
            _updates.isEmpty ? appNavigationManager.finish(.updates) : _openPendingUpdates()
        }
    }

    private func handleViewModelFinished(_ isFinished: Bool) {
        if isFinished {
            _load()
            _openPendingUpdates()
        }
    }
    
    private func handleSortOptionChange(_ newValue: SortOption) {
        _sortOptionRawValue = newValue.rawValue
    }
    
    private func handleSourcesChange(_ sources: [ASRepository]?) {
        guard sources != nil, !isLoading else { return }

        if appNavigationManager.pendingAppNavigation != nil && !_isProcessingNavigation {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                handlePendingNavigationWhenReady()
            }
        }
    }
    
    private func handleUIReadyChange(_ isReady: Bool) {
        if isReady && appNavigationManager.pendingAppNavigation != nil && !_isProcessingNavigation {
            handlePendingNavigationWhenReady()
        }
    }
    
    // MARK: - Navigation Handling
    
    private func _openPendingDetail() -> Bool {
        guard let navigation = appNavigationManager.pendingAppNavigation, navigation.opensDetail else { return false }

        for source in object where navigation.sourceIdentifier.map({ $0 == source.identifier }) ?? true {
            guard
                let repository = viewModel.sources[source],
                let app = repository.apps.first(where: { $0.currentUniqueId == navigation.appId })
            else { continue }

            appNavigationManager.clearPendingNavigation()
            _selectedTab = .all
            showUpdatesOnly = false
            _selectedRoute = SourceAppRoute(source: repository, app: app)
            return true
        }
        return false
    }

    private func handlePendingNavigation(_ pendingNavigation: AppNavigationManager.PendingAppNavigation?) {
        guard let navigation = pendingNavigation, !_openPendingDetail() else { return }
        
        if _lastProcessedNavigationId == navigation.navigationId && _isProcessingNavigation {
            return
        }
        
        let shouldHandle: Bool
        if let sourceId = navigation.sourceIdentifier {
            shouldHandle = object.contains { $0.identifier == sourceId }
        } else {
            shouldHandle = object.count >= 1
        }
        
        if shouldHandle {
            _lastProcessedNavigationId = navigation.navigationId
            _isProcessingNavigation = true
            
            if _sources != nil && !isLoading && _uiReadyForNavigation {
                processNavigation(navigation)
            }
        } else {
            _isProcessingNavigation = false
        }
    }
    
    private func handlePendingNavigationWhenReady() {
        guard let navigation = appNavigationManager.pendingAppNavigation,
              !_isProcessingNavigation,
              _lastProcessedNavigationId != navigation.navigationId else {
            return
        }
        
        _lastProcessedNavigationId = navigation.navigationId
        _isProcessingNavigation = true
        processNavigation(navigation)
    }
    
    private func processNavigation(_ navigation: AppNavigationManager.PendingAppNavigation) {
        guard !_searchText.isEmpty || _scrollToAppId != navigation.appId else {
            _isProcessingNavigation = false
            return
        }
        
        _searchText = ""
        _scrollToAppId = navigation.appId
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if self._isProcessingNavigation && self._scrollToAppId == navigation.appId {
                self._isProcessingNavigation = false
                AppNavigationManager.shared.clearPendingNavigation()
            }
        }
    }
    
    // MARK: - Empty / Error State

    @ViewBuilder
    private var _emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text(.localized("Couldn't load apps"))
                .font(.headline)
            Text(.localized("The source returned no data. If this is a premium source, your access may have expired or failed to authenticate."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Task {
                    if let refreshCallback = onRefresh {
                        await refreshCallback()
                    }
                    _load()
                }
            } label: {
                Text(.localized("Retry"))
                    .fontWeight(.medium)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(40)
    }

    // MARK: - Data Loading

    private func _load() {
        isLoading = true
        _uiReadyForNavigation = false

        let repositories = object.compactMap { viewModel.sources[$0] }
        let hidden = _showsHiddenApps ? HiddenApps() : _collections.hidden
        let favorites = favoritesOnly ? _collections.favoriteApps : nil
        _loadGeneration += 1
        let generation = _loadGeneration

        Task { @MainActor in
            let loadedSources = await Task.detached(priority: .userInitiated) {
                SourceCollections.visible(repositories, hidden: hidden, favorites: favorites)
            }.value
            guard generation == _loadGeneration else { return }
            Logger.misc.info("SourceAppsView _load: \(loadedSources.count, privacy: .public)/\(object.count, privacy: .public) repositories available")
            _sources = loadedSources
            _sourcesVersion += 1

            withAnimation(.easeIn(duration: 0.2)) {
                isLoading = false
            }
        }
    }

    struct SourceAppRoute: Identifiable, Hashable {
        let source: ASRepository
        let app: ASRepository.App
        let id: String = UUID().uuidString
    }
}

extension View {
    @ViewBuilder
    func legacyOpaqueNavigationBar() -> some View {
        if #unavailable(iOS 26) {
            self.toolbarBackground(.visible, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        if #available(iOS 17, *) {
            self.navigationDestination(item: item, destination: destination)
        } else {
            self.navigationDestination(isPresented: Binding(
                get: { item.wrappedValue != nil },
                set: { if !$0 { item.wrappedValue = nil } }
            )) {
                if let value = item.wrappedValue {
                    destination(value)
                }
            }
        }
    }

    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

struct SortPicker: View {
    @Binding var selection: SourceAppsView.SortOption

    var body: some View {
        Picker(.localized("Sort by"), selection: $selection) {
            ForEach(SourceAppsView.SortOption.allCases, id: \.self) { option in
                Label(option.displayName, systemImage: option.systemImage).tag(option)
            }
        }
    }
}

struct SortOrderPicker: View {
    @Binding var ascending: Bool

    var body: some View {
        Picker(.localized("Order"), selection: $ascending) {
            Label(.localized("Ascending"), systemImage: "arrow.up").tag(true)
            Label(.localized("Descending"), systemImage: "arrow.down").tag(false)
        }
    }
}
