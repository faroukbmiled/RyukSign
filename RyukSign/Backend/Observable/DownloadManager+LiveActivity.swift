//
//  DownloadManager+LiveActivity.swift
//  RyukSign
//

import Foundation
import Combine
import UIKit
import UserNotifications
import BackgroundTasks
import ActivityKit
import SwiftUI

#if !targetEnvironment(macCatalyst)
extension DownloadManager {
	// MARK: - Live Activity Methods

	private var activityNames: [String] {
		let running = downloads.map(\.id).filter { allActivityDownloads[$0] != nil }
		let finished = allActivityDownloads.keys.filter { !running.contains($0) }.sorted()
		return DownloadActivityAttributes.ContentState.shortened((running + finished).compactMap { allActivityDownloads[$0]?.fileName })
	}

	var activityTint: [Double] {
		var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
		UIColor(Color.userTint).getRed(&red, green: &green, blue: &blue, alpha: nil)
		return [red, green, blue].map(Double.init)
	}

	private func cleanupAllLiveActivities() async {
		guard #available(iOS 16.2, *) else { return }
		for activity in Activity<DownloadActivityAttributes>.activities where activity.id != _downloadActivity?.id {
			await activity.end(
				ActivityContent(
					state: activity.content.state,
					staleDate: nil
				),
				dismissalPolicy: .immediate
			)
		}
	}

	func startLiveActivityIfNeeded() {
		guard #available(iOS 16.2, *) else { return }
		guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

		if downloadActivity != nil {
			return
		}

		// The timer, didWriteData and startDownload can all get here at once
		if isCreatingLiveActivity {
			return
		}

		let hasNetworkDownload = downloads.contains {
			!$0.onlyArchiving && $0.progress >= 0 && $0.progress < 1.0 && !$0.isPaused
		}
		guard hasNetworkDownload else { return }

		isCreatingLiveActivity = true

		Task {
			await cleanupAllLiveActivities()
			await MainActor.run {
				self.createNewLiveActivity()
				self.isCreatingLiveActivity = false
			}
		}
	}

	private func createNewLiveActivity() {
		guard #available(iOS 16.2, *) else { return }
		guard downloadActivity == nil else { return }

		// Imports carry no bytes and would sit at 0%
		let activeDownloads = downloads.filter { !$0.onlyArchiving && $0.progress >= 0 && $0.progress < 1.0 && !$0.isPaused }
		guard !activeDownloads.isEmpty else { return }

		completedDownloadNames = []
		allActivityDownloads = Dictionary(activeDownloads.map {
			($0.id, (fileName: $0.fileName, downloaded: $0.bytesDownloaded, total: $0.totalBytes))
		}) { $1 }

		let currentFileName = activeDownloads.count > 1
			? String.localized("Multiple Downloads")
			: (activeDownloads.first?.fileName ?? String.localized("Download"))

		let appNames = activityNames

		let totalProgress = activeDownloads.reduce(0.0) { $0 + $1.progress }
		let averageProgress = activeDownloads.isEmpty ? 0.0 : totalProgress / Double(activeDownloads.count)
		let totalBytesDownloaded = activeDownloads.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
		let totalBytesExpected = activeDownloads.reduce(Int64(0)) { $0 + $1.totalBytes }

		let contentState = DownloadActivityAttributes.ContentState(
			currentDownload: 0,
			totalDownloads: activeDownloads.count,
			overallProgress: averageProgress,
			currentFileName: currentFileName,
			appNames: appNames,
			totalBytesDownloaded: totalBytesDownloaded,
			totalBytesExpected: max(totalBytesExpected, 1),
			bytesPerSecond: currentDownloadSpeed,
			lastUpdateTime: Date(),
			estimatedCompletionDate: nil,
			isCompleted: false,
			isPaused: false,
			phase: .downloading,
			tint: activityTint
		)

		let attributes = DownloadActivityAttributes(startTime: Date())
		let staleDate = Date().addingTimeInterval(10)

		do {
			_downloadActivity = try Activity.request(
				attributes: attributes,
				content: ActivityContent(state: contentState, staleDate: staleDate),
				pushType: nil
			)

			monitorActivityState()
		} catch {}
	}

	private func monitorActivityState() {
		activityStateTask?.cancel()

		guard #available(iOS 16.2, *), let activity = _downloadActivity else { return }

		activityStateTask = Task {
			for await state in activity.activityStateUpdates {
				if state == .dismissed {
					await MainActor.run {
						self.downloadActivity = nil
						self.activityStateTask?.cancel()
						self.activityStateTask = nil
					}
					break
				}
			}
		}
	}

