//
//  SourceAppsTableView.swift
//  RyukSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import CoreData

// MARK: - Representable
struct SourceAppsTableRepresentableView: UIViewRepresentable {
    let tabs: SourceTabBarView?
    let pinnedTitle: PinnedTitle
    let sources: [ASRepository]
    let sourcesVersion: Int
    let insets: UIEdgeInsets
    let isCovered: Bool
    @Binding var searchText: String
    @Binding var sortOption: SourceAppsView.SortOption
    @Binding var sortAscending: Bool
    @Binding var scrollToAppId: String?
    let onSelect: (SourceAppsView.SourceAppRoute) -> Void
    let onUIReady: (() -> Void)?
    let onRefresh: (() async -> Void)?
    
    func makeUIView(context: Context) -> UITableView {
        let tableView = TopAnchoredTableView(frame: .zero, style: .plain)
        if PinnedHeader.isInBar {
            tableView.onLayout = { [weak coordinator = context.coordinator, pinnedTitle] in coordinator?.updatePinnedTitle(pinnedTitle, in: $0) }
        }
        configureTableView(tableView, context: context)
        pinnedTitle.pickDate = { [weak coordinator = context.coordinator] in coordinator?.pickDate() }
        context.coordinator.news = _news
        setupTableHeader(tableView, context: context)
        setupRefreshControl(tableView, context: context)
        animateTableView(tableView, context: context)
        return tableView
    }
    
    func configureTableView(_ tableView: UITableView, context: Context) {
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "AppCell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "SectionHeader")

        tableView.isPrefetchingEnabled = false
        tableView.estimatedRowHeight = 80
        tableView.rowHeight = UITableView.automaticDimension

        tableView.contentInsetAdjustmentBehavior = .never
        tableView.backgroundColor = .clear
        tableView.sectionFooterHeight = 0
        tableView.separatorStyle = .none

    }
    
    private var _news: [ASRepository.News] {
        if sources.count == 1 { return sources[0].news ?? [] }
        guard UserDefaults.standard.object(forKey: "RyukSign.sourcesCombinedNews") as? Bool ?? true else { return [] }

        var seen = Set<String>()
        let all = sources.flatMap { $0.news ?? [] }.filter { seen.insert($0.id).inserted }
        let newest = all.sorted { ($0.date?.date ?? .distantPast) > ($1.date?.date ?? .distantPast) }.prefix(15)
        return newest.reversed()
    }

