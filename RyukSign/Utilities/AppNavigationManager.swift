//
//  AppNavigationManager.swift
//  RyukSign
//

import Foundation
import SwiftUI
import Combine

// MARK: - App Navigation Manager
class AppNavigationManager: ObservableObject {
    static let shared = AppNavigationManager()
    
    @Published var pendingAppNavigation: PendingAppNavigation?
    @Published private(set) var pendingRoute: AppRoute?
    /// What's New Try It / Previous Versions: an exact
    /// Settings page (with optional anchor focus) to open
    /// once the Settings tab is up. SettingsView consumes it.
    @Published private(set) var pendingSettingsRoute: SettingsRoute?
    /// Notification deep links: one source, or one Telegram channel.
    @Published var pendingSourceID: String?
    @Published var pendingTelegramChatID: Int64?
    
    private var navigationTimer: Timer?
    private var _routeTimeout: DispatchWorkItem?
    private var lastNavigationTime: Date = .distantPast
    private let navigationDebounceInterval: TimeInterval = 1.0
    
    private init() {}
    
    struct PendingAppNavigation: Equatable {
        let appId: String
        let appName: String
        let sourceIdentifier: String?
        var opensDetail = false
        let navigationId: String = UUID().uuidString
        let timestamp: Date = Date()
        
        static func == (lhs: PendingAppNavigation, rhs: PendingAppNavigation) -> Bool {
            return lhs.appId == rhs.appId
        }
    }
    
    func navigateToApp(appId: String, appName: String, sourceIdentifier: String? = nil, opensDetail: Bool = false) {
        let now = Date()
        guard now.timeIntervalSince(lastNavigationTime) > navigationDebounceInterval else {
            return
        }
        
        lastNavigationTime = now
        
        clearPendingNavigation()
        
        pendingAppNavigation = PendingAppNavigation(
            appId: appId,
            appName: appName,
            sourceIdentifier: sourceIdentifier,
            opensDetail: opensDetail
        )
        
        TabSelectionObserver.shared.open(.sources)
        
        navigationTimer?.invalidate()
        navigationTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: false) { [weak self] _ in
            self?.clearPendingNavigation()
        }
    }

    /// Repositories may still be loading, so the page that can show the route picks it up when it's ready
    func open(_ route: AppRoute, in tab: TabEnum) {
        // Cleared first, so asking for the same one again counts as a change
        _routeTimeout?.cancel()
        pendingRoute = nil

        let selection = TabSelectionObserver.shared
        let switchesTab = selection.presentedTab != tab && (selection.selectedTab != tab || selection.presentedTab != nil)
        selection.open(tab)
        // A push during the tab switch gets dropped, and a sheet takes longer to settle
        let delay = TabBarPreferences.shared.barTabs.contains(tab) ? 0.5 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + (switchesTab ? delay : 0)) { [self] in
            pendingRoute = route
            let timeout = DispatchWorkItem { [self] in finish(route) }
            _routeTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
        }
    }

    /// Opens Sources, then the exact source (SourcesView picks it up).
    func openSource(_ sourceID: String) {
        pendingSourceID = nil
        TabSelectionObserver.shared.open(.sources)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pendingSourceID = sourceID }
    }

    /// Opens Sources, then Telegram at the exact channel.
    func openTelegram(chatID: Int64) {
        pendingTelegramChatID = nil
        TabSelectionObserver.shared.open(.sources)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pendingTelegramChatID = chatID }
    }

    func finish(_ route: AppRoute) {
        if pendingRoute == route { pendingRoute = nil }
    }

    /// Opens Settings, then the exact page. Called only after
    /// the What's New card's dismissal animation has finished,
    /// so navigation never fights the card for frames.
    func openSettings(_ route: SettingsRoute) {
        pendingSettingsRoute = nil
        let selection = TabSelectionObserver.shared
        let switchesTab = selection.presentedTab != .settings
            && (selection.selectedTab != .settings || selection.presentedTab != nil)
        selection.open(.settings)
        let delay = TabBarPreferences.shared.barTabs.contains(.settings) ? 0.5 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + (switchesTab ? delay : 0.1)) { [self] in
            pendingSettingsRoute = route
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [self] in
                if pendingSettingsRoute == route { pendingSettingsRoute = nil }
            }
        }
    }

    func finishSettingsRoute(_ route: SettingsRoute) {
        if pendingSettingsRoute == route { pendingSettingsRoute = nil }
    }

    func navigationCompletedSuccessfully() {
        clearPendingNavigation()
    }
    
    func clearPendingNavigation() {
        pendingAppNavigation = nil
        navigationTimer?.invalidate()
        navigationTimer = nil
    }
    
    func forceNavigateToApp(appId: String, appName: String, sourceIdentifier: String? = nil) {
        clearPendingNavigation()
        navigateToApp(appId: appId, appName: appName, sourceIdentifier: sourceIdentifier)
    }
}
