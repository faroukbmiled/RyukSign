//
//  TunnelAdvancedView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import IDeviceSwift

struct TunnelAdvancedView: View {
	@ObservedObject private var _tunnel = BuiltInTunnel.shared
	@State private var _address = HeartbeatManager.shared.ipAddress

	private var _isValid: Bool { BuiltInTunnel.isValidAddress(_address) }

	var body: some View {
		NBList(String.localized("Advanced")) {
			Section {
				LabeledContent(String.localized("Device Address")) {
					TextField(HeartbeatManager.defaultIPAddress, text: $_address)
						.keyboardType(.numbersAndPunctuation)
						.multilineTextAlignment(.trailing)
						.foregroundStyle(_isValid ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
				}
				if _address != HeartbeatManager.defaultIPAddress {
					Button(String.localized("Reset")) { _address = HeartbeatManager.defaultIPAddress }
				}
			} footer: {
				Text(verbatim: .localized("Only change this if it clashes with your network. LocalDevVPN needs the same peer address."))
			}

			if _tunnel.status != .invalid {
				Section {
					Button(String.localized("Remove VPN Profile"), role: .destructive) {
						UserDefaults.standard.set(false, forKey: BuiltInTunnel.enabledKey)
						Task { await _tunnel.removeProfile() }
					}
				}
			}
		}
		.dismissableKeyboard()
		.onDisappear(perform: _save)
	}

	private func _save() {
		guard _isValid, _address != HeartbeatManager.shared.ipAddress else { return }
		UserDefaults.standard.set(_address, forKey: HeartbeatManager.ipAddressKey)
		Task { await _tunnel.applyChanges() }
	}
}
