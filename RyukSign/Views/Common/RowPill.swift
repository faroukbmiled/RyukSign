//
//  RowPill.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct RowPill: View {
	enum Style {
		case plain, prominent, quiet
	}

	let title: String
	var systemImage: String?
	var style = Style.plain

	private var _foreground: Color {
		switch style {
		case .plain: .accentColor
		case .prominent: .accentColor
		case .quiet: .secondary
		}
	}

	var body: some View {
		HStack(spacing: 4) {
			if let systemImage { Image(systemName: systemImage) }
			Text(title)
		}
		.font(.headline.bold())
		.lineLimit(1)
		.fixedSize()
		.foregroundStyle(_foreground)
		.padding(.horizontal, 16)
		.frame(minHeight: 38)
		.wasmGlassButton(corner: 14)
	}
}
