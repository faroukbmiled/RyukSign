//
//  BatchJobRunner.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import SwiftUI

// MARK: - Model
struct BatchItem: Identifiable {
	enum State: Equatable {
		case queued
		case working
		case signed
		case alreadySigned
		case installed
		case failed(String)
		case skipped
		case held
	}

	let id: String
	let app: AppInfoPresentable
	var state: State = .queued
	var signed: Signed?
	var escapeReport: EscapeReport?

	init(app: AppInfoPresentable) {
		self.id = app.uuid ?? UUID().uuidString
		self.app = app
	}

	var installable: AppInfoPresentable { signed ?? app }
}

// MARK: - Runner
@MainActor
final class BatchJobRunner: ObservableObject {
	enum Mode {
		case sign
		case install
		case signAndInstall

		var signs: Bool { self != .install }
		var installs: Bool { self != .sign }
	}

	enum Phase: Equatable {
		case signing
		case installing
		case finished
	}

	@Published private(set) var items: [BatchItem]
	@Published private(set) var phase: Phase
	@Published private(set) var currentIndex: Int = 0
	@Published private(set) var currentInstaller: AppInstaller?
	/// Signing cannot be interrupted mid-app, so cancelling has to release the screen right away.
	@Published private(set) var isCancelled = false

	let mode: Mode
	private let _options: Options
	private let _overrides: [String: Options]
	private let _icons: [String: UIImage]
	private let _certificate: CertificatePair?
	private let _resignsSigned: Bool
	private var _cancelled = false
	private var _skipRequested = false
	private var _started = false
	private var _installContinuation: CheckedContinuation<Result<Void, Error>, Never>?
	private var _reviews: Task<Void, Never>?
	private let _keepAlive = BackgroundTaskManager(
		taskName: "Batch",
		expirationTitle: .localized("Batch continuing"),
		expirationBody: .localized("The remaining apps will continue when you reopen the app")
	)

	init(
		apps: [AppInfoPresentable],
		mode: Mode,
		options: Options,
		overrides: [String: Options] = [:],
		icons: [String: UIImage] = [:],
		certificate: CertificatePair?,
		resignsSigned: Bool = true
	) {
		self.items = apps.map(BatchItem.init)
		self.mode = mode
		self._options = options
		self._overrides = overrides
		self._icons = icons
		self._certificate = certificate
		self._resignsSigned = resignsSigned
		self.phase = mode.signs ? .signing : .installing
	}

	var isFinished: Bool { phase == .finished }

	var succeeded: Int {
		items.filter { item in
			switch item.state {
			case .installed: true
			case .signed, .alreadySigned: !mode.installs
			default: false
			}
		}.count
	}

	var failed: Int {
		items.filter {
			if case .failed = $0.state { return true }
			return false
		}.count
	}

	var held: Int {
		items.filter { $0.state == .held }.count
	}

	func run() async {
		guard !_started else { return }
		_started = true

		// One assertion for the whole queue, separate ones leave gaps between apps where iOS suspends us
		_keepAlive.start()
		defer { _keepAlive.stop() }

		if mode.signs {
			await _signAll()
			_reportSigned(items)
		}

		if mode.installs, !_cancelled {
			await _installAll()
			JobActivity.shared.finish(.installing, items.contains { $0.state == .installed } ? .done : .failed)
		}

		phase = .finished
	}

	func cancel() {
		_cancelled = true
		isCancelled = true
		currentInstaller?.stop()
		_resumeInstall(.success(()))

		for index in items.indices where items[index].state == .queued || items[index].state == .working {
			items[index].state = .skipped
		}
	}

	/// A declined iOS install prompt leaves the status pending forever, with nothing else to wake it.
	func skipCurrentInstall() {
		_skipRequested = true
		_resumeInstall(.success(()))
	}

	// MARK: Phases

