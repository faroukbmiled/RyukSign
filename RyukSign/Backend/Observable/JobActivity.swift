//
//  JobActivity.swift
//  RyukSign
//
//  Created by Ryuk
//

import ActivityKit
import UIKit

/// The Live Activity for signing and installing, downloads have their own and hand it over when they end
@MainActor
final class JobActivity {
	static let shared = JobActivity()

	enum Outcome {
		case done, needsReview([String]), failed
	}

	#if !targetEnvironment(macCatalyst)
	private typealias State = DownloadActivityAttributes.ContentState

	private var _jobs: [DownloadPhase: State] = [:]
	private var _names: [String] = []
	private var _held: [String] = []
	private var _hasFailed = false
	// `Any?` because ActivityKit needs 16.2
	private var _activity: Any?

	var isRunning: Bool { !_jobs.isEmpty }

	func start() {
		NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?._showUpcoming() }
		}
		NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { if self?.isRunning == false { self?._dismiss() } }
		}
	}

	func begin(_ phase: DownloadPhase, _ name: String, remaining: Int = 1) {
		let done = _jobs[phase].map { $0.phase == phase ? $0.currentDownload + 1 : 0 } ?? 0
		_jobs[phase] = State(phase, name: name, done: done, total: done + remaining)
		if !_names.contains(name) { _names.append(name) }
		_show()
	}

	func updateInstall(_ progress: Double) {
		guard var state = _jobs[.installing] else { return }
		let overall = (Double(state.currentDownload) + progress) / Double(max(state.totalDownloads, 1))
		guard overall - state.overallProgress >= 0.02 else { return }
		state.overallProgress = overall
		_jobs[.installing] = state
		_show()
	}

	func extendInstall(remaining: Int) {
		guard var state = _jobs[.installing] else { return }
		let total = state.currentDownload + remaining
		state.overallProgress *= Double(state.totalDownloads) / Double(total)
		state.totalDownloads = total
		_jobs[.installing] = state
		_show()
	}

	func finish(_ phase: DownloadPhase, _ outcome: Outcome) {
		guard _jobs.removeValue(forKey: phase) != nil else { return }
		_hasFailed = false
		switch outcome {
		case .done: break
		case .needsReview(let names): _held = names
		case .failed: _hasFailed = true
		}
		guard _jobs.isEmpty else { return _show() }

		let task = UIApplication.shared.beginBackgroundTask()
		Task {
			// Signed apps may get installed right after
			try? await Task.sleep(for: .milliseconds(500))
			if _jobs.isEmpty { await _complete() }
			UIApplication.shared.endBackgroundTask(task)
		}
	}

	@available(iOS 16.2, *)
	func takeOver(_ activity: Activity<DownloadActivityAttributes>) -> Bool {
		guard !_jobs.isEmpty else { return false }
		_activity = activity
		_show()
		return true
	}

	private func _complete() async {
		let names = _held.isEmpty ? _names : _held
		let needsReview = !_held.isEmpty
		let hasFailed = _hasFailed && !needsReview
		_names = []
		_held = []

		guard !hasFailed, DownloadManager.shared.isAppInBackground else { return _dismiss() }
		guard #available(iOS 16.2, *), let activity = _activity as? Activity<DownloadActivityAttributes> else { return }
		_activity = nil

		var state = State(.completed, name: names.first ?? "", done: names.count, total: names.count)
		state.appNames = State.shortened(names)
		state.needsReview = needsReview
		let content = ActivityContent(state: state, staleDate: nil)
		await activity.update(content)
		try? await Task.sleep(for: .seconds(4))
		await activity.end(content, dismissalPolicy: .after(.now + 600))
	}

	/// iOS only starts activities in the foreground, and only animates the app into one that was already there
	private func _show() {
		guard #available(iOS 16.2, *), let state = _jobs[.installing] ?? _jobs[.signing] else { return }
		let content = ActivityContent(state: state, staleDate: nil)

		if let activity = _activity as? Activity<DownloadActivityAttributes>, activity.activityState == .active {
			Task { await activity.update(content) }
			return
		}

		let downloads = DownloadManager.shared
		guard
			UIApplication.shared.applicationState != .background,
			downloads.downloadActivity == nil, !downloads.isCreatingLiveActivity,
			ActivityAuthorizationInfo().areActivitiesEnabled
		else { return }
		_activity = try? Activity.request(attributes: DownloadActivityAttributes(startTime: Date(), isJob: true), content: content)
	}

	/// An import that gets signed next would be too late once the app is in the background
	private func _showUpcoming() {
		let imports = DownloadManager.shared.processingDownloads.filter { ($0.action ?? .current) != .keep }
		if _jobs.isEmpty, let first = imports.first {
			_jobs[.signing] = State(.importing, name: first.fileName, done: 0, total: imports.count)
		}
		_show()
	}

	private func _dismiss() {
		guard #available(iOS 16.2, *), let activity = _activity as? Activity<DownloadActivityAttributes> else { return }
		_activity = nil
		Task { await activity.end(nil, dismissalPolicy: .immediate) }
	}
	#else
	func start() {}
	func begin(_ phase: DownloadPhase, _ name: String, remaining: Int = 1) {}
	func updateInstall(_ progress: Double) {}
	func extendInstall(remaining: Int) {}
	func finish(_ phase: DownloadPhase, _ outcome: Outcome) {}
	#endif
}

#if !targetEnvironment(macCatalyst)
private extension DownloadActivityAttributes.ContentState {
	init(_ phase: DownloadPhase, name: String, done: Int, total: Int) {
		self.init(
			currentDownload: done,
			totalDownloads: total,
			overallProgress: Double(done) / Double(max(total, 1)),
			currentFileName: name,
			appNames: Self.shortened([name]),
			totalBytesDownloaded: 0,
			totalBytesExpected: 0,
			bytesPerSecond: 0,
			lastUpdateTime: Date(),
			isCompleted: phase == .completed,
			isPaused: false,
			phase: phase,
			tint: DownloadManager.shared.activityTint
		)
	}
}
#endif
