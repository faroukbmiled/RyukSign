//
//  MenuActionsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct MenuActionsView: View {
	@AppStorage(MenuAction.changedKey) private var _changed = ""

	var body: some View {
		NBList(.localized("Menu Items")) {
			ForEach(MenuAction.Menu.allCases, id: \.self) { menu in
				NBSection(menu.title) {
					ForEach(MenuAction.available.filter { $0.menu == menu }) { action in
						Toggle(isOn: Binding(
							get: { action.isShown(in: _changed) },
							set: { _ in _changed = action.toggled(in: _changed) }
						)) {
							Label {
								HStack(spacing: 8) {
									Text(action.title)
									NewTag(setting: action.rawValue)
								}
							} icon: {
								Image(systemName: action.systemImage)
							}
						}
					}
				}
			}
		}
	}
}
