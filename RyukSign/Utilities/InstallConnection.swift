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
		case notConnected
		case mobileData

		var errorDescription: String? {
			switch self {
			case .notPaired: .localized("Needs a lockdown pairing file made on a computer.")
			case .unreachable: .localized("Couldn't reach this device. Try again, or import a new pairing file.")
			case .notConnected: LoopbackVPN.notConnectedMessage
			case .mobileData: current == .direct ? .localized("Join Wi-Fi or turn on Personal Hotspot.") : .localized("This needs Wi-Fi.")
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

	// MARK: Developer services

	/// Older versions have no developer services on the device itself
	static let hasDeveloperServices: Bool = {
		#if targetEnvironment(macCatalyst)
		false
		#else
		HeartbeatManager.shared.isRsd
		#endif
	}()

	static func openTunnel() async throws -> DeveloperTunnel {
		guard try await connect() else { throw Failure.mobileData }
		return try await open { try DeveloperTunnel() }
	}

	/// Nothing in the handshakes gives up by itself
	static func open<T>(limit: UInt64 = 30, _ work: @escaping () throws -> T) async throws -> T {
		let opening = Task { try await Thread.run(work) }
		let timeout = Task {
			try await Task.sleep(nanoseconds: limit * 1_000_000_000)
			opening.cancel()
		}
		defer { timeout.cancel() }

		do {
			return try await withTaskCancellationHandler { try await opening.value } onCancel: { opening.cancel() }
		} catch is CancellationError {
			try Task.checkCancellation()
			throw Failure.unreachable
		}
	}

	// MARK: Connecting

	/// - Returns: False when mobile data blocks it
	static func connect() async throws -> Bool {
		let isDirect = current == .direct
		let hasVPN = isDirect || !LoopbackVPN.shouldAutoConnect ? true : await LoopbackVPN.ensureConnected()
		let isBlocked = await LoopbackVPN.isBlockedOnMobileData()
		try Task.checkCancellation()
		if isBlocked { return false }

		if isDirect {
			try await _connectDirectly()
		} else if !hasVPN {
			throw Failure.notConnected
		}
		return true
	}

	private static func _connectDirectly() async throws {
		guard direct.isPaired else { throw Failure.notPaired }
		guard let address = NetworkInterfaces.localAddress else { throw Failure.unreachable }
		do {
			try await Task.detached { try HeartbeatManager.shared.connectDirectly(from: address) }.value
		} catch {
			FileLogger.error("direct connection failed: \(error.message)", category: "install")
			throw Failure.unreachable
		}
	}
}
