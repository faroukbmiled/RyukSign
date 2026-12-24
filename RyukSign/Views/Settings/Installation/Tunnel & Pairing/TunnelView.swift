//
//  SettingsTunnelView.swift
//  Feather (idevice)
//
//  Created by samara on 29.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift
import NetworkExtension

// MARK: - View
struct TunnelView: View {
	
	@State var doesHavePairingFile = false
	@State private var isLocalDevVpnAvailable = false
	@AppStorage(LoopbackVPN.autoConnectKey) private var _autoConnectVPN = true
	@AppStorage(LoopbackVPN.mobileDataFallbackKey) private var _serverOnMobileData = true
	@AppStorage(BuiltInTunnel.enabledKey) private var _builtInTunnel = false
	@AppStorage(BuiltInTunnel.idleTimeoutKey) private var _idleTimeout = BuiltInTunnel.defaultIdleTimeout
	@ObservedObject private var _tunnel = BuiltInTunnel.shared
	@State private var _isConnecting = false

	private var _usesBuiltInTunnel: Bool { _builtInTunnel && BuiltInTunnel.isAllowed }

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
			
			if BuiltInTunnel.isBundled {
				Section {
					Toggle(isOn: Binding(
						get: { _usesBuiltInTunnel },
						set: { _setBuiltInTunnel($0) }
					)) {
						Label {
							HStack(spacing: 8) {
								Text(.localized("Built-in VPN"))
								NewTag(setting: "builtInVPN")
							}
						} icon: {
							Image(systemName: "lock.shield")
						}
					}
					.settingsAnchor(.localized("Built-in VPN"))
					.disabled(!BuiltInTunnel.isAllowed)
					if _usesBuiltInTunnel {
						_statusRow
						Picker(.localized("Disconnect When Idle"), systemImage: "timer", selection: $_idleTimeout) {
							ForEach(BuiltInTunnel.idleTimeouts, id: \.self) { timeout in
								Text(_idleTitle(timeout)).tag(timeout)
							}
						}
						.onChange(of: _idleTimeout) { _ in Task { await _tunnel.applyChanges() } }
					}
				} footer: {
					Text(BuiltInTunnel.isAllowed
						? .localized("Replaces LocalDevVPN.")
						: .localized("This install was signed without VPN support."))
				}
			}

			if !_usesBuiltInTunnel {
				Section {
					Toggle(.localized("Auto-Connect LocalDevVPN"), systemImage: "network", isOn: $_autoConnectVPN)
				} footer: {
					Text(.localized("Opens LocalDevVPN when installing if it's off, and waits for it to connect."))
				}
			}

			Section {
				Toggle(isOn: $_serverOnMobileData) {
					Label {
						HStack(spacing: 8) {
							Text(.localized("Use Server on Mobile Data"))
							NewTag(setting: "serverOnMobileData")
						}
					} icon: {
						Image(systemName: "antenna.radiowaves.left.and.right")
					}
				}
				.settingsAnchor(.localized("Use Server on Mobile Data"))
			} footer: {
				Text(.localized("iOS only allows IDevice installs on Wi-Fi."))
			}

			Section {
				NavigationLink(destination: TunnelAdvancedView()) {
					Label(.localized("Advanced"), systemImage: "slider.horizontal.3")
				}
			}

			NBSection(.localized("Help")) {
				RowButton(.localized("Pairing File Guide"), systemImage: "questionmark.circle") {
					UIApplication.open("https://github.com/claration/Impactor#pairing-file")
				}
				if !_usesBuiltInTunnel {
					if isLocalDevVpnAvailable {
						RowButton(.localized("Connect to LocalDevVPN"), systemImage: "link") {
							LoopbackVPN.connect()
						}
					} else {
						RowButton(.localized("Download LocalDevVPN"), systemImage: "arrow.down.app") {
							UIApplication.open(LoopbackVPN.appStoreURL)
						}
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
	
	private var _statusRow: some View {
		HStack {
			Label {
				Text(_tunnel.status.title)
			} icon: {
				Image(systemName: "circle.fill")
					.font(.caption2)
					.foregroundStyle(_tunnel.status == .connected ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
			}
			Spacer()
			if _isConnecting {
				ProgressView()
			} else {
				Button(_tunnel.status == .connected ? .localized("Disconnect") : .localized("Connect"), action: _toggleConnection)
					.buttonStyle(.borderless)
			}
		}
		.animation(.default, value: _tunnel.status)
	}

	private func _setBuiltInTunnel(_ enabled: Bool) {
		guard enabled else {
			_builtInTunnel = false
			_tunnel.stop()
			return
		}
		Task {
			do {
				try await _tunnel.prepare()
				_builtInTunnel = true
			} catch {
				Toast.error(error.localizedDescription)
			}
		}
	}

	private func _toggleConnection() {
		guard _tunnel.status != .connected else { return _tunnel.stop() }
		_isConnecting = true
		Task {
			if !(await LoopbackVPN.ensureConnected()) { Toast.error(LoopbackVPN.notConnectedMessage) }
			_isConnecting = false
		}
	}

	private func _idleTitle(_ timeout: TimeInterval) -> String {
		timeout == 0 ? .localized("Never") : .localized("After %lld min", arguments: Int(timeout / 60))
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

extension NEVPNStatus {
	var title: String {
		switch self {
		case .connected: .localized("Connected")
		case .connecting, .reasserting: .localized("Connecting…")
		case .disconnecting: .localized("Disconnecting…")
		default: .localized("Not Connected")
		}
	}
}
