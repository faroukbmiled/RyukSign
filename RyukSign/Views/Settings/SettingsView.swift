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
    @AppStorage(Storage.selectedCertificateKey) private var _storedSelectedCert: String = ""
    @ObservedObject private var _selfUpdate = SelfUpdateManager.shared
    @ObservedObject private var _premium = PremiumManager.shared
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
        if _sizeClass == .regular {
            NavigationSplitView {
                _list
                    .navigationTitle(.localized("Settings"))
                    .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 420)
            } detail: {
                NavigationStack {
                    if let route = _route { _destination(route) }
                }
                .id(_route)
            }
            .onChange(of: _route) { _ in UIApplication.shared.endEditing() }
        } else {
            NBNavigationView(.localized("Settings"), displayMode: .inline) {
                _list
                    .navigationDestination(for: SettingsRoute.self, destination: _destination)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Text(.localized("Settings"))
                                .font(.title2.bold())
                        }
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
        .bottomSearch(text: $_search)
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
        #if !NIGHTLY && !DEBUG
        SettingsDonationCellView(site: _donationsUrl)
        #endif

        _feedback()

        NBSection(.localized("General")) {
            _link(.appearance)
            _link(.appIcon)
            _link(.tabBar)
            _link(.notifications)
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
        } footer: {
            Text(.localized("Add and manage certificates used for signing applications."))
        }

        NBSection(.localized("Signing")) {
            _link(.signingOptions)
            _link(.tweaks)
            _link(.installation)
        }

        NBSection(.localized("Sources & Updates")) {
            _link(.sources)
            _link(.appUpdates)
            _link(.downloads)
            _link(.premium)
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
        if let focus = route.focus {
            SettingsFocusedPage(page: route.page, focus: focus)
        } else {
            route.page.destination
        }
    }

    private func _link(_ page: SettingsPage) -> some View {
        NavigationLink(value: SettingsRoute(page: page)) {
            HStack {
                Label(page.title, systemImage: page.systemImage)
                if page == .selfUpdates && _selfUpdate.available != nil {
                    Spacer()
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                } else if page == .premium && _premium.isEndingSoon {
                    Spacer()
                    Circle().fill(Color.orange).frame(width: 8, height: 8)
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
            
            Button(.localized("Submit Feedback"), systemImage: "exclamationmark.bubble") {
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
            Button {
                UIApplication.open(_githubUrl)
            } label: {
                Label {
                    Text(.localized("GitHub Repository"))
                } icon: {
                    Image("GitHubMark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                }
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
                Label(.localized("Open in Files"), systemImage: "folder")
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
            let pairingPath = HeartbeatManager.pairingFile()
            let pairingExists = FileManager.default.fileExists(atPath: pairingPath)
            let pairingStatus = pairingExists ? "`Present`" : "`Not Present`"
            configurationSection += "- Install method: `idevice`\n"
            configurationSection += "  - Pairing file: \(pairingStatus)\n"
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
