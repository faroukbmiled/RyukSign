//
//  UpdatesSettingsView.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews
import UIKit

struct UpdatesSettingsView: View {
	@ObservedObject private var _manager = SelfUpdateManager.shared
	@AppStorage("Feather.selfUpdateAutoCheck") private var _autoCheck: Bool = true
	@AppStorage(Storage.selfUpdateCertificateKey) private var _certUUID: String = ""
	@AppStorage("Feather.selfUpdateMethod") private var _method: Int = 1

	@State private var _selected: SelfUpdateRelease?

	private let _certificates = Storage.shared.getAllCertificates()

	var body: some View {
		NBList(.localized("WasmSign Updates")) {
			_statusSection
			_optionsSection
			if !_manager.ignoredVersions.isEmpty { _ignoredSection }
			Section {
				NavigationLink(destination: AllVersionsView()) {
					Label(.localized("All Versions"), systemImage: "square.stack.3d.up")
				}
				.settingsAnchor(.localized("All Versions"))
			}
		}
		.sheet(item: $_selected) { release in
			SelfUpdateSheet(release: release, offersReminders: false)
		}
		.task { await _manager.check() }
	}

	// MARK: Status

	private var _statusSection: some View {
		NBSection(.localized("Current Version")) {
			HStack {
				Text(.localized("Installed"))
				Spacer()
				Text(Bundle.main.version).foregroundStyle(.secondary)
			}
			if let available = _manager.available {
				HStack {
					Label(String.localized("Update available: %@", arguments: available.version), systemImage: "arrow.up.circle.fill")
						.foregroundStyle(Color.accentColor)
					Spacer()
					Button(.localized("View")) { _selected = available }
						.font(.subheadline.bold())
				}
			} else if let latest = _manager.latest {
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text(.localized("Latest Release"))
						Text(latest.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
					}
					Spacer()
					Button(_actionTitle(latest)) { _selected = latest }
						.font(.subheadline.bold())
				}
			}
			Button {
				Task { await _manager.check() }
			} label: {
				HStack {
					Text(.localized("Check for Updates"))
					Spacer()
					if _manager.isChecking { ProgressView() }
				}
			}
			.disabled(_manager.isChecking)
		}
	}

	private func _actionTitle(_ release: SelfUpdateRelease) -> String {
		switch release.change {
		case .update: .localized("Update")
		case .reinstall: .localized("Reinstall")
		case .downgrade: .localized("Downgrade")
		}
	}

	// MARK: Options

	private var _optionsSection: some View {
		Group {
			NBSection(.localized("Options")) {
				Toggle(.localized("Automatic Update Checks"), isOn: $_autoCheck)
					.settingsAnchor(.localized("Automatic Update Checks"))
				HStack(spacing: 6) {
					Label(.localized("WasmSign closes itself after you tap Install, so the update applies."), systemImage: "power")
						.font(.footnote)
						.foregroundStyle(.secondary)
					NewTag(setting: "selfUpdate.closeOnInstall")
				}
				Picker(.localized("Install Method"), selection: $_method) {
					Text(.localized("IDevice")).tag(1)
					Text(.localized("Server")).tag(0)
				}
				.settingsAnchor(.localized("Install Method"))
				Picker(.localized("Signing Certificate"), selection: $_certUUID) {
					Text(.localized("Selected Certificate")).tag("")
					ForEach(_certificates, id: \.self) { cert in
						Text(_certName(cert)).tag(cert.uuid ?? "")
					}
				}
				.settingsAnchor(.localized("Signing Certificate"))
			} footer: {
				VStack(alignment: .leading, spacing: 6) {
					Text(_method == 0
						 ? .localized("Server: the update is signed on-device, served by WasmSign's built-in local server, and iOS installs it after its prompt. No pairing file needed, and your certificate never leaves the device. Server type (Fully Local / Semi Local) is in Installation settings.")
						 : .localized("IDevice: the update is signed on-device and installed over a pairing file."))
					Text(.localized("Sign with the certificate you first installed WasmSign with, or iOS won't update it in place."))
				}
			}

			if _method == 1, InstallConnection.current == .localDevVPN || !_manager.hasPairing {
				Section {
					if InstallConnection.current == .localDevVPN {
						LocalDevVPNRows()
					}
					if !_manager.hasPairing {
						Label(.localized("IDevice updates need a pairing file. Set it up in Installation settings; without it the signed update stays ready in the Library."), systemImage: "exclamationmark.triangle.fill")
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				} footer: {
					if InstallConnection.current == .localDevVPN {
						Text(.localized("IDevice updates need the loopback VPN connected. Enable LocalDevVPN, then update."))
					}
				}
			}
		}
	}

	// MARK: Ignored

	private var _ignoredSection: some View {
		NBSection(.localized("Ignored Versions")) {
			ForEach(Array(_manager.ignoredVersions).sorted { SelfUpdateManager.compare($0, $1) == .orderedDescending }, id: \.self) { version in
				HStack {
					Text(version)
					Spacer()
					Button(.localized("Resume")) { _manager.unignore(version) }
						.font(.subheadline)
				}
			}
		}
	}

	private func _certName(_ cert: CertificatePair) -> String {
		cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? .localized("Unknown")
	}
}