    func setupTableHeader(_ tableView: UITableView, context: Context) {
        let coordinator = context.coordinator
        let header = SourceListHeader(tabs: tabs, news: coordinator.news)
        coordinator.headerHost.rootView = header

        let height = header.height
        guard coordinator.headerHeight != height else { return }
        coordinator.headerHeight = height

        // The table has no width yet while it's being made
        DispatchQueue.main.async {
            let view = coordinator.headerHost.view!
            view.backgroundColor = .clear
            view.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: height)
            tableView.tableHeaderView = height > 0 ? view : nil
        }
    }
    
    func setupRefreshControl(_ tableView: UITableView, context: Context) {
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(
            context.coordinator,
            action: #selector(Coordinator.handleRefresh(_:)),
            for: .valueChanged
        )
        tableView.refreshControl = refreshControl
        context.coordinator.refreshControl = refreshControl
    }
    
    func animateTableView(_ tableView: UITableView, context: Context) {
        tableView.alpha = 0
        
        UIView.transition(with: tableView, duration: 0.5, options: [.transitionCrossDissolve], animations: {
            tableView.alpha = 1
        }, completion: { _ in
            context.coordinator.onUIReady?()
        })
    }
    
    func updateUIView(_ tableView: UITableView, context: Context) {
        let coordinator = context.coordinator
        coordinator.uiTableView = tableView
        coordinator.onUIReady = onUIReady
        coordinator.onRefresh = onRefresh
        (tableView as? TopAnchoredTableView)?.isCovered = isCovered
        if tableView.contentInset != insets {
            tableView.contentInset = insets
            tableView.verticalScrollIndicatorInsets = insets
        }

        let changes = detectChanges(coordinator: coordinator)
        if changes.sourcesChanged { coordinator.news = _news }
        setupTableHeader(tableView, context: context)

        coordinator.sources = sources
        coordinator.sourcesVersion = sourcesVersion

        if changes.searchChanged {
            coordinator.updateSearchText(searchText)
        }

        coordinator.sortOption = sortOption
        coordinator.sortAscending = sortAscending

        if changes.needsReload {
            // Rebuild the heavy base cache only when repositories change; tab/sort/
            // search/filter reuse it. Reset the render window only when the list
            // changed, so cosmetic refreshes keep scroll position.
            coordinator.invalidateCache(
                rebuildBase: changes.sourcesChanged,
                resetWindow: changes.listChanged || changes.searchChanged
            )
        } else if !changes.hasChanges {
            DispatchQueue.main.async {
                coordinator.onUIReady?()
            }
        }

        if let scrollId = scrollToAppId {
            coordinator.scrollToApp(withId: scrollId)

            DispatchQueue.main.async {
                self.scrollToAppId = nil
            }
        }
    }
    
    func detectChanges(coordinator: Coordinator) -> (hasChanges: Bool, searchChanged: Bool, needsReload: Bool, sourcesChanged: Bool, listChanged: Bool) {
        // O(1) version check — avoids deep-comparing [ASRepository] value structs (O(N) main-thread stall on 100k+ apps).
        let sourcesChanged = coordinator.sourcesVersion != sourcesVersion
        let searchChanged = coordinator.searchText != searchText
        let sortOptionChanged = coordinator.sortOption != sortOption
        let sortDirectionChanged = coordinator.sortAscending != sortAscending
        let needsReload = sourcesChanged || sortOptionChanged || sortDirectionChanged
        let hasChanges = needsReload || searchChanged

        return (hasChanges, searchChanged, needsReload, sourcesChanged, sortOptionChanged || sortDirectionChanged)
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(
            sources: sources,
            sourcesVersion: sourcesVersion,
            searchText: searchText,
            sortOption: sortOption,
            sortAscending: sortAscending,
            onSelect: onSelect,
            onRefresh: onRefresh
        )
    }
}

// MARK: - Representable Extension: Coordinator
extension SourceAppsTableRepresentableView {
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var sources: [ASRepository]
        var sourcesVersion: Int = 0
        var searchText: String
        var sortOption: SourceAppsView.SortOption
        var sortAscending: Bool
        let onSelect: (SourceAppsView.SourceAppRoute) -> Void
        var onUIReady: (() -> Void)?
        var onRefresh: (() async -> Void)?
        var refreshControl: UIRefreshControl?

        var news: [ASRepository.News] = []
        let headerHost = UIHostingController(rootView: SourceListHeader(tabs: nil, news: []))
        var headerHeight: CGFloat = 0

        weak var uiTableView: UITableView?
        
        struct Cache {
            var sortOption = SourceAppsView.SortOption.default
            var allApps: [(source: ASRepository, app: ASRepository.App)] = []
            var sortedApps: [(source: ASRepository, app: ASRepository.App)] = []
            var searchableApps: [(app: (source: ASRepository, app: ASRepository.App), searchString: String)] = []
            var groupedByName: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
            var groupedByDate: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
            var sectionTitles: [String] = []
            var sectionDates: [Date] = []
            // Rows per section + running offset before each; drives the cross-section render window.
            var sectionRowCounts: [Int] = []
            var sectionCumulative: [Int] = []

            var hasDates: Bool { sectionDates.contains { $0 != .distantPast } }

            /// Clears the heavy base arrays; rebuild only when repositories change.
            mutating func clearBase() {
                allApps = []
                searchableApps = []
            }

            mutating func clearSorted() {
                sortedApps = []
                groupedByName = [:]
                groupedByDate = [:]
                sectionTitles = []
                sectionDates = []
                sectionRowCounts = []
                sectionCumulative = []
            }
        }
        
        var cache = Cache()
        var highlightState = HighlightState()
        var searchWorkItem: DispatchWorkItem?
        var generation = 0
        var hasBuilt = false
        var needsBase = true

