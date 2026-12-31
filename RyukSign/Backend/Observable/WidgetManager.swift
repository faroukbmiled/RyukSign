//
//  WidgetManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import Combine
import WidgetKit
import BackgroundTasks
import Nuke

@MainActor
final class WidgetManager {
	static let shared = WidgetManager()

	nonisolated static let refreshTask = "ryuk.app.Feather.background.refresh"
	nonisolated static let processingTask = "ryuk.app.Feather.background.maintenance"

	private static let _maxUpdates = 8
	private static let _maxDownloads = 4
	nonisolated private static let _updateKinds: Set<String> = ["updates", "overview"]
	nonisolated private static let _refreshInterval: TimeInterval = 4 * 3600

	private var _cancellables = Set<AnyCancellable>()
	private var _icons: [String: Data] = [:]
	private var _refresh: Task<Void, Never>?

	private init() {}

	func start() {
		VPNSwitch.set = { isOn in
			// The control works without the app's setting, so turning it on turns that on too
			if isOn, BuiltInTunnel.isAllowed { UserDefaults.standard.set(true, forKey: BuiltInTunnel.enabledKey) }
			isOn ? try await BuiltInTunnel.shared.start() : await BuiltInTunnel.shared.stopAndWait()
		}

		AppUpdateChecker.shared.$updates
			.dropFirst()
			.debounce(for: .seconds(1), scheduler: RunLoop.main)
			.sink { [weak self] _ in Task { await self?.refresh() } }
			.store(in: &_cancellables)

		// Once when something changes and again when there's a speed to estimate from
		let downloads = DownloadStatus.shared.$state
			.map { [$0.count, $0.failures, $0.phase.hashValue] }
			.removeDuplicates()
			.dropFirst()
		downloads
			.debounce(for: .seconds(1), scheduler: RunLoop.main)
			.merge(with: downloads.debounce(for: .seconds(5), scheduler: RunLoop.main))
			.sink { [weak self] _ in Task { await self?.refresh() } }
			.store(in: &_cancellables)

		BuiltInTunnel.shared.$status
			.removeDuplicates()
			.dropFirst()
			.filter { [.connected, .disconnected, .invalid].contains($0) }
			.debounce(for: .milliseconds(300), scheduler: RunLoop.main)
			.sink { [weak self] _ in Task { await self?.refresh(reloads: true) } }
			.store(in: &_cancellables)

		Task { await refresh() }
	}

	/// One after another, a slow older one would save over newer data
	func refresh(reloads: Bool = false) async {
		let previous = _refresh
		let task = Task {
			await previous?.value
			await _update(reloads: reloads)
		}
		_refresh = task
		await task.value
	}

	private func _update(reloads: Bool) async {
		guard Storage.shared.loadError == nil else { return }
		await BuiltInTunnel.shared.waitUntilLoaded()
		let old = WidgetSnapshot.load()
		var new = old ?? WidgetSnapshot()

		new.certificate = Storage.shared.selectedCertificate.flatMap { certificate in
			certificate.expiration.map {
				WidgetSnapshot.Certificate(
					name: certificate.nickname ?? Storage.shared.getProvisionFileDecoded(for: certificate)?.Name ?? String.localized("Certificate"),
					expiration: $0,
					isRevoked: certificate.revoked
				)
			}
		}
		new.vpn = BuiltInTunnel.isEnabled
			? .init(interface: BuiltInTunnel.interfaceAddress, isReady: BuiltInTunnel.shared.status != .invalid)
			: nil

		// Nothing is known about updates until the repositories are in
		if !SourcesViewModel.shared.sources.isEmpty {
			let updates = AppUpdateChecker.shared.updates
			new.updateCount = updates.count
			new.updates = []
			for update in updates.prefix(Self._maxUpdates) {
				new.updates.append(.init(id: update.id, name: update.name, version: update.best.version, icon: await _icon(for: update)))
			}
		}

		new.downloads = await _downloads()

		let hasChanged = new != old
		if hasChanged { new.save() }
		if hasChanged || reloads { Self.reload() }
	}

	nonisolated static func reload() {
		WidgetCenter.shared.reloadAllTimelines()
		#if !targetEnvironment(macCatalyst)
		if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
		#endif
	}

