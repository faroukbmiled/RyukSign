//
//  ReSignAppsView.swift
//  RyukSign
//
//  FlareStore-style "move many apps to another certificate": pick a target
//  certificate, tick the signed apps, and they are re-signed and installed
//  over themselves in one batch. Every app keeps its exact last signing
//  setup (bundle ID, name, icon, tweaks, options) via
//  LastSigningSettingsStore, so installing over the same bundle ID keeps
//  the app's data. The batch itself is the existing BatchJobRunner engine.
//

import SwiftUI
import CoreData
import NimbleViews
import NimbleExtensions

// MARK: - View
struct ReSignAppsView: View {
	@State private var _targetCertificate: String
	@State private var _selected: Set<String> = []
	@State private var _didSeedSelection = false
	@State private var _installsAfterSigning = true
	@State private var _isAddingCertificate = false
	@State private var _showConfirmation = false
	@State private var _runner: BatchJobRunner?
	@State private var _showProgress = false
	@State private var _certNames: [String: String] = [:]
	/// Different-team transfers: install as a copy (old app + data kept)
	/// or keep the bundle ID (only works after deleting the old app).
	@State private var _installsAsCopy = true

	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.sortIndex, ascending: true)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: CertificatePair.sortDescriptors,
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	init() {
		__targetCertificate = State(
			initialValue: UserDefaults.standard.string(forKey: Storage.selectedCertificateKey) ?? ""
		)
	}

	private func _targetCert() -> CertificatePair? {
		_certificates.selected(_targetCertificate)
	}

	private var _selectedApps: [Signed] {
		_signedApps.filter { $0.uuid.map(_selected.contains) ?? false }
	}

	/// Apps whose current certificate can no longer run them.
	private var _strandedApps: [Signed] {
		_signedApps.filter { app in
			guard let cert = app.certificate else { return false }
			return cert.revoked || (cert.expiration.map { $0 < Date() } ?? false)
		}
	}

	/// Selected apps installed under a different team than the target
	/// certificate: iOS will refuse to install over them (see
	/// CertTransfer). Only matters when installing after signing.
	private var _mismatchedApps: [Signed] {
		guard _installsAfterSigning else { return [] }
		let team = CertTransfer.teamID(for: _targetCert())
		return _selectedApps.filter {
			CertTransfer.isTeamMismatch(identifier: $0.identifier, targetTeamID: team)
		}
	}

	// MARK: Body
	var body: some View {
		Form {
			_targetSection
			_modeSection
			_transferSection
			_appsSection
			_startSection
		}
		.navigationTitle(.localized("Re-sign Apps"))
		.overlay {
			if _signedApps.isEmpty {
				NBContentUnavailable(
					.localized("No Signed Apps"),
					systemImage: "signature",
					description: .localized("Sign an app first, then you can move it to another certificate here.")
				)
			}
		}
		.onAppear(perform: _seedSelectionIfNeeded)
		.task(id: _certificates.compactMap(\.uuid).joined(separator: ",")) {
			_loadCertNames()
		}
		.sheet(isPresented: $_isAddingCertificate, onDismiss: {
			if let uuid = _certificates.first?.uuid { _targetCertificate = uuid }
		}) {
			CertificatesAddView()
				.presentationDetents([.medium])
		}
		.sheet(isPresented: $_showProgress, onDismiss: { _runner = nil }) {
			if let runner = _runner {
				BatchProgressView(runner: runner)
			}
		}
		.alert(.localized("Re-sign Apps"), isPresented: $_showConfirmation) {
			Button(.localized("Cancel"), role: .cancel) {}
			Button(_installsAfterSigning ? .localized("Re-sign & Install") : .localized("Re-sign")) {
				_start()
			}
		} message: {
			Text(_confirmationMessage)
		}
	}

	// MARK: Sections

	@ViewBuilder
	private var _targetSection: some View {
		NBSection(.localized("Move To Certificate")) {
			if let cert = _targetCert() {
				NavigationLink {
					CertificatesView(selectedCert: $_targetCertificate)
				} label: {
					CertificatesCellView(cert: cert)
				}

				if cert.revoked {
					Label(.localized("This certificate is revoked. Apps signed with it will not open."), systemImage: "xmark.octagon.fill")
						.font(.footnote)
						.foregroundStyle(.red)
				} else if let expiration = cert.expiration, expiration < Date() {
					Label(.localized("This certificate has expired. Apps signed with it will not open."), systemImage: "xmark.octagon.fill")
						.font(.footnote)
						.foregroundStyle(.red)
				}
			} else {
				Button {
					_isAddingCertificate = true
				} label: {
					Label(.localized("Add Certificate"), systemImage: "plus.circle")
				}
			}
		} footer: {
			Text(.localized("Every selected app is signed again with this certificate, keeping its bundle ID, name, icon, tweaks and signing options."))
		}
	}

	@ViewBuilder
	private var _modeSection: some View {
		NBSection(.localized("After Signing")) {
			Picker(.localized("After Signing"), selection: $_installsAfterSigning) {
				Text(.localized("Sign & Install")).tag(true)
				Text(.localized("Sign Only")).tag(false)
			}
			.pickerStyle(.segmented)
			.labelsHidden()
			.listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
		} footer: {
			Text(.localized("Installing over the same bundle ID keeps each app's data when the certificate is from the same team. A different team's certificate can't install over the old app; those apps get their own choice below. Data in app-group or team-shared containers, and keychain items tied to the old team, may not carry over."))
		}
	}

	@ViewBuilder
	private var _transferSection: some View {
		if !_mismatchedApps.isEmpty {
			NBSection(.localized("Different Team")) {
				Label(
					String.localized("%lld selected apps are installed under a different team. iOS refuses to install over them with this certificate, and their data can't be moved automatically.", arguments: _mismatchedApps.count),
					systemImage: "exclamationmark.triangle.fill"
				)
				.font(.footnote)
				.foregroundStyle(.orange)

				Picker(.localized("Different Team"), selection: $_installsAsCopy) {
					Text(.localized("Install as Copy")).tag(true)
					Text(.localized("Keep Bundle ID")).tag(false)
				}
				.pickerStyle(.segmented)
				.labelsHidden()

				HStack {
					Text(.localized("Install as Copy"))
					NewTag(setting: "certTransfer")
				}
			} footer: {
				Text(_installsAsCopy
					? .localized("Install as Copy gives those apps a new bundle ID, so they install beside the old ones. The old app and its data stay untouched; the copy starts fresh. Move anything the app lets you export, then delete the old one yourself.")
					: .localized("Keep Bundle ID only works if you delete the old app yourself first, and its data is lost with it. Without deleting, iOS will refuse the install."))
			}
		}
	}

	@ViewBuilder
	private var _appsSection: some View {
		NBSection(
			.localized("Apps"),
			secondary: .localized("%lld of %lld selected", arguments: _selectedApps.count, _signedApps.count)
		) {
			HStack {
				Button(.localized("Select All")) {
					_selected = Set(_signedApps.compactMap(\.uuid))
				}
				Spacer()
				if !_strandedApps.isEmpty {
					Button(.localized("Revoked or Expired")) {
						_selected = Set(_strandedApps.compactMap(\.uuid))
					}
					Spacer()
				}
				Button(.localized("Clear")) {
					_selected = []
				}
				.disabled(_selected.isEmpty)
			}
			.font(.subheadline)
			.buttonStyle(.borderless)

			ForEach(_signedApps, id: \.uuid) { app in
				_appRow(for: app)
			}
		} footer: {
			Text(.localized("Apps on a revoked or expired certificate are selected for you. Re-signing them with a working certificate and installing over the top brings them back without losing their data."))
		}
	}

	@ViewBuilder
	private var _startSection: some View {
		Section {
			Button {
				_showConfirmation = true
			} label: {
				Text(_startTitle)
					.font(.headline)
					.frame(maxWidth: .infinity)
			}
			.disabled(_selectedApps.isEmpty || _targetCert() == nil)
		}
	}

	private var _startTitle: String {
		_installsAfterSigning
			? .localized("Re-sign & Install %lld Apps", arguments: _selectedApps.count)
			: .localized("Re-sign %lld Apps", arguments: _selectedApps.count)
	}

	private var _confirmationMessage: String {
		let certName = _targetCert().map(_certName) ?? .localized("Unknown")
		return .localized(
			"%lld apps will be signed again with %@, keeping their bundle ID, name, icon, tweaks and options.%@",
			arguments: _selectedApps.count,
			certName,
			_installsAfterSigning
				? " " + .localized("Each one installs over itself, so its data stays. App-group, team-shared and old-team keychain data may not carry over.")
					+ (_mismatchedApps.isEmpty ? "" : " " + (_installsAsCopy
						? .localized("%lld apps are on a different team and will install as copies beside the old ones, starting fresh.", arguments: _mismatchedApps.count)
						: .localized("%lld apps are on a different team: delete the old copies yourself first or iOS will refuse them.", arguments: _mismatchedApps.count)))
				: ""
		)
	}

	// MARK: App rows

	@ViewBuilder
	private func _appRow(for app: Signed) -> some View {
		let isSelected = app.uuid.map(_selected.contains) ?? false

		Button {
			guard let uuid = app.uuid else { return }
			NBHaptic.tap()
			if isSelected {
				_selected.remove(uuid)
			} else {
				_selected.insert(uuid)
			}
		} label: {
			HStack(spacing: NBSpacing.row) {
				FRAppIconView(app: app, size: 44)

				VStack(alignment: .leading, spacing: 2) {
					Text(app.name ?? .localized("Unknown"))
						.font(.headline)
						.foregroundStyle(.primary)
						.lineLimit(1)

					Text(app.identifier ?? .localized("Unknown"))
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)

					_statusLine(for: app)
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				if _tweakCount(for: app) > 0 {
					Label(_tweakCount(for: app).description, systemImage: "syringe")
						.font(.caption)
						.foregroundStyle(.secondary)
						.labelStyle(.titleAndIcon)
				}

				Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
					.font(.title3)
					.foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
			}
			.padding(.vertical, 2)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}

	@ViewBuilder
	private func _statusLine(for app: Signed) -> some View {
		if _installsAfterSigning,
		   CertTransfer.isTeamMismatch(identifier: app.identifier, targetTeamID: CertTransfer.teamID(for: _targetCert())) {
			_badge(.localized("Different team installed"), color: .orange)
		} else if let cert = app.certificate {
			if cert.revoked {
				_badge(.localized("Revoked certificate"), color: .red)
			} else if let expiration = cert.expiration, expiration < Date() {
				_badge(.localized("Expired certificate"), color: .orange)
			} else if cert.uuid != nil, cert.uuid == _targetCert()?.uuid {
				_badge(.localized("Already on this certificate"), color: .secondary)
			} else {
				Text(_certName(cert))
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		} else {
			Text(.localized("Unknown certificate"))
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}

	private func _badge(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.caption.weight(.medium))
			.foregroundStyle(color)
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(color.opacity(0.15), in: Capsule())
	}

	private func _tweakCount(for app: Signed) -> Int {
		guard let last = LastSigningSettingsStore.shared.settings(for: app) else { return 0 }
		return (last.options.tweakInjections?.filter { $0.enabled }.count ?? 0)
			+ last.options.injectionFiles.count
	}

	// MARK: Actions

	/// First visit preselects what a revoke strands; if nothing is stranded,
	/// everything not already on the target certificate.
	private func _seedSelectionIfNeeded() {
		guard !_didSeedSelection, !_signedApps.isEmpty else { return }
		_didSeedSelection = true

		if !_strandedApps.isEmpty {
			_selected = Set(_strandedApps.compactMap(\.uuid))
		} else if let target = _targetCert()?.uuid {
			_selected = Set(_signedApps.filter { $0.certificate?.uuid != target }.compactMap(\.uuid))
		} else {
			_selected = Set(_signedApps.compactMap(\.uuid))
		}
	}

	private func _loadCertNames() {
		for cert in _certificates {
			guard let uuid = cert.uuid, _certNames[uuid] == nil else { continue }
			_certNames[uuid] = cert.nickname
				?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name
				?? .localized("Unknown")
		}
	}

	private func _certName(_ cert: CertificatePair) -> String {
		cert.uuid.flatMap { _certNames[$0] } ?? cert.nickname ?? .localized("Unknown")
	}

	/// The exact setup from last time, pinned to the app's current identity:
	/// same bundle ID (install-over keeps data), same name, same version.
	private func _options(for app: Signed) -> Options {
		var options: Options
		if let last = LastSigningSettingsStore.shared.settings(for: app) {
			options = LastSigningSettingsStore.shared.applicableOptions(from: last)
		} else {
			options = .batchBase
			options.tweakInjections = Options.autoInjectSpecs(for: app)
		}

		options.appIdentifier = app.identifier
		if _installsAfterSigning, _installsAsCopy, let identifier = app.identifier,
		   CertTransfer.isTeamMismatch(identifier: identifier, targetTeamID: CertTransfer.teamID(for: _targetCert())) {
			options.appIdentifier = CertTransfer.copyBundleID(
				for: identifier,
				targetTeamID: CertTransfer.teamID(for: _targetCert())
			)
		}
		if options.appName == nil { options.appName = app.name }
		options.appVersion = nil
		options.post_deleteAppAfterSigned = false
		options.post_installAppAfterSigned = false
		return options
	}

	private func _start() {
		guard let cert = _targetCert(), !_selectedApps.isEmpty else { return }

		guard !cert.revoked, !(cert.expiration.map { $0 < Date() } ?? false) else {
			UIAlertController.showAlertWithCancel(
				title: .localized("Certificate Can't Sign"),
				message: .localized("This certificate is revoked or expired, so apps signed with it will not open. Pick a working certificate first."),
				actions: []
			)
			return
		}

		NBHaptic.tap()

		var overrides: [String: Options] = [:]
		var icons: [String: UIImage] = [:]
		for app in _selectedApps {
			guard let uuid = app.uuid else { continue }
			overrides[uuid] = _options(for: app)
			if let icon = LastSigningSettingsStore.shared.icon(for: app) {
				icons[uuid] = icon
			}
		}

		_runner = BatchJobRunner(
			apps: _selectedApps,
			mode: _installsAfterSigning ? .signAndInstall : .sign,
			options: .batchBase,
			overrides: overrides,
			icons: icons,
			certificate: cert,
			resignsSigned: true
		)
		_showProgress = true
	}
}
