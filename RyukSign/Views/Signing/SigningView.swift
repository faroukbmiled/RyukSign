//
//  SigningView.swift
//  RyukSign
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews
import NimbleExtensions

// MARK: - View
struct SigningView: View {
	@Environment(\.dismiss) var dismiss
	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _temporaryCertificate: String
	@State private var _isAddingCertificate = false
	@State private var _isSigning = false
	@State private var _isLogPresenting = false
	@State private var _postSignAction: (() -> Void)? = nil
	@State var appIcon: UIImage?
	@State private var _lastSettings: LastSigningSettings?
	@State private var _useLastSettings: Bool
	@AppStorage("RyukSign.autoShowSigningLogs") private var _autoShowLogs: Bool = false
	@Environment(\.horizontalSizeClass) private var _sizeClass
	@Environment(\.verticalSizeClass) private var _verticalSizeClass

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: CertificatePair.sortDescriptors,
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>
	
	private func _selectedCert() -> CertificatePair? {
		certificates.selected(_temporaryCertificate)
	}

	
	var app: AppInfoPresentable
	
	init(app: AppInfoPresentable) {
		self.app = app
		// Updating preselects the certificate this app was originally
		// signed with, ahead of the globally selected one.
		__temporaryCertificate = State(initialValue:
			LastSigningSettingsStore.shared.certificateUUID(for: app)
			?? UserDefaults.standard.string(forKey: Storage.selectedCertificateKey) ?? "")
		let last = LastSigningSettingsStore.shared.settings(for: app)
		__lastSettings = State(initialValue: last)
		__useLastSettings = State(initialValue: last?.enabled ?? true)
	}
		
	// MARK: Body
    var body: some View {
		NBNavigationView("", displayMode: .inline) {
			ScrollViewReader { proxy in
				// Phone landscape gets the regular-width
				// two-column form too; portrait unchanged.
				if _sizeClass == .regular || _verticalSizeClass == .compact {
					HStack(spacing: 0) {
						Form {
							_identity()
							_signBarSpace
						}
						.disabled(_isSigning)
						.overlay { _signBar }
						Form {
							_advanced(proxy)
						}
						.disabled(_isSigning)
					}
				} else {
					Form {
						_identity()
						_advanced(proxy)
						_signBarSpace
					}
					.disabled(_isSigning)
					.overlay { _signBar }
				}
			}
			.animation(.smooth, value: _isSigning)
			.toolbar {
				NBToolbarButton(role: .dismiss)
				ToolbarItem(placement: .principal) {
					Image("RyukGlyph")
						.resizable()
						.scaledToFit()
						.frame(height: 38)
						.foregroundStyle(.primary)
				}
				NBToolbarButton(
					String.localized("Reset"),
					style: .text,
					placement: .topBarTrailing
				) {
					// Reset drops PPQ protection and every override, back to the app's own identity.
					_temporaryOptions = OptionsManager.shared.options
					_temporaryOptions.resetPerApp(for: app)
					appIcon = nil
					_useLastSettings = false
					LastSigningSettingsStore.shared.setEnabled(false, for: app)
				}
				ToolbarItem(placement: .topBarTrailing) {
					SigningPresetsMenu(options: _temporaryOptions, icon: appIcon) { preset in
						_temporaryOptions = preset.options
						appIcon = preset.icon
					}
				}
			}
			.sheet(isPresented: $_isLogPresenting, onDismiss: {
				_postSignAction?()
				_postSignAction = nil
			}) {
				SigningLogView()
					.adaptiveSheetSizing(phone: [.medium, .large])
					.presentationDragIndicator(.visible)
			}
		}
		.onAppear {
			_temporaryOptions = _temporaryOptions.resolved(for: app)
			_preselectRememberedCertificate()
			// Updating an app reuses last time's setup automatically.
			if _useLastSettings, _lastSettings != nil { _applyLastSettings() }
		}
		.onDisappear { UIApplication.shared.endEditing() }
    }
}

// MARK: - Extension: View
extension SigningView {
	@ViewBuilder
	private func _identity() -> some View {
		_lastSettingsSection()
		SigningCustomizationView(
			app: app,
			options: $_temporaryOptions,
			appIcon: $appIcon,
			identifierSuggestion: Storage.shared.provisionIdentifier(for: _selectedCert(), app: app.identifier)
		)
		_cert()
	}

	@ViewBuilder
	private func _lastSettingsSection() -> some View {
		NBSection(String.localized("Last Time")) {
			Toggle(isOn: Binding(
				get: { _useLastSettings && _lastSettings != nil },
				set: { on in
					NBHaptic.tap()
					withAnimation(.smooth) {
						_useLastSettings = on
						LastSigningSettingsStore.shared.setEnabled(on, for: app)
						if on {
							_applyLastSettings()
						} else {
							_temporaryOptions = OptionsManager.shared.options.resolved(for: app)
							appIcon = nil
						}
					}
				}
			)) {
				Label(String.localized("Use same settings as last time"), systemImage: "clock.arrow.circlepath")
			}
			.disabled(_lastSettings == nil)

			if let last = _lastSettings {
				LabeledContent(String.localized("Saved"), value: last.savedAt.formatted(date: .abbreviated, time: .shortened))
				if
					let uuid = LastSigningSettingsStore.shared.certificateUUID(for: app),
					let cert = certificates.first(where: { $0.uuid == uuid })
				{
					LabeledContent(
						String.localized("Certificate"),
						value: cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? String.localized("Unknown")
					)
				}
				let tweakCount = (last.options.tweakInjections?.count ?? 0) + last.options.injectionFiles.count
				if tweakCount > 0 {
					LabeledContent(String.localized("Tweaks"), value: "\(tweakCount)")
				}
				if let identifier = last.options.appIdentifier {
					LabeledContent(String.localized("Bundle ID"), value: identifier)
				}
			}
		} footer: {
			Text(verbatim: .localized(_lastSettings == nil
				? "After you sign this app once, its certificate, bundle ID, name, icon, tweaks and options are remembered here and reused automatically for new versions."
				: "Applies the certificate, bundle ID, name, icon, tweaks and options from the last time you signed this app."))
		}
	}

