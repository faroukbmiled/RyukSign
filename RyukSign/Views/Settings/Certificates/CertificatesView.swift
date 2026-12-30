//
//  CertificatesView.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
struct CertificatesView: View {
	@AppStorage(Storage.selectedCertificateKey) private var _storedSelectedCert: String = ""
	@AppStorage(CertificateReminders.enabledKey) private var _remindersEnabled = true
	
	@State private var _isAddingPresenting = false
	@State private var _isRenamingPresenting = false
	@State private var _isSelectedInfoPresenting: CertificatePair?
	@State private var _healthCert: CertificatePair?
	@State private var _certToRename: CertificatePair?
	@State private var _newNickname: String = ""
	@State private var _searchText = ""
	@State private var _searchNames: [String: String] = [:]
	@State private var _isReordering = false
	@State private var _pullRefresh = HomePullRefreshModel()

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: CertificatePair.sortDescriptors,
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _bindingSelectedCert: Binding<String>?
	private var _selectedCertBinding: Binding<String> {
		_bindingSelectedCert ?? $_storedSelectedCert
	}
	
	init(selectedCert: Binding<String>? = nil) {
		self._bindingSelectedCert = selectedCert
	}

	private var _isSearchable: Bool { _certificates.count > 5 }

	private var _filteredCertificates: [CertificatePair] {
		let query = _searchText.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else { return Array(_certificates) }
		return _certificates.filter { cert in
			[cert.nickname, cert.uuid.flatMap { _searchNames[$0] }]
				.contains { $0?.localizedCaseInsensitiveContains(query) == true }
		}
	}
	
	// MARK: Body
	var body: some View {
		Group {
			if _isReordering {
				List {
					WasmPullMarker(model: _pullRefresh, space: "wasmCertificatesScroll")
					ForEach(_certificates, id: \.uuid) { cert in
						CertificatesCellView(cert: cert)
							.contextMenu { _moveToTopButton(for: cert) }
					}
					.onMove(perform: _move)
				}
				.environment(\.editMode, .constant(.active))
			} else {
				NBGrid {
					WasmPullMarker(model: _pullRefresh, space: "wasmCertificatesScroll")
					let selected = _certificates.selected(_selectedCertBinding.wrappedValue)
					ForEach(_filteredCertificates, id: \.uuid) { cert in
						_cellButton(for: cert, isSelected: cert == selected)
					}
					if _bindingSelectedCert == nil, !_certificates.isEmpty, _searchText.isEmpty {
						_healthButton(selected: selected)
						_remindersToggle()
					}
				}
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmCertificatesScroll") {
			_searchNames = await _loadSearchNames()
			CertificateReminders.reschedule()
		}
		.navigationTitle(String.localized("Certificates"))
		.if(_isSearchable && !_isReordering) {
			$0.searchable(text: $_searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(verbatim: .localized("Search certificates")))
		}
		.task(id: _certificates.count) {
			guard _isSearchable else { return }
			_searchNames = await _loadSearchNames()
		}
		.overlay {
			if _certificates.isEmpty {
				NBContentUnavailable(
					String.localized("No Certificates"),
					systemImage: "questionmark.folder.fill",
					description: .localized("Get started signing by importing your first certificate.")
				) {
					Button {
						_isAddingPresenting = true
					} label: {
						NBButton(String.localized("Import"), style: .text)
					}
				}
			}
		}
		.toolbar {
			if _certificates.count > 1 {
				NBToolbarButton(
					String.localized(_isReordering ? "Done" : "Edit"),
					systemImage: _isReordering ? "checkmark" : "line.3.horizontal",
					style: .icon,
					placement: .topBarTrailing
				) {
					_searchText = ""
					withAnimation(.snappy) { _isReordering.toggle() }
				}
			}
			if _bindingSelectedCert == nil && !_isReordering {
				NBToolbarButton(
					String.localized("Add"),
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing
				) {
					_isAddingPresenting = true
				}
			}
		}
		.sheet(item: $_isSelectedInfoPresenting) { cert in
			CertificatesInfoView(cert: cert)
		}
		.sheet(item: $_healthCert) { cert in
			CertificateHealthView(cert: cert)
		}
		.sheet(isPresented: $_isAddingPresenting) {
			CertificatesAddView()
				.adaptiveSheetSizing(phone: [.medium])
		}
		.onChange(of: _remindersEnabled) { _ in
			CertificateReminders.reschedule()
		}
		.alert(String.localized("Change Nickname"), isPresented: $_isRenamingPresenting, presenting: _certToRename) { cert in
			TextField(String.localized("Nickname"), text: $_newNickname)
			Button(String.localized("Cancel"), role: .cancel) { }
			Button(String.localized("OK")) {
				cert.nickname = _newNickname.isEmpty ? nil : _newNickname
				Storage.shared.saveContext()
				CertificateReminders.reschedule()
			}
		}
	}
}

// MARK: - View extension
extension CertificatesView {
	@ViewBuilder
	private func _cellButton(for cert: CertificatePair, isSelected: Bool) -> some View {
		let cornerRadius = NBRadius.large

		Button {
			_selectedCertBinding.wrappedValue = cert.uuid ?? ""
		} label: {
			CertificatesCellView(
				cert: cert
			)
			.padding()
			.background(
				RoundedRectangle(cornerRadius: cornerRadius)
					.fill(Color.primary.opacity(0.06))
			)
			.overlay(
				RoundedRectangle(cornerRadius: cornerRadius)
					.strokeBorder(
						isSelected ? Color.accentColor : Color.clear,
						lineWidth: 2
					)
			)
			.contextMenu {
				_contextActions(for: cert)
				Divider()
				_actions(for: cert)
			}
			.transaction {
				$0.animation = nil
			}
		}
		.buttonStyle(.plain)
	}

