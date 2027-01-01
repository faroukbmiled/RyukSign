//
//  SourceAppsCoordinator+Data.swift
//  RyukSign
//

import SwiftUI
import AltSourceKit
import CoreData

extension SourceAppsTableRepresentableView.Coordinator {
        // MARK: - Index Path Calculation
        
        func calculateIndexPath(for targetIndex: Int, in allApps: [(source: ASRepository, app: ASRepository.App)]) -> IndexPath {
            switch cache.sortOption {
            case .default:
                return IndexPath(row: targetIndex, section: 0)
                
            case .name:
                return calculateNameIndexPath(for: targetIndex, in: allApps)
                
            case .date:
                return calculateDateIndexPath(for: targetIndex, in: allApps)
            }
        }
        
        func calculateNameIndexPath(for targetIndex: Int, in allApps: [(source: ASRepository, app: ASRepository.App)]) -> IndexPath {
            let targetApp = allApps[targetIndex]
            let firstLetter = targetApp.app.name?.trimmingCharacters(in: .whitespacesAndNewlines).first?.uppercased() ?? "#"
            let sectionKey = firstLetter.range(of: "[A-Z]", options: .regularExpression) != nil ? firstLetter : "#"
            
            guard let sectionIndex = cache.sectionTitles.firstIndex(of: sectionKey),
                  let appsInSection = cache.groupedByName[sectionKey],
                  let rowIndex = appsInSection.firstIndex(where: {
                      $0.app.currentUniqueId == targetApp.app.currentUniqueId
                  }) else {
                return IndexPath(row: 0, section: 0)
            }
            
            return IndexPath(row: rowIndex, section: sectionIndex)
        }
        
        func calculateDateIndexPath(for targetIndex: Int, in allApps: [(source: ASRepository, app: ASRepository.App)]) -> IndexPath {
            let targetApp = allApps[targetIndex]
            let formatter = DateFormatter()
            formatter.dateFormat = "MMMM d, yyyy"
            let dateKey = formatter.string(from: targetApp.app.currentDate?.date.stripTime() ?? .distantPast)
            
            guard let sectionIndex = cache.sectionTitles.firstIndex(of: dateKey),
                  let appsInSection = cache.groupedByDate[dateKey],
                  let rowIndex = appsInSection.firstIndex(where: {
                      $0.app.currentUniqueId == targetApp.app.currentUniqueId
                  }) else {
                return IndexPath(row: 0, section: 0)
            }
            
            return IndexPath(row: rowIndex, section: sectionIndex)
        }
        
        // MARK: - Render Window

        /// Sections currently rendered and rows in the last (possibly partial) one, given `displayLimit`.
        func visibleWindow() -> (sections: Int, lastRows: Int) {
            let counts = cache.sectionRowCounts
            guard !counts.isEmpty else { return (0, 0) }

            var cum = 0
            for (i, c) in counts.enumerated() {
                if cum + c >= displayLimit {
                    let rows = displayLimit - cum
                    return rows > 0 ? (i + 1, min(rows, c)) : (i, 0)
                }
                cum += c
            }
            return (counts.count, counts.last ?? 0)
        }

        func invalidateCache(rebuildBase: Bool = true, resetWindow: Bool = true) {
            _build(rebuildBase: rebuildBase) { [weak self] in
                guard let self else { return }
                let count = self.cache.sortedApps.count
                // Cosmetic refreshes keep the scroll position
                self.displayLimit = resetWindow ? self.pageSize : min(max(self.displayLimit, self.pageSize), max(count, self.pageSize))
                self.isGrowingWindow = false

                guard let tableView = self.uiTableView else { return }
                guard tableView.window != nil else {
                    tableView.reloadData()
                    self.onUIReady?()
                    return
                }

                UIView.transition(with: tableView, duration: 0.3, options: [.transitionCrossDissolve], animations: {
                    tableView.reloadData()
                }) { [weak self] _ in
                    self?.onUIReady?()
                }
            }
        }

        func scheduleSortedAppsBuild() {
            guard !hasBuilt, generation == 0, !sources.isEmpty else { return }
            _build(rebuildBase: true) { [weak self] in
                self?.uiTableView?.reloadData()
                self?.onUIReady?()
            }
        }

        /// The old rows stay usable until the new ones are ready, only the latest build counts
        private func _build(rebuildBase: Bool, completion: @escaping () -> Void) {
            needsBase = needsBase || rebuildBase
            generation += 1
            let current = generation
            var builder = SourceAppsBuilder(
                cache: cache,
                sources: sources,
                searchText: searchText,
                sortOption: sortOption,
                sortAscending: sortAscending
            )
            if needsBase { builder.cache.clearBase() }

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                builder.build()
                let cache = builder.cache

                DispatchQueue.main.async {
                    guard let self, self.generation == current else { return }
                    self.cache = cache
                    self.needsBase = false
                    self.hasBuilt = true
                    completion()
                }
            }
        }
}

/// Works on its own copy of the lists, so the table never sees a half built one
struct SourceAppsBuilder {
    var cache: SourceAppsTableRepresentableView.Coordinator.Cache
    let sources: [ASRepository]
    let searchText: String
    let sortOption: SourceAppsView.SortOption
    let sortAscending: Bool