        // Incremental render window for the flat (.default) list: render a page,
        // grow on scroll — keeps reloadData/tab-switches cheap on huge sources.
        // Sectioned (.name/.date) lists stay fully rendered.
        let pageSize = 200
        var displayLimit = 200
        var isGrowingWindow = false
        
        struct HighlightState {
            var currentCell: UITableViewCell?
            var currentIndexPath: IndexPath?
            var timer: Timer?
            var isScrolling = false
            
            mutating func clear() {
                timer?.invalidate()
                timer = nil
                
                if let cell = currentCell {
                    UIView.animate(withDuration: 0.2) {
                        cell.backgroundColor = .systemBackground
                    }
                }
                
                currentCell = nil
                currentIndexPath = nil
            }
        }
        
        // MARK: - Initialization
        
        init(
            sources: [ASRepository],
            sourcesVersion: Int,
            searchText: String,
            sortOption: SourceAppsView.SortOption,
            sortAscending: Bool,
            onSelect: @escaping (SourceAppsView.SourceAppRoute) -> Void,
            onRefresh: (() async -> Void)? = nil
        ) {
            self.sources = sources
            self.searchText = searchText
            self.sortOption = sortOption
            self.sortAscending = sortAscending
            self.onSelect = onSelect
            self.onRefresh = onRefresh
            self.sourcesVersion = sourcesVersion
            super.init()

            if sortOption != .default {
                invalidateCache()
            }
        }
        
        @objc func handleRefresh(_ refreshControl: UIRefreshControl) {
            Task { @MainActor in
                // Keep the refresh control pinned to the top during refresh.
                if let tableView = self.uiTableView {
                    tableView.setContentOffset(CGPoint(x: 0, y: tableView.contentOffset.y), animated: false)
                }

                if let onRefresh = self.onRefresh {
                    await onRefresh()
                }
                self.invalidateCache()

                await Task.yield()
                refreshControl.endRefreshing()
            }
        }
        
        // MARK: - Computed Properties
        
        var sortedApps: [(source: ASRepository, app: ASRepository.App)] {
            // Never build synchronously on main — the flatten+sort over 100k+ apps is
            // the tab-open freeze. If cold, schedule off-main and return what we have;
            // the build reloads the table when it lands.
            scheduleSortedAppsBuild()
            return cache.sortedApps
        }

        // MARK: - Search Handling

