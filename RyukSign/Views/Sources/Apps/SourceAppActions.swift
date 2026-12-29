//
//  SourceAppActions.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import AltSourceKit

@MainActor
enum SourceAppActions {
	static func versions(of app: ASRepository.App) -> [ASRepository.App.Version?] {
		app.versions.flatMap { $0.isEmpty ? nil : $0.map { Optional($0) } } ?? [nil]
	}

	static func title(of version: ASRepository.App.Version?, in app: ASRepository.App) -> String {
		version?.version ?? app.currentVersion ?? ""
	}

	static func download(_ app: ASRepository.App, from sourceID: String?, version: ASRepository.App.Version?) {
		DownloadManager.shared.startDownload(for: app, from: sourceID, version: version)
	}

	static func copyURL(_ app: ASRepository.App, version: ASRepository.App.Version?) {
		UIPasteboard.general.string = (version?.downloadURL ?? app.currentDownloadUrl)?.absoluteString
	}

	static func openAppStore(_ bundleID: String) {
		AppStoreHelper.openAppStore(for: bundleID) { result in
			if case .failure(let error) = result { Toast.error(error.localizedDescription) }
		}
	}

	static func libraryUUID(of app: ASRepository.App) -> String? {
		guard let id = app.id else { return nil }
		return Storage.shared.getAllApps().first { $0.originalIdentifier == id || $0.identifier == id }?.uuid
	}

	static func hide(_ app: ASRepository.App, in repository: ASRepository?) {
		let collections = SourceCollections.shared
		guard let key = collections.hide(app, in: repository) else { return }
		Toast.undo(String.localized("Hid %@", arguments: app.currentName), systemImage: "eye.slash", restore: {
			collections.setHidden([key], hidden: false)
		}, commit: {})
	}
}

struct SourceAppMenu: View {
	@ObservedObject private var _collections = SourceCollections.shared

	let app: ASRepository.App
	let repository: ASRepository
	let sourceID: String?
	var updateKey: String?

	var body: some View {
		if let uuid = SourceAppActions.libraryUUID(of: app) {
			Button(String.localized("View in Library"), systemImage: "square.grid.2x2") {
				TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: uuid)
			}
		}

		let isFavorite = _collections.isFavorite(app, in: repository)
		Button(isFavorite ? String.localized("Unfavorite") : String.localized("Favorite"), systemImage: isFavorite ? "star.slash" : "star") {
			_collections.toggleFavorite(app, in: repository)
		}

		if let bundleID = app.id {
			Button(String.localized("View on App Store"), systemImage: "bag") {
				SourceAppActions.openAppStore(bundleID)
			}
		}

		Menu {
			ForEach(Array(SourceAppActions.versions(of: app).enumerated()), id: \.offset) { _, version in
				Button(SourceAppActions.title(of: version, in: app), systemImage: "arrow.down") {
					SourceAppActions.download(app, from: sourceID, version: version)
				}
			}
		} label: {
			Label(String.localized("Previous Versions"), systemImage: "square.and.arrow.down.on.square")
		}

		Menu {
			ForEach(Array(SourceAppActions.versions(of: app).enumerated()), id: \.offset) { _, version in
				Button(SourceAppActions.title(of: version, in: app), systemImage: "doc.on.clipboard") {
					SourceAppActions.copyURL(app, version: version)
				}
			}
		} label: {
			Label(String.localized("Copy Download URLs"), systemImage: "list.bullet")
		}

		if let bundleID = app.id {
			Section {
				if _collections.isHidden(app, in: repository) {
					Button(String.localized("Unhide"), systemImage: "eye") {
						_collections.unhide(app, in: repository)
					}
				} else {
					Menu {
						Button(String.localized("In This Source"), systemImage: "eye.slash") {
							SourceAppActions.hide(app, in: repository)
						}
						Button(String.localized("In All Sources"), systemImage: "eye.slash.circle") {
							SourceAppActions.hide(app, in: nil)
						}
					} label: {
						Label(String.localized("Hide App"), systemImage: "eye.slash")
					}
				}
				if let key = updateKey ?? (AppUpdateChecker.shared.libraryKeys.contains(bundleID) ? bundleID : nil) {
					let isIgnored = SkippedUpdatesManager.shared.isIgnored(key)
					Button(
						isIgnored ? String.localized("Resume Updates") : String.localized("Ignore Updates"),
						systemImage: isIgnored ? "bell" : "bell.slash"
					) {
						SkippedUpdatesManager.shared.toggle(key)
					}
				}
			}
		}
	}
}
