//
//  ConfirmationsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct ConfirmationsView: View {
	@AppStorage(Confirmation.singleKey) private var _asksForOne = false

	var body: some View {
		NBList(String.localized("Confirmations")) {
			ForEach(Confirmation.Area.allCases, id: \.self) { area in
				NBSection(area.title) {
					ForEach(Confirmation.allCases.filter { $0.area == area }) { confirmation in
						ConfirmationToggle(confirmation: confirmation)
							.settingsAnchor(confirmation.title)
					}
				}
			}

			Section {
				Toggle(isOn: $_asksForOne) {
					Label(String.localized("Single Items"), systemImage: "1.circle")
				}
				.settingsAnchor(String.localized("Single Items"))
			} footer: {
				Text(verbatim: .localized("Also asks when you delete one app, repository or tweak. Those can always be undone. Resets always ask."))
			}
		}
	}
}

private struct ConfirmationToggle: View {
	let confirmation: Confirmation
	@AppStorage private var _isOn: Bool

	init(confirmation: Confirmation) {
		self.confirmation = confirmation
		__isOn = AppStorage(wrappedValue: true, confirmation.key)
	}

	var body: some View {
		Toggle(isOn: $_isOn) {
			Label(confirmation.title, systemImage: confirmation.systemImage)
		}
	}
}
