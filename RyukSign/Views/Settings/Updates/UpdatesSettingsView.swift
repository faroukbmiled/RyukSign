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
	@AppStorage("wasm.selfUpdate.preDownload") private var _preDownload: Bool = true
	@AppStorage(Storage.selfUpdateCertificateKey) private var _certUUID: String = ""
	@AppStorage("Feather.selfUpdateMethod") private var _method: Int = 1

	@State private var _selected: SelfUpdateRelease?
	@State private var _pullRefresh = HomePullRefreshModel()

	private let _certificates = Storage.shared.getAllCertificates()

	var body: some View {
		NBList(String.localized("WasmSign Updates")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmUpdatesSettingsScroll")
			_statusSection
			_optionsSection
			if !_manager.ignoredVersions.isEmpty { _ignoredSection }
			Section {
				NavigationLink(destination: AllVersionsView()) {
					Label(String.localized("All Versions"), systemImage: "square.stack.3d.up")
				}
				.settingsAnchor(String.localized("All Versions"))
			}
		}
		.overlay {
			if let release = _selected {
				SelfUpdateSheet(release: release, offersReminders: false, onClose: { _selected = nil })
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmUpdatesSettingsScroll") { await _manager.check() }
		.task { await _manager.check() }
	}

	// MARK: Status

	private var _statusSection: some View {
		NBSection(String.localized("Current Version")) {
			HStack {
				Text(verbatim: .localized("Installed"))
				Spacer()
				Text(Bundle.main.version).foregroundStyle(.secondary)
			}
			if let available = _manager.available {
				HStack {
					Label(String.localized("Update available: %@", arguments: available.version), systemImage: "arrow.up.circle.fill")
						.foregroundStyle(Color.accentColor)
					Spacer()
					Button(String.localized("View")) { _selected = available }
						.font(.wasm(.subheadline).bold())
				}
			} else if let latest = _manager.latest {
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: .localized("Latest Release"))
						Text(latest.title).font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
					}
					Spacer()
					Button(_actionTitle(latest)) { _selected = latest }
						.font(.wasm(.subheadline).bold())
				}
			}
			Button {
				Task { await _manager.check() }
			} label: {
				HStack {
					Text(verbatim: .localized("Check for Updates"))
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
			NBSection(String.localized("Options")) {
				Toggle(String.localized("Automatic Update Checks"), isOn: $_autoCheck)
					.settingsAnchor(String.localized("Automatic Update Checks"))
				HStack(spacing: 6) {
					Toggle(String.localized("Download Updates in Background"), isOn: $_preDownload)
					NewTag(setting: "selfUpdate.preDownload")
				}
				.settingsAnchor(String.localized("Download Updates in Background"))
				.onChange(of: _preDownload) { enabled in
					// Route through the manager so turning it on
					// starts the download and off cancels it; an already-downloaded update stays cached for retries.
					_manager.isPreDownloadEnabled = enabled
				}
				HStack(spacing: 6) {
					Label(String.localized("WasmSign closes itself after you tap Install, so the update applies."), systemImage: "power")
						.font(.wasm(.footnote))
						.foregroundStyle(.secondary)
					NewTag(setting: "selfUpdate.closeOnInstall")
				}
				Picker(String.localized("Install Method"), selection: $_method) {
					Text(verbatim: .localized("IDevice")).tag(1)
					Text(verbatim: .localized("Server")).tag(0)
				}
				.settingsAnchor(String.localized("Install Method"))
				Picker(String.localized("Signing Certificate"), selection: $_certUUID) {
					Text(verbatim: .localized("Selected Certificate")).tag("")
					ForEach(_certificates, id: \.self) { cert in
						Text(_certName(cert)).tag(cert.uuid ?? "")
					}
				}
				.settingsAnchor(String.localized("Signing Certificate"))
			} footer: {
				VStack(alignment: .leading, spacing: 6) {
					Text(_method == 0
						 ? String.localized("Server: the update is signed on-device, served by WasmSign's built-in local server, and iOS installs it after its prompt. No pairing file needed, and your certificate never leaves the device. Server type (Fully Local / Semi Local) is in Installation settings.")
						 : String.localized("IDevice: the update is signed on-device and installed over a pairing file."))
					Text(verbatim: .localized("Sign with the certificate you first installed WasmSign with, or iOS won't update it in place."))
					Text(verbatim: .localized("Background download fetches the update as soon as it is found, so tapping Update only signs and installs. It uses data even if you update later; the downloaded file stays cached so a failed install retries without downloading again, is deleted after a successful install, and never stays in the Library."))
				}
			}

			if _method == 1, InstallConnection.current == .localDevVPN || !_manager.hasPairing {
				Section {
					if InstallConnection.current == .localDevVPN {
						LocalDevVPNRows()
					}
					if !_manager.hasPairing {
						Label(String.localized("IDevice updates need a pairing file. Set it up in Installation settings; signed copies are deleted after use, the downloaded update stays cached for retries, and nothing stays in the Library."), systemImage: "exclamationmark.triangle.fill")
							.font(.wasm(.footnote))
							.foregroundStyle(.secondary)
					}
				} footer: {
					if InstallConnection.current == .localDevVPN {
						Text(verbatim: .localized("IDevice updates need the loopback VPN connected. Enable LocalDevVPN, then update."))
					}
				}
			}
		}
	}

	// MARK: Ignored

	private var _ignoredSection: some View {
		NBSection(String.localized("Ignored Versions")) {
			ForEach(Array(_manager.ignoredVersions).sorted { SelfUpdateManager.compare($0, $1) == .orderedDescending }, id: \.self) { version in
				HStack {
					Text(version)
					Spacer()
					Button(String.localized("Resume")) { _manager.unignore(version) }
						.font(.wasm(.subheadline))
				}
			}
		}
	}

	private func _certName(_ cert: CertificatePair) -> String {
		cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? String.localized("Unknown")
	}
}