	private func _downloads() async -> [WidgetSnapshot.Download] {
		let manager = DownloadManager.shared
		let running = manager.activeNetworkDownloads.count
		var result: [WidgetSnapshot.Download] = []

		for download in manager.downloads.prefix(Self._maxDownloads) {
			var item = WidgetSnapshot.Download(id: download.id, name: download.fileName, icon: await _icon(at: download.iconURL), state: .running)
			switch download.phase {
			case .paused: item.state = .paused
			case .importing, .signing, .installing, .completed: item.state = .processing
			case .queued, .downloading:
				let rate = Double(manager.currentDownloadSpeed) / Double(max(running, 1))
				if rate > 0, download.totalBytes > download.bytesDownloaded {
					item.start = .now - Double(download.bytesDownloaded) / rate
					item.end = .now + Double(download.totalBytes - download.bytesDownloaded) / rate
				}
			}
			result.append(item)
		}
		for record in DownloadHistory.shared.records {
			guard result.count < Self._maxDownloads else { break }
			guard !result.contains(where: { $0.name == record.fileName }) else { continue }
			let saved = DownloadHistory.shared.iconURL(for: record)
			let icon = FileManager.default.fileExists(atPath: saved.path) ? saved : record.iconURL
			result.append(.init(id: record.id, name: record.fileName, icon: await _icon(at: icon), state: record.failed ? .failed : .finished))
		}
		return result
	}

	private func _icon(at url: URL?) async -> Data? {
		guard let url else { return nil }
		if let icon = _icons[url.absoluteString] { return icon }
		// Session-lifetime cache: cap it instead of holding
		// every icon ever shown until the app is killed.
		if _icons.count >= 96 { _icons.removeAll() }
		let image = url.isFileURL ? UIImage(contentsOfFile: url.path) : try? await ImagePipeline.shared.image(for: url)
		let icon = image.map(Self._thumbnail)
		_icons[url.absoluteString] = icon
		return icon
	}

	nonisolated private static func _thumbnail(_ image: UIImage) -> Data {
		let size = CGSize(width: 90, height: 90)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.preferredRange = .standard
		return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
	}

	private func _icon(for update: AppUpdate) async -> Data? {
		if let icon = _icons[update.libraryUUID] { return icon }
		if _icons.count >= 96 { _icons.removeAll() }
		guard
			let app = AppUpdateChecker.shared.libraryApp(for: update),
			let directory = Storage.shared.getAppDirectory(for: app)
		else { return nil }

		let icon = await Task.detached(priority: .utility) { iconTest(directory).map(Self._thumbnail) }.value
		_icons[update.libraryUUID] = icon
		return icon
	}

	// MARK: Background refresh

	/// Background refresh runs for widgets that show updates and/or for
	/// background update notifications, whichever the user left enabled.
	/// Turning both off cancels any already-scheduled refresh.
	/// Strongest no-server setup iOS allows: two independent one-shot
	/// requests. BGAppRefresh gets short opportunistic wakes; BGProcessing
	/// gets longer idle/charging windows. earliestBeginDate is only a
	/// not-before floor — iOS alone decides whether/when either runs, and
	/// force-quitting the app stops both until it is opened again.
	nonisolated static func scheduleRefresh() {
		// Submit synchronously, before any async lookup: when the app is
		// entering the background iOS may suspend it before an async
		// WidgetCenter callback fires, which silently dropped every
		// scheduled wake (no background notifications at all). The widget
		// check below only ever cancels when both features are off.
		let wantsBackgroundNotifications = UpdateNotifications.backgroundChecksEnabled
		let refresh = BGAppRefreshTaskRequest(identifier: refreshTask)
		refresh.earliestBeginDate = Date(
			timeIntervalSinceNow: wantsBackgroundNotifications ? 5 * 60 : _refreshInterval
		)
		try? BGTaskScheduler.shared.submit(refresh)

		if wantsBackgroundNotifications {
			let processing = BGProcessingTaskRequest(identifier: processingTask)
			processing.requiresNetworkConnectivity = true
			processing.requiresExternalPower = false
			processing.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
			try? BGTaskScheduler.shared.submit(processing)
		} else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingTask)
			WidgetCenter.shared.getCurrentConfigurations { result in
				let hasUpdateWidget = (try? result.get())?.contains { _updateKinds.contains($0.kind) } ?? false
				if !hasUpdateWidget {
					BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshTask)
				}
			}
		}
	}

	func refreshInBackground() async {
		await SourcesViewModel.shared.refreshStale(Storage.shared.getSources())
		await AppUpdateChecker.shared.recompute()
		await refresh()
	}
}
