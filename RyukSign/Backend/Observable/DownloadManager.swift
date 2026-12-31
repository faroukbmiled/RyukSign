//
//  DownloadManager.swift
//  RyukSign
//
//  Created by samara on 3.05.2025.
//

import Foundation
import Combine
import UIKit
import UserNotifications
import BackgroundTasks
import ActivityKit
import AltSourceKit

class DownloadManager: NSObject, ObservableObject {
	static let shared = DownloadManager()

	protocol ErrorDelegate: AnyObject {
		func showUIErrorMessage(title: String, message: String)
	}
	
	weak var errorDelegate: ErrorDelegate?
	
	@Published var downloads: [Download] = []
	@Published var recent: [DownloadRecord] = []
	/// Not published, it changes every second and half the app watches this class
	var currentDownloadSpeed: Int64 = 0

	var manualDownloads: [Download] {
		downloads.filter { isManualDownload($0.id) }
	}

	var activeNetworkDownloads: [Download] {
		downloads.filter { !$0.onlyArchiving && ($0.isActive || $0.progress > 0) && $0.progress < 1.0 && !$0.isPaused }
	}

	/// Unpacking or auto signing. Both hold the keep-alive open.
	var processingDownloads: [Download] {
		downloads.filter { $0.phase == .importing || $0.phase == .signing }
	}

	var hasUnfinishedWork: Bool {
		downloads.contains { $0.isActive || $0.isImporting || $0.isSigning || ($0.progress > 0 && $0.progress < 1.0) }
	}

	var _backgroundSession: URLSession!
	var _foregroundSession: URLSession!
	var backgroundCompletionHandler: (() -> Void)?

	var isAppInBackground = false
	var backgroundEntryTime: Date?

	var backgroundTaskManager: BackgroundTaskManager?
	private var importObservers: [String: AnyCancellable] = [:]
	private var unfinishedObserver: AnyCancellable?
	var progressUpdateTimer: Timer?

	// `Any?` so the property carries no availability requirement (ActivityKit is 16.1+, app deploys to 16.0).
	var downloadActivity: Any?

	#if !targetEnvironment(macCatalyst)
	@available(iOS 16.2, *)
	var _downloadActivity: Activity<DownloadActivityAttributes>? {
		get { downloadActivity as? Activity<DownloadActivityAttributes> }
		set { downloadActivity = newValue }
	}
	#endif
	var lastUpdateTime: Date = Date()
	/// Last manager-wide publish per external (Telegram) download.
	private var _lastExternalPublish: [String: Date] = [:]
	/// Last progress step enqueued per external download, so
	/// per-chunk reports are dropped before they reach the
	/// main queue instead of after. Guarded by its lock:
	/// callers report from TDLib/URLSession delegate queues.
	private let _externalProgressLock = NSLock()
	private var _externalProgressStep: [String: Int] = [:]
	private var _externalProgressAt: [String: Date] = [:]
	var updateThrottle: TimeInterval = 2.0

	/// Makes the next Live Activity / progress notification skip the update throttle.
	func forceNextProgressUpdate() { lastUpdateTime = .distantPast }
	var activityStateTask: Task<Void, Never>?
	// Guards the race where a Live Activity is mid-creation (`downloadActivity == nil`) and the
	// progress timer would otherwise post a fallback notification.
	var isCreatingLiveActivity = false

	private var speedTracker = DownloadSpeedTracker()
	/// Downloads created but not yet appended (the append
	/// hops to main): a fast double-tap on GET used to
	/// pass the existing-download check twice and start
	/// two downloads of the same URL. Guarded by lock —
	/// startDownload is not main-actor isolated.
	private var _startingDownloads: [URL: Download] = [:]
	private let _startingLock = NSLock()

	var completedDownloadNames: [String] = []
	var isActivityShowingCompletion = false

	// Every download in this Live Activity session, incl. ones downloaded but not yet archived.
	var allActivityDownloads: [String: (fileName: String, downloaded: Int64, total: Int64)] = [:]

	// Downloads that finished downloading (X in the X/Y counter) — distinct from archiving completion.
	var finishedDownloadingIDs: Set<String> = []

