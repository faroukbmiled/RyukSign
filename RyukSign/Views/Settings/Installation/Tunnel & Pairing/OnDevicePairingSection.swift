//
//  OnDevicePairingSection.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

@available(iOS 27.0, *)
struct OnDevicePairingSection: View {
	@ObservedObject private var _pairing = OnDevicePairing.shared
	@Binding var hasPairingFile: Bool
	@State private var _isResetPresenting = false

	var body: some View {
		Section {
			switch _pairing.state {
			case .waiting:
				HStack(spacing: 12) {
					ProgressView()
					Text(verbatim: .localized("Waiting for Settings"))
				}
				_cancelButton
			case .pin(let pin):
				LabeledContent(String.localized("PIN")) {
					Text(pin)
						.font(.wasm(.title2).monospaced().weight(.semibold))
						.textSelection(.enabled)
				}
				_cancelButton
			default:
				if hasPairingFile {
					Label {
						Text(verbatim: .localized("Paired"))
					} icon: {
						Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
					}
					Button(String.localized("Reset Pairing"), systemImage: "arrow.counterclockwise", role: .destructive) {
						_isResetPresenting = true
					}
				} else {
					Button(String.localized("Pair This Device"), systemImage: "link.badge.plus") {
						_pairing.start()
					}
				}
			}
		} header: {
			Text(verbatim: .localized("On-Device Pairing"))
		} footer: {
			switch _pairing.state {
			case .failed(let message):
				Text(message)
			case .pin:
				Text(verbatim: .localized("Enter this PIN in Settings."))
			case .waiting:
				Text(verbatim: .localized("Open Settings › Privacy & Security › Developer Mode and tap Pair with WasmSign."))
			default:
				if !hasPairingFile {
					Text(verbatim: .localized("Needs Developer Mode. Pairs this device without a computer."))
				}
			}
		}
		.confirmationDialog(String.localized("Reset Pairing"), isPresented: $_isResetPresenting, titleVisibility: .visible) {
			Button(String.localized("Reset"), role: .destructive) {
				_pairing.reset()
				hasPairingFile = false
			}
		} message: {
			Text(verbatim: .localized("You'll need to pair again to install with idevice."))
		}
		.onChange(of: _pairing.state) { _, state in
			if state == .paired { hasPairingFile = true }
		}
	}

	private var _cancelButton: some View {
		Button(String.localized("Cancel"), role: .destructive) {
			_pairing.cancel()
		}
	}
}
