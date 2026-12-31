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
import UIKit

struct DownloadButtonView: View {
	let app: ASRepository.App
	let source: ASRepository
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var _updateChecker = AppUpdateChecker.shared

	@State private var installedApp: InstalledAppInfo? = nil
	@State private var matchingEntries: [AppInfoPresentable] = []
	@State private var isActuallyInstalled = false
	@State private var openFailure: String?
	@State private var isCheckingInstalled = true
	@State private var hasAppeared = false

	private let tabSelection = TabSelectionObserver.shared
	
	struct InstalledAppInfo {
		let uuid: String
		let name: String
		let version: String?
		let type: AppType
		let sourceApp: ASRepository.App

		enum AppType {
			case signed
			case imported
		}

		var isDowngrade: Bool {
			guard let version, let sourceVersion = sourceApp.currentVersion else { return false }
			return AppUpdateChecker.isNewerVersion(version, than: sourceVersion)
		}
	}

	private var _hasUpdate: Bool {
		_updateChecker.hasUpdateCandidate(uniqueID: app.currentUniqueId)
	}

	var body: some View {
		ZStack {
			if let currentDownload = downloadManager.download(for: app) {
				DownloadProgressButton(download: currentDownload)
					.transition(.scale.combined(with: .opacity))
			} else if let installedApp = installedApp {
				if _hasUpdate {
					UpdateCapsuleButton(action: _download)
						.transition(.scale.combined(with: .opacity))
				} else if isActuallyInstalled {
					_openButton
				} else if installedApp.isDowngrade {
					_pill(String.localized("Get"), systemImage: "clock.arrow.circlepath", style: .quiet, action: _download)
				} else {
					_pill(String.localized(installedApp.type == .imported ? "Imported" : "Signed"), style: .quiet) {
						tabSelection.navigateToLibraryWithHighlight(uuid: installedApp.uuid)
					}
				}
			} else if isActuallyInstalled {
				_openButton
			} else if !isCheckingInstalled {
				_pill(String.localized("Get"), systemImage: "arrow.down.circle", action: _download)
			}
		}
		.onAppear {
			checkIfInstalled()
			// Delay setting hasAppeared to prevent initial animation
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				hasAppeared = true
			}
		}
		.onChange(of: _updateChecker.libraryRevision) { _ in
			checkIfInstalled()
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			checkIfInstalled()
		}
		.alert(String.localized("Couldn't open that app"), isPresented: Binding(get: { openFailure != nil }, set: { if !$0 { openFailure = nil } })) {
			Button(String.localized("OK"), role: .cancel) {}
		} message: {
			Text(openFailure ?? "")
		}
		.animation(hasAppeared ? WasmMotion.state : nil, value: downloadManager.download(for: app) != nil)
		.animation(hasAppeared ? WasmMotion.state : nil, value: installedApp != nil)
		.wasmAnimated(_hasUpdate)
		.wasmAnimated(isActuallyInstalled)
	}

	/// OPEN replaces the dead Signed/Imported pill when iOS
	/// confirms a copy is really on the device (signed bundle-ID
	/// variants included). Clear glass, actually opens.
	private var _openButton: some View {
		Button {
			NBHaptic.tap()
			AppOpener.open(entries: matchingEntries, extraIDs: [app.id ?? ""]) { failure in
				if let failure { openFailure = failure.message }
			}
		} label: {
			Text(verbatim: .localized("OPEN"))
				.font(.wasm(.headline).bold())
				.foregroundStyle(Color.wasmAction)
				.lineLimit(1)
				.padding(.horizontal, 14)
				.frame(minHeight: 40)
				.wasmGlassButton(corner: 14)
		}
		.buttonStyle(.wasmPress(scale: 0.94, haptic: false))
		.transition(.scale.combined(with: .opacity))
	}

	private func _pill(_ title: String, systemImage: String? = nil, style: RowPill.Style = .plain, action: @escaping () -> Void) -> some View {
		Button {
			NBHaptic.tap()
			action()
		} label: {
			RowPill(title: title, systemImage: systemImage, style: style)
		}
		.buttonStyle(.wasmPress(scale: 0.94, haptic: false))
		.transition(.scale.combined(with: .opacity))
	}

	private func _download() {
		downloadManager.startDownload(for: app, from: SourcesViewModel.shared.sourceID(for: source))
	}

	private func checkIfInstalled() {
        isCheckingInstalled = true

        let appBundleId = app.id ?? ""
        let appNameLower = app.currentName.lowercased()

        func compareVersions(_ lhs: String?, _ rhs: String?) -> Bool {
            guard let l = lhs, let r = rhs else { return false }
            let lParts = l.split(separator: ".").compactMap { Int($0) }
            let rParts = r.split(separator: ".").compactMap { Int($0) }
            for i in 0..<max(lParts.count, rParts.count) {
                let lv = i < lParts.count ? lParts[i] : 0
                let rv = i < rParts.count ? rParts[i] : 0
                if lv != rv { return lv > rv }
            }
            return false
        }

        func identifiersMatch(_ sourceId: String, _ storedId: String?, _ originalId: String?) -> Bool {
            // Signed copies often carry a variant bundle ID
            // (original ID plus a team/suffix component), so a
            // dotted-prefix match counts, not just exact equality.
            for id in [originalId, storedId].compactMap({ $0 }) where !id.isEmpty {
                if id == sourceId || id.hasPrefix(sourceId + ".") || sourceId.hasPrefix(id + ".") {
                    return true
                }
            }
            return false
        }

        // Shared index lookup instead of scanning every Signed
        // and Imported row from every source cell.
        let candidates: [(uuid: String, name: String, version: String?, type: InstalledAppInfo.AppType, entry: AppInfoPresentable)] =
            _updateChecker.libraryMatches(bundleID: appBundleId, name: app.currentName)
                .filter { match in
                    (match.name.lowercased() == appNameLower)
                        || (!appBundleId.isEmpty && identifiersMatch(appBundleId, match.entry.identifier, match.entry.originalIdentifier))
                }
                .map { ($0.uuid, $0.name, $0.version, $0.isSigned ? .signed : .imported, $0.entry) }

        if let best = candidates.max(by: { !compareVersions($0.version, $1.version) }) {
            installedApp = InstalledAppInfo(
                uuid: best.uuid,
                name: best.name,
                version: best.version,
                type: best.type,
                sourceApp: app
            )
        } else {
            installedApp = nil
        }

        // Actually installed = iOS confirms any candidate ID
        // (signed variant, original, or source ID) is on device.
        // A signed copy merely sitting in Library is not enough.
        matchingEntries = candidates.map(\.entry)
        var ids: [String] = []
        for entry in matchingEntries {
            for id in [entry.identifier, entry.originalIdentifier].compactMap({ $0 }) where !id.isEmpty && !ids.contains(id) {
                ids.append(id)
            }
        }
        if !appBundleId.isEmpty, !ids.contains(appBundleId) { ids.append(appBundleId) }
        // Off-main/coalesced: synchronous LS asks from every
        // visible cell on foreground return froze resume.
        AppOpener.refreshInstalled(anyOf: ids) { installed in
            isActuallyInstalled = installed
        }

        isCheckingInstalled = false
    }
}

