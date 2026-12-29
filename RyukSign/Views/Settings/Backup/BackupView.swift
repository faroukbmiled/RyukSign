//
//  BackupView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

// MARK: - View
struct BackupView: View {
	@State private var _isWorking = false
	@State private var _showRestorePassword = false
	@State private var _password = ""
	@State private var _pendingImportURL: URL?
	@State private var _archive: BackupArchive?
	@State private var _showExportPicker = false
	@State private var _pendingExport: (components: BackupComponents, password: String)?
	@State private var _pendingSummary: BackupRestoreSummary?

	// MARK: Body
	var body: some View {
		NBList(String.localized("Backup & Restore")) {
			Section {
				Button {
					_pendingExport = nil
					_showExportPicker = true
				} label: {
					Label(String.localized("Create Backup"), systemImage: "square.and.arrow.up")
				}
				.settingsAnchor(String.localized("Create Backup"))
			} footer: {
				Text(verbatim: .localized("Saves what you pick to one file. Signed and imported apps aren't included."))
			}

			Section {
				Button {
					DocumentPicker.open([.ryukBackup], folder: .backups) { urls in
						guard let url = urls.first else { return }
						_pendingImportURL = url
						_password = ""
						if BackupCrypto.isEncrypted(url) {
							_showRestorePassword = true
						} else {
							_openBackup()
						}
					}
				} label: {
					Label(String.localized("Restore from Backup"), systemImage: "square.and.arrow.down")
				}
				.settingsAnchor(String.localized("Restore from Backup"))
			} footer: {
				Text(verbatim: .localized("Open a backup file, then pick what comes back."))
			}
		}
		.disabled(_isWorking)
		.animation(.easeInOut(duration: 0.2), value: _isWorking)
		.overlay { _workingOverlay }
		.sheet(isPresented: $_showExportPicker, onDismiss: _runExport) {
			let available = BackupManager.shared.availableComponents()
			BackupComponentsView(
				title: .localized("Create Backup"),
				confirmTitle: .localized("Create"),
				available: available.components,
				counts: available.counts,
				footer: .localized("Choose what to include in this backup. Accounts & Tokens covers your GitHub token and Telegram sign-in and session."),
				passwordFooter: .localized("Leave it empty for an unencrypted backup. Accounts & Tokens needs a password, so tokens and your Telegram session are never stored in the clear."),
				onConfirm: { _pendingExport = ($0, $1) }
			)
		}
		.sheet(item: $_archive, onDismiss: _presentRestoreComplete) { archive in
			BackupComponentsView(
				title: .localized("Restore from Backup"),
				confirmTitle: .localized("Restore"),
				available: archive.contents,
				counts: _archiveCounts(archive),
				detail: .localized(
					"Created %@ · WasmSign %@",
					arguments: archive.manifest.createdAt.formatted(date: .abbreviated, time: .shortened),
					archive.manifest.appVersion
				),
				footer: .localized("Nothing is deleted. Anything already here is skipped."),
				onConfirm: { components, _ in
					_pendingSummary = BackupManager.shared.restore(archive, components: components)
				}
			)
		}
		.alert(String.localized("Backup Password"), isPresented: $_showRestorePassword) {
			SecureField(String.localized("Password"), text: $_password)
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(String.localized("Continue")) { _openBackup() }
		} message: {
			Text(verbatim: .localized("Enter the password this backup was encrypted with."))
		}
	}

	@ViewBuilder
	private var _workingOverlay: some View {
		if _isWorking {
			ZStack {
				Color(.systemBackground).opacity(0.6).ignoresSafeArea()
				VStack(spacing: 14) {
					ProgressView()
					Text(verbatim: .localized("Working…"))
						.font(.wasm(.footnote))
						.foregroundStyle(.secondary)
				}
				.padding(24)
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
			}
			.transition(.opacity)
		}
	}

	private func _archiveCounts(_ archive: BackupArchive) -> [BackupComponents: Int] {
		BackupComponents.ordered.reduce(into: [:]) { result, component in
			result[component] = archive.manifest.count(of: component)
		}
	}

	private func _runExport() {
		guard let pending = _pendingExport else { return }
		_pendingExport = nil
		_isWorking = true
		Task {
			do {
				let url = try await BackupManager.shared.makeBackup(
					password: pending.password,
					components: pending.components
				)
				_isWorking = false
				Toast.success(String.localized("Backup created"))
				DocumentPicker.export([url])
			} catch {
				_isWorking = false
				Toast.error(error.localizedDescription)
			}
		}
	}

	private func _openBackup() {
		guard let url = _pendingImportURL else { return }
		let password = _password
		_isWorking = true
		Task {
			do {
				let archive = try await BackupManager.shared.open(url, password: password)
				_isWorking = false
				guard !archive.contents.isEmpty else {
					Toast.error(String.localized("This backup is empty."))
					return
				}
				_archive = archive
			} catch {
				_isWorking = false
				Toast.error(error.localizedDescription)
			}
		}
	}

	private func _presentRestoreComplete() {
		guard let summary = _pendingSummary else { return }
		_pendingSummary = nil

		let needsRestart = !summary.restored.intersection([.settings, .certificates, .accounts]).isEmpty
		let message = needsRestart
			? summary.lines.joined(separator: "\n") + "\n\n" + .localized("WasmSign will restart to apply the backup.")
			: summary.lines.joined(separator: "\n")

		UIAlertController.showAlert(
			title: .localized("Restore Complete"),
			message: message,
			actions: [
				needsRestart
				? UIAlertAction(title: .localized("Restart"), style: .default) { _ in
					UIApplication.shared.suspendAndReopen()
				}
				: UIAlertAction(title: .localized("Done"), style: .default, handler: nil)
			]
		)
	}
}
