//
//  WebManagerView.swift
//  RyukSign
//

import SwiftUI
import NimbleViews
import NimbleExtensions
import CoreImage.CIFilterBuiltins

// MARK: - View
struct WebManagerView: View {
	@ObservedObject private var manager = WebManager.shared

	// MARK: Body
	var body: some View {
		NBList(String.localized("Web Manager")) {
			_serverSection
			if manager.isRunning {
				_connectSection
			}
			_settingsSection
			_recentSection
		}
		.dismissableKeyboard()
		.animation(.smooth, value: manager.isRunning)
		.animation(.smooth, value: manager.recentUploads)
	}
}

// MARK: - Sections
extension WebManagerView {
	@ViewBuilder
	private var _serverSection: some View {
		NBSection(String.localized("Server")) {
			Toggle(isOn: Binding(
				get: { manager.isRunning },
				set: { _ in manager.toggle() }
			)) {
				Label(String.localized("Enable Server"), systemImage: "externaldrive.badge.wifi")
			}
			.settingsAnchor(String.localized("Enable Server"))

			if let error = manager.lastError {
				Label(error, systemImage: "exclamationmark.triangle")
					.foregroundStyle(.red)
					.font(.wasm(.footnote))
			}

			if manager.isRunning && !manager.authActive {
				Label(String.localized("No password set — anyone on this network can browse, upload and delete your apps and certificates."), systemImage: "lock.open")
					.foregroundStyle(.orange)
					.font(.wasm(.footnote))
			}
		} footer: {
			Text(verbatim: .localized("Open it in a browser on your computer to upload files and manage your apps, certificates and tweaks over your local network."))
		}
	}

	@ViewBuilder
	private var _connectSection: some View {
		NBSection(String.localized("Connect")) {
			_urlRow(String.localized("Browser"), value: manager.httpURL, systemImage: "safari")
			_urlRow(String.localized("WebDAV (Finder)"), value: manager.webdavURL, systemImage: "externaldrive.connected.to.line.below")

			HStack {
				Spacer()
				if let qr = QRCode.generate(from: manager.httpURL) {
					Image(uiImage: qr)
						.interpolation(.none)
						.resizable()
						.frame(width: 160, height: 160)
						.padding(8)
						.background(Color.white)
						.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
				}
				Spacer()
			}
			.listRowBackground(EmptyView())
		} footer: {
			Text(verbatim: .localized("Scan the code to open the Web Manager, or mount the WebDAV address in Finder (Go → Connect to Server) or the Files app."))
		}
	}

	@ViewBuilder
	private func _urlRow(_ title: String, value: String, systemImage: String) -> some View {
		RowButton(title, systemImage: systemImage, value: value, accessory: "doc.on.doc") {
			UIPasteboard.general.string = value
			Toast.info(String.localized("Copied"), systemImage: "doc.on.doc.fill")
		}
	}

	@ViewBuilder
	private var _settingsSection: some View {
		NBSection(String.localized("Settings")) {
			HStack {
				Label(String.localized("Port"), systemImage: "number")
				Spacer()
				TextField("8080", text: Binding(
					get: { String(manager.port) },
					set: { manager.port = Int($0.filter(\.isNumber)) ?? manager.port }
				))
				.keyboardType(.numberPad)
				.multilineTextAlignment(.trailing)
				.frame(width: 80)
				.onSubmit { manager.restartIfRunning() }
			}
			.settingsAnchor(String.localized("Port"))

			Toggle(isOn: Binding(
				get: { manager.requireAuth },
				set: { manager.requireAuth = $0; manager.restartIfRunning() }
			)) {
				Label(String.localized("Require Password"), systemImage: "lock")
			}
			.settingsAnchor(String.localized("Require Password"))

			if manager.requireAuth {
				HStack {
					Label(String.localized("Username"), systemImage: "person")
					Spacer()
					TextField(String.localized("Username"), text: Binding(
						get: { manager.username },
						set: { manager.username = $0 }
					))
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.multilineTextAlignment(.trailing)
					.onSubmit { manager.restartIfRunning() }
				}
				HStack {
					Label(String.localized("Password"), systemImage: "key")
					Spacer()
					SecureField(String.localized("Password"), text: Binding(
						get: { manager.password },
						set: { manager.password = $0 }
					))
					.multilineTextAlignment(.trailing)
					.onSubmit { manager.restartIfRunning() }
				}

				if manager.password.isEmpty {
					Label(String.localized("Set a password — until you do, the server stays open to anyone on the network."), systemImage: "exclamationmark.triangle.fill")
						.foregroundStyle(.orange)
						.font(.wasm(.footnote))
				}
			}
		} footer: {
			Text(verbatim: .localized("Changing the port or password restarts the server. Traffic is sent over your local network unencrypted, so only run this on a network you trust."))
		}

		NBSection(String.localized("Background")) {
			Toggle(isOn: Binding(
				get: { manager.keepAlive },
				set: { manager.keepAlive = $0 }
			)) {
				Label(String.localized("Keep Alive"), systemImage: "bolt.badge.clock")
			}
			.settingsAnchor(String.localized("Keep Alive"))
		} footer: {
			Text(verbatim: .localized("Keeps the server up in the background with silent audio. It stops after 15 minutes without use, and starts again when you come back."))
		}
	}

	@ViewBuilder
	private var _recentSection: some View {
		if !manager.recentUploads.isEmpty {
			NBSection(String.localized("Recent Uploads"), secondary: "\(manager.recentUploads.count)") {
				ForEach(manager.recentUploads, id: \.self) { name in
					Label(name, systemImage: _icon(for: name))
						.lineLimit(1)
				}

				Button(role: .destructive) {
					manager.clearRecent()
				} label: {
					Label(String.localized("Clear"), systemImage: "trash")
				}
			}
		}
	}

	private func _icon(for name: String) -> String {
		let n = name.lowercased()
		if n.hasSuffix(".ipa") || n.hasSuffix(".tipa") { return "app.badge" }
		if n.hasSuffix(".dylib") { return "doc.badge.gearshape" }
		if n.hasSuffix(".deb") { return "shippingbox" }
		return "doc"
	}
}

// MARK: - QR
enum QRCode {
	static func generate(from string: String) -> UIImage? {
		let context = CIContext()
		let filter = CIFilter.qrCodeGenerator()
		filter.message = Data(string.utf8)
		filter.correctionLevel = "M"

		guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else {
			return nil
		}
		guard let cg = context.createCGImage(output, from: output.extent) else { return nil }
		return UIImage(cgImage: cg)
	}
}