struct DownloadProgressButton: View {
	let download: Download
	/// Caller pill size to hold (hero GET is 96x46, rows
	/// 84x34): the progress face used to shrink the hero
	/// pill to row size the moment a download started.
	var minWidth: CGFloat = 84
	var minHeight: CGFloat = 34
	/// Plain white ring/icon/percent on glass pills over
	/// artwork or the Home colour field: the phase tint
	/// (teal accent) washed out against the glass and the
	/// progress was barely visible. Nil keeps phase tint
	/// on plain adaptive surfaces.
	var ink: Color?
	@State private var _phase: DownloadPhase = .queued
	@State private var _progress: Double = 0

	private var _changes: AnyPublisher<Void, Never> {
		Publishers.MergeMany(
			download.$progress.map { _ in }.eraseToAnyPublisher(),
			download.$unpackageProgress.map { _ in }.eraseToAnyPublisher(),
			download.$isPaused.map { _ in }.eraseToAnyPublisher(),
			download.$isImporting.map { _ in }.eraseToAnyPublisher(),
			download.$isSigning.map { _ in }.eraseToAnyPublisher(),
			// queued -> downloading flips isActive before
			// the first progress tick; without it the pill
			// sat on "Queued" while already downloading.
			download.$isActive.map { _ in }.eraseToAnyPublisher()
		)
		.receive(on: DispatchQueue.main)
		.eraseToAnyPublisher()
	}

	private var _percent: Int { Int((min(max(_progress, 0), 1) * 100).rounded()) }

	private var _label: String {
		switch _phase {
		case .queued: return String.localized("Queued")
		case .downloading, .paused, .importing: return "\(_percent)%"
		case .signing: return String.localized("Signing")
		case .installing: return String.localized("Installing")
		case .completed: return String.localized("Done")
		}
	}

	private var _symbol: String {
		switch _phase {
		case .paused: "play.fill"
		case .importing: "archivebox"
		case .signing: "signature"
		case .completed: "checkmark"
		default: "pause.fill"
		}
	}

	private var _canToggle: Bool { download.canPause || _phase == .paused }

	var body: some View {
		Button {
			guard _canToggle else { return }
			NBHaptic.tap()
			if _phase == .paused { download.resume() } else { download.pause() }
		} label: {
			HStack(spacing: 6) {
				ZStack {
					DownloadPhaseRing(tint: ink ?? _phase.tint, progress: _progress,
									  isWaiting: _phase == .signing,
									  size: 24, lineWidth: 2.4,
									  trackOpacity: ink == nil ? 0.18 : 0.35)
					Image(systemName: _symbol)
						.foregroundStyle(ink ?? _phase.tint)
						.font(.wasm(size: 8, weight: .bold))
				}
				Text(_label)
					.foregroundStyle(ink ?? Color.primary)
					.font(.wasm(size: 13, weight: .bold))
					.monospacedDigit()
					.lineLimit(1)
					.minimumScaleFactor(0.7)
			}
			.padding(.horizontal, 12)
			.frame(minWidth: minWidth, minHeight: minHeight)
			.contentShape(Capsule())
		}
		.buttonStyle(PressableStyle(scale: 0.94))
		.accessibilityLabel("\(_phase.title) \(_percent)%")
		.onAppear { _sync(force: true) }
		// A new download object in the same pill (retry /
		// update copy) must not inherit the old percent.
		.onChange(of: download.id) { _ in _sync(force: true) }
		.onReceive(_changes) { DispatchQueue.main.async { _sync() } }
	}

	/// Light: re-render only when the visible percent or
	/// phase actually changes, not on every progress tick.
	private func _sync(force: Bool = false) {
		let phase = download.phase
		let progress = download.phaseProgress
		guard force || phase != _phase
			|| Int((progress * 100).rounded()) != _percent else { return }
		_phase = phase
		_progress = progress
	}
}