	func updateLiveActivityWithPausedState(activeDownloads: [Download]) {
		guard #available(iOS 16.2, *), let activity = _downloadActivity else { return }

		let hasPausedDownloads = downloads.contains { $0.isPaused }

		let currentState = activity.content.state
		let pausedState = DownloadActivityAttributes.ContentState(
			currentDownload: currentState.currentDownload,
			totalDownloads: currentState.totalDownloads,
			overallProgress: currentState.overallProgress,
			currentFileName: currentState.currentFileName,
			appNames: currentState.appNames,
			totalBytesDownloaded: currentState.totalBytesDownloaded,
			totalBytesExpected: currentState.totalBytesExpected,
			bytesPerSecond: 0,
			lastUpdateTime: Date(),
			estimatedCompletionDate: nil,
			isCompleted: false,
			isPaused: hasPausedDownloads,
			phase: .paused,
			tint: activityTint
		)

		Task { @MainActor [weak self] in
			guard let self = self else { return }

			do {
				try await withTimeout(seconds: 2.0) {
					await activity.update(
						ActivityContent(state: pausedState, staleDate: Date().addingTimeInterval(10))
					)
				}
			} catch {
				self.downloadActivity = nil
				self.activityStateTask?.cancel()
				self.activityStateTask = nil
			}
		}
	}

	func updateLiveActivity(activeDownloads: [Download]) {
		guard #available(iOS 16.2, *) else { return }
		let authInfo = ActivityAuthorizationInfo()
		guard authInfo.areActivitiesEnabled else {
			if downloadActivity != nil {
				dismissLiveActivityImmediately()
			}
			return
		}

		let now = Date()
		let shouldThrottle = downloadActivity != nil && now.timeIntervalSince(lastUpdateTime) < updateThrottle
		guard !shouldThrottle else { return }
		lastUpdateTime = now
		if !activeDownloads.isEmpty { isActivityShowingCompletion = false }

		// Imports carry no bytes and would skew the total
		for download in activeDownloads where !download.onlyArchiving {
			allActivityDownloads[download.id] = (
				fileName: download.fileName,
				downloaded: download.bytesDownloaded,
				total: download.totalBytes
			)
		}

		// The whole session, also finished downloads that aren't archived yet
		let totalBytesDownloaded = allActivityDownloads.values.reduce(Int64(0)) { $0 + $1.downloaded }
		let totalBytesExpected = allActivityDownloads.values.reduce(Int64(0)) { $0 + $1.total }

		let bytesPerSecond = currentDownloadSpeed

		var estimatedCompletionDate: Date? = nil
		if bytesPerSecond > 0 {
			let remainingBytes = totalBytesExpected - totalBytesDownloaded
			let estimatedSeconds = Double(remainingBytes) / Double(bytesPerSecond)
			estimatedCompletionDate = Date().addingTimeInterval(estimatedSeconds)
		}

		// Keep names until archived (not when downloading finishes).
		let appNames = activityNames
		let totalCount = allActivityDownloads.count

		// Counts finished downloads, not finished archives
		let finishedDownloadingCount = finishedDownloadingIDs.count

		let currentFileName = totalCount > 1
			? String.localized("Multiple Downloads")
			: (allActivityDownloads.values.first?.fileName ?? activeDownloads.first?.fileName ?? String.localized("Download"))

		let summary = DownloadProgressSummary(downloads.filter { !$0.onlyArchiving })
		let isDownloading = summary.phase == .downloading
		// Finished ones still count here, or the bar would jump back when one is done
		let progress = (isDownloading || summary.phase == .paused) && totalBytesExpected > 0
			? min(Double(totalBytesDownloaded) / Double(totalBytesExpected), 1)
			: summary.progress
		let isPaused = summary.phase == .paused

		let contentState = DownloadActivityAttributes.ContentState(
			currentDownload: finishedDownloadingCount,
			totalDownloads: totalCount,
			overallProgress: progress,
			currentFileName: currentFileName,
			appNames: appNames,
			totalBytesDownloaded: totalBytesDownloaded,
			totalBytesExpected: totalBytesExpected,
			bytesPerSecond: isDownloading ? bytesPerSecond : 0,
			lastUpdateTime: now,
			estimatedCompletionDate: isDownloading ? estimatedCompletionDate : nil,
			isCompleted: false,
			isPaused: isPaused,
			phase: summary.phase,
			tint: activityTint
		)

		let staleDate = Date().addingTimeInterval(10)

		if let activity = _downloadActivity {
			Task { @MainActor [weak self] in
				guard let self = self else { return }

				do {
					try await withTimeout(seconds: 2.0) {
						await activity.update(
							ActivityContent(state: contentState, staleDate: staleDate)
						)
					}
				} catch {
					self.downloadActivity = nil
					self.activityStateTask?.cancel()
					self.activityStateTask = nil
				}
			}
		} else if !isCreatingLiveActivity {
			// Imports alone must not start one
			guard totalCount > 0 else { return }
			let attributes = DownloadActivityAttributes(startTime: Date())
			isCreatingLiveActivity = true

			Task { @MainActor [weak self] in
				guard let self = self else { return }

				do {
					let newActivity = try await withTimeout(seconds: 2.0) {
						try Activity.request(
							attributes: attributes,
							content: ActivityContent(state: contentState, staleDate: staleDate),
							pushType: nil
						)
					}

					self.downloadActivity = newActivity
					self.monitorActivityState()
				} catch {
					self.downloadActivity = nil
				}
				self.isCreatingLiveActivity = false
			}
		}
	}

