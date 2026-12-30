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
    @Environment(\.verticalSizeClass) var verticalSizeClass

    /// Phone landscape is compact-height even when its width
    /// class turns regular (Plus/Max): the bar keeps the
    /// phone set — in-bar tabs plus the separate circle —
    /// and never grows sidebar-only tabs on rotation. Pages
    /// still receive the real horizontal class via barPage.
    private var _isCompactBar: Bool {
        horizontalSizeClass == .compact || verticalSizeClass == .compact
    }
    @AppStorage("Feather.tabCustomization") var customization = TabViewCustomization()
    // Not observed: every catalog publish used to re-evaluate
    // the whole TabView. SourceAppsView observes it itself.
    private let viewModel = SourcesViewModel.shared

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
        sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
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
                if newValue == _selectableTab, case .main(.home) = newValue {
                    tabSelection.homeRetapped.toggle()
                }
                withAnimation(WasmMotion.tab) {
                    selectedTab = newValue
                }
            }
        )
    }

    // UIKit aborts when the selected tab is hidden.
    private var _selectableTab: TabSelection {
        let tab: TabEnum
        switch selectedTab {
        case .main(let main): tab = main
        case _ where !_isCompactBar: return selectedTab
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
            // Identity includes the separate role: with the plain
            // tab identity, toggling Separate Tab kept the same
            // UIKit tab and its role never changed on screen.
            ForEach(_renderedTabs) { rendered in
                let placed = rendered.placed
                // Separate-tab design: the user-picked tab takes
                // the system's detached role, so iOS itself puts
                // it in a round glass button beside the bar on
                // the other side, aligned with the bar (never
                // floating above it), always visible, with the
                // picked tab's own icon, title, page and badge.
                // iOS 27 put the search role back inside the bar
                // (v5.7 looked unchanged there); its prominent
                // role is the detached circle for any tab.
                if rendered.isSeparate, #available(iOS 27.0, *) {
                    Tab(value: TabSelection.main(placed.tab), role: .prominent) {
                        placed.tab.barPage(sizeClass: horizontalSizeClass)
                    } label: {
                        // Same filled-when-selected glyph as
                        // the in-bar tabs (TabLabel).
                        Label {
                            Text(placed.tab.title)
                        } icon: {
                            Image(systemName: placed.tab.roundIcon)
                                .symbolVariant(tabSelection.selectedTab == placed.tab ? .fill : .none)
                        }
                    }
                    .badge(_badges.count(for: placed.tab, downloads: _downloads.state))
                } else if rendered.isSeparate {
                    Tab(value: TabSelection.main(placed.tab), role: .search) {
                        placed.tab.barPage(sizeClass: horizontalSizeClass)
                    } label: {
                        // Same filled-when-selected glyph as
                        // the in-bar tabs (TabLabel).
                        Label {
                            Text(placed.tab.title)
                        } icon: {
                            Image(systemName: placed.tab.roundIcon)
                                .symbolVariant(tabSelection.selectedTab == placed.tab ? .fill : .none)
                        }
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

            ForEach(_isCompactBar ? [] : TabEnum.customizableTabs, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.icon, value: TabSelection.customizable(tab)) {
                    TabEnum.view(for: tab)
                }
                .customizationID("tab.\(tab.rawValue)")
                .defaultVisibility(.hidden, for: .tabBar)
                .customizationBehavior(.reorderable, for: .tabBar, .sidebar)
                .hidden(_isCompactBar)
            }

            if !_isCompactBar {
            TabSection("Sources") {
                Tab(String.localized("All Repositories"), systemImage: TabEnum.sources.icon, value: TabSelection.allRepositories) {
                    NavigationStack {
                        if _sources.isEmpty {
                            NoRepositoriesView { _isAddingPresenting = true }
                                .navigationTitle(String.localized("All Repositories"))
                        } else {
                            _sourceApps(Array(_sources))
                        }
                    }
                }

                Tab(String.localized("Favorite Apps"), systemImage: "star", value: TabSelection.favorites) {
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
                        _icon(source.name ?? String.localized("Unknown"), iconUrl: source.iconURL)
                    }
                    .swipeActions {
                        Button(String.localized("Delete"), systemImage: "trash", role: Confirmation.deleteSources.swipeRole(forOne: true)) {
                            Confirmation.delete([source])
                        }
                    }
                    // The Duo's tab rail renders repo icons as blank tinted circles.
                    .hidden(UIDevice.current.userInterfaceIdiom == .phone)
                }
            }
            .sectionActions {
                Button(String.localized("Add Source"), systemImage: "plus") {
                    _isAddingPresenting = true
                }
            }
            .defaultVisibility(.hidden, for: .tabBar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        // The separate circular tab is always visible beside
        // the bar; the circle never waits for a scroll. The
        // bar itself only minimizes while scrolling when the
        // user turned Shrink While Scrolling on — forcing it
        // whenever Separate Tab was active collapsed the bar
        // to the selected tab alone, which read as the other
        // tabs vanishing.
        .collapsesTabBar(_tabPrefs.collapses)
        .sheet(isPresented: $_isAddingPresenting) {
            SourcesAddView()
                .adaptiveSheetSizing(phone: [.medium])
        }
        .onAppear {
            selectedTab = _selection(for: tabSelection.selectedTab)
        }
        .onChange(of: _tabPrefs.barTabs) { _, tabs in _show(tabs) }
        .onChange(of: _tabPrefs.separateTabEnabled) { _, _ in _syncSeparate() }
        .onChange(of: _tabPrefs.separateTabChoice) { _, _ in _syncSeparate() }
        .onChange(of: tabSelection.selectedTab) { _, newValue in
            guard _tab(of: selectedTab) != newValue else { return }
            withAnimation(WasmMotion.tab) {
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
    private struct RenderedTab: Identifiable {
        let placed: PlacedTab
        let isSeparate: Bool
        var id: String { "\(placed.tab.rawValue)-\(placed.index)-\(isSeparate ? "separate" : "bar")" }
    }

    private var _renderedTabs: [RenderedTab] {
        let separate = _isCompactBar ? _tabPrefs.separateTab : nil
        // Held copy delays hiding the open tab (UIKit aborts
        // otherwise), but the separate tab is appended from
        // preferences regardless, so a stale held copy can
        // never make the circle disappear.
        let source = _visibleDefaultTabs
        let regular = Array(source.filter { $0 != separate }
            .prefix(_isCompactBar ? TabBarPreferences.maxInBarTabs : TabBarPreferences.maxVisibleTabs))
        let ordered = regular + (separate.map { [$0] } ?? [])
        return ordered.compactMap { tab in
            _tabPrefs.placedTabs.first { $0.tab == tab }
                .map { RenderedTab(placed: $0, isSeparate: tab == separate) }
        }
    }

    /// Separate toggle/choice applies at once, not after leaving
    /// Settings: move selection off a tab that leaves the bar,
    /// then publish the new bar set immediately.
    private func _syncSeparate() {
        let tabs = _tabPrefs.barTabs
        if case .main(let tab) = selectedTab, !tabs.contains(tab) {
            selectedTab = .main(tabs.first ?? _tabPrefs.resolvedLaunchTab)
        }
        _visibleDefaultTabs = tabs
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
