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
		
		// Its own folder, different apps can be served under the same file name
		let customTempDir = FileManager.default.downloadStaging.appendingPathComponent(UUID().uuidString)
		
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

		fail(download, error: nsError, status: cannotConnect ? .localized("Download failed, cannot connect to server") : .localized("Download failed"))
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
