//
//  BuiltInTunnel.swift
//  RyukSign
//
//  Created by Ryuk
//

import NetworkExtension
import IDeviceSwift

@MainActor
final class BuiltInTunnel: ObservableObject {
	static let shared = BuiltInTunnel()

	nonisolated static let enabledKey = "RyukSign.builtInTunnel"
	nonisolated static let idleTimeoutKey = "RyukSign.builtInTunnelIdleTimeout"

	nonisolated static let defaultIdleTimeout: TimeInterval = 300
	nonisolated static let idleTimeouts: [TimeInterval] = [60, 300, 900, 0]

	enum Failure: LocalizedError {
		case notAllowed
		case timedOut
		case disconnected(String?)

		var errorDescription: String? {
			switch self {
			case .notAllowed: .localized("This install was signed without VPN support.")
			case .timedOut: .localized("The built-in VPN didn't connect in time.")
			case .disconnected(let reason): reason ?? String.localized("The built-in VPN disconnected right away.")
			}
		}
	}

	@Published private(set) var status: NEVPNStatus = .invalid

	private var _manager: NETunnelProviderManager?
	private var _firstLoad: Task<Void, Never>?

	private init() {
		NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?._refresh() }
		}
		if Self.isAllowed { _firstLoad = Task { try? await _load() } }
	}

	// MARK: Availability

	nonisolated private static let _path = "PlugIns/RyukSignTunnel.appex"
	nonisolated private static let _extension = Bundle(url: Bundle.main.bundleURL.appendingPathComponent(_path))

	nonisolated static func isBundled(in app: URL) -> Bool {
		FileManager.default.fileExists(atPath: app.appendingPathComponent(_path).path)
	}

	nonisolated static var isBundled: Bool { _extension != nil }

	// Signing can strip the embedded profile, so the signatures are the only reliable source
	nonisolated static let isAllowed: Bool = [Bundle.main, _extension].allSatisfy { bundle in
		let entitlements = bundle?.executableURL.flatMap(MachOEntitlements.read(forExecutableAt:))
		let providers = entitlements?["com.apple.developer.networking.networkextension"] as? [String]
		return providers?.contains("packet-tunnel-provider") == true
	}

	nonisolated static var isEnabled: Bool {
		isAllowed && UserDefaults.standard.bool(forKey: enabledKey)
	}

	// MARK: Addresses

	/// The device answers on `ipAddress`, the tunnel itself sits in the next subnet
	nonisolated static var interfaceAddress: String {
		var parts = HeartbeatManager.shared.ipAddress.split(separator: ".").compactMap { UInt8($0) }
		guard parts.count == 4 else { return "10.7.1.1" }
		parts[2] ^= 1
		return parts.map(String.init).joined(separator: ".")
	}

	nonisolated static func isValidAddress(_ address: String) -> Bool {
		let fields = address.split(separator: ".", omittingEmptySubsequences: false)
		let parts = fields.compactMap { UInt8($0) }
		guard fields.count == 4, parts.count == 4, (1...254).contains(parts[3]) else { return false }
		switch (parts[0], parts[1]) {
		case (10, _), (172, 16...31), (192, 168): return true
		default: return false
		}
	}

	// MARK: Connection

	private func _load() async throws {
		_manager = try await NETunnelProviderManager.loadAllFromPreferences().first
		_refresh()
	}

	func waitUntilLoaded() async { await _firstLoad?.value }

	private func _refresh() {
		status = _manager?.connection.status ?? .invalid
	}

	/// iOS asks for permission when the profile is first added, so it's kept
	@discardableResult
	func prepare() async throws -> NETunnelProviderManager {
		guard Self.isAllowed, let identifier = Self._extension?.bundleIdentifier else { throw Failure.notAllowed }
		if _manager == nil { try await _load() }

		let manager = _manager ?? NETunnelProviderManager()
		let device = HeartbeatManager.shared.ipAddress
		let wanted: [String: Any] = [
			"device": device,
			"interface": Self.interfaceAddress,
			"idleTimeout": UserDefaults.standard.object(forKey: Self.idleTimeoutKey) as? TimeInterval ?? Self.defaultIdleTimeout
		]

		let current = manager.protocolConfiguration as? NETunnelProviderProtocol
		let isCurrent = manager.isEnabled
			&& current?.providerBundleIdentifier == identifier
			&& NSDictionary(dictionary: current?.providerConfiguration ?? [:]).isEqual(to: wanted)
		guard !isCurrent else { return manager }

		let configuration = NETunnelProviderProtocol()
		configuration.providerBundleIdentifier = identifier
		configuration.serverAddress = device
		configuration.providerConfiguration = wanted

		manager.protocolConfiguration = configuration
		manager.localizedDescription = Bundle.main.name
		manager.isEnabled = true
		try await manager.saveToPreferences()
		try await manager.loadFromPreferences()
		_manager = manager
		_refresh()
		return manager
	}

	/// The running tunnel keeps the settings it started with, so changes need a restart
	func applyChanges() async {
		guard _manager != nil else { return }
		let wasConnected = status == .connected
		if wasConnected {
			await stopAndWait()
		}
		_ = try? await prepare()
		if wasConnected { try? await start() }
	}

	func start(timeout: TimeInterval = 15) async throws {
		let connection = try await prepare().connection
		guard connection.status != .connected else { return }

		for _ in 0..<50 where connection.status == .disconnecting {
			try await Task.sleep(nanoseconds: 100_000_000)
		}
		try connection.startVPNTunnel()

		let begin = Date()
		var started = false
		while Date().timeIntervalSince(begin) < timeout {
			try await Task.sleep(nanoseconds: 250_000_000)
			switch connection.status {
			case .connected:
				return
			case .connecting, .reasserting:
				started = true
			case .disconnected, .invalid:
				guard started || Date().timeIntervalSince(begin) > 2 else { continue }
				throw Failure.disconnected(await Self._disconnectReason(connection))
			default:
				continue
			}
		}
		throw Failure.timedOut
	}

	func stop() {
		_manager?.connection.stopVPNTunnel()
	}

	func stopAndWait() async {
		await waitUntilLoaded()
		stop()
		for _ in 0..<30 where status != .disconnected { try? await Task.sleep(nanoseconds: 100_000_000) }
	}

	func removeProfile() async {
		stop()
		try? await _manager?.removeFromPreferences()
		_manager = nil
		_refresh()
	}

	// The async API reports the last error by throwing it
	private static func _disconnectReason(_ connection: NEVPNConnection) async -> String? {
		do {
			try await connection.fetchLastDisconnectError()
			return nil
		} catch {
			return error.localizedDescription
		}
	}

	/// Tells the tunnel it's in use, so it can't time out halfway through an install
	func keepingAwake<T>(_ work: () async throws -> T) async rethrows -> T {
		let pings = Task {
			while !Task.isCancelled {
				if status == .connected {
					try? (_manager?.connection as? NETunnelProviderSession)?.sendProviderMessage(Data([1]))
				}
				try? await Task.sleep(nanoseconds: 20_000_000_000)
			}
		}
		defer { pings.cancel() }
		return try await work()
	}
}
