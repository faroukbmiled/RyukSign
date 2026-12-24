//
//  NetworkInterfaces.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

enum NetworkInterfaces {
	/// Names of the active interfaces by IPv4 address
	static func active() -> [String: String] {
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

	static var localAddress: String? {
		let interfaces = active().filter { !$0.key.hasPrefix("169.254.") }.sorted { $0.value < $1.value }
		let match = interfaces.first { $0.value.hasPrefix("en") } ?? interfaces.first { $0.value.hasPrefix("bridge") }
		return match?.key
	}

	static func isTunnel(_ name: String) -> Bool {
		name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp")
	}
}
