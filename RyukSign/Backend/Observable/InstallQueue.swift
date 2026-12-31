//
//  InstallQueue.swift
//  RyukSign
//
//  Created by Ryuk on 24.08.2026.
//

import Foundation
import SwiftUI
import NimbleExtensions
import IDeviceSwift

/// One sheet at a time, or the OTA server starts twice
@MainActor
final class InstallQueue: ObservableObject {
	static let shared = InstallQueue()

	@Published private(set) var apps: [AnyApp] = []
	@Published private(set) var index = 0
	@Published private(set) var installer: AppInstaller?
	@Published private(set) var isFinished = false {
		didSet { if isFinished { _end() } }
	}
	@Published var isSheetPresented = false

	private var _failures: [(name: String, error: Error)] = []
	private var _hasInstalled = false
	/// App whose Install & Open succeeded; launched
	/// (verified) when the queue finishes, never mid-queue
	/// while other installs still need the foreground.
	private var _pendingOpen: AppInfoPresentable?
	private var _promptTimeout: Task<Void, Never>?
	private let _keepAlive = BackgroundTaskManager(
		taskName: "InstallQueue",
		expirationTitle: .localized("Installation continuing"),
		expirationBody: .localized("The installation will continue when you reopen the app")
	)

	// An ignored prompt gives up in the background, coming back starts it again
	private init() {
		NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			MainActor.assumeIsolated { InstallQueue.shared.activate() }
		}
	}

	var current: AnyApp? { apps.indices.contains(index) ? apps[index] : nil }
	var upcoming: [AnyApp] { Array(apps.dropFirst(index + 1)) }
	var showsPill: Bool { current != nil && !isSheetPresented && !isFinished }

	/// A finished run has nothing left to reopen, so closing it retires the queue.
	func sheetDismissed() {
		if isFinished { clear() }
	}

	func enqueue(_ app: AppInfoPresentable, exporting: Bool = false, openAfterInstall: Bool = false) {
		guard !AppOffload.shared.contains(app) else { return Toast.error(OffloadedError().localizedDescription) }
		let entry = AnyApp(base: app, archive: exporting, openAfterInstall: openAfterInstall)
		guard !apps.contains(where: { $0.id == entry.id }) else {
			// Already queued: Install & Open still counts.
			if openAfterInstall,
			   let queued = apps.firstIndex(where: { $0.id == entry.id }) {
				apps[queued].openAfterInstall = true
			}
			return
		}

		if isFinished { _reset() }
		apps.append(entry)
		JobActivity.shared.extendInstall(remaining: apps.count - index)

		InstallQueueWindow.shared.ensure()
		isSheetPresented = true
		activate()
	}

	func activate() {
		guard installer == nil, let current else { return }
		_keepAlive.start()
		_watchPrompt()

		let installer = AppInstaller(app: current.base, isSharing: current.archive)
		self.installer = installer
		installer.start(remaining: apps.count - index) { [weak self] result in self?._handle(result) }
	}

	/// Nobody may be there to answer, and waiting keeps the phone awake
	private func _watchPrompt() {
		_promptTimeout?.cancel()
		_promptTimeout = Task {
			repeat {
				try? await Task.sleep(for: .seconds(600))
				guard !Task.isCancelled else { return }
			} while UIApplication.shared.applicationState != .background || !(installer?.isAwaitingPrompt ?? false)
			installer?.stop()
			installer = nil
			_end()
		}
	}

	private func _end() {
		_promptTimeout?.cancel()
		_keepAlive.stop()
		JobActivity.shared.finish(.installing, _hasInstalled && _failures.isEmpty ? .done : .failed)
	}

	func clear() {
		_reset()
		isSheetPresented = false
		InstallQueueWindow.shared.teardown()
	}

	func skip() {
		_abandon()
	}

	/// Re-run the current (failed) app from scratch.
	func retry() {
		guard installer?.viewModel.isFailed == true, current != nil else { return }
		_failures.removeAll { $0.name == (installer?.app.name ?? String.localized("App")) }
		installer?.stop()
		installer = nil
		isFinished = false
		isSheetPresented = true
		activate()
	}

	private func _handle(_ result: Result<AppInstaller.Outcome, Error>) {
		switch result {
		case .success(.cancelled):
			_abandon()
		case .success(.exported(let package)):
			_abandon()

			guard let package else { return }
			// Let the card leave first or the share sheet presents onto a dying view.
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
				UIActivityViewController.show(activityItems: [package])
			}
		case .success:
			_hasInstalled = true
			if let app = installer?.app {
				InstallCleanup.stage(app)
				if current?.openAfterInstall == true {
					_pendingOpen = app
				}
			}
			_advanceAfterResult()
		case .failure(let error):
			_failures.append((installer?.app.name ?? String.localized("App"), error))
			_advanceAfterResult()
		}
	}

	// The user may have skipped ahead during the delay.
	private func _advanceAfterResult() {
		let finished = installer
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
			guard let self, self.installer === finished else { return }
			self._advance()
		}
	}

	// The last card shows its own failure.
	private func _reportFailures() {
		let failures = _failures
		_failures.removeAll()
		HeartbeatManager.shared.start(true)

		guard failures.count > 1 || installer?.viewModel.isFailed != true else { return }

		let message = failures.map { "\($0.name): \($0.error.message)" }.joined(separator: "\n\n")
		// Let the sheet present first.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
			guard let presenter = InstallQueueWindow.shared.presenter else { return }
			UIAlertController.showAlert(
				presenter,
				title: .localized("Install"),
				message: message,
				actions: [UIAlertAction(title: .localized("OK"), style: .cancel)]
			)
		}
	}

	/// Install & Open: dismiss the finished card, then
	/// launch through EXACTLY the context-menu Open path
	/// (AppOpener.open, retrying briefly while installd
	/// commits). A failure anywhere
	/// in the run keeps the card/report instead of
	/// launching away from it. Returns true when handled.
	private func _finishOpeningIfPending() -> Bool {
		guard let app = _pendingOpen, _failures.isEmpty else {
			_pendingOpen = nil
			return false
		}
		_pendingOpen = nil
		isFinished = true
		isSheetPresented = false
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
			// A new run started meanwhile owns the queue now.
			if self?.isFinished == true { self?.clear() }
			AppOpener.open(entries: [app], waitForInstall: true) { failure in
				if let failure { AppOpener.presentFailure(failure) }
			}
		}
		return true
	}

	/// Keeps the last app on screen so its finished state and Open button survive.
	private func _advance() {
		guard index + 1 < apps.count else {
			if _finishOpeningIfPending() { return }
			isFinished = true
			if !_failures.isEmpty {
				isSheetPresented = true
				_reportFailures()
			} else if !isSheetPresented {
				clear()
			}
			return
		}

		installer?.stop()
		installer = nil
		index += 1
		activate()
	}

	/// Dismiss first so the card doesn't blank out mid animation.
	private func _abandon() {
		guard index + 1 < apps.count else {
			if _finishOpeningIfPending() { return }
			guard _failures.isEmpty else {
				installer?.stop()
				isFinished = true
				isSheetPresented = true
				_reportFailures()
				return
			}
			guard isSheetPresented else {
				clear()
				return
			}

			installer?.stop()
			isFinished = true
			isSheetPresented = false
			return
		}

		_advance()
	}

	private func _reset() {
		installer?.stop()
		installer = nil
		apps.removeAll()
		index = 0
		isFinished = false
		_end()
		_failures.removeAll()
		_hasInstalled = false
		_pendingOpen = nil

		InstallCleanup.flush()
	}
}
