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
	@AppStorage(LoopbackVPN.autoConnectKey) private var _autoConnectVPN = true
	@AppStorage(LoopbackVPN.mobileDataFallbackKey) private var _serverOnMobileData = false
	@AppStorage(BuiltInTunnel.idleTimeoutKey) private var _idleTimeout = BuiltInTunnel.defaultIdleTimeout
	@ObservedObject private var _tunnel = BuiltInTunnel.shared
	@State private var _connection = InstallConnection.current
	@State private var _isPaired = InstallConnection.current.isPaired
	@State private var _isConnecting = false

	private var _pairsOnDevice: Bool {
		if #available(iOS 27.0, *) { _connection != .direct } else { false }
	}

	// MARK: Body
    var body: some View {
		Group {
			if #unavailable(iOS 17.4) {
				Section {
					_tunnelInfo()
					TunnelHeaderView()
				}
			}

			if InstallConnection.available.count > 1 { _connectionSection }

			if #available(iOS 27.0, *), _pairsOnDevice {
				OnDevicePairingSection(hasPairingFile: $_isPaired)
			}
			if !_pairsOnDevice || !_isPaired { _pairingSection }

			switch _connection {
			case .direct: EmptyView()
			case .builtInVPN: _builtInSection
			case .localDevVPN: _localDevVPNSection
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
				if _connection != .direct {
					Text(.localized("iOS only allows IDevice installs on Wi-Fi."))
				}
			}

			if _connection != .direct {
				Section {
					NavigationLink(destination: TunnelAdvancedView()) {
						Label(.localized("Advanced"), systemImage: "slider.horizontal.3")
					}
				}
			}
		}
		.animation(.default, value: _connection)
		.onAppear(perform: _refresh)
    }

	// MARK: Sections

	private var _connectionSection: some View {
		Section {
			Picker(selection: Binding(get: { _connection }, set: _select)) {
				ForEach(InstallConnection.available, id: \.self) { Text($0.title).tag($0) }
			} label: {
				Label {
					HStack(spacing: 8) {
						Text(.localized("Connect With"))
						NewTag(setting: "connection")
					}
				} icon: {
					Image(systemName: "point.3.connected.trianglepath.dotted")
				}
			}
			.settingsAnchor(.localized("Connect With"))
		} footer: {
			if _connection == .direct {
				Text(.localized("Works on Wi-Fi or Personal Hotspot."))
			}
		}
	}

	private var _pairingSection: some View {
		Section {
			if _isPaired {
				Label {
					Text(.localized("Paired"))
				} icon: {
					Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
				}
			}
			Button(.localized("Import Pairing File"), systemImage: "square.and.arrow.down") {
				DocumentPicker.open([.xmlPropertyList, .plist, .mobiledevicepairing], folder: .pairing) { urls in
					guard let url = urls.first else { return }
					FR.importPairing(url)
					_refresh()
				}
			}
			if !_isPaired {
				RowButton(.localized("Pairing File Guide"), systemImage: "questionmark.circle") {
					UIApplication.open("https://github.com/claration/Impactor#pairing-file")
				}
			}
			if #unavailable(iOS 17.4) { _restartButton }
		} footer: {
			if !_isPaired, _connection == .direct {
				Text(.localized("Needs a lockdown pairing file made on a computer."))
			}
		}
	}

	private var _builtInSection: some View {
		Section {
			_statusRow
			Picker(.localized("Disconnect When Idle"), systemImage: "timer", selection: $_idleTimeout) {
				ForEach(BuiltInTunnel.idleTimeouts, id: \.self) { timeout in
					Text(_idleTitle(timeout)).tag(timeout)
				}
			}
			.onChange(of: _idleTimeout) { _ in Task { await _tunnel.applyChanges() } }
		}
	}

	private var _localDevVPNSection: some View {
		Section {
			Toggle(.localized("Auto-Connect LocalDevVPN"), systemImage: "network", isOn: $_autoConnectVPN)
			LocalDevVPNRows()
		} footer: {
			Text(LoopbackVPN.isAppInstalled
				? .localized("Opens LocalDevVPN when installing if it's off, and waits for it to connect.")
				: .localized("The App Store only offers it to people who already had it."))
		}
	}

	private var _restartButton: some View {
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

	// MARK: Actions

	private func _refresh() {
		_connection = .current
		_isPaired = _connection.isPaired
	}

	private func _select(_ connection: InstallConnection) {
		Task {
			do {
				try await connection.select()
			} catch {
				Toast.error(error.localizedDescription)
			}
			_refresh()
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
