//
//  TabbarView.swift
//  feather
//
//  Created by samara on 23.03.2025.
//
import SwiftUI

struct TabbarView: View {
    // @ObservedObject (not @StateObject) so we share DownloadButtonView's instance
    @ObservedObject private var tabSelection = TabSelectionObserver.shared
    @ObservedObject private var _tabPrefs = TabBarPreferences.shared
    @Environment(\.horizontalSizeClass) private var _sizeClass
    private let _badges = TabBadges()
    @ObservedObject private var _downloads = DownloadStatus.shared.bar

    // This TabView resets every page when a tab comes or goes, so changes wait until Settings is left
    @State private var _heldTabs = TabBarPreferences.shared.placedBarTabs

    private var _tabs: [PlacedTab] {
        tabSelection.selectedTab == .settings ? _heldTabs : _tabPrefs.placedBarTabs
    }

    private var tabSelectionBinding: Binding<TabEnum> {
        Binding(
            get: { _tabs.contains { $0.tab == tabSelection.selectedTab } ? tabSelection.selectedTab : _tabPrefs.resolvedLaunchTab },
            set: { newValue in
                if newValue == tabSelection.selectedTab && newValue == .sources {
                    tabSelection.sourcesRetapped.toggle()
                }
                if newValue == tabSelection.selectedTab && newValue == .home {
                    tabSelection.homeRetapped.toggle()
                }
                tabSelection.selectedTab = newValue
            }
        )
    }

    var body: some View {
        TabView(selection: tabSelectionBinding) {
            // Never render more than five: a sixth regular tab
            // is exactly what makes iOS show its More tab.
            ForEach(Array(_tabs.prefix(TabBarPreferences.maxInBarTabs)), id: \.self) { placed in
                placed.tab.barPage(sizeClass: _sizeClass)
                    .environmentObject(tabSelection)
                    .tabItem {
                        TabLabel(tab: placed.tab, status: _downloads.state, showsName: _tabPrefs.showsNames)
                    }
                    .badge(_badges.count(for: placed.tab, downloads: _downloads.state))
                    .tag(placed.tab)
            }
        }
        .onChange(of: tabSelection.selectedTab) { _ in _heldTabs = _tabPrefs.placedBarTabs }
    }
}
