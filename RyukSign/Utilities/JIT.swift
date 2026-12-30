//
//  JIT.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import IDeviceSwift

@MainActor
enum JIT {
	enum Failure: LocalizedError {
		case unavailable

		var errorDescription: String? {
			.localized("Couldn't start the debugger. Restart your device and try again.")
		}
	}

	private static var _opening: Set<String> = []

	static func open(_ app: AppInfoPresentable, _ identifier: String) {
		guard _isDebuggable(app) else {
			return Toast.error(.localized("JIT needs an app signed with a development certificate."))
		}
		guard InstallConnection.current.isPaired else {
			return UIAlertController.showAlertWithCancel(
				title: .localized("Pair This Device"),
				message: .localized("This connects like IDevice installs. Choose IDevice in Installation and pair this device."),
				actions: [UIAlertAction(title: .localized("Settings"), style: .default) { _ in
					AppNavigationManager.shared.open(.vpn, in: .settings)
				}]
			)
		}
		guard _opening.insert(identifier).inserted else { return }
		Toast.info(.localized("Turning on JIT"), systemImage: MenuAction.openWithJIT.systemImage)

		Task {
			// The app freezes when its debugger is suspended
			let keepAlive = BackgroundTaskManager(
				taskName: "JIT",
				expirationTitle: .localized("JIT paused"),
				expirationBody: .localized("Open RyukSign to continue")
			)
			keepAlive.start()
			defer { keepAlive.stop() }

			do {
				try await BuiltInTunnel.shared.keepingAwake {
					let session = try await _start(identifier)
					_opening.remove(identifier)
					if let session { try await _serve(session) }
				}
				FileLogger.log("\(identifier) is done", category: "jit")
			} catch {
				if _opening.remove(identifier) != nil { Toast.error(error.message) }
				FileLogger.error("\(identifier): \(error.message)", category: "jit")
			}
		}
	}

	private static func _start(_ identifier: String) async throws -> (() throws -> Void)? {
		var tunnel = try await InstallConnection.openTunnel()
		if !tunnel.hasDeveloperImage {
			try await DeveloperImage.mount(with: tunnel)
			tunnel = try await InstallConnection.openTunnel()
			guard tunnel.hasDeveloperImage else { throw Failure.unavailable }
		}

		let session = try await InstallConnection.open { [tunnel] in try tunnel.openWithJIT(identifier) }
		FileLogger.log("opened \(identifier), \(session == nil ? "detached" : "staying attached")", category: "jit")
		return session
	}

	/// The debugger doesn't notice when the VPN goes away
	private static func _serve(_ session: @escaping () throws -> Void) async throws {
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask { try await Thread.run(session) }
			group.addTask {
				while InstallConnection.current == .direct || LoopbackVPN.isConnected {
					try await Task.sleep(nanoseconds: 30_000_000_000)
				}
				throw InstallConnection.Failure.notConnected
			}
			defer { group.cancelAll() }
			_ = try await group.next()
		}
	}

	private static func _isDebuggable(_ app: AppInfoPresentable) -> Bool {
		guard
			let url = Storage.shared.getAppDirectory(for: app),
			let executable = Bundle(url: url)?.executableURL
		else { return false }
		return MachOEntitlements.read(forExecutableAt: executable)?["get-task-allow"] as? Bool ?? false
	}
}

// MARK: - DeveloperImage
/// Apple's debugging tools, gone after every restart
@MainActor
private enum DeveloperImage {
	private static let _source = URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages")!
	private static let _variant = DeveloperTunnel.usesCryptex ? "Xcode_iOS_DDI_Cryptex" : "Xcode_iOS_DDI_Personalized"
	private static let _files = ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"]
		+ (DeveloperTunnel.usesCryptex ? ["Image.dmg.cryptex_info", "Image.dmg.root_hash"] : [])

	private static var _mounting: Task<Void, Error>?

	static func mount(with tunnel: DeveloperTunnel) async throws {
		if let _mounting { return try await _mounting.value }

		let task = Task {
			defer { _mounting = nil }
			let folder = try await _download()
			do {
				try await InstallConnection.open(limit: 180) { try tunnel.mountDeveloperImage(from: folder) }
			} catch {
				// Newer versions can need a newer image
				try? FileManager.default.removeItem(at: folder)
				throw error
			}
		}
		_mounting = task
		try await task.value
	}

	private static func _download() async throws -> URL {
		let manager = FileManager.default
		let folder = URL.cachesDirectory.appendingPathComponent(_variant, isDirectory: true)
		guard !manager.fileExists(atPath: folder.path) else { return folder }

		Toast.info(.localized("Downloading Apple's developer image"), systemImage: "arrow.down.circle", duration: .long)
		let staging = manager.uniqueTemporaryDirectory("DeveloperImage")
		try manager.createDirectoryIfNeeded(at: staging)
		defer { try? manager.removeItem(at: staging) }

		for file in _files {
			let (url, response) = try await URLSession.shared.download(from: _source.appendingPathComponent(_variant).appendingPathComponent(file))
			guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
			try manager.moveItem(at: url, to: staging.appendingPathComponent(file))
		}
		try manager.moveItem(at: staging, to: folder)
		return folder
	}
}
