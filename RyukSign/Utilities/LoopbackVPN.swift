//
//  LoopbackVPN.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import IDeviceSwift

enum LoopbackVPN {
	static let autoConnectKey = "Feather.autoConnectLoopbackVPN"
	static let mobileDataFallbackKey = "RyukSign.serverOnMobileData"
	static let appStoreURL = "https://apps.apple.com/us/app/localdevvpn/id6755608044"
	static let gitHubURL = "https://github.com/jkcoxson/LocalDevVPN"

	private static var lastFailure: String?

	static var notConnectedMessage: String {
		lastFailure ?? String.localized("LocalDevVPN isn't connected. Connect it and try again.")
	}

	static var mobileDataMessage: String {
		InstallConnection.current == .direct
			? String.localized("Join Wi-Fi, turn on Personal Hotspot, or use Server.")
			: String.localized("iOS blocks IDevice installs on mobile data. Join Wi-Fi, turn mobile data off, or use Server.")
	}

	static var usesServerOnMobileData: Bool {
		UserDefaults.standard.object(forKey: mobileDataFallbackKey) as? Bool ?? false
	}

	static func isBlockedOnMobileData() async -> Bool {
		if InstallConnection.current == .direct { return NetworkInterfaces.localAddress == nil }
		return await Task.detached { _isTunnelUp && HeartbeatManager.shared.isBlockedOnCellular }.value
	}

	static var connectingTitle: String {
		BuiltInTunnel.isEnabled ? String.localized("Connecting to VPN") : String.localized("Connecting to LocalDevVPN")
	}

	static var isAutoConnectEnabled: Bool {
		UserDefaults.standard.object(forKey: autoConnectKey) as? Bool ?? true
	}

	static var shouldAutoConnect: Bool {
		(BuiltInTunnel.isEnabled || isAutoConnectEnabled) && FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile())
	}

	@MainActor
	static var isAppInstalled: Bool {
		URL(string: "localdevvpn://").map(UIApplication.shared.canOpenURL) ?? false
	}

	@MainActor
	static func connect() {
		UIApplication.open("localdevvpn://enable?scheme=ryuksign")
	}

	static var isConnected: Bool {
		_isTunnelUp && (HeartbeatManager.shared.isRsd || HeartbeatManager.shared.checkSocketConnection(timeoutInSeconds: 1).isConnected)
	}

	static func ensureConnected(timeout: TimeInterval = 60) async -> Bool {
		if isConnected { return true }
		lastFailure = nil
		if BuiltInTunnel.isEnabled { return await _connectBuiltIn() }

		guard await isAppInstalled else { return false }
		await connect()
		return await _waitUntilConnected(timeout)
	}

	private static func _connectBuiltIn() async -> Bool {
		do {
			try await BuiltInTunnel.shared.start()
			if await _waitUntilConnected(10) { return true }
			lastFailure = .localized("The VPN is on, but this device isn't responding.")
		} catch {
			lastFailure = error.localizedDescription
		}
		FileLogger.log("built-in VPN: \(lastFailure ?? "")", category: "install")
		return false
	}

	private static func _waitUntilConnected(_ timeout: TimeInterval) async -> Bool {
		let deadline = Date().addingTimeInterval(timeout)
		while Date() < deadline, !Task.isCancelled {
			try? await Task.sleep(nanoseconds: 500_000_000)
			let heartbeat = HeartbeatManager.shared
			guard isConnected else {
				if !heartbeat.isRsd, await isBlockedOnMobileData() { return false }
				continue
			}
			if !heartbeat.isRsd {
				// The TCP provider is rebuilt on the heartbeat thread, give it a beat before installing.
				heartbeat.start(true)
				try? await Task.sleep(nanoseconds: 1_000_000_000)
			}
			return true
		}
		return false
	}

	private static var _isTunnelUp: Bool {
		let target = HeartbeatManager.shared.ipAddress
		let interfaces = NetworkInterfaces.active()
		let source = _routeSource(for: target)
		// A regular VPN routes the peer too, but nothing answers there
		if BuiltInTunnel.isEnabled, source != BuiltInTunnel.interfaceAddress { return false }
		if let source, let name = interfaces[source], NetworkInterfaces.isTunnel(name) {
			return true
		}
		// Older LocalDevVPN builds put the whole /24 on the utun instead of routing the peer
		let subnet = target.split(separator: ".").dropLast().joined(separator: ".") + "."
		return interfaces.contains { NetworkInterfaces.isTunnel($0.value) && $0.key.hasPrefix(subnet) }
	}

	/// UDP connect sends nothing, it only makes the kernel pick the outgoing interface.
	private static func _routeSource(for host: String) -> String? {
		let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
		guard fd >= 0 else { return nil }
		defer { close(fd) }

		var remote = sockaddr_in()
		remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
		remote.sin_family = sa_family_t(AF_INET)
		remote.sin_port = in_port_t(9).bigEndian
		guard inet_pton(AF_INET, host, &remote.sin_addr) == 1 else { return nil }

		let connected = withUnsafePointer(to: &remote) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
		}
		guard connected == 0 else { return nil }

		var local = sockaddr_in()
		var length = socklen_t(MemoryLayout<sockaddr_in>.size)
		let named = withUnsafeMutablePointer(to: &local) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
		}
		guard named == 0 else { return nil }

		var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
		guard inet_ntop(AF_INET, &local.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
		let address = String(cString: buffer)
		return address == "0.0.0.0" ? nil : address
	}
}
