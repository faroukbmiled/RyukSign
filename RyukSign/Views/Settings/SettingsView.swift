//
//  SettingsView.swift
//  RyukSign
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews
import UIKit
import Darwin
import IDeviceSwift

// MARK: - View
struct SettingsView: View {
    /// Set when presented from Home's profile button: no profile
    /// header at all in that presentation (changing the picture
    /// stays available as a normal "Profile Picture" row), the
    /// duplicate "Settings" title is dropped, and a Close button
    /// sits in the toolbar.
    var onClose: (() -> Void)?
    @AppStorage(Storage.selectedCertificateKey) private var _storedSelectedCert: String = ""
    @State private var _showProfileEditor = false
    @State private var _showEditHome = false
    @State private var _showEditSections = false
    @AppStorage("RyukSign.settings.sectionOrder") private var _sectionOrderRaw = ""
    @ObservedObject private var _tunnel = BuiltInTunnel.shared
    @ObservedObject private var _selfUpdate = SelfUpdateManager.shared
    @Environment(\.horizontalSizeClass) private var _sizeClass

    // MARK: Fetch
    @FetchRequest(
        entity: CertificatePair.entity(),
        sortDescriptors: CertificatePair.sortDescriptors,
        animation: .snappy
    ) private var _certificates: FetchedResults<CertificatePair>

    private var selectedCertificate: CertificatePair? {
        _certificates.selected(_storedSelectedCert)
    }


    @State private var _search = ""
    @State private var _route: SettingsRoute? = SettingsRoute(page: .about)
    @State private var _linkedRoute: SettingsRoute?
    @ObservedObject private var _navigation = AppNavigationManager.shared

    private var _pageMatches: [SettingsPage] {
        // Section titles are searchable too: "Tools" must
        // surface Converter and Repo Maker, not No Results.
        let byTitle = SettingsPage.allCases.filter { $0.title.localizedCaseInsensitiveContains(_search) }
        let bySection = Self.defaultSectionIDs
            .filter { Self.sectionTitle($0).localizedCaseInsensitiveContains(_search) }
            .flatMap { Self.sectionPages($0) }
        var seen = Set<SettingsPage>()
        return (byTitle + bySection).filter { seen.insert($0).inserted }
    }

    private var _settingMatches: [(page: SettingsPage, title: String)] {
        SettingsPage.allCases.flatMap { page in
            page.settings
                .filter { $0.localizedCaseInsensitiveContains(_search) }
                .map { (page, $0) }
        }
    }
    
    // MARK: Body
    var body: some View {
        _content
            .sheet(isPresented: $_showProfileEditor) {
                WasmProfileEditorView()
            }
            .sheet(isPresented: $_showEditHome) {
                EditHomeView()
            }
            .sheet(isPresented: $_showEditSections) {
                EditSettingsSectionsView(orderRaw: $_sectionOrderRaw)
            }
            .onAppear { _openPendingRoute(); _openPendingSettingsRoute() }
            // Regular-width landscape swaps the stack for the
            // split view (and back): carry the open page over
            // instead of landing on the default About page.
            .onChange(of: _sizeClass) { newClass in
                if newClass == .regular, let linked = _linkedRoute {
                    _route = linked
                } else if newClass != .regular, let route = _route,
                          route.page != .about || _linkedRoute != nil {
                    _linkedRoute = route
                }
            }
            .onChange(of: _navigation.pendingRoute) { _ in _openPendingRoute() }
            .onChange(of: _navigation.pendingSettingsRoute) { _ in _openPendingSettingsRoute() }
    }

