//
//  MenuActionsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct MenuActionsView: View {
	@AppStorage(MenuAction.hiddenKey) private var _hidden = ""

	var body: some View {
		NBList(String.localized("Menu Items")) {
			ForEach(MenuAction.Menu.allCases, id: \.self) { menu in
				NBSection(menu.title) {
					ForEach(MenuAction.allCases.filter { $0.menu == menu }) { action in
						Toggle(isOn: Binding(
							get: { action.isShown(in: _hidden) },
							set: { _ in _hidden = action.toggled(in: _hidden) }
						)) {
							Label(action.title, systemImage: action.systemImage)
						}
					}
				}
			}
		}
	}
}
