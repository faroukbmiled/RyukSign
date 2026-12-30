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
	@AppStorage(MenuAction.changedKey) private var _changedActions = ""

	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	var onUpdate: ((AppUpdate) -> Void)?
	var onSelectMore: (() -> Void)?
	var onChooseSource: (() -> Void)?

	var body: some View {
		_infoActions
		Divider()
		_appActions
		Divider()
		if let onSelectMore {
			Button(.localized("Select"), systemImage: "checkmark.circle") {
				onSelectMore()
			}
		}
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			Confirmation.delete([app])
		}
	}

	@ViewBuilder
	private var _infoActions: some View {
		Button(.localized("Get Info"), systemImage: "info.circle") {
			Presentation.afterDismiss { selectedInfoAppPresenting = AnyApp(base: app) }
		}

		if _shows(.viewOnAppStore), let bundleId = app.originalIdentifier ?? app.identifier {
			Button(.localized("View on App Store"), systemImage: "bag") {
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

		// A pin keeps the item around so it can always be removed
		if let bundleId = app.originalIdentifier ?? app.identifier, let onChooseSource,
		   _updateChecker.pins[bundleId] != nil || (_shows(.updateSource) && _updateChecker.listings[bundleId] != nil) {
			Button(MenuAction.updateSource.title, systemImage: MenuAction.updateSource.systemImage) {
				Presentation.afterDismiss(onChooseSource)
			}
		}

		if _shows(.ignoreUpdates), let bundleId = app.originalIdentifier ?? app.identifier, !bundleId.isEmpty {
			let isIgnored = skippedUpdates.isIgnored(bundleId)
			Button(
				.localized(isIgnored ? "Resume Updates" : "Ignore Updates"),
				systemImage: isIgnored ? "bell" : "bell.slash"
			) {
				SkippedUpdatesManager.shared.toggle(bundleId)
			}
		}
	}
	
	@ViewBuilder
	private var _appActions: some View {
		ControlGroup { _primaryActions }

		if _offload.contains(app) {
			if _offload.canDownload(app) {
				Button(.localized("Download Again"), systemImage: "arrow.down.circle") { _offload.download(app) }
			}
		} else {
			if _showsJIT { _signButton }
			if app.isSigned, _shows(.exportApp) {
				Button(.localized("Export"), systemImage: "square.and.arrow.up") {
					InstallQueue.shared.enqueue(app, exporting: true)
				}
			}
			if _shows(.offloadApp) {
				Button(MenuAction.offloadApp.title, systemImage: MenuAction.offloadApp.systemImage) { Confirmation.offload(app) }
			}
		}
	}

	private var _showsJIT: Bool {
		app.isSigned && app.identifier != nil && _shows(.openWithJIT) && !_offload.contains(app)
	}

	/// Only three fit in a row
	@ViewBuilder
	private var _primaryActions: some View {
		if app.isSigned, let id = app.identifier {
			Button(.localized("Open"), systemImage: "app.badge.checkmark") {
				UIApplication.openApp(with: id)
			}
			if _showsJIT {
				Button("JIT", systemImage: MenuAction.openWithJIT.systemImage) { JIT.open(app, id) }
					.accessibilityLabel(MenuAction.openWithJIT.title)
			}
		}
		if !_offload.contains(app) {
			Button(.localized("Install"), systemImage: "square.and.arrow.down") {
				InstallQueue.shared.enqueue(app)
			}
			if !_showsJIT { _signButton }
		}
	}

	private var _signButton: some View {
		Button(.localized(app.isSigned ? "Re-sign" : "Sign"), systemImage: "signature") {
			Presentation.afterDismiss { selectedSigningAppPresenting = AnyApp(base: app) }
		}
	}

	private func _shows(_ action: MenuAction) -> Bool {
		action.isAvailable && action.isShown(in: _changedActions)
	}
}