    /// What's New Try It / Previous Versions land here: open
    /// the exact Settings page (anchor focus rides along).
    private func _openPendingSettingsRoute() {
        guard let route = _navigation.pendingSettingsRoute else { return }
        _navigation.finishSettingsRoute(route)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if _sizeClass == .regular { _route = route } else { _linkedRoute = route }
        }
    }

    private func _openPendingRoute() {
        guard let pending = _navigation.pendingRoute, let route = pending.settingsRoute else { return }
        _navigation.finish(pending)
        // iOS 16 ignores a push while the page is still appearing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if _sizeClass == .regular { _route = route } else { _linkedRoute = route }
        }
    }

    @ViewBuilder
    private var _content: some View {
        if _sizeClass == .regular {
            NavigationSplitView {
                _list
                    .navigationTitle(onClose == nil ? String.localized("Settings") : "")
                    .navigationBarTitleDisplayMode(onClose == nil ? .automatic : .inline)
                    .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 420)
                    .tabPage()
            } detail: {
                NavigationStack {
                    if let route = _route { _destination(route) }
                }
                .id(_route)
            }
            .onChange(of: _route) { _ in UIApplication.shared.endEditing() }
        } else {
            NBNavigationView(onClose == nil ? String.localized("Settings") : "", displayMode: onClose == nil ? .automatic : .inline) {
                _list
                    .tabPage()
                    .navigationDestination(for: SettingsRoute.self, destination: _destination)
                    .navigationDestination(isPresented: Binding(get: { _linkedRoute != nil }, set: { if !$0 { _linkedRoute = nil } })) {
                        _linkedRoute.map(_destination)
                    }
            }
        }
    }

    private var _list: some View {
        List(selection: _sizeClass == .regular ? $_route : nil) {
            if _search.isEmpty {
                _sections()
            } else {
                _results()
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 44)
        .wasmAnimated(_search.isEmpty)
        .toolbar {
            // One group: two separate topBarTrailing items
            // could collapse to one on phone widths,
            // hiding either the pencil or Close.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    _showEditSections = true
                } label: {
                    HStack(spacing: 6) {
                        NewTag(setting: "settings.editSections")
                        Image(systemName: "pencil")
                            .font(.wasm(size: 15, weight: .semibold))
                    }
                }
                .accessibilityLabel(String.localized("Edit Settings Sections"))
            if let onClose {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.wasm(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .secondarySystemFill), in: Circle())
                    }
                    .buttonStyle(.wasmPress(scale: 0.9))
                    .accessibilityLabel(String.localized("Close"))
            }
            }
        }
        .searchable(text: $_search, placement: _sizeClass == .regular ? .navigationBarDrawer(displayMode: .always) : .automatic)
        .overlay {
            if !_search.isEmpty && _pageMatches.isEmpty && _settingMatches.isEmpty {
                NBContentUnavailable(
                    String.localized("No Results"),
                    systemImage: "magnifyingglass",
                    description: .localized("No settings match your search.")
                )
            }
        }
    }
}

// MARK: - View extension
extension SettingsView {
    @ViewBuilder
    private func _sections() -> some View {
        // The profile header only belongs to the Settings tab.
        // Opened from Home's profile button, it must not appear
        // at all; the picture is changed from a normal row below.
        if onClose == nil {
            _profileHeader()
        }

        // Profile name lives only in the profile editor (tap the
        // header / Profile Picture row) — no duplicate field here.
        if onClose != nil {
            NBSection(String.localized("Profile")) {
                _profilePictureRow()
            }
        }

        ForEach(_orderedSectionIDs, id: \.self) { id in
            _settingsSection(id)
        }

    }


    static let defaultSectionIDs = ["general", "certificates", "signing", "tools", "sourcesUpdates", "files", "data", "about"]

    static func sectionTitle(_ id: String) -> String {
        switch id {
        case "general": return String.localized("General")
        case "certificates": return String.localized("Certificates")
        case "signing": return String.localized("Signing")
        case "tools": return String.localized("Tools")
        case "sourcesUpdates": return String.localized("Sources & Updates")
        case "files": return String.localized("Files")
        case "data": return String.localized("Data")
        default: return String.localized("About")
        }
    }

    /// Pages each section holds, mirroring _settingsSection
    /// (search by section title lands on these rows).
    static func sectionPages(_ id: String) -> [SettingsPage] {
        switch id {
        case "general": return [.appearance, .language, .appIcon, .tabBar, .library, .notifications, .confirmations]
        case "certificates": return [.certificates, .reSignApps]
        case "signing": return [.signingOptions, .tweaks, .installation]
        case "tools": return [.converter, .repoMaker]
        case "sourcesUpdates": return [.sources, .appUpdates, .downloads, .selfUpdates]
        case "files": return [.filesCompression, .webManager]
        case "data": return [.storage, .history, .backup, .logs, .reset]
        default: return [.about]
        }
    }

