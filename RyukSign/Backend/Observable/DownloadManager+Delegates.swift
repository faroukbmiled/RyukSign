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
		guard let download = getDownloadTask(by: downloadTask) else { return }

		if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
			let reason = HTTPURLResponse.localizedString(forStatusCode: status)
			let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse, userInfo: [
				NSLocalizedDescriptionKey: String.localized("The server answered %lld, %@", arguments: status, reason)
			])
			removeResumeData(for: download)
			fail(download, error: error, status: .localized("Download failed"))
			return
		}

		if isAppInBackground {
			let activeDownloads = downloads.filter { $0.progress > 0 && $0.progress < 1.0 && $0.id != download.id }
			if activeDownloads.isEmpty {
				UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["merged_download_progress"])
			}
		}
		
		let customTempDir = FileManager.default.downloadStaging
		
		do {
			try FileManager.default.createDirectoryIfNeeded(at: customTempDir)

			let suggestedFileName = downloadTask.response?.suggestedFilename ?? download.url.lastPathComponent
			let destinationURL = customTempDir.appendingPathComponent(suggestedFileName)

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
			fail(download, error: error, status: .localized("Download failed"))
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		guard let download = getDownloadTask(by: downloadTask) else { return }

		// didWriteData fires per chunk; assigning @Published
		// progress every chunk redraws every observing screen
		// (root, Home, Downloads) mid-scroll. Publish only when
		// the displayed percent actually changes.
		let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : download.totalBytes
		let newProgress = total > 0 ? Double(totalBytesWritten) / Double(total) : download.progress
		if Int(newProgress * 200) != Int(download.progress * 200) || newProgress >= 1 {
			download.bytesDownloaded = totalBytesWritten
			if totalBytesExpectedToWrite > 0 { download.totalBytes = totalBytesExpectedToWrite }
			download.progress = newProgress
		}

		let activeDownloads = self.downloads.filter { $0.progress > 0 && $0.progress < 1.0 && !$0.isPaused }
		if !activeDownloads.isEmpty {
			if self.isAppInBackground {
				// Throttled like the foreground path: a fresh
				// background-task assertion + delayed end per
				// chunk flooded the main queue (this delegate
				// runs on it) for no benefit — the background
				// session keeps downloading on its own, and
				// updateLiveActivity already drops updates
				// inside the throttle window. A missing Live
				// Activity still starts immediately.
				guard self.downloadActivity == nil
					|| Date().timeIntervalSince(self.lastUpdateTime) >= self.updateThrottle
				else { return }
				// A start attempt that cannot create an activity
				// (disabled/failed) must not re-arm every chunk.
				if self.downloadActivity == nil { self.lastUpdateTime = Date() }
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
		guard
			let error = error,
			let downloadTask = task as? URLSessionDownloadTask,
			let download = getDownloadTask(by: downloadTask)
		else {
			return
		}

		let nsError = error as NSError

		// Cancelled, keep the resume data
		if nsError.code == NSURLErrorCancelled {
			if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
				download.resumeData = resumeData
				saveResumeData(for: download)
			}
			return
		}

		// Recoverable network errors pause instead of failing
		if nsError.code == NSURLErrorNetworkConnectionLost ||
		   nsError.code == NSURLErrorNotConnectedToInternet ||
		   nsError.code == NSURLErrorTimedOut ||
		   nsError.code == NSURLErrorDNSLookupFailed {
			download.isPaused = true
			download.isActive = false

			if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
				download.resumeData = resumeData
				saveResumeData(for: download)
			}

			if DownloadAlert.problem.isOn {
				sendSystemNotification(
					title: .localized("Download paused"),
					body: .localized("%@ will resume when you reopen the app", arguments: download.fileName),
					identifier: "pause_\(download.id)"
				)
			}

			DispatchQueue.main.async {
				let activeDownloads = self.downloads.filter {
					($0.progress > 0 && $0.progress < 1.0) ||
					($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
				}

				if self.downloadActivity != nil && !activeDownloads.isEmpty {
					self.forceNextProgressUpdate()
					self.updateLiveActivityWithPausedState(activeDownloads: activeDownloads)
				}
			}

			return
		}

		let cannotConnect = [
			NSURLErrorCannotFindHost,
			NSURLErrorCannotConnectToHost,
			NSURLErrorBadURL,
			NSURLErrorUnsupportedURL,
			NSURLErrorResourceUnavailable,
			NSURLErrorFileDoesNotExist,
			NSURLErrorNoPermissionsToReadFile
		].contains(nsError.code)

		fail(download, error: nsError, status: cannotConnect ? String.localized("Download failed, cannot connect to server") : String.localized("Download failed"))
	}

	private func fail(_ download: Download, error: Error, status: String) {
		if isAppInBackground {
			send(.problem, for: download, status: status)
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

			let remainingActiveDownloads = self.downloads.filter {
				($0.progress > 0 && $0.progress < 1.0 && !$0.isPaused) ||
				($0.unpackageProgress > 0 && $0.unpackageProgress < 1.0)
			}

			if !remainingActiveDownloads.isEmpty && self.downloadActivity != nil {
				self.forceNextProgressUpdate()
				self.updateLiveActivity(activeDownloads: remainingActiveDownloads)
			} else {
				self.dismissLiveActivityImmediately()
			}
		}
	}
	
	func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
		DispatchQueue.main.async {
			self.backgroundCompletionHandler?()
			self.backgroundCompletionHandler = nil
		}
	}
}

// MARK: - UNUserNotificationCenterDelegate

extension DownloadManager: UNUserNotificationCenterDelegate {
	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.banner, .sound, .badge])
	}
	
	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		// Every notification carries a route payload; tapping lands on
		// the exact app/source/channel/page it was about.
		DispatchQueue.main.async {
			if NotificationRouter.handle(response) { return }
			let isDownload = ["completion_", "pause_", "merged_download_progress", "DownloadManager_", "signing_"].contains(where: response.notification.request.identifier.hasPrefix)
			if isDownload { AppRoute.downloads.open() }
		}
		completionHandler()
	}
}