	private func _signAll() async {
		phase = .signing

		for index in items.indices {
			guard !_cancelled else { return }

			currentIndex = index

			let app = items[index].app

			guard _resignsSigned || !app.isSigned else {
				items[index].state = .alreadySigned
				continue
			}

			await _sign(at: index, options: _overrides[items[index].id] ?? _options.resolved(for: app), remaining: items.count - index)
		}
	}

	private func _sign(at index: Int, options: Options, remaining: Int = 1) async {
		let app = items[index].app
		JobActivity.shared.begin(.signing, app.name ?? String.localized("Unknown"), remaining: remaining)
		items[index].state = .working

		let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Signed, Error>, Never>) in
			FR.signPackageFile(app, using: options, icon: _icons[items[index].id], certificate: _certificate, escapeReview: .hold) { result in
				continuation.resume(returning: result)
			}
		}

		switch result {
		case .success(let signed):
			items[index].signed = signed
			items[index].state = .signed

			if options.post_deleteAppAfterSigned, !app.isSigned {
				Storage.shared.deleteApp(for: app)
			}
		case .failure(let held as EscapeScanGate.Held):
			items[index].escapeReport = held.report
			items[index].state = .held
		case .failure(let error):
			items[index].state = .failed(error.localizedDescription)
		}
	}

	/// Signs a reviewed held app, then installs it if the batch installs
	func signAnyway(_ id: BatchItem.ID) {
		let previous = _reviews
		_reviews = Task {
			await previous?.value
			guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .held else { return }

			var options = _overrides[id] ?? _options.resolved(for: items[index].app)
			options.escapeScan = false

			_keepAlive.start()
			defer { _keepAlive.stop() }

			phase = .signing
			currentIndex = index
			await _sign(at: index, options: options)
			_reportSigned([items[index]])
			if mode.installs, items[index].state == .signed {
				phase = .installing
				await _install(at: index)
				JobActivity.shared.finish(.installing, items[index].state == .installed ? .done : .failed)
			}
			phase = .finished
		}
	}

	private func _installAll() async {
		phase = .installing

		for index in items.indices {
			guard !_cancelled else { return }
			// Still queued means install only, anything else never made a package
			guard _isInstallable(items[index]) else { continue }
			await _install(at: index, remaining: items[index...].filter(_isInstallable).count)
		}
	}

	private func _reportSigned(_ items: [BatchItem]) {
		var signed: [String] = [], failed: [String] = [], held: [String] = []
		for item in items {
			let name = item.installable.name ?? String.localized("Unknown")
			switch item.state {
			case .signed: signed.append(name)
			case .failed: failed.append(name)
			case .held: held.append(name)
			default: break
			}
		}
		JobActivity.shared.finish(.signing, !held.isEmpty ? .needsReview(held) : signed.isEmpty ? .failed : .done)
		DownloadAlert.reportSigning(signed: signed, failed: failed, held: held)
	}

	private func _isInstallable(_ item: BatchItem) -> Bool {
		switch item.state {
		case .signed, .alreadySigned, .queued: true
		default: false
		}
	}

	private func _install(at index: Int, remaining: Int = 1) async {
		currentIndex = index
		items[index].state = .working

		let installer = AppInstaller(app: items[index].installable)
		currentInstaller = installer

		let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
			_installContinuation = continuation
			installer.start(remaining: remaining) { [weak self] outcome in
				if case .success(.cancelled) = outcome { self?._skipRequested = true }
				self?._resumeInstall(outcome.map { _ in () })
			}
		}

		installer.stop()
		currentInstaller = nil

		guard !_cancelled else { return }

		if _skipRequested {
			_skipRequested = false
			items[index].state = .skipped
			return
		}

		switch result {
		case .success:
			items[index].state = .installed
			InstallCleanup.stage(items[index].installable)
		case .failure(let error):
			items[index].state = .failed(error.localizedDescription)
		}
	}

	private func _resumeInstall(_ result: Result<Void, Error>) {
		guard let continuation = _installContinuation else { return }
		_installContinuation = nil
		continuation.resume(returning: result)
	}
}