        func updateSearchText(_ newSearchText: String) {
            searchWorkItem?.cancel()

            if newSearchText.isEmpty {
                self.searchText = newSearchText
                invalidateCache(rebuildBase: false)
                return
            }

            let workItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.searchText = newSearchText
                    self.invalidateCache(rebuildBase: false)
                }
            }

            searchWorkItem = workItem
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.2, execute: workItem)
        }
        
        // MARK: - Scrolling & Highlighting
        
        func scrollToApp(withId appId: String) {
            guard let tableView = uiTableView, !highlightState.isScrolling else { return }
            
            highlightState.isScrolling = true
            highlightState.clear()
            
            let allApps = sortedApps
            
            guard let targetIndex = allApps.firstIndex(where: { $0.app.currentUniqueId == appId }) else {
                highlightState.isScrolling = false
                retryScrollAfterDelay(appId: appId)
                return
            }
            
            let indexPath = calculateIndexPath(for: targetIndex, in: allApps)

            // Grow the window to the target row before scrolling — targetIndex is the flattened position displayLimit measures.
            if targetIndex >= displayLimit {
                displayLimit = min(targetIndex + pageSize, allApps.count)
            }

            tableView.reloadData()
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.performScroll(to: indexPath, in: tableView)
            }
        }
        
        // MARK: - Dates

        @objc func openDates(_ gesture: UIGestureRecognizer) {
            let isHold = gesture is UILongPressGestureRecognizer
            guard gesture.state == (isHold ? .began : .ended), cache.hasDates, let header = gesture.view as? UITableViewHeaderFooterView else { return }
            if isHold { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            pickDate(from: header)
        }

        func pickDate(from header: UITableViewHeaderFooterView? = nil) {
            guard let tableView = uiTableView else { return }
            let visible = Set((tableView.indexPathsForVisibleRows ?? []).map(\.section)).sorted()
            let section = visible.first { header == nil || tableView.headerView(forSection: $0) === header }
            let days = cache.sectionDates.filter { $0 != .distantPast }
            guard let picker = SourceDatePicker(days: days, current: section.flatMap { cache.sectionDates[safe: $0] }, onPick: { [weak self] in
                self?.scroll(to: $0)
            }) else { return }

            let top = (header ?? section.flatMap(tableView.headerView))?.frame.minY ?? tableView.contentOffset.y + tableView.adjustedContentInset.top
            picker.popoverPresentationController?.sourceView = tableView
            picker.popoverPresentationController?.sourceRect = CGRect(x: 20, y: top, width: 140, height: 34)
            Presentation.afterDismiss { UIApplication.topViewController()?.present(picker, animated: true) }
        }

        private func scroll(to day: Date) {
            guard let section = cache.sectionDates.firstIndex(of: day), let tableView = uiTableView else { return }
            displayLimit = max(displayLimit, min((cache.sectionCumulative[safe: section] ?? 0) + pageSize, cache.sortedApps.count))
            tableView.reloadData()

            let first = IndexPath(row: 0, section: section)
            tableView.scrollToRow(at: first, at: .top, animated: false)
            guard PinnedHeader.isInBar else { return }

            // Just far enough for the bar to take over the title
            tableView.layoutIfNeeded()
            let height = tableView.headerView(forSection: section)?.bounds.height ?? 0
            let insets = tableView.adjustedContentInset
            let end = tableView.contentSize.height + insets.bottom - tableView.bounds.height
            tableView.contentOffset.y = min(tableView.rectForRow(at: first).minY - height - insets.top + 1, max(end, -insets.top))
        }

        func retryScrollAfterDelay(appId: String) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self else { return }
                if self.sortedApps.firstIndex(where: { $0.app.currentUniqueId == appId }) != nil {
                    self.scrollToApp(withId: appId)
                } else {
                    AppNavigationManager.shared.clearPendingNavigation()
                }
            }
        }
        
        func performScroll(to indexPath: IndexPath, in tableView: UITableView) {
            guard tableView.numberOfSections > indexPath.section,
                  tableView.numberOfRows(inSection: indexPath.section) > indexPath.row else {
                highlightState.isScrolling = false
                AppNavigationManager.shared.clearPendingNavigation()
                return
            }
            
            tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
            highlightState.currentIndexPath = indexPath
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.highlightCell(at: indexPath)
                self?.highlightState.isScrolling = false
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    AppNavigationManager.shared.navigationCompletedSuccessfully()
                }
            }
        }
        
        func highlightCell(at indexPath: IndexPath) {
            guard let tableView = uiTableView,
                  let cell = tableView.cellForRow(at: indexPath) else { return }
            
            highlightState.clear()
            highlightState.currentIndexPath = indexPath
            highlightState.currentCell = cell
            
            UIView.animate(withDuration: 0.3, animations: {
                cell.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.3)
            }) { [weak self] _ in
                self?.highlightState.timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                    self?.highlightState.clear()
                }
            }
        }
        
    }
}

/// Keeps a list that is at the top there when the header above it changes height
struct SourceListHeader: View {
    let tabs: SourceTabBarView?
    let news: [ASRepository.News]

    var height: CGFloat { (tabs == nil ? 0 : SourceTabBarView.height) + (news.isEmpty ? 0 : 161) }

    var body: some View {
        VStack(spacing: 0) {
            tabs
            if !news.isEmpty { SourceNewsView(news: news).frame(height: 161) }
        }
        .ignoresSafeArea()
    }
}

private final class TopAnchoredTableView: UITableView {
    var onLayout: ((UITableView) -> Void)?
    var isCovered = false { didSet { if isCovered != oldValue { connectToPage(isCovered: isCovered) } } }
    private var _top: CGFloat = 0

    /// iOS 16 adds the bars to the height of rows measured below them
    override var safeAreaInsets: UIEdgeInsets { .zero }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            connectToPage(isCovered: isCovered)
        }
    }

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        let wasAtTop = contentOffset.y <= 1 - _top
        _top = adjustedContentInset.top
        if wasAtTop, !isTracking, !isDecelerating { contentOffset.y = -_top }
    }
}
