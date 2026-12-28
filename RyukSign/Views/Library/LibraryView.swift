//
//  ContentView.swift
//  RyukSign
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews
import NimbleExtensions

// MARK: - View
struct LibraryView: View {
    @ObservedObject private var tabSelection = TabSelectionObserver.shared
    @ObservedObject private var _updateChecker = AppUpdateChecker.shared
    @AppStorage("RyukSign.libraryShowsUpdates") private var _showsUpdates = true
    @State private var _updateRoute: UpdateRoute?
    @State private var _isHistoryPresenting = false
    
    @State private var _selectedInfoAppPresenting: AnyApp?
    @State private var _selectedSigningAppPresenting: AnyApp?
    @State private var _isDownloadingPresenting = false
    
    // MARK: Selection State
    @State private var _selectedAppUUIDs: Set<String> = []
    @State private var _editMode: EditMode = .inactive
    @State private var _batchRequest: BatchRequest?

    @State private var _searchText = ""
    @State private var _selectedScope: Scope = .all
    @AppStorage("RyukSign.librarySort") private var _sortRaw = ""
    @State private var _sizes: [String: Int64] = [:]
    /// Signature (signed + date) each cached size was measured for,
    /// so a re-signed/updated app at the same UUID gets re-measured
    /// instead of keeping its old size chip and size-sort position.
    @State private var _sizeSignatures: [String: String] = [:]
    @State private var _expiringOnly = false

    @State private var scrollProxy: ScrollViewProxy?
    
    @Namespace private var _namespace
    
