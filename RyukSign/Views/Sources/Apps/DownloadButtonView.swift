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
	
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: []
	) private var signedApps: FetchedResults<Signed>
	
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: []
	) private var importedApps: FetchedResults<Imported>
	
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
		_updateChecker.updates.contains { update in
			update.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId }
		}
	}

	var body: some View {
		ZStack {
			if let currentDownload = downloadManager.getDownload(by: app.currentUniqueId) {
				DownloadProgressButton(download: currentDownload)
					.transition(.scale.combined(with: .opacity))
			} else if let installedApp = installedApp {
				if _hasUpdate {
					UpdateCapsuleButton(action: _download)
						.transition(.scale.combined(with: .opacity))
				} else if isActuallyInstalled {
					_openButton
				} else if installedApp.isDowngrade {
					_pill(.localized("Get"), systemImage: "clock.arrow.circlepath", style: .quiet, action: _download)
				} else {
					_pill(.localized(installedApp.type == .imported ? "Imported" : "Signed"), style: .quiet) {
						tabSelection.navigateToLibraryWithHighlight(uuid: installedApp.uuid)
					}
				}
			} else if isActuallyInstalled {
				_openButton
			} else if !isCheckingInstalled {
				_pill(.localized("Get"), systemImage: "arrow.down.circle", action: _download)
			}
		}
		.onAppear {
			checkIfInstalled()
			// Delay setting hasAppeared to prevent initial animation
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				hasAppeared = true
			}
		}
		.onChange(of: signedApps.count) { _ in
			checkIfInstalled()
		}
		.onChange(of: importedApps.count) { _ in
			checkIfInstalled()
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			checkIfInstalled()
		}
		.alert(.localized("Couldn't open that app"), isPresented: Binding(get: { openFailure != nil }, set: { if !$0 { openFailure = nil } })) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(openFailure ?? "")
		}
		.animation(hasAppeared ? .easeInOut(duration: 0.25) : nil, value: downloadManager.getDownload(by: app.currentUniqueId) != nil)
		.animation(hasAppeared ? .easeInOut(duration: 0.25) : nil, value: installedApp != nil)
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
			Text(.localized("OPEN"))
				.font(.headline.bold())
				.foregroundStyle(Color.accentColor)
				.lineLimit(1)
				.padding(.horizontal, 14)
				.frame(minHeight: 40)
				.wasmGlassButton(corner: 14)
		}
		.buttonStyle(.borderless)
		.transition(.scale.combined(with: .opacity))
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

        var candidates: [(uuid: String, name: String, version: String?, type: InstalledAppInfo.AppType, entry: AppInfoPresentable)] = []

        for s in signedApps {
            let identifierMatch = !appBundleId.isEmpty &&
                identifiersMatch(appBundleId, s.identifier, s.originalIdentifier)
            let nameMatch = (s.name ?? "").lowercased() == appNameLower

            if identifierMatch || nameMatch {
                candidates.append((s.uuid ?? "", s.name ?? "", s.version, .signed, s))
            }
        }

        for i in importedApps {
            let identifierMatch = !appBundleId.isEmpty &&
                identifiersMatch(appBundleId, i.identifier, i.originalIdentifier)
            let nameMatch = (i.name ?? "").lowercased() == appNameLower

            if identifierMatch || nameMatch {
                candidates.append((i.uuid ?? "", i.name ?? "", i.version, .imported, i))
            }
        }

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
        isActuallyInstalled = ids.contains {
            UIApplication.isAppInstalled(with: $0) || InstalledAppState.current(for: $0) != nil
        }

        isCheckingInstalled = false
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
