//
//  DownloadManager+Delegates.swift
//  RyukSign
//

import Foundation
import Combine
import UIKit
import UserNotifications
import BackgroundTasks
import ActivityKit

// MARK: - URLSessionDownloadDelegate

extension DownloadManager: URLSessionDownloadDelegate {
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		guard let download = getDownloadTask(by: downloadTask) ?? adopt(downloadTask) else { return }

		if let failure = DownloadFailure(downloadTask.response, file: location, for: download.url) {
			return handle(failure, for: download)
		}

		if isAppInBackground {
			let activeDownloads = downloads.filter { $0.progress > 0 && $0.progress < 1.0 && $0.id != download.id }
			if activeDownloads.isEmpty {
				UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])
			}
		}
		
		// Its own folder, different apps can be served under the same file name
		let customTempDir = FileManager.default.downloadStaging.appendingPathComponent(UUID().uuidString)
		
		do {
			try FileManager.default.createDirectoryIfNeeded(at: customTempDir)

			let suggestedFileName = downloadTask.response?.suggestedFilename ?? download.url.lastPathComponent
			let isNamed = ["ipa", "tipa", "zip"].contains((suggestedFileName as NSString).pathExtension.lowercased())
			let destinationURL = customTempDir.appendingPathComponent(isNamed ? suggestedFileName : suggestedFileName + ".ipa")

			try FileManager.default.removeFileIfNeeded(at: destinationURL)
			try FileManager.default.moveItem(at: location, to: destinationURL)

			// ID-keyed so duplicates count correctly (drives the X/Y counter).
			finishedDownloadingIDs.insert(download.id)

			if downloadActivity != nil {
				let activeDownloads = downloads.filter {
					($0.progress > 0 && $0.progress < 1.0 && !$0.isPaused) ||
					($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
				}
				forceNextProgressUpdate()
				updateLiveActivity(activeDownloads: activeDownloads)
			}

			try handlePackageFile(url: destinationURL, dl: download)
		} catch {
			fail(download, error: error)
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		guard let download = getDownloadTask(by: downloadTask) else { return }

		download.bytesDownloaded = totalBytesWritten

		if totalBytesExpectedToWrite > 0 {
			download.totalBytes = totalBytesExpectedToWrite
			download.progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
		} else if download.totalBytes > 0 {
			// Server returned 0, use the last known total
			download.progress = Double(totalBytesWritten) / Double(download.totalBytes)
		}

		let activeDownloads = self.downloads.filter { $0.progress > 0 && $0.progress < 1.0 && !$0.isPaused }
		if !activeDownloads.isEmpty {
			if self.isAppInBackground {
				// Fresh runtime assertion per chunk keeps the download and Live Activity alive in the background.
				let taskID = UIApplication.shared.beginBackgroundTask {}

				if self.downloadActivity != nil {
					self.updateLiveActivity(activeDownloads: activeDownloads)
				} else {
					self.startLiveActivityIfNeeded()
				}

				DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
					if taskID != .invalid {
						UIApplication.shared.endBackgroundTask(taskID)
					}
				}
			} else {
				let now = Date()
				if now.timeIntervalSince(self.lastUpdateTime) >= self.updateThrottle {
					if self.downloadActivity != nil {
						self.updateLiveActivity(activeDownloads: activeDownloads)
					} else {
						self.startLiveActivityIfNeeded()
					}
				}
			}
		}
	}
	
	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error, let downloadTask = task as? URLSessionDownloadTask else { return }
		guard let download = getDownloadTask(by: downloadTask) else { return keepResumeData(of: downloadTask, from: error) }

		let nsError = error as NSError

		// Cancelled, keep the resume data
		if nsError.code == NSURLErrorCancelled {
			if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
				download.resumeData = resumeData
				saveResumeData(for: download)
			}
			return
		}

		var lostCodes = [NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut]
		// The server answered before, so it's the network
		if download.bytesDownloaded > 0 { lostCodes += [NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed] }
		if lostCodes.contains(nsError.code) { return continueLater(download, after: nsError) }

		if let failure = DownloadFailure(nsError, for: download.url) { return handle(failure, for: download) }
		fail(download, error: nsError)
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
		completionHandler(RyukSignAPI.removingForeignAuth(from: request))
	}

	private func handle(_ failure: DownloadFailure, for download: Download) {
		if case .outdatedResume = failure, download.resumeData != nil { download.retries = 0 }
		download.resumeData = nil
		removeResumeData(for: download)

		guard let delay = failure.delay(after: download.retries) else {
			if case .unavailable = failure, let source = download.origin?.source {
				Task { @MainActor in await SourcesViewModel.shared.reload(Storage.shared.getSources().filter { $0.identifier == source }) }
			}
			return fail(download, error: failure)
		}
		download.bytesDownloaded = 0
		download.progress = 0
		retry(download, in: delay, note: failure.note)
	}

	private func continueLater(_ download: Download, after error: NSError) {
		if let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
			download.resumeData = resumeData
			saveResumeData(for: download)
		}

		if download.bytesDownloaded > download.bytesWhenLost {
			download.retries = 0
			download.bytesWhenLost = download.bytesDownloaded
		}
		guard download.retries < 5 else {
			download.isPaused = true
			download.isActive = false
			return reportPaused(download)
		}
		retry(download, in: download.retries == 0 ? 0 : pow(2, Double(download.retries)), note: .localized("Connection lost, resuming…"))
	}

	private func retry(_ download: Download, in delay: TimeInterval, note: String) {
		download.note = note
		download.isPaused = true
		download.isActive = false
		download.retries += 1
		if delay > 0 { showPausedActivity() }
		DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [task = download.task] in
			guard download.isPaused, !download.isPausedByUser, download.task === task, self.getDownloadIndex(by: download.id) != nil else { return }
			self.resumeDownload(download, isRetry: true)
		}
	}

	private func reportPaused(_ download: Download) {
		if !isAppInBackground {
			Toast.error(.localized("Download paused"))
		} else if DownloadAlert.problem.isOn {
			sendSystemNotification(
				title: .localized("Download paused"),
				body: .localized("%@ will resume when you reopen the app", arguments: download.fileName),
				identifier: "pause_\(download.id)"
			)
		}

		showPausedActivity()
	}

	private func showPausedActivity() {
		guard downloadActivity != nil else { return }
		forceNextProgressUpdate()
		updateLiveActivityWithPausedState(activeDownloads: downloads)
	}

	private func fail(_ download: Download, error: Error) {
		let failure = error as? DownloadFailure
		let status = failure?.localizedDescription ?? .localized("Download failed")
		if isAppInBackground {
			send(.problem, for: download, status: status)
		} else if case .premiumInactive = failure {
			Toast.error(status, action: .localized("Premium")) { AppRoute.premium.open() }
		} else {
			Toast.error(status)
		}

		download.isActive = false

		DispatchQueue.main.async {
			self.allActivityDownloads.removeValue(forKey: download.id)
			self.finishedDownloadingIDs.remove(download.id)

			if let index = self.getDownloadIndex(by: download.id) {
				self.downloads.remove(at: index)
			}
			self.record(download, outcome: .failed, error: error)
			self.finishBackgroundEvents()

			let remainingActiveDownloads = self.downloads.filter {
				($0.progress > 0 && $0.progress < 1.0 && !$0.isPaused) ||
				($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
			}

			if !remainingActiveDownloads.isEmpty && self.downloadActivity != nil {
				self.forceNextProgressUpdate()
				self.updateLiveActivity(activeDownloads: remainingActiveDownloads)
			} else if !self.hasUnfinishedWork {
				self.dismissLiveActivityImmediately()
			}
		}
	}
	
	func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
		hasDeliveredBackgroundEvents = true
		// The import starts one turn later, and iOS doesn't wait much longer than this
		DispatchQueue.main.async { self.finishBackgroundEvents() }
		DispatchQueue.main.asyncAfter(deadline: .now() + 25) { self.finishBackgroundEvents(force: true) }
	}
}

// MARK: - UNUserNotificationCenterDelegate

extension DownloadManager: UNUserNotificationCenterDelegate {
	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.banner, .sound, .badge])
	}
	
	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		// Certificate reminders and pairing codes come through here too
		let isDownload = ["completion_", "pause_", "merged_download_progress", "DownloadManager_"].contains(where: response.notification.request.identifier.hasPrefix)
		if isDownload { DispatchQueue.main.async { AppRoute.downloads.open() } }
		completionHandler()
	}
}
