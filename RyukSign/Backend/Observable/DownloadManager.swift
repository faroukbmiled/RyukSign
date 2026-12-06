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
	@Published var currentDownloadSpeed: Int64 = 0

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
	var progressUpdateTimer: Timer?

	// `Any?` so the property carries no availability requirement (ActivityKit is 16.1+, app deploys to 16.0).
	var downloadActivity: Any?

	@available(iOS 16.2, *)
	var _downloadActivity: Activity<DownloadActivityAttributes>? {
		get { downloadActivity as? Activity<DownloadActivityAttributes> }
		set { downloadActivity = newValue }
	}
	var lastUpdateTime: Date = Date()
	var updateThrottle: TimeInterval = 2.0

	/// Makes the next Live Activity / progress notification skip the update throttle.
	func forceNextProgressUpdate() { lastUpdateTime = .distantPast }
	var activityStateTask: Task<Void, Never>?
	// Guards the race where a Live Activity is mid-creation (`downloadActivity == nil`) and the
	// progress timer would otherwise post a fallback notification.
	var isCreatingLiveActivity = false

	private var speedTracker = DownloadSpeedTracker()

	var completedDownloadNames: [String] = []
	var isActivityShowingCompletion = false

	// Every download in this Live Activity session, incl. ones downloaded but not yet archived.
	var allActivityDownloads: [String: (fileName: String, downloaded: Int64, total: Int64)] = [:]

	// Downloads that finished downloading (X in the X/Y counter) — distinct from archiving completion.
	var finishedDownloadingIDs: Set<String> = []

	override init() {
		super.init()

		let foregroundConfig = URLSessionConfiguration.default
		foregroundConfig.timeoutIntervalForRequest = 300 // 5 min
		foregroundConfig.timeoutIntervalForResource = 7200 // 2 hours
		foregroundConfig.httpShouldUsePipelining = true
		foregroundConfig.allowsExpensiveNetworkAccess = true
		foregroundConfig.allowsConstrainedNetworkAccess = true
		foregroundConfig.httpMaximumConnectionsPerHost = 10
		foregroundConfig.multipathServiceType = .handover
		foregroundConfig.waitsForConnectivity = false

		_foregroundSession = URLSession(configuration: foregroundConfig, delegate: self, delegateQueue: nil)

		let backgroundConfig: URLSessionConfiguration = URLSessionConfiguration.background(withIdentifier: "ryuk2.anoxclan.com.background")
		backgroundConfig.isDiscretionary = false // don't wait for ideal conditions
		backgroundConfig.sessionSendsLaunchEvents = true
		backgroundConfig.shouldUseExtendedBackgroundIdleMode = false
		backgroundConfig.timeoutIntervalForRequest = 300 // 5 min
		backgroundConfig.timeoutIntervalForResource = 7200 // 2 hours
		backgroundConfig.httpShouldUsePipelining = true
		backgroundConfig.allowsExpensiveNetworkAccess = true
		backgroundConfig.allowsConstrainedNetworkAccess = true
		backgroundConfig.httpMaximumConnectionsPerHost = 10
		backgroundConfig.waitsForConnectivity = false
		backgroundConfig.networkServiceType = .responsiveData

		_backgroundSession = URLSession(configuration: backgroundConfig, delegate: self, delegateQueue: nil)

		requestNotificationPermissions()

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

		backgroundTaskManager?.stop()
		backgroundTaskManager = nil

		UNUserNotificationCenter.current().removeAllDeliveredNotifications()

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

		processPendingDownloads()

		for download in downloads where download.isPaused {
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

		if #available(iOS 16.2, *), let activity = _downloadActivity {
			Task {
				await activity.end(nil, dismissalPolicy: .immediate)
			}
			downloadActivity = nil
		}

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
	
	private func resumeDataURL(for download: Download) -> URL {
		let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
		let key = SourceUserAgent.resumeDataKey(
			for: download.id, userAgent: download.userAgent, url: download.url, sourceURL: download.sourceURL
		)
		return documentsPath.appendingPathComponent("ResumeData_\(key).data")
	}

	func saveResumeData(for download: Download) {
		guard let resumeData = download.resumeData else { return }
		try? resumeData.write(to: resumeDataURL(for: download))
	}
	
	private func loadResumeData(for download: Download) -> Data? {
		try? Data(contentsOf: resumeDataURL(for: download))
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
		if #available(iOS 16.2, *), ActivityAuthorizationInfo().areActivitiesEnabled {
			if downloadActivity == nil && !isCreatingLiveActivity {
				startLiveActivityIfNeeded()
			}
			UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])
			return
		}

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
			content.body = "\(bytesFormatted) / \(totalFormatted)"
			content.subtitle = .localized("Progress: %lld%%", arguments: percent)
		} else {
			let totalProgress = notifiableDownloads.reduce(0.0) { $0 + $1.progress }
			let averageProgress = totalProgress / Double(notifiableDownloads.count)
			let percent = Int(averageProgress * 100)

			let totalBytesDownloaded = notifiableDownloads.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
			let totalBytesExpected = notifiableDownloads.reduce(Int64(0)) { $0 + $1.totalBytes }

			let bytesFormatted = formatBytes(totalBytesDownloaded)
			let totalFormatted = formatBytes(totalBytesExpected)

			content.title = .localized("Downloading %lld files", arguments: notifiableDownloads.count)
			content.subtitle = .localized("Overall Progress: %lld%%", arguments: percent)
			content.body = "\(bytesFormatted) / \(totalFormatted)"
		}

		content.sound = nil
		content.interruptionLevel = .passive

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
		
		let request = UNNotificationRequest(
			identifier: identifier,
			content: content,
			trigger: nil
		)
		
		UNUserNotificationCenter.current().add(request)
	}
	
	func sendCompletionNotification(for download: Download, status: String) {
		let content = UNMutableNotificationContent()
		content.title = status
		content.body = download.fileName
		content.sound = .default
		content.interruptionLevel = .timeSensitive
		
		let request = UNNotificationRequest(
			identifier: "completion_\(download.id)",
			content: content,
			trigger: nil
		)
		
		UNUserNotificationCenter.current().add(request)
	}

	// MARK: - Helper Methods
	
	private func formatBytes(_ bytes: Int64) -> String {
		let formatter = ByteCountFormatter()
		formatter.countStyle = .binary
		return formatter.string(fromByteCount: bytes)
	}
	
	// MARK: - Public Methods
	
	@MainActor
	func startDownload(
		from url: URL,
		id: String = UUID().uuidString,
		appName: String? = nil,
		appDescription: String? = nil,
		userAgent: String? = nil,
		sourceAppID: String? = nil,
		sourceURL: URL? = nil,
		requestedVersion: String? = nil,
		origin: AppOrigin? = nil,
		action: AutoSignManager.Action? = nil
	) -> Download {
        if let existingDownload = downloads.first(where: {
			!$0.onlyArchiving && $0.url == url && $0.userAgent == userAgent &&
			$0.hasSourceAppOwner == (sourceAppID != nil) && $0.sourceURL == sourceURL &&
			(sourceAppID == nil || ($0.sourceAppID == sourceAppID &&
				$0.requestedVersion == requestedVersion && $0.origin == origin))
		}) {
            if existingDownload.isPaused { resumeDownload(existingDownload) }
            return existingDownload
        }

		let idIsTaken = downloads.contains { $0.id == id } || recent.contains { $0.id == id }
		let downloadID = idIsTaken ? id + "_" + UUID().uuidString : id
		let download = Download(
			id: downloadID, url: url, appName: appName, appDescription: appDescription,
			userAgent: userAgent, sourceAppID: sourceAppID, sourceURL: sourceURL,
			requestedVersion: requestedVersion,
			origin: origin, action: action
		)
        download.isActive = true

		let session = isAppInBackground ? _backgroundSession! : _foregroundSession!

		var request = URLRequest(url: url)
		request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
		request.networkServiceType = .responsiveData
		request.allowsExpensiveNetworkAccess = true
		request.allowsConstrainedNetworkAccess = true
		request.setValue("gzip, deflate, br", forHTTPHeaderField: "Accept-Encoding")

		// Auth headers for premium sources.
		RyukSignAPI.applyAuthHeaders(to: &request)
		request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

		let task = session.downloadTask(with: request)
		download.task = task
		task.priority = 1.0

		self.objectWillChange.send()
		self.downloads.append(download)
		DispatchQueue.main.async {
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
	
	func resumeDownload(_ download: Download) {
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
			request.setValue(download.userAgent, forHTTPHeaderField: "User-Agent")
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

	func pauseDownload(_ download: Download) {
		download.task?.cancel { resumeData in
			download.resumeData = resumeData
			self.saveResumeData(for: download)
		}
		download.isPaused = true
		download.isActive = false
	}
	
	func cancelDownload(_ download: Download) {
		download.task?.cancel()
		download.isActive = false

		try? FileManager.default.removeItem(at: resumeDataURL(for: download))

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
	
	func pauseAllDownloads() {
		for download in downloads {
			pauseDownload(download)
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
	
	func resumeAllDownloads() {
		for download in downloads where download.isPaused {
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

	func getDownload(for app: ASRepository.App) -> Download? {
		downloads.first { $0.sourceAppID == app.currentUniqueId && $0.sourceURL == app.sourceURL }
	}
	
	func download(for update: AppUpdate) -> Download? {
		update.candidates.lazy.compactMap { self.getDownload(for: $0.app) }.first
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
					self.sendCompletionNotification(for: dl, status: "❌ \(message)")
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
			if isAppInBackground { sendCompletionNotification(for: download, status: "✅ \(String.localized("Added to Library"))") }
			finishImport(of: download)
			return
		}

		endImport(for: download)
		objectWillChange.send()
		download.isSigning = true

		Task { @MainActor in
			switch await AutoSignManager.shared.sign(app, installs: action == .install) {
			case .success:
				self.report(for: download, status: "✅ \(String.localized("Signed"))") {
					Toast.success(.localized("Signed successfully"), systemImage: "checkmark.seal.fill")
				}
			case .failure(let error):
				// Keep the import so it can still be signed by hand.
				self.report(for: download, status: "❌ \(String.localized("Signing failed"))") {
					Toast.error(error.localizedDescription, duration: .sticky)
				}
			}

			self.objectWillChange.send()
			download.isSigning = false
			self.finishImport(of: download)
		}
	}

	private func report(for download: Download, status: String, toast: () -> Void) {
		if isAppInBackground {
			sendCompletionNotification(for: download, status: status)
		} else {
			toast()
		}
	}

	private func finishImport(of download: Download, error: Error? = nil) {
		download.isActive = false
		endImport(for: download)
		record(download, error: error)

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

		guard isLastDownload else { return }

		// Background archiving needs no completion state; foreground keeps it until reopened.
		if isAppInBackground {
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
		version: ASRepository.App.Version? = nil,
		then action: AutoSignManager.Action? = nil
	) -> Download? {
		guard let url = version.map(\.downloadURL) ?? app.currentDownloadUrl else { return nil }

		let userAgent = app.sourceURL.flatMap { SourceUserAgent.value(for: $0) }
		return startDownload(
			from: url, id: app.currentUniqueId, appName: app.currentName,
			appDescription: app.localizedDescription, userAgent: userAgent,
			sourceAppID: app.currentUniqueId, sourceURL: app.sourceURL,
			requestedVersion: version?.version ?? app.currentVersion,
			origin: AppUpdateChecker.shared.origin(for: app, version: version?.version), action: action
		)
	}
}
