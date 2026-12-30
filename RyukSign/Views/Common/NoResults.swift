//
//  NoResults.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

extension View {
	func noResults(_ isShown: Bool) -> some View {
		overlay {
			if isShown {
				NBContentUnavailable(.localized("No Results"), systemImage: "magnifyingglass", description: "")
			}
		}
	}
}
