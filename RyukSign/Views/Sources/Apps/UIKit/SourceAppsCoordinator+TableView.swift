//
//  SourceAppsCoordinator+TableView.swift
//  RyukSign
//

import SwiftUI
import AltSourceKit
import CoreData

extension SourceAppsTableRepresentableView.Coordinator {
        // MARK: - TableView DataSource
        
        func numberOfSections(in tableView: UITableView) -> Int {
            // Materialize the list + section metrics (lazy default path), then render only the windowed sections.
            _ = sortedApps
            return visibleWindow().sections
        }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            let window = visibleWindow()
            guard section < window.sections else { return 0 }
            // The last visible section may be partially rendered.
            if section == window.sections - 1 {
                return window.lastRows
            }
            return cache.sectionRowCounts[safe: section] ?? 0
        }
        
        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "AppCell", for: indexPath)

            cell.backgroundColor = .systemBackground
            cell.selectionStyle = .default

            guard let entry = getEntry(at: indexPath) else {
                cell.contentConfiguration = nil
                return cell
            }

            let isLast = indexPath.row + 1 == cache.sectionRowCounts[safe: indexPath.section]
            cell.contentConfiguration = UIHostingConfiguration {
                SourceAppsCellView(source: entry.source, app: entry.app)
                    .overlay(alignment: .bottom) {
                        if !isLast {
                            Color(uiColor: .separator)
                                .frame(height: 1)
                                .padding(.leading, 68)
                                .offset(y: 14)
                        }
                    }
            }
            .margins(.vertical, 14)

            return cell
        }
        
        // MARK: - TableView Delegate
        
        func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
            tableView.deselectRow(at: indexPath, animated: true)
            guard let entry = getEntry(at: indexPath) else { return }
            onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            // Loads more rows near the end, counted across sections
            guard !isGrowingWindow, displayLimit < cache.sortedApps.count else { return }
            let absoluteRow = (cache.sectionCumulative[safe: indexPath.section] ?? 0) + indexPath.row
            guard absoluteRow >= displayLimit - 16 else { return }

            isGrowingWindow = true
            DispatchQueue.main.async { [weak self, weak tableView] in
                guard let self, let tableView else { return }
                defer { self.isGrowingWindow = false }
                let old = self.displayLimit
                let total = self.cache.sortedApps.count
                guard old < total else { return }
                self.displayLimit = min(old + self.pageSize, total)
                // The window can add rows and sections, so reloadData extends both layouts and preserves contentOffset.
                UIView.performWithoutAnimation {
                    tableView.reloadData()
                }
            }
        }
        
        func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
            let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "SectionHeader")
            let title = getSectionTitle(for: section)

            if let headerView, headerView.gestureRecognizers?.isEmpty ?? true {
                headerView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openDates)))
                headerView.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(openDates)))
            }
            headerView?.configurationUpdateHandler = { header, state in
                header.backgroundConfiguration = PinnedHeader.background(isPinned: state.isPinned)
            }
            headerView?.contentConfiguration = UIHostingConfiguration { [opensDates = cache.hasDates] in
                HStack {
                    SectionTitle(text: title, opensDates: opensDates)
                    Spacer()
                }
            }
            .margins(.vertical, 6)

            return headerView
        }
        
        func updatePinnedTitle(_ title: PinnedTitle, in tableView: UITableView) {
            let top = tableView.contentOffset.y + tableView.adjustedContentInset.top
            let sections = Set((tableView.indexPathsForVisibleRows ?? []).map(\.section))
            let height = sections.lazy.compactMap { tableView.headerView(forSection: $0)?.bounds.height }.first ?? title.state.height
            // Sections start with padding of their own, the first row is right below the title
            let starts = sections.map { (section: $0, y: tableView.rectForRow(at: IndexPath(row: 0, section: $0)).minY - height - top) }
            let pinned = starts.filter { $0.y < 0 }.max { $0.y < $1.y }?.section
            let next = starts.filter { $0.y >= 0 }.map(\.y).min() ?? .infinity

            let state = PinnedTitle.State(
                text: pinned.map(getSectionTitle).flatMap { $0.isEmpty ? nil : $0 },
                opensDates: cache.hasDates,
                height: height,
                push: max(0, height - next)
            )
            // Whatever the bar draws is hidden in the list, in the same frame
            let show = {
                if title.state != state { title.state = state }
                sections.forEach { tableView.headerView(forSection: $0)?.contentView.alpha = $0 == pinned ? 0 : 1 }
            }
            tableView.isDragging || tableView.isDecelerating ? show() : DispatchQueue.main.async(execute: show)
        }

        func sectionIndexTitles(for tableView: UITableView) -> [String]? {
            guard cache.sortOption == .name else { return nil }
            // Only offer letters currently rendered, so an index tap can't hit an unrendered section.
            let sections = visibleWindow().sections
            return sections > 0 ? Array(cache.sectionTitles.prefix(sections)) : nil
        }
        
        func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
            cache.sectionTitles.firstIndex(of: title) ?? 0
        }
        
        func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
            // A stuck date covers the row below it
            let isOnHeader = (tableView.indexPathsForVisibleRows ?? []).contains {
                tableView.headerView(forSection: $0.section)?.frame.contains(point) == true
            }
            guard !isOnHeader, let entry = getEntry(at: indexPath) else { return nil }

            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.menu(for: entry)
            }
        }

        // MARK: - Helper Methods

        func menu(for entry: (source: ASRepository, app: ASRepository.App)) -> UIMenu {
            let app = entry.app
            let collections = SourceCollections.shared
            let sourceID = SourcesViewModel.shared.sourceID(for: entry.source)
            let versions = SourceAppActions.versions(of: app)

            let isFavorite = collections.isFavorite(app, in: entry.source)
            var top: [UIMenuElement] = [
                UIAction(
                    title: isFavorite ? .localized("Unfavorite") : .localized("Favorite"),
                    image: UIImage(systemName: isFavorite ? "star.slash" : "star")
                ) { _ in collections.toggleFavorite(app, in: entry.source) }
            ]
            if let copy = SourceAppActions.libraryCopy(of: app) {
                top.insert(contentsOf: [
                    UIAction(title: copy.downloadTitle, image: UIImage(systemName: "arrow.down.circle")) { _ in
                        SourceAppActions.download(app, from: sourceID, version: nil)
                    },
                    UIAction(title: .localized("View in Library"), image: UIImage(systemName: "square.grid.2x2")) { _ in
                        TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: copy.uuid)
                    }
                ], at: 0)
            }
            if let bundleID = app.bundleID {
                top.append(UIAction(title: .localized("View on App Store"), image: UIImage(systemName: "bag")) { _ in
                    SourceAppActions.openAppStore(bundleID)
                })
            }
            if let page = SourceAppActions.gitHubPage(of: app, in: entry.source) {
                top.append(UIAction(title: .localized("Open in GitHub"), image: UIImage(systemName: "arrow.up.forward.app")) { _ in
                    UIApplication.shared.open(page)
                })
            }
            top.append(UIMenu(
                title: .localized("Previous Versions"),
                image: UIImage(systemName: "square.and.arrow.down.on.square"),
                children: versions.map { version in
                    UIAction(title: SourceAppActions.title(of: version, in: app), image: UIImage(systemName: "arrow.down")) { _ in
                        SourceAppActions.download(app, from: sourceID, version: version)
                    }
                }
            ))
            top.append(UIMenu(
                title: .localized("Copy Download URLs"),
                image: UIImage(systemName: "list.bullet"),
                children: versions.map { version in
                    UIAction(title: SourceAppActions.title(of: version, in: app), image: UIImage(systemName: "doc.on.clipboard")) { _ in
                        SourceAppActions.copyURL(app, version: version)
                    }
                }
            ))

            guard let bundleID = app.id else { return UIMenu(children: top) }

            var bottom: [UIMenuElement] = []
            if let filter = collections.hidden.filter(hiding: app, in: entry.source) {
                bottom.append(UIAction(title: .localized("Edit Filter"), image: UIImage(systemName: "eye")) { _ in
                    SourceFilterEditorView.present(filter)
                })
            } else if collections.hidden.containsKey(of: app, in: entry.source) {
                bottom.append(UIAction(title: .localized("Unhide"), image: UIImage(systemName: "eye")) { _ in
                    collections.unhide(app, in: entry.source)
                })
            } else {
                var hide = [
                    UIAction(title: .localized("In This Source"), image: UIImage(systemName: "square.3.layers.3d.top.filled")) { _ in
                        SourceAppActions.hide(app, in: entry.source)
                    },
                    UIAction(title: .localized("In All Sources"), image: UIImage(systemName: "square.3.layers.3d")) { _ in
                        SourceAppActions.hide(app, in: nil)
                    }
                ]
                if let developer = SourceAppActions.developer(of: app) {
                    hide.append(UIAction(title: .localized("All from %@", arguments: developer), image: UIImage(systemName: "person.crop.circle.badge.xmark")) { _ in
                        SourceAppActions.hide(developer: developer, in: entry.source)
                    })
                }
                hide.append(UIAction(title: .localized("New Filter"), image: UIImage(systemName: "text.magnifyingglass")) { _ in
                    SourceAppActions.addFilter(for: app, in: entry.source)
                })
                bottom.append(UIMenu(title: .localized("Hide App"), image: UIImage(systemName: "eye.slash"), children: hide))
            }
            if let key = AppUpdateChecker.shared.key(for: app) {
                bottom.append(UIAction(
                    title: MenuAction.updateSource.title,
                    subtitle: AppUpdateChecker.shared.pinnedSource(for: key)?.name,
                    image: UIImage(systemName: MenuAction.updateSource.systemImage)
                ) { _ in UpdateSourceView.present(for: key, openedFrom: sourceID) })
                let isIgnored = SkippedUpdatesManager.shared.isIgnored(key)
                bottom.append(UIAction(
                    title: isIgnored ? .localized("Resume Updates") : .localized("Ignore Updates"),
                    image: UIImage(systemName: isIgnored ? "bell" : "bell.slash")
                ) { _ in SkippedUpdatesManager.shared.toggle(key) })
            }
            return UIMenu(children: top + [UIMenu(options: .displayInline, children: bottom)])
        }

        func getEntry(at indexPath: IndexPath) -> (source: ASRepository, app: ASRepository.App)? {
            switch cache.sortOption {
            case .default:
                return sortedApps[safe: indexPath.row]
            case .name:
                guard let sectionKey = cache.sectionTitles[safe: indexPath.section] else { return nil }
                return cache.groupedByName[sectionKey]?[safe: indexPath.row]
            case .date:
                guard let sectionKey = cache.sectionTitles[safe: indexPath.section] else { return nil }
                return cache.groupedByDate[sectionKey]?[safe: indexPath.row]
            }
        }
        
        func getSectionTitle(for section: Int) -> String {
            switch cache.sortOption {
            case .default:
                return .localized("%lld Apps", arguments: sortedApps.count)
            case .name, .date: 
                return cache.sectionTitles[safe: section] ?? ""
            }
        }
}
