//
//  TabbarController.swift / ExtendedTabbarView.swift
//  feather
//
//  Created by samara on 5/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//
import SwiftUI
import CoreData
import NukeUI

@available(iOS 18, *)
struct ExtendedTabbarView: View {
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @AppStorage("Feather.tabCustomization") var customization = TabViewCustomization()
    @StateObject var viewModel = SourcesViewModel.shared

    @ObservedObject private var tabSelection = TabSelectionObserver.shared
    @ObservedObject private var _tabPrefs = TabBarPreferences.shared
    @ObservedObject private var _collections = SourceCollections.shared
    private let _badges = TabBadges()
    @ObservedObject private var _downloads = DownloadStatus.shared.bar

    @State private var _visibleDefaultTabs = TabBarPreferences.shared.barTabs

    @State private var _isAddingPresenting = false

    @State private var selectedTab: TabSelection = .main(.library)
    
    @FetchRequest(
        entity: AltSource.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
        animation: .snappy
    ) private var _sources: FetchedResults<AltSource>

    enum TabSelection: Hashable {
        case main(TabEnum)
        case customizable(TabEnum)
        case allRepositories
        case favorites
        case group(UUID)
        case source(String)
    }
        
    private var tabSelectionBinding: Binding<TabSelection> {
        Binding(
            get: { _selectableTab },
            set: { newValue in
                if newValue == _selectableTab, case .main(.sources) = newValue {
                    tabSelection.sourcesRetapped.toggle()
                }
                selectedTab = newValue
            }
        )
    }

    // UIKit aborts when the selected tab is hidden.
    private var _selectableTab: TabSelection {
        let tab: TabEnum
        switch selectedTab {
        case .main(let main): tab = main
        case _ where horizontalSizeClass != .compact: return selectedTab
        case .customizable(let customizable): tab = customizable
        case .allRepositories, .favorites, .group, .source: tab = .sources
        }
        return .main(_visibleDefaultTabs.contains(tab) ? tab : _fallbackTab)
    }

