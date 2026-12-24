//
//  InstallConnection.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import IDeviceSwift

/// How IDevice installs reach this device
enum InstallConnection: CaseIterable {
	case direct
	case builtInVPN
	case localDevVPN

	enum Failure: LocalizedError {
		case notPaired
		case unreachable

		var errorDescription: String? {
			switch self {
			case .notPaired: .localized("Needs a lockdown pairing file made on a computer.")
			case .unreachable: .localized("Couldn't reach this device. Try again, or import a new pairing file.")
			}
		}
	}

	private static let _directKey = "RyukSign.directConnection"

	static var available: [Self] { allCases.filter(\._isAvailable) }

	static var current: Self {
		if direct._isAvailable, UserDefaults.standard.bool(forKey: _directKey) { return .direct }
		return BuiltInTunnel.isEnabled ? .builtInVPN : .localDevVPN
	}

	private var _isAvailable: Bool {
		switch self {
		case .direct: HeartbeatManager.shared.isRsd
		case .builtInVPN: BuiltInTunnel.isAllowed
		case .localDevVPN: true
		}
	}

	var title: String {
		switch self {
		case .direct: .localized("Without VPN")
		case .builtInVPN: .localized("Built-in VPN")
		case .localDevVPN: "LocalDevVPN"
		}
	}

	/// The VPN and lockdown read different pairing files
	var isPaired: Bool {
		FileManager.default.fileExists(atPath: self == .direct ? HeartbeatManager.directPairingFile() : HeartbeatManager.pairingFile())
	}

	/// iOS asks for permission the first time the built-in VPN is picked
	@MainActor
	func select() async throws {
		if self == .builtInVPN {
			try await BuiltInTunnel.shared.prepare()
		} else if BuiltInTunnel.isEnabled {
			BuiltInTunnel.shared.stop()
		}
		UserDefaults.standard.set(self == .builtInVPN, forKey: BuiltInTunnel.enabledKey)
		UserDefaults.standard.set(self == .direct, forKey: Self._directKey)
		if self != .direct { Task.detached { HeartbeatManager.shared.disconnectDirectly() } }
	}

	static func connectDirectly() async throws {
		guard direct.isPaired else { throw Failure.notPaired }
		guard let address = NetworkInterfaces.localAddress else { throw Failure.unreachable }
		do {
			try await Task.detached { try HeartbeatManager.shared.connectDirectly(from: address) }.value
			FileLogger.log("connected without a VPN", category: "install")
		} catch {
			FileLogger.error("direct connection failed: \(error.message)", category: "install")
			throw Failure.unreachable
		}
	}
}
