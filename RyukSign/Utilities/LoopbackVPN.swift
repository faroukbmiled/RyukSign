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
		UIApplication.open("localdevvpn://enable?scheme=ryuksign")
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
		let target = HeartbeatManager.shared.ipAddress
		let interfaces = _interfaces()
		if let source = _routeSource(for: target), let name = interfaces[source], _isTunnel(name) {
			return true
		}
		// Older LocalDevVPN builds put the whole /24 on the utun instead of routing the peer
		let subnet = target.split(separator: ".").dropLast().joined(separator: ".") + "."
		return interfaces.contains { _isTunnel($0.value) && $0.key.hasPrefix(subnet) }
	}

	private static func _isTunnel(_ name: String) -> Bool {
		name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp")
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

	private static func _interfaces() -> [String: String] {
		var head: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&head) == 0 else { return [:] }
		defer { freeifaddrs(head) }

		var result: [String: String] = [:]
		var cursor = head
		while let entry = cursor?.pointee {
			defer { cursor = entry.ifa_next }
			guard
				let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
				entry.ifa_flags & UInt32(IFF_UP) != 0
			else { continue }

			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
			result[String(cString: host)] = String(cString: entry.ifa_name)
		}
		return result
	}
}
