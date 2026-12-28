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

    private let _donationsUrl = "https://buymeacoffee.com/axryuk"
    private let _githubUrl = "https://github.com/faroukbmiled/RyukSign"

    @State private var _search = ""
    @State private var _route: SettingsRoute? = SettingsRoute(page: .about)
    @State private var _linkedRoute: SettingsRoute?
    @ObservedObject private var _navigation = AppNavigationManager.shared

    private var _pageMatches: [SettingsPage] {
        SettingsPage.allCases.filter { $0.title.localizedCaseInsensitiveContains(_search) }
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
            .onAppear(perform: _openPendingRoute)
            .onChange(of: _navigation.pendingRoute) { _ in _openPendingRoute() }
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
                    .navigationTitle(onClose == nil ? .localized("Settings") : "")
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
            NBNavigationView(onClose == nil ? .localized("Settings") : "", displayMode: onClose == nil ? .automatic : .inline) {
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
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .secondarySystemFill), in: Circle())
                    }
                    .accessibilityLabel(.localized("Close"))
                }
            }
        }
        .searchable(text: $_search, placement: _sizeClass == .regular ? .navigationBarDrawer(displayMode: .always) : .automatic)
        .overlay {
            if !_search.isEmpty && _pageMatches.isEmpty && _settingMatches.isEmpty {
                NBContentUnavailable(
                    .localized("No Results"),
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

        NBSection(.localized("General")) {
            if onClose != nil {
                _profilePictureRow()
            }
            _link(.appearance)
            _link(.language)
            _link(.appIcon)
            _link(.tabBar)
            Button {
                _showEditHome = true
            } label: {
                HStack {
                    Label(.localized("Edit Home"), systemImage: "slider.horizontal.3")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            _link(.notifications)
            _link(.confirmations)
        }

        NBSection(.localized("Certificates")) {
            if let cert = selectedCertificate {
                CertificatesCellView(cert: cert)
            } else {
                Text(.localized("No Certificate"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            _link(.certificates)
            _link(.reSignApps)
        } footer: {
            Text(.localized("Add and manage certificates used for signing applications."))
        }

        NBSection(.localized("Signing")) {
            _link(.signingOptions)
            _link(.tweaks)
            _link(.installation)
        }

        NBSection(.localized("Sources & Updates")) {
            NavigationLink { TelegramFilesView() } label: {
                Label(.localized("IPAs from Telegram"), systemImage: "paperplane")
            }
            _link(.sources)
            _link(.appUpdates)
            _link(.downloads)
            _link(.selfUpdates)
        }

        _files()

        NBSection(.localized("Data")) {
            _link(.storage)
            _link(.history)
            _link(.backup)
            _link(.logs)
            _link(.reset)
        }

        _feedback()

        #if !NIGHTLY && !DEBUG
        SettingsDonationCellView(site: _donationsUrl)
        #endif
    }

    /// Normal settings row replacing the header when Settings is
    /// opened from Home's profile button.
    private func _profilePictureRow() -> some View {
        Button {
            _showProfileEditor = true
        } label: {
            HStack {
                Label(.localized("Profile Picture"), systemImage: "person.crop.circle")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(.localized("Change Profile Picture"))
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
                        Text(.localized("Profile"))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(.localized("Tap to change your profile picture"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "camera.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(.localized("Change Profile Picture"))
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        }
    }

    private var _profileAvatar: some View {
        WasmProfileAvatarView(size: 64)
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
                        Label {
                            NBTitleWithSubtitleView(title: match.title, subtitle: match.page.title)
                        } icon: {
                            Image(systemName: match.page.systemImage)
                        }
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
            HStack {
                Label {
                    HStack(spacing: 8) {
                        Text(page.title)
                        NewTag(page)
                    }
                } icon: {
                    Image(systemName: page.systemImage)
                }
                if page == .installation && _tunnel.status == .connected {
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text(verbatim: "VPN").foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .accessibilityElement()
                    .accessibilityLabel(String.localized("VPN connected"))
                }
                if page == .selfUpdates && _selfUpdate.available != nil {
                    Spacer()
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                }
            }
        }
    }

    @ViewBuilder
    private func _feedback() -> some View {
        Section {
            NavigationLink(value: SettingsRoute(page: .about)) {
                Label {
                    Text(verbatim: .localized("About %@", arguments: Bundle.main.name))
                } icon: {
					FRAppIconView(size: 23)
                }
            }
            
            RowButton(.localized("Submit Feedback"), systemImage: "safari") {
				let bugAction: UIAlertAction = .init(title: .localized("Bug Report"), style: .default) { _ in
					UIApplication.open(_makeGitHubIssueURL(url: _githubUrl))
				}
				
				let chooseAction: UIAlertAction = .init(title: .localized("Other"), style: .default) { _ in
					UIApplication.open(URL(string: "\(_githubUrl)/issues/new/choose")!)
				}
				
				UIAlertController.showAlertWithCancel(
					title: .localized("Submit Feedback"),
					message: nil,
					actions: [bugAction, chooseAction]
				)
            }
            RowButton(.localized("GitHub Repository"), systemImage: "safari") {
                UIApplication.open(_githubUrl)
            }
        }
    }
    
    @ViewBuilder
    private func _files() -> some View {
        NBSection(.localized("Files")) {
            _link(.filesCompression)
            _link(.webManager)
            Menu {
                Button(.localized("Open Documents"), systemImage: "folder") {
                    UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
                }
                Button(.localized("Open Archives"), systemImage: "archivebox") {
                    UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
                }
                Button(.localized("Open Certificates"), systemImage: "checkmark.seal") {
                    UIApplication.open(FileManager.default.certificates.toSharedDocumentsURL()!)
                }
            } label: {
                RowLabel(title: .localized("Open in Files"), systemImage: "folder")
            }
        }
    }
    
    private func _makeGitHubIssueURL(url: String) -> String {
        var configurationSection = "### App Configuration:\n"
		
        switch UserDefaults.standard.integer(forKey: "Feather.installationMethod") {
        case 0: // Server
            let serverMethod = UserDefaults.standard.integer(forKey: "Feather.serverMethod")
            let ipFix = UserDefaults.standard.bool(forKey: "Feather.ipFix")
            let serverType = (serverMethod == 0) ? "Fully Local" : "Semi Local"
            configurationSection += "- Install method: `Server`\n"
            configurationSection += "  - Server type: `\(serverType)`\n"
            configurationSection += "  - IP Fix: `\(ipFix)`\n"
        case 1: // idevice
            let pairingStatus = InstallConnection.current.isPaired ? "`Present`" : "`Not Present`"
            configurationSection += "- Install method: `idevice`\n"
            configurationSection += "  - Pairing file: \(pairingStatus)\n"
            configurationSection += "  - Connection: `\(InstallConnection.current)`\n"
        default:
            configurationSection += "- Install method: `Unknown`\n"
        }
        
        let body = """
		### Device Information
		- Device: `\(MobileGestalt().getStringForName("PhysicalHardwareNameString") ?? "Unknown")`
		- iOS Version: `\(UIDevice.current.systemVersion)`
		- App Version: `\(Bundle.main.version)`
		
		\(configurationSection)
		
		### Issue Description
		<!-- Describe your issue here -->
		
		### Steps to Reproduce
		1. 
		2. 
		3. 
		
		### Expected Behavior
		
		### Actual Behavior
		"""
        let encodedTitle = "[Bug] replace this with a descriptive title "
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let encodedBody = body
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return "\(url)/issues/new?template=bug.yml&title=\(encodedTitle)&text=\(encodedBody)"
    }
}