    mutating func build() {
        cache.clearSorted()
        cache.sortOption = sortOption
        cache.sortedApps = calculateSortedApps()
        rebuildSectionMetrics()
    }

    mutating func allAppsWithSource() -> [(source: ASRepository, app: ASRepository.App)] {
        if !cache.allApps.isEmpty {
            return cache.allApps
        }

        cache.allApps = sources.flatMap { source in
            source.apps.map { (source: source, app: $0) }
        }

        cache.searchableApps = cache.allApps.map { entry in
            let searchComponents = [
                entry.app.name,
                entry.app.description,
                entry.app.subtitle,
                entry.app.localizedDescription,
                entry.app.id // bundle identifier
            ].compactMap { $0?.lowercased() }

            return (app: entry, searchString: searchComponents.joined(separator: " "))
        }

        return cache.allApps
    }

    mutating func calculateSortedApps() -> [(source: ASRepository, app: ASRepository.App)] {
        let allApps = allAppsWithSource()

        let filtered = searchText.isEmpty ? allApps : filterBySearch(allApps)
        
        switch sortOption {
        case .default:
            clearGroupedData()
            return sortAscending ? filtered : filtered.reversed()

        case .name:
            return sortByName(filtered)

        case .date:
            return sortByDate(filtered)
        }
    }

    func filterBySearch(_ apps: [(source: ASRepository, app: ASRepository.App)]) -> [(source: ASRepository, app: ASRepository.App)] {
        let lowercaseSearch = searchText.lowercased()
        guard !lowercaseSearch.isEmpty else { return apps }

        return cache.searchableApps.compactMap { searchableApp in
            searchableApp.searchString.contains(lowercaseSearch) ? searchableApp.app : nil
        }
    }

    mutating func sortByName(_ apps: [(source: ASRepository, app: ASRepository.App)]) -> [(source: ASRepository, app: ASRepository.App)] {
        let sorted = apps.sorted { lhs, rhs in
            let n1 = lhs.app.name ?? ""
            let n2 = rhs.app.name ?? ""
            let comparison = n1.localizedCaseInsensitiveCompare(n2) == .orderedAscending
            return sortAscending ? comparison : !comparison
        }

        cache.groupedByName = Dictionary(grouping: sorted) { entry in
            let first = entry.app.name?.trimmingCharacters(in: .whitespacesAndNewlines).first?.uppercased() ?? "#"
            return first.range(of: "[A-Z]", options: .regularExpression) != nil ? first : "#"
        }

        cache.sectionTitles = cache.groupedByName.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return sortAscending ? lhs < rhs : lhs > rhs
        }

        clearDateGrouping()
        return sorted
    }

    mutating func sortByDate(_ apps: [(source: ASRepository, app: ASRepository.App)]) -> [(source: ASRepository, app: ASRepository.App)] {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM d, yyyy"

        let grouped = Dictionary(grouping: apps) {
            $0.app.currentDate?.date.stripTime() ?? .distantPast
        }

        let sortedDates = grouped.keys.sorted(by: { sortAscending ? $0 > $1 : $0 < $1 })

        // Within each day, always sort newest-first regardless of sortAscending.
        cache.groupedByDate = grouped.reduce(into: [:]) { result, pair in
            let key = formatter.string(from: pair.key)
            let sortedApps = pair.value.sorted { lhs, rhs in
                let d1 = lhs.app.currentDate?.date ?? .distantPast
                let d2 = rhs.app.currentDate?.date ?? .distantPast
                return d1 > d2
            }
            result[key] = sortedApps
        }

        cache.sectionTitles = sortedDates.map { formatter.string(from: $0) }
        cache.sectionDates = sortedDates

        let sorted = sortedDates.flatMap { date -> [(source: ASRepository, app: ASRepository.App)] in
            let key = formatter.string(from: date)
            return cache.groupedByDate[key] ?? []
        }

        clearNameGrouping()
        return sorted
    }

    mutating func clearGroupedData() {
        cache.groupedByDate = [:]
        cache.groupedByName = [:]
        cache.sectionTitles = []
    }

    mutating func clearNameGrouping() {
        cache.groupedByName = [:]
    }

    mutating func clearDateGrouping() {
        cache.groupedByDate = [:]
    }

    /// Rows per section and running offsets, so the window works across sections in O(1)
    mutating func rebuildSectionMetrics() {
        let counts: [Int]
        switch sortOption {
        case .default:
            counts = [cache.sortedApps.count]
        case .name:
            counts = cache.sectionTitles.map { cache.groupedByName[$0]?.count ?? 0 }
        case .date:
            counts = cache.sectionTitles.map { cache.groupedByDate[$0]?.count ?? 0 }
        }
        cache.sectionRowCounts = counts

        var cumulative = [Int]()
        cumulative.reserveCapacity(counts.count)
        var running = 0
        for c in counts {
            cumulative.append(running)
            running += c
        }
        cache.sectionCumulative = cumulative
    }
}
