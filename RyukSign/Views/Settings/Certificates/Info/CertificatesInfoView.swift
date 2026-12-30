//
//  CertificatesInfoView.swift
//  RyukSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews
import Zsign

// MARK: - View
struct CertificatesInfoView: View {
	@Environment(\.dismiss) var dismiss
	@State var data: Certificate?
	@State private var _profiles: [ProvisioningProfile] = []
	
	var cert: CertificatePair
	
	// MARK: Body
    var body: some View {
		NBNavigationView(cert.nickname ?? "", displayMode: .inline) {
			Form {
				Section {} header: {
					Image("Cert")
						.resizable()
						.scaledToFit()
						.frame(width: 107, height: 107)
						.frame(maxWidth: .infinity, alignment: .center)
				}
				
				if let data {
					_infoSection(data: data)
					_entitlementsSection(data: data)
					_profilesSection()
					_miscSection(data: data)
				}
				
				Section {
					Button(.localized("Open in Files"), systemImage: "folder") {
						UIApplication.open(Storage.shared.getUuidDirectory(for: cert)!.toSharedDocumentsURL()!)
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.onAppear {
			data = Storage.shared.getProvisionFileDecoded(for: cert)
			_profiles = Storage.shared.extraProfiles(for: cert)
		}
    }
}

// MARK: - Extension: View
extension CertificatesInfoView {
	@ViewBuilder
	private func _infoSection(data: Certificate) -> some View {
		NBSection(.localized("Info")) {
			_info(.localized("Name"), description: data.Name)
			_info(.localized("AppID Name"), description: data.AppIDName)
			_info(.localized("Team Name"), description: data.TeamName)
			_info(.localized("Type"), description: data.type)
		}
		
		Section {
			_info(.localized("Expires"), description: data.ExpirationDate.expirationInfo().formatted)
				.foregroundStyle(data.ExpirationDate.expirationInfo().color)
			
			_info(.localized("Revoked"), description: cert.revoked ? "✓" : "✗")
			
			if let ppq = data.PPQCheck {
				_info(.localized("PPQCheck"), description: ppq ? "✓" : "✗")
			}
		}
	}
	
	@ViewBuilder
	private func _entitlementsSection(data: Certificate) -> some View {
		if let entitlements = data.Entitlements {
			Section {
				NavigationLink(.localized("Capabilities")) {
					CertificateCapabilitiesView(entitlements: entitlements)
				}
			}
		}
	}
	
	private func _profilesSection() -> some View {
		NBSection(.localized("Extra Profiles")) {
			ForEach(_profiles) { profile in
				NavigationLink {
					CertificateCapabilitiesView(entitlements: profile.certificate.Entitlements ?? [:])
				} label: {
					let expiration = profile.certificate.ExpirationDate.expirationInfo()
					HStack {
						VStack(alignment: .leading, spacing: 2) {
							Text(profile.appID)
								.truncationMode(.middle)
							Text(profile.certificate.Name)
								.font(.caption)
								.foregroundStyle(.secondary)
						}
						Spacer()
						Text(expiration.formatted)
							.foregroundStyle(expiration.color)
					}
					.lineLimit(1)
				}
			}
			.onDelete { offsets in
				for index in offsets { try? FileManager.default.removeItem(at: _profiles[index].url) }
				_profiles.remove(atOffsets: offsets)
			}

			Button(.localized("Add Profile"), systemImage: "plus", action: _addProfiles)
		} footer: {
			Text(.localized("Apps and extensions are signed with the profile that matches their identifier best."))
		}
	}

	private func _addProfiles() {
		DocumentPicker.open([.mobileProvision], multiple: true, folder: .certificates) { urls in
			for url in urls {
				do {
					try Storage.shared.addProfile(url, to: cert)
				} catch {
					Toast.error(error.localizedDescription)
				}
			}
			_profiles = Storage.shared.extraProfiles(for: cert)
		}
	}

	@ViewBuilder
	private func _miscSection(data: Certificate) -> some View {
		NBSection(.localized("Misc")) {
			_disclosure(.localized("Platform"), keys: data.Platform)
			
			if let all = data.ProvisionsAllDevices {
				_info(.localized("Provision All Devices"), description: all.description)
			}
			
			if let devices = data.ProvisionedDevices {
				NavigationLink {
					_DeviceList(devices: devices)
				} label: {
					LabeledContent(.localized("Provisioned Devices"), value: "\(devices.count)")
				}
			}
			
			_disclosure(.localized("Team Identifiers"), keys: data.TeamIdentifier)
			
			if let prefix = data.ApplicationIdentifierPrefix{
				_disclosure(.localized("Identifier Prefix"), keys: prefix)
			}
		}
	}
	
	@ViewBuilder
	private func _info(_ title: String, description: String) -> some View {
		LabeledContent(title) {
			Text(description)
		}
		.copyableText(description)
	}
	
	@ViewBuilder
	private func _disclosure(_ title: String, keys: [String]) -> some View {
		DisclosureGroup(title) {
			ForEach(keys, id: \.self) { key in
				Text(key)
					.foregroundStyle(.secondary)
					.copyableText(key)
			}
		}
	}
}

private struct _DeviceList: View {
	let devices: [String]

	@State private var _query = ""

	var body: some View {
		NBList(.localized("Provisioned Devices"), displayMode: .inline) {
			ForEach(devices.filter { $0.matches(search: _query) }, id: \.self) { device in
				Text(device)
					.font(.footnote.monospaced())
					.copyableText(device)
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
	}
}
