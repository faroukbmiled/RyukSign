//
//  CertificateCapabilitiesView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct CertificateCapabilitiesView: View {
	let entitlements: [String: AnyCodable]

	private enum Filter: CaseIterable {
		case all, supported, unsupported

		var title: String {
			switch self {
			case .all: .localized("All")
			case .supported: .localized("Supported")
			case .unsupported: .localized("Unsupported")
			}
		}
	}

	@State private var _filter = Filter.all
	@State private var _query = ""

	private var _groups: [CapabilityGroup] {
		(CapabilityGroup.all + [.other(in: entitlements.mapValues(\.value))]).compactMap { group in
			let capabilities = group.capabilities.filter { _filter == .all || _isGranted($0) == (_filter == .supported) }
				.filter { $0.name.matches(search: _query) || $0.id.matches(search: _query) }
			guard !capabilities.isEmpty else { return nil }
			return CapabilityGroup(id: group.id, title: group.title, capabilities: capabilities)
		}
	}

	// MARK: Body
	var body: some View {
		NBList(.localized("Capabilities")) {
			Section {
				Picker(.localized("Filter"), selection: $_filter) {
					ForEach(Filter.allCases, id: \.self) { Text($0.title) }
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.listRowInsets(EdgeInsets())
				.listRowBackground(Color.clear)
			}

			ForEach(_groups) { group in
				NBSection(group.title) {
					ForEach(group.capabilities, content: _row)
				}
			}

			if _query.isEmpty {
				Section {
					NavigationLink(.localized("View Entitlements")) {
						CertificatesInfoEntitlementView(entitlements: entitlements)
					}
				}
			}
		}
		.noResults(!_query.isEmpty && _groups.isEmpty)
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.animation(.smooth, value: _filter)
	}

	private func _row(_ capability: Capability) -> some View {
		CapabilityRow(
			capability: capability,
			status: _isGranted(capability) ? .supported : .unsupported,
			detail: (entitlements[capability.id]?.value as? String).flatMap { $0 == "*" ? nil : $0 }
		)
	}

	private func _isGranted(_ capability: Capability) -> Bool {
		CapabilityGroup.isGranted(entitlements[capability.id]?.value)
	}
}
