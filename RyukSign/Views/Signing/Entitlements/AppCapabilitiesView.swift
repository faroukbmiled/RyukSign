//
//  AppCapabilitiesView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct AppCapabilitiesView: View {
	let check: CapabilityCheck

	@State private var _query = ""

	private struct Group: Identifiable {
		let id: String
		let footer: String?
		let items: [CapabilityCheck.Item]
	}

	private var _groups: [Group] {
		let items = check.items.filter { item in
			([item.capability.name, item.capability.id] + item.bundles).contains { $0.matches(search: _query) }
		}
		let limited = items.filter { if case .limited = $0.status { true } else { false } }
		return [
			Group(id: .localized("Unsupported"), footer: .localized("The app still installs, but features that need these won't work."), items: items.filter { $0.status == .unsupported }),
			Group(id: .localized("Limited"), footer: .localized("The certificate supports these, but not with the app's own identifiers."), items: limited),
			Group(id: .localized("Supported"), footer: nil, items: items.filter { $0.status == .supported })
		].filter { !$0.items.isEmpty }
	}

	// MARK: Body
	var body: some View {
		NBList(.localized("Capabilities"), displayMode: .inline) {
			ForEach(_groups) { group in
				NBSection(group.id, secondary: "\(group.items.count)") {
					ForEach(group.items) { item in
						CapabilityRow(
							capability: item.capability,
							status: item.status,
							caption: item.bundles.joined(separator: ", ")
						)
					}
				} footer: {
					if let footer = group.footer { Text(footer) }
				}
			}

			if _query.isEmpty, !check.entitlements.isEmpty {
				Section {
					NavigationLink(.localized("View Entitlements")) {
						CertificatesInfoEntitlementView(entitlements: check.entitlements.mapValues { AnyCodable($0) })
					}
				}
			}
		}
		.noResults(!_query.isEmpty && _groups.isEmpty)
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
	}
}

// MARK: - AppCapabilitiesRows
struct AppCapabilitiesRows<Row: View>: View {
	let app: AppInfoPresentable
	let certificate: CertificatePair
	var identifier: String?
	@ViewBuilder let row: Row

	@State private var _check: CapabilityCheck?

	var body: some View {
		row.task(id: [certificate.uuid, identifier]) {
			guard let url = Storage.shared.getAppDirectory(for: app), !AppOffload.shared.contains(app) else { return }
			let profiles = Storage.shared.profiles(for: certificate)
			let check = await Task.detached { [identifier] in
				CapabilityCheck(app: url, identifier: identifier, profiles: profiles)
			}.value
			if !Task.isCancelled { _check = check }
		}

		if let _check, !_check.items.isEmpty {
			let hasProblems = _check.problemCount > 0
			NavigationLink {
				AppCapabilitiesView(check: _check)
			} label: {
				LabeledContent(.localized("Capabilities")) {
					HStack(spacing: 4) {
						if hasProblems { Text(verbatim: "\(_check.problemCount)") }
						Image(systemName: hasProblems ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
							.foregroundStyle(hasProblems ? .orange : .green)
					}
				}
			}
		}
	}
}