    // MARK: Fetch
    @FetchRequest(
        entity: Signed.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Signed.sortIndex, ascending: true)],
        animation: .snappy
    ) private var _signedApps: FetchedResults<Signed>

    @FetchRequest(
        entity: Imported.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Imported.sortIndex, ascending: true)],
        animation: .snappy
    ) private var _importedApps: FetchedResults<Imported>
    
    // MARK: Computed Properties
    private var filteredSignedApps: [Signed] {
        _sorted(_signedApps.filter(_matches))
    }
    
    private var filteredImportedApps: [Imported] {
        _sorted(_importedApps.filter(_matches))
    }

    private var _canReorder: Bool {
        // Reorder rewrites sortIndex for the visible rows only, so
        // it is only safe when a section shows all of its apps:
        // no search, manual sort, and no subset filter (Updates /
        // Expiring). Signed/Imported scope alone is fine — that
        // section still lists every app of its kind.
        _searchText.isEmpty && _sortRaw.isEmpty
            && _selectedScope != .updates && !_expiringOnly
    }

    private func _matches(_ app: AppInfoPresentable) -> Bool {
        if _expiringOnly, !_isExpiring(app) { return false }
        if _selectedScope == .updates, _update(for: app) == nil { return false }
        let query = _searchText.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || (app.name?.localizedCaseInsensitiveContains(query) ?? false)
    }

    private func _update(for app: AppInfoPresentable) -> AppUpdate? {
        _updateChecker.update(for: app).flatMap { $0.libraryUUID == app.uuid ? $0 : nil }
    }
    
    private var shouldShowSignedSection: Bool {
        _selectedScope != .imported
    }
    
    private var shouldShowImportedSection: Bool {
        _selectedScope != .signed
    }
    
    private var _totalCount: Int { _signedApps.count + _importedApps.count }
    private var _updatesCount: Int {
        ((Array(_signedApps) as [AppInfoPresentable]) + (Array(_importedApps) as [AppInfoPresentable])).filter { _update(for: $0) != nil }.count
    }
    private var _expiringCount: Int { _signedApps.filter { _isExpiring($0) }.count }

    private func _isExpiring(_ app: AppInfoPresentable) -> Bool {
        guard app.isSigned, let cert = Storage.shared.getCertificate(from: app) else { return false }
        if cert.revoked { return true }
        guard let expiration = cert.expiration else { return false }
        return expiration.timeIntervalSinceNow < 30 * 24 * 3600
    }

    private var _sortLabel: String {
        if _sortRaw == Self._updatesFirst { return .localized("Updates First") }
        return _sort?.label ?? .localized("Manual")
    }

    // MARK: Body
    var body: some View {
        NBNavigationView(.localized("Library")) {
            mainContent
                .tabPage()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if _editMode.isEditing {
                            HStack(spacing: 12) {
                                Button("Done") {
                                    withAnimation {
                                        _editMode = .inactive
                                        _selectedAppUUIDs.removeAll()
                                    }
                                }
                                Button(action: selectAllApps) {
                                    Text("Select All")
                                }
                            }
                        } else {
                            Button("Edit") {
                                withAnimation {
                                    _editMode = .active
                                }
                            }
                        }
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        if !_editMode.isEditing {
                            Menu {
                                importMenuActions
                            } label: {
                                Image(systemName: "plus")
                                    .accessibilityLabel(String.localized("Add"))
                            }
                        }
                    }

                }
                .safeAreaInset(edge: .bottom) {
                    if _editMode.isEditing {
                        selectionActionBar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .environment(\.editMode, $_editMode)
                .sheet(item: $_updateRoute) { route in
                    NavigationStack {
                        UpdatePickerView(route: route)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(.localized("Done")) { _updateRoute = nil }
                                }
                            }
                    }
                }
                .sheet(isPresented: $_isHistoryPresenting) {
                    NavigationStack {
                        InstallHistoryView()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(.localized("Done")) { _isHistoryPresenting = false }
                                }
                            }
                    }
                }
                .sheet(item: $_selectedInfoAppPresenting) { app in
                    LibraryInfoView(app: app.base)
                }
                .fullScreenCover(item: $_batchRequest, onDismiss: InstallCleanup.flush) { request in
                    BatchSignView(apps: request.apps, mode: request.mode)
                }
                .fullScreenCover(item: $_selectedSigningAppPresenting) { app in
                    SigningView(app: app.base)
                        .compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
                }
                .urlImportAlert(isPresented: $_isDownloadingPresenting)
                .onChange(of: _editMode) { mode in
                    if mode == .inactive {
                        _selectedAppUUIDs.removeAll()
                    }
                }
                .task(id: _sizeTaskID) {
                    await _loadSizes()
                }
        }
    }
    
    // MARK: Main Content View
    @ViewBuilder
    private var mainContent: some View {
        ScrollViewReader { proxy in
            NBListAdaptable {
                appsListContent
            }
            .searchable(text: $_searchText, placement: .platform())
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                scrollProxy = proxy
            }
            .onChange(of: tabSelection.highlightedAppUUID) { newUUID in
                if let uuid = newUUID {
                    withAnimation(.easeInOut(duration: 0.5)) {
                        proxy.scrollTo(uuid, anchor: .center)
                    }
                }
            }
        }
    }
    
    // MARK: Apps List Content
    @ViewBuilder
    private var appsListContent: some View {
        // Filtered once per render: the computed properties re-sort
        // on every access and the sections/empty check each read them.
        let signed = filteredSignedApps
        let imported = filteredImportedApps

        Section {
            // One row, not three: in the regular-size grid the
            // header stays a single cell instead of three columns,
            // and the summary/filter/sort stack keeps its spacing.
            VStack(alignment: .leading, spacing: 10) {
                _summaryHeader
                _filterChips
                _sortRow
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 2, trailing: 0))

        if signed.isEmpty && imported.isEmpty {
            // A row under the header, not an overlay: the summary
            // cards and filter chips stay visible and tappable so
            // an empty Updates/Expiring filter is never a dead end,
            // and nothing is drawn over the header.
            Section {
                emptyStateView
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            if !signed.isEmpty, shouldShowSignedSection {
                signedAppsSection(signed)
            }

            if !imported.isEmpty, shouldShowImportedSection {
                importedAppsSection(imported)
            }
        }
    }
    
    private func _cell(for app: AppInfoPresentable) -> some View {
        LibraryCellView(
            app: app,
            selectedInfoAppPresenting: $_selectedInfoAppPresenting,
            selectedSigningAppPresenting: $_selectedSigningAppPresenting,
            selectedAppUUIDs: $_selectedAppUUIDs,
            isHighlighted: app.uuid == tabSelection.highlightedAppUUID,
            update: _showsUpdates || _selectedScope == .updates ? _update(for: app) : nil,
            onUpdate: _startUpdate,
            onSelectMore: { _beginSelection(with: app) },
            size: app.uuid.flatMap { _sizes[$0] }
        )
    }

    private func _startUpdate(_ update: AppUpdate) {
        if !_updateChecker.autoUpdate(update) {
            _updateRoute = UpdateRoute(key: update.id, sourceIDs: nil)
        }
    }

    // MARK: Signed Apps Section
    @ViewBuilder
    private func signedAppsSection(_ apps: [Signed]) -> some View {
        let selectedSignedCount = apps.filter { app in
            guard let uuid = app.uuid else { return false }
            return _selectedAppUUIDs.contains(uuid)
        }.count

        let sectionTitle = _editMode.isEditing && selectedSignedCount > 0
            ? .localized("%lld selected", arguments: selectedSignedCount)
            : "\(apps.count) • " + .localized("Ready to install")

        NBSection(
            .localized("Signed"),
            secondary: sectionTitle,
            systemName: "signature"
        ) {
            ForEach(apps, id: \.uuid) { app in
                _cell(for: app)
                    .compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
                    .id(app.uuid)
            }
            .onMove(perform: _canReorder ? _moveSignedApps : nil)
        }
    }

    // MARK: Imported Apps Section
    @ViewBuilder
    private func importedAppsSection(_ apps: [Imported]) -> some View {
        let selectedImportedCount = apps.filter { app in
            guard let uuid = app.uuid else { return false }
            return _selectedAppUUIDs.contains(uuid)
        }.count

        let sectionTitle = _editMode.isEditing && selectedImportedCount > 0
            ? .localized("%lld selected", arguments: selectedImportedCount)
            : "\(apps.count) • " + .localized("Waiting to be signed")

        NBSection(
            .localized("Imported"),
            secondary: sectionTitle,
            systemName: "square.and.arrow.down"
        ) {
            ForEach(apps, id: \.uuid) { app in
                _cell(for: app)
                    .compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
                    .id(app.uuid)
            }
            .onMove(perform: _canReorder ? _moveImportedApps : nil)
        }
    }


    // MARK: Summary / Filters / Sort
    private var _summaryHeader: some View {
        HStack(spacing: 10) {
            _summaryCard(count: _totalCount, label: .localized("Apps"), color: .primary,
                         selected: _selectedScope == .all && !_expiringOnly) {
                _expiringOnly = false; _selectedScope = .all
            }
            _summaryCard(count: _updatesCount, label: .localized("Updates"), color: .accentColor,
                         selected: _selectedScope == .updates && !_expiringOnly) {
                _expiringOnly = false; _selectedScope = .updates
            }
            // Expiring is a filter of its own (no chip below matches
            // it), so its card carries the selected state.
            _summaryCard(count: _expiringCount, label: .localized("Expiring"), color: .orange,
                         selected: _expiringOnly) {
                _selectedScope = .signed; _expiringOnly = true
            }
        }
    }

    private func _summaryCard(count: Int, label: String, color: Color, selected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { action() }
        } label: {
            VStack(spacing: 2) {
                Text("\(count)")
                    .font(.title2.bold())
                    .monospacedDigit()
                    .foregroundStyle(color)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .wasmGlassButton(corner: 18, emphasized: selected)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var _filterChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Scope.allCases, id: \.self) { scope in
                        let selected = _selectedScope == scope && !_expiringOnly
                        Button {
                            withAnimation { _expiringOnly = false; _selectedScope = scope }
                        } label: {
                            Label(scope.displayName, systemImage: scope.systemImage)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(selected ? Color.accentColor : .primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .wasmGlassButton(corner: 14, emphasized: selected)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(scope)
                    }
                }
                // Ring stroke sits on the chip edge; keep it and the
                // glass from clipping against the scroll bounds.
                .padding(.vertical, 2)
            }
            // The selected chip can start off-screen (large text,
            // long localized labels, Updates chosen from a card).
            .onAppear { proxy.scrollTo(_selectedScope, anchor: .center) }
            .onChange(of: _selectedScope) { scope in
                withAnimation { proxy.scrollTo(scope, anchor: .center) }
            }
        }
    }

    private var _sortRow: some View {
        Menu {
            Picker(.localized("Sort By"), selection: $_sortRaw) {
                Label(.localized("Manual"), systemImage: "hand.draw").tag("")
                Label(.localized("Updates First"), systemImage: "arrow.down.circle").tag(Self._updatesFirst)
                ForEach(ItemSortOption.allCases) { option in
                    Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
                }
            }
            .pickerStyle(.menu)
            Section {
                Toggle(isOn: $_showsUpdates) {
                    Label(.localized("Show Updates"), systemImage: "arrow.down.circle")
                }
            }
            Section {
                Button(.localized("History"), systemImage: "clock") {
                    _isHistoryPresenting = true
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text(verbatim: .localized("Sorted by %@", arguments: _sortLabel))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
                Spacer()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            // Full-width, finger-sized tap target: caption text
            // alone was a ~20pt row and the spacer was dead space.
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    // MARK: Empty State View
    @ViewBuilder
    private var emptyStateView: some View {
        // Every empty reason gets its own message: an empty Signed
        // scope or Expiring filter used to fall through to the
        // branded "No Apps / import your first IPA" view even with
        // a full library behind the filter.
        if !_searchText.isEmpty {
            NBContentUnavailable(
                .localized("No Results"),
                systemImage: "magnifyingglass",
                description: .localized("No apps match your search.")
            ) { _showAllButton }
        } else if _expiringOnly {
            NBContentUnavailable(
                .localized("No Expiring Certificates"),
                systemImage: "checkmark.shield",
                description: .localized("No signed app certificate is revoked, expired, or expiring within 30 days.")
            ) { _showAllButton }
        } else if _selectedScope == .updates {
            NBContentUnavailable(
                .localized("Up to Date"),
                systemImage: "checkmark.circle",
                description: .localized("No newer version in your sources.")
            ) { _showAllButton }
        } else if _totalCount == 0 {
            _noAppsView
        } else if _selectedScope == .signed {
            NBContentUnavailable(
                .localized("No Signed Apps"),
                systemImage: "signature",
                description: .localized("Apps you sign or install show up here.")
            ) { _showAllButton }
        } else {
            NBContentUnavailable(
                .localized("No Imported Apps"),
                systemImage: "square.and.arrow.down",
                description: .localized("Apps you import will appear here.")
            ) { _showAllButton }
        }
    }

    private var _showAllButton: some View {
        Button {
            withAnimation {
                _searchText = ""
                _expiringOnly = false
                _selectedScope = .all
            }
        } label: {
            Text(.localized("Show All"))
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .wasmGlassButton(corner: 16)
        }
        .buttonStyle(.borderless)
    }

    private var _noAppsView: some View {
        VStack(spacing: 16) {
            Image(systemName: "w.square.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text(.localized("No Apps"))
                .font(.title2.bold())
            Text(.localized("Get started by importing your first IPA file."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Menu {
                importMenuActions
            } label: {
                Label(.localized("Import"), systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .wasmGlassButton(corner: 16)
            }
        }
        .padding(32)
    }
    
    // MARK: Selection Action Bar
    @ViewBuilder
    private var selectionActionBar: some View {
        let selection = selectedApps().filter { !AppOffload.shared.contains($0) }
        let canSign = selection.contains { !$0.isSigned }
        let canInstall = !selection.isEmpty && selection.allSatisfy { $0.isSigned }

        HStack(spacing: 10) {
            if canInstall {
                _actionButton(.localized("Install"), systemImage: "square.and.arrow.down") {
                    _startBatch(.install)
                }
            } else {
                _actionButton(.localized("Sign"), systemImage: "signature", isDisabled: !canSign) {
                    _startBatch(.sign)
                }
                _actionButton(.localized("Sign & Install"), systemImage: "square.and.arrow.down.on.square", isDisabled: !canSign) {
                    _startBatch(.signAndInstall)
                }
            }

            Button(role: .destructive) {
                bulkDeleteSelectedApps()
            } label: {
                Image(systemName: "trash")
                    .accessibilityLabel(String.localized("Delete"))
                    .font(.body.weight(.medium))
                    .foregroundStyle(.red)
                    .frame(width: 48, height: 40)
                    .wasmGlassButton(corner: 14)
                    .opacity(_selectedAppUUIDs.isEmpty ? 0.35 : 1)
            }
            .buttonStyle(.borderless)
            .disabled(_selectedAppUUIDs.isEmpty)
        }
        .padding(12)
        // Surface, not button: the bar itself is not tappable, and
        // interactive glass here reacted to touches meant for the
        // buttons inside it.
        .wasmGlassSurface(corner: 24)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .reportsBottomBarHeight()
    }

    @ViewBuilder
    private func _actionButton(
        _ title: String,
        systemImage: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let disabled = isDisabled || _selectedAppUUIDs.isEmpty
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .wasmGlassButton(corner: 14)
                // Clear glass has no disabled look of its own; the
                // old borderedProminent style dimmed automatically.
                .opacity(disabled ? 0.35 : 1)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
    }

    // MARK: Import Menu Actions
    @ViewBuilder
    private var importMenuActions: some View {
        Button(.localized("Import from Files"), systemImage: "folder") {
            FR.importAppsFromFiles()
        }
        Button(.localized("Import from URL"), systemImage: "globe") {
            Presentation.afterDismiss { _isDownloadingPresenting = true }
        }
    }
}

// MARK: - Extension: Batch
extension LibraryView {
    struct BatchRequest: Identifiable {
        let id = UUID()
        let apps: [AppInfoPresentable]
        let mode: BatchJobRunner.Mode
    }

    private func selectedApps() -> [AppInfoPresentable] {
        getAllApps().filter { app in
            guard let uuid = app.uuid else { return false }
            return _selectedAppUUIDs.contains(uuid)
        }
    }

    private func _beginSelection(with app: AppInfoPresentable) {
        guard let uuid = app.uuid else { return }

        withAnimation {
            _editMode = .active
            _selectedAppUUIDs = [uuid]
        }
    }

    private func _startBatch(_ mode: BatchJobRunner.Mode) {
        let apps = selectedApps().filter { !AppOffload.shared.contains($0) }
        guard !apps.isEmpty else { return }

        Confirmation.start(mode, apps) {
            _batchRequest = BatchRequest(apps: apps, mode: mode)
            _endSelection()
        }
    }
}

// MARK: - Extension: Reorder
extension LibraryView {
    private func _moveSignedApps(from source: IndexSet, to destination: Int) {
        var apps = filteredSignedApps
        apps.move(fromOffsets: source, toOffset: destination)

        for (index, app) in apps.enumerated() {
            app.sortIndex = Int32(index)
        }
        Storage.shared.saveContext()
    }

    private func _moveImportedApps(from source: IndexSet, to destination: Int) {
        var apps = filteredImportedApps
        apps.move(fromOffsets: source, toOffset: destination)

        for (index, app) in apps.enumerated() {
            app.sortIndex = Int32(index)
        }
        Storage.shared.saveContext()
    }
}

// MARK: - Extension: Bulk Delete
extension LibraryView {
    private func bulkDeleteSelectedApps() {
        Confirmation.delete(selectedApps(), isBulk: true, then: _endSelection)
    }

    private func _endSelection() {
        withAnimation {
            _selectedAppUUIDs.removeAll()
            _editMode = .inactive
        }
    }
    
    private func getAllApps() -> [AppInfoPresentable] {
        var allApps: [AppInfoPresentable] = []

        if shouldShowSignedSection {
            allApps.append(contentsOf: filteredSignedApps)
        }

        if shouldShowImportedSection {
            allApps.append(contentsOf: filteredImportedApps)
        }

        return allApps
    }

    private var areAllAppsSelected: Bool {
        let allUUIDs = Set(getAllApps().compactMap { $0.uuid })
        // Subset, not equality: apps selected before a filter hid
        // them still count as selected, and Select All must toggle
        // the visible rows without dropping the hidden selection.
        return !allUUIDs.isEmpty && allUUIDs.isSubset(of: _selectedAppUUIDs)
    }

    private func selectAllApps() {
        let allUUIDs = Set(getAllApps().compactMap { $0.uuid })
        if areAllAppsSelected {
            _selectedAppUUIDs.subtract(allUUIDs)
        } else {
            _selectedAppUUIDs.formUnion(allUUIDs)
        }
    }
}

// MARK: - Extension: View (Sort)
extension LibraryView {
    private struct SortableApp<T: AppInfoPresentable>: SortableItem {
        let app: T
        let sortSize: Int64
        var sortName: String { app.name ?? "" }
        var sortDate: Date { app.date ?? .distantPast }
    }

    private static let _updatesFirst = "updatesFirst"

    private var _sort: ItemSortOption? {
        ItemSortOption(rawValue: _sortRaw)
    }

    private func _sorted<T: AppInfoPresentable>(_ apps: [T]) -> [T] {
        if _sortRaw == Self._updatesFirst {
            let updatable = apps.filter { _update(for: $0) != nil }
            return updatable + apps.filter { _update(for: $0) == nil }
        }
        guard let sort = _sort else { return apps }
        return apps
            .map { SortableApp(app: $0, sortSize: $0.uuid.flatMap { _sizes[$0] } ?? 0) }
            .sorted(by: sort.comparator())
            .map(\.app)
    }

    /// Identity of everything a size chip depends on. The old
    /// count-only task id missed same-count changes (delete + add,
    /// imported -> signed) and never refreshed a changed app.
    private var _sizeTaskID: String {
        let apps: [AppInfoPresentable] = Array(_signedApps) + Array(_importedApps)
        return apps.map { _sizeSignature(for: $0) }.joined(separator: ",")
    }

    private func _sizeSignature(for app: AppInfoPresentable) -> String {
        "\(app.uuid ?? "")|\(app.isSigned)|\(app.date?.timeIntervalSince1970 ?? 0)"
    }

    private func _loadSizes() async {
        let apps: [AppInfoPresentable] = Array(_signedApps) + Array(_importedApps)
        let currentUUIDs = Set(apps.compactMap { $0.uuid })
        // Prune deleted apps so the caches cannot grow forever or
        // resurrect a size for a reused UUID.
        _sizes = _sizes.filter { currentUUIDs.contains($0.key) }
        _sizeSignatures = _sizeSignatures.filter { currentUUIDs.contains($0.key) }

        let stale = apps.compactMap { app -> (String, String, URL)? in
            guard let uuid = app.uuid else { return nil }
            let signature = _sizeSignature(for: app)
            guard _sizes[uuid] == nil || _sizeSignatures[uuid] != signature,
                  let dir = Storage.shared.getUuidDirectory(for: app) else { return nil }
            return (uuid, signature, dir)
        }
        guard !stale.isEmpty else { return }

        let sizes = await Task.detached(priority: .userInitiated) {
            stale.reduce(into: [String: Int64]()) { $0[$1.0] = FileManager.default.allocatedSize(at: $1.2) }
        }.value
        // The library may have changed while measuring; only keep
        // results whose signature still matches the live app.
        let liveApps: [AppInfoPresentable] = Array(_signedApps) + Array(_importedApps)
        let live = Dictionary(
            liveApps.compactMap { app in app.uuid.map { ($0, _sizeSignature(for: app)) } },
            uniquingKeysWith: { first, _ in first }
        )
        for (uuid, signature, _) in stale where live[uuid] == signature {
            if let size = sizes[uuid] {
                _sizes[uuid] = size
                _sizeSignatures[uuid] = signature
            }
        }
    }

    enum Scope: CaseIterable {
        case all
        case signed
        case imported
        case updates
        
        var displayName: String {
            switch self {
            case .all: return .localized("All")
            case .signed: return .localized("Signed")
            case .imported: return .localized("Imported")
            case .updates: return .localized("Updates")
            }
        }

        var systemImage: String {
            switch self {
            case .all: "square.grid.2x2"
            case .signed: "signature"
            case .imported: "square.and.arrow.down"
            case .updates: "arrow.down.circle"
            }
        }
    }
}
