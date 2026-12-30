//
//  SigningOptionsDictView.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

enum DictKeyKind {
	case identifier
	case displayName

	func value(for app: AppInfoPresentable) -> String? {
		switch self {
		case .identifier: app.identifier
		case .displayName: app.name
		}
	}
}

// MARK: - View
struct ConfigurationDictView: View {
	@State private var _isAddingPresenting = false
	@State private var _query = ""
	
	var title: String
	var keyKind: DictKeyKind
	@Binding var dataDict: [String: String]

	private var _entries: [(key: String, value: String)] {
		dataDict.filter { $0.key.matches(search: _query) || $0.value.matches(search: _query) }.sorted { $0.key < $1.key }
	}
	
	// MARK: Body
	var body: some View {
		NBList(title, type: .list) {
			ForEach(_entries, id: \.key) { key, value in
				Section(key) {
					Text(value).swipeActions(edge: .trailing) {
						_actions(key: key)
					}
				}
			}
		}
		.noResults(!_query.isEmpty && _entries.isEmpty)
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.toolbar {
			NBToolbarButton(
				.localized("Add"),
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_isAddingPresenting = true
			}
		}
		.navigationDestination(isPresented: $_isAddingPresenting) {
			ConfigurationDictAddView(keyKind: keyKind, dataDict: $dataDict)
		}
	}
}

// MARK: - Extension: View
extension ConfigurationDictView {
	@ViewBuilder
	private func _actions(key: String) -> some View {
		Button(role: .destructive) {
			dataDict.removeValue(forKey: key)
		} label: {
			Label(.localized("Delete"), systemImage: "trash")
		}
	}
}
