//
//  LibraryAppMenu.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct LibraryAppMenu: View {
	@ObservedObject private var skippedUpdates = SkippedUpdatesManager.shared
	@ObservedObject private var _updateChecker = AppUpdateChecker.shared
	@ObservedObject private var _offload = AppOffload.shared
	@AppStorage(MenuAction.hiddenKey) private var _hiddenActions = ""

	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	var onUpdate: ((AppUpdate) -> Void)?
	var onSelectMore: (() -> Void)?

	var body: some View {
		_infoActions
		Divider()
		_appActions
		Divider()
		if let onSelectMore {
			Button(String.localized("Select"), systemImage: "checkmark.circle") {
				onSelectMore()
			}
		}
		Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
			Confirmation.delete([app])
		}
	}

	@ViewBuilder
	private var _infoActions: some View {
		Button(String.localized("Get Info"), systemImage: "info.circle") {
			Presentation.afterDismiss { selectedInfoAppPresenting = AnyApp(base: app) }
		}

		if _shows(.viewOnAppStore), let bundleId = app.originalIdentifier ?? app.identifier {
			Button(String.localized("View on App Store"), systemImage: "bag") {
				AppStoreHelper.openAppStore(for: bundleId) { result in
					switch result {
					case .success:
						break
					case .failure(let error):
						let alert = UIAlertController(
							title: .localized("App Store"),
							message: error.localizedDescription,
							preferredStyle: .alert
						)
						alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))

						if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
						   let viewController = windowScene.windows.first?.rootViewController {
							viewController.present(alert, animated: true)
						}
					}
				}
			}
		}

		if _shows(.scanApp), !_offload.contains(app) {
			Button(MenuAction.scanApp.title, systemImage: MenuAction.scanApp.systemImage) {
				Presentation.afterDismiss { EscapeScanPresenter.scan(app) }
			}
		}

		if let update = _updateChecker.update(for: app), let onUpdate {
			Button(String.localized("Update to %@", arguments: update.best.version), systemImage: "arrow.up.circle") {
				Presentation.afterDismiss { onUpdate(update) }
			}
		}

		if let bundleId = app.originalIdentifier ?? app.identifier, _updateChecker.pins[bundleId] != nil {
			Button(String.localized("Reset Update Source"), systemImage: "pin.slash") {
				_updateChecker.pin(nil, for: bundleId)
			}
		}

		if _shows(.ignoreUpdates), let bundleId = app.originalIdentifier ?? app.identifier, !bundleId.isEmpty {
			let isIgnored = skippedUpdates.isIgnored(bundleId)
			Button(
				String.localized(isIgnored ? "Resume Updates" : "Ignore Updates"),
				systemImage: isIgnored ? "bell" : "bell.slash"
			) {
				SkippedUpdatesManager.shared.toggle(bundleId)
			}
		}
	}
	
	@ViewBuilder
	private var _appActions: some View {
		if app.isSigned, let id = app.identifier {
			Button(String.localized("Open"), systemImage: "app.badge.checkmark") {
				AppOpener.open(entries: [app]) { failure in if let failure { AppOpener.presentFailure(failure) } }
			}
		}
		if _offload.contains(app) {
			if _offload.canDownload(app) {
				Button(String.localized("Download Again"), systemImage: "arrow.down.circle") { _offload.download(app) }
			}
		} else {
			_fileActions
			if _shows(.offloadApp) {
				Button(MenuAction.offloadApp.title, systemImage: MenuAction.offloadApp.systemImage) { Confirmation.offload(app) }
			}
		}
	}

	@ViewBuilder
	private var _fileActions: some View {
		if app.isSigned {
			Button(String.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallQueue.shared.enqueue(app)
			}
			Button(String.localized("Re-sign"), systemImage: "signature") {
				Presentation.afterDismiss { selectedSigningAppPresenting = AnyApp(base: app) }
			}
			if _shows(.exportApp) {
				Button(String.localized("Export"), systemImage: "square.and.arrow.up") {
					InstallQueue.shared.enqueue(app, exporting: true)
				}
			}
		} else {
			Button(String.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallQueue.shared.enqueue(app)
			}
			Button(String.localized("Sign"), systemImage: "signature") {
				Presentation.afterDismiss { selectedSigningAppPresenting = AnyApp(base: app) }
			}
		}
	}

	private func _shows(_ action: MenuAction) -> Bool {
		action.isShown(in: _hiddenActions)
	}
}