	private func withTimeout<T>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
		try await withThrowingTaskGroup(of: T.self) { group in
			group.addTask {
				try await operation()
			}

			group.addTask {
				try await Task.sleep(for: .seconds(seconds))
				throw TimeoutError()
			}

			let result = try await group.next()!
			group.cancelAll()
			return result
		}
	}

	private struct TimeoutError: Error {}

	private func completeLiveActivity() {
		guard #available(iOS 16.2, *), let activity = _downloadActivity, !isActivityShowingCompletion else { return }

		if !isAppInBackground {
			dismissLiveActivityImmediately()
			return
		}
		if MainActor.assumeIsolated({ JobActivity.shared.takeOver(activity) }) { return forgetLiveActivity() }
		isActivityShowingCompletion = true

		let names = completedDownloadNames.isEmpty
			? activity.content.state.appNames
			: DownloadActivityAttributes.ContentState.shortened(completedDownloadNames)
		let count = max(completedDownloadNames.count, names.count)

		var state = activity.content.state
		state.currentDownload = count
		state.totalDownloads = count
		state.overallProgress = 1
		state.appNames = Array(names)
		state.bytesPerSecond = 0
		state.lastUpdateTime = Date()
		state.estimatedCompletionDate = nil
		state.isCompleted = true
		state.isPaused = false
		state.phase = .completed
		let content = ActivityContent(state: state, staleDate: nil)

		let task = UIApplication.shared.beginBackgroundTask()
		Task { @MainActor in
			await activity.update(content)
			// Ending takes it off the Dynamic Island, so it gets a moment there first
			try? await Task.sleep(for: .seconds(4))
			if isActivityShowingCompletion, downloads.isEmpty {
				await activity.end(content, dismissalPolicy: .after(.now + 600))
				forgetLiveActivity()
			}
			UIApplication.shared.endBackgroundTask(task)
		}
	}

	private func forgetLiveActivity() {
		downloadActivity = nil
		activityStateTask?.cancel()
		activityStateTask = nil
		allActivityDownloads = [:]
		finishedDownloadingIDs = []
		completedDownloadNames = []
		isActivityShowingCompletion = false
	}

	/// Finished ones stay on the Lock Screen until the app is opened
	func dismissFinishedLiveActivities() {
		let isBusy = MainActor.assumeIsolated { JobActivity.shared.isRunning }
		if downloadActivity == nil, !isCreatingLiveActivity, !isBusy { Task { await cleanupAllLiveActivities() } }
	}

	func endLiveActivity() {
		completeLiveActivity()
	}

	func dismissLiveActivityImmediately() {
		guard #available(iOS 16.2, *), let activity = _downloadActivity else { return }

		Task {
			await activity.end(
				ActivityContent(
					state: activity.content.state,
					staleDate: nil
				),
				dismissalPolicy: .immediate
			)

			await MainActor.run { self.forgetLiveActivity() }
		}
	}
}
#else
// Mac has no Lock Screen or Dynamic Island to show Live Activities on.
extension DownloadManager {
	func startLiveActivityIfNeeded() {}
	func updateLiveActivity(activeDownloads: [Download]) {}
	func updateLiveActivityWithPausedState(activeDownloads: [Download]) {}
	func endLiveActivity() {}
	func dismissLiveActivityImmediately() {}
	func dismissFinishedLiveActivities() {}
}
#endif
