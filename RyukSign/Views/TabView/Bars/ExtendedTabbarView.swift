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
            // UIKit crashes when a removed tab comes back, so they are only hidden
            ForEach(_tabPrefs.placedTabs, id: \.self) { placed in
                Tab(value: TabSelection.main(placed.tab)) {
                    placed.tab.barPage(extra: _tabPrefs.extraTab, sizeClass: horizontalSizeClass)
                } label: {
                    TabLabel(tab: placed.tab, status: _downloads.state, showsName: _tabPrefs.showsNames)
                }
                .badge(_badges.count(for: placed.tab, downloads: _downloads.state))
                .hidden(!_visibleDefaultTabs.contains(placed.tab))
            }

            ForEach(TabEnum.customizableTabs, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.icon, value: TabSelection.customizable(tab)) {
                    TabEnum.view(for: tab)
                }
                .customizationID("tab.\(tab.rawValue)")
                .defaultVisibility(.hidden, for: .tabBar)
                .customizationBehavior(.reorderable, for: .tabBar, .sidebar)
                .hidden(horizontalSizeClass == .compact)
            }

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
            .hidden(horizontalSizeClass == .compact)
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        .collapsesTabBar(_tabPrefs.collapses)
        .crowdedTabBar(TabBarPreferences.isCrowded(max(_tabPrefs.barTabs.count, _visibleDefaultTabs.count)), sizeClass: horizontalSizeClass)
        .sheet(isPresented: $_isAddingPresenting) {
            SourcesAddView()
                .adaptiveSheetSizing(phone: [.medium])
        }
        .onAppear {
            selectedTab = _selection(for: tabSelection.selectedTab)
        }
        .onChange(of: _tabPrefs.barTabs) { _, tabs in _show(tabs) }
        .onChange(of: tabSelection.selectedTab) { _, newValue in _follow(newValue) }
        .onReceive(tabSelection.opened, perform: _follow)
        .onChange(of: selectedTab) { _, newValue in
            if let tab = _tab(of: newValue), tabSelection.selectedTab != tab {
                tabSelection.selectedTab = tab
            }
        }
    }

    private func _follow(_ tab: TabEnum) {
        guard _tab(of: selectedTab) != tab else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            selectedTab = _selection(for: tab)
        }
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