	private func _move(from source: IndexSet, to destination: Int) {
		Storage.shared.moveCertificates(fromOffsets: source, toOffset: destination)
	}

	@ViewBuilder
	private func _healthButton(selected: CertificatePair?) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Button {
				_healthCert = selected
			} label: {
				HStack(spacing: 10) {
					Image(systemName: "stethoscope")
					Text(verbatim: .localized("Check Certificate Health"))
						.font(.wasm(.headline))
					Spacer()
					Image(systemName: "chevron.right").foregroundStyle(.secondary)
				}
				.padding()
				.background(
RoundedRectangle(cornerRadius: NBRadius.large)
					.fill(Color.primary.opacity(0.06))
					.overlay(RoundedRectangle(cornerRadius: NBRadius.large).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
				)
			}
			.buttonStyle(.plain)
			.disabled(selected == nil)
			Text(verbatim: .localized("Expiry, revocation (OCSP), team and entitlements of the selected certificate."))
				.font(.wasm(.footnote))
				.foregroundStyle(.secondary)
				.padding(.horizontal)
		}
	}

	@ViewBuilder
	private func _remindersToggle() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Toggle(isOn: $_remindersEnabled) {
				HStack(spacing: 8) {
					Text(verbatim: .localized("Revocation Alerts"))
					NewTag(setting: "certificates.revocationAlerts")
				}
			}
			.settingsAnchor(String.localized("Revocation Alerts"))
				.padding()
				.background(
RoundedRectangle(cornerRadius: NBRadius.large)
					.fill(Color.primary.opacity(0.06))
					.overlay(RoundedRectangle(cornerRadius: NBRadius.large).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
				)
			Text(verbatim: .localized("Get notified only if a certificate is revoked. No expiry reminders."))
				.font(.wasm(.footnote))
				.foregroundStyle(.secondary)
				.padding(.horizontal)
		}
		.padding(.bottom)
	}

	private func _loadSearchNames() async -> [String: String] {
		let certs = _certificates.compactMap { cert in
			cert.uuid.flatMap { uuid in Storage.shared.getFile(.provision, from: cert).map { (uuid, $0) } }
		}
		return await Task.detached(priority: .utility) {
			var names: [String: String] = [:]
			for (uuid, url) in certs {
				guard let decoded = CertificateReader(url).decoded else { continue }
				names[uuid] = [decoded.Name, decoded.TeamName, decoded.AppIDName].joined(separator: " ")
			}
			return names
		}.value
	}
	
	@ViewBuilder
	private func _moveToTopButton(for cert: CertificatePair) -> some View {
		if let index = _certificates.firstIndex(of: cert), index > 0 {
			Button(String.localized("Move to Top"), systemImage: "arrow.up.to.line") {
				withAnimation(.snappy) { _move(from: IndexSet(integer: index), to: 0) }
			}
		}
	}

	@ViewBuilder
	private func _actions(for cert: CertificatePair) -> some View {
		Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
			Confirmation.deleteCertificates.ask(
				String.localized("Delete Certificate"),
				message: cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? ""
			) {
				Storage.shared.deleteCertificate(for: cert)
			}
		}
	}
	
	@ViewBuilder
	private func _contextActions(for cert: CertificatePair) -> some View {
		Button(String.localized("Get Info"), systemImage: "info.circle") {
			Presentation.afterDismiss { _isSelectedInfoPresenting = cert }
		}
		Button(String.localized("Check Certificate Health"), systemImage: "stethoscope") {
			Presentation.afterDismiss { _healthCert = cert }
		}
		Button(String.localized("Change Nickname"), systemImage: "pencil") {
			_newNickname = cert.nickname ?? ""
			_certToRename = cert
			Presentation.afterDismiss { _isRenamingPresenting = true }
		}
		Button(String.localized("Export Certificate"), systemImage: "square.and.arrow.up") {
			if let zip = CertificateExporter.makeZip(for: cert) {
				UIActivityViewController.show(activityItems: [zip])
			} else {
				Toast.error(String.localized("Couldn't export certificate"))
			}
		}
		Divider()
		Button(String.localized("Check Revokage"), systemImage: "person.text.rectangle") {
			Storage.shared.revokagedCertificate(for: cert)
		}
	}
}
