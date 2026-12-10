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
	static let appStoreURL = "https://apps.apple.com/us/app/localdevvpn/id6755608044"

	static var notConnectedMessage: String {
		.localized("LocalDevVPN isn't connected. Connect it and try again.")
	}

	static var isAutoConnectEnabled: Bool {
		UserDefaults.standard.object(forKey: autoConnectKey) as? Bool ?? true
	}

	static var shouldAutoConnect: Bool {
		isAutoConnectEnabled && FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile())
	}

	@MainActor
	static var isAppInstalled: Bool {
		URL(string: "localdevvpn://").map(UIApplication.shared.canOpenURL) ?? false
	}

	@MainActor
	static func connect() {
		UIApplication.open("localdevvpn://enable?scheme=feather")
	}

	static var isConnected: Bool {
		_isTunnelUp && (HeartbeatManager.shared.isRsd || HeartbeatManager.shared.checkSocketConnection(timeoutInSeconds: 1).isConnected)
	}

	/// Opens LocalDevVPN when the tunnel is down and waits for it to come up.
	static func ensureConnected(timeout: TimeInterval = 60) async -> Bool {
		if isConnected { return true }
		guard await isAppInstalled else { return false }

		await connect()

		let deadline = Date().addingTimeInterval(timeout)
		while Date() < deadline, !Task.isCancelled {
			try? await Task.sleep(nanoseconds: 500_000_000)
			guard isConnected else { continue }
			let heartbeat = HeartbeatManager.shared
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
		let subnet = HeartbeatManager.shared.ipAddress.split(separator: ".").dropLast().joined(separator: ".") + "."
		var head: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&head) == 0 else { return false }
		defer { freeifaddrs(head) }

		var cursor = head
		while let entry = cursor?.pointee {
			defer { cursor = entry.ifa_next }
			guard
				let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
				entry.ifa_flags & UInt32(IFF_UP) != 0,
				String(cString: entry.ifa_name).hasPrefix("utun")
			else { continue }

			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
			if String(cString: host).hasPrefix(subnet) { return true }
		}
		return false
	}
}