    static func orderedSectionIDs(_ raw: String) -> [String] {
        // Dedupe keeping first occurrence: a saved order
        // with a repeated id rendered that section twice
        // (duplicate ForEach identity) and broke dragging.
        var seen = Set<String>()
        var result = raw.split(separator: ",").map(String.init)
            .filter { defaultSectionIDs.contains($0) && seen.insert($0).inserted }
        // A section added after the order was saved (Tools)
        // slots into its default place among its neighbours,
        // never appended after About at the very bottom
        // where it read as missing.
        for (index, id) in defaultSectionIDs.enumerated() where !result.contains(id) {
            let before = defaultSectionIDs[..<index].last { result.contains($0) }
            if let before, let at = result.firstIndex(of: before) {
                result.insert(id, at: at + 1)
            } else if let after = defaultSectionIDs[index...].first(where: { result.contains($0) }),
                      let at = result.firstIndex(of: after) {
                result.insert(id, at: at)
            } else {
                result.append(id)
            }
        }
        return result
    }

    private var _orderedSectionIDs: [String] { Self.orderedSectionIDs(_sectionOrderRaw) }

    @ViewBuilder
    private func _settingsSection(_ id: String) -> some View {
        switch id {
        case "general":
        NBSection(String.localized("General")) {
            _link(.appearance)
            _link(.language)
            _link(.appIcon)
            _link(.tabBar)
            Button {
                _showEditHome = true
            } label: {
                HStack {
                    SettingsLabel(String.localized("Edit Home"), systemImage: "slider.horizontal.3", color: .indigo)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.wasm(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            _link(.library)
            _link(.notifications)
            _link(.confirmations)
        }
        case "certificates":
        NBSection(String.localized("Certificates")) {
            if let cert = selectedCertificate {
                CertificatesCellView(cert: cert)
            } else {
                Text(verbatim: .localized("No Certificate"))
                    .font(.wasm(.footnote))
                    .foregroundColor(.secondary)
            }
            _link(.certificates)
            _link(.reSignApps)
        } footer: {
            Text(verbatim: .localized("Add and manage certificates used for signing applications."))
        }
        case "signing":
        NBSection(String.localized("Signing")) {
            _link(.signingOptions)
            _link(.tweaks)
            _link(.installation)
        }
        case "tools":
        NBSection(String.localized("Tools")) {
            _link(.converter)
            _link(.repoMaker)
        }
        case "sourcesUpdates":
        NBSection(String.localized("Sources & Updates")) {
            NavigationLink { TelegramFilesView() } label: {
                SettingsLabel(String.localized("IPAs from Telegram"), systemImage: "paperplane", color: .blue)
            }
            _link(.sources)
            _link(.appUpdates)
            _link(.downloads)
            _link(.selfUpdates)
        }
        case "files":
        _files()
        case "data":
        NBSection(String.localized("Data")) {
            _link(.storage)
            _link(.history)
            _link(.backup)
            _link(.logs)
            _link(.reset)
        }
        case "about":
        _feedback()
        default:
            EmptyView()
        }
    }

    /// Normal settings row replacing the header when Settings is
    /// opened from Home's profile button.
    private func _profilePictureRow() -> some View {
        Button {
            _showProfileEditor = true
        } label: {
            HStack {
                SettingsLabel(String.localized("Profile Picture"), systemImage: "person.crop.circle", color: .blue)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.wasm(.caption).weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(String.localized("Change Profile Picture"))
    }

    /// App Store account-style header (Settings tab only); tapping
    /// it changes the profile picture (Photos or an image link).
    @ViewBuilder
    private func _profileHeader() -> some View {
        Section {
            Button {
                _showProfileEditor = true
            } label: {
                HStack(spacing: 14) {
                    _profileAvatar
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: WasmProfileStore.displayName.isEmpty ? String.localized("Profile") : WasmProfileStore.displayName)
                            .font(.wasm(.title3).weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: .localized("Tap to edit your profile"))
                            .font(.wasm(.subheadline))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.wasm(.footnote).weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.wasmPress(scale: 0.98))
            .accessibilityLabel(String.localized("Change Profile Picture"))
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        }
    }

    private var _profileAvatar: some View {
        WasmProfileAvatarView(size: 60)
    }

    @ViewBuilder
    private func _results() -> some View {
        if !_pageMatches.isEmpty {
            Section {
                ForEach(_pageMatches, id: \.self) { _link($0) }
            }
        }
        if !_settingMatches.isEmpty {
            Section {
                ForEach(Array(_settingMatches.enumerated()), id: \.offset) { _, match in
                    NavigationLink(value: SettingsRoute(page: match.page, focus: match.title)) {
                        SettingsLabel(match.title, systemImage: match.page.systemImage, color: match.page.iconColor, subtitle: match.page.title)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func _destination(_ route: SettingsRoute) -> some View {
        Group {
            if let focus = route.focus {
                SettingsFocusedPage(page: route.page, focus: focus)
            } else {
                route.page.destination
            }
        }
        .onAppear { WhatsNew.shared.markSeen(route.page) }
    }

    private func _link(_ page: SettingsPage) -> some View {
        NavigationLink(value: SettingsRoute(page: page)) {
            HStack(spacing: 12) {
                SettingsIconTile(systemImage: page.systemImage, color: page.iconColor)
                HStack(spacing: 8) {
                    Text(page.title)
                        .foregroundStyle(.primary)
                    NewTag(page)
                }
                if page == .installation && _tunnel.status == .connected {
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text(verbatim: "VPN").foregroundStyle(.secondary)
                    }
                    .font(.wasm(.subheadline))
                    .accessibilityElement()
                    .accessibilityLabel(String.localized("VPN connected"))
                }
                if page == .selfUpdates && _selfUpdate.available != nil {
                    Spacer()
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                }
            }
            .wasmRowAppear()
        }
    }

    @ViewBuilder
    private func _feedback() -> some View {
        Section {
            NavigationLink(value: SettingsRoute(page: .about)) {
                HStack(spacing: 12) {
                    FRAppIconView(size: 29)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text(verbatim: .localized("About %@", arguments: Bundle.main.name))
                        .foregroundStyle(.primary)
                }
            }
            
        }
    }
    
    @ViewBuilder
    private func _files() -> some View {
        NBSection(String.localized("Files")) {
            _link(.filesCompression)
            _link(.webManager)
            Menu {
                Button(String.localized("Open Documents"), systemImage: "folder") {
                    UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
                }
                Button(String.localized("Open Archives"), systemImage: "archivebox") {
                    UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
                }
                Button(String.localized("Open Certificates"), systemImage: "checkmark.seal") {
                    UIApplication.open(FileManager.default.certificates.toSharedDocumentsURL()!)
                }
            } label: {
                RowLabel(title: .localized("Open in Files"), systemImage: "folder", color: .blue)
            }
        }
    }
    
}

// MARK: - Edit Settings Sections
/// Pencil in Settings: drag sections into any order, persisted
/// immediately; Reset restores the default order.
struct EditSettingsSectionsView: View {
    @Binding var orderRaw: String
    @Environment(\.dismiss) private var _dismiss
    @State private var _ids: [String] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(_ids, id: \.self) { id in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                        Text(SettingsView.sectionTitle(id))
                    }
                }
                .onMove { from, to in
                    _ids.move(fromOffsets: from, toOffset: to)
                    orderRaw = _ids.joined(separator: ",")
                }
                Section {
                    Button(String.localized("Reset Order"), role: .destructive) {
                        _ids = SettingsView.defaultSectionIDs
                        orderRaw = ""
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(String.localized("Edit Settings Sections"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String.localized("Done")) { _dismiss() }
                }
            }
            .onAppear { _ids = SettingsView.orderedSectionIDs(orderRaw) }
        }
        .presentationDetents([.medium, .large])
    }
}