	override init() {
		super.init()

		let foregroundConfig = URLSessionConfiguration.default
		foregroundConfig.timeoutIntervalForRequest = 60
		foregroundConfig.timeoutIntervalForResource = 7200 // 2 hours
		foregroundConfig.httpShouldUsePipelining = true
		foregroundConfig.allowsExpensiveNetworkAccess = true
		foregroundConfig.allowsConstrainedNetworkAccess = true
		foregroundConfig.httpMaximumConnectionsPerHost = 10
		foregroundConfig.multipathServiceType = .handover
		foregroundConfig.waitsForConnectivity = false

		_foregroundSession = URLSession(configuration: foregroundConfig, delegate: self, delegateQueue: .main)

		let backgroundConfig: URLSessionConfiguration = URLSessionConfiguration.background(withIdentifier: "ryuk2.anoxclan.com.background")
		backgroundConfig.isDiscretionary = false // don't wait for ideal conditions
		backgroundConfig.sessionSendsLaunchEvents = true
		backgroundConfig.shouldUseExtendedBackgroundIdleMode = false
		backgroundConfig.timeoutIntervalForRequest = 60
		backgroundConfig.timeoutIntervalForResource = 7200 // 2 hours
		backgroundConfig.httpShouldUsePipelining = true
		backgroundConfig.allowsExpensiveNetworkAccess = true
		backgroundConfig.allowsConstrainedNetworkAccess = true
		backgroundConfig.httpMaximumConnectionsPerHost = 10
		backgroundConfig.waitsForConnectivity = false
		backgroundConfig.networkServiceType = .responsiveData

		_backgroundSession = URLSession(configuration: backgroundConfig, delegate: self, delegateQueue: .main)

		requestNotificationPermissions()

		recent = Array(DownloadHistory.shared.interrupted.prefix(Self.recentLimit))
		removeUnusedResumeData()
		unfinishedObserver = $downloads
			.map { $0.map(\.id) }
			.removeDuplicates()
			.dropFirst()
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.saveUnfinished() }

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(appWillEnterBackground),
			name: UIApplication.willResignActiveNotification,
			object: nil
		)
		
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(appDidBecomeActive),
			name: UIApplication.didBecomeActiveNotification,
			object: nil
		)
		
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(appWillTerminate),
			name: UIApplication.willTerminateNotification,
			object: nil
		)

		// Live Activity control notifications from the widget extension.
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handlePauseDownloadsNotification),
			name: NSNotification.Name("PauseDownloads"),
			object: nil
		)

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleResumeDownloadsNotification),
			name: NSNotification.Name("ResumeDownloads"),
			object: nil
		)
	}

	deinit {
		NotificationCenter.default.removeObserver(self)
	}
	
	// Audio sessions can only be activated while the app is still foreground.
	private func ensureKeepAlive() {
		guard backgroundTaskManager == nil else { return }

		let manager = BackgroundTaskManager(
			taskName: "DownloadManager",
			expirationTitle: .localized("Downloads continuing"),
			expirationBody: .localized("Downloads and imports continue in the background")
		)
		manager.start()
		backgroundTaskManager = manager
		startProgressTimer()
	}

	private func releaseKeepAliveIfIdle() {
		guard !hasUnfinishedWork else { return }
		backgroundTaskManager?.stop()
		backgroundTaskManager = nil
		endProgressTimer()
	}

	func beginImport(for download: Download) {
		download.beginImport()

		// Unpacking has no session callbacks to piggyback on.
		importObservers[download.id] = download.$unpackageProgress
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in
				self?.updateLiveActivity(activeDownloads: [])
			}

		if isAppInBackground { ensureKeepAlive() }
	}

	func endImport(for download: Download) {
		importObservers.removeValue(forKey: download.id)
		download.endImport()
	}

	private func requestNotificationPermissions() {
		NotificationRouter.registerCategories()
		UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge, .providesAppNotificationSettings]) { _, _ in }
		
		UNUserNotificationCenter.current().delegate = self
	}
	
	@objc private func appWillEnterBackground() {
		isAppInBackground = true
		backgroundEntryTime = Date()

		DispatchQueue.global(qos: .userInitiated).async { [weak self] in
			guard let self = self else { return }

			guard self.hasUnfinishedWork else { return }

			DispatchQueue.main.async {
				self.ensureKeepAlive()
			}
		}
	}

	@objc private func appDidBecomeActive() {
		isAppInBackground = false
		backgroundEntryTime = nil
		// Everything below (Live Activity teardown, pending
		// queue, resuming downloads) used to run synchronously
		// in the didBecomeActive broadcast, competing with
		// every cell's foreground refresh in frame one.
		// None of it is frame-critical: run it once the UI
		// has painted and settled.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
			guard let self, !self.isAppInBackground else { return }
			self._didBecomeActiveDeferred()
		}
	}

	private func _didBecomeActiveDeferred() {

		backgroundTaskManager?.stop()
		backgroundTaskManager = nil

		UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])

		let hasActiveDownloads = downloads.contains { download in
			(download.isActive && !download.isPaused) ||
			(download.progress > 0 && download.progress < 1.0 && !download.isPaused) ||
			(download.unpackageProgress > 0 && download.unpackageProgress < 1.0)
		}

		let hasPausedDownloads = downloads.contains { download in
			download.isPaused && download.progress > 0 && download.progress < 1.0
		}

		if downloadActivity != nil && !hasActiveDownloads && !hasPausedDownloads && processingDownloads.isEmpty {
			dismissLiveActivityImmediately()
			completedDownloadNames = []
			isActivityShowingCompletion = false
			allActivityDownloads = [:] 
			finishedDownloadingIDs = []
		}
		dismissFinishedLiveActivities()

		processPendingDownloads()

		for download in downloads where download.isPaused && !download.isPausedByUser {
			resumeDownload(download)
		}

		let pausedDownloads = downloads.filter { $0.isPaused }
		if !pausedDownloads.isEmpty && downloadActivity != nil {
			let activeDownloads = self.downloads.filter {
				($0.progress > 0 && $0.progress < 1.0) ||
				($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
			}
			if !activeDownloads.isEmpty {
				self.forceNextProgressUpdate()
				self.updateLiveActivity(activeDownloads: activeDownloads)
			}
		}
	}
	
	@objc private func handlePauseDownloadsNotification() {
		DispatchQueue.main.async {
			self.pauseAllDownloads()
		}
	}

	@objc private func handleResumeDownloadsNotification() {
		DispatchQueue.main.async {
			self.resumeAllDownloads()
		}
	}

	@objc private func appWillTerminate() {
		// Must finish fast (synchronous, time-limited) to avoid watchdog termination.
		backgroundTaskManager?.stop()
		backgroundTaskManager = nil

		endProgressTimer()

		#if !targetEnvironment(macCatalyst)
		if #available(iOS 16.2, *), let activity = _downloadActivity {
			Task {
				await activity.end(nil, dismissalPolicy: .immediate)
			}
			downloadActivity = nil
		}
		#endif

		let saveGroup = DispatchGroup()
		let deadline = DispatchTime.now() + .milliseconds(500)

		for download in downloads {
			if let task = download.task, task.state == .running {
				saveGroup.enter()
				task.cancel { resumeData in
					download.resumeData = resumeData
					self.saveResumeData(for: download)
					saveGroup.leave()
				}
			}
		}

		_ = saveGroup.wait(timeout: deadline)
	}
	
	
	private func startProgressTimer() {
		guard progressUpdateTimer == nil else { return }

		let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
			self?.handleProgressTick()
		}

		RunLoop.main.add(timer, forMode: .common)
		progressUpdateTimer = timer
	}

	private func endProgressTimer() {
		progressUpdateTimer?.invalidate()
		progressUpdateTimer = nil
	}

	private func handleProgressTick() {
		sampleDownloadSpeed()

		if isAppInBackground {
			updateMergedProgressNotification()
		} else if activeNetworkDownloads.isEmpty && processingDownloads.isEmpty {
			endProgressTimer()
		}
	}

	private func sampleDownloadSpeed() {
		guard !activeNetworkDownloads.isEmpty else {
			speedTracker.reset()
			if currentDownloadSpeed != 0 { currentDownloadSpeed = 0 }
			return
		}

		// Finished downloads stay in the sum to keep the total monotonic.
		let totalBytes = downloads.reduce(Int64(0)) { $0 + ($1.onlyArchiving ? 0 : $1.bytesDownloaded) }
		let speed = speedTracker.sample(totalBytes: totalBytes)
		if currentDownloadSpeed != speed { currentDownloadSpeed = speed }
	}
	
	private func processPendingDownloads() {
		for download in downloads where !download.isImporting {
			guard let pendingURL = download.pendingFileURL else { continue }
			try? handlePackageFile(url: pendingURL, dl: download)
		}
	}
	
	func saveResumeData(for download: Download) {
		guard let resumeData = download.resumeData else { return }
		
		try? resumeData.write(to: resumeDataURL(for: download))
	}
	
	private func loadResumeData(for download: Download) -> Data? {
		try? Data(contentsOf: resumeDataURL(for: download))
	}

	func removeResumeData(for download: Download) {
		try? FileManager.default.removeItem(at: resumeDataURL(for: download))
	}

	private func resumeDataURL(for download: Download) -> URL {
		Self.resumeDataURL(for: download.id)
	}

	/// Hashed, ids of source apps contain their download URL
	static func resumeDataURL(for id: String) -> URL {
		URL.documentsDirectory.appendingPathComponent("ResumeData_\(id.sha256() ?? id).data")
	}
	
	// MARK: - Notification Methods

	func updateMergedProgressNotification() {
		// Actively downloading only — archiving doesn't show progress notifications.
		let activeDownloads = downloads.filter {
			(($0.isActive || $0.progress > 0) && $0.progress < 1.0 && !$0.isPaused)
		}

		let pausedDownloads = downloads.filter {
			$0.progress > 0 && $0.progress < 1.0 && $0.isPaused
		}

		guard !activeDownloads.isEmpty || !pausedDownloads.isEmpty else {
			UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])

			guard processingDownloads.isEmpty else {
				updateLiveActivity(activeDownloads: [])
				return
			}

			endLiveActivity()

			releaseKeepAliveIfIdle()

			return
		}

		// Imports (onlyArchiving) are excluded — no network bytes, they'd show a phantom 0% entry.
		if activeDownloads.isEmpty && !pausedDownloads.isEmpty {
			updateLiveActivityWithPausedState(activeDownloads: pausedDownloads)
		} else {
			let downloadingOnly = downloads.filter { !$0.onlyArchiving && $0.progress > 0 && $0.progress < 1.0 && !$0.isPaused }
			updateLiveActivity(activeDownloads: downloadingOnly)
		}

		// Live Activities are the primary progress UI; only fall back to a local notification when
		// they're genuinely unavailable. (Don't branch on `downloadActivity != nil` — it's
		// momentarily false mid-creation, which would race a stray notification onscreen.)
		#if !targetEnvironment(macCatalyst)
		if #available(iOS 16.2, *), ActivityAuthorizationInfo().areActivitiesEnabled {
			if downloadActivity == nil && !isCreatingLiveActivity {
				startLiveActivityIfNeeded()
			}
			UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])
			return
		}
		#endif

		// Network downloads only — imports must not produce a stuck 0% notification.
		let notifiableDownloads = activeDownloads.filter { !$0.onlyArchiving }
		guard !notifiableDownloads.isEmpty else {
			UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])
			return
		}

		let content = UNMutableNotificationContent()

		if notifiableDownloads.count == 1 {
			let download = notifiableDownloads[0]
			let percent = Int(download.progress * 100)
			let bytesFormatted = formatBytes(download.bytesDownloaded)
			let totalFormatted = formatBytes(download.totalBytes)

			content.title = download.fileName
			content.body = "Downloading \(percent)% • \(bytesFormatted) / \(totalFormatted)"
		} else {
			let totalProgress = notifiableDownloads.reduce(0.0) { $0 + $1.progress }
			let averageProgress = totalProgress / Double(notifiableDownloads.count)
			let percent = Int(averageProgress * 100)

			let totalBytesDownloaded = notifiableDownloads.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
			let totalBytesExpected = notifiableDownloads.reduce(Int64(0)) { $0 + $1.totalBytes }

			let bytesFormatted = formatBytes(totalBytesDownloaded)
			let totalFormatted = formatBytes(totalBytesExpected)

			content.title = "WasmSign"
			content.body = "Downloading \(notifiableDownloads.count) files \(percent)% • \(bytesFormatted) / \(totalFormatted)"
		}

		content.sound = nil
		content.interruptionLevel = .passive
		NotificationRouter.configure(content, kind: .download, route: .downloads)

		let request = UNNotificationRequest(
			identifier: "merged_download_progress",
			content: content,
			trigger: nil
		)

		UNUserNotificationCenter.current().add(request)
	}
	
	func sendSystemNotification(title: String, body: String, identifier: String) {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		NotificationRouter.configure(content, kind: .download, route: .downloads)
		
		let request = UNNotificationRequest(
			identifier: identifier,
			content: content,
			trigger: nil
		)
		
		UNUserNotificationCenter.current().add(request)
	}
	
	func send(_ alert: DownloadAlert, for download: Download, status: String) {
		alert.send(status, body: download.fileName, id: "completion_\(download.id)")
	}

	// MARK: - Helper Methods
	
	private func formatBytes(_ bytes: Int64) -> String {
		let formatter = ByteCountFormatter()
		formatter.countStyle = .binary
		return formatter.string(fromByteCount: bytes)
	}
	
	// MARK: - Public Methods
	
	func startDownload(from url: URL, id: String = UUID().uuidString, appName: String? = nil, appDescription: String? = nil, origin: AppOrigin? = nil, resumes: Bool = false) -> Download {
        if let existingDownload = downloads.first(where: { $0.url == url }) {
            resumeDownload(existingDownload)
            return existingDownload
        }
        _startingLock.lock()
        if let starting = _startingDownloads[url] {
            _startingLock.unlock()
            return starting
        }
        _startingLock.unlock()

        let download = Download(id: id, url: url, appName: appName, appDescription: appDescription)
        download.origin = origin
        download.isActive = true

		let session = isAppInBackground ? _backgroundSession! : _foregroundSession!

		var request = URLRequest(url: url)
		request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
		request.networkServiceType = .responsiveData
		request.allowsExpensiveNetworkAccess = true
		request.allowsConstrainedNetworkAccess = true
		// No Accept-Encoding: IPA is incompressible and gzip breaks Range/resume.

		// Auth headers for premium sources.
		RyukSignAPI.applyAuthHeaders(to: &request)
		request.setValue(UserAgentSettings.value(forSource: origin?.source), forHTTPHeaderField: "User-Agent")

		let resumeData = resumes ? loadResumeData(for: download) : nil
		removeResumeData(for: download)

		let task = resumeData.map(session.downloadTask(withResumeData:)) ?? session.downloadTask(with: request)
		download.task = task
		task.priority = 1.0
		_startingLock.lock()
		_startingDownloads[url] = download
		_startingLock.unlock()

		DispatchQueue.main.async {
			self.objectWillChange.send()
			if !self.downloads.contains(where: { $0 === download }) {
				self.downloads.append(download)
			}
			self._startingLock.lock()
			self._startingDownloads.removeValue(forKey: url)
			self._startingLock.unlock()
			// Delegate needs it registered before finishing.
			task.resume()

			self.startProgressTimer()

			if self.isAppInBackground {
				self.ensureKeepAlive()
			}

			// BGContinuedProcessingTask keeps work going in the background on iOS 19+.
			if #available(iOS 19.0, *) {
				if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
					appDelegate.submitContinuedProcessingTask()
				}
			}

			Task {
				self.startLiveActivityIfNeeded()
			}
		}

		return download
	}
	
	@discardableResult
	func startArchive(from url: URL, id: String = UUID().uuidString, appName: String? = nil, completion: ((Error?) -> Void)? = nil) -> Download {
		let download = Download(id: id, url: url, onlyArchiving: true, appName: appName)
		download.isActive = true

		DispatchQueue.main.async {
			self.objectWillChange.send()
			self.downloads.append(download)
			self.beginImport(for: download)
		}

		DispatchQueue.global().async {
			FR.handlePackageFile(url, download: download) { result in
				switch result {
				case .failure(let error):
					UINotificationFeedbackGenerator().notificationOccurred(.error)

					if let completion = completion {
						// Caller owns the error UI; don't also fire the generic delegate alert.
						DispatchQueue.main.async { completion(error) }
					} else if !self.isAppInBackground {
						self.errorDelegate?.showUIErrorMessage(
							title: .localized("Import Failed"),
							message: error.localizedDescription
						)
					}

					DispatchQueue.main.async { self.finishImport(of: download, error: error) }
				case .success(let app):
					DispatchQueue.main.async {
						self.objectWillChange.send()
						download.unpackageProgress = 1.0
						completion?(nil)
						self.autoSignOrFinish(app, for: download)
					}
				}
			}
		}

		return download
	}
	
	/// A download driven by another engine (Telegram/TDLib) shown in the
	/// Downloads tab like any other: progress, pause/resume/cancel, Live Activity.
	@discardableResult
	func startExternalDownload(
		id: String, fileName: String, totalBytes: Int64,
		pause: @escaping () -> Void, resume: @escaping () -> Void, cancel: @escaping () -> Void
	) -> Download {
		if let existing = downloads.first(where: { $0.id == id }) { return existing }
		let download = Download(id: id, url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(fileName), appName: fileName)
		download.externalPause = pause
		download.externalResume = resume
		download.externalCancel = cancel
		download.totalBytes = totalBytes
		download.isActive = true
		DispatchQueue.main.async {
			self.objectWillChange.send()
			self.downloads.append(download)
			self.startProgressTimer()
			if self.isAppInBackground { self.ensureKeepAlive() }
			Task { self.startLiveActivityIfNeeded() }
		}
		return download
	}

	func updateExternalProgress(_ download: Download, bytesDownloaded: Int64, totalBytes: Int64) {
		// Drop per-chunk reports here, on the caller's queue:
		// enqueueing every chunk on main (even with the
		// publish throttle below) kept the main queue busy
		// for the whole transfer. Half-percent steps match
		// the native didWriteData gate; unknown totals fall
		// back to a 0.2s cadence. Completion always passes.
		let step = totalBytes > 0
			? min(200, Int(Double(bytesDownloaded) / Double(totalBytes) * 200))
			: -1
		_externalProgressLock.lock()
		let now = Date()
		let passes = step >= 200
			|| (step >= 0 && _externalProgressStep[download.id] != step)
			|| (step < 0 && now.timeIntervalSince(_externalProgressAt[download.id] ?? .distantPast) >= 0.2)
		if passes {
			_externalProgressStep[download.id] = step
			_externalProgressAt[download.id] = now
		}
		_externalProgressLock.unlock()
		guard passes else { return }

		DispatchQueue.main.async {
			download.bytesDownloaded = bytesDownloaded
			if totalBytes > 0 { download.totalBytes = totalBytes }
			download.progress = download.totalBytes > 0
				? min(1, Double(bytesDownloaded) / Double(download.totalBytes)) : 0
			// TDLib reports per chunk; publishing manager-wide
			// on every chunk redraws every observing screen
			// (Home shelf, Downloads, tab bar) mid-scroll. The
			// per-download publishers still fire, and progress
			// models already throttle their own redraw to 0.2s.
			let now = Date()
			if now.timeIntervalSince(self._lastExternalPublish[download.id] ?? .distantPast) >= 0.2 {
				self._lastExternalPublish[download.id] = now
				self.objectWillChange.send()
			}
		}
	}

	/// Removes an external download. `recordHistory` false when an import
	/// entry takes over (IPA), so history is not duplicated.
	func finishExternalDownload(_ download: Download, error: Error? = nil, recordHistory: Bool = true) {
		DispatchQueue.main.async {
			download.isActive = false
			download.isPaused = false
			if error == nil { download.progress = 1; download.bytesDownloaded = max(download.bytesDownloaded, download.totalBytes) }
			if recordHistory {
				self.record(download, outcome: error == nil ? .imported : .failed, error: error)
			}
			self.downloads.removeAll { $0.id == download.id }
			self.allActivityDownloads.removeValue(forKey: download.id)
			self.finishedDownloadingIDs.remove(download.id)
			if self.downloads.isEmpty { self.endLiveActivity() }
			self.releaseKeepAliveIfIdle()
		}
	}

	func resumeDownload(_ download: Download) {
		download.isPausedByUser = false
		if download.isExternal {
			download.externalResume?()
			download.isPaused = false
			download.isActive = true
			DispatchQueue.main.async {
				self.objectWillChange.send()
				self.startProgressTimer()
				if self.isAppInBackground { self.ensureKeepAlive() }
			}
			return
		}
		if download.resumeData == nil {
			download.resumeData = loadResumeData(for: download)
		}
		
		let session = isAppInBackground ? _backgroundSession : _foregroundSession
		
		if let resumeData = download.resumeData {
			let task = session!.downloadTask(withResumeData: resumeData)
			download.task = task
			task.resume()
			download.isActive = true
			download.isPaused = false
		} else {
			let url = download.task?.originalRequest?.url ?? download.url
			var request = URLRequest(url: url)
			RyukSignAPI.applyAuthHeaders(to: &request)
			request.setValue(UserAgentSettings.value(forSource: download.origin?.source), forHTTPHeaderField: "User-Agent")
			let task = session!.downloadTask(with: request)
			download.task = task
			task.resume()
			download.isActive = true
			download.isPaused = false
		}
		
		DispatchQueue.main.async {
			self.startProgressTimer()

			let activeDownloads = self.downloads.filter {
				($0.progress > 0 && $0.progress < 1.0) ||
				($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
			}
			if !activeDownloads.isEmpty && self.downloadActivity != nil {
				self.forceNextProgressUpdate()
				self.updateLiveActivity(activeDownloads: activeDownloads)
			}
		}
	}

	func pauseDownload(_ download: Download, byUser: Bool = true) {
		guard download.canPause else { return }
		download.isPausedByUser = byUser
		if download.isExternal {
			download.externalPause?()
			download.isPaused = true
			download.isActive = false
			DispatchQueue.main.async { self.objectWillChange.send() }
			return
		}
		download.task?.cancel { resumeData in
			download.resumeData = resumeData
			self.saveResumeData(for: download)
		}
		download.isPaused = true
		download.isActive = false
	}
	
	func cancelDownload(_ download: Download) {
		if download.isExternal { download.externalCancel?() }
		download.task?.cancel()
		download.isActive = false

		removeResumeData(for: download)

		DispatchQueue.main.async {
			if let index = self.downloads.firstIndex(where: { $0.id == download.id }) {
				self.objectWillChange.send()

				// Drop from tracking so a manually stopped download leaves overall progress.
				self.allActivityDownloads.removeValue(forKey: download.id)
				self.finishedDownloadingIDs.remove(download.id)

				self.downloads.remove(at: index)

				let remainingActiveDownloads = self.downloads.filter {
					$0.progress > 0 && $0.progress < 1.0 && !$0.isPaused
				}

				if !remainingActiveDownloads.isEmpty && self.downloadActivity != nil {
					self.forceNextProgressUpdate()
					self.updateLiveActivity(activeDownloads: remainingActiveDownloads)
				} else {
					self.endLiveActivity()
				}

				self.releaseKeepAliveIfIdle()
			}
		}
	}
	
	func pauseAllDownloads(byUser: Bool = true) {
		for download in downloads {
			pauseDownload(download, byUser: byUser)
		}
		
		DispatchQueue.main.async {
			let activeDownloads = self.downloads.filter {
				($0.progress > 0 && $0.progress < 1.0) ||
				($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
			}
			if !activeDownloads.isEmpty && self.downloadActivity != nil {
				self.forceNextProgressUpdate()
				self.updateLiveActivity(activeDownloads: activeDownloads)
			}
		}
	}
	
	func resumeAllDownloads(byUser: Bool = true) {
		for download in downloads where download.isPaused && (byUser || !download.isPausedByUser) {
			resumeDownload(download)
		}

		if isAppInBackground && hasUnfinishedWork {
			ensureKeepAlive()
		}
	}
	
	func isManualDownload(_ string: String) -> Bool {
		return string.contains("FeatherManualDownload")
	}
	
	func getDownload(by id: String) -> Download? {
		return downloads.first(where: { $0.id == id })
	}
	
	func download(for update: AppUpdate) -> Download? {
		download(for: update, in: downloads)
	}

	/// Same match against a supplied list. `$downloads`
	/// publishes in willSet, before `downloads` itself
	/// changes, so a subscriber that re-reads the manager
	/// sees the OLD list and misses the download that
	/// just started; it must match against the published
	/// value instead (Home GET pills never flipped to
	/// progress for exactly this reason).
	func download(for update: AppUpdate, in list: [Download]) -> Download? {
		update.candidates.lazy.compactMap { self.download(for: $0.app, in: list) }.first
	}

	/// Match a download to a source app copy. Exact id
	/// alone missed most Home pills: `currentUniqueId`
	/// embeds a per-decode UUID for versions[] apps (no
	/// legacy downloadURL), so any re-decoded catalog /
	/// snapshot copy of the same app never equalled the
	/// id the download was started with, and GET never
	/// turned into progress. The download URL and the
	/// origin bundle ID are stable across decodes.
	func download(for app: ASRepository.App) -> Download? {
		download(for: app, in: downloads)
	}

	func download(for app: ASRepository.App, in list: [Download]) -> Download? {
		if let exact = list.first(where: { $0.id == app.currentUniqueId }) { return exact }
		let url = app.currentDownloadUrl
		return list.first {
			(url != nil && $0.url == url)
				|| (app.id != nil && $0.origin?.appID == app.id)
		}
	}

	func getDownloadIndex(by id: String) -> Int? {
		return downloads.firstIndex(where: { $0.id == id })
	}
	
	func getDownloadTask(by task: URLSessionDownloadTask) -> Download? {
		return downloads.first(where: { $0.task == task })
	}
	
	var nonManualDownloads: [Download] {
		downloads.filter { !isManualDownload($0.id) }
	}

	func handlePackageFile(url: URL, dl: Download) throws {
		guard !dl.isImporting else { return }

		DispatchQueue.main.async {
			self.objectWillChange.send()
			dl.progress = 1.0
			// Retry point if the import dies before it finishes.
			dl.pendingFileURL = url
			self.beginImport(for: dl)
		}

		FR.handlePackageFile(url, download: dl) { result in
			switch result {
			case .failure(let error):
				let message = String.localized("Import failed: %@", arguments: error.localizedDescription)
				if self.isAppInBackground {
					self.send(.problem, for: dl, status: message)
				} else {
					Toast.error(message)
				}

				DispatchQueue.main.async { self.finishImport(of: dl, error: error) }
			case .success(let app):
				DispatchQueue.main.async {
					self.objectWillChange.send()
					dl.unpackageProgress = 1.0
					self.autoSignOrFinish(app, for: dl)
				}
			}
		}
	}

	private func autoSignOrFinish(_ app: AppInfoPresentable, for download: Download) {
		let action = download.action ?? .current
		guard action != .keep else {
			if isAppInBackground { send(.finished, for: download, status: .localized("Added to Library")) }
			finishImport(of: download, app: app)
			return
		}

		endImport(for: download)
		objectWillChange.send()
		download.isSigning = true

		Task { @MainActor in
			let result = await AutoSignManager.shared.sign(app, installs: action == .install)
			switch result {
			case .success:
				self.report(.finished, for: download, status: .localized("Signed")) {
					Toast.success(String.localized("Signed successfully"), systemImage: "checkmark.seal.fill")
				}
			case .failure(let held as EscapeScanGate.Held):
				HeldApps.shared.add(app, report: held.report, installs: action == .install)
			case .failure(let error):
				// Keep the import so it can still be signed by hand.
				self.report(.problem, for: download, status: .localized("Signing failed")) {
					Toast.error(error.localizedDescription, duration: .sticky)
				}
			}

			self.objectWillChange.send()
			download.isSigning = false
			let signed: AppInfoPresentable? = try? result.get()
			self.finishImport(of: download, outcome: signed == nil ? .imported : .signed, app: signed ?? app)
		}
	}

	private func report(_ alert: DownloadAlert, for download: Download, status: String, toast: () -> Void) {
		if isAppInBackground {
			send(alert, for: download, status: status)
		} else {
			toast()
		}
	}

	private func finishImport(of download: Download, outcome: DownloadRecord.Outcome = .imported, app: AppInfoPresentable? = nil, error: Error? = nil) {
		download.isActive = false
		endImport(for: download)
		removeResumeData(for: download)
		record(download, outcome: error == nil ? outcome : .failed, error: error, app: app)

		// Drop from activity tracking only once archiving completes (not on download finish).
		if error == nil {
			completedDownloadNames.append(download.fileName)
			allActivityDownloads.removeValue(forKey: download.id)
			finishedDownloadingIDs.remove(download.id)
		}

		// Snapshot before removing this one.
		let isLastDownload = !downloads.contains { other in
			other.id != download.id &&
			(other.isActive || other.isSigning || (other.progress > 0 && other.progress < 1.0) || (other.unpackageProgress > 0 && other.unpackageProgress < 1.0))
		}

		if let index = getDownloadIndex(by: download.id) {
			downloads.remove(at: index)
		}

		if processingDownloads.isEmpty {
			Task { @MainActor in
				let held = HeldApps.shared.names
				JobActivity.shared.finish(.signing, !held.isEmpty ? .needsReview(held) : outcome == .signed ? .done : .failed)
			}
		}

		guard isLastDownload else { return }

		if error != nil, completedDownloadNames.isEmpty {
			dismissLiveActivityImmediately()
		} else {
			endLiveActivity()
		}
	}
}

// MARK: - Source Apps
extension DownloadManager {
	@MainActor
	@discardableResult
	func startDownload(
		for app: ASRepository.App,
		from source: String?,
		version: ASRepository.App.Version? = nil,
		then action: AutoSignManager.Action? = nil
	) -> Download? {
		guard let url = version.map(\.downloadURL) ?? app.currentDownloadUrl else { return nil }

		let download = startDownload(
			from: url,
			id: app.currentUniqueId,
			appName: app.currentName,
			appDescription: app.localizedDescription,
			origin: AppUpdateChecker.shared.origin(for: app, source: source, version: version?.version)
		)
		download.action = action
		download.iconURL = app.iconURL
		return download
	}
}