	/// The original certificate stays preselected even with the
	/// same-settings toggle off; a deleted one falls back to the
	/// globally selected certificate.
	private func _preselectRememberedCertificate() {
		if
			let uuid = LastSigningSettingsStore.shared.certificateUUID(for: app),
			certificates.contains(where: { $0.uuid == uuid })
		{
			_temporaryCertificate = uuid
		} else if !certificates.contains(where: { $0.uuid == _temporaryCertificate }) {
			_temporaryCertificate = UserDefaults.standard.string(forKey: Storage.selectedCertificateKey)
				?? certificates.first?.uuid ?? ""
		}
	}

	private func _applyLastSettings() {
		guard let last = LastSigningSettingsStore.shared.settings(for: app) else { return }
		_lastSettings = last
		_temporaryOptions = LastSigningSettingsStore.shared.applicableOptions(from: last)
		_preselectRememberedCertificate()
		appIcon = LastSigningSettingsStore.shared.icon(for: app)
	}

	private func _advanced(_ proxy: ScrollViewProxy) -> some View {
		SigningAdvancedView(
			app: app,
			options: $_temporaryOptions,
			certificate: _selectedCert(),
			scrollProxy: proxy
		)
	}

	private var _signBarSpace: some View {
		Rectangle()
			.foregroundStyle(.clear)
			.frame(height: 30)
			.listRowBackground(EmptyView())
	}

	private var _signBar: some View {
		VStack(spacing: 0) {
			Spacer()
			NBVariableBlurView()
				.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 60 : 80)
				.rotationEffect(.degrees(180))
				.overlay {
					Button {
						if _isSigning {
							_isLogPresenting = true
						} else {
							_start()
						}
					} label: {
						NBSheetButton(title: .localized(_isSigning ? "Show Logs" : "Start Signing"), style: .prominent)
							.overlay(alignment: .trailing) {
								if _isSigning {
									ProgressView()
										.progressViewStyle(.circular)
										.tint(.white)
										.padding(.trailing, 28)
										.allowsHitTesting(false)
								}
							}
							.padding()
					}
					.buttonStyle(.plain)
					.offset(y: UIDevice.current.userInterfaceIdiom == .pad ? -20 : -40)
				}
		}
		.ignoresSafeArea(edges: .bottom)
	}

	@ViewBuilder
	private func _cert() -> some View {
		NBSection(String.localized("Signing")) {
			if let cert = _selectedCert() {
				NavigationLink {
					CertificatesView(selectedCert: $_temporaryCertificate)
				} label: {
					CertificatesCellView(
						cert: cert
					)
				}
			} else {
				Button {
					_isAddingCertificate = true
				} label: {
					Label(String.localized("Add Certificate"), systemImage: "plus.circle")
				}
			}
		}
		.sheet(isPresented: $_isAddingCertificate, onDismiss: {
			if let uuid = certificates.first?.uuid { _temporaryCertificate = uuid }
		}) {
			CertificatesAddView()
				.adaptiveSheetSizing(phone: [.medium])
		}
	}
	
}

// MARK: - Extension: View (import)
extension SigningView {
	private func _start() {
		guard
			_selectedCert() != nil || _temporaryOptions.signingOption != .default
		else {
			UIAlertController.showAlertWithCancel(
				title: .localized("No Certificate"),
				message: .localized("Import a certificate to start signing."),
				actions: [UIAlertAction(title: .localized("Add Certificate"), style: .default) { _ in
					_isAddingCertificate = true
				}]
			)
			return
		}

		NBHaptic.tap()
		_isSigning = true
		if _autoShowLogs { _isLogPresenting = true }
		let name = _temporaryOptions.appName ?? app.name ?? String.localized("Unknown")
		JobActivity.shared.begin(.signing, name)

		FR.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert()
		) { result in
			switch result {
			case .failure(let error):
				JobActivity.shared.finish(.signing, .failed)
				// Keep the sheet open so the user can fix and retry.
				_isSigning = false
				if error is EscapeScanGate.Cancelled {
					Toast.info(error.localizedDescription, systemImage: "checkmark.shield")
				} else {
					DownloadAlert.reportSigning(failed: [name])
					Toast.error(error.localizedDescription, duration: .sticky)
				}
			case .success(let signed):
				// Remember this exact setup for the next version of this app.
				LastSigningSettingsStore.shared.save(
					options: _temporaryOptions,
					certificateUUID: _selectedCert()?.uuid,
					icon: appIcon,
					for: app
				)
				_lastSettings = LastSigningSettingsStore.shared.settings(for: app)
				_isSigning = false
				JobActivity.shared.finish(.signing, .done)
				DownloadAlert.reportSigning(signed: [name])
				Toast.success(String.localized("Signed successfully"), systemImage: "checkmark.seal.fill")

				let finish = {
					if
						_temporaryOptions.post_deleteAppAfterSigned,
						!app.isSigned
					{
						Storage.shared.deleteApp(for: app)
					}

					if _temporaryOptions.post_installAppAfterSigned {
						InstallQueue.shared.enqueue(signed)
					}

					dismiss()
				}

				// If the user is watching logs, hold the finish until they close the console.
				if _isLogPresenting {
					_postSignAction = finish
				} else {
					finish()
				}
			}
		}
	}
}