    var body: some View {
        TabView(selection: tabSelectionBinding) {
            // Only tabs that are actually on show are rendered.
            // Rendering every tab and hiding the extras still
            // counts them toward the native bar's capacity, so
            // iOS replaced the overflow with its More tab (seen
            // with Separate Tab on: 5 in bar + separate + hidden
            // extras = More). Max rendered: 5 in bar + separate.
            ForEach(_renderedTabs, id: \.self) { placed in
                // Separate-tab design: the user-picked sixth tab
                // takes the system's detached role, so iOS itself
                // puts it in a round glass button beside the bar
                // on the other side, aligned with the bar (never
                // floating above it), with the picked tab's own
                // icon, title, page and badge.
                if placed.tab == _tabPrefs.separateTab {
                    Tab(value: TabSelection.main(placed.tab), role: .search) {
                        placed.tab.barPage(sizeClass: horizontalSizeClass)
                    } label: {
                        Label(placed.tab.title, systemImage: placed.tab.roundIcon)
                    }
                    .badge(_badges.count(for: placed.tab, downloads: _downloads.state))
                } else {
                    Tab(value: TabSelection.main(placed.tab)) {
                        placed.tab.barPage(sizeClass: horizontalSizeClass)
                    } label: {
                        TabLabel(tab: placed.tab, status: _downloads.state, showsName: _tabPrefs.showsNames)
                    }
                    .badge(_badges.count(for: placed.tab, downloads: _downloads.state))
                }
            }

            ForEach(horizontalSizeClass == .compact ? [] : TabEnum.customizableTabs, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.icon, value: TabSelection.customizable(tab)) {
                    TabEnum.view(for: tab)
                }
                .customizationID("tab.\(tab.rawValue)")
                .defaultVisibility(.hidden, for: .tabBar)
                .customizationBehavior(.reorderable, for: .tabBar, .sidebar)
                .hidden(horizontalSizeClass == .compact)
            }

            if horizontalSizeClass != .compact {
            TabSection("Sources") {
                Tab(.localized("All Repositories"), systemImage: TabEnum.sources.icon, value: TabSelection.allRepositories) {
                    NavigationStack {
                        if _sources.isEmpty {
                            NoRepositoriesView { _isAddingPresenting = true }
                                .navigationTitle(.localized("All Repositories"))
                        } else {
                            _sourceApps(Array(_sources))
                        }
                    }
                }

                Tab(.localized("Favorite Apps"), systemImage: "star", value: TabSelection.favorites) {
                    NavigationStack {
                        _sourceApps(_collections.favoriteSources(_sources), title: .localized("Favorite Apps"), favoritesOnly: true)
                    }
                }

                ForEach(_collections.groups) { group in
                    Tab(group.name, systemImage: "rectangle.stack", value: TabSelection.group(group.id)) {
                        NavigationStack {
                            _sourceApps(group.resolve(_sources), title: group.name)
                        }
                    }
                }

                ForEach(_sources, id: \.identifier) { source in
                    Tab(value: TabSelection.source(source.identifier ?? "")) {
                        NavigationStack {
                            _sourceApps([source])
                        }
                    } label: {
                        _icon(source.name ?? .localized("Unknown"), iconUrl: source.iconURL)
                    }
                    .swipeActions {
                        Button(.localized("Delete"), systemImage: "trash", role: Confirmation.deleteSources.swipeRole(forOne: true)) {
                            Confirmation.delete([source])
                        }
                    }
                    // The Duo's tab rail renders repo icons as blank tinted circles.
                    .hidden(UIDevice.current.userInterfaceIdiom == .phone)
                }
            }
            .sectionActions {
                Button(.localized("Add Source"), systemImage: "plus") {
                    _isAddingPresenting = true
                }
            }
            .defaultVisibility(.hidden, for: .tabBar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        // Exactly the shrinked look (Odysseus): the separate
        // circular tab is always visible beside the bar, and
        // scrolling shrinks the bar itself to a compact capsule
        // next to it. The circle never waits for a scroll.
        .collapsesTabBar(_tabPrefs.collapses || _tabPrefs.isSeparateTabActive)
        .sheet(isPresented: $_isAddingPresenting) {
            SourcesAddView()
                .adaptiveSheetSizing(phone: [.medium])
        }
        .onAppear {
            selectedTab = _selection(for: tabSelection.selectedTab)
        }
        .onChange(of: _tabPrefs.barTabs) { _, tabs in _show(tabs) }
        .onChange(of: tabSelection.selectedTab) { _, newValue in
            guard _tab(of: selectedTab) != newValue else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                selectedTab = _selection(for: newValue)
            }
        }
        .onChange(of: selectedTab) { _, newValue in
            if let tab = _tab(of: newValue), tabSelection.selectedTab != tab {
                tabSelection.selectedTab = tab
            }
        }
    }

    /// Hard render cap: at most five regular tabs in the
    /// native bar, plus the separate tab LAST in its detached
    /// round button. Rendering a sixth regular tab (stale
    /// state, separate tab in saved order, invalid choice)
    /// is what made iOS show its More tab.
    private var _renderedTabs: [PlacedTab] {
        let separate = horizontalSizeClass == .compact ? _tabPrefs.separateTab : nil
        let regular = Array(_visibleDefaultTabs.filter { $0 != separate }
            .prefix(horizontalSizeClass == .compact ? TabBarPreferences.maxInBarTabs : TabBarPreferences.maxVisibleTabs))
        let ordered = regular + (separate.map { [$0] } ?? [])
        return ordered.compactMap { tab in _tabPrefs.placedTabs.first { $0.tab == tab } }
    }

    /// UIKit aborts when the open tab gets hidden, so it moves on first and hiding waits for that
    private func _show(_ tabs: [TabEnum]) {
        guard _visibleDefaultTabs.contains(where: { !tabs.contains($0) }) else { return _visibleDefaultTabs = tabs }

        if case .main(let tab) = selectedTab, !tabs.contains(tab) {
            let staying = _visibleDefaultTabs.filter(tabs.contains)
            let next = [tabSelection.selectedTab, _tabPrefs.resolvedLaunchTab].first(where: staying.contains) ?? staying.first
            if let next { selectedTab = .main(next) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let latest = _tabPrefs.barTabs
            if case .main(let tab) = selectedTab, !latest.contains(tab) { return _show(latest) }
            _visibleDefaultTabs = latest
        }
    }

    private var _fallbackTab: TabEnum {
        let launch = _tabPrefs.resolvedLaunchTab
        return _visibleDefaultTabs.contains(launch) ? launch : _visibleDefaultTabs.first ?? launch
    }

    private func _tab(of selection: TabSelection) -> TabEnum? {
        switch selection {
        case .main(let tab), .customizable(let tab): tab
        case .allRepositories, .favorites, .group, .source: nil
        }
    }

    private func _selection(for tab: TabEnum) -> TabSelection {
        if _visibleDefaultTabs.contains(tab) { return .main(tab) }
        return TabEnum.customizableTabs.contains(tab) ? .customizable(tab) : .main(_fallbackTab)
    }
    
    // The sidebar can open these before the Sources tab has loaded anything.
    private func _sourceApps(_ sources: [AltSource], title: String? = nil, favoritesOnly: Bool = false) -> some View {
        SourceAppsView(
            object: sources,
            viewModel: viewModel,
            onRefresh: { await viewModel.fetchSources(_sources, refresh: true) },
            title: title,
            favoritesOnly: favoritesOnly
        )
        .task { await viewModel.fetchSources(_sources) }
    }

    @ViewBuilder
    private func _icon(_ title: String, iconUrl: URL?) -> some View {
        Label {
            Text(title)
        } icon: {
            if let iconURL = iconUrl {
                LazyImage(url: iconURL) { state in
                    if let image = state.image {
                        image
                    } else {
                        standardIcon
                    }
                }
                .processors([.resize(width: 14), .circle()])
            } else {
                standardIcon
            }
        }
    }
    
    var standardIcon: some View {
        Image(systemName: "app.dashed")
    }
}
