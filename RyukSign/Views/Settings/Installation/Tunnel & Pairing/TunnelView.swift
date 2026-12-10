//
//  SettingsTunnelView.swift
//  Feather (idevice)
//
//  Created by samara on 29.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View
struct TunnelView: View {
	
	@State var doesHavePairingFile = false
	@State private var isLocalDevVpnAvailable = false
	@AppStorage(LoopbackVPN.autoConnectKey) private var _autoConnectVPN = true

	// MARK: Body
    var body: some View {
		Group {
			Section {
				if #available(iOS 17.4, *) {
				} else {
					_tunnelInfo()
					TunnelHeaderView()
				}
			} footer: {
				if doesHavePairingFile {
					Text(.localized("Seems like you've gotten your hands on your pairing file!"))
				} else {
					Text(.localized("No pairing file found, please import it."))
				}
			}
			
			if #available(iOS 27.0, *) {
				OnDevicePairingSection(hasPairingFile: $doesHavePairingFile)
			}

			Section {
				Button(.localized("Import Pairing File"), systemImage: "square.and.arrow.down") {
					DocumentPicker.open([.xmlPropertyList, .plist, .mobiledevicepairing], folder: .pairing) { urls in
						guard let url = urls.first else { return }
						FR.movePairing(url)
						doesHavePairingFile = true
					}
				}
				if #available(iOS 17.4, *) {
				} else {
					Button(.localized("Restart Heartbeat"), systemImage: "arrow.counterclockwise") {
						HeartbeatManager.shared.start(true)

						DispatchQueue.global(qos: .userInitiated).async {
							if !HeartbeatManager.shared.checkSocketConnection().isConnected {
								DispatchQueue.main.async {
									UIAlertController.showAlertWithOk(
										title: .localized("Socket"),
										message: .localized("Unable to connect to TCP. Make sure you have loopback VPN enabled and you are on WiFi or Airplane mode.")
									)
								}
							}
						}
					}
				}
			}
			
			Section {
				Toggle(.localized("Auto-Connect LocalDevVPN"), systemImage: "network", isOn: $_autoConnectVPN)
			} footer: {
				Text(.localized("Opens LocalDevVPN when installing if it's off, and waits for it to connect."))
			}

			NBSection(.localized("Help")) {
				Button(.localized("Pairing File Guide"), systemImage: "questionmark.circle") {
					UIApplication.open("https://github.com/claration/Impactor#pairing-file")
				}
				if isLocalDevVpnAvailable {
					Button(.localized("Connect to LocalDevVPN"), systemImage: "link") {
						LoopbackVPN.connect()
					}
				} else {
					Button(.localized("Download LocalDevVPN"), systemImage: "arrow.down.app") {
						UIApplication.open(LoopbackVPN.appStoreURL)
					}
				}
			}
		}
		.onAppear {
			doesHavePairingFile = FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile())
			? true
			: false

			isLocalDevVpnAvailable = LoopbackVPN.isAppInstalled
		}
    }
	
	@ViewBuilder
	private func _tunnelInfo() -> some View {
		HStack {
			VStack(alignment: .leading, spacing: 6) {
				Text(.localized("Heartbeat"))
					.font(.headline)
				Text(.localized("The heartbeat is activated in the background, it will restart when the app is re-opened or prompted. If the status below is pulsing, that means its healthy."))
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
		}
	}
}
