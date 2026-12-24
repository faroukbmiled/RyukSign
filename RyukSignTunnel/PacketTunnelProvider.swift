//
//  PacketTunnelProvider.swift
//  RyukSignTunnel
//
//  Created by Ryuk
//

import NetworkExtension
import WidgetKit

final class PacketTunnelProvider: NEPacketTunnelProvider {
	// An install moves megabytes, keepalives and status checks never come close
	private static let _busyBytes = 64 * 1024
	private static let _tick: TimeInterval = 15

	private let _queue = DispatchQueue(label: "RyukSignTunnel.idle")
	private var _idleTimer: DispatchSourceTimer?
	private var _lastUse = Date()
	private var _bytes = 0

	override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
		let configuration = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
		let device = configuration["device"] as? String ?? "10.7.0.1"
		let interface = configuration["interface"] as? String ?? "10.7.1.1"

		let ipv4 = NEIPv4Settings(addresses: [interface], subnetMasks: ["255.255.255.255"])
		ipv4.includedRoutes = [NEIPv4Route(destinationAddress: device, subnetMask: "255.255.255.255")]
		ipv4.excludedRoutes = [.default()]

		let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: device)
		settings.ipv4Settings = ipv4

		setTunnelNetworkSettings(settings) { [weak self] error in
			completionHandler(error)
			guard let self, error == nil else { return }
			self._reloadWidgets()
			if let timeout = configuration["idleTimeout"] as? TimeInterval, timeout > 0 { self._watchIdle(timeout) }
			self._reflect()
		}
	}

	override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
		_queue.async { self._idleTimer?.cancel() }
		_reloadWidgets()
		completionHandler()
	}

	// The app isn't running when the tunnel stops on its own
	private func _reloadWidgets() {
		WidgetCenter.shared.reloadAllTimelines()
		if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
	}

	// The app pings while an install runs, which covers its quiet stretches
	override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
		_queue.async { self._lastUse = Date() }
		completionHandler?(nil)
	}

	// Swapping source and destination loops peer traffic back to the device
	private func _reflect() {
		packetFlow.readPackets { [weak self] packets, protocols in
			guard let self else { return }
			let size = packets.reduce(0) { $0 + $1.count }
			self._queue.async { self._bytes += size }

			let reflected = packets.map { packet -> Data in
				guard packet.count >= 20, packet.first.map({ $0 >> 4 == 4 }) == true else { return packet }
				var packet = packet
				packet.withUnsafeMutableBytes { bytes in
					for index in 12..<16 { bytes.swapAt(index, index + 4) }
				}
				return packet
			}

			self.packetFlow.writePackets(reflected, withProtocols: protocols)
			self._reflect()
		}
	}

	private func _watchIdle(_ timeout: TimeInterval) {
		let timer = DispatchSource.makeTimerSource(queue: _queue)
		timer.schedule(deadline: .now() + Self._tick, repeating: Self._tick, leeway: .seconds(5))
		timer.setEventHandler { [weak self] in
			guard let self else { return }
			if self._bytes >= Self._busyBytes { self._lastUse = Date() }
			self._bytes = 0
			guard Date().timeIntervalSince(self._lastUse) >= timeout else { return }
			self._idleTimer?.cancel()
			self._reloadWidgets()
			self.cancelTunnelWithError(nil)
		}
		_queue.async { self._idleTimer = timer }
		timer.resume()
	}
}
