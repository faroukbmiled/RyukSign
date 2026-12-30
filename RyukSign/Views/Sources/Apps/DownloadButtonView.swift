//
//  DownloadButtonView.swift
//  RyukSign
//
//  Created by samsam on 7/25/25.
//
import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NimbleExtensions
import CoreData

struct DownloadButtonView: View {
	let app: ASRepository.App
	let source: ASRepository
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var _updateChecker = AppUpdateChecker.shared

	@State private var _copy: LibraryCopy?
	@State private var _hasChecked = false
	@State private var _hasAppeared = false

	private let tabSelection = TabSelectionObserver.shared

	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: []
	) private var signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: []
	) private var importedApps: FetchedResults<Imported>

	private var _hasUpdate: Bool {
		_updateChecker.updates.contains { update in
			update.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId }
		}
	}

	var body: some View {
		let download = downloadManager.download(of: app)
		ZStack {
			if let download {
				DownloadProgressButton(download: download)
					.transition(.scale.combined(with: .opacity))
			} else if let copy = _copy {
				if _hasUpdate {
					UpdateCapsuleButton(action: _download)
						.transition(.scale.combined(with: .opacity))
				} else if AppUpdateChecker.isNewerVersion(copy.version, than: app.currentVersion ?? copy.version) {
					_pill(.localized("Get"), systemImage: "clock.arrow.circlepath", style: .quiet, action: _download)
				} else {
					_libraryPill(copy)
				}
			} else if _hasChecked {
				_pill(.localized("Get"), systemImage: "arrow.down.circle", action: _download)
			}
		}
		.onAppear {
			_findCopy()
			// Delay setting hasAppeared to prevent initial animation
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				_hasAppeared = true
			}
		}
		.onChange(of: signedApps.count) { _ in _findCopy() }
		.onChange(of: importedApps.count) { _ in _findCopy() }
		.onReceive(NotificationCenter.default.publisher(for: AppOrigins.didChange).receive(on: DispatchQueue.main)) { _ in _findCopy() }
		.animation(_hasAppeared ? .easeInOut(duration: 0.25) : nil, value: download != nil)
		.animation(_hasAppeared ? .easeInOut(duration: 0.25) : nil, value: _copy)
	}

	private func _libraryPill(_ copy: LibraryCopy) -> some View {
		HStack(spacing: 0) {
			Menu {
				_libraryActions(copy)
			} label: {
				Text(.localized(copy.isSigned ? "Signed" : "Imported"))
					.font(.headline.bold())
					.fixedSize()
					.foregroundStyle(.secondary)
					.padding(.leading, 14)
					.padding(.trailing, 10)
					.padding(.vertical, 6)
					.contentShape(Rectangle())
			} primaryAction: {
				NBHaptic.tap()
				tabSelection.navigateToLibraryWithHighlight(uuid: copy.uuid)
			}

			Capsule()
				.fill(Color(.separator))
				.frame(width: 1, height: 16)

			Menu {
				_libraryActions(copy)
			} label: {
				Image(systemName: "chevron.down")
					.font(.footnote.bold())
					.foregroundStyle(.secondary)
					.padding(.leading, 9)
					.padding(.trailing, 12)
					.frame(maxHeight: .infinity)
					.contentShape(Rectangle())
					.accessibilityLabel(String.localized("Options"))
			}
		}
		.fixedSize()
		.background(Color(.quaternarySystemFill), in: Capsule())
		.buttonStyle(.plain)
		.transition(.scale.combined(with: .opacity))
	}

	@ViewBuilder
	private func _libraryActions(_ copy: LibraryCopy) -> some View {
		Button(copy.downloadTitle, systemImage: "arrow.down.circle", action: _download)
		let versions = SourceAppActions.versions(of: app)
		if versions.count > 1 {
			Menu {
				ForEach(Array(versions.enumerated()), id: \.offset) { _, version in
					Button(SourceAppActions.title(of: version, in: app), systemImage: "arrow.down") { _download(version) }
				}
			} label: {
				Label(.localized("Previous Versions"), systemImage: "square.and.arrow.down.on.square")
			}
		}

		Section {
			if copy.isSigned {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					copy.app?.identifier.map(UIApplication.openApp(with:))
				}
			}
			if !copy.isOffloaded {
				Button(.localized("Install"), systemImage: "square.and.arrow.down") {
					copy.app.map { InstallQueue.shared.enqueue($0) }
				}
				Button(.localized(copy.isSigned ? "Re-sign" : "Sign"), systemImage: "signature") {
					copy.app.map(SourceAppActions.sign)
				}
			}
		}

		Section {
			Button(.localized("View in Library"), systemImage: "square.grid.2x2") {
				tabSelection.navigateToLibraryWithHighlight(uuid: copy.uuid)
			}
		}
	}

	private func _pill(_ title: String, systemImage: String? = nil, style: RowPill.Style = .plain, action: @escaping () -> Void) -> some View {
		Button {
			NBHaptic.tap()
			action()
		} label: {
			RowPill(title: title, systemImage: systemImage, style: style)
		}
		.buttonStyle(.borderless)
		.transition(.scale.combined(with: .opacity))
	}

	private func _download() { _download(nil) }

	private func _download(_ version: ASRepository.App.Version?) {
		SourceAppActions.download(app, from: SourcesViewModel.shared.sourceID(for: source), version: version)
	}

	private func _findCopy() {
		_copy = SourceAppActions.libraryCopy(of: app)
		_hasChecked = true
	}
}

struct DownloadProgressButton: View {
	let download: Download
	@State private var _phase: DownloadPhase = .queued
	@State private var _progress: Double = 0

	private var _changes: AnyPublisher<Void, Never> {
		Publishers.MergeMany(
			download.$progress.map { _ in }.eraseToAnyPublisher(),
			download.$unpackageProgress.map { _ in }.eraseToAnyPublisher(),
			download.$isPaused.map { _ in }.eraseToAnyPublisher(),
			download.$isImporting.map { _ in }.eraseToAnyPublisher(),
			download.$isSigning.map { _ in }.eraseToAnyPublisher()
		)
		.receive(on: DispatchQueue.main)
		.eraseToAnyPublisher()
	}

	private var _symbol: String {
		switch _phase {
		case .importing: "archivebox"
		case .signing: "signature"
		default: "square.fill"
		}
	}

	var body: some View {
		ZStack {
			DownloadPhaseRing(phase: _phase, progress: _progress, size: 31, lineWidth: 2.3)
			Image(systemName: _symbol)
				.foregroundStyle(_phase.tint)
				.font(.footnote.bold())
		}
		.contentShape(Circle())
		.onTapGesture {
			if download.canCancel {
				DownloadManager.shared.cancelDownload(download)
			}
		}
		.onReceive(_changes) {
			_phase = download.phase
			_progress = download.phaseProgress
		}
	}
}
